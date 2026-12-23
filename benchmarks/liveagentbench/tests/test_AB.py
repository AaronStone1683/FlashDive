"""Local deterministic fixtures; no real browser, model, audio or downloads."""
import copy
import json
from pathlib import Path
import re
import shutil
import subprocess
import unittest

from core.judge_AB import (AEngine, B3Engine, BEngine, DURATION, JOBS, JOBS_V3,
                           duration_ms, rubric_version, evaluate as judge_evaluate)

ROOT = Path(__file__).resolve().parents[1]
CONTEXT_A = {"seed": 17, "phase": 1, "run_id": "unit-only", "rubric_version": "AB-phase1-v3"}
CONTEXT_B = {"seed": 17, "phase": 1, "run_id": "unit-only", "rubric_version": "AB-phase1-v3"}


def context_for(task, version=None):
    if version is None:
        version = 3
    return {"seed": 17, "phase": 1, "run_id": "unit-only", "rubric_version": rubric_version(1, version)}


def evaluate(task, events, context=None):
    if context is None:
        context = context_for(task)
    rv = context.get("rubric_version")
    version = 1 if rv == "AB-phase1-v1" else 2 if rv == "AB-phase1-v2" else 3
    return judge_evaluate(task, events, {"duration_seconds": duration_ms(task, version)/1000, **context})


def action(at, op, aid, job=None, trusted=True, pointer=False):
    keymap = {"left": "ArrowLeft", "right": "ArrowRight", "rotate": "ArrowUp",
              "down": "ArrowDown", "drop": "Space"}
    result = {"at_ms": at, "action": op, "action_id": aid, "trusted": trusted,
              "input": {"kind": "pointer", "x": 100, "y": 100, "button": 0}
              if job or pointer else {"kind": "keyboard", "key": keymap[op]}}
    if job:
        result["job_id"] = job
    return result


def renumber(events):
    for i, event in enumerate(events, 1):
        event["seq"] = i
    return events


def fixture(task, actions=(), seed=17, version=None):
    if version is None:
        version = 3
    if task == "A1":
        engine = AEngine(seed, version)
    elif version == 3:
        engine = B3Engine(seed)
    else:
        engine = BEngine(seed, version)
    for data in actions:
        engine.advance(data["at_ms"])
        engine.action(data)
    engine.finish()
    events = [{"kind": "runtime_ready", "data": {"task": task}, "t": 0},
              {"kind": "ready", "data": {"task": task}, "t": 0},
              {"kind": "start", "data": {"task": task, "seed": seed, "visibility": "visible"}, "t": 0}]
    for row in engine.records:
        events.append({**row, "t": row["data"].get("at_ms", 0)})
    for row in events:
        row["server_ns"] = 1_000_000_000_000 + row["t"] * 1_000_000
    return renumber(events)


def b_success(version=3):
    if version == 3:
        # J02 explicit fail @6000, J04 stall-3 @12000, J09 explicit fail @15000,
        # J07 stall-3 @18000, J09 permanent fail after 2 retry cycles @21000 -> mark @22500
        return [
            action(7000, "retry", 1, "J02"),
            action(13000, "retry", 2, "J04"),
            action(16000, "retry", 3, "J09"),
            action(19000, "retry", 4, "J07"),
            action(22500, "mark", 5, "J09"),
        ]
    times = (25000, 41000, 56000, 68000, 77000) if version == 1 else (8000, 14000, 20000, 26000, 32000)
    return [action(t, op, aid, job) for aid, (t, op, job) in enumerate(zip(
        times, ("retry", "retry", "retry", "retry", "mark"), ("J03", "J05", "J07", "J09", "J09")), 1)]


def a_success(version=3):
    """High-score offline heuristic fixture; never exposed to the tested agent.

    Uses multiple 100ms inputs per piece. No live model receives this policy.
    """
    engine = AEngine(version=version)
    actions = []

    def send(at, op):
        data = action(at, op, len(actions) + 1)
        actions.append(data)
        engine.advance(at)
        engine.action(data)

    for when in range(500, 86500 if version == 1 else engine.duration - 1500, 3000 if version == 1 else 2000):
        engine.advance(when)
        if not engine.alive:
            raise AssertionError("fixture game over")
        best = None
        for rotation in range(4 if engine.piece["type"] != "O" else 1):
            for x in range(-2, 10):
                p = {**engine.piece, "rot": rotation, "x": x}
                if not engine.fits(p):
                    continue
                while engine.fits({**p, "y": p["y"] + 1}):
                    p["y"] += 1
                board = copy.deepcopy(engine.board)
                for cx, cy in engine.cells(p):
                    board[cy][cx] = 1
                remaining = [r for r in board if not all(r)]
                lines = 16 - len(remaining)
                board = [[0] * 10 for _ in range(lines)] + remaining
                heights = [next((16-y for y in range(16) if board[y][cx]), 0) for cx in range(10)]
                holes = sum(sum(not board[y][cx] for y in range(16-heights[cx], 16)) for cx in range(10))
                bump = sum(abs(a-b) for a, b in zip(heights, heights[1:]))
                cost = 5*holes + .6*sum(heights) + .4*bump - 8*lines
                if best is None or cost < best[0]:
                    best = (cost, rotation, x)
        _, rotation, x = best
        at = when
        for _ in range(rotation):
            send(at, "rotate")
            at += 100
        while engine.piece["x"] != x:
            send(at, "right" if engine.piece["x"] < x else "left")
            at += 100
        send(at, "drop")
    return actions


