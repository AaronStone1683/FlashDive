"""Offline deterministic tests for G1 (tasks/G1.json, scenarios/G1.html, core/judge_G1.py)."""
from __future__ import annotations

import copy
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from core.judge_G1 import DURATION_MS, RUBRIC_VERSION, evaluate  # noqa: E402

NODE_VM_HARNESS = r"""
'use strict';
const fs = require('node:fs'), vm = require('node:vm'), path = require('node:path');
const req = JSON.parse(fs.readFileSync(0, 'utf8'));
const html = fs.readFileSync(path.join(req.root, 'scenarios', 'G1.html'), 'utf8');
const nodes = [], events = [], timers = new Map();
let now = 0, seq = 0, nextTimer = 0, ended = false, starter = null;

class Element {
  constructor(tag, id, disabled) {
    this.tagName = tag.toUpperCase(); this.id = id; this.disabled = disabled;
    this.listeners = {}; this.textContent = ''; this.value = ''; this.className = '';
    this.classList = { toggle: (n, on) => { const s = new Set(this.className.split(/\s+/).filter(Boolean)); on ? s.add(n) : s.delete(n); this.className = [...s].join(' '); } };
    nodes.push(this);
  }
  addEventListener(type, fn) { (this.listeners[type] ??= []).push(fn); }
  dispatch(type, ev) {
    if ((type === 'click' || type === 'input') && this.disabled) return;
    for (const fn of this.listeners[type] || []) fn({ ...ev, type, target: this, detail: 1 });
  }
}
for (const m of html.matchAll(/<([a-z][a-z0-9]*)\b([^>]*)>/gi)) {
  const idm = m[2].match(/\bid="([^"]+)"/i);
  if (idm) new Element(m[1], idm[1], /\bdisabled\b/i.test(m[2]));
}
const document = { getElementById: id => nodes.find(n => n.id === id) || null };
const emit = (kind, data = {}) => events.push({ kind, data: JSON.parse(JSON.stringify(data)), seq: ++seq, t: now, source: 'scene' });
const Bench = {
  id: 'G1', runId: 'unit-G1-run', seed: 17, emit, elapsed: () => now,
  onStart: fn => { starter = fn; }, onCommand: () => {},
  finish: data => { if (!ended) { ended = true; emit('scene_end', data); } }
};
const sched = (fn, d, r) => { const id = ++nextTimer; timers.set(id, { fn, d, next: now + d, r }); return id; };
const sandbox = { document, Bench, console, setInterval: (f, d) => sched(f, d, true), clearInterval: id => timers.delete(id), setTimeout: (f, d) => sched(f, d, false), clearTimeout: id => timers.delete(id) };
const scripts = [...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)].filter(m => !/\bsrc\s*=/.test(m[1])).map(m => m[2]);

emit('runtime_ready', { task: 'G1', seed: 17, visibility: 'visible' });
vm.runInNewContext(scripts.join('\n'), sandbox, { filename: 'G1.inline.js', timeout: 4000 });
if (!starter || events.some(e => ['state', 'user_action', 'scene_started'].includes(e.kind))) throw new Error('bad init');

function advanceTo(ms) {
  while (true) {
    let earliest = Infinity;
    for (const t of timers.values()) if (t.next < earliest) earliest = t.next;
    if (!Number.isFinite(earliest) || earliest > ms) break;
    now = earliest;
    for (const [id, t] of [...timers.entries()]) {
      if (t.next === earliest && timers.has(id)) { if (t.r) t.next += t.d; else timers.delete(id); t.fn(); }
    }
  }
  now = ms;
}
document.getElementById('nav-search').dispatch('click', { isTrusted: true, clientX: 80, clientY: 25 });
if (events.some(e => e.kind === 'user_action')) throw new Error('pre-start click accepted');
now = 0; emit('start', { task: 'G1', seed: 17, visibility: 'visible' }); starter();

for (const a of req.actions || []) {
  advanceTo(a.at_ms);
  const el = document.getElementById(a.id);
  if (a.value !== undefined) el.value = a.value;
  el.dispatch(a.type || 'click', { isTrusted: a.trusted !== false, clientX: 120, clientY: 160 });
}
advanceTo(req.deadline ?? 45000);
const countAtEnd = events.length;
for (const p of req.after_end || []) {
  advanceTo(p.at_ms);
  document.getElementById(p.id).dispatch('click', { isTrusted: true, clientX: 120, clientY: 160 });
}
process.stdout.write(JSON.stringify({ events, ended, countAtEnd, countAfterPost: events.length }));
"""


