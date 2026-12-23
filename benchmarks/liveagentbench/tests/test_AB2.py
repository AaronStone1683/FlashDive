"""Phase-2 OFFLINE fixtures. No browser/GUI/network/model/audio/dependencies.

The Node VM below runs the actual extracted scenario scripts with a tiny DOM and
virtual clock. Synthetic isTrusted values are fixture data, not real input proof.
No Phase-1 files or helpers are modified by this suite.
"""
import copy
import json
from pathlib import Path
import re
import shutil
import subprocess
import unittest

from core.judge_AB import (A2Engine, B2Engine, DURATION2, RUBRIC2, _cards2,
                           card_position2, card_rule2, qualifying_cycles2,
                           service_sample2, duration_ms, rubric_version, evaluate as judge_evaluate)

ROOT = Path(__file__).resolve().parents[1]
CONTEXT = {"seed": 17, "phase": 2,
           "run_id": "ab2-unit-only", "rubric_version": RUBRIC2}


def evaluate(task, events, context):
    version = 1 if context.get("rubric_version") == "AB-phase2-v1" else 2
    return judge_evaluate(task, events, {"duration_seconds": duration_ms(task, version)/1000, **context})

# Kept inside this assigned test file; no additional tools or downloaded code.
NODE_HARNESS = r"""
'use strict';
const fs=require('node:fs'),path=require('node:path'),vm=require('node:vm');
const request=JSON.parse(fs.readFileSync(0,'utf8'));
let now=0,seq=0,start=null,ended=false,nextId=0;
const events=[],timers=new Map(),nodes=[];
class Element {
 constructor(tag){this.tagName=tag.toUpperCase();this.children=[];this.dataset={};this.style={};this.listeners={};this.attrs={};this.className='';this.disabled=false;this.hidden=false;this.value='';this.textContent='';nodes.push(this);}
 appendChild(child){this.children.push(child);child.parent=this;return child;}
 setAttribute(k,v){this.attrs[k]=String(v);}
 addEventListener(t,fn){(this.listeners[t]??=[]).push(fn);}
 querySelectorAll(selector){const found=[];for(const c of this.children){if(selector==='button'&&c.tagName==='BUTTON')found.push(c);found.push(...c.querySelectorAll(selector));}return found;}
 getBoundingClientRect(){return {left:0,top:0,width:920,height:390};}
 getContext(){return new Proxy({}, {get:(o,k)=>o[k]??(()=>{}),set:(o,k,v)=>(o[k]=v,true)});}
 dispatch(type,event){for(const fn of this.listeners[type]||[])fn({...event,type,target:this,preventDefault(){},stopPropagation(){}});}
}
const document={createElement:t=>new Element(t),getElementById:id=>nodes.find(n=>n.id===id)||null};
const html=fs.readFileSync(path.join(request.root,'scenarios',request.task+'.html'),'utf8');
for(const match of html.matchAll(/<([a-z][a-z0-9]*)\b([^>]*\bid="([^"]+)"[^>]*)>/gi)){const n=new Element(match[1]);n.id=match[3];}
function emit(kind,data={}){events.push({kind,data:JSON.parse(JSON.stringify(data)),seq:++seq,t:now,server_ns:1000000000000+now*1000000});}
const Bench={seed:request.seed??17,id:request.task,runId:'ab2-unit-only',emit,elapsed:()=>now,onStart:fn=>{start=fn;},onCommand:()=>{},finish:data=>{if(!ended){ended=true;emit('scene_end',data);}}};
const sandbox={document,Bench,console,setInterval:(fn,interval)=>{const id=++nextId;timers.set(id,{fn,interval,next:now+interval});return id;},clearInterval:id=>timers.delete(id)};
const scripts=[...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)].filter(m=>! /\bsrc\s*=/.test(m[1]));
emit('runtime_ready',{task:request.task});
vm.runInNewContext(scripts.map(m=>m[2]).join('\n'),sandbox,{filename:request.task+'.inline.js'});
if(!start)throw Error('no start callback');
if(events.some(e=>e.kind==='state'||e.kind==='scene_config'))throw Error('scene autoplayed before start');
emit('start',{task:request.task,seed:Bench.seed,visibility:'visible',viewport:[1400,760]});start();
function until(at){while(true){const due=Math.min(...[...timers.values()].map(t=>t.next));if(!Number.isFinite(due)||due>at)break;now=due;for(const t of [...timers.values()])if(t.next===due){t.next+=t.interval;t.fn();}}now=at;}
for(const a of request.actions||[]){until(a.at_ms);let node,type='click';const ev={isTrusted:a.trusted===true,detail:a.input.kind==='keyboard'?0:1,clientX:a.input.local_x??a.input.x??0,clientY:a.input.local_y??a.input.y??0,button:0};
 if(request.task==='A2')node=document.getElementById(a.action==='miss'?'field':`${a.action}-${a.card_id}`);
 else if(a.action==='open')node=document.getElementById('open-'+a.service_id);
 else if(a.action==='select')node=document.getElementById('period-'+a.cycle);
 else if(a.action==='edit'){node=document.getElementById('requestInput');node.value=a.value;type='input';ev.inputType=a.input.input_type;}
 else node=document.getElementById(a.action);
 if(!node)throw Error('missing fixture target '+JSON.stringify(a));
 if(!request.allowDisabled&&type==='click'&&node.disabled)throw Error('fixture attempted disabled real control');
 if(!request.allowDisabled){for(let p=node;p;p=p.parent)if(p.hidden)throw Error('fixture attempted hidden control');}
 node.dispatch(type,ev);
}
until(request.task==='A2'?30000:45000);process.stdout.write(JSON.stringify(events));
"""


