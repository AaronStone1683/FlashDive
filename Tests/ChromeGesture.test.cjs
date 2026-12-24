// node --test Tests/ChromeGesture.test.cjs
// No real browser profile, permission change or website involved.
const test = require("node:test");
const assert = require("node:assert/strict");
const vm = require("node:vm");
const fs = require("node:fs");
const path = require("node:path");
const code = fs.readFileSync(path.join(__dirname, "../Chrome/background.js"), "utf8");

test("request a single site inside the click, allow retry and revoke", async () => {
  const noop = {addListener() {}};
  const tab = {id:1, url:"https://demo.example.org/article"};
  let gesture=false, answer=false, click, badge, requests=0;
  const grants = new Set();
  const chrome = {
    runtime: {onInstalled:noop, onStartup:noop, getManifest:()=>({action:{}}),
      connectNative:()=>({onDisconnect:noop,onMessage:noop})},
    tabs: {onUpdated:noop,onRemoved:noop,get:async()=>tab},
    action: {onClicked:{addListener(fn){click=fn}}, setTitle(){},
      setBadgeText({text}){badge=text}},
    permissions: {
      onRemoved:noop, onAdded:noop,
      getAll:async()=>({origins:[...grants]}),
      contains:async({origins})=>grants.has(origins[0]),
      request:async({origins})=>{
        assert.ok(gesture);
        assert.deepEqual([...origins],["https://demo.example.org/*"]);
        requests++;
        if (answer) grants.add(origins[0]);
        return answer;
      },
      remove:async({origins})=>grants.delete(origins[0])
    }
  };
  vm.runInNewContext(code,{chrome,URL,console});
  async function press() {
    gesture=true;
    const result=click(tab);
    gesture=false;
    await result;
  }
  await press();
  assert.equal(badge,"OFF");
  answer=true;
  await press();
  assert.equal(badge,"ON");
  await press();
  assert.equal(badge,"OFF");
  assert.equal(grants.size,0);
  tab.incognito=true;
  await press();
  assert.equal(requests,2);
});
