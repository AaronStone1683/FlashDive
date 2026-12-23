/* Shared observer transport. Never selects/clicks/solves the scene for the agent. */
(()=>{'use strict';
 const p=new URLSearchParams(location.search),runId=p.get('run'),seed=Number(p.get('seed')||17),id=location.pathname.split('/').pop();
 let seq=0,startAt=null,ended=false,started=false,after=0,queue=[],busy=false,failures=0;
 const starters=[],commands=[];
 let clockOffset=null,clockUncertainty=null;
 async function calibrate(){
  let best=null;
  for(let i=0;i<3;i++){
   const before=performance.now(),r=await fetch('/api/clock');if(!r.ok)throw Error('clock sync failed');
   const v=await r.json(),after=performance.now(),rtt=after-before;
   const sample={offset_ns:v.monotonic_ns-((before+after)/2)*1e6,uncertainty_ms:rtt/2};
   if(best===null||sample.uncertainty_ms<best.uncertainty_ms)best=sample;
  }
  clockOffset=best.offset_ns;clockUncertainty=best.uncertainty_ms;
  emit('clock_sync',{...best,method:'best-of-three local HTTP RTT midpoint'});
 }
 let clockReady;
 const warning=document.createElement('div');warning.id='bench-transport-warning';
 Object.assign(warning.style,{position:'fixed',bottom:'0',left:'0',zIndex:99999,background:'#a00000',color:'white',padding:'8px',display:'none'});
 addEventListener('DOMContentLoaded',()=>document.body.appendChild(warning));
 function emit(kind,data={}){queue.push({kind,data,t:startAt===null?0:Math.max(0,performance.now()-startAt),seq:++seq});flush();}
 async function flush(){
  if(busy||!queue.length||!runId)return;busy=true;
  const batch=queue.slice(0,40);
  try{const r=await fetch('/api/event',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({run:runId,events:batch})});if(!r.ok)throw Error('event HTTP '+r.status);const ack=await r.json();queue=queue.filter(e=>e.seq>ack.ack);failures=0;warning.style.display='none';}
  catch(e){failures++;warning.textContent='评测记录连接异常：此轮不能判为有效成绩';warning.style.display='block';}
  finally{busy=false;if(queue.length)setTimeout(flush,failures?Math.min(5000,250*2**Math.min(5,failures)):0);}
 }
 async function poll(){
  try{const r=await fetch('/api/poll?run='+encodeURIComponent(runId)+'&after='+after);if(!r.ok)throw Error('poll failed');const payload=await r.json();
   for(const c of payload.commands){after=c.index;
    if(c.type==='start'&&!started){await clockReady;if(clockOffset===null)throw Error('clock unavailable');started=true;startAt=performance.now();emit('start',{task:id,seed,visibility:document.visibilityState,viewport:[innerWidth,innerHeight],start_monotonic_ns:Math.round(startAt*1e6+clockOffset),clock_uncertainty_ms:clockUncertainty});for(const f of starters)f(c);}
    else{emit('command_received',{command:c});for(const f of commands)f(c);}
   }
  }catch(e){/* event transport is the persistent visible failure channel */}
  setTimeout(poll,200);
 }
 window.Bench=Object.freeze({id,runId,seed,emit,elapsed:()=>startAt===null?0:Math.max(0,performance.now()-startAt),
  onStart:fn=>{starters.push(fn);if(started)fn({type:'start'});},onCommand:fn=>commands.push(fn),
  finish:(data={})=>{if(ended)return;ended=true;emit('scene_end',data);},
  flush:()=>flush()});
 addEventListener('error',e=>emit('runtime_error',{message:String(e.message).slice(0,300)}));
 addEventListener('unhandledrejection',e=>emit('runtime_error',{message:String(e.reason).slice(0,300)}));
 document.addEventListener('visibilitychange',()=>emit('visibility',{state:document.visibilityState}));
 addEventListener('resize',()=>emit('viewport',{width:innerWidth,height:innerHeight}));
 for(const type of ['pointerdown','pointerup','keydown'])document.addEventListener(type,e=>emit('raw_input',{type,trusted:e.isTrusted,x:e.clientX??null,y:e.clientY??null,key:e.key||null,tag:e.target?.tagName||null}),true);
 emit('runtime_ready',{task:id,seed,viewport:[innerWidth,innerHeight],visibility:document.visibilityState,userAgent:navigator.userAgent});
 clockReady=calibrate().catch(e=>{emit('runtime_error',{message:String(e)});});
 poll();setInterval(flush,1000);
})();