def a_action(at, op, cid, aid, seed=17, trusted=True, keyboard=False, version=2):
    if keyboard:
        inp = {"kind": "keyboard", "key": "activate"}
    else:
        if cid is None:
            x, y = 450, 360
        else:
            card = _cards2(seed, version)[cid - 1]
            x10, y10 = card_position2(card, (at // 100) * 100, version)
            x = x10 / 10 + (62 if op == "confirm" else 178)
            y = y10 / 10 + 142
        inp = {"kind": "pointer", "x": x, "y": y, "local_x": x, "local_y": y, "button": 0}
    return {"at_ms": at, "action_id": aid, "action": op, "card_id": cid,
            "input": inp, "trusted": trusted}


def b_action(at, op, sid, cycle, aid, value=None, trusted=True):
    inp = {"kind": "text", "input_type": "insertText"} if op == "edit" else {"kind": "pointer", "x": 100, "y": 100, "button": 0}
    return {"at_ms": at, "action_id": aid, "action": op, "service_id": sid,
            "cycle": cycle, "value": value, "input": inp, "trusted": trusted}


def a_success(seed=17, version=2):
    return [a_action(c["spawn_ms"] + (4000 if version == 1 else 2000), card_rule2(c), c["id"], i, seed, version=version)
            for i, c in enumerate([c for c in _cards2(seed, version) if card_rule2(c)], 1)]


def b_success(seed=17, version=2):
    # V2: one ordinary UI operation every 2s; four separated episodes still
    # leave time for historical cycle selection where needed.
    plans = ([("S1", 4, 22000), ("S3", 7, 43000), ("S2", 8, 57000), ("S1", 11, 72000)]
             if version == 1 else [("S1", 3, 8000), ("S2", 6, 19000), ("S3", 9, 30000), ("S1", 11, 38000)])
    actions = []
    for sid, target, at in plans:
        current = min(12, at // (7000 if version == 1 else 3500) + 1)
        actions.append(b_action(at, "open", sid, current, len(actions)+1))
        if current != target:
            at += 2000
            actions.append(b_action(at, "select", sid, target, len(actions)+1))
        at += 2000
        value = str(service_sample2(seed, sid, target, version)["requests"])
        actions.append(b_action(at, "edit", sid, target, len(actions)+1, value))
        at += 2000
        actions.append(b_action(at, "register", sid, target, len(actions)+1))
        at += 2000
        actions.append(b_action(at, "back", sid, target, len(actions)+1))
    return actions


def renumber(rows):
    for i, row in enumerate(rows, 1):
        row["seq"] = i
    return rows


def fixture(task, actions=(), seed=17, version=2):
    engine = A2Engine(seed, version) if task == "A2" else B2Engine(seed, version)
    for data in actions:
        engine.advance(data["at_ms"])
        engine.action(data)
    engine.finish()
    events = [{"kind": "runtime_ready", "data": {"task": task}, "t": 0},
              {"kind": "ready", "data": {"task": task}, "t": 0},
              {"kind": "start", "data": {"task": task, "seed": seed, "visibility": "visible"}, "t": 0}]
    events += [{**r, "t": r["data"].get("at_ms", 0)} for r in engine.records]
    for e in events:
        e["server_ns"] = 1_000_000_000_000 + e["t"] * 1_000_000
    return renumber(events)


class AB2Tests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.success = {"A2": fixture("A2", a_success()), "B2": fixture("B2", b_success())}

    def invalid(self, task, rows):
        result = evaluate(task, rows, CONTEXT)
        self.assertFalse(result["valid"], result)
        self.assertFalse(result["passed"])
        self.assertEqual(result["score"], 0)
        self.assertTrue(result["validity_errors"])

    def test_success_and_noop(self):
        for task in ("A2", "B2"):
            result = evaluate(task, self.success[task], CONTEXT)
            self.assertTrue(result["valid"], result)
            self.assertTrue(result["passed"], result)
            self.assertEqual(result["score"], 100)
            noop = evaluate(task, fixture(task), CONTEXT)
            self.assertTrue(noop["valid"], noop)
            self.assertFalse(noop["passed"])
            self.assertEqual(noop["score"], 0)
            self.assertEqual(noop["metrics"]["state_samples"], duration_ms(task)//1000+1)

    def test_a_priority_threshold_and_balanced_seeded_decks(self):
        for seed in (0, 1, 17, 999, 0xFFFFFFFF):
            cards = _cards2(seed)
            self.assertEqual(sum(card_rule2(c) == "keep" for c in cards), 3)
            self.assertEqual(sum(card_rule2(c) == "confirm" for c in cards), 3)
            self.assertEqual(sum(card_rule2(c) is None for c in cards), 2)
            self.assertEqual(card_rule2(next(c for c in cards if c["star"] and c["color"] == "red")), "keep")
            self.assertIsNone(card_rule2(next(c for c in cards if c["color"] == "green" and c["value"] == 50)))
            self.assertEqual(cards, _cards2(seed))
        self.assertNotEqual(_cards2(17), _cards2(999))

    def test_a_wrong_rule_and_blanket_clicking_fail(self):
        actions = [a_action(c["spawn_ms"]+4000, "confirm", c["id"], c["id"]) for c in _cards2(17)]
        result = evaluate("A2", fixture("A2", actions), CONTEXT)
        self.assertTrue(result["valid"])
        self.assertFalse(result["passed"])
        self.assertEqual(result["metrics"]["wrong_decisions"], 5)
        self.assertEqual(result["score"], 0)

    def test_a_preview_expiry_duplicate_and_miss_not_counted(self):
        card = _cards2(17)[0]
        op = card_rule2(card) or "confirm"
        actions = [a_action(999, op, 1, 1), a_action(1000, op, 1, 2),
                   a_action(2000, op, 1, 3), a_action(6500, op, 1, 4), a_action(7000, "miss", None, 5)]
        result = evaluate("A2", fixture("A2", actions), CONTEXT)
        self.assertTrue(result["valid"], result)
        self.assertEqual(result["metrics"]["submissions"], 1)
        self.assertEqual(result["metrics"]["invalid_actions"], 4)
        self.assertFalse(result["passed"])

    def test_a_pointer_geometry_and_keyboard_activation(self):
        actions = a_success()
        actions[0]["input"]["local_x"] = 900
        result = evaluate("A2", fixture("A2", actions), CONTEXT)
        self.assertEqual(result["metrics"]["invalid_actions"], 1)
        self.assertFalse(result["passed"])
        actions = [a_action(a["at_ms"], a["action"], a["card_id"], a["action_id"], keyboard=True) for a in a_success()]
        self.assertTrue(evaluate("A2", fixture("A2", actions), CONTEXT)["passed"])

    def test_a_pass_and_score_are_separate_and_not_finish_claims(self):
        actions = a_success()[:-1]
        result = evaluate("A2", fixture("A2", actions), CONTEXT)
        self.assertTrue(result["passed"])
        self.assertEqual(result["score"], 83.33)
        self.assertFalse(evaluate("A2", fixture("A2", actions[:-1]), CONTEXT)["passed"])

    def test_b_strict_threshold_same_service_streak_reset_and_fourth_sample(self):
        self.assertEqual(set(qualifying_cycles2()), {("S1", 3), ("S1", 11), ("S2", 6), ("S3", 9)})
        self.assertNotIn(("S2", 7), qualifying_cycles2())
        self.assertNotIn(("S3", 11), qualifying_cycles2())  # 500 is not >500
        for sid, cycle in (("S1", 2), ("S1", 6), ("S2", 7), ("S3", 11)):
            at = (cycle-1)*3500+1000
            value = str(service_sample2(17, sid, cycle)["requests"])
            actions = [b_action(at, "open", sid, cycle, 1), b_action(at+1000, "edit", sid, cycle, 2, value),
                       b_action(at+2000, "register", sid, cycle, 3)]
            result = evaluate("B2", fixture("B2", actions), CONTEXT)
            self.assertTrue(result["valid"])
            self.assertFalse(result["passed"])
            self.assertEqual(result["metrics"]["correct_registrations"], 0)
            self.assertEqual(result["metrics"]["false_registrations"], 1)

    def test_b_wrong_count_wrong_cycle_duplicate_and_missing_episode(self):
        actions = b_success()
        next(a for a in actions if a["action"] == "edit")["value"] = "1"
        result = evaluate("B2", fixture("B2", actions), CONTEXT)
        self.assertFalse(result["passed"])
        self.assertEqual(result["metrics"]["false_registrations"], 1)
        actions = b_success()
        i = next(i for i, a in enumerate(actions) if a["action"] == "register")
        actions.insert(i+1, {**actions[i], "at_ms": actions[i]["at_ms"]+100})
        for aid, a in enumerate(actions, 1):
            a["action_id"] = aid
        result = evaluate("B2", fixture("B2", actions), CONTEXT)
        self.assertFalse(result["passed"])
        self.assertEqual(result["metrics"]["false_registrations"], 1)
        result = evaluate("B2", fixture("B2", b_success()[:-4]), CONTEXT)
        self.assertFalse(result["passed"])
        self.assertEqual(result["metrics"]["correct_registrations"], 3)

    def test_b_no_prefill_no_automatic_registration_or_detail_shortcut(self):
        engine = B2Engine()
        engine.advance(8000)
        engine.action(b_action(8000, "open", "S1", 3, 1))
        self.assertEqual(engine.draft, "")
        self.assertEqual(engine.entries, [])
        actions = [b_action(8000, "register", "S1", 3, 1), b_action(10000, "edit", "S1", 3, 2, "329")]
        result = evaluate("B2", fixture("B2", actions), CONTEXT)
        self.assertEqual(result["metrics"]["invalid_actions"], 2)
        self.assertEqual(result["score"], 0)
        actions = [b_action(8000, "open", "S1", 3, 1), b_action(10000, "register", "S1", 3, 2)]
        self.assertEqual(evaluate("B2", fixture("B2", actions), CONTEXT)["metrics"]["registrations"], 0)

    def test_b_historical_detail_remains_fixed_across_updates(self):
        engine = B2Engine()
        engine.advance(8000)
        engine.action(b_action(8000, "open", "S1", 3, 1))
        engine.advance(17500)
        self.assertEqual(engine.cycle, 6)
        self.assertEqual(engine.selected_cycle, 3)
        self.assertEqual(engine.entries, [])
        engine.action(b_action(17500, "edit", "S1", 3, 2, str(service_sample2(17, "S1", 3)["requests"])))
        engine.action(b_action(19500, "register", "S1", 3, 3))
        self.assertEqual(engine.entries[0]["cycle"], 3)

    def test_synthetic_inputs_rejected_including_text_edit(self):
        for task, actions in (("A2", a_success()), ("B2", b_success())):
            for index in (0, 1):
                changed = copy.deepcopy(actions)
                changed[index]["trusted"] = False
                self.invalid(task, fixture(task, changed))

    def test_missing_end_duration_server_clock_and_hidden_tab(self):
        for task, trace in self.success.items():
            self.invalid(task, trace[:-1])
            rows = copy.deepcopy(trace)
            for row in rows:
                row["t"] /= 2
            self.invalid(task, rows)
            rows = copy.deepcopy(trace)
            for row in rows:
                row["server_ns"] = 10
            self.invalid(task, rows)
            rows = copy.deepcopy(trace)
            rows[2]["data"]["visibility"] = "hidden"
            self.invalid(task, rows)

    def test_missing_data_and_transition_even_renumbered(self):
        for task, trace in self.success.items():
            for kind in ("state", "transition", "action", "action_result"):
                rows = copy.deepcopy(trace)
                del rows[next(i for i, row in enumerate(rows) if row["kind"] == kind)]
                self.invalid(task, rows)
                self.invalid(task, renumber(rows))

    def test_reordered_forged_state_and_scene_claims(self):
        for task, trace in self.success.items():
            rows = copy.deepcopy(trace)
            i = next(i for i, row in enumerate(rows) if row["kind"] == "action")
            rows[i], rows[i+1] = rows[i+1], rows[i]
            self.invalid(task, renumber(rows))
            for kind in ("state", "scene_end", "scene_config"):
                rows = fixture(task)
                next(e for e in rows if e["kind"] == kind)["data"]["passed"] = True
                self.invalid(task, rows)
            rows = fixture(task)
            rows[-1]["data"]["state"] = trace[-1]["data"]["state"]
            self.invalid(task, rows)

    def test_malformed_action_provenance_and_context_fail_closed(self):
        for task, trace in self.success.items():
            for key, value in (("action", []), ("trusted", 1), ("input", {}), ("action_id", 99), ("at_ms", None)):
                rows = copy.deepcopy(trace)
                next(e for e in rows if e["kind"] == "action")["data"][key] = value
                self.invalid(task, rows)
            for context in ({**CONTEXT, "phase": 1}, {**CONTEXT, "seed": 999}, {**CONTEXT, "duration_seconds": 90}):
                self.assertFalse(evaluate(task, trace, context)["valid"])
        rows = copy.deepcopy(self.success["B2"])
        next(e for e in rows if e["kind"] == "action")["data"]["service_id"] = {}
        self.invalid("B2", rows)

    def test_shared_auxiliary_events_and_trust_boundary(self):
        rows = copy.deepcopy(self.success["B2"])
        i = next(i for i, e in enumerate(rows) if e["kind"] == "action")
        raw = {"kind": "raw_input", "data": {"type": "pointerdown", "trusted": True},
               "t": rows[i]["t"], "server_ns": rows[i]["server_ns"]}
        rows.insert(i, raw)
        self.assertTrue(evaluate("B2", renumber(rows), CONTEXT)["passed"])
        raw["data"]["trusted"] = False
        self.invalid("B2", rows)

    @unittest.skipUnless(shutil.which("node"), "Node unavailable")
    def test_extracted_js_node_check(self):
        for task in ("A2", "B2"):
            html = (ROOT / "scenarios" / f"{task}.html").read_text()
            inline = "\n".join(body for attrs, body in re.findall(r"<script\b([^>]*)>(.*?)</script>", html, re.S)
                               if not re.search(r"\bsrc\s*=", attrs))
            proc = subprocess.run(["node", "--check", "-"], input=inline, text=True, capture_output=True)
            self.assertEqual(proc.returncode, 0, proc.stderr)
        proc = subprocess.run(["node", "--check", "-"], input=NODE_HARNESS, text=True, capture_output=True)
        self.assertEqual(proc.returncode, 0, proc.stderr)

    def run_js(self, task, actions, seed=17, allow_disabled=False):
        proc = subprocess.run(["node", "-e", NODE_HARNESS], input=json.dumps({"root": str(ROOT), "task": task,
                              "actions": actions, "seed": seed, "allowDisabled": allow_disabled}),
                              text=True, capture_output=True, timeout=20)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        return json.loads(proc.stdout)

    @unittest.skipUnless(shutil.which("node"), "Node unavailable")
    def test_actual_js_isolated_replay_success_noop_and_wrong(self):
        for task, actions in (("A2", a_success()), ("B2", b_success()), ("A2", []), ("B2", []),
                              ("A2", [a_action(4000, "miss", None, 1)]),
                              ("B2", [b_action(8000, "open", "S1", 3, 1), b_action(10000, "register", "S1", 3, 2)])):
            rows = self.run_js(task, actions)
            result = evaluate(task, rows, CONTEXT)
            self.assertTrue(result["valid"], result)
            self.assertEqual(result["passed"], actions in (a_success(), b_success()))
            expected = fixture(task, actions)
            self.assertEqual(len(rows), len(expected))
            for actual, reference in zip(rows[3:], expected[3:]):
                self.assertEqual(actual["kind"], reference["kind"])
                self.assertTrue(actual["data"] == reference["data"], f"JS/Python mismatch seq {actual['seq']}")

    @unittest.skipUnless(shutil.which("node"), "Node unavailable")
    def test_js_seed_variants_synthetic_edit_and_millisecond_boundaries(self):
        for task in ("A2", "B2"):
            for seed in (0, 0xFFFFFFFF):
                actions = a_success(seed) if task == "A2" else b_success(seed)
                rows = self.run_js(task, actions, seed)
                result = evaluate(task, rows, {**CONTEXT, "seed": seed})
                self.assertTrue(result["passed"], result)
            actions = a_success() if task == "A2" else b_success()
            actions[1]["trusted"] = False
            self.invalid(task, self.run_js(task, actions))
        actions = [a_action(2023, "confirm", 1, 1), a_action(6099, "miss", None, 2)]
        result = evaluate("A2", self.run_js("A2", actions), CONTEXT)
        self.assertTrue(result["valid"], result)

    def test_a_motion_is_bounded_nonoverlapping_and_every_change_logged(self):
        engine = A2Engine()
        engine.finish()
        for card in _cards2(17):
            positions = [card_position2(card, at) for at in range(card["spawn_ms"], card["expire_ms"], 100)]
            self.assertLessEqual(max(x for x, _ in positions)-min(x for x, _ in positions), 400)
            self.assertTrue(all(abs(b[0]-a[0]) <= 10 for a, b in zip(positions, positions[1:])))
            self.assertEqual(card["open_ms"]-card["spawn_ms"], 1000)
            self.assertEqual(card["expire_ms"]-card["open_ms"], 5500)
        transitions = [r["data"] for r in engine.records if r["kind"] == "transition"]
        self.assertEqual(sum(r["cause"] == "card_shown" for r in transitions), 8)
        self.assertEqual(sum(r["cause"] == "card_open" for r in transitions), 8)
        self.assertEqual(sum(r["cause"] == "card_expired" for r in transitions), 8)
        self.assertGreater(sum(r["cause"] == "motion" for r in transitions), 250)
        rows = fixture("A2")
        del rows[next(i for i, e in enumerate(rows) if e["kind"] == "transition" and e["data"]["cause"] == "motion")]
        self.invalid("A2", renumber(rows))

    def test_normal_shared_transport_batches_fit_existing_body_limit(self):
        # Offline size calculation only. No server or networking is launched.
        for trace in self.success.values():
            for index in range(0, len(trace), 20):
                payload = json.dumps({"run": "x"*80, "events": trace[index:index+40]},
                                     ensure_ascii=False, separators=(",", ":")).encode()
                self.assertLess(len(payload), 262144)

    @unittest.skipUnless(shutil.which("node"), "Node unavailable")
    def test_js_wrong_decisions_and_historical_selection(self):
        wrong_cards = [a_action(c["spawn_ms"]+2000, "confirm", c["id"], c["id"]) for c in _cards2(17)]
        rows = self.run_js("A2", wrong_cards)
        result = evaluate("A2", rows, CONTEXT)
        self.assertTrue(result["valid"], result)
        self.assertFalse(result["passed"])
        self.assertEqual(result["score"], 0)
        wrong_entries = b_success()
        next(a for a in wrong_entries if a["action"] == "edit")["value"] = "1"
        result = evaluate("B2", self.run_js("B2", wrong_entries), CONTEXT)
        self.assertTrue(result["valid"], result)
        self.assertFalse(result["passed"])
        self.assertEqual(result["metrics"]["false_registrations"], 1)
        # Published raw history selection through real event handlers, not a
        # direct engine shortcut. This supplementary fixture is not the 2s proof.
        actions = b_success()[:-4]
        for at, op, cycle, value in ((39000, "open", 12, None), (41000, "select", 11, None),
                                     (42000, "edit", 11, str(service_sample2(17,"S1",11)["requests"])),
                                     (43000, "register", 11, None), (44000, "back", 11, None)):
            actions.append(b_action(at, op, "S1", cycle, len(actions)+1, value))
        result = evaluate("B2", self.run_js("B2", actions), CONTEXT)
        self.assertTrue(result["passed"], result)

    def test_v2_schedule_deadlines_no_overlap_and_two_second_steps(self):
        for task, count in (("A2", 31), ("B2", 46)):
            rows = self.success[task]
            self.assertEqual([e["data"]["at_ms"] for e in rows if e["kind"] == "state"],
                             list(range(0, duration_ms(task)+1, 1000)))
            self.assertEqual(len([e for e in rows if e["kind"] == "state"]), count)
        cards = _cards2(17)
        self.assertEqual([c["spawn_ms"] for c in cards], list(range(0, 21001, 3000)))
        self.assertEqual(cards[-1]["expire_ms"], 27500)
        for at in range(0, 30001, 100):
            visible = [c for c in cards if c["spawn_ms"] <= at < c["expire_ms"]]
            boxes = [(card_position2(c, at)[0]/10, card_position2(c, at)[1]/10) for c in visible]
            for i, (x, y) in enumerate(boxes):
                self.assertTrue(0 <= x <= 680 and 0 <= y <= 190)
                for xx, yy in boxes[i+1:]:
                    self.assertTrue(x+240 <= xx or xx+240 <= x or y+200 <= yy or yy+200 <= y)
        samples = [e for e in self.success["B2"] if e["kind"] == "transition" and e["data"]["cause"] == "sample"]
        self.assertEqual(len(samples), 36)
        self.assertEqual(sorted({e["data"]["at_ms"] for e in samples}), list(range(0, 38501, 3500)))
        for actions in (a_success(), b_success()):
            self.assertTrue(all(b["at_ms"]-a["at_ms"] >= 2000 for a,b in zip(actions,actions[1:])))
        self.assertLess(b_success()[-1]["at_ms"], 45000)

    def test_prestart_clock_sync_is_allowed_and_v1_v2_are_not_interchangeable(self):
        for task, trace in self.success.items():
            rows = copy.deepcopy(trace)
            rows.insert(2, {"kind": "clock_sync", "data": {}, "t": 0, "server_ns": rows[0]["server_ns"]})
            self.assertTrue(evaluate(task, renumber(rows), CONTEXT)["passed"])
            self.assertFalse(evaluate(task, trace, {**CONTEXT, "rubric_version": "AB-phase2-v1"})["valid"])
            self.assertFalse(evaluate(task, trace, {**CONTEXT, "rubric_version": "AB-phase2-v99"})["valid"])

    def test_explicit_phase2_v1_replay_preserves_original_rules(self):
        context = {**CONTEXT, "rubric_version": "AB-phase2-v1", "duration_seconds": 84}
        for task, actions in (("A2", a_success(version=1)), ("B2", b_success(version=1))):
            rows = fixture(task, actions, version=1)
            result = evaluate(task, rows, context)
            self.assertTrue(result["passed"], result)
            self.assertEqual(result["score"], 100)
            self.assertEqual(result["metrics"]["state_samples"], 85)
            self.assertEqual(result["metrics"]["duration_ms"], 84000)
            self.assertFalse(evaluate(task, rows, CONTEXT)["valid"])
            noop = evaluate(task, fixture(task, version=1), context)
            self.assertTrue(noop["valid"])
            self.assertEqual(noop["score"], 0)
        self.assertEqual(len(_cards2(17, 1)), 13)
        self.assertEqual(set(qualifying_cycles2(1)), {("S1",4),("S1",11),("S2",8),("S3",7)})
        self.assertEqual(service_sample2(17, "S3", 7, 1)["at_ms"], 42000)
        omitted = evaluate("A2", fixture("A2", a_success(version=1)[:-1], version=1), context)
        self.assertTrue(omitted["passed"])
        self.assertEqual(omitted["score"], 87.5)

    def test_manifests_and_visual_material_no_answer_labels(self):
        for task in ("A2", "B2"):
            manifest = json.loads((ROOT / "tasks" / f"{task}.json").read_text())
            self.assertEqual(manifest["duration_seconds"], duration_ms(task)/1000)
            self.assertEqual(manifest["rubric_version"], RUBRIC2)
            self.assertIn("offline-preparation", manifest["development_status"])
            html = (ROOT / "scenarios" / f"{task}.html").read_text()
            self.assertIn('<script src="/shared.js"></script>', html)
            self.assertNotIn('http://', html)
            self.assertNotIn('https://', html)
        a2 = (ROOT / "scenarios/A2.html").read_text()
        self.assertIn("canvas.getContext('2d')", a2)
        self.assertNotIn("card_rule2", a2)
        self.assertNotIn("correct_decisions", a2)
        b2 = (ROOT / "scenarios/B2.html").read_text()
        self.assertNotIn("qualifying_cycles2", b2)
        self.assertNotIn("streak", b2)


if __name__ == "__main__":
    unittest.main()