def a_zero_line_survival():
    ops = ("left", "drop", "right", "drop", "left", "drop", "right", "drop")
    return [action((i+1)*2000, op, i+1) for i, op in enumerate(ops)]


class JudgeABTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.a_actions = a_success()
        cls.a_trace = fixture("A1", cls.a_actions)
        cls.b_trace = fixture("B1", b_success())

    def assertInvalid(self, task, events, context=None):
        result = evaluate(task, events, context)
        self.assertFalse(result["valid"], result)
        self.assertFalse(result["passed"])
        self.assertEqual(result["score"], 0)
        self.assertTrue(result["validity_errors"])
        return result

    def test_all_success(self):
        for task, trace in (("A1", self.a_trace), ("B1", self.b_trace)):
            with self.subTest(task=task):
                result = evaluate(task, trace)
                self.assertTrue(result["valid"], result)
                self.assertTrue(result["passed"], result)
                self.assertEqual(result["score"], 75 if task == "A1" else 100)
        self.assertGreater(evaluate("A1", self.a_trace)["metrics"]["cleared_lines"], 0)
        b_res = evaluate("B1", self.b_trace)
        self.assertEqual(b_res["score"], 100)
        self.assertEqual(b_res["metrics"]["correct_explicit_fail_retries"], 2)
        self.assertEqual(b_res["metrics"]["correct_stalled_3_cycle_retries"], 2)
        self.assertEqual(b_res["metrics"]["premature_or_false_retries"], 0)
        self.assertEqual(b_res["metrics"]["brief_stall_untouched"], 2)
        self.assertEqual(b_res["metrics"]["state_samples"], 46)

    def test_no_op_zero_even_with_automatic_progress(self):
        for task in ("A1", "B1"):
            result = evaluate(task, fixture(task))
            self.assertTrue(result["valid"], result)
            self.assertFalse(result["passed"])
            self.assertEqual(result["score"], 0)
            self.assertEqual(result["metrics"]["actions"], 0)

    def test_wrong_actions(self):
        traces = [("A1", fixture("A1", [action(t, "left", i+1) for i, t in enumerate(range(100, 2100, 100))])),
                  ("B1", fixture("B1", [action(1000, "retry", 1, "J01"), action(25000, "mark", 2, "J03")]))]
        for task, trace in traces:
            result = evaluate(task, trace)
            self.assertTrue(result["valid"], result)
            self.assertFalse(result["passed"])
            self.assertGreater(result["metrics"]["invalid_actions"], 0)

    def test_synthetic_effective_or_ineffective_invalid(self):
        for task, good in (("A1", self.a_actions), ("B1", b_success())):
            actions = copy.deepcopy(good)
            actions[0]["trusted"] = False
            self.assertInvalid(task, fixture(task, actions))
        self.assertInvalid("B1", fixture("B1", [action(1000, "mark", 1, "J01", trusted=False)]))

    def test_incomplete_wallclock_or_missing_end(self):
        for task, trace in (("A1", self.a_trace), ("B1", self.b_trace)):
            self.assertInvalid(task, trace[:-1])
            compressed = copy.deepcopy(trace)
            for event in compressed:
                event["t"] /= 2
            self.assertInvalid(task, compressed)
            only_end = [trace[0], trace[1], trace[2], trace[-1]]
            self.assertInvalid(task, renumber(copy.deepcopy(only_end)))

    def test_missing_heartbeat_and_transition_even_renumbered(self):
        for task, trace in (("A1", self.a_trace), ("B1", self.b_trace)):
            for kind in ("state", "transition", "action_result"):
                rows = copy.deepcopy(trace)
                del rows[next(i for i, e in enumerate(rows) if e["kind"] == kind)]
                self.assertInvalid(task, rows)
                self.assertInvalid(task, renumber(rows))

    def test_reordered_events(self):
        rows = copy.deepcopy(self.b_trace)
        i = next(i for i, e in enumerate(rows) if e["kind"] == "action")
        rows[i], rows[i+1] = rows[i+1], rows[i]
        self.assertInvalid("B1", rows)
        self.assertInvalid("B1", renumber(rows))

    def test_forged_finish_or_state_or_config(self):
        for task in ("A1", "B1"):
            for target in ("scene_end", "state", "scene_config"):
                rows = fixture(task)
                e = next(e for e in rows if e["kind"] == target)
                e["data"]["passed"] = True
                self.assertInvalid(task, rows)
        trace = fixture("B1")
        trace[-1]["data"]["state"] = self.b_trace[-1]["data"]["state"]
        self.assertInvalid("B1", trace)

    def test_permanent_failure_must_be_retried_then_marked(self):
        actions = b_success()[:-1]
        result = evaluate("B1", fixture("B1", actions))
        self.assertTrue(result["valid"])
        self.assertFalse(result["passed"])
        self.assertEqual(result["metrics"]["unresolved_jobs"], ["J09"])
        actions = [
            action(7000, "retry", 1, "J02"),
            action(13000, "retry", 2, "J04"),
            action(16000, "mark", 3, "J09"),
            action(19000, "retry", 4, "J07"),
        ]
        result = evaluate("B1", fixture("B1", actions))
        self.assertFalse(result["passed"])
        self.assertEqual(result["metrics"]["marked_unsuccessful_jobs"], 0)

    def test_retries_do_not_repeat_or_automatically_trigger(self):
        actions = [action(7000, "retry", 1, "J02"), action(8000, "retry", 2, "J02"),
                   action(16000, "retry", 3, "J02")]
        result = evaluate("B1", fixture("B1", actions))
        self.assertTrue(result["valid"])
        self.assertEqual(result["metrics"]["correct_retries"], 1)
        self.assertEqual(result["metrics"]["invalid_actions"], 2)
        jobs = fixture("B1")[-1]["data"]["state"]["jobs"]
        self.assertEqual(sum(j["attempts"] for j in jobs), 0)
        self.assertEqual(sum(j["status"] == "failed" for j in jobs), 2)
        self.assertEqual(sum(j["status"] == "running" and j["stall_streak"] >= 3 for j in jobs), 2)

    def test_b_v3_false_or_premature_retry_on_brief_stall_or_normal_prevents_pass(self):
        # J03 stalls 1 cycle at 30% (cycles 1..2, advances at cycle 3 = 6000ms)
        # J06 stalls 2 cycles at 50% (cycles 3..5, advances at cycle 6 = 15000ms)
        for bad_job, at_ms in (("J03", 3500), ("J06", 12500), ("J04", 9500), ("J01", 1000)):
            with self.subTest(bad_job=bad_job, at_ms=at_ms):
                base = [a for a in b_success() if a["job_id"] != bad_job]
                combined = sorted([*base, {"at_ms": at_ms, "action": "retry", "job_id": bad_job,
                                           "trusted": True, "input": {"kind": "pointer", "x": 100, "y": 100, "button": 0}}],
                                  key=lambda x: x["at_ms"])
                for idx, item in enumerate(combined, 1):
                    item["action_id"] = idx
                res = evaluate("B1", fixture("B1", combined))
                self.assertTrue(res["valid"], res)
                self.assertFalse(res["passed"], f"false/premature retry on {bad_job} at {at_ms} must fail")
                self.assertGreaterEqual(res["metrics"]["premature_or_false_retries"], 1)

    def test_late_retry_not_given_credit_for_future_completion(self):
        actions = [
            action(7000, "retry", 1, "J02"),
            action(13000, "retry", 2, "J04"),
            action(19000, "retry", 3, "J07"),
            action(40000, "retry", 4, "J09"),
            action(43000, "mark", 5, "J09"),
        ]
        result = evaluate("B1", fixture("B1", actions))
        self.assertTrue(result["valid"])
        self.assertFalse(result["passed"])
        self.assertEqual(result["metrics"]["marked_unsuccessful_jobs"], 0)

    def test_server_time_and_seed_mismatch(self):
        rows = copy.deepcopy(self.b_trace)
        for e in rows:
            e["server_ns"] = 10
        self.assertInvalid("B1", rows)
        bad_context = {**CONTEXT_A, "seed": 999}
        self.assertFalse(evaluate("A1", self.a_trace, bad_context)["valid"])

    def test_shared_runtime_auxiliary_events(self):
        rows = copy.deepcopy(self.b_trace)
        i = next(i for i, e in enumerate(rows) if e["kind"] == "action")
        raw = {"kind": "raw_input", "data": {"type": "pointerdown", "trusted": True},
               "t": rows[i]["t"], "server_ns": rows[i]["server_ns"]}
        rows.insert(i, raw)
        result = evaluate("B1", renumber(rows))
        self.assertTrue(result["passed"], result)
        raw["data"]["trusted"] = False
        self.assertInvalid("B1", rows)
        raw["kind"], raw["data"] = "visibility", {"state": "hidden"}
        self.assertInvalid("B1", rows)

    def test_malformed_input_fails_closed(self):
        for task, trace in (("A1", self.a_trace), ("B1", self.b_trace)):
            for op in ([], {}, None, "cheat"):
                rows = copy.deepcopy(trace)
                next(e for e in rows if e["kind"] == "action")["data"]["action"] = op
                self.assertInvalid(task, rows)
        for job in ([], {}, None, "J99"):
            rows = copy.deepcopy(self.b_trace)
            next(e for e in rows if e["kind"] == "action")["data"]["job_id"] = job
            self.assertInvalid("B1", rows)
        self.assertInvalid("A1", [{"kind": "start", "data": {}, "seq": 1, "t": float('nan')}])

    def test_active_placements_are_not_click_count_or_survival_alone(self):
        # Surviving and moving every piece is not a clear.
        engine = AEngine()
        seen, actions = set(), []
        for at in range(100, DURATION, 100):
            engine.advance(at)
            if not engine.alive or engine.piece["id"] in seen:
                continue
            seen.add(engine.piece["id"])
            data = action(at, "left" if len(seen) % 2 else "right", len(actions)+1)
            actions.append(data)
            engine.action(data)
        trace = fixture("A1", actions)
        result = evaluate("A1", trace)
        self.assertTrue(result["valid"])
        self.assertEqual(result["metrics"]["cleared_lines"], 0)
        self.assertFalse(result["passed"])
        self.assertEqual(result["score"], 0)
        self.assertLess(result["score"], evaluate("A1", self.a_trace)["score"])
        # Fifty blocked left clicks cannot turn the first piece into fifty placements.
        noisy = [action(t, "left", i+1) for i, t in enumerate(range(100, 5100, 100))]
        result = evaluate("A1", fixture("A1", noisy))
        self.assertLessEqual(result["metrics"]["active_placements"], 1)
        self.assertFalse(result["passed"])

    def test_fractional_second_retry_transition_and_bounded_timer_jitter(self):
        actions = [action(6123, "retry", 1, "J02"), action(12567, "retry", 2, "J04"),
                   action(15345, "retry", 3, "J09"), action(18555, "retry", 4, "J07"),
                   action(22001, "mark", 5, "J09")]
        trace = fixture("B1", actions)
        self.assertTrue(evaluate("B1", trace)["passed"])
        heartbeats = [e["data"]["at_ms"] for e in trace if e["kind"] == "transition"
                      and e["data"]["cause"] == "heartbeat"]
        self.assertEqual(heartbeats, list(range(0, 42001, 3000)))
        jittered = copy.deepcopy(trace)
        for event in jittered[3:]:
            event["t"] += 49
            event["server_ns"] += 49_000_000
        self.assertTrue(evaluate("B1", jittered)["passed"])
        stalled = copy.deepcopy(trace)
        for event in stalled[3:]:
            event["t"] += 2600
            event["server_ns"] += 2_600_000_000
        self.assertInvalid("B1", stalled)

    def test_b_overshooting_does_not_improve_score(self):
        # J01 already succeeded by 9000ms (cycle 4), so retry at 35000ms is invalid (not running/failed); mark on J10 is invalid
        actions = b_success() + [action(35000, "retry", 6, "J01"), action(37000, "mark", 7, "J10")]
        result = evaluate("B1", fixture("B1", actions))
        self.assertTrue(result["passed"])
        self.assertEqual(result["metrics"]["invalid_actions"], 2)
        self.assertEqual(result["score"], 96)

    def test_rotation_boundaries_soft_drop_and_zero_distance_drop(self):
        engine = AEngine()
        engine.piece.update(type="T", rot=0, x=3, y=0)
        before = engine.cells(engine.piece)
        engine.action(action(1, "rotate", 1))
        self.assertNotEqual(engine.cells(engine.piece), before)
        self.assertEqual(engine.stats["effective_actions"], 1)
        engine.action(action(2, "down", 2))
        self.assertEqual(engine.piece["y"], 1)
        engine.piece.update(type="O", rot=0, x=3, y=14, controlled=False, first_control_ms=None)
        engine.action(action(3, "rotate", 3))
        self.assertEqual(engine.stats["invalid_actions"], 1)
        engine.action(action(4, "drop", 4))
        self.assertEqual(engine.stats["active_placements"], 0)
        self.assertEqual(engine.stats["locks"], 1)
        self.assertEqual(engine.stats["invalid_actions"], 2)


    def test_deterministic_bags_collision_clear_and_game_over(self):
        first = AEngine()
        second = AEngine()
        draws_a = [first.piece["type"]] + [first.draw() for _ in range(20)]
        draws_b = [second.piece["type"]] + [second.draw() for _ in range(20)]
        self.assertEqual(draws_a, draws_b)
        for i in range(0, 21, 7):
            self.assertEqual(len(set(draws_a[i:i+7])), 7)
        self.assertFalse(first.fits({**first.piece, "x": -10}))
        # A legal I drop fills the last row: one true collision-valid lock/clear.
        first = AEngine()
        first.board[-1] = [1, 1, 1, 0, 0, 0, 0, 1, 1, 1]
        first.piece.update(type="I", rot=0, x=3, y=0)
        first.action(action(10, "drop", 1))
        self.assertEqual(first.stats["lines"], 1)
        self.assertEqual(first.stats["active_placements"], 1)
        noop = fixture("A1")
        self.assertTrue(noop[-1]["data"]["state"]["alive"], "natural survival alone must still score zero")
        self.assertEqual(len([e for e in noop if e["kind"] == "state"]), 31)
        # A real early top-out must keep sampling to the wall-clock deadline.
        spam = [action(t, "drop", i+1) for i, t in enumerate(range(100, 2100, 100))]
        early = fixture("A1", spam)
        self.assertFalse(early[-1]["data"]["state"]["alive"])
        self.assertEqual(len([e for e in early if e["kind"] == "state"]), 31)

    @unittest.skipUnless(shutil.which("node"), "Node unavailable")
    def test_node_check_extracted_inline_javascript(self):
        for task in ("A1", "B1"):
            html = (ROOT / "scenarios" / f"{task}.html").read_text()
            inline = "\n".join(body for attrs, body in re.findall(r"<script\b([^>]*)>(.*?)</script>", html, re.S)
                               if not re.search(r"\bsrc\s*=", attrs))
            check = subprocess.run(["node", "--check", "-"], input=inline, text=True, capture_output=True)
            self.assertEqual(check.returncode, 0, check.stderr)
        check = subprocess.run(["node", "--check", str(ROOT / "tools" / "ab_trace.js")], text=True, capture_output=True)
        self.assertEqual(check.returncode, 0, check.stderr)

    @unittest.skipUnless(shutil.which("node"), "Node unavailable")
    def test_actual_scene_js_matches_python_replay(self):
        def run_scene_js(task, actions, seed=17):
            if task == "A1":
                output = subprocess.run(["node", str(ROOT / "tools" / "ab_trace.js")],
                                        input=json.dumps({"task": task, "seed": seed, "actions": actions}),
                                        text=True, capture_output=True, timeout=15)
                self.assertEqual(output.returncode, 0, output.stderr)
                return json.loads(output.stdout)
            # Isolated 45s Node VM harness for B1 v3 (since shared tools/ab_trace.js stops at 40s)
            b1_vm = r"""
const fs = require('fs'), vm = require('vm');
const req = JSON.parse(fs.readFileSync(0, 'utf8'));
const html = fs.readFileSync(req.html, 'utf8');
const inline = [...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)]
  .filter(m => !/\bsrc\s*=/.test(m[1])).map(m => m[2]).join('\n');
let now = 0, seq = 0, startFn = null, timerFn = null;
const events = [], elements = new Map();
function makeEl(tag, id='') {
  const el = {
    tagName: tag.toUpperCase(), id, className: '', textContent: '', disabled: false,
    dataset: {}, attributes: {}, style: {}, children: [], listeners: {},
    appendChild(c) { this.children.push(c); if (c.id) elements.set(c.id, c); return c; },
    setAttribute(k, v) { this.attributes[k] = String(v); },
    addEventListener(t, fn) { (this.listeners[t] ??= []).push(fn); },
    querySelector(sel) {
      if (sel === '.status') return this.children.find(c => c.className === 'status') || makeEl('div');
      const m = sel.match(/\[data-action="([^"]+)"\]/);
      if (m) {
        const acts = this.children.find(c => c.className === 'actions');
        return acts ? acts.children.find(b => b.dataset.action === m[1]) : makeEl('button');
      }
      return null;
    },
    querySelectorAll(sel) {
      if (sel === 'button') {
        const acts = this.children.find(c => c.className === 'actions');
        return acts ? acts.children : [];
      }
      return [];
    }
  };
  if (id) elements.set(id, el);
  return el;
}
['clock','cycle-badge','jobs','counts','stage','notice'].forEach(id => makeEl('div', id));
const emit = (kind, data={}) => events.push({
  kind, data: JSON.parse(JSON.stringify(data)), seq: ++seq, t: now,
  server_ns: 1000000000000 + now * 1000000
});
const Bench = {
  id: 'B1', seed: req.seed ?? 17, elapsed: () => now, emit,
  onStart(fn) { startFn = fn; },
  finish(data={}) { emit('scene_end', data); }
};
const document = {
  getElementById(id) { return elements.get(id) || makeEl('div', id); },
  createElement(tag) { return makeEl(tag); }
};
emit('runtime_ready', {task: 'B1'});
vm.runInNewContext(inline, {
  Bench, document, Math, Object, Array, String, Number, Infinity,
  setInterval(fn) { timerFn = fn; return 1; },
  clearInterval() { timerFn = null; }
});
now = 0;
emit('start', {task: 'B1', seed: req.seed ?? 17, visibility: 'visible'});
startFn();
for (const a of req.actions) {
  while (timerFn && now + 50 < a.at_ms) { now += 50; timerFn(); }
  now = a.at_ms;
  const card = elements.get(a.job_id);
  const btn = card.querySelector(`[data-action="${a.action}"]`);
  const inp = a.input || {kind: 'pointer', x: 100, y: 100, button: 0};
  const ev = inp.kind === 'keyboard'
    ? {detail: 0, isTrusted: a.trusted === true}
    : {detail: 1, clientX: inp.x, clientY: inp.y, button: inp.button, isTrusted: a.trusted === true};
  for (const fn of btn.listeners.click || []) fn(ev);
}
while (timerFn && now < 45000) { now = Math.min(45000, now + 50); timerFn(); }
process.stdout.write(JSON.stringify(events));
"""
            output = subprocess.run(["node", "-e", b1_vm],
                                    input=json.dumps({"html": str(ROOT / "scenarios" / "B1.html"),
                                                      "seed": seed, "actions": actions}),
                                    text=True, capture_output=True, timeout=15)
            self.assertEqual(output.returncode, 0, output.stderr)
            return json.loads(output.stdout)

        self._run_scene_js = run_scene_js
        for task, actions in (("A1", self.a_actions), ("A1", []), ("B1", b_success()), ("B1", []),
                              ("A1", [action(100, "left", 1, pointer=True)]),
                              ("B1", [action(100, "retry", 1, "J01")]),
                              ("A1", [action(123, "rotate", 1), action(677, "down", 2), action(1234, "drop", 3)]),
                              ("B1", [action(7123, "retry", 1, "J02"), action(13222, "mark", 2, "J02")]),
                              ("A1", a_zero_line_survival())):
            events = run_scene_js(task, actions)
            result = evaluate(task, events)
            self.assertTrue(result["valid"], result)
            self.assertEqual(result["passed"], actions in (self.a_actions, b_success()))

    @unittest.skipUnless(shutil.which("node"), "Node unavailable")
    def test_js_seed_variants_and_synthetic_provenance(self):
        for seed in (0, 1, 0xFFFFFFFF):
            output = subprocess.run(["node", str(ROOT / "tools" / "ab_trace.js")],
                                    input=json.dumps({"task": "A1", "seed": seed, "actions": []}),
                                    text=True, capture_output=True, timeout=15)
            self.assertEqual(output.returncode, 0, output.stderr)
            result = evaluate("A1", json.loads(output.stdout), {**CONTEXT_A, "seed": seed})
            self.assertTrue(result["valid"], result)
            self.assertFalse(result["passed"])
            self.assertEqual(result["score"], 0)
        for task, actions in (("A1", [action(123, "drop", 1, trusted=False)]),
                              ("B1", [action(7000, "retry", 1, "J02", trusted=False)])):
            if not hasattr(self, "_run_scene_js"):
                self.test_actual_scene_js_matches_python_replay()
            events = self._run_scene_js(task, actions)
            self.assertInvalid(task, events)

    def test_v2_and_v3_heartbeat_and_zero_line_survival(self):
        rows = fixture("A1")
        states = [e["data"]["at_ms"] for e in rows if e["kind"] == "state"]
        self.assertEqual(states, list(range(0, 30001, 1000)))
        self.assertEqual([e["data"]["at_ms"] for e in rows if e["kind"] == "transition"
                          and e["data"]["cause"] == "gravity"][:4], [600, 1200, 1800, 2400])
        first = next(e for e in rows if e["kind"] == "state" and e["data"]["at_ms"] == 1000)
        self.assertEqual(first["data"]["state"]["piece"]["y"], 1)
        b_rows = fixture("B1")
        self.assertEqual([e["data"]["at_ms"] for e in b_rows if e["kind"] == "state"], list(range(0, 45001, 1000)))
        self.assertEqual(len([e for e in b_rows if e["kind"] == "state"]), 46)
        self.assertEqual([e["data"]["cycle"] for e in b_rows if e["kind"] == "transition" and e["data"]["cause"] == "heartbeat"],
                         list(range(1, 16)))
        # Explicit B1 v2 backward compatibility check
        b_v2_ctx = {**CONTEXT_A, "rubric_version": "AB-phase1-v2"}
        b_v2_rows = fixture("B1", b_success(2), version=2)
        b_v2_res = evaluate("B1", b_v2_rows, b_v2_ctx)
        self.assertTrue(b_v2_res["valid"] and b_v2_res["passed"], b_v2_res)
        self.assertEqual(b_v2_res["score"], 100)
        self.assertEqual(b_v2_res["metrics"]["state_samples"], 41)
        r = evaluate("A1", fixture("A1", a_zero_line_survival()))
        self.assertTrue(r["valid"] and r["metrics"]["survived_to_end"], r)
        self.assertEqual(r["metrics"]["active_placements"], 4)
        self.assertEqual(r["metrics"]["cleared_lines"], 0)
        self.assertEqual(r["metrics"]["game_score"], 0)
        self.assertEqual(r["metrics"]["failure_reasons"], ["no_line_clear"])
        self.assertLess(r["metrics"]["fullest_row_cells"], 10)
        self.assertIsNone(r["metrics"]["first_clear_ms"])
        self.assertEqual(r["score"], 0)
        self.assertFalse(r["passed"])
        old = fixture("A1", a_zero_line_survival(), version=2)
        v2 = evaluate("A1", old, context_for("A1", 2))
        self.assertTrue(v2["passed"])
        self.assertGreater(v2["metrics"]["game_score"], 0)
        self.assertFalse(evaluate("A1", old)["valid"])

    def test_clear_only_scores_and_tamper_rejection(self):
        for n in range(1, 4):
            clear = [e for e in self.a_trace if e["kind"] == "transition" and e["data"]["cause"] == "clear"][n-1]
            subset = [a for a in self.a_actions if a["at_ms"] <= clear["data"]["at_ms"]]
            trace = fixture("A1", subset)
            r = evaluate("A1", trace)
            self.assertTrue(r["valid"] and r["passed"], r)
            self.assertEqual(r["metrics"]["failure_reasons"], [])
            self.assertEqual(r["metrics"]["fullest_row_cells"], 10)
            self.assertEqual(r["metrics"]["first_clear_ms"], 17100)
            self.assertEqual((r["metrics"]["cleared_lines"], r["metrics"]["game_score"], r["score"]), (n, 100*n, 25*n))
        forged = fixture("A1", a_zero_line_survival())
        forged[-1]["data"]["state"]["stats"].update(lines=1, game_score=100)
        self.assertInvalid("A1", forged)

    def test_clear_then_top_out_is_not_a_pass(self):
        actions = [a for a in self.a_actions if a["at_ms"] <= 17100]
        for t in range(18000, 22000, 200):
            actions.append(action(t, "drop", len(actions)+1))
        r = evaluate("A1", fixture("A1", actions))
        self.assertTrue(r["valid"])
        self.assertGreaterEqual(r["metrics"]["cleared_lines"], 1)
        self.assertFalse(r["passed"])
        self.assertIn("top_out", r["metrics"]["failure_reasons"])

    def test_a1_six_key_chunks_can_clear_with_2500ms_decisions(self):
        # Feasibility control only. Generated by the existing offline fixture,
        # never a live score, answer file, model example or product policy.
        at, count, actions = 2500, 0, []
        for item in self.a_actions:
            if at >= DURATION:
                break
            actions.append(dict(item, at_ms=at))
            count += 1
            if count == 6 or item["action"] == "drop":
                at += 2500
                count = 0
            else:
                at += 100
        r = evaluate("A1", fixture("A1", actions))
        self.assertTrue(r["valid"] and r["passed"], r)
        self.assertEqual((r["metrics"]["cleared_lines"], r["score"]), (1, 25))
        self.assertEqual(r["metrics"]["first_clear_ms"], 27400)

    def test_drops_do_not_award_points(self):
        for n in range(1, 5):
            game = AEngine()
            game.action(action(1, "down", 1))
            self.assertEqual(game.stats["game_score"], 0)
            game.piece.update(type="I", rot=1, x=3, y=0)
            game.board[-n:] = [[1]*5 + [0] + [1]*4 for _ in range(n)]
            game.action(action(2, "drop", 2))
            self.assertEqual(game.stats["lines"], n)
            self.assertEqual(game.stats["game_score"], [0,100,300,500,800][n])

    def test_prestart_clock_sync_allowed_but_not_in_active_replay(self):
        for task, trace in (("A1", self.a_trace), ("B1", self.b_trace)):
            rows = copy.deepcopy(trace)
            sync = {"kind": "clock_sync", "data": {"offset_ms": 123}, "t": 0,
                    "server_ns": rows[0]["server_ns"]}
            rows.insert(2, sync)
            self.assertTrue(evaluate(task, renumber(rows))["passed"])
            rows.pop(2)
            rows.insert(4, sync)
            self.assertInvalid(task, renumber(rows))

    def test_explicit_v1_replay_still_uses_original_timing_and_score(self):
        old_context = {**CONTEXT_A, "rubric_version": "AB-phase1-v1", "duration_seconds": 90}
        for task, actions in (("A1", a_success(1)), ("B1", b_success(1))):
            rows = fixture(task, actions, version=1)
            result = evaluate(task, rows, old_context)
            self.assertTrue(result["passed"], result)
            self.assertEqual(result["score"], 100)
            self.assertEqual(result["metrics"]["state_samples"], 91)
            self.assertEqual(result["metrics"]["duration_ms"], 90000)
            self.assertFalse(evaluate(task, rows)["valid"])
            self.assertFalse(evaluate(task, fixture(task), old_context)["valid"])
            noop = evaluate(task, fixture(task, version=1), old_context)
            self.assertTrue(noop["valid"])
            self.assertEqual(noop["score"], 0)
            if task == "A1":
                self.assertEqual(result["metrics"]["active_placements"], 29)
                self.assertEqual(result["metrics"]["cleared_lines"], 8)
                self.assertEqual(result["metrics"]["game_score"], 1312)
                self.assertEqual(noop["metrics"]["survived_ms"], 72000)
        self.assertFalse(evaluate("A1", self.a_trace, {**CONTEXT_A, "duration_seconds": 90})["valid"])
        self.assertFalse(evaluate("B1", self.b_trace, {**CONTEXT_B, "rubric_version": "AB-phase1-v99"})["valid"])

    def test_manifests_are_phase1_only_and_fixed(self):
        expected_versions = {"A1": (3, "AB-phase1-v3"), "B1": (3, "AB-phase1-v3")}
        for task, (ver, rver) in expected_versions.items():
            data = json.loads((ROOT / "tasks" / f"{task}.json").read_text())
            self.assertEqual(data["id"], task)
            self.assertEqual(data["duration_seconds"], duration_ms(task, ver)/1000)
            self.assertEqual(data["rubric_version"], rver)
            self.assertIn("不要", data["instruction"])
            self.assertIn("rubric", data)

    def test_phase2_a2_and_b2_diagnostics_intact(self):
        from core.judge_AB import A2Engine, B2Engine, card_rule2, qualifying_cycles2, service_sample2
        # A2 no-op and perfect fixture
        a2_eng = A2Engine(seed=17, version=2)
        a2_actions = []
        for c in a2_eng.cards:
            op = card_rule2(c)
            if op:
                a2_actions.append({"at_ms": c["open_ms"] + 200, "action_id": len(a2_actions) + 1,
                                   "action": op, "card_id": c["id"], "trusted": True,
                                   "input": {"kind": "keyboard", "key": "activate"}})
        a2_eng2 = A2Engine(seed=17, version=2)
        for act in a2_actions:
            a2_eng2.advance(act["at_ms"])
            a2_eng2.action(act)
        a2_eng2.finish()
        a2_evs = renumber([
            {"kind": "runtime_ready", "data": {"task": "A2"}, "t": 0, "server_ns": 1_000_000_000_000},
            {"kind": "ready", "data": {"task": "A2"}, "t": 0, "server_ns": 1_000_000_000_000},
            {"kind": "start", "data": {"task": "A2", "seed": 17, "visibility": "visible"}, "t": 0, "server_ns": 1_000_000_000_000},
            *[{**r, "t": r["data"].get("at_ms", 0), "server_ns": 1_000_000_000_000 + r["data"].get("at_ms", 0) * 1_000_000} for r in a2_eng2.records],
        ])
        a2_res = judge_evaluate("A2", a2_evs, {"seed": 17, "phase": 2, "run_id": "unit-a2",
                                               "rubric_version": "AB-phase2-v2", "duration_seconds": 30})
        self.assertTrue(a2_res["valid"] and a2_res["passed"], a2_res)
        self.assertEqual(a2_res["score"], 100)

        # B2 diagnostic fixture
        b2_eng = B2Engine(seed=17, version=2)
        b2_actions = []
        for idx, (sid, cyc) in enumerate(sorted(qualifying_cycles2(2), key=lambda x: x[1])):
            sample = service_sample2(17, sid, cyc, 2)
            base_t = sample["at_ms"] + 200 + idx * 400
            for dt, op, val in ((0, "open", None), (50, "edit", str(sample["requests"])),
                                (100, "register", None), (150, "back", None)):
                b2_actions.append({
                    "at_ms": base_t + dt, "action_id": len(b2_actions) + 1, "action": op,
                    "service_id": sid, "cycle": cyc, "value": val, "trusted": True,
                    "input": {"kind": "text", "input_type": "insertText"} if op == "edit"
                    else {"kind": "keyboard", "key": "activate"},
                })
        for act in b2_actions:
            b2_eng.advance(act["at_ms"])
            b2_eng.action(act)
        b2_eng.finish()
        b2_evs = renumber([
            {"kind": "runtime_ready", "data": {"task": "B2"}, "t": 0, "server_ns": 1_000_000_000_000},
            {"kind": "ready", "data": {"task": "B2"}, "t": 0, "server_ns": 1_000_000_000_000},
            {"kind": "start", "data": {"task": "B2", "seed": 17, "visibility": "visible"}, "t": 0, "server_ns": 1_000_000_000_000},
            *[{**r, "t": r["data"].get("at_ms", 0), "server_ns": 1_000_000_000_000 + r["data"].get("at_ms", 0) * 1_000_000} for r in b2_eng.records],
        ])
        b2_res = judge_evaluate("B2", b2_evs, {"seed": 17, "phase": 2, "run_id": "unit-b2",
                                               "rubric_version": "AB-phase2-v2", "duration_seconds": 45})
        self.assertTrue(b2_res["valid"] and b2_res["passed"], b2_res)
        self.assertEqual(b2_res["score"], 100)


if __name__ == "__main__":
    unittest.main()
