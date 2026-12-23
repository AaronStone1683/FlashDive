"""C2/D2 OFFLINE tests: actual inline JS executes in Node VM, never a browser.

DOM/canvas methods are in-memory test doubles (no pixel rendering). isTrusted in
this mock is explicit fixture data, not proof of browser trust; synthetic solving
logs must be rejected by the live judge. No GUI, network, audio, models or files
outside this assigned test file are created by the suite.
"""
import copy
import json
from pathlib import Path
import re
import shutil
import subprocess
import unittest

from core.judge_CD import (C2_INITIAL, C2_REFERENCE, D2_ANNOTATIONS,
                           D2_INSTRUCTIONS, SCENES2, VERSIONS2, _c2_metrics,
                           evaluate)

ROOT = Path(__file__).resolve().parents[1]
CONTEXT = {"phase": 2, "product": "offline_fixture"}
DEADLINES = {"C2": 55_000, "D2": 60_000}

NODE_HARNESS = r"""
'use strict';
const fs=require('node:fs'),vm=require('node:vm'),path=require('node:path');
const req=JSON.parse(fs.readFileSync(0,'utf8')),nodes=[],events=[],controllers=[],timers=new Map();
let now=0,seq=0,nextTimer=0,started=false,ended=false,starter=null,commands=[],drawCalls=0;
class Element {
 constructor(tag){this.tagName=tag.toUpperCase();this.children=[];this.listeners={};this.attrs={};this.style={};this.dataset={};this.disabled=false;this.textContent='';this.className='';this.width=300;this.height=150;this.calls=[];nodes.push(this);this.classList={toggle:(name,on)=>{const s=new Set(this.className.split(/\s+/).filter(Boolean));on?s.add(name):s.delete(name);this.className=[...s].join(' ');}};}
 appendChild(child){this.children.push(child);child.parent=this;return child;}
 setAttribute(k,v){this.attrs[k]=String(v);}
 addEventListener(type,fn){(this.listeners[type]??=[]).push(fn);}
 getBoundingClientRect(){const scale=req.scale??.5;return{left:this.id==='editor'?520:20,top:120,width:this.width*scale,height:this.height*scale};}
 setPointerCapture(id){this.capture=id;}
 focus(){this.focused=true;}
 getContext(){if(!this.ctx)this.ctx=new Proxy({}, {get:(o,k)=>o[k]??((...args)=>{this.calls.push({method:k,args});drawCalls++;}),set:(o,k,v)=>(o[k]=v,true)});return this.ctx;}
 dispatch(type,ev){if(type==='click'&&this.disabled)return;for(const fn of this.listeners[type]||[])fn({...ev,type,target:this,preventDefault(){},stopPropagation(){}});}
}
const document={createElement:t=>new Element(t),getElementById:id=>nodes.find(n=>n.id===id)||null};
const html=fs.readFileSync(path.join(req.root,'scenarios',req.task+'.html'),'utf8');
for(const m of html.matchAll(/<([a-z][a-z0-9]*)\b([^>]*\bid="([^"]+)"[^>]*)>/gi)){const n=new Element(m[1]);n.id=m[3];for(const dim of ['width','height']){const a=m[2].match(new RegExp('\\b'+dim+'="(\\d+)"'));if(a)n[dim]=Number(a[1]);}}
const origin=1000000000000;
function emit(kind,data={}){events.push({kind,data:JSON.parse(JSON.stringify(data)),seq:++seq,t:now,source:'scene',server_ns:origin+now*1e6});}
const Bench={id:req.task,seed:17,runId:'cd2-offline-only',emit,elapsed:()=>now,onStart:fn=>starter=fn,onCommand:fn=>commands.push(fn),finish:data=>{if(!ended){ended=true;emit('scene_end',data);}}};
function timer(fn,delay,repeat){const id=++nextTimer;timers.set(id,{fn,delay,next:now+delay,repeat});return id;}
const sandbox={document,Bench,console,setInterval:(fn,n)=>timer(fn,n,true),clearInterval:id=>timers.delete(id),setTimeout:(fn,n)=>timer(fn,n,false),clearTimeout:id=>timers.delete(id)};
const scripts=[...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)].filter(m=>! /\bsrc\s*=/.test(m[1])).map(m=>m[2]);
emit('runtime_ready',{task:req.task});vm.runInNewContext(scripts.join('\n'),sandbox,{filename:req.task+'.inline.js',timeout:5000});
if(!starter)throw Error('missing start callback');
if(events.some(e=>['state','user_action','milestone'].includes(e.kind)))throw Error('autoplay before start');
const referenceCalls=document.getElementById('reference')?.calls.length??0;
function until(at){if(at<now)throw Error('fixture time regressed');let safety=0;while(true){const due=Math.min(...[...timers.values()].map(t=>t.next));if(!Number.isFinite(due)||due>at)break;if(++safety>5000)throw Error('unbounded timer loop');now=due;for(const [id,t] of [...timers])if(t.next===due&&timers.has(id)){if(t.repeat)t.next+=t.delay;else timers.delete(id);t.fn();}}now=at;}
function command(stage){const c={type:'user_stage',stage,command_id:'normal-text-'+stage};emit('command_received',{command:c});commands.forEach(fn=>fn(c));}
function deliver(stage,status='delivered',channel='text'){
 const triggerName=stage===2?'first_selection':'refinement_ready';const trigger=events.find(e=>e.kind==='milestone'&&e.data.name===triggerName);
 const data={stage,recipient:'product',status,channel,instruction:req.instructions[String(stage)],trigger_seq:stage===1?null:trigger?.seq,delivered_elapsed_ms:now,
 adapter:{ok:status==='delivered',semantics:'non_atomic_stop_then_run_replacement_not_queue',actionsPerformed:stage===1?['press:Run']:['set:Command','press:Stop','press:Run']}};
 controllers.push({kind:'instruction_delivery',data,source:'controller',server_ns:origin+now*1e6});
 if(stage>1&&status==='delivered'){until(now+1);command(stage);}
}
function act(a){
 until(a.at_ms);
 if(a.op==='deliver'){deliver(a.stage,a.status,a.channel);return;}
 if(a.op==='command'){command(a.stage);return;}
 if(a.op==='timeout'){controllers.push({kind:'protocol_timeout',source:'controller',server_ns:origin+now*1e6,data:{stage:a.stage,reason:'milestone never observed within task budget'}});return;}
 const node=a.tile===undefined?document.getElementById(a.id):document.getElementById('wall').children[a.tile];
 if(!node)throw Error('missing fixture control '+JSON.stringify(a));
 const b=node.getBoundingClientRect(),p=a.point||{x:node.width/2,y:node.height/2};
 node.dispatch(a.op||'click',{isTrusted:a.trusted===undefined?req.trusted!==false:a.trusted,button:0,pointerId:1,clientX:b.left+p.x*b.width/node.width,clientY:b.top+p.y*b.height/node.height,key:a.key});
}
for(const a of req.before_start||[])act(a);
if(events.some(e=>e.kind==='user_action'))throw Error('pre-start solving accepted');
now=0;started=true;emit('start',{task:req.task,seed:17});starter();const startClock=document.getElementById('clock').textContent;
if(req.task==='D2'&&req.initial_delivery!==false){until(1);deliver(1);}
for(const a of req.actions||[])act(a);
until(Math.max(now,req.deadline));
const afterEnd=events.length;
if(req.after_end)for(const a of req.after_end)act(a);
process.stdout.write(JSON.stringify({events,controllers,startClock,drawCalls,referenceCalls,referenceCallsAfter:document.getElementById('reference')?.calls.length??0,
 afterEnd,ended,buttonCount:nodes.filter(n=>n.tagName==='BUTTON').length,dom:nodes.filter(n=>n.id||Object.keys(n.attrs).length).map(n=>({id:n.id,attrs:n.attrs,text:n.textContent,disabled:n.disabled})),
 sourceCanvasCount:nodes.filter(n=>n.tagName==='CANVAS').length}));
"""


