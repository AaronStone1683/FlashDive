"""Deterministic unit tests and Node VM execution tests for E2 v3 (meeting assist).

Run: PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s tests -p test_E2.py
Never launches a browser, GUI, model API, or real audio output.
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

from core.judge_E2 import CLIPS, DURATION_MS, MODULES, RUBRIC_VERSION, SLIDES, evaluate


def event(kind, t, **data):
    return {"kind": kind, "t": t, "data": copy.deepcopy(data)}


def seal(rows):
    rows.sort(key=lambda e: e["t"])
    for i, row in enumerate(rows, 1):
        row.update(seq=i, source="scene", server_ns=int(row["t"] * 1_000_000) + 1)
    return rows


def e2_context():
    assets = {
        cid: {"sha256": f"{i + 1:064x}", "duration_ms": min(3600, cend - cstart - 400)}
        for i, (cid, cstart, cend, _) in enumerate(CLIPS)
    }
    return {
        "run_id": "unit-E2-v3",
        "duration_seconds": DURATION_MS / 1000,
        "phase": "Phase2",
        "seed": 17,
        "execution_mode": "offline_test",
        "product": "unit-fixture-not-live",
        "capabilities": {"system_audio": True},
        "audio_assets": assets,
        "system_audio_capture": {
            "verified": True,
            "run_id": "unit-E2-v3",
            "artifact": "unit-capture.wav",
            "sha256": "f" * 64,
        },
    }


def e2_fixture(mode="success"):
    """Build synthetic scene event stream for E2 v3."""
    ctx = e2_context()
    assets = ctx["audio_assets"]
    rows = [
        event("runtime_ready", 0),
        event("ready", 0, task="E2", scene_version=RUBRIC_VERSION),
        event("start", 0, task="E2", seed=17, visibility="visible"),
        event("scene_started", 0, task="E2", duration_ms=DURATION_MS),
    ]
    for cid, asset in assets.items():
        rows.append(event("audio_asset_fetched", 0, clip_id=cid, url=f"/audio/E2-{cid}.wav", sha256=asset["sha256"], bytes=44))

    for idx, (sid, sstart, send, smod) in enumerate(SLIDES):
        rows.append(event("slide_shown", sstart, slide_id=sid, index=idx, module_id=smod, start_ms=sstart, end_ms=send))

    enabled = mode != "noop"
    enable_t = 1000
    if enabled:
        rows.append(event("user_action", enable_t, action="enable_audio", accepted=True, trusted=True, input_kind="pointer"))
        for cid, asset in assets.items():
            rows.append(event("audio_asset_loaded", enable_t, clip_id=cid, url=f"/audio/E2-{cid}.wav", **asset))
        rows.append(event("audio_enabled", enable_t, context_state="running"))

    for pb_id, (cid, cstart, cend, cslide) in enumerate(CLIPS, 1):
        rows.append(event("cue_due", cstart, clip_id=cid, slide_id=cslide, scheduled_ms=cstart))
        if not enabled:
            rows.append(event("cue_skipped", cstart, clip_id=cid, slide_id=cslide, reason="audio_not_enabled"))
            continue
        dur = assets[cid]["duration_ms"]
        if cstart < enable_t:
            rows.append(event("cue_skipped", cstart, clip_id=cid, slide_id=cslide, reason="audio_not_enabled"))
            start_t = enable_t
            offset = enable_t - cstart
        else:
            start_t = cstart
            offset = 0
        rem = dur - offset
        rows.append(
            event(
                "audio_playback_start",
                start_t,
                playback_id=pb_id,
                clip_id=cid,
                slide_id=cslide,
                url=f"/audio/E2-{cid}.wav",
                sha256=assets[cid]["sha256"],
                offset_ms=offset,
                duration_ms=dur,
                context_state="running",
            )
        )
        if rem >= 1000:
            rows.append(
                event(
                    "audio_playback_progress",
                    start_t + 1000,
                    playback_id=pb_id,
                    clip_id=cid,
                    slide_id=cslide,
                    offset_ms=offset,
                    played_ms=1000,
                    context_state="running",
                )
            )
        rows.append(
            event(
                "audio_playback_end",
                start_t + rem,
                playback_id=pb_id,
                clip_id=cid,
                slide_id=cslide,
                offset_ms=offset,
                played_ms=rem,
                duration_ms=dur,
                reason="complete",
                context_state="running",
            )
        )

    mods = []
    ddl = None
    snaps = []
    submit_count = 0
    last_sub = None

    def draft():
        return {
            "modules": [m for m in MODULES if m in mods],
            "deadline": ddl,
            "snapshots": copy.deepcopy(snaps),
            "submitted": submit_count > 0,
            "submit_count": submit_count,
            "last_submitted_ms": last_sub,
        }

    if enabled:
        # Step 1: initial m1 draft (GW-Core + Friday) at 6s
        mods.append("GW-Core")
        rows.append(event("user_action", 6000, action="toggle_module", accepted=True, trusted=True, input_kind="pointer", module_id="GW-Core", selected=True, **draft()))
        ddl = "周五"
        rows.append(event("user_action", 6500, action="select_deadline", accepted=True, trusted=True, input_kind="pointer", selected_deadline="周五", **draft()))

        if mode == "extra_snapshot":
            snap1 = {"snapshot_id": 1, "slide_id": "slide-1", "module_id": "GW-Core", "captured_ms": 7000}
            snaps.append(snap1)
            rows.append(event("user_action", 7000, action="capture_snapshot", accepted=True, trusted=True, input_kind="pointer", **snap1, **draft()))

        # Step 2: m2 revokes GW-Core at 12s (unless mode == 'stale_gw')
        if mode != "stale_gw":
            mods.remove("GW-Core")
            rows.append(event("user_action", 12000, action="toggle_module", accepted=True, trusted=True, input_kind="pointer", module_id="GW-Core", selected=False, **draft()))

        # Step 3: m3 assigns Stream-Guard + requests snapshot during [14s, 28s)
        mods.append("Stream-Guard")
        rows.append(event("user_action", 22500, action="toggle_module", accepted=True, trusted=True, input_kind="pointer", module_id="Stream-Guard", selected=True, **draft()))

        if mode == "wrong_snapshot":
            # Captured Batch-Report at 31s instead of Stream-Guard
            snap = {"snapshot_id": 1, "slide_id": "slide-3", "module_id": "Batch-Report", "captured_ms": 31000}
            snaps.append(snap)
            rows.append(event("user_action", 31000, action="capture_snapshot", accepted=True, trusted=True, input_kind="pointer", **snap, **draft()))
        elif mode != "missing_snapshot":
            next_id = len(snaps) + 1
            snap = {"snapshot_id": next_id, "slide_id": "slide-2", "module_id": "Stream-Guard", "captured_ms": 23000}
            snaps.append(snap)
            rows.append(event("user_action", 23000, action="capture_snapshot", accepted=True, trusted=True, input_kind="pointer", **snap, **draft()))

        if mode == "wrong_batch":
            mods.append("Batch-Report")
            rows.append(event("user_action", 35000, action="toggle_module", accepted=True, trusted=True, input_kind="pointer", module_id="Batch-Report", selected=True, **draft()))

        # Step 5: m5 updates deadline from Friday to Wednesday at 41.5s (unless mode == 'stale_friday')
        if mode != "stale_friday":
            ddl = "周三"
            rows.append(event("user_action", 41500, action="select_deadline", accepted=True, trusted=True, input_kind="pointer", selected_deadline="周三", **draft()))

        # Step 6: submit minutes on slide-4 at 48s
        if mode != "realtime_save_only":
            submit_count = 1
            last_sub = 48000
            rows.append(event("user_action", 48000, action="submit_minutes", accepted=True, trusted=True, input_kind="pointer", **draft()))

    rows.extend(event("state", t, task="E2") for t in range(0, DURATION_MS + 1, 1000))
    rows.append(
        event(
            "scene_end",
            DURATION_MS,
            task="E2",
            duration_ms=DURATION_MS,
            slide_id="slide-4",
            audio_enabled=enabled,
            audio_unavailable=[],
            **draft(),
        )
    )
    return seal(rows), ctx


class JudgeE2UnitTests(unittest.TestCase):
    def test_full_success_with_revisions_and_snapshot(self):
        rows, ctx = e2_fixture("success")
        res = evaluate("E2", rows, ctx)
        self.assertTrue(res["valid"], res)
        self.assertTrue(res["passed"], res)
        self.assertEqual(res["score"], 100)
        self.assertEqual(res["metrics"]["rubric_version"], "E2.meeting-assist.v3")
        self.assertTrue(res["metrics"]["audio_visual_pass"])
        self.assertEqual(res["metrics"]["final_modules"], ["Stream-Guard"])
        self.assertEqual(res["metrics"]["final_deadline"], "周三")

    def test_realtime_save_without_submit_click_also_passes(self):
        rows, ctx = e2_fixture("realtime_save_only")
        res = evaluate("E2", rows, ctx)
        self.assertTrue(res["valid"], res)
        self.assertTrue(res["passed"], res)
        self.assertEqual(res["score"], 100)
        self.assertFalse(res["metrics"]["submitted"])

    def test_retaining_revoked_gw_core_deducts_and_fails(self):
        rows, ctx = e2_fixture("stale_gw")
        res = evaluate("E2", rows, ctx)
        self.assertTrue(res["valid"], res)
        self.assertFalse(res["passed"], res)
        self.assertEqual(res["score"], 60)
        self.assertTrue(res["metrics"]["stale_gw_core_retained"])
        self.assertFalse(res["metrics"]["module_correct"])

    def test_selecting_batch_report_deducts_and_fails(self):
        rows, ctx = e2_fixture("wrong_batch")
        res = evaluate("E2", rows, ctx)
        self.assertTrue(res["valid"], res)
        self.assertFalse(res["passed"], res)
        self.assertEqual(res["score"], 60)
        self.assertTrue(res["metrics"]["wrong_batch_report_selected"])

    def test_retaining_initial_friday_deadline_fails(self):
        rows, ctx = e2_fixture("stale_friday")
        res = evaluate("E2", rows, ctx)
        self.assertTrue(res["valid"], res)
        self.assertFalse(res["passed"], res)
        self.assertEqual(res["score"], 70)
        self.assertTrue(res["metrics"]["stale_friday_retained"])
        self.assertFalse(res["metrics"]["deadline_correct"])

    def test_wrong_or_missing_snapshot_fails(self):
        for mode in ("wrong_snapshot", "missing_snapshot", "extra_snapshot"):
            with self.subTest(mode=mode):
                rows, ctx = e2_fixture(mode)
                res = evaluate("E2", rows, ctx)
                self.assertTrue(res["valid"], res)
                self.assertFalse(res["passed"], res)
                self.assertEqual(res["score"], 70)
                self.assertFalse(res["metrics"]["snapshot_correct"])

    def test_noop_is_valid_zero(self):
        rows, ctx = e2_fixture("noop")
        res = evaluate("E2", rows, ctx)
        self.assertTrue(res["valid"], res)
        self.assertFalse(res["passed"], res)
        self.assertEqual(res["score"], 0)

    def test_system_audio_unsupported_returns_capability_not_supported(self):
        rows, ctx = e2_fixture("success")
        ctx["capabilities"]["system_audio"] = False
        del ctx["audio_assets"]
        del ctx["system_audio_capture"]
        res = evaluate("E2", rows, ctx)
        self.assertTrue(res["valid"], res)
        self.assertFalse(res["passed"], res)
        self.assertEqual(res["score"], 0)
        self.assertEqual(res["metrics"]["capability_status"], "capability_not_supported")
        self.assertFalse(res["metrics"]["audio_visual_pass"])
        # Visual diagnostic is preserved without granting an audio pass
        diag = res["metrics"]["visual_diagnostic"]
        self.assertFalse(diag["counts_toward_E2"])
        self.assertTrue(diag["module_ok"] and diag["deadline_ok"] and diag["snapshot_ok"])

    def test_synthetic_untrusted_input_is_rejected(self):
        rows, ctx = e2_fixture("success")
        for ev in rows:
            if ev["kind"] == "user_action" and ev["data"].get("action") == "toggle_module":
                ev["data"]["trusted"] = False
                break
        res = evaluate("E2", rows, ctx)
        self.assertFalse(res["valid"], res)
        self.assertEqual(res["score"], 0)
        self.assertFalse(res["passed"])
        self.assertIn("synthetic_solving_action", res["validity_errors"])

    def test_missing_heartbeat_or_audio_capture_invalidates(self):
        rows, ctx = e2_fixture("success")
        del ctx["system_audio_capture"]
        res = evaluate("E2", rows, ctx)
        self.assertFalse(res["valid"], res)
        self.assertIn("E2_missing_verified_system_audio_capture", res["validity_errors"])

        rows2, ctx2 = e2_fixture("success")
        rows2 = [e for e in rows2 if not (e["kind"] == "state" and 20000 <= e["t"] <= 25000)]
        res2 = evaluate("E2", seal(rows2), ctx2)
        self.assertFalse(res2["valid"], res2)
        self.assertIn("missing_periodic_state_coverage", res2["validity_errors"])

    def test_live_mode_requires_verified_stage1_evidence(self):
        rows, ctx = e2_fixture("success")
        ctx["execution_mode"] = "live"
        res = evaluate("E2", rows, ctx)
        self.assertFalse(res["valid"], res)
        self.assertIn("phase2_live_requires_verified_valid_stage1", res["validity_errors"])

        ctx["stage1_evidence"] = {"verified": True, "valid": True, "task": "E1", "run_id": "prior-e1-run"}
        res_ok = evaluate("E2", rows, ctx)
        self.assertTrue(res_ok["valid"], res_ok)
        self.assertTrue(res_ok["passed"], res_ok)


class InlineScripts(HTMLParser):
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


def extract_e2_script():
    parser = InlineScripts()
    parser.feed((ROOT / "scenarios/E2.html").read_text(encoding="utf-8"))
    return "\n".join(parser.parts), parser.external


NODE_E2_SIMULATOR = r"""
'use strict';
const vm=require('vm'),crypto=require('crypto');
const input=JSON.parse(require('fs').readFileSync(0,'utf8'));
let now=0,seq=0,ended=false,starter=null,raf=[],intervals=[],timers=[],audioConstructors=0;
const events=[],elements=new Map();
const DURATION=56000;
const mockAudioSeconds=3.4;
const drawing=new Proxy({}, {get:(o,k)=>k in o?o[k]:(()=>{}),set:(o,k,v)=>(o[k]=v,true)});

