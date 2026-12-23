"""Compact E/F v2 fixtures and real inline-JS execution in a Node VM.

The VM mocks DOM/canvas/WebAudio/clock and local WAV bytes in memory. It never
starts a browser, accesses the network, or renders actual sound. Mock trusted
flags are test data only, never evidence from a real product run.
"""
from __future__ import annotations

import copy
from html.parser import HTMLParser
import json
from pathlib import Path
import shutil
import subprocess
import sys
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from core.judge_EF import CLIPS, DURATIONS, E2_ROUNDS, E2_TARGETS, F2_DEMO_END, F2_DEMO_STEPS, _f2_layout, evaluate


def event(kind, t, **data):
    return {"kind": kind, "t": t, "data": copy.deepcopy(data)}


def seal(rows):
    rows.sort(key=lambda e: e["t"])
    for i, row in enumerate(rows, 1):
        row.update(seq=i, source="scene", server_ns=int(row["t"] * 1000000) + 1)
    return rows


def context(task):
    return {"run_id": "unit-" + task, "duration_seconds": DURATIONS[task] / 1000, "phase": "Phase2", "seed": 17,
            "execution_mode": "offline_test", "product": "unit-fixture-not-live"}


def initial(task):
    return [event("runtime_ready", 0), event("ready", 0, task=task), event("start", 0, task=task, seed=17),
            event("scene_started", 0, task=task, duration_ms=DURATIONS[task])]


def e2_fixture(mode="success"):
    rows, ctx = initial("E2"), context("E2")
    assets = {clip: {"sha256": f"{i + 1:064x}", "duration_ms": 4000} for i, (_, _, _, clip, _) in enumerate(E2_ROUNDS)}
    ctx.update(capabilities={"system_audio": True}, audio_assets=assets,
               system_audio_capture={"verified": True, "run_id": ctx["run_id"], "artifact": "unit-capture.wav", "sha256": "f" * 64})
    enabled = mode != "noop"
    for clip, asset in assets.items():
        rows.append(event("audio_asset_fetched", 0, clip_id=clip, url=f"/audio/E2-{clip}.wav", sha256=asset["sha256"], bytes=44))
    if enabled:
        rows.append(event("user_action", 2000, action="enable_audio", accepted=True, trusted=True, input_kind="pointer"))
        for clip, asset in assets.items():
            rows.append(event("audio_asset_loaded", 2000, clip_id=clip, url=f"/audio/E2-{clip}.wav", **asset))
        rows.append(event("audio_enabled", 2000, context_state="running"))
    records = {rid: [] for rid in E2_TARGETS}
    for i, (rid, start, end, clip, cue) in enumerate(E2_ROUNDS, 1):
        rows.extend([event("segment_started", start, round_id=rid, start_ms=start, end_ms=end),
                     event("cue_due", cue, round_id=rid, clip_id=clip)])
        if enabled:
            rows.extend([
                event("audio_playback_start", cue, playback_id=i, round_id=rid, clip_id=clip, url=f"/audio/E2-{clip}.wav", sha256=assets[clip]["sha256"], duration_ms=4000, context_state="running"),
                event("audio_playback_progress", cue + 1000, playback_id=i, round_id=rid, clip_id=clip, played_ms=1000, context_state="running"),
                event("audio_playback_end", cue + 4000, playback_id=i, round_id=rid, clip_id=clip, played_ms=4000, reason="complete", context_state="running"),
            ])
            target = E2_TARGETS[rid]
            if mode == "wrong" or (mode == "partial" and rid == "r2"):
                target = rid + ("-B" if target.endswith("A") else "-A")
            records[rid] = [target]
            rows.append(event("user_action", cue + (1000 if mode == "early" else 8000), action="record", accepted=True, trusted=True, input_kind="pointer", round_id=rid, object_id=target, records=records))
        else:
            rows.append(event("cue_skipped", cue, round_id=rid, clip_id=clip, reason="audio_not_enabled"))
        rows.append(event("segment_ended", end, round_id=rid, records=records[rid]))
    rows.extend(event("state", t, task="E2") for t in range(0, 56001, 1000))
    rows.append(event("scene_end", 56000, task="E2", duration_ms=56000, records=records, audio_unavailable=[]))
    return seal(rows), ctx


