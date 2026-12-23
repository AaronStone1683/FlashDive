#!/usr/bin/env node
// Unit-test VM only: no browser, GUI, network, model, dependencies or real input.
// isTrusted below is a fixture value, never a live-run trust assertion.
'use strict';
const fs=require('node:fs'),path=require('node:path'),vm=require('node:vm');
const root=path.resolve(__dirname,'..');
const request=JSON.parse(fs.readFileSync(0,'utf8'));
if(!['A1','B1'].includes(request.task))throw Error('unsupported fixture');
let now=0,seq=0,start=null,ended=false,nextTimerId=0;
const events=[],timers=new Map(),nodes=[];
function matches(node,selector){if(selector==='button')return node.tagName==='BUTTON';if(selector==='.status')return node.className==='status';const m=selector.match(/^(button)?\[data-action(?:="([^"]+)")?\]$/);return !!m&&(!m[1]||node.tagName==='BUTTON')&&node.dataset.action!==undefined&&(!m[2]||node.dataset.action===m[2]);}
class Element {
 constructor(tag){this.tagName=tag.toUpperCase();this.children=[];this.dataset={};this.style={};this.listeners={};this.attrs={};this.className='';this.disabled=false;this.textContent='';nodes.push(this);}
 appendChild(child){this.children.push(child);return child;}
 setAttribute(key,value){this.attrs[key]=String(value);}
 addEventListener(type,fn){(this.listeners[type]??=[]).push(fn);}
 querySelectorAll(selector){const found=[];for(const child of this.children){if(matches(child,selector))found.push(child);found.push(...child.querySelectorAll(selector));}return found;}
 querySelector(selector){return this.querySelectorAll(selector)[0]||null;}
 getContext(){return new Proxy({}, {get:(obj,key)=>obj[key]??(()=>{}),set:(obj,key,value)=>(obj[key]=value,true)});}
 dispatch(type,event){for(const fn of this.listeners[type]||[])fn({...event,type,target:this,preventDefault(){}});}
}
const document=new Element('document');
document.createElement=tag=>new Element(tag);
document.getElementById=id=>nodes.find(n=>n.id===id)||null;
function add(tag,id){const n=new Element(tag);n.id=id;document.appendChild(n);return n;}
for(const id of ['clock','status','score','lines','locks','next','endnote','jobs','counts','stage','notice'])add('div',id);
add('canvas','board');
if(request.task==='A1')for(const action of ['rotate','left','right','down','drop']){const b=add('button',action);b.dataset.action=action;b.disabled=true;}
function emit(kind,data={}){events.push({kind,data:JSON.parse(JSON.stringify(data)),seq:++seq,t:now,server_ns:1000000000000+now*1000000});}
const Bench={seed:request.seed??17,id:request.task,runId:'unit-only',emit,elapsed:()=>now,onStart:fn=>{start=fn;},onCommand:()=>{},finish:data=>{if(!ended){ended=true;emit('scene_end',data);}}};
const sandbox={document,Bench,console,setInterval:(fn,interval)=>{const id=++nextTimerId;timers.set(id,{fn,interval,next:now+interval});return id;},clearInterval:id=>timers.delete(id)};
const html=fs.readFileSync(path.join(root,'scenarios',request.task+'.html'),'utf8');
const scripts=[...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)].filter(m=>! /\bsrc\s*=/.test(m[1]));
emit('runtime_ready',{task:request.task});
vm.runInNewContext(scripts.map(m=>m[2]).join('\n'),sandbox,{filename:request.task+'.inline.js'});
if(!start)throw Error('missing start callback');
emit('start',{task:request.task,seed:Bench.seed,visibility:'visible',viewport:[1400,760]});start();
function until(at){while(true){const due=Math.min(...[...timers.values()].map(t=>t.next));if(due>at||!Number.isFinite(due))break;now=due;for(const [id,timer] of [...timers])if(timer.next===due){timer.next+=timer.interval;timer.fn();}}now=at;}
for(const action of request.actions||[]){until(action.at_ms);const trusted=action.trusted!==false;const keymap={left:'ArrowLeft',right:'ArrowRight',rotate:'ArrowUp',down:'ArrowDown',drop:'Space'};
 if(request.task==='A1'&&action.input?.kind!=='pointer')document.dispatch('keydown',{isTrusted:trusted,code:keymap[action.action]});
 else {const button=request.task==='A1'?nodes.find(n=>n.tagName==='BUTTON'&&n.dataset.action===action.action):document.getElementById(action.job_id).querySelector(`[data-action="${action.action}"]`);if(!button)throw Error('missing fixture button');button.dispatch('click',{isTrusted:trusted,detail:1,clientX:action.input?.x??100,clientY:action.input?.y??100,button:0});}
}
until(request.task==='A1'?30000:40000);
process.stdout.write(JSON.stringify(events));