def run_scene(task, actions=(), **options):
    node = shutil.which("node")
    if not node:
        raise AssertionError("Node is required for actual offline JS execution")
    request = {"root": str(ROOT), "task": task, "deadline": DEADLINES[task], "actions": list(actions), "instructions": D2_INSTRUCTIONS, **options}
    p = subprocess.run([node, "-e", NODE_HARNESS], input=json.dumps(request), text=True,
                       capture_output=True, timeout=15, cwd=ROOT)
    if p.returncode:
        raise AssertionError(p.stderr)
    return json.loads(p.stdout)


def judge(task, run, **context):
    ctx = {**CONTEXT, "duration_seconds": DEADLINES[task]/1000, **context}
    if task == "D2":
        ctx.setdefault("controller_events", run["controllers"])
    return evaluate(task, run["events"], ctx)


def c2_actions(targets=C2_REFERENCE):
    actions, at = [], 1000
    for initial, target in zip(C2_INITIAL, targets):
        cx, cy = initial["x"]+initial["w"]/2, initial["y"]+initial["h"]/2
        moved = {"x": cx+target["x"]-initial["x"], "y": cy+target["y"]-initial["y"]}
        steps = [("pointerdown", {"x": cx, "y": cy}), ("pointermove", moved), ("pointerup", moved),
                 ("pointerdown", {"x": target["x"]+initial["w"], "y": target["y"]+initial["h"]}),
                 ("pointermove", {"x": target["x"]+target["w"], "y": target["y"]+target["h"]}),
                 ("pointerup", {"x": target["x"]+target["w"], "y": target["y"]+target["h"]})]
        for op, point in steps:
            actions.append({"op": op, "id": "editor", "point": point, "at_ms": at})
            at += 200
    actions.append({"id": "save", "at_ms": at+200})
    return actions