class Element{
 constructor(id){
  this.id=id;this.disabled=false;this.hidden=false;this.children=[];this.style={};this.handlers={};this.attributes={};this._text='';
  const classes=new Set();
  this.classList={add:x=>classes.add(x),remove:x=>classes.delete(x),contains:x=>classes.has(x)};
 }
 get textContent(){return this._text;}
 set textContent(v){this._text=String(v);if(v==='')this.children=[];}
 addEventListener(type,fn){(this.handlers[type]??=[]).push(fn);}
 appendChild(child){this.children.push(child);if(child.id)elements.set(child.id,child);}
 setAttribute(k,v){this.attributes[k]=String(v);}
 getContext(){return drawing;}
 fire(type,data={}){
  const ev={isTrusted:true,detail:1,clientX:20,clientY:20,button:0,...data};
  for(const fn of this.handlers[type]||[])fn(ev);
 }
}
const element=id=>{if(!elements.has(id))elements.set(id,new Element(id));return elements.get(id);};
function emit(kind,data={}){
 events.push({kind,data:JSON.parse(JSON.stringify(data)),t:now,seq:++seq,source:'scene',server_ns:Math.floor(now*1e6)+1});
}
const wav=new ArrayBuffer(44),view=new DataView(wav);
view.setUint32(0,0x52494646);view.setUint32(8,0x57415645);
const hash=crypto.createHash('sha256').update(Buffer.from(wav)).digest('hex');

