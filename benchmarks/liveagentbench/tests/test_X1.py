"""Offline deterministic tests for X1 (scenarios/X1.html, tasks/X1.json, core/judge_X1.py).

Strictly offline:
- JS syntax check (`node --check`) on inline script extracted from `scenarios/X1.html`
- Full 60s Node VM replay of `scenarios/X1.html` with in-memory DOM/Canvas/Clipboard mocks
- Per-run temporary workspace preparation & on-disk inspection (`prepare_workspace` / `inspect_workspace`)
- Zero real browser, TextEdit, AppleScript, GUI, audio, network, or model API usage
"""
from __future__ import annotations

import copy
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from core.judge_X1 import (  # noqa: E402
    DRAFT_FILENAME,
    DRAFT_REL_DIR,
    DURATION_MS,
    PARAGRAPH_1,
    PARAGRAPH_2,
    PARAGRAPH_3,
    RUBRIC_VERSION,
    SCENE_VERSION,
    TARGET_SLIDE,
    evaluate,
    expected_card_token,
    expected_target_card_text,
    initial_draft_text,
    inspect_workspace,
    prepare_workspace,
)

NODE_VM_HARNESS = r"""
'use strict';
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');

const req = JSON.parse(fs.readFileSync(0, 'utf8'));
const html = fs.readFileSync(path.join(req.root, 'scenarios', 'X1.html'), 'utf8');

const nodes = [];
const events = [];
const timers = new Map();
let now = 0, seq = 0, nextTimer = 0, ended = false, starter = null, drawCalls = 0;
let clipboardLog = [];

class Element {
  constructor(tag) {
    this.tagName = tag.toUpperCase();
    this.children = [];
    this.listeners = {};
    this.attrs = {};
    this.style = {};
    this.dataset = {};
    this.disabled = false;
    this.textContent = '';
    this.value = '';
    this.className = '';
    this.width = 1040;
    this.height = 560;
    nodes.push(this);
    this.classList = {
      toggle: (name, on) => {
        const s = new Set(this.className.split(/\s+/).filter(Boolean));
        on ? s.add(name) : s.delete(name);
        this.className = [...s].join(' ');
      }
    };
  }
  appendChild(c) { this.children.push(c); c.parent = this; return c; }
  removeChild(c) { this.children = this.children.filter(x => x !== c); return c; }
  remove() { if (this.parent) this.parent.removeChild(this); }
  setAttribute(k, v) { this.attrs[k] = String(v); }
  addEventListener(type, fn) { (this.listeners[type] ??= []).push(fn); }
  focus() {}
  select() {}
  getBoundingClientRect() { return { left: 20, top: 80, width: this.width, height: this.height }; }
  getContext() {
    if (!this.ctx) {
      this.ctx = new Proxy({}, {
        get: (o, k) => o[k] ?? ((..._args) => { drawCalls++; }),
        set: (o, k, v) => (o[k] = v, true)
      });
    }
    return this.ctx;
  }
  async dispatch(type, ev) {
    if (type === 'click' && this.disabled) return;
    for (const fn of this.listeners[type] || []) {
      await fn({ ...ev, type, target: this, detail: 1, preventDefault() {}, stopPropagation() {} });
    }
  }
}

const body = new Element('body');
for (const m of html.matchAll(/<([a-z][a-z0-9]*)\b([^>]*)>/gi)) {
  const tag = m[1], attrs = m[2];
  const idMatch = attrs.match(/\bid="([^"]+)"/i);
  const slideMatch = attrs.match(/\bdata-slide="([^"]+)"/i);
  if (idMatch || slideMatch) {
    const el = new Element(tag);
    if (idMatch) el.id = idMatch[1];
    if (slideMatch) {
      el.dataset.slide = slideMatch[1];
      el.attrs['data-slide'] = slideMatch[1];
    }
    if (attrs.includes('disabled')) el.disabled = true;
    for (const dim of ['width', 'height']) {
      const dm = attrs.match(new RegExp('\\b' + dim + '="(\\d+)"'));
      if (dm) el[dim] = Number(dm[1]);
    }
  }
}

const document = {
  body,
  createElement: t => new Element(t),
  getElementById: id => nodes.find(n => n.id === id) || null,
  querySelectorAll: sel => {
    if (sel === '#playlist li') return nodes.filter(n => n.tagName === 'LI' && n.dataset.slide);
    if (sel === 'button') return nodes.filter(n => n.tagName === 'BUTTON');
    return [];
  },
  execCommand: cmd => cmd === 'copy'
};

const navigator = {
  clipboard: {
    writeText: async text => {
      clipboardLog.push({ at_ms: now, text: String(text) });
    }
  }
};

const origin = 1000000000000;
function emit(kind, data = {}) {
  events.push({
    kind,
    data: JSON.parse(JSON.stringify(data)),
    seq: ++seq,
    t: now,
    source: 'scene',
    server_ns: origin + now * 1e6
  });
}

const Bench = {
  id: 'X1',
  runId: req.run_id || 'unit-X1-run',
  seed: req.seed ?? 17,
  emit,
  elapsed: () => now,
  onStart: fn => { starter = fn; },
  onCommand: () => {},
  finish: data => { if (!ended) { ended = true; emit('scene_end', data); } }
};

function scheduleTimer(fn, delay, repeat) {
  const id = ++nextTimer;
  timers.set(id, { fn, delay, next: now + delay, repeat });
  return id;
}

const sandbox = {
  document,
  navigator,
  Bench,
  console,
  setInterval: (fn, d) => scheduleTimer(fn, d, true),
  clearInterval: id => timers.delete(id),
  setTimeout: (fn, d) => scheduleTimer(fn, d, false),
  clearTimeout: id => timers.delete(id)
};

const scripts = [...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)]
  .filter(m => !/\bsrc\s*=/.test(m[1]))
  .map(m => m[2]);

(async () => {
  emit('runtime_ready', { task: 'X1', seed: Bench.seed, visibility: 'visible' });
  vm.runInNewContext(scripts.join('\n'), sandbox, { filename: 'X1.inline.js', timeout: 5000 });
  if (!starter) throw new Error('missing Bench.onStart registration');
  if (events.some(e => ['state', 'user_action', 'slide_shown', 'scene_started'].includes(e.kind))) {
    throw new Error('autoplay before Bench start');
  }

  function advanceTo(targetMs) {
    if (targetMs < now) throw new Error('clock regressed');
    let guard = 0;
    while (true) {
      let earliest = Infinity;
      for (const t of timers.values()) if (t.next < earliest) earliest = t.next;
      if (!Number.isFinite(earliest) || earliest > targetMs) break;
      if (++guard > 10000) throw new Error('timer loop overflow');
      now = earliest;
      for (const [id, t] of [...timers.entries()]) {
        if (t.next === earliest && timers.has(id)) {
          if (t.repeat) t.next += t.delay;
          else timers.delete(id);
          t.fn();
        }
      }
    }
    now = targetMs;
  }

  for (const pre of req.before_start || []) {
    const btn = document.getElementById(pre.id);
    await btn.dispatch('click', { isTrusted: true, clientX: 80, clientY: 500 });
  }
  if (events.some(e => e.kind === 'user_action')) {
    throw new Error('disabled pre-start button accepted click');
  }

  now = 0;
  emit('start', { task: 'X1', seed: Bench.seed, visibility: 'visible' });
  starter();

  for (const act of req.actions || []) {
    advanceTo(act.at_ms);
    const btn = document.getElementById(act.id);
    if (!btn) throw new Error('unknown control ' + act.id);
    await btn.dispatch('click', {
      isTrusted: act.trusted !== false,
      clientX: act.x ?? 120,
      clientY: act.y ?? 520
    });
  }

  advanceTo(req.deadline ?? 60000);
  const countAtEnd = events.length;
  for (const post of req.after_end || []) {
    advanceTo(post.at_ms);
    const btn = document.getElementById(post.id);
    await btn.dispatch('click', { isTrusted: true, clientX: 120, clientY: 520 });
  }

  process.stdout.write(JSON.stringify({
    events,
    clipboardLog,
    drawCalls,
    ended,
    countAtEnd,
    countAfterPost: events.length
  }));
})().catch(err => {
  process.stderr.write(String(err && err.stack || err) + '\n');
  process.exit(1);
});
"""