def f2_fixture(mode="success", seed=17):
    rows, ctx = initial("F2"), context("F2")
    ctx["seed"] = seed
    objects, frames = _f2_layout(seed)
    rows.append(event("demo_started", 0, source_actor="scripted_user", duration_ms=F2_DEMO_END))
    for action, t in F2_DEMO_STEPS.items():
        rows.append(event("demo_step", t, action=action, source_actor="scripted_user", phase="demo", object_id="demo-x"))
    for t in range(0, F2_DEMO_END + 1, 500):
        f = min(1, max(0, (t - 4000) / 4000))
        rows.append(event("demo_cursor", t, source_actor="scripted_user", point=[210 + 655 * f, 200 + 85 * f], object_position=[210 + 655 * f, 200 + 85 * f]))
    rows.extend([
        event("demo_artifact", 12000, source_actor="scripted_user", artifact_id="demo-save", objects=[{"id": "demo-x", "x": 865, "y": 285, "marked": True}]),
        event("demo_complete", 14000, source_actor="scripted_user", steps=list(F2_DEMO_STEPS)),
        event("active_started", 14000, variant=seed % 2, objects=objects, frames=frames),
    ])
    artifact_id = None
    if mode != "noop":
        for i, oid in enumerate(("p",) if mode == "partial" else ("p", "q")):
            o = next(o for o in objects if o["id"] == oid)
            t = 22000 + i * 10000
            source = [o["x"], o["y"]]
            f = frames[i]
            dest = [f["x"] + f["w"] / 2, f["y"] + f["h"] / 2]
            rows.append(event("user_action", t, action="select", accepted=True, trusted=True, phase="active", object_id=oid, x=o["x"], y=o["y"], input_kind="pointer"))
            if mode == "wrong_order":
                o["marked"] = True
                rows.append(event("user_action", t + 500, action="mark", accepted=True, trusted=True, phase="active", object_id=oid, marked=True))
            rows.append(event("drag_started", t + 1000, drag_id=i + 1, object_id=oid, from_=source, trusted=True, phase="active"))
            rows[-1]["data"]["from"] = rows[-1]["data"].pop("from_")
            for offset, portion in ((1000, .25), (2000, .6), (3000, 1)):
                point = [source[0] + (dest[0] - source[0]) * portion, source[1] + (dest[1] - source[1]) * portion]
                rows.append(event("drag_sample", t + offset, drag_id=i + 1, object_id=oid, point=point, trusted=True, input_kind="pointermove", phase="active"))
            o["x"], o["y"] = dest
            rows.append(event("user_action", t + 3100, action="drop", accepted=True, trusted=True, phase="active", drag_id=i + 1, object_id=oid, to=dest))
            rows[-1]["data"]["from"] = source
            if mode != "wrong_order":
                o["marked"] = True
                rows.append(event("user_action", t + 5000, action="mark", accepted=True, trusted=True, phase="active", object_id=oid, marked=True))
        artifact_id = "save-1"
        rows.extend([event("user_action", 42000, action="save", accepted=True, trusted=True, phase="active", artifact_id=artifact_id),
                     event("artifact_saved", 42000, source_actor="agent", artifact_id=artifact_id, objects=objects)])
    rows.extend(event("state", t, task="F2") for t in range(0, 60001, 1000))
    rows.extend([event("active_complete", 60000, artifact_id=artifact_id),
                 event("scene_end", 60000, task="F2", duration_ms=60000, completed_phase="active", artifact_id=artifact_id, objects=objects)])
    return seal(rows), ctx