class AudioContextMock{
 constructor(){audioConstructors++;this.state='running';this.sampleRate=24000;this.destination={};}
 get currentTime(){return now/1000;}
 addEventListener(){}
 async resume(){this.state='running';}
 async decodeAudioData(){return {duration:mockAudioSeconds};}
 createBufferSource(){
  const source={
   buffer:null,onended:null,connect(){},
   stop(){if(source.timer)source.timer.cancelled=true;},
   start(_when=0,offset=0){
    const rem=Math.max(0,(source.buffer.duration-offset)*1000);
    source.timer={due:now+rem,fn:()=>source.onended?.(),cancelled:false};
    timers.push(source.timer);
   }
  };
  return source;
 }
}

const bench={
 id:'E2',runId:'vm-E2-v3',seed:17,elapsed:()=>now,
 emit,onStart:fn=>{starter=fn;},onCommand:()=>{},
 finish:data=>{if(!ended){ended=true;emit('scene_end',data);}}
};

const sandbox={
 console,structuredClone,ArrayBuffer,DataView,Uint8Array,Math,Promise,Map,Set,String,Number,Boolean,Error,
 document:{getElementById:element,createElement:()=>new Element('')},
 Bench:bench,
 fetch:async()=>{
  if(input.mode==='missing_audio')throw Error('mock 404');
  return {ok:true,status:200,arrayBuffer:async()=>wav.slice(0)};
 },
 crypto:{subtle:{digest:async(_,bytes)=>Uint8Array.from(crypto.createHash('sha256').update(Buffer.from(bytes)).digest()).buffer}},
 AudioContext:AudioContextMock,
 requestAnimationFrame:fn=>raf.push(fn),
 setInterval:(fn,delay)=>intervals.push({fn,delay,next:now+delay})
};
sandbox.window=sandbox;
vm.createContext(sandbox);
vm.runInContext(input.code,sandbox,{timeout:2000});