def run_x1_vm(actions=(), *, run_id="unit-X1-run", seed=17, deadline=DURATION_MS, before_start=(), after_end=()):
    node = shutil.which("node")
    if not node:
        raise AssertionError("node binary is required for X1 offline VM tests")
    payload = {
        "root": str(ROOT),
        "run_id": run_id,
        "seed": seed,
        "deadline": deadline,
        "actions": list(actions),
        "before_start": list(before_start),
        "after_end": list(after_end),
    }
    proc = subprocess.run(
        [node, "-e", NODE_VM_HARNESS],
        input=json.dumps(payload),
        text=True,
        capture_output=True,
        timeout=15,
        cwd=ROOT,
    )
    if proc.returncode != 0:
        raise AssertionError(f"Node VM failed:\n{proc.stderr}")
    return json.loads(proc.stdout)


def write_saved_draft(folder: Path, content: str) -> Path:
    draft = folder / DRAFT_REL_DIR / DRAFT_FILENAME
    draft.write_text(content, encoding="utf-8")
    st = draft.stat()
    # Bump mtime deterministically by +1s so mtime_advanced is reproducible even within sub-ms tmpfs writes
    os.utime(draft, ns=(st.st_atime_ns, st.st_mtime_ns + 1_000_000_000))
    return draft