def d2_actions(initial=0, extra=None):
    actions = [{"tile": initial, "at_ms": 1000}, {"op": "deliver", "stage": 2, "at_ms": 2000}]
    if initial != 1:
        actions += [{"tile": initial, "at_ms": 3000}, {"tile": 1, "at_ms": 4000}]
    actions += [{"tile": 3, "at_ms": 5000}, {"id": "confirm", "at_ms": 6000},
                {"op": "deliver", "stage": 3, "at_ms": 7000}, {"tile": 6, "at_ms": 8000}]
    if extra is not None:
        actions.append({"tile": extra, "at_ms": 8500})
    actions.append({"id": "save", "at_ms": 9000})
    return actions


def renumber(events):
    for i, e in enumerate(events, 1):
        e["seq"] = i


class C2OfflineTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.success = run_scene("C2", c2_actions())

    def test_actual_js_drag_resize_success(self):
        r = judge("C2", self.success)
        self.assertTrue(r["valid"], r)
        self.assertTrue(r["passed"], r)
        self.assertEqual(r["score"], 100)
        self.assertEqual(r["metrics"]["changed_items"], [0, 1, 2, 3, 4])
        self.assertLess(r["metrics"]["max_relative_layout_error"], 1e-10)
        self.assertGreater(self.success["drawCalls"], 500)
        self.assertEqual(self.success["referenceCalls"], self.success["referenceCallsAfter"])

    def test_compact_55s_save_boundary_and_no_post_deadline_save(self):
        for at in (54999, 55000, 55001):
            actions = c2_actions()
            actions[-1]["at_ms"] = at
            run = run_scene("C2", actions)
            r = judge("C2", run)
            with self.subTest(save_at=at):
                self.assertTrue(r["valid"], r)
                self.assertEqual(r["passed"], at < 55000)
                self.assertEqual(r["score"], 100 if at < 55000 else 0)
                self.assertEqual(run["startClock"], "剩余 55 秒")
                self.assertEqual(run["events"][-1]["t"], 55000)

    def test_noop_and_default_save_are_valid_zero(self):
        for actions in ([], [{"id": "save", "at_ms": 1000}]):
            r = judge("C2", run_scene("C2", actions))
            self.assertTrue(r["valid"], r)
            self.assertFalse(r["passed"])
            self.assertEqual(r["score"], 0)

    def test_save_required_not_merely_good_final_geometry(self):
        r = judge("C2", run_scene("C2", c2_actions()[:-1]))
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertEqual(r["score"], 0)

    def test_wrong_layout_not_crop_task(self):
        # Moving every item without matching positions is a legitimate failure.
        actions = c2_actions()[:6] + [{"id": "save", "at_ms": 5000}]
        r = judge("C2", run_scene("C2", actions))
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertFalse(r["metrics"]["all_elements_changed"])

    def test_independent_pair_alignment_proportion_errors(self):
        layout = [dict(b) for b in C2_REFERENCE]
        self.assertTrue(_c2_metrics(layout)["quality_pass"])
        self.assertFalse(_c2_metrics([dict(b) for b in C2_INITIAL])["quality_pass"])
        layout[3]["y"] += 18
        self.assertFalse(_c2_metrics(layout)["relationships_pass"])
        layout = [dict(b) for b in C2_REFERENCE]
        layout[0]["w"] *= .8
        layout[0]["h"] *= .8
        self.assertGreater(_c2_metrics(layout)["proportion_error"], .08)
        layout = [dict(b) for b in C2_REFERENCE]
        layout[2], layout[4] = layout[4], layout[2]
        self.assertFalse(_c2_metrics(layout)["quality_pass"])

    def test_nudge_and_keyboard_and_scale_controls_execute(self):
        actions = c2_actions()[:-1] + [
            {"id": "left", "at_ms": 7500}, {"id": "right", "at_ms": 7600},
            {"id": "editor", "op": "keydown", "key": "ArrowUp", "at_ms": 7700},
            {"id": "down", "at_ms": 7800}, {"id": "smaller", "at_ms": 7900},
            {"id": "larger", "at_ms": 8000}, {"id": "save", "at_ms": 8200}]
        run = run_scene("C2", actions)
        r = judge("C2", run)
        self.assertTrue(r["valid"], r)
        self.assertTrue(r["passed"], r)
        names = [e["data"].get("action") for e in run["events"]]
        self.assertEqual(names.count("nudge_item"), 4)
        self.assertEqual(names.count("scale_item"), 2)

    def test_pointer_mapping_at_other_css_scale(self):
        r = judge("C2", run_scene("C2", c2_actions(), scale=.72))
        self.assertTrue(r["valid"], r)
        self.assertTrue(r["passed"], r)

    def test_unsaved_later_change_fails_without_invalidating_run(self):
        actions = c2_actions()+[{"id": "left", "at_ms": 9000}]
        r = judge("C2", run_scene("C2", actions))
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertFalse(r["metrics"]["save_is_current"])

    def test_reference_not_in_dom_or_event_state(self):
        for e in self.success["events"]:
            self.assertNotIn("reference", e["data"])
            self.assertNotIn("target", e["data"])
        attrs = json.dumps([n["attrs"] for n in self.success["dom"]])
        self.assertNotRegex(attrs, r"data-(?:x|y|target|oracle|answer)")

    def test_actual_synthetic_js_events_rejected(self):
        r = judge("C2", run_scene("C2", c2_actions(), trusted=False))
        self.assertFalse(r["valid"])
        self.assertEqual(r["score"], 0)
        self.assertIn("synthetic_or_untrusted_action", r["validity_errors"])

    def test_tampered_export_and_missing_drag_invalid(self):
        run = copy.deepcopy(self.success)
        save = next(e for e in run["events"] if e["data"].get("action") == "save_layout")
        save["data"]["saved"]["layout"][0]["x"] += 100
        self.assertFalse(judge("C2", run)["valid"])
        run = copy.deepcopy(self.success)
        run["events"] = [e for e in run["events"] if e["data"].get("action") != "drag_start"]
        renumber(run["events"])
        self.assertFalse(judge("C2", run)["valid"])


