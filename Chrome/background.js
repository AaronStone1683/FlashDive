// No persistent page script, remote code, DOM writes or page-provided actions.
// The user grants a specific site from the toolbar. Only a request from the
// native companion reads the foreground document.
let port;
function connect() {
  if (port) return;
  const p = chrome.runtime.connectNative("dev.flashdive.structure");
  port = p;
  p.onDisconnect.addListener(() => {
    void chrome.runtime.lastError;
    if (port === p) port = undefined;
  });
  p.onMessage.addListener(async ({id}) => {
    if (typeof id !== "string") return;
    const page = await snapshot().catch(() => null);
    if (port === p) p.postMessage({id, page});
  });
}
// Only remember origins for which the tab has already displayed ON. If the
// worker wakes up with no state, requesting an existing grant is idempotent.
const enabledSites = new Map();
const pending = new Set();
const revisions = new Map();
const defaultTitle = chrome.runtime.getManifest().action.default_title;
function site(tab) {
  if (tab?.incognito || !/^https?:/.test(tab?.url || "")) return null;
  const u=new URL(tab.url);
  return u.protocol+"//"+u.hostname+"/*";
}
async function indicator(tabId,origin,text="",title=defaultTitle) {
  const revision=Symbol();
  revisions.set(tabId,revision);
  enabledSites.delete(tabId);
  try {
    if (origin && site(await chrome.tabs.get(tabId))!==origin) return;
    if (revisions.get(tabId)!==revision) return;
    await Promise.all([
      chrome.action.setBadgeText({tabId,text}),
      chrome.action.setTitle({tabId,title})
    ]);
    if (revisions.get(tabId)===revision && text==="ON") enabledSites.set(tabId,origin);
  } catch (error) {
    // Closing a tab while its prompt is visible is normal.
    if (revisions.get(tabId)===revision) console.warn("FlashDive badge:",error.message);
  }
}
function syncTab(tab) {
  const origin=site(tab);
  if (!origin) return indicator(tab.id,null);
  // A toolbar click also gives temporary activeTab access. That is not a
  // saved host grant. Only a persisted exact site grant should show ON.
  return chrome.permissions.getAll().then(({origins})=>{
    if (pending.has(tab.id)) return;
    return origins.includes(origin)
      ? indicator(tab.id,origin,"ON","FlashDive · Click to revoke access to this site")
      : indicator(tab.id,origin);
  }).catch(error=>console.warn("FlashDive site access:",error.message));
}
async function syncTabs() {
  for (const tab of await chrome.tabs.query({})) {
    if (site(tab) || enabledSites.has(tab.id)) void syncTab(tab);
  }
}
chrome.tabs.onUpdated.addListener((id,change,tab)=>{
  if (change.status==="loading" || change.status==="complete" || change.url) void syncTab(tab);
});
chrome.tabs.onRemoved.addListener(id=>{
  revisions.delete(id);enabledSites.delete(id);pending.delete(id);
});
chrome.permissions.onAdded.addListener(syncTabs);
chrome.permissions.onRemoved.addListener(syncTabs);
function start() {connect();void syncTabs()}
chrome.runtime.onStartup.addListener(start);
chrome.runtime.onInstalled.addListener(start);
chrome.action.onClicked.addListener(async tab=>{
  const tabId=tab.id,origin=site(tab);
  if (!origin) return indicator(tabId,null,"!","Open a regular HTTP or HTTPS page");
  if (pending.has(tabId)) return;
  pending.add(tabId);
  try {
    const grant={origins:[origin]};
    // Keep request() on the original user gesture. No await before this call.
    if (enabledSites.get(tabId)===origin) {
      await chrome.permissions.remove(grant);
    } else if (!await chrome.permissions.request(grant)) {
      return await indicator(tabId,origin,"OFF","Permission declined · Click to retry");
    }
    const enabled=(await chrome.permissions.getAll()).origins.includes(origin);
    if (enabled) connect();
    await indicator(tabId,origin,enabled ? "ON":"OFF",
      enabled ? "FlashDive · Click to revoke access to this site":defaultTitle);
  } catch (error) {
    console.warn("FlashDive site access:",error.message);
    await indicator(tabId,origin,"!","Site access failed · "+error.message);
  } finally {
    pending.delete(tabId);
  }
});
async function snapshot() {
  const w = await chrome.windows.getLastFocused({populate:true,windowTypes:["normal"]});
  const tab = w.tabs?.find(t => t.active);
  if (!w.focused || !tab || tab.incognito || tab.status !== "complete" || !/^https?:/.test(tab.url || "")) return null;
  const url=new URL(tab.url);
  if (!await chrome.permissions.contains({origins:[url.protocol+"//"+url.hostname+"/*"]})) return null;
  const [{result,documentId}] = await chrome.scripting.executeScript({target:{tabId:tab.id},func:collect,args:[url.origin]});
  const zoom=await chrome.tabs.getZoom(tab.id);
  const current=await chrome.tabs.get(tab.id);
  if (!result || !documentId || current.url!==tab.url || !current.active || current.windowId!==w.id) return null;
  return {...result,zoom,doc:documentId,window:[w.left,w.top,w.width,w.height]};
}
function collect(origin) {
  if (location.origin!==origin || document.visibilityState!=="visible" || !document.hasFocus() ||
      visualViewport.scale!==1 || document.querySelector('input[type=password]')) return null;
  const rows=[];
  const editorSelector='textarea,input[type=search],input[type=text],input:not([type]),[contenteditable]';
  const isEditor=e=>e.matches("textarea,input") || (e.isContentEditable && !e.parentElement?.isContentEditable);
  const writable=e=>isEditor(e) &&
      !e.matches(':disabled,[readonly],[aria-readonly=true],[aria-disabled=true]') &&
      !e.closest('[hidden],[inert],[aria-hidden=true],[aria-disabled=true]') &&
      e.checkVisibility({checkOpacity:true,checkVisibilityCSS:true});
  const clean=s=>(s||"").trim().replace(/\s+/g," ");
  const seen = globalThis.__flashDiveNodes ??= {nodes:new WeakMap(),next:0};
  function visible(e) {
    return e && !e.closest('[hidden],[inert],[aria-hidden=true],[contenteditable]') &&
      e.checkVisibility({checkOpacity:true,checkVisibilityCSS:true});
  }
  // A strictly local empty/not-empty bit can protect a caret. No field content leaves this function.
  const emptyEditor=el=>el.isContentEditable ?
    el.textContent.length===0 && !el.querySelector('img,video,[contenteditable=false]') : el.value.length===0;
  let focus;
  const field=document.activeElement;
  if (field && field.matches(editorSelector) && writable(field)) {
    const b=field.getBoundingClientRect();
    const x=Math.max(0,b.x), y=Math.max(0,b.y);
    const w=Math.min(innerWidth,b.right)-x, h=Math.min(innerHeight,b.bottom)-y;
    if (w>=8 && h>=8 && field.contains(document.elementFromPoint(x+w/2,y+h/2))) {
      if (!seen.nodes.has(field)) seen.nodes.set(field,++seen.next);
      const empty=emptyEditor(field);
      focus={node:seen.nodes.get(field),empty,box:[x,y,w,h]};
      if (field.matches('input[type=search],[role=searchbox]')) focus.search=true;
    }
  }
  const nodes=document.querySelectorAll('a[href],button,[role=button],[role=tab],[role=link],'+editorSelector);
  for (let i=0;i<Math.min(nodes.length,12000) && rows.length<96;i++) {
    const el=nodes[i],b=el.getBoundingClientRect();
    const editor=el.matches(editorSelector) && isEditor(el);
    if (b.left<0 || b.top<0 || b.right>innerWidth || b.bottom>innerHeight || b.width<8 || b.height<8 ||
        b.height>innerHeight*.45 || el.matches(':disabled,[aria-disabled=true],a[download]') ||
        (editor ? field===el || !writable(el) : !visible(el))) continue;
    if (el.matches("a") && !/^https?:$/.test(el.protocol)) continue;
    if (el.form && (el.type==="submit" || el.type==="reset")) continue;
    if (el.matches('input:focus,input[readonly],[aria-pressed],[aria-checked]')) continue;
    if (!el.contains(document.elementFromPoint(b.x+b.width/2,b.y+b.height/2))) continue;
    // Never take text, title or descendants from an editable surface.
    if (!editor && el.querySelector('input,textarea,[contenteditable]')) continue;
    const name=clean(el.getAttribute("aria-label") || (editor ?
      el.placeholder || el.getAttribute("aria-placeholder") : el.innerText || el.title));
    if (name.length<2 || name.length>64) continue;
    const section=el.closest('article,li,tr,section,[role=listitem],[role=row],[role=group]');
    const title=section?.querySelector('h1,h2,h3,h4,h5,h6,[role=heading],th');
    const rect=title?.getBoundingClientRect();
    const group=visible(title) && !title.querySelector('input,textarea,[contenteditable]') && rect.top>=0 && rect.bottom<=innerHeight && rect.left>=0 && rect.right<=innerWidth &&
        title.contains(document.elementFromPoint(rect.x+rect.width/2,rect.y+rect.height/2)) ? clean(title.innerText) : "";
    if (!seen.nodes.has(el)) seen.nodes.set(el,++seen.next);
    const role=editor ? (el.matches("input") ? "AXTextField":"AXTextArea") :
      el.matches("a[href],[role=link]")?"AXLink":el.matches("[role=tab]")?"AXTab":"AXButton";
    rows.push({node:seen.nodes.get(el),role,name,group:group.length<=64 && group!==name?group:"",box:[b.x,b.y,b.width,b.height]});
    if (editor) rows[rows.length-1].emptyEditor=emptyEditor(el);
  }
  return {viewport:[innerWidth,innerHeight],rows,focus};
}