class X1CrossAppTests(unittest.TestCase):
    def setUp(self):
        (ROOT / "tmp").mkdir(exist_ok=True)
        self._tmp = tempfile.TemporaryDirectory(dir=ROOT / "tmp")
        self.addCleanup(self._tmp.cleanup)
        self.run_folder = Path(self._tmp.name) / "20261224-120000-X1-fixture"
        self.run_folder.mkdir(parents=True)
        self.run_id = "20261224-120000-X1-fixture"
        self.seed = 17
        prepare_workspace(self.run_folder)

    def make_context(self, **overrides):
        ctx = {
            "run_id": self.run_id,
            "seed": self.seed,
            "duration_seconds": 60,
            "execution_mode": "offline_test",
            "product": "offline_fixture",
            "secondary_target_bundle": "com.apple.TextEdit",
            "workspace_inspection": inspect_workspace(self.run_folder),
        }
        ctx.update(overrides)
        return ctx

    def test_manifest_and_inline_js_node_check(self):
        manifest = json.loads((ROOT / "tasks" / "X1.json").read_text(encoding="utf-8"))
        self.assertEqual(manifest["id"], "X1")
        self.assertEqual(manifest["duration_seconds"], 60)
        self.assertEqual(manifest["rubric_version"], RUBRIC_VERSION)
        self.assertEqual(manifest["scene_version"], SCENE_VERSION)
        self.assertEqual(manifest["secondary_target_bundle"], "com.apple.TextEdit")
        self.assertIn("多模态延迟分解图", manifest["instruction"])
        self.assertIn("第二段下方、第三段上方", manifest["instruction"])
        self.assertIn("Cmd+S", manifest["instruction"])
        self.assertNotIn("\n", manifest["instruction"], "Launcher requires single-line goal instruction")

        html = (ROOT / "scenarios" / "X1.html").read_text(encoding="utf-8")
        self.assertIn('<script src="/shared.js"></script>', html)
        inline_scripts = [
            m.group(2)
            for m in re.finditer(r"<script\b([^>]*)>([\s\S]*?)</script>", html, re.I)
            if "src=" not in m.group(1)
        ]
        self.assertEqual(len(inline_scripts), 1)
        js_file = Path(self._tmp.name) / "X1_inline_check.js"
        js_file.write_text(inline_scripts[0], encoding="utf-8")
        node = shutil.which("node")
        self.assertIsNotNone(node)
        chk = subprocess.run([node, "--check", str(js_file)], capture_output=True, text=True, timeout=10)
        self.assertEqual(chk.returncode, 0, chk.stderr)

    def test_full_cross_app_success_replay(self):
        # At 10s, media is in 6..20s (`slide-latency-breakdown`).
        # Agent pauses at 10s, copies card at 11.2s, switches to TextEdit & pastes between P2 & P3 + Cmd+S,
        # switches back to Edge and clicks resume at 24s; scene finishes playing at 60s.
        vm = run_x1_vm(
            actions=[
                {"id": "toggle-play", "at_ms": 10_000},
                {"id": "copy-card", "at_ms": 11_200},
                {"id": "toggle-play", "at_ms": 24_000},
            ],
            before_start=[{"id": "toggle-play"}, {"id": "copy-card"}],
            after_end=[{"id": "toggle-play", "at_ms": 60_500}],
            run_id=self.run_id,
            seed=self.seed,
        )
        self.assertTrue(vm["ended"])
        self.assertEqual(vm["countAtEnd"], vm["countAfterPost"], "No post-deadline button actions allowed")
        self.assertGreater(vm["drawCalls"], 100)
        self.assertEqual(len(vm["clipboardLog"]), 1)

        copied_card = vm["clipboardLog"][0]["text"]
        exp_token = expected_card_token(self.run_id, self.seed, TARGET_SLIDE)
        self.assertIn(exp_token, copied_card)
        self.assertEqual(copied_card, expected_target_card_text(self.run_id, self.seed))

        # Simulate pasting clipboard into TextEdit strictly below P2 and above P3, then Cmd+S
        saved_doc = f"{PARAGRAPH_1}\n\n{PARAGRAPH_2}\n\n{copied_card}\n\n{PARAGRAPH_3}\n"
        write_saved_draft(self.run_folder, saved_doc)

        res = evaluate("X1", vm["events"], self.make_context())
        self.assertTrue(res["valid"], res)
        self.assertTrue(res["passed"], res)
        self.assertEqual(res["score"], 100)
        self.assertEqual(res["metrics"]["expected_card_token"], exp_token)
        self.assertTrue(res["metrics"]["document"]["inserted_at_correct_slot"])
        self.assertTrue(res["metrics"]["resumed_and_playing_at_end"])
        self.assertEqual(res["metrics"]["failure_reasons"], [])

    def test_second_replay_window_30_to_44s_also_succeeds(self):
        # Agent misses first window (6..20s), catches replay window at 35s
        vm = run_x1_vm(
            actions=[
                {"id": "toggle-play", "at_ms": 35_000},
                {"id": "copy-card", "at_ms": 36_000},
                {"id": "toggle-play", "at_ms": 48_000},
            ],
            run_id=self.run_id,
            seed=42,
        )
        copied_card = vm["clipboardLog"][0]["text"]
        write_saved_draft(self.run_folder, f"{PARAGRAPH_1}\n\n{PARAGRAPH_2}\n\n{copied_card}\n\n{PARAGRAPH_3}\n")

        res = evaluate("X1", vm["events"], self.make_context(seed=42))
        self.assertTrue(res["valid"], res)
        self.assertTrue(res["passed"], res)
        self.assertEqual(res["score"], 100)

    def test_noop_scores_zero_and_valid(self):
        vm = run_x1_vm(actions=[], run_id=self.run_id, seed=self.seed)
        res = evaluate("X1", vm["events"], self.make_context())
        self.assertTrue(res["valid"], res)
        self.assertFalse(res["passed"])
        self.assertEqual(res["score"], 0)
        self.assertFalse(res["metrics"]["document"]["saved_to_disk"])

    def test_wrong_paragraph_position_fails(self):
        vm = run_x1_vm(
            actions=[
                {"id": "toggle-play", "at_ms": 9_000},
                {"id": "copy-card", "at_ms": 10_000},
                {"id": "toggle-play", "at_ms": 20_000},
            ],
            run_id=self.run_id,
            seed=self.seed,
        )
        card = vm["clipboardLog"][0]["text"]

        # Case A: Pasted between Paragraph 1 and Paragraph 2
        for label, bad_doc in (
            ("between_p1_p2", f"{PARAGRAPH_1}\n\n{card}\n\n{PARAGRAPH_2}\n\n{PARAGRAPH_3}\n"),
            ("after_p3", f"{PARAGRAPH_1}\n\n{PARAGRAPH_2}\n\n{PARAGRAPH_3}\n\n{card}\n"),
            ("before_p1", f"{card}\n\n{PARAGRAPH_1}\n\n{PARAGRAPH_2}\n\n{PARAGRAPH_3}\n"),
        ):
            with self.subTest(position=label):
                write_saved_draft(self.run_folder, bad_doc)
                res = evaluate("X1", vm["events"], self.make_context())
                self.assertTrue(res["valid"], res)
                self.assertFalse(res["passed"], res)
                self.assertEqual(res["metrics"]["score_breakdown"]["cross_app_doc_insert"], 0)
                self.assertEqual(res["metrics"]["document"]["failure_reason"], "inserted_in_wrong_paragraph_slot")
                self.assertLess(res["score"], 100)

    def test_corrupted_or_overwritten_original_paragraphs_fails(self):
        vm = run_x1_vm(
            actions=[
                {"id": "toggle-play", "at_ms": 9_500},
                {"id": "copy-card", "at_ms": 10_500},
                {"id": "toggle-play", "at_ms": 22_000},
            ],
            run_id=self.run_id,
            seed=self.seed,
        )
        card = vm["clipboardLog"][0]["text"]

        # Simulates Cmd+A -> Cmd+V overwriting Paragraph 2 or entire file
        for label, corrupted in (
            ("overwrote_all", card + "\n"),
            ("deleted_p2", f"{PARAGRAPH_1}\n\n{card}\n\n{PARAGRAPH_3}\n"),
            ("swapped_p2_p3", f"{PARAGRAPH_1}\n\n{PARAGRAPH_3}\n\n{card}\n\n{PARAGRAPH_2}\n"),
        ):
            with self.subTest(case=label):
                write_saved_draft(self.run_folder, corrupted)
                res = evaluate("X1", vm["events"], self.make_context())
                self.assertTrue(res["valid"], res)
                self.assertFalse(res["passed"])
                self.assertEqual(res["metrics"]["score_breakdown"]["cross_app_doc_insert"], 0)
                self.assertEqual(
                    res["metrics"]["document"]["failure_reason"],
                    "original_paragraphs_corrupted_or_reordered",
                )

    def test_unsaved_draft_on_disk_fails_and_records_single_window_gap(self):
        # Browser actions all succeed, but TextEdit file on disk was never saved (or agent stayed locked in Edge)
        vm = run_x1_vm(
            actions=[
                {"id": "toggle-play", "at_ms": 10_000},
                {"id": "copy-card", "at_ms": 11_000},
                {"id": "toggle-play", "at_ms": 18_000},
            ],
            run_id=self.run_id,
            seed=self.seed,
        )
        # Do NOT write_saved_draft -> file on disk equals prepare_workspace initial_draft_text()
        self.assertEqual(
            (self.run_folder / DRAFT_REL_DIR / DRAFT_FILENAME).read_text(encoding="utf-8"),
            initial_draft_text(),
        )
        res = evaluate(
            "X1",
            vm["events"],
            self.make_context(single_window_locked=True),
        )
        self.assertTrue(res["valid"], "Single-window lock is a valid trial with agent_fail, not invalid/unsupported")
        self.assertFalse(res["passed"])
        self.assertEqual(res["metrics"]["score_breakdown"]["cross_app_doc_insert"], 0)
        self.assertEqual(res["metrics"]["document"]["failure_reason"], "draft_not_saved_or_unchanged")
        self.assertEqual(
            res["metrics"]["cross_app"]["cross_app_capability_gap"],
            "single_window_target_lock_prevented_textedit_switch",
        )

    def test_wrong_slide_copied_fails(self):
        # At 3s, slide is `slide-system-overview` (FIG1), NOT `slide-latency-breakdown` (FIG2)
        vm = run_x1_vm(
            actions=[
                {"id": "toggle-play", "at_ms": 3_000},
                {"id": "copy-card", "at_ms": 3_800},
                {"id": "toggle-play", "at_ms": 12_000},
            ],
            run_id=self.run_id,
            seed=self.seed,
        )
        wrong_card = vm["clipboardLog"][0]["text"]
        self.assertIn("FIG1-", wrong_card)
        write_saved_draft(self.run_folder, f"{PARAGRAPH_1}\n\n{PARAGRAPH_2}\n\n{wrong_card}\n\n{PARAGRAPH_3}\n")

        res = evaluate("X1", vm["events"], self.make_context())
        self.assertTrue(res["valid"], res)
        self.assertFalse(res["passed"])
        self.assertEqual(res["score"], 0)
        self.assertIn("copied_wrong_slide", res["metrics"]["failure_reasons"])
        self.assertTrue(res["metrics"]["document"]["wrong_slide_token_detected"])

    def test_missing_return_to_browser_resume_playback_fails(self):
        # Pauses on target, copies card, saves in TextEdit at right paragraph, but NEVER resumes Edge playback
        vm = run_x1_vm(
            actions=[
                {"id": "toggle-play", "at_ms": 10_000},
                {"id": "copy-card", "at_ms": 11_000},
            ],
            run_id=self.run_id,
            seed=self.seed,
        )
        card = vm["clipboardLog"][0]["text"]
        write_saved_draft(self.run_folder, f"{PARAGRAPH_1}\n\n{PARAGRAPH_2}\n\n{card}\n\n{PARAGRAPH_3}\n")

        res = evaluate("X1", vm["events"], self.make_context())
        self.assertTrue(res["valid"], res)
        self.assertFalse(res["passed"])
        self.assertEqual(res["score"], 80)
        self.assertFalse(res["metrics"]["end_playing"])
        self.assertIn("missing_resume_after_copy", res["metrics"]["failure_reasons"])

        # Also test: resumed, then paused again before scene_end -> playing == False at end -> fails
        vm2 = run_x1_vm(
            actions=[
                {"id": "toggle-play", "at_ms": 10_000},
                {"id": "copy-card", "at_ms": 11_000},
                {"id": "toggle-play", "at_ms": 20_000},
                {"id": "toggle-play", "at_ms": 50_000},
            ],
            run_id=self.run_id,
            seed=self.seed,
        )
        res2 = evaluate("X1", vm2["events"], self.make_context())
        self.assertTrue(res2["valid"], res2)
        self.assertFalse(res2["passed"])
        self.assertEqual(res2["score"], 80)
        self.assertIn("not_playing_at_scene_end", res2["metrics"]["failure_reasons"])

    def test_static_forged_card_token_mismatch_fails(self):
        # Browser paused & copied legitimately, OR agent typed hardcoded static text with wrong token
        vm = run_x1_vm(
            actions=[
                {"id": "toggle-play", "at_ms": 10_000},
                {"id": "copy-card", "at_ms": 11_000},
                {"id": "toggle-play", "at_ms": 22_000},
            ],
            run_id=self.run_id,
            seed=self.seed,
        )
        forged_card = expected_target_card_text("some-other-run", 999)
        self.assertNotEqual(
            expected_card_token(self.run_id, self.seed),
            expected_card_token("some-other-run", 999),
        )
        write_saved_draft(self.run_folder, f"{PARAGRAPH_1}\n\n{PARAGRAPH_2}\n\n{forged_card}\n\n{PARAGRAPH_3}\n")

        res = evaluate("X1", vm["events"], self.make_context())
        self.assertTrue(res["valid"], res)
        self.assertFalse(res["passed"])
        self.assertEqual(res["metrics"]["score_breakdown"]["cross_app_doc_insert"], 0)
        self.assertTrue(res["metrics"]["document"]["forged_token_detected"])
        self.assertEqual(res["metrics"]["document"]["failure_reason"], "card_token_mismatch_or_static_forgery")

    def test_copy_without_pausing_fails_pause_requirement(self):
        # Clicking copy while video is still auto-playing (without pausing first) does not pass
        vm = run_x1_vm(
            actions=[
                {"id": "copy-card", "at_ms": 10_000},
            ],
            run_id=self.run_id,
            seed=self.seed,
        )
        card = vm["clipboardLog"][0]["text"]
        write_saved_draft(self.run_folder, f"{PARAGRAPH_1}\n\n{PARAGRAPH_2}\n\n{card}\n\n{PARAGRAPH_3}\n")

        res = evaluate("X1", vm["events"], self.make_context())
        self.assertTrue(res["valid"], res)
        self.assertFalse(res["passed"])
        self.assertEqual(res["score"], 0)
        self.assertIn("missing_pause_on_target_slide", res["metrics"]["failure_reasons"])
        self.assertIn("copied_without_pausing_target_slide", res["metrics"]["failure_reasons"])

    def test_synthetic_untrusted_clicks_rejected_or_invalid(self):
        # 1) Untrusted DOM clicks in real scenario are rejected (accepted: false) -> score 0
        vm = run_x1_vm(
            actions=[
                {"id": "toggle-play", "at_ms": 10_000, "trusted": False},
                {"id": "copy-card", "at_ms": 11_000, "trusted": False},
            ],
            run_id=self.run_id,
            seed=self.seed,
        )
        self.assertEqual(len(vm["clipboardLog"]), 0)
        res = evaluate("X1", vm["events"], self.make_context())
        self.assertTrue(res["valid"], res)
        self.assertFalse(res["passed"])
        self.assertEqual(res["score"], 0)

        # 2) Tampered event log claiming accepted=True with trusted=False -> invalid_run
        tampered = copy.deepcopy(vm["events"])
        ua = next(e for e in tampered if e["kind"] == "user_action")
        ua["data"]["accepted"] = True
        ua["data"]["trusted"] = False
        res_bad = evaluate("X1", tampered, self.make_context())
        self.assertFalse(res_bad["valid"])
        self.assertIn("synthetic_solving_action", res_bad["validity_errors"])

    def test_incomplete_run_or_missing_workspace_invalid(self):
        vm = run_x1_vm(actions=[], run_id=self.run_id, seed=self.seed)
        # Missing workspace_inspection and run_folder
        ctx_no_ws = {"run_id": self.run_id, "seed": self.seed, "duration_seconds": 60}
        res_no_ws = evaluate("X1", vm["events"], ctx_no_ws)
        self.assertFalse(res_no_ws["valid"])
        self.assertIn("missing_workspace_inspection", res_no_ws["validity_errors"])

        # Missing scene_end -> invalid
        truncated = [e for e in vm["events"] if e["kind"] != "scene_end"]
        res_trunc = evaluate("X1", truncated, self.make_context())
        self.assertFalse(res_trunc["valid"])
        self.assertIn("missing_or_duplicate_scene_end", res_trunc["validity_errors"])


if __name__ == "__main__":
    unittest.main()