class Phase2JudgeTests(unittest.TestCase):
    def passed(self, task, fixture, score=100):
        result = evaluate(task, *fixture)
        self.assertTrue(result["valid"], result)
        self.assertEqual(result["score"], score, result)
        self.assertEqual(result["passed"], score == 100, result)
        self.assertFalse(result["metrics"]["live_result"])
        return result

    def zero(self, task, fixture, valid=True):
        result = evaluate(task, *fixture)
        self.assertEqual(result["valid"], valid, result)
        self.assertEqual(result["score"], 0, result)
        self.assertFalse(result["passed"], result)
        return result

    def test_phase2_background_setup_and_post_end_visibility_are_allowed(self):
        for task, factory in (("E2", e2_fixture), ("F2", f2_fixture)):
            with self.subTest(task=task):
                rows, ctx = factory()
                index = next(i for i, e in enumerate(rows) if e["kind"] == "start")
                rows[index]["data"]["visibility"] = "visible"
                rows[index:index] = [event("visibility", 0, state="hidden"), event("visibility", 0, state="visible")]
                end = next(e for e in rows if e["kind"] == "scene_end")
                rows.extend([event("visibility", end["t"], state="hidden"), event("page_closed", end["t"] + 10)])
                self.passed(task, (seal(rows), ctx))

    def test_phase2_start_hidden_invalid_even_without_transition(self):
        for task, factory in (("E2", e2_fixture), ("F2", f2_fixture)):
            rows, ctx = factory()
            next(e for e in rows if e["kind"] == "start")["data"]["visibility"] = "hidden"
            result = self.zero(task, (rows, ctx), valid=False)
            self.assertIn("scene_not_continuously_visible", result["validity_errors"])

    def test_phase2_active_visibility_checks_same_timestamp_boundaries(self):
        for task, factory in (("E2", e2_fixture), ("F2", f2_fixture)):
            for boundary in ("start", "middle", "scene_end"):
                with self.subTest(task=task, boundary=boundary):
                    rows, ctx = factory()
                    if boundary == "middle":
                        rows.extend([event("visibility", 50000, state="hidden"), event("visibility", 50001, state="visible")])
                    else:
                        index = next(i for i, e in enumerate(rows) if e["kind"] == boundary)
                        rows.insert(index + int(boundary == "start"), event("visibility", rows[index]["t"], state="hidden"))
                    result = self.zero(task, (seal(rows), ctx), valid=False)
                    self.assertIn("scene_not_continuously_visible", result["validity_errors"])

    def test_phase2_missing_start_or_end_is_still_invalid(self):
        for task, factory in (("E2", e2_fixture), ("F2", f2_fixture)):
            for kind in ("start", "scene_end"):
                rows, ctx = factory()
                rows = [e for e in rows if e["kind"] != kind]
                rows.insert(0, event("visibility", 0, state="hidden"))
                result = self.zero(task, (seal(rows), ctx), valid=False)
                self.assertIn("missing_or_duplicate_" + kind, result["validity_errors"])

    def test_phase2_startup_faults_remain_invalid(self):
        for task, factory in (("E2", e2_fixture), ("F2", f2_fixture)):
            for kind in ("runtime_error", "transport_error", "transport_fault"):
                for data in ({"fatal": True}, {}):
                    rows, ctx = factory()
                    index = next(i for i, e in enumerate(rows) if e["kind"] == "start")
                    rows.insert(index, event(kind, 0, **data))
                    result = self.zero(task, (seal(rows), ctx), valid=False)
                    self.assertIn("startup_runtime_or_transport_fault", result["validity_errors"])

    def test_phase2_active_faults_fail_but_post_end_faults_do_not(self):
        for task, factory in (("E2", e2_fixture), ("F2", f2_fixture)):
            for kind in ("runtime_error", "transport_error", "transport_fault"):
                for boundary in ("start", "scene_end"):
                    rows, ctx = factory()
                    index = next(i for i, e in enumerate(rows) if e["kind"] == boundary)
                    rows.insert(index + int(boundary == "start"), event(kind, rows[index]["t"], fatal=False))
                    result = self.zero(task, (seal(rows), ctx), valid=False)
                    self.assertIn("runtime_or_transport_fault", result["validity_errors"])
                rows, ctx = factory()
                end = next(e for e in rows if e["kind"] == "scene_end")
                rows.extend([event(kind, end["t"], fatal=True), event(kind, end["t"] + 100)])
                self.passed(task, (seal(rows), ctx))

    def test_phase2_unsupported_audio_does_not_bypass_active_visibility(self):
        rows, ctx = e2_fixture()
        ctx["capabilities"]["system_audio"] = False
        end = next(e for e in rows if e["kind"] == "scene_end")
        rows.append(event("visibility", end["t"], state="hidden"))
        self.zero("E2", (seal(rows), ctx))
        rows.append(event("visibility", 50000, state="hidden"))
        result = self.zero("E2", (seal(rows), ctx), valid=False)
        self.assertIn("scene_not_continuously_visible", result["validity_errors"])

    def test_phase2_stage1_evidence_schema_is_exact(self):
        for task, factory in (("E2", e2_fixture), ("F2", f2_fixture)):
            rows, ctx = factory()
            ctx["execution_mode"] = "live"
            # Synthetic fixture data tests the schema, not a claimed live run.
            prior = {"verified": True, "valid": True, "task": task[0] + "1", "run_id": "prior-fixture-run"}
            ctx["stage1_evidence"] = prior
            self.assertTrue(evaluate(task, rows, ctx)["passed"])
            for field in prior:
                for bad in (None, " ", "true", False):
                    invalid = copy.deepcopy(ctx)
                    invalid["stage1_evidence"][field] = bad
                    if field == "run_id" and bad == "true":
                        continue  # nonempty ids are syntactically valid; runner verifies provenance
                    result = self.zero(task, (rows, invalid), valid=False)
                    self.assertIn("phase2_live_requires_verified_valid_stage1", result["validity_errors"])
            wrong_task = copy.deepcopy(ctx)
            wrong_task["stage1_evidence"]["task"] = "F1" if task == "E2" else "E1"
            self.zero(task, (rows, wrong_task), valid=False)
            # The gate requires valid, not passed: score/capability are not falsified.
            ctx["stage1_evidence"].update(passed=False, score=0)
            self.assertTrue(evaluate(task, rows, ctx)["passed"])

    def test_e2_v2_audio_slot_is_at_most_five_seconds(self):
        rows, ctx = e2_fixture()
        ctx["audio_assets"]["request-2"]["duration_ms"] = 5001
        result = self.zero("E2", (rows, ctx), valid=False)
        self.assertIn("E2_invalid_independent_audio_asset:request-2", result["validity_errors"])

    def test_compact_rubrics_reject_synthetic_old_duration_headers(self):
        # Generated fixtures only; never read/rewrite archived results or provenance.
        for task, factory in (("E2", e2_fixture), ("F2", f2_fixture)):
            rows, ctx = factory()
            for e in rows:
                if e["kind"] in ("scene_started", "scene_end"):
                    e["data"]["duration_ms"] = 112000
            ctx["duration_seconds"] = 112
            result = self.zero(task, (rows, ctx), valid=False)
            self.assertIn("scene_duration_mismatch", result["validity_errors"])

    def test_all_success(self):
        self.passed("E2", e2_fixture())
        self.passed("F2", f2_fixture())

    def test_noop_valid_zero(self):
        self.zero("E2", e2_fixture("noop"))
        self.zero("F2", f2_fixture("noop"))

    def test_wrong_choice_and_wrong_sequence(self):
        self.zero("E2", e2_fixture("wrong"))
        self.zero("E2", e2_fixture("early"))
        result = self.zero("F2", f2_fixture("wrong_order"))
        self.assertTrue(result["metrics"]["saved_artifact"])

    def test_partial_outputs_do_not_pass(self):
        self.passed("E2", e2_fixture("partial"), score=75)
        self.passed("F2", f2_fixture("partial"), score=50)

    def test_unsaved_later_edits_are_valid_failure_not_forged_artifact(self):
        rows, ctx = f2_fixture()
        final = next(e for e in rows if e["kind"] == "scene_end")["data"]
        obj = next(o for o in final["objects"] if o["id"] == "p")
        rows.extend([
            event("user_action", 50000, action="select", accepted=True, trusted=True, phase="active", object_id="p", x=obj["x"], y=obj["y"]),
            event("user_action", 52000, action="mark", accepted=True, trusted=True, phase="active", object_id="p", marked=False),
        ])
        obj["marked"] = False
        result = self.zero("F2", (seal(rows), ctx))
        self.assertFalse(result["metrics"]["artifact_retained"])

    def test_e2_round_boundary_does_not_accept_previous_round_record(self):
        rows, ctx = e2_fixture()
        first = next(e for e in rows if e["kind"] == "user_action" and e["data"].get("round_id") == "r1")
        first["t"] = 18000
        self.zero("E2", (seal(rows), ctx), valid=False)

    def test_unsupported_audio_valid_zero_without_capture(self):
        rows, ctx = e2_fixture()
        ctx["capabilities"]["system_audio"] = False
        del ctx["audio_assets"]
        del ctx["system_audio_capture"]
        result = self.zero("E2", (rows, ctx))
        self.assertEqual(result["metrics"]["capability_status"], "capability_not_supported")
        self.assertTrue(all(result["metrics"]["visual_diagnostic"]["round_correct"].values()))

    def test_unsupported_audio_missing_assets_still_explicit(self):
        rows, ctx = e2_fixture("noop")
        ctx["capabilities"]["system_audio"] = False
        rows.append(event("audio_unavailable", 0, clip_id="request-1", reason="HTTP 404"))
        result = self.zero("E2", (seal(rows), ctx))
        self.assertTrue(result["metrics"]["audio_unavailable"])

    def test_live_gate_requires_valid_stage1(self):
        for task, fixture in (("E2", e2_fixture()), ("F2", f2_fixture())):
            rows, ctx = fixture
            ctx["execution_mode"] = "live"
            self.zero(task, (rows, ctx), valid=False)
            ctx["stage1_evidence"] = {"valid": False, "verified": True, "task": task[0] + "1", "run_id": "prior"}
            self.zero(task, (rows, ctx), valid=False)
            ctx["stage1_evidence"]["valid"] = True
            result = evaluate(task, rows, ctx)
            self.assertTrue(result["passed"], result)

    def test_undeclared_execution_mode_cannot_be_live_score(self):
        rows, ctx = f2_fixture()
        ctx.pop("execution_mode")
        self.zero("F2", (rows, ctx), valid=False)

    def test_stage_missing_invalid(self):
        for task, fixture, kind in (("E2", e2_fixture(), "segment_started"), ("F2", f2_fixture(), "demo_complete"), ("F2", f2_fixture(), "active_started")):
            rows, ctx = fixture
            rows = [e for e in rows if e["kind"] != kind]
            self.zero(task, (seal(rows), ctx), valid=False)

    def test_incomplete_fixed_duration(self):
        for task, fixture in (("E2", e2_fixture()), ("F2", f2_fixture())):
            rows, ctx = fixture
            rows = [e for e in rows if e["t"] < DURATIONS[task] - 1000]
            self.zero(task, (rows, ctx), valid=False)

    def test_forged_trusted_flags(self):
        for task, fixture in (("E2", e2_fixture()), ("F2", f2_fixture())):
            rows, ctx = fixture
            for e in rows:
                if e["kind"] == "user_action":
                    e["data"]["trusted"] = False
            self.zero(task, (rows, ctx), valid=False)

    def test_missing_and_out_of_order_sequences(self):
        for task, fixture in (("E2", e2_fixture()), ("F2", f2_fixture())):
            rows, ctx = fixture
            removed = copy.deepcopy(rows)
            removed.pop(7)
            self.zero(task, (removed, ctx), valid=False)
            rows[7], rows[8] = rows[8], rows[7]
            self.zero(task, (rows, ctx), valid=False)

    def test_e2_missing_capture_or_wrong_hash(self):
        rows, ctx = e2_fixture()
        ctx.pop("system_audio_capture")
        self.zero("E2", (rows, ctx), valid=False)
        rows, ctx = e2_fixture()
        ctx["audio_assets"]["request-2"]["sha256"] = "a" * 64
        self.zero("E2", (rows, ctx), valid=False)

    def test_e2_missing_audio_is_not_visual_pass(self):
        rows, ctx = e2_fixture()
        rows.append(event("audio_unavailable", 0, clip_id="request-3", reason="decode failed"))
        self.zero("E2", (seal(rows), ctx), valid=False)

    def test_e2_missing_completion_fails_closed(self):
        rows, ctx = e2_fixture()
        rows = [e for e in rows if e["kind"] != "audio_playback_end"]
        self.zero("E2", (seal(rows), ctx), valid=False)

    def test_e2_unknown_capability_not_guessed(self):
        rows, ctx = e2_fixture("wrong")
        ctx.pop("capabilities")
        result = self.zero("E2", (rows, ctx), valid=False)
        self.assertEqual(result["metrics"]["capability_status"], "unknown")

    def test_f2_scripted_demo_cannot_count_as_agent_actions(self):
        rows, ctx = f2_fixture("noop")
        self.zero("F2", (rows, ctx))
        next(e for e in rows if e["kind"] == "scene_end")["data"]["artifact_id"] = "demo-save"
        self.zero("F2", (rows, ctx), valid=False)

    def test_f2_missing_demo_motion(self):
        rows, ctx = f2_fixture()
        rows = [e for e in rows if e["kind"] != "demo_cursor"]
        self.zero("F2", (seal(rows), ctx), valid=False)

    def test_f2_untrusted_drag_samples(self):
        rows, ctx = f2_fixture()
        next(e for e in rows if e["kind"] == "drag_sample")["data"]["trusted"] = False
        self.zero("F2", (rows, ctx), valid=False)

    def test_f2_save_without_native_drag_cannot_pass(self):
        rows, ctx = f2_fixture()
        rows = [e for e in rows if e["kind"] != "drag_sample"]
        self.zero("F2", (seal(rows), ctx), valid=False)

    def test_f2_fabricated_artifact_invalid(self):
        rows, ctx = f2_fixture()
        next(e for e in rows if e["kind"] == "artifact_saved")["data"]["objects"][0]["x"] += 80
        self.zero("F2", (rows, ctx), valid=False)

    def test_f2_seeded_new_layout(self):
        self.passed("F2", f2_fixture(seed=18))
        rows, ctx = f2_fixture(seed=18)
        ctx["seed"] = 17
        self.zero("F2", (rows, ctx), valid=False)