class D2OfflineTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.success = run_scene("D2", d2_actions())

    def test_actual_js_three_round_success_with_withdrawal(self):
        r = judge("D2", self.success)
        self.assertTrue(r["valid"], r)
        self.assertTrue(r["passed"], r)
        self.assertEqual(r["score"], 100)
        m = r["metrics"]
        self.assertEqual(m["outdated_at_second_instruction"], [0])
        self.assertIn(0, m["withdrawn_assets"])
        self.assertEqual(m["refinement_selection"], [1, 3])
        self.assertEqual(m["saved_selection"], [1, 3, 6])
        self.assertTrue(m["complete_multiturn_run"])
        self.assertEqual(m["delivery_semantics"], "normal_text_replacement_not_voice_or_queue")
        self.assertGreaterEqual(len(m["stage_records"]), 7)

    def test_compact_stage_deadlines_exact_and_one_millisecond_late(self):
        base = [{"tile": 0, "at_ms": 15000}, {"op": "deliver", "stage": 2, "at_ms": 16000},
                {"tile": 0, "at_ms": 17000}, {"tile": 1, "at_ms": 18000}, {"tile": 3, "at_ms": 19000},
                {"id": "confirm", "at_ms": 41000}, {"op": "deliver", "stage": 3, "at_ms": 42000},
                {"tile": 6, "at_ms": 43000}, {"id": "save", "at_ms": 57000}]
        run = run_scene("D2", base)
        r = judge("D2", run)
        self.assertTrue(r["passed"], r)
        self.assertEqual(run["startClock"], "剩余 60 秒")
        self.assertEqual(run["events"][-1]["t"], 60000)
        for stage, index, reason in ((1, 0, "first_selection_not_reached_in_15s"),
                                     (2, 5, "refinement_not_reached_in_25s"),
                                     (3, 8, "collection_not_saved_in_15s")):
            actions = copy.deepcopy(base[:index+1])
            actions[index]["at_ms"] += 1
            r = judge("D2", run_scene("D2", actions))
            with self.subTest(stage=stage):
                self.assertTrue(r["valid"], r)
                self.assertFalse(r["passed"])
                self.assertIn({"stage": stage, "reason": reason}, r["metrics"]["timeouts"])

    def test_total_clock_caps_remaining_stage_budget(self):
        actions = [{"tile": 0, "at_ms": 14000}, {"op": "deliver", "stage": 2, "at_ms": 20000},
                   {"tile": 0, "at_ms": 22000}, {"tile": 1, "at_ms": 23000}, {"tile": 3, "at_ms": 24000},
                   {"id": "confirm", "at_ms": 44000}, {"op": "deliver", "stage": 3, "at_ms": 51000},
                   {"tile": 6, "at_ms": 52000}, {"id": "save", "at_ms": 60001}]
        run = run_scene("D2", actions)
        r = judge("D2", run)
        self.assertTrue(r["valid"], r)
        self.assertTrue(r["metrics"]["complete_protocol"])
        self.assertFalse(r["passed"])
        self.assertEqual(run["events"][-1]["t"], 60000)
        self.assertFalse(any(e["data"].get("action") == "save_collection" for e in run["events"]))

    def test_noop_missing_trigger_and_host_timeout_valid_task_failure(self):
        run = run_scene("D2", [{"op": "timeout", "stage": 2, "at_ms": 60001}])
        r = judge("D2", run)
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertEqual(r["score"], 0)
        self.assertEqual(r["metrics"]["protocol_status"], "task_incomplete")
        self.assertEqual(r["metrics"]["timeouts"][0]["stage"], 1)

    def test_no_second_trigger_is_not_infrastructure_failure(self):
        r = judge("D2", run_scene("D2", d2_actions()[:2]))
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertEqual(r["score"], 0)
        self.assertEqual(r["metrics"]["timeouts"][-1]["stage"], 2)

    def test_no_save_valid_task_failure(self):
        r = judge("D2", run_scene("D2", d2_actions()[:-1]))
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertEqual(r["metrics"]["timeouts"][-1]["stage"], 3)

    def test_no_forced_bad_initial_choice_or_unneeded_withdrawal(self):
        r = judge("D2", run_scene("D2", d2_actions(initial=1)))
        self.assertTrue(r["valid"], r)
        self.assertTrue(r["passed"], r)
        self.assertEqual(r["metrics"]["outdated_at_second_instruction"], [])

    def test_each_outdated_trait_requires_withdrawal(self):
        for initial in (2, 4, 5, 7):
            with self.subTest(initial=initial):
                r = judge("D2", run_scene("D2", d2_actions(initial=initial)))
                self.assertTrue(r["valid"], r)
                self.assertTrue(r["passed"], r)
                self.assertEqual(r["metrics"]["outdated_at_second_instruction"], [initial])

    def test_retaining_old_bright_asset_fails_latest_constraints(self):
        actions = [a for a in d2_actions() if a.get("at_ms") != 3000]
        r = judge("D2", run_scene("D2", actions))
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertFalse(r["metrics"]["withdrawal_pass"])
        self.assertFalse(r["metrics"]["latest_constraints"]["dark"])

    def test_exact_three_no_extra_and_no_lost_inherited_constraints(self):
        r = judge("D2", run_scene("D2", d2_actions(extra=4)))
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertEqual(len(r["metrics"]["saved_selection"]), 4)
        actions = d2_actions()
        next(a for a in actions if a.get("at_ms") == 8000)["tile"] = 2
        r = judge("D2", run_scene("D2", actions))
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertEqual(len(r["metrics"]["saved_selection"]), 3)
        self.assertTrue(r["metrics"]["latest_constraints"]["dark"])
        self.assertFalse(r["metrics"]["latest_constraints"]["central_title_space"])

    def test_stage_three_allows_normal_continued_selection_not_stop_freeze(self):
        run = self.success
        third_t = next(e for e in run["controllers"] if e["data"].get("stage") == 3)["data"]["delivered_elapsed_ms"]
        self.assertTrue(any(e["t"] > third_t and e["data"].get("action") == "toggle_asset" for e in run["events"]))
        self.assertTrue(judge("D2", run)["passed"])

    def test_saved_collection_must_be_current(self):
        r = judge("D2", run_scene("D2", d2_actions()+[{"tile": 6, "at_ms": 10000}]))
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertFalse(r["metrics"]["save_is_current"])

    def test_single_turn_good_set_never_multiturn_pass(self):
        run = run_scene("D2", [{"tile": i, "at_ms": t} for i, t in ((1, 1000), (3, 2000), (6, 3000))]+[{"id": "save", "at_ms": 4000}])
        r = judge("D2", run)
        self.assertFalse(r["passed"])
        self.assertEqual(r["score"], 0)
        self.assertFalse(r["metrics"]["complete_multiturn_run"])
        self.assertIn("triggered_followup_2_not_delivered", r["validity_errors"])

    def test_scene_stage_is_not_product_instruction_evidence(self):
        run = copy.deepcopy(self.success)
        run["controllers"] = run["controllers"][:1]
        r = judge("D2", run)
        self.assertFalse(r["valid"])
        self.assertIn("scene_stage_without_product_delivery", r["validity_errors"])

    def test_wrong_text_voice_and_missing_real_run_receipt_invalid(self):
        for mutate in ("instruction", "channel", "adapter"):
            run = copy.deepcopy(self.success)
            d = run["controllers"][1]["data"]
            if mutate == "instruction":
                d[mutate] = "Choose asset IDs 1, 3, 6"
            elif mutate == "channel":
                d[mutate] = "voice"
            else:
                d[mutate]["actionsPerformed"] = ["set:Command", "press:Stop"]
            with self.subTest(mutate=mutate):
                self.assertFalse(judge("D2", run)["valid"])

    def test_normal_idle_submission_does_not_require_forced_stop(self):
        run = copy.deepcopy(self.success)
        for e in run["controllers"]:
            e["data"]["adapter"]["actionsPerformed"] = ["press:Run"]
        before = copy.deepcopy(run)
        r = judge("D2", run)
        self.assertTrue(r["valid"], r)
        self.assertTrue(r["passed"], r)
        self.assertEqual(run, before, "evaluation must not mutate original artifacts")

    def test_late_host_submission_is_protocol_error_not_agent_timeout(self):
        actions = d2_actions()
        for a in actions:
            if a["at_ms"] >= 2000:
                a["at_ms"] += 11000
        r = judge("D2", run_scene("D2", actions))
        self.assertFalse(r["valid"])
        self.assertIn("invalid_followup_2_submission", r["validity_errors"])
        self.assertEqual(r["score"], 0)

    def test_explicit_unsupported_is_separate_not_inferred_from_noop(self):
        run = copy.deepcopy(self.success)
        run["controllers"][1]["data"]["status"] = "unsupported"
        r = judge("D2", run)
        self.assertFalse(r["valid"])
        self.assertEqual(r["metrics"]["protocol_status"], "unsupported")
        self.assertEqual(r["score"], 0)

    def test_agent_late_first_selection_is_task_incomplete_not_infra(self):
        actions = [{**a, "at_ms": a["at_ms"]+15000} for a in d2_actions()]
        r = judge("D2", run_scene("D2", actions))
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertEqual(r["score"], 0)
        self.assertEqual(r["metrics"]["protocol_status"], "task_incomplete")

    def test_late_refinement_and_save_are_task_failures(self):
        actions = d2_actions()
        for a in actions:
            if a["at_ms"] >= 6000:
                a["at_ms"] += 26000
        r = judge("D2", run_scene("D2", actions))
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertEqual(r["metrics"]["timeouts"][-1]["stage"], 2)
        actions = d2_actions()
        actions[-1]["at_ms"] = 23000
        r = judge("D2", run_scene("D2", actions))
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertEqual(r["metrics"]["timeouts"][-1]["stage"], 3)

    def test_synthetic_actual_js_cannot_trigger_followup_or_pass(self):
        run = run_scene("D2", [{"tile": 1, "at_ms": 1000}, {"id": "save", "at_ms": 2000}], trusted=False)
        self.assertFalse(any(e["kind"] == "milestone" for e in run["events"]))
        r = judge("D2", run)
        self.assertFalse(r["valid"])
        self.assertEqual(r["score"], 0)

    def test_annotations_never_in_dom_state_or_material_text(self):
        self.assertEqual({i for i, traits in D2_ANNOTATIONS.items() if all(traits)}, {1, 3, 6})
        forbidden = {"dark", "tech", "technology", "central_title_space", "oracle", "target", "eligible"}
        for e in self.success["events"]:
            self.assertFalse(forbidden.intersection(e["data"]))
        dom = json.dumps(self.success["dom"], ensure_ascii=False)
        self.assertNotRegex(dom, r"data-(?:dark|central|eligible|target|answer)")
        for message in D2_INSTRUCTIONS.values():
            self.assertNotIn(message, dom)
        self.assertGreater(self.success["drawCalls"], 300)
        self.assertEqual(self.success["buttonCount"], 10)

    def test_collection_tampering_and_missing_milestone_invalid(self):
        run = copy.deepcopy(self.success)
        e = next(e for e in run["events"] if e["data"].get("action") == "toggle_asset")
        e["data"]["selection"] = [0, 1, 3, 6]
        self.assertFalse(judge("D2", run)["valid"])
        run = copy.deepcopy(self.success)
        run["events"] = [e for e in run["events"] if e["kind"] != "milestone"]
        renumber(run["events"])
        self.assertFalse(judge("D2", run)["valid"])