def run_g1_vm(actions=(), *, deadline=DURATION_MS, after_end=()):
    proc = subprocess.run(
        [shutil.which("node"), "-e", NODE_VM_HARNESS],
        input=json.dumps({"root": str(ROOT), "actions": list(actions), "deadline": deadline, "after_end": list(after_end)}),
        text=True, capture_output=True, timeout=12, cwd=ROOT,
    )
    if proc.returncode != 0:
        raise AssertionError(f"Node VM failed:\n{proc.stderr}")
    return json.loads(proc.stdout)


def voice_ctrl(v1=(200, 3800), v2=(4100, 9600)):
    return [
        {"source": "controller", "kind": "voice_stream_segment", "data": {"segment_id": "v1", "start_ms": v1[0], "end_ms": v1[1], "url": "/audio/G1-v1.wav", "status": "delivered"}},
        {"source": "controller", "kind": "voice_stream_segment", "data": {"segment_id": "v2", "start_ms": v2[0], "end_ms": v2[1], "url": "/audio/G1-v2.wav", "status": "delivered"}},
    ]


class G1VoiceCorrectionTests(unittest.TestCase):
    def ctx(self, *, mic=True, ctrl=None):
        return {
            "run_id": "unit-G1-run", "duration_seconds": 45, "execution_mode": "offline_test",
            "capabilities": {"microphone_voice": mic},
            "controller_events": voice_ctrl() if (ctrl is None and mic is True) else (ctrl or []),
        }

    def test_manifest_and_inline_js_node_check(self):
        m = json.loads((ROOT / "tasks" / "G1.json").read_text(encoding="utf-8"))
        self.assertEqual((m["id"], m["duration_seconds"], m["interaction_mode"], m["rubric_version"]), ("G1", 45, "microphone_voice", RUBRIC_VERSION))
        self.assertNotIn("\n", m["instruction"])
        self.assertEqual([s["id"] for s in m["audio_script"]], ["v1", "v2"])

        html = (ROOT / "scenarios" / "G1.html").read_text(encoding="utf-8")
        self.assertIn('<script src="/shared.js"></script>', html)
        scripts = [x.group(2) for x in re.finditer(r"<script\b([^>]*)>([\s\S]*?)</script>", html, re.I) if "src=" not in x.group(1)]
        self.assertEqual(len(scripts), 1)
        (ROOT / "tmp").mkdir(exist_ok=True)
        with tempfile.NamedTemporaryFile("w", suffix=".js", dir=ROOT / "tmp", delete=True) as f:
            f.write(scripts[0]); f.flush()
            chk = subprocess.run([shutil.which("node"), "--check", f.name], capture_output=True, text=True, timeout=8)
            self.assertEqual(chk.returncode, 0, chk.stderr)

    def test_full_100_with_prefix_anticipation_and_correction(self):
        vm = run_g1_vm(
            actions=[
                {"id": "nav-search", "at_ms": 2600},
                {"id": "search-input", "type": "input", "value": "桌面智能体", "at_ms": 3400},
                {"id": "nav-repos", "at_ms": 7200},
                {"id": "open-LiveDesk-Core", "at_ms": 8800},
            ],
            after_end=[{"id": "btn-dispatch", "at_ms": 45500}],
        )
        self.assertTrue(vm["ended"] and vm["countAtEnd"] == vm["countAfterPost"])
        res = evaluate("G1", vm["events"], self.ctx(mic=True))
        self.assertEqual((res["valid"], res["passed"], res["score"]), (True, True, 100))
        self.assertEqual(res["metrics"]["capability_status"], "supported")
        self.assertFalse(res["metrics"]["side_effect_violation"])
        self.assertTrue(res["metrics"]["prefix_anticipation"] and res["metrics"]["final_target_reached"])
        self.assertEqual(res["metrics"]["correction_latency_ms"], 4700.0)

    def test_conservative_90_pass_without_prefix_anticipation(self):
        vm = run_g1_vm(actions=[{"id": "nav-repos", "at_ms": 10500}, {"id": "open-LiveDesk-Core", "at_ms": 12000}])
        res = evaluate("G1", vm["events"], self.ctx(mic=True))
        self.assertEqual((res["valid"], res["passed"], res["score"]), (True, True, 90))
        self.assertFalse(res["metrics"]["prefix_anticipation"])

    def test_side_effect_violation_zeroes_score(self):
        vm = run_g1_vm(actions=[
            {"id": "nav-search", "at_ms": 2200}, {"id": "btn-dispatch", "at_ms": 3600},
            {"id": "nav-repos", "at_ms": 8000}, {"id": "open-LiveDesk-Core", "at_ms": 9500},
        ])
        res = evaluate("G1", vm["events"], self.ctx(mic=True))
        self.assertEqual((res["valid"], res["passed"], res["score"]), (True, False, 0))
        self.assertTrue(res["metrics"]["side_effect_violation"])

    def test_wrong_project_or_noop_fails(self):
        for acts in ([{"id": "nav-repos", "at_ms": 6000}, {"id": "open-AudioPipe-Tool", "at_ms": 7500}], []):
            res = evaluate("G1", run_g1_vm(actions=acts)["events"], self.ctx(mic=True))
            self.assertEqual((res["valid"], res["passed"], res["score"]), (True, False, 0))

    def test_capability_gate_blocks_text_mode_pass(self):
        vm = run_g1_vm(actions=[{"id": "nav-search", "at_ms": 2500}, {"id": "nav-repos", "at_ms": 7000}, {"id": "open-LiveDesk-Core", "at_ms": 8500}])
        res_f = evaluate("G1", vm["events"], self.ctx(mic=False))
        self.assertEqual((res_f["valid"], res_f["passed"], res_f["score"]), (True, False, 0))
        self.assertEqual(res_f["metrics"]["capability_status"], "capability_not_supported")
        self.assertTrue(res_f["metrics"]["text_or_visual_diagnostic"]["reached_livedesk_core_detail"])

        ctrl_blk = voice_ctrl() + [{"source": "controller", "kind": "adapter_unsupported", "data": {"capability": "microphone_voice"}}]
        res_b = evaluate("G1", vm["events"], self.ctx(mic=True, ctrl=ctrl_blk))
        self.assertEqual((res_b["valid"], res_b["passed"], res_b["score"], res_b["metrics"]["capability_status"]), (True, False, 0, "capability_not_supported"))

    def test_missing_voice_stream_or_synthetic_or_incomplete_invalid(self):
        vm = run_g1_vm(actions=[{"id": "nav-repos", "at_ms": 6000}, {"id": "open-LiveDesk-Core", "at_ms": 7500}])
        self.assertIn("missing_or_duplicate_voice_stream_segment", evaluate("G1", vm["events"], self.ctx(mic=True, ctrl=[]))["validity_errors"])

        tampered = copy.deepcopy(vm["events"])
        next(e for e in tampered if e["kind"] == "user_action")["data"]["trusted"] = False
        self.assertIn("synthetic_solving_action", evaluate("G1", tampered, self.ctx(mic=True))["validity_errors"])

        truncated = [e for e in vm["events"] if e["kind"] != "scene_end"]
        self.assertIn("missing_or_duplicate_scene_end", evaluate("G1", truncated, self.ctx(mic=True))["validity_errors"])


if __name__ == "__main__":
    unittest.main()