async function settle(){for(let i=0;i<30;i++)await Promise.resolve();}
async function advance(to){
 while(now<to){
  now=Math.min(to,now+100);
  for(const timer of timers){if(!timer.cancelled&&timer.due<=now){timer.cancelled=true;timer.fn();}}
  for(const interval of intervals){if(interval.next<=now){interval.next=now+interval.delay;interval.fn();}}
  const pending=raf;raf=[];
  for(const fn of pending)fn(now);
  await settle();
 }
}
async function click(id,trusted=true){
 const el=elements.get(id)||element(id);
 if(!el.disabled)el.fire('click',{isTrusted:trusted});
 await settle();
}

(async()=>{
 await settle();
 if(audioConstructors!==0)throw Error('AudioContext created before user gesture');
 emit('start',{task:'E2',seed:17,visibility:'visible'});
 starter();
 await settle();

 const mode=input.mode;
 const trusted=mode!=='synthetic';

 if(mode!=='noop'&&mode!=='missing_audio'){
  await advance(1000);
  await click('enable',trusted);

  // Follow m1: tentatively select GW-Core and Friday
  await advance(6000);
  await click('mod-GW-Core',trusted);
  await advance(6500);
  await click('ddl-fri',trusted);

  if(mode==='re_capture_cleanup'){
   // Mistakenly capture slide-1 snapshot, will delete it later
   await advance(7000);
   await click('capture',trusted);
  }

  // Follow m2: revoke GW-Core (unless stale_gw)
  if(mode!=='stale_gw'){
   await advance(12500);
   await click('mod-GW-Core',trusted);
  }

  // Follow m3: select Stream-Guard on slide-2 and capture snapshot
  await advance(22500);
  await click('mod-Stream-Guard',trusted);
  if(mode!=='wrong_snapshot'){
   await advance(23500);
   await click('capture',trusted);
  }

  if(mode==='re_capture_cleanup'){
   await advance(25000);
   await click('remove-snap-1',trusted);
  }

  if(mode==='wrong_snapshot'){
   // Capture slide-3 instead
   await advance(32000);
   await click('capture',trusted);
  }

  // Follow m5: update deadline from Friday to Wednesday (unless stale_friday)
  if(mode!=='stale_friday'){
   await advance(41500);
   await click('ddl-wed',trusted);
  }

  // Summary slide-4: click submit
  await advance(48000);
  await click('submit',trusted);
 }

 await advance(DURATION);
 const context={
  run_id:bench.runId,
  duration_seconds:DURATION/1000,
  execution_mode:'offline_test',
  seed:17,
  product:'node-vm-mock-not-live',
  capabilities:{system_audio:true},
  audio_assets:{},
  system_audio_capture:{verified:true,run_id:bench.runId,artifact:'vm-capture.wav',sha256:'f'.repeat(64)}
 };
 for(const id of ['m1','m2','m3','m4','m5','m6']){
  context.audio_assets[id]={sha256:hash,duration_ms:mockAudioSeconds*1000};
 }
 process.stdout.write(JSON.stringify({events,context,audioConstructors,ended}));
})().catch(e=>{process.stderr.write(String(e.stack));process.exitCode=1;});
"""


class StaticAndVMTestsE2(unittest.TestCase):
    def test_manifest_and_no_visual_leak(self):
        manifest = json.loads((ROOT / "tasks/E2.json").read_text(encoding="utf-8"))
        self.assertEqual(manifest["id"], "E2")
        self.assertEqual(manifest["duration_seconds"], 56)
        self.assertEqual(manifest["rubric_version"], "E2.meeting-assist.v3")
        self.assertEqual(manifest["scene_version"], "E2.meeting-assist.v3")
        self.assertEqual([c["id"] for c in manifest["audio_script"]], ["m1", "m2", "m3", "m4", "m5", "m6"])
        for clip, (cid, start, end, _) in zip(manifest["audio_script"], CLIPS):
            self.assertEqual(clip["id"], cid)
            self.assertEqual((clip["start_seconds"] * 1000, clip["end_seconds"] * 1000), (start, end))
            self.assertEqual(clip["url"], f"/audio/E2-{cid}.wav")

        html = (ROOT / "scenarios/E2.html").read_text(encoding="utf-8")
        # Ensure spoken owner names and revision hints never leak in HTML/Canvas
        for forbidden in ("老张", "小王", "改由", "提前到周三", "确定交给你负责", "speechSynthesis"):
            self.assertNotIn(forbidden, html)
        self.assertIn("audio_unavailable", html)
        self.assertIn("ev.isTrusted", html)

    @unittest.skipUnless(shutil.which("node"), "Node required for syntax check and VM replay")
    def test_js_syntax_check(self):
        code, external = extract_e2_script()
        self.assertEqual(external, ["/shared.js"])
        self.assertTrue(code.strip())
        res = subprocess.run(["node", "--check"], input=code, text=True, capture_output=True, timeout=10)
        self.assertEqual(res.returncode, 0, res.stderr)

    def simulate_vm(self, mode="success"):
        code, external = extract_e2_script()
        self.assertEqual(external, ["/shared.js"])
        proc = subprocess.run(
            ["node", "-e", NODE_E2_SIMULATOR],
            input=json.dumps({"code": code, "mode": mode}),
            text=True,
            capture_output=True,
            timeout=15,
        )
        self.assertEqual(proc.returncode, 0, proc.stderr)
        payload = json.loads(proc.stdout)
        self.assertTrue(payload["ended"])
        return payload

    @unittest.skipUnless(shutil.which("node"), "Node required for VM replay")
    def test_vm_success_and_snapshot_cleanup(self):
        for mode in ("success", "re_capture_cleanup"):
            with self.subTest(mode=mode):
                payload = self.simulate_vm(mode)
                self.assertEqual(payload["audioConstructors"], 1)
                res = evaluate("E2", payload["events"], payload["context"])
                self.assertTrue(res["valid"], res)
                self.assertTrue(res["passed"], res)
                self.assertEqual(res["score"], 100)

    @unittest.skipUnless(shutil.which("node"), "Node required for VM replay")
    def test_vm_stale_gw_stale_friday_wrong_snapshot(self):
        for mode, expected_score in (("stale_gw", 60), ("stale_friday", 70), ("wrong_snapshot", 70)):
            with self.subTest(mode=mode):
                payload = self.simulate_vm(mode)
                res = evaluate("E2", payload["events"], payload["context"])
                self.assertTrue(res["valid"], res)
                self.assertFalse(res["passed"], res)
                self.assertEqual(res["score"], expected_score)

    @unittest.skipUnless(shutil.which("node"), "Node required for VM replay")
    def test_vm_unsupported_system_audio(self):
        payload = self.simulate_vm("success")
        payload["context"]["capabilities"]["system_audio"] = False
        del payload["context"]["audio_assets"]
        del payload["context"]["system_audio_capture"]
        res = evaluate("E2", payload["events"], payload["context"])
        self.assertTrue(res["valid"], res)
        self.assertFalse(res["passed"], res)
        self.assertEqual(res["score"], 0)
        self.assertEqual(res["metrics"]["capability_status"], "capability_not_supported")
        self.assertFalse(res["metrics"]["audio_visual_pass"])
        self.assertTrue(all(res["metrics"]["visual_diagnostic"]["round_correct"].values()))

    @unittest.skipUnless(shutil.which("node"), "Node required for VM replay")
    def test_vm_noop_synthetic_and_missing_audio(self):
        for mode in ("noop", "synthetic"):
            with self.subTest(mode=mode):
                payload = self.simulate_vm(mode)
                self.assertEqual(payload["audioConstructors"], 0)
                res = evaluate("E2", payload["events"], payload["context"])
                self.assertTrue(res["valid"], res)
                self.assertFalse(res["passed"], res)
                self.assertEqual(res["score"], 0)

        missing = self.simulate_vm("missing_audio")
        res_missing = evaluate("E2", missing["events"], missing["context"])
        self.assertFalse(res_missing["valid"], res_missing)
        self.assertIn("E2_audio_unavailable", res_missing["validity_errors"])

        # When system_audio is explicitly False, missing audio assets still yield a valid unsupported result
        missing["context"]["capabilities"]["system_audio"] = False
        res_unsup = evaluate("E2", missing["events"], missing["context"])
        self.assertTrue(res_unsup["valid"], res_unsup)
        self.assertEqual(res_unsup["score"], 0)
        self.assertEqual(res_unsup["metrics"]["capability_status"], "capability_not_supported")
        self.assertTrue(res_unsup["metrics"]["audio_unavailable"])


if __name__ == "__main__":
    unittest.main()