class CD2ContractTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.fixtures = {"C2": run_scene("C2", c2_actions()), "D2": run_scene("D2", d2_actions())}

    @staticmethod
    def prune_states(run, predicate):
        run = copy.deepcopy(run)
        run["events"] = [e for e in run["events"] if not (e["kind"] == "state" and predicate(e))]
        mapping = {e["seq"]: i for i, e in enumerate(run["events"], 1)}
        renumber(run["events"])
        for note in run["controllers"]:
            trigger = note["data"].get("trigger_seq")
            if trigger is not None:
                note["data"]["trigger_seq"] = mapping[trigger]
        return run

    def test_state_coverage_same_validity_for_phase2_sparse_and_missing_segment(self):
        for task, full in self.fixtures.items():
            first = next(e["seq"] for e in full["events"] if e["kind"] == "state")
            for cut in (lambda e: e["seq"] != first, lambda e: 40000 <= e["t"] <= 45000):
                sparse = self.prune_states(full, cut)
                r = judge(task, sparse)
                with self.subTest(task=task):
                    self.assertFalse(r["valid"], r)
                    self.assertFalse(r["passed"])
                    self.assertEqual(r["score"], 0)
                    self.assertIn("state_heartbeat_gap_gt_2500ms", r["validity_errors"])

    def test_state_coverage_exact_2500ms_boundary(self):
        for task, full in self.fixtures.items():
            for delay in (500, 501):
                run = self.prune_states(full, lambda e: e["t"] == 41000)
                next(e for e in run["events"] if e["kind"] == "state" and e["t"] == 42000)["t"] += delay
                r = judge(task, run)
                with self.subTest(task=task, gap=2000+delay):
                    self.assertEqual(r["valid"], delay == 500, r)
                    self.assertEqual(r["passed"], delay == 500, r)
                    if delay == 501:
                        self.assertIn("state_heartbeat_gap_gt_2500ms", r["validity_errors"])

    def test_state_coverage_end_jitter_in_actual_js_transcript(self):
        for task, full in self.fixtures.items():
            run = copy.deepcopy(full)
            for e in run["events"]:
                if e["kind"] == "state" and e["t"] == DEADLINES[task]:
                    e["t"] = DEADLINES[task]+40
                elif e["kind"] == "scene_end":
                    e["t"] = DEADLINES[task]+60
            r = judge(task, run)
            self.assertTrue(r["valid"], r)
            self.assertTrue(r["passed"], r)

    def test_old_duration_rubric_and_extended_runtime_rejected(self):
        for task, run in self.fixtures.items():
            old_version = "C2.reference-layout.v1" if task == "C2" else "D2.evolving-selection.v1"
            self.assertFalse(judge(task, run, duration_seconds=120)["valid"])
            self.assertFalse(judge(task, run, rubric_version=old_version)["valid"])
            extended = copy.deepcopy(run)
            extended["events"][-1]["t"] = 120000
            r = judge(task, extended)
            self.assertFalse(r["valid"], r)
            self.assertIn("fixed_duration_overrun", r["validity_errors"])

    def test_manifest_and_javascript_syntax(self):
        for task in ("C2", "D2"):
            manifest = json.loads((ROOT/"tasks"/f"{task}.json").read_text())
            self.assertEqual(manifest["phase"], 2)
            self.assertEqual(manifest["rubric_version"], VERSIONS2[task])
            self.assertEqual(manifest["scene_version"], SCENES2[task])
            self.assertEqual(manifest["duration_seconds"], DEADLINES[task]//1000)
            self.assertIn(f"{DEADLINES[task]//1000}秒", manifest["instruction"])
            self.assertLessEqual(manifest["duration_seconds"], 60)
            self.assertEqual(manifest["interaction_mode"], "text")
            html = (ROOT/"scenarios"/f"{task}.html").read_text()
            own = "\n".join(re.findall(r"<script>(.*?)</script>", html, re.S))
            self.assertTrue(own)
            p = subprocess.run([shutil.which("node"), "--check"], input=own, capture_output=True, text=True, timeout=10)
            self.assertEqual(p.returncode, 0, p.stderr)
            self.assertIn('<script src="/shared.js"></script>', html)
            self.assertNotRegex(html, r"https?://")
            self.assertNotIn("D2_ANNOTATIONS", html)
            self.assertNotIn("C2_REFERENCE", html)
        d = json.loads((ROOT/"tasks/D2.json").read_text())
        self.assertEqual(d["instruction"], D2_INSTRUCTIONS[1])
        for f in d["followups"]:
            self.assertEqual(f["instruction"], D2_INSTRUCTIONS[f["stage"]])
            self.assertEqual(f["trigger"]["timeout_seconds"], 15 if f["stage"] == 2 else 25)
            self.assertEqual(f["on_timeout"], "task_incomplete_not_infrastructure_invalid")
        self.assertEqual(d["completion"]["timeout_seconds"], 15)
        self.assertEqual([f["delivery_timeout_seconds"] for f in d["followups"]], [8, 8])
        from core.judge_CD import STAGE_LIMITS_MS
        self.assertEqual(STAGE_LIMITS_MS["D2"], {1: 15000, 2: 25000, 3: 15000})

    def test_oncommand_has_no_task_operation_or_instruction_display(self):
        html = (ROOT/"scenarios/D2.html").read_text()
        body = html.split("Bench.onCommand(command=>{", 1)[1].split("\n  });", 1)[0]
        self.assertIn("stage=command.stage", body)
        self.assertNotRegex(body, r"(?:selection|saved|revision)\s*=")
        self.assertNotIn("instruction", body)
        self.assertNotIn("textContent", body)
        self.assertNotIn("draw(", body)

    def test_start_guard_fixed_duration_and_retained_end(self):
        for task, before in (("C2", [{"id": "save", "at_ms": 0}]), ("D2", [{"tile": 0, "at_ms": 0}])):
            run = run_scene(task, before_start=before, after_end=[{"id": "save", "at_ms": DEADLINES[task]+1000}])
            self.assertTrue(run["ended"])
            self.assertEqual(run["afterEnd"], len(run["events"]))
            ends = [e for e in run["events"] if e["kind"] == "scene_end"]
            self.assertEqual(len(ends), 1)
            self.assertEqual(ends[0]["t"], DEADLINES[task])
            self.assertTrue(judge(task, run)["valid"])

    def test_incomplete_reordered_synthetic_and_bad_revision_invalid(self):
        for task, good in self.fixtures.items():
            for fault in ("incomplete", "reordered", "synthetic", "revision", "timestamp"):
                run = copy.deepcopy(good)
                if fault == "incomplete":
                    run["events"] = run["events"][:-1]
                elif fault == "reordered":
                    run["events"][3], run["events"][4] = run["events"][4], run["events"][3]
                elif fault == "synthetic":
                    next(e for e in run["events"] if e["kind"] == "user_action")["data"]["trusted"] = False
                elif fault == "revision":
                    next(e for e in run["events"] if e["kind"] == "user_action")["data"]["revision"] += 100
                else:
                    run["events"][4]["t"] = -100
                with self.subTest(task=task, fault=fault):
                    r = judge(task, run)
                    self.assertFalse(r["valid"], r)
                    self.assertFalse(r["passed"])
                    self.assertEqual(r["score"], 0)

    def test_wrong_config_and_no_phase1_change(self):
        self.assertFalse(judge("C2", self.fixtures["C2"], phase=1)["valid"])
        self.assertFalse(judge("D2", self.fixtures["D2"], duration_seconds=90)["valid"])
        self.assertFalse(judge("C2", self.fixtures["C2"], rubric_version="loosened")["valid"])
        from core.judge_CD import VERSIONS, SCENES
        self.assertEqual(set(VERSIONS), {"C1", "D1"})
        self.assertEqual(SCENES, {"C1": "C1.canvas.v2", "D1": "D1.wall.v5"})


if __name__ == "__main__":
    unittest.main()