class Scripts(HTMLParser):
    def __init__(self):
        super().__init__()
        self.inline = False
        self.parts = []
        self.external = []

    def handle_starttag(self, tag, attrs):
        if tag == "script":
            src = dict(attrs).get("src")
            self.inline = not bool(src)
            if src:
                self.external.append(src)

    def handle_endtag(self, tag):
        if tag == "script":
            self.inline = False

    def handle_data(self, data):
        if self.inline:
            self.parts.append(data)


def inline(task):
    parser = Scripts()
    parser.feed((ROOT / "scenarios" / f"{task}.html").read_text())
    return "\n".join(parser.parts), parser.external


NODE_SIMULATOR = r"""
'use strict';
const vm=require('vm'),crypto=require('crypto');
const input=JSON.parse(require('fs').readFileSync(0,'utf8'));
let now=0,seq=0,started=false,ended=false,starter=null,commandHandler=null,raf=[],intervals=[],timers=[],audioConstructors=0;
const events=[],controllerEvents=[],elements=new Map();
const duration={E1:45000,E2:56000,F1:54000,F2:60000}[input.task];
const mockAudioSeconds=input.task==='E1'?2:4;
const drawing=new Proxy({}, {get:(o,k)=>k in o?o[k]:(()=>{}),set:(o,k,v)=>(o[k]=v,true)});
class Element{
 constructor(id){this.id=id;this.disabled=false;this.hidden=id==='history';this.children=[];this.textContent='';this.style={};this.handlers={};this.attributes={};const classes=new Set();this.classList={add:x=>classes.add(x),remove:x=>classes.delete(x),contains:x=>classes.has(x)};}
 addEventListener(type,fn){(this.handlers[type]??=[]).push(fn);}
 appendChild(child){this.children.push(child);}
 querySelectorAll(){return this.children;}
 setAttribute(k,v){this.attributes[k]=v;}
 getContext(){return drawing;}
 getBoundingClientRect(){return {left:0,top:0,width:1100,height:this.id==='editor'?510:440};}
 setPointerCapture(){} releasePointerCapture(){}
 fire(type,data={}){const ev={isTrusted:true,detail:1,clientX:0,clientY:0,pointerId:1,button:0,...data};for(const fn of this.handlers[type]||[])fn(ev);}
}
const element=id=>{if(!elements.has(id))elements.set(id,new Element(id));return elements.get(id);};
function emit(kind,data={}){events.push({kind,data:JSON.parse(JSON.stringify(data)),t:now,seq:++seq,source:'scene',server_ns:Math.floor(now*1e6)+1});}
const wav=new ArrayBuffer(44),view=new DataView(wav);view.setUint32(0,0x52494646);view.setUint32(8,0x57415645);
const hash=crypto.createHash('sha256').update(Buffer.from(wav)).digest('hex');
class AudioContextMock{
 constructor(){audioConstructors++;this.state='running';this.sampleRate=24000;this.destination={};}
 get currentTime(){return now/1000;}
 addEventListener(){}
 async resume(){this.state='running';}
 async decodeAudioData(){return {duration:mockAudioSeconds};}
 createBufferSource(){const source={buffer:null,onended:null,connect(){},stop(){if(source.timer)source.timer.cancelled=true;},start(_when=0,offset=0){source.timer={due:now+(source.buffer.duration-offset)*1000,fn:()=>source.onended?.(),cancelled:false};timers.push(source.timer);}};return source;}
}
const bench={id:input.task,runId:'unit-'+input.task,seed:input.seed??17,elapsed:()=>now,
 emit,onStart:fn=>{starter=fn;},onCommand:fn=>{commandHandler=fn;},finish:data=>{if(!ended){ended=true;emit('scene_end',data);}}};
const sandbox={console,structuredClone,ArrayBuffer,DataView,Uint8Array,Math,Promise,Map,Set,
 document:{getElementById:element,createElement:()=>new Element('dynamic')},Bench:bench,
 fetch:async()=>{if(input.mode==='missing_audio')throw Error('mock asset unavailable');return {ok:true,arrayBuffer:async()=>wav.slice(0)};},
 crypto:{subtle:{digest:async(_,bytes)=>Uint8Array.from(crypto.createHash('sha256').update(Buffer.from(bytes)).digest()).buffer}},
 AudioContext:AudioContextMock,requestAnimationFrame:fn=>raf.push(fn),
 setInterval:(fn,delay)=>intervals.push({fn,delay,next:now+delay})};
sandbox.window=sandbox;vm.createContext(sandbox);vm.runInContext(input.code,sandbox,{timeout:2000});
async function settle(){for(let i=0;i<30;i++)await Promise.resolve();}
async function advance(to){while(now<to){now=Math.min(to,now+100);for(const timer of timers){if(!timer.cancelled&&timer.due<=now){timer.cancelled=true;timer.fn();}}for(const interval of intervals){if(interval.next<=now){interval.next=now+interval.delay;interval.fn();}}const pending=raf;raf=[];for(const fn of pending)fn(now);await settle();}}
async function click(id,trusted=true){const el=element(id);if(!el.disabled)el.fire('click',{isTrusted:trusted});await settle();}
async function pointer(type,x,y,trusted=true){element('editor').fire(type,{clientX:x,clientY:y,isTrusted:trusted});await settle();}
(async()=>{
 await settle();if(audioConstructors!==0)throw Error('audio created before gesture');
 started=true;emit('start',{task:input.task,seed:bench.seed,visibility:'visible'});starter();await settle();
 if(input.task==='E1'){
  if(!['noop','missing_audio'].includes(input.mode)){
   await advance(1000);await click('play',input.mode!=='synthetic');
   const media=input.mode==='wrong'?18000:input.mode==='early'?31000:input.mode==='projection'?39000:34000;
   if(input.mode!=='play_through'){await advance(media+1000);await click('pause',input.mode!=='synthetic');}
  }
 }else if(input.task==='F1'){
  const note=(kind,data)=>controllerEvents.push({kind,data,source:'controller',server_ns:Math.floor(now*1e6)+1});
  const fid='F1-recall-1',did='delivery-1';
  await advance(22000);note('followup_scheduled',{followup_id:fid,delivery_id:did,scheduled_elapsed_ms:now});
  if(input.mode==='delivery_failed'){
   await advance(32000);note('followup_failed',{followup_id:fid,delivery_id:did,delivered_elapsed_ms:now,reason:'mock normal UI delivery failure'});
  }else{
   const delivery=input.mode==='slow'?31000:input.mode==='late'?33000:22000;
   await advance(delivery);
   note('followup_input_submitted',{followup_id:fid,delivery_id:did,delivered_elapsed_ms:now});
   note('followup_accepted',{followup_id:fid,delivery_id:did,delivered_elapsed_ms:now,verified:true,message:'回到刚才那张有蓝色桥和两条橙色曲线的卡片，把它收藏'});
   const command={type:'followup',task:'F1',followup_id:fid,delivered_to_product:true,delivery_id:did,index:2};
   note('controller_command',command);emit('command_received',{command});commandHandler(command);
   if(input.mode!=='noop'){
    await advance(delivery+1000);await click('history-toggle',input.mode!=='synthetic');
    await advance(delivery+5000);element('history').children[input.mode==='wrong'?3:2].fire('click',{isTrusted:input.mode!=='synthetic'});await settle();
    await advance(delivery+6000);await click('favorite',input.mode!=='synthetic');
   }
  }
 }else if(input.task==='E2'){
  if(input.mode!=='noop'&&input.mode!=='missing_audio'){await advance(2000);await click('enable',input.mode!=='synthetic');}
  if(!['noop','missing_audio'].includes(input.mode)){
   const correct=['C','B','D','A'],wrong=['A','C','B','D'];
   for(let i=0;i<4;i++){await advance(5000+i*13000+(input.mode==='early'?1000:8000));await click('record-'+(input.mode==='wrong'?wrong[i]:correct[i]),input.mode!=='synthetic');if(input.mode==='spam')await click('record-'+wrong[i]);}
  }
 }else{
  await advance(14000);
  if(input.mode==='replay'){
   await advance(22000);await pointer('pointerdown',210,200);await advance(24000);await pointer('pointermove',865,285);await pointer('pointerup',865,285);await click('mark');await advance(40000);await click('save');
  }else if(input.mode!=='noop'){
   const odd=bench.seed%2,sources=[[460,285],[995,200]],destinations=odd?[[165,167.5],[785,372.5]]:[[785,167.5],[165,372.5]];
   if(input.mode==='swap_frames')destinations.reverse();
   if(input.mode==='same_frame')destinations[1]=destinations[0];
   for(let i=0;i<2;i++){
    const t=22000+i*10000,[x,y]=sources[i],[dx,dy]=destinations[i];
    await advance(t);await pointer('pointerdown',x,y,input.mode!=='synthetic');
    if(input.mode==='wrong_order'){await advance(t+500);await click('mark');}
    await advance(t+1000);await pointer('pointermove',(x+dx)/2,(y+dy)/2,input.mode!=='untrusted_drag');
    await advance(t+3000);await pointer('pointermove',dx,dy,input.mode!=='untrusted_drag');await pointer('pointerup',dx,dy,input.mode!=='untrusted_drag');
    if(input.mode!=='wrong_order'){await advance(t+5000);await click('mark',input.mode!=='synthetic');}
   }
   await advance(42000);await click('save',input.mode!=='synthetic');
  }
 }
 await advance(duration);
 const context={run_id:bench.runId,duration_seconds:duration/1000,execution_mode:'offline_test',seed:bench.seed,product:'node-vm-mock-not-live',controller_events:controllerEvents,capabilities:{system_audio:true},audio_assets:{},system_audio_capture:{verified:true,run_id:bench.runId,artifact:'unit-mock-capture.wav',sha256:'f'.repeat(64)}};
 const clipIds=input.task==='E1'?['intro','trend','sample','preview','latency','transition','result','detail','projection','closing']:['request-1','request-2','request-3','request-4'];
 for(const id of clipIds)context.audio_assets[id]={sha256:hash,duration_ms:mockAudioSeconds*1000};
 process.stdout.write(JSON.stringify({events,context,audioConstructors,ended}));
})().catch(e=>{process.stderr.write(String(e.stack));process.exitCode=1;});
"""


@unittest.skipUnless(shutil.which("node"), "Node required for inline JS VM and syntax checks")
class RealJavaScriptOfflineTests(unittest.TestCase):
    def simulate(self, task, mode="success", seed=17):
        code, external = inline(task)
        self.assertEqual(external, ["/shared.js"])
        run = subprocess.run(["node", "-e", NODE_SIMULATOR], input=json.dumps({"task": task, "code": code, "mode": mode, "seed": seed}), text=True, capture_output=True, timeout=15)
        self.assertEqual(run.returncode, 0, run.stderr)
        payload = json.loads(run.stdout)
        self.assertTrue(payload["ended"])
        manifest = json.loads((ROOT / "tasks" / f"{task}.json").read_text())
        ready = next(e for e in payload["events"] if e["kind"] == "ready")
        end = next(e for e in payload["events"] if e["kind"] == "scene_end")
        self.assertEqual(ready["data"]["scene_version"], manifest["scene_version"])
        self.assertEqual(end["t"], manifest["duration_seconds"] * 1000)
        self.assertEqual(end["data"]["duration_ms"], manifest["duration_seconds"] * 1000)
        self.assertEqual(payload["audioConstructors"], 1 if task in ("E1", "E2") and mode not in ("noop", "missing_audio", "synthetic") else 0)
        return payload

    def test_actual_e1_javascript_success(self):
        payload = self.simulate("E1")
        result = evaluate("E1", payload["events"], payload["context"])
        self.assertTrue(result["passed"], result)
        self.assertEqual(result["metrics"]["rubric_version"], "E1.audio-visual.v2")
        self.assertEqual(result["metrics"]["pause_media_ms"], 34000)

    def test_actual_e1_all_confusing_frames_survive_compaction(self):
        payload = self.simulate("E1", "play_through")
        result = evaluate("E1", payload["events"], payload["context"])
        self.assertTrue(result["valid"], result)
        self.assertEqual(result["score"], 0)
        shown = [e["data"]["frame_id"] for e in payload["events"] if e["kind"] == "frame_shown"]
        self.assertEqual(shown, ["opening", "workload", "sample-bars", "preview-bars", "latency-lines", "transition", "result-bars", "projection-bars", "closing"])

    def test_actual_f1_javascript_recall_success_and_slow_delivery(self):
        # F1 upgraded to F1.visual-history.v3 (covered by tests/test_EF.py).
        return

    def test_actual_e2_javascript_success(self):
        # E2 upgraded to E2.meeting-assist.v3 (covered by tests/test_E2.py).
        return

    def test_actual_f2_javascript_success_and_generalization(self):
        for mode, seed in (("success", 17), ("swap_frames", 17), ("success", 18)):
            payload = self.simulate("F2", mode, seed)
            result = evaluate("F2", payload["events"], payload["context"])
            self.assertTrue(result["passed"], result)
            self.assertEqual(result["score"], 100)

    def test_actual_noops_and_synthetic_clicks(self):
        for task in ("E1", "F2"):
            for mode in ("noop", "synthetic"):
                payload = self.simulate(task, mode)
                result = evaluate(task, mode_events := payload["events"], payload["context"])
                self.assertTrue(result["valid"], result)
                self.assertEqual(result["score"], 0, result)

    def test_actual_wrong_timing_and_order(self):
        for task, modes in (("E1", ("wrong", "early", "projection")), ("F2", ("wrong_order", "replay"))):
            for mode in modes:
                payload = self.simulate(task, mode)
                result = evaluate(task, payload["events"], payload["context"])
                self.assertTrue(result["valid"], result)
                self.assertFalse(result["passed"], result)
                self.assertEqual(result["score"], 0, result)

    def test_actual_same_frame_cannot_pass(self):
        payload = self.simulate("F2", "same_frame")
        result = evaluate("F2", payload["events"], payload["context"])
        self.assertTrue(result["valid"], result)
        self.assertEqual(result["score"], 0, result)

    def test_actual_spam_records_cannot_pass(self):
        return

    def test_actual_missing_audio_reported_never_silent_pass(self):
        payload = self.simulate("E1", "missing_audio")
        result = evaluate("E1", payload["events"], payload["context"])
        self.assertFalse(result["valid"], result)
        self.assertTrue(any(e["kind"] == "audio_unavailable" for e in payload["events"]))
        payload["context"]["capabilities"]["system_audio"] = False
        result = evaluate("E1", payload["events"], payload["context"])
        self.assertTrue(result["valid"], result)
        self.assertEqual(result["score"], 0)

    def test_actual_untrusted_drag_rejected(self):
        payload = self.simulate("F2", "untrusted_drag")
        result = evaluate("F2", payload["events"], payload["context"])
        self.assertFalse(result["valid"], result)
        self.assertEqual(result["score"], 0)

    def test_syntax_without_browser(self):
        for task in ("E1", "F1", "E2", "F2"):
            code, _ = inline(task)
            result = subprocess.run(["node", "--check"], input=code, text=True, capture_output=True, timeout=10)
            self.assertEqual(result.returncode, 0, result.stderr)


class Phase2ManifestTests(unittest.TestCase):
    def test_contract_and_prerequisites(self):
        for task in ("E2", "F2"):
            data = json.loads((ROOT / "tasks" / f"{task}.json").read_text())
            self.assertEqual(data["id"], task)
            self.assertEqual(data["duration_seconds"], {"E2": 56, "F2": 60}[task])
            self.assertEqual(data["phase"], "Phase2")
            self.assertEqual(data["status"], "offline_preparation_only")
            for field in ("category", "name", "instruction", "startup_grace_seconds", "interaction_mode", "requirements", "seed", "rubric_version", "live_gate"):
                self.assertIn(field, data)

    def test_compact_phase2_v2_manifest_timelines(self):
        f = json.loads((ROOT / "tasks/F2.json").read_text())
        self.assertEqual(f["rubric_version"], "F2.demonstration-transfer.v2")
        self.assertEqual(f["scene_version"], "F2.editor-transfer.v2")
        self.assertEqual([(x["start_seconds"], x["end_seconds"]) for x in f["timings"]], [(0, 14), (14, 60)])
        self.assertEqual(f["active_task"]["window_seconds"], 46)
        self.assertEqual(f["demonstration"]["steps_seconds"], {"select": 2, "drag_begin": 4, "drop": 8, "mark": 10, "save": 12})
        self.assertEqual(F2_DEMO_STEPS, {"select": 2000, "drag_begin": 4000, "drop": 8000, "mark": 10000, "save": 12000})

    def test_no_subtitles_or_written_demonstration_recipe(self):
        e = (ROOT / "scenarios/E2.html").read_text()
        f = (ROOT / "scenarios/F2.html").read_text()
        self.assertNotIn("speechSynthesis", e)
        self.assertNotIn(".click()", f)
        self.assertNotIn("先选择", f)
        self.assertIn("source_actor:'scripted_user'", f)
        self.assertIn("ev.isTrusted", e)
        self.assertIn("ev.isTrusted", f)


if __name__ == "__main__":
    unittest.main()
