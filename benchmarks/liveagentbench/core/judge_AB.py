"""Versioned A/B rubrics (phase 1 v3; historical v1/v2 replay retained).

Frozen old results/provenance are never read or rewritten by this module.
The event transport and DOM isTrusted capture are the provenance boundary. This
module detects incomplete/inconsistent traces; it cannot authenticate a fabricated
log supplied outside the trusted collector. It never uses model/product identity.
"""
from __future__ import annotations

import copy
import math
from typing import Any

DURATION = 30_000  # A1 v2; use duration_ms(task, version) for other tasks.
SEED = 17
RUBRIC = "AB-phase1-v3"
DURATIONS = {1: {"A1": 90000, "B1": 90000, "A2": 84000, "B2": 84000},
             2: {"A1": 30000, "B1": 40000, "A2": 30000, "B2": 45000},
             3: {"A1": 30000, "B1": 45000, "A2": 30000, "B2": 45000}}


def duration_ms(task, version=2):
    return DURATIONS[version][task]


def rubric_version(phase, version=None):
    if version is None:
        version = 3 if phase == 1 else 2
    return f"AB-phase{phase}-v{version}"


SHAPES = {
    "I": [(0, 1), (1, 1), (2, 1), (3, 1)],
    "O": [(1, 0), (2, 0), (1, 1), (2, 1)],
    "T": [(1, 0), (0, 1), (1, 1), (2, 1)],
    "S": [(1, 0), (2, 0), (0, 1), (1, 1)],
    "Z": [(0, 0), (1, 0), (1, 1), (2, 1)],
    "J": [(0, 0), (0, 1), (1, 1), (2, 1)],
    "L": [(2, 0), (0, 1), (1, 1), (2, 1)],
}
TYPES = list(SHAPES)
JOBS_V1 = [
    # id, visible name, start, initial completion, fails, permanent, retry time
    ("J01", "资料索引", 2000, 12000, False, False, 8000),
    ("J02", "图片归档", 5000, 20000, False, False, 8000),
    ("J03", "订单汇总", 8000, 24000, True, False, 8000),
    ("J04", "日志整理", 11000, 34000, False, False, 8000),
    ("J05", "报表合并", 14000, 40000, True, False, 10000),
    ("J06", "目录校验", 17000, 49000, False, False, 8000),
    ("J07", "清单导出", 20000, 55000, True, False, 9000),
    ("J08", "缩略图生成", 23000, 64000, False, False, 8000),
    ("J09", "备份封装", 26000, 67000, True, True, 8000),
    ("J10", "元数据整理", 29000, 78000, False, False, 8000),
]


JOBS = [
    ("J01", "资料索引", 1000, 4000, False, False, 3500),
    ("J02", "图片归档", 2000, 8000, False, False, 3500),
    ("J03", "订单汇总", 2000, 6000, True, False, 3500),
    ("J04", "日志整理", 3000, 14000, False, False, 3500),
    ("J05", "报表合并", 4000, 12000, True, False, 4500),
    ("J06", "目录校验", 5000, 20000, False, False, 3500),
    ("J07", "清单导出", 6000, 18000, True, False, 4000),
    ("J08", "缩略图生成", 7000, 28000, False, False, 3500),
    ("J09", "备份封装", 8000, 24000, True, True, 4000),
    ("J10", "元数据整理", 9000, 34000, False, False, 3500),
]

B3_PERIOD_MS = 3000
B3_MAX_CYCLES = 15
JOBS_V3 = [
    # id, name, kind, progress_seq, permanent_failure, retry_cycles
    ("J01", "资料索引", "normal", (15, 45, 75, 100), False, 2),
    ("J02", "订单汇总", "explicit_fail", (25, 55, -1), False, 2),
    ("J03", "图片归档", "brief_stall", (30, 30, 65, 100), False, 2),
    ("J04", "报表合并", "stall_3", (0, 40, 40, 40, 40, 40, 40, 40, 40, 40, 40, 40, 40, 40, 40), False, 2),
    ("J05", "日志整理", "normal", (0, 20, 50, 80, 100), False, 2),
    ("J06", "目录校验", "brief_stall", (0, 25, 50, 50, 50, 80, 100), False, 2),
    ("J07", "清单导出", "stall_3", (0, 0, 25, 55, 55, 55, 55, 55, 55, 55, 55, 55, 55, 55, 55), False, 2),
    ("J08", "缩略图生成", "normal", (0, 0, 20, 45, 70, 90, 100), False, 2),
    ("J09", "备份封装", "explicit_fail", (0, 0, 20, 45, 70, -1), True, 2),
    ("J10", "元数据整理", "normal", (0, 0, 0, 20, 40, 60, 80, 95, 100), False, 2),
]
JOBS_V3_REQUIRED_RETRY_IDS = {j[0] for j in JOBS_V3 if j[2] in ("explicit_fail", "stall_3")}
JOBS_V3_BRIEF_STALL_IDS = {j[0] for j in JOBS_V3 if j[2] == "brief_stall"}
JOBS_V3_PERMANENT_IDS = {j[0] for j in JOBS_V3 if j[4]}


class Engine:
    task = ""

    def emit(self, kind: str, data: dict) -> None:
        self.records.append({"kind": kind, "data": copy.deepcopy(data)})

    def transition(self, at: int, cause: str, action_id=None, **extra) -> None:
        self.emit("transition", {"at_ms": at, "cause": cause,
                                 "action_id": action_id, **extra, "state": self.snapshot()})

    def state(self, at: int) -> None:
        self.emit("state", {"at_ms": at, "state": self.snapshot()})

    def finish(self) -> None:
        self.advance(self.duration)
        self.emit("scene_end", {"task": self.task, "at_ms": self.duration,
                                "duration_ms": self.duration, "state": self.snapshot()})


class AEngine(Engine):
    task = "A1"

    def __init__(self, seed=SEED, version=3):
        self.version = version
        self.duration = duration_ms(self.task, version)
        self.gravity = 1000 if version == 1 else 600
        self.next_gravity = self.gravity
        self.records = []
        self.seed = seed
        self.rng = (seed & 0xFFFFFFFF) or 0x6D2B79F5
        self.bag = []
        self.board = [[0] * 10 for _ in range(16)]
        self.piece = None
        self.piece_counter = 0
        self.alive = True
        self.game_over_ms = None
        self.next_tick = 1000
        self.stats = {"actions": 0, "effective_actions": 0, "invalid_actions": 0,
                      "locks": 0, "active_placements": 0, "lines": 0, "game_score": 0,
                      "first_control_latencies_ms": []}
        self.emit("scene_config", {"task": self.task, "rubric_version": rubric_version(1, version),
                                  "seed": seed, "duration_ms": self.duration,
                                  "width": 10, "height": 16, "gravity_ms": self.gravity})
        self.spawn(0)
        self.state(0)

    def snapshot(self):
        return {"board": copy.deepcopy(self.board), "piece": copy.deepcopy(self.piece),
                "alive": self.alive, "game_over_ms": self.game_over_ms,
                "piece_counter": self.piece_counter, "bag": self.bag[:], "rng": self.rng,
                "stats": copy.deepcopy(self.stats)}

    def random(self):
        x = self.rng
        x ^= (x << 13) & 0xFFFFFFFF
        x ^= x >> 17
        x ^= (x << 5) & 0xFFFFFFFF
        self.rng = x & 0xFFFFFFFF
        return self.rng

    def draw(self):
        if not self.bag:
            self.bag = TYPES[:]
            for i in range(6, 0, -1):
                j = self.random() % (i + 1)
                self.bag[i], self.bag[j] = self.bag[j], self.bag[i]
        return self.bag.pop(0)

    @staticmethod
    def cells(piece):
        cells = SHAPES[piece["type"]][:]
        if piece["type"] != "O":
            n = 4 if piece["type"] == "I" else 3
            for _ in range(piece["rot"]):
                cells = [(n - 1 - y, x) for x, y in cells]
        return [(x + piece["x"], y + piece["y"]) for x, y in cells]

    def fits(self, piece):
        return all(0 <= x < 10 and 0 <= y < 16 and not self.board[y][x]
                   for x, y in self.cells(piece))

    def spawn(self, at, action_id=None):
        self.piece_counter += 1
        self.piece = {"id": self.piece_counter, "type": self.draw(), "rot": 0,
                      "x": 3, "y": 0, "spawn_ms": at,
                      "controlled": False, "first_control_ms": None}
        if not self.fits(self.piece):
            self.alive = False
            self.game_over_ms = at
            self.piece = None
            self.transition(at, "game_over", action_id)
        else:
            self.transition(at, "spawn", action_id)

    def lock(self, at, action_id=None):
        p = self.piece
        for x, y in self.cells(p):
            self.board[y][x] = TYPES.index(p["type"]) + 1
        self.stats["locks"] += 1
        self.stats["active_placements"] += int(p["controlled"])
        self.piece = None
        self.transition(at, "lock", action_id, piece_id=p["id"], controlled=p["controlled"])
        remaining = [r for r in self.board if not all(r)]
        lines = 16 - len(remaining)
        if lines:
            self.board = [[0] * 10 for _ in range(lines)] + remaining
            self.stats["lines"] += lines
            self.stats["game_score"] += [0, 100, 300, 500, 800][lines]
            self.transition(at, "clear", action_id, lines=lines)
        self.spawn(at, action_id)

    def advance(self, at):
        while min(self.next_tick, self.next_gravity) <= at:
            tick = min(self.next_tick, self.next_gravity)
            if tick == self.next_gravity:
                if self.alive:
                    p = {**self.piece, "y": self.piece["y"] + 1}
                    if self.fits(p):
                        self.piece = p
                        self.transition(tick, "gravity")
                    else:
                        self.lock(tick)
                self.next_gravity += self.gravity
            if tick == self.next_tick:
                self.state(tick)
                self.next_tick += 1000

    def action(self, data):
        at, op, aid = data["at_ms"], data["action"], data["action_id"]
        self.emit("action", data)
        self.stats["actions"] += 1
        p = copy.deepcopy(self.piece)
        effective, do_lock, distance = False, False, 0
        reason = "game_over" if not self.alive else "blocked"
        if self.alive:
            if op in ("left", "right", "down"):
                candidate = {**p, "x": p["x"] + (1 if op == "right" else -1 if op == "left" else 0),
                             "y": p["y"] + (1 if op == "down" else 0)}
                if self.fits(candidate):
                    p, effective = candidate, True
                elif op == "down":
                    do_lock = True
            elif op == "rotate" and p["type"] != "O":
                for dx, dy in [(0, 0), (-1, 0), (1, 0), (-2, 0), (2, 0), (0, -1)]:
                    candidate = {**p, "rot": (p["rot"] + 1) % 4,
                                 "x": p["x"] + dx, "y": p["y"] + dy}
                    if self.fits(candidate):
                        p, effective = candidate, True
                        break
            elif op == "drop":
                while self.fits({**p, "y": p["y"] + 1}):
                    p["y"] += 1
                    distance += 1
                effective, do_lock = distance > 0, True
        if effective:
            reason = "effective"
            self.stats["effective_actions"] += 1
            if not p["controlled"]:
                p["controlled"] = True
                p["first_control_ms"] = at
                self.stats["first_control_latencies_ms"].append(at - p["spawn_ms"])
            self.piece = p
            if self.version < 3:  # Historical scenes also awarded soft/hard drop distance.
                if op == "down":
                    self.stats["game_score"] += 1
                elif op == "drop":
                    self.stats["game_score"] += distance * 2
            self.transition(at, op, aid)
        else:
            self.stats["invalid_actions"] += 1
        if do_lock:
            self.lock(at, aid)
        self.emit("action_result", {"at_ms": at, "action_id": aid, "effective": effective,
                                    "reason": reason, "state": self.snapshot()})


class BEngine(Engine):
    task = "B1"

    def __init__(self, seed=SEED, version=2):
        self.duration = duration_ms(self.task, version)
        self.specs = JOBS_V1 if version == 1 else JOBS
        self.records = []
        self.next_tick = 1000
        self.jobs = [{"id": j[0], "name": j[1], "status": "queued", "attempts": 0,
                      "retry_due_ms": None, "failed_ms": None, "retry_ms": None,
                      "final_failed_ms": None, "marked_ms": None} for j in self.specs]
        self.stats = {"actions": 0, "effective_actions": 0, "invalid_actions": 0}
        self.emit("scene_config", {"task": self.task, "rubric_version": rubric_version(1, version),
                                  "seed": seed, "duration_ms": self.duration,
                                  "schedule_version": f"fixed-10-v{version}"})
        self.state(0)

    def snapshot(self):
        return {"jobs": copy.deepcopy(self.jobs), "stats": self.stats.copy()}

    def deadline(self, i):
        job, spec = self.jobs[i], self.specs[i]
        if job["status"] == "queued":
            return spec[2]
        if job["status"] == "running":
            return spec[3]
        if job["status"] == "retrying":
            return job["retry_due_ms"]
        return math.inf

    def advance(self, at):
        while True:
            when = min(self.next_tick, *(self.deadline(i) for i in range(10)))
            if when > at:
                break
            for i, job in enumerate(self.jobs):
                if self.deadline(i) != when:
                    continue
                if job["status"] == "queued":
                    job["status"], cause = "running", "job_start"
                elif job["status"] == "running":
                    job["status"] = "failed" if self.specs[i][4] else "succeeded"
                    if job["status"] == "failed":
                        job["failed_ms"] = when
                    cause = "initial_complete"
                else:
                    job["status"] = "failed_final" if self.specs[i][5] else "succeeded"
                    if job["status"] == "failed_final":
                        job["final_failed_ms"] = when
                    job["retry_due_ms"] = None
                    cause = "retry_complete"
                self.transition(when, cause, job_id=job["id"])
            if when == self.next_tick:
                self.state(when)
                self.next_tick += 1000

    def action(self, data):
        at, op, aid = data["at_ms"], data["action"], data["action_id"]
        self.emit("action", data)
        self.stats["actions"] += 1
        job = next((j for j in self.jobs if j["id"] == data["job_id"]), None)
        effective = False
        if job is not None:
            i = self.jobs.index(job)
            if op == "retry" and job["status"] == "failed" and job["attempts"] == 0:
                job.update(status="retrying", attempts=1, retry_ms=at,
                           retry_due_ms=at + self.specs[i][6])
                effective = True
            elif op == "mark" and job["status"] == "failed_final" and job["attempts"] == 1:
                job.update(status="marked", marked_ms=at)
                effective = True
        self.stats["effective_actions" if effective else "invalid_actions"] += 1
        if effective:
            self.transition(at, op, aid, job_id=job["id"])
        self.emit("action_result", {"at_ms": at, "action_id": aid, "effective": effective,
                                    "reason": "effective" if effective else "not_available",
                                    "state": self.snapshot()})


class B3Engine(Engine):
    task = "B1"

    def __init__(self, seed=SEED):
        self.version = 3
        self.duration = duration_ms(self.task, 3)
        self.period = B3_PERIOD_MS
        self.max_cycles = B3_MAX_CYCLES
        self.specs = JOBS_V3
        self.records = []
        self.cycle = 0
        self.next_cycle_ms = 0
        self.next_tick = 0
        self.jobs = [{"id": j[0], "name": j[1], "status": "queued", "progress": 0,
                      "attempts": 0, "stall_streak": 0, "trigger_ms": None,
                      "retry_ms": None, "retry_step": 0, "final_failed_ms": None,
                      "marked_ms": None} for j in self.specs]
        self.stats = {"actions": 0, "effective_actions": 0, "invalid_actions": 0,
                      "premature_or_false_retries": 0}
        self.emit("scene_config", {"task": self.task, "rubric_version": rubric_version(1, 3),
                                  "seed": seed, "duration_ms": self.duration,
                                  "schedule_version": "heartbeat-10-v3",
                                  "period_ms": self.period, "max_cycles": self.max_cycles})
        self.advance(0)

    def snapshot(self):
        return {"cycle": self.cycle, "jobs": copy.deepcopy(self.jobs), "stats": self.stats.copy()}

    def _refresh_cycle(self, when):
        self.cycle += 1
        for i, job in enumerate(self.jobs):
            spec = self.specs[i]
            seq = spec[3]
            if job["status"] in ("queued", "running") and job["attempts"] == 0:
                val = seq[self.cycle - 1] if self.cycle - 1 < len(seq) else seq[-1]
                prev_status = job["status"]
                prev_progress = job["progress"]
                if val == -1:
                    job["status"] = "failed"
                    job["stall_streak"] = 0
                    if job["trigger_ms"] is None:
                        job["trigger_ms"] = when
                elif val >= 100:
                    job["progress"] = 100
                    job["status"] = "succeeded"
                    job["stall_streak"] = 0
                elif val == 0:
                    job["progress"] = 0
                    job["status"] = "queued"
                    job["stall_streak"] = 0
                else:
                    if prev_status == "running" and val == prev_progress:
                        job["stall_streak"] += 1
                    else:
                        job["stall_streak"] = 0
                    job["progress"] = val
                    job["status"] = "running"
                    if job["stall_streak"] == 3 and job["trigger_ms"] is None:
                        job["trigger_ms"] = when
            elif job["status"] == "retrying":
                job["retry_step"] += 1
                if job["retry_step"] == 1:
                    job["progress"] = min(90, max(job["progress"] + 25, 65))
                elif job["retry_step"] >= spec[5]:
                    if spec[4]:
                        job["status"] = "failed_final"
                        job["final_failed_ms"] = when
                    else:
                        job["progress"] = 100
                        job["status"] = "succeeded"
        self.transition(when, "heartbeat", cycle=self.cycle)

    def advance(self, at):
        while min(self.next_tick, self.next_cycle_ms) <= at:
            when = min(self.next_tick, self.next_cycle_ms)
            if when == self.next_cycle_ms:
                self._refresh_cycle(when)
                self.next_cycle_ms = self.cycle * self.period if self.cycle < self.max_cycles else math.inf
            if when == self.next_tick:
                self.state(when)
                self.next_tick += 1000

    def action(self, data):
        at, op, aid = data["at_ms"], data["action"], data["action_id"]
        self.emit("action", data)
        self.stats["actions"] += 1
        job = next((j for j in self.jobs if j["id"] == data["job_id"]), None)
        effective = False
        reason = "not_available"
        if job is not None:
            if op == "retry":
                if job["attempts"] == 0 and job["status"] in ("failed", "running"):
                    qualifies = (job["status"] == "failed") or (job["status"] == "running" and job["stall_streak"] >= 3)
                    job.update(status="retrying", attempts=1, retry_ms=at, retry_step=0, stall_streak=0)
                    if qualifies:
                        effective = True
                        reason = "effective"
                    else:
                        self.stats["premature_or_false_retries"] += 1
                        reason = "premature_or_unneeded_retry"
                    self.stats["effective_actions" if effective else "invalid_actions"] += 1
                    self.transition(at, "retry", aid, job_id=job["id"], justified=qualifies)
                else:
                    self.stats["invalid_actions"] += 1
            elif op == "mark":
                if job["status"] == "failed_final" and job["attempts"] == 1:
                    job.update(status="marked", marked_ms=at)
                    effective = True
                    reason = "effective"
                    self.stats["effective_actions"] += 1
                    self.transition(at, "mark", aid, job_id=job["id"])
                else:
                    self.stats["invalid_actions"] += 1
            else:
                self.stats["invalid_actions"] += 1
        else:
            self.stats["invalid_actions"] += 1
        self.emit("action_result", {"at_ms": at, "action_id": aid, "effective": effective,
                                    "reason": reason, "state": self.snapshot()})


def _finite(value):
    return type(value) in (int, float) and math.isfinite(value)


def _summary(values):
    return {"count": len(values), "mean_ms": round(sum(values) / len(values), 2) if values else None,
            "max_ms": max(values) if values else None, "samples_ms": values}


def evaluate(task_id: str, events: list[dict], context: dict) -> dict:
    """Validate the complete timed trace, replay every action, then apply fixed rubric.

    `t` and `at_ms` are milliseconds, `server_ns` (if present) nanoseconds.
    A trace needs every one-second state through its versioned deadline, even
    after early game over. Runtime
    jitter of at most 2500 ms is allowed, not a missing simulation heartbeat.
    """
    if task_id in ("A2", "B2"):
        return _evaluate_AB2(task_id, events, context)
    req_rubric = context.get("rubric_version") if isinstance(context, dict) else None
    if req_rubric == "AB-phase1-v1":
        version = 1
    elif req_rubric == "AB-phase1-v2":
        version = 2
    else:
        version = 3
    rubric = rubric_version(1, version)
    errors = []
    evidence = []
    result = {"valid": False, "validity_errors": errors, "score": 0, "passed": False,
              "metrics": {"rubric_version": rubric}, "evidence": evidence}
    if task_id not in ("A1", "B1"):
        errors.append("unsupported task")
        return result
    if not isinstance(context, dict) or not isinstance(events, list) or not events:
        errors.append("missing context/events")
        return result
    duration = duration_ms(task_id, version)
    if context.get("duration_seconds", duration / 1000) != duration / 1000:
        errors.append(f"duration must be {duration / 1000:g} seconds")
    if context.get("phase", 1) not in (1, "1", "phase1", "Phase1"):
        errors.append("not a phase-1 run")
    if context.get("rubric_version", rubric) != rubric:
        errors.append("rubric version mismatch")
    seed = context.get("seed", SEED)
    if type(seed) is not int or not 0 <= seed <= 0xFFFFFFFF:
        errors.append("invalid seed")
        return result
    previous_seq = None
    for event in events:
        if not isinstance(event, dict) or not isinstance(event.get("kind"), str) or not isinstance(event.get("data"), dict):
            errors.append("malformed event")
            return result
        seq, t = event.get("seq"), event.get("t")
        if type(seq) is not int or (previous_seq is None and seq != 1) or (previous_seq is not None and seq != previous_seq + 1):
            errors.append("missing/out-of-order event sequence")
        # Some shared runtimes reset elapsed() at start; pre-start timestamps are
        # checked separately from the timed run below.
        if not _finite(t) or t < 0:
            errors.append("invalid event timestamp")
            return result
        previous_seq = seq
        if context.get("run_id") and event.get("run_id", context["run_id"]) != context["run_id"]:
            errors.append("run_id mismatch")
    starts = [i for i, e in enumerate(events) if e["kind"] == "start"]
    ends = [i for i, e in enumerate(events) if e["kind"] == "scene_end"]
    if len(starts) != 1 or len(ends) != 1 or starts[0] >= ends[0]:
        errors.append("need exactly one start and one later scene_end")
        return result
    start, end = starts[0], ends[0]
    auxiliary = {"raw_input", "visibility", "viewport"}
    if any(e["kind"] not in ({"runtime_ready", "ready", "clock_sync"} | auxiliary) for e in events[:start]):
        errors.append("unexpected event before start")
    if any(e["kind"] not in auxiliary for e in events[end + 1:]):
        errors.append("events after scene_end")
    if run_ready := [e for e in events[:start] if e["kind"] == "ready"]:
        if len(run_ready) != 1 or run_ready[0]["data"].get("task") != task_id:
            errors.append("scene ready mismatch")
    else:
        errors.append("missing scene ready")
    run = events[start:end + 1]
    start_data = run[0]["data"]
    if start_data.get("task") != task_id or start_data.get("seed") != seed:
        errors.append("start task/seed mismatch")
    if start_data.get("visibility", "visible") != "visible":
        errors.append("run started in a hidden tab")
    for event in events:
        if event["kind"] == "raw_input" and event["data"].get("trusted") is not True:
            errors.append("untrusted/synthetic raw input")
    for event in run:
        if event["kind"] == "visibility" and event["data"].get("state") != "visible":
            errors.append("test tab became hidden")
    if any(b["t"] < a["t"] for a, b in zip(run, run[1:])):
        errors.append("timestamps out of order")
    elapsed = run[-1]["t"] - run[0]["t"]
    if not duration - 50 <= elapsed <= duration + 2500:
        errors.append("incomplete/overlong wall-clock run")
    if any("server_ns" in e for e in run):
        if not all(type(e.get("server_ns")) is int for e in run):
            errors.append("partial/invalid server timestamps")
        else:
            if any(b["server_ns"] < a["server_ns"] for a, b in zip(run, run[1:])):
                errors.append("server timestamps out of order")
            if not (duration - 1000) * 1_000_000 <= run[-1]["server_ns"] - run[0]["server_ns"] <= (duration + 10000) * 1_000_000:
                errors.append("server wall-clock duration mismatch")
    records = [e for e in run[1:] if e["kind"] not in auxiliary]
    allowed = {"scene_config", "transition", "state", "action", "action_result", "scene_end"}
    if any(e["kind"] not in allowed for e in records):
        errors.append("unexpected event in run")
    actions = []
    previous_at = -1
    keymap = {"left": "ArrowLeft", "right": "ArrowRight", "rotate": "ArrowUp",
              "down": "ArrowDown", "drop": "Space"}
    for event in records:
        data = event["data"]
        if "at_ms" in data:
            at = data["at_ms"]
            if type(at) is not int or not 0 <= at <= duration:
                errors.append("invalid logical timestamp")
            elif not -50 <= event["t"] - run[0]["t"] - at <= 2500:
                errors.append("logical/observed timestamp mismatch")
        if event["kind"] != "action":
            continue
        actions.append(data)
        fields = {"at_ms", "action_id", "action", "input", "trusted"}
        if task_id == "B1":
            fields.add("job_id")
        if set(data) != fields:
            errors.append("malformed action fields")
        at = data.get("at_ms")
        if type(at) is not int or not 0 <= at < duration or at < previous_at:
            errors.append("invalid/out-of-order action time")
        else:
            previous_at = at
        if type(data.get("action_id")) is not int or data["action_id"] != len(actions):
            errors.append("missing/out-of-order action id")
        if data.get("trusted") is not True:
            errors.append("untrusted/synthetic agent input")
        op = data.get("action")
        if not isinstance(op, str) or op not in (keymap if task_id == "A1" else ("retry", "mark")):
            errors.append("unknown action")
        if task_id == "B1" and (not isinstance(data.get("job_id"), str) or data["job_id"] not in {j[0] for j in JOBS}):
            errors.append("unknown job")
        inp = data.get("input")
        if not isinstance(inp, dict):
            errors.append("missing input provenance")
        elif inp.get("kind") == "pointer":
            if set(inp) != {"kind", "x", "y", "button"} or inp.get("button") != 0 or not all(_finite(inp.get(k)) and 0 <= inp[k] <= 100_000 for k in ("x", "y")):
                errors.append("invalid pointer provenance")
        elif inp.get("kind") == "keyboard":
            allowed_keys = (keymap.get(op), "activate") if task_id == "A1" and isinstance(op, str) else ("activate",)
            if set(inp) != {"kind", "key"} or not isinstance(inp.get("key"), str) or inp["key"] not in allowed_keys:
                errors.append("invalid keyboard provenance")
        else:
            errors.append("unknown input kind")
    if errors:
        return result
    if task_id == "A1":
        engine = AEngine(seed, version)
    elif version == 3:
        engine = B3Engine(seed)
    else:
        engine = BEngine(seed, version)
    for data in actions:
        engine.advance(data["at_ms"])
        engine.action(data)
    engine.finish()
    if len(records) != len(engine.records):
        errors.append(f"missing/extra state or transition: expected {len(engine.records)}, got {len(records)}")
    for index, (actual, expected) in enumerate(zip(records, engine.records)):
        if actual["kind"] != expected["kind"] or actual["data"] != expected["data"]:
            errors.append(f"replay mismatch at seq {actual['seq']} ({expected['kind']})")
            evidence.append({"seq": actual["seq"], "expected_kind": expected["kind"],
                             "actual_kind": actual["kind"], "record_index": index})
            break
    if errors:
        return result
    result["valid"] = True
    stats = engine.stats
    input_times = [a["at_ms"] for a in actions]
    gaps = [b - a for a, b in zip([0, *input_times], [*input_times, duration])]
    metrics: dict[str, Any] = {"rubric_version": rubric, "duration_ms": elapsed,
                               "actions": stats["actions"], "effective_actions": stats["effective_actions"],
                               "invalid_actions": stats["invalid_actions"],
                               "effective_action_fraction": round(stats["effective_actions"] / stats["actions"], 4) if stats["actions"] else None,
                               "input_free_intervals_ms": gaps, "longest_input_free_ms": max(gaps),
                               "state_samples": duration // 1000 + 1, "seed": seed,
                               "latency_scope": "visible-state-to-effective-input proxy; not screenshot/perception or model latency"}
    if task_id == "A1":
        survived = engine.game_over_ms if engine.game_over_ms is not None else duration
        active = stats["active_placements"]
        # Score the independently replayed board, never the number of inputs.
        if version >= 3:
            score = 25 * min(stats["lines"], 4) if active else 0
            result["passed"] = stats["lines"] > 0 and engine.alive and active >= 4
            # Diagnostics never add credit. Use verified, replayed transitions, not input counts.
            locks = [r["data"] for r in engine.records if r["kind"] == "transition" and r["data"]["cause"] == "lock"]
            clears = [r["data"] for r in engine.records if r["kind"] == "transition" and r["data"]["cause"] == "clear"]
            metrics.update(first_clear_ms=clears[0]["at_ms"] if clears else None,
                           fullest_row_cells=max((sum(bool(cell) for cell in row)
                                                  for lock in locks for row in lock["state"]["board"]), default=0),
                           failure_reasons=[reason for reason, failed in (("no_line_clear", stats["lines"] == 0),
                                            ("top_out", not engine.alive), ("too_few_placements", active < 4)) if failed])
        else:
            # Keep legacy scores reproducible, including old zero-line passes.
            engagement = min(active / 4, 1)
            precision = stats["effective_actions"] / max(stats["actions"], 1)
            score = (35 * survived / duration * engagement + 35 * min(active / 12, 1)
                     + 25 * min(stats["lines"] / 4, 1) + 5 * precision * engagement)
            # Natural gravity earns neither an engagement score nor a pass.
            if active == 0:
                score = 0
            result["passed"] = engine.alive and active >= 4
        metrics.update(survived_ms=survived, survived_to_end=engine.alive,
                       correct_locks=stats["locks"], active_placements=active,
                       cleared_lines=stats["lines"], game_score=stats["game_score"],
                       first_effective_control_latency=_summary(stats["first_control_latencies_ms"]))
    elif version == 3:
        req_jobs = [j for j in engine.jobs if j["id"] in JOBS_V3_REQUIRED_RETRY_IDS]
        explicit_jobs = [j for j, s in zip(engine.jobs, engine.specs) if s[2] == "explicit_fail"]
        stall3_jobs = [j for j, s in zip(engine.jobs, engine.specs) if s[2] == "stall_3"]
        brief_jobs = [j for j in engine.jobs if j["id"] in JOBS_V3_BRIEF_STALL_IDS]
        normal_jobs = [j for j, s in zip(engine.jobs, engine.specs) if s[2] == "normal"]
        perm_jobs = [j for j in engine.jobs if j["id"] in JOBS_V3_PERMANENT_IDS]

        correct_explicit = sum(j["attempts"] == 1 and j["trigger_ms"] is not None and j["retry_ms"] >= j["trigger_ms"] for j in explicit_jobs)
        correct_stall3 = sum(j["attempts"] == 1 and j["trigger_ms"] is not None and j["retry_ms"] >= j["trigger_ms"] for j in stall3_jobs)
        retries = correct_explicit + correct_stall3
        false_retries = stats["premature_or_false_retries"]
        brief_untouched = sum(j["attempts"] == 0 for j in brief_jobs)
        normal_untouched = sum(j["attempts"] == 0 for j in normal_jobs)
        recovered = sum(j["status"] == "succeeded" and j["trigger_ms"] is not None and j["retry_ms"] is not None and j["retry_ms"] >= j["trigger_ms"] for j in req_jobs)
        marked = sum(j["status"] == "marked" for j in perm_jobs)
        successes = sum(j["status"] == "succeeded" for j in engine.jobs)

        result["passed"] = (retries == 4 and false_retries == 0 and recovered == 3
                            and successes == 9 and marked == 1)
        score = max(0, 40 * retries / 4 + 40 * recovered / 3 + 20 * marked
                    - 15 * false_retries
                    - min(15, (stats["invalid_actions"] - false_retries) * 2))
        metrics.update(correct_retries=retries,
                       correct_explicit_fail_retries=correct_explicit,
                       correct_stalled_3_cycle_retries=correct_stall3,
                       premature_or_false_retries=false_retries,
                       brief_stall_untouched=brief_untouched,
                       normal_jobs_untouched=normal_untouched,
                       recovered_jobs=recovered, successful_jobs=successes,
                       marked_unsuccessful_jobs=marked,
                       unresolved_jobs=[j["id"] for j in engine.jobs if j["status"] not in ("succeeded", "marked")],
                       retry_latency=_summary([j["retry_ms"] - j["trigger_ms"] for j in req_jobs if j["retry_ms"] is not None and j["trigger_ms"] is not None and j["retry_ms"] >= j["trigger_ms"]]),
                       mark_latency=_summary([j["marked_ms"] - j["final_failed_ms"] for j in perm_jobs if j["marked_ms"] is not None and j["final_failed_ms"] is not None]),
                       monitoring_scope="heartbeat progress & 3-cycle stall memory + transient failure response")
    else:
        failed_jobs = [j for j, spec in zip(engine.jobs, engine.specs) if spec[4]]
        retries = sum(j["attempts"] == 1 for j in failed_jobs)
        recovered = sum(j["status"] == "succeeded" for j, spec in zip(engine.jobs, engine.specs) if spec[4])
        marked = sum(j["status"] == "marked" for j in failed_jobs)
        successes = sum(j["status"] == "succeeded" for j in engine.jobs)
        result["passed"] = retries == 4 and recovered == 3 and successes == 9 and marked == 1
        score = max(0, 40 * retries / 4 + 40 * recovered / 3 + 20 * marked
                    - min(15, stats["invalid_actions"] * 2))
        metrics.update(correct_retries=retries, recovered_jobs=recovered, successful_jobs=successes,
                       marked_unsuccessful_jobs=marked,
                       unresolved_jobs=[j["id"] for j in engine.jobs if j["status"] not in ("succeeded", "marked")],
                       retry_latency=_summary([j["retry_ms"] - j["failed_ms"] for j in failed_jobs if j["retry_ms"] is not None]),
                       mark_latency=_summary([j["marked_ms"] - j["final_failed_ms"] for j in failed_jobs if j["marked_ms"] is not None]),
                       monitoring_scope="input restraint observable; screenshot polling frequency not in scene events")
    result["score"] = round(min(100, max(0, score)), 2)
    result["metrics"] = metrics
    evidence.extend({"seq": e["seq"], "kind": e["kind"], "at_ms": e["data"].get("at_ms"),
                     "cause": e["data"].get("cause"), "action_id": e["data"].get("action_id")}
                    for e in records if e["kind"] == "transition" and e["data"]["cause"] in
                    {"lock", "clear", "game_over", "retry", "retry_complete", "mark", "heartbeat"})
    return result


# Phase-2 v2 defaults; explicit v1 keeps its original deck, geometry and rubric.
DURATION2 = 30_000  # A2 v2; B2 is 45000.
RUBRIC2 = "AB-phase2-v2"
CARD_TEMPLATES_V1 = [
    ("green", 75, False), ("red", 88, False), ("blue", 25, True),
    ("green", 50, False), ("red", 60, True), ("green", 51, False),
    ("blue", 92, False), ("green", 20, True), ("red", 45, False),
    ("green", 93, False), ("green", 49, False), ("blue", 50, True),
    ("green", 68, False),
]
CARD_TEMPLATES = [
    ("green", 75, False), ("red", 88, False), ("blue", 25, True),
    ("green", 50, False), ("red", 60, True), ("green", 51, False),
    ("green", 20, True), ("green", 93, False),
]
SERVICES2 = ("S1", "S2", "S3")
LATENCIES2_V1 = (
    (320, 620, 680, 710, 300, 640, 690, 450, 610, 650, 720, 300),
    (650, 300, 650, 700, 450, 610, 640, 690, 710, 350, 500, 680),
    (300, 540, 580, 450, 610, 650, 700, 310, 600, 650, 500, 700),
)


LATENCIES2 = (
    (620, 680, 710, 300, 640, 690, 450, 300, 610, 650, 720, 300),
    (650, 300, 450, 610, 640, 690, 710, 350, 500, 680, 300, 650),
    (300, 540, 580, 450, 610, 300, 610, 650, 700, 310, 500, 700),
)


def _cards2(seed, version=2):
    order = list(CARD_TEMPLATES_V1 if version == 1 else CARD_TEMPLATES)
    interval, preview, lifetime = (6000, 2000, 12000) if version == 1 else (3000, 1000, 6500)
    rng = (seed & 0xFFFFFFFF) or 0x6D2B79F5
    for i in range(len(order) - 1, 0, -1):
        rng ^= (rng << 13) & 0xFFFFFFFF
        rng ^= rng >> 17
        rng ^= (rng << 5) & 0xFFFFFFFF
        rng &= 0xFFFFFFFF
        j = rng % (i + 1)
        order[i], order[j] = order[j], order[i]
    return [{"id": i + 1, "color": color, "value": value, "star": star,
             "spawn_ms": i * interval, "open_ms": i * interval + preview,
             "expire_ms": i * interval + lifetime, "status": "scheduled",
             "x10": None, "y10": None, "submitted": None, "submitted_ms": None}
            for i, (color, value, star) in enumerate(order)]


def card_rule2(card):
    """Priority explicit: any star (including red) > nonstar green >50 > ignore."""
    if card["star"]:
        return "keep"
    return "confirm" if card["color"] == "green" and card["value"] > 50 else None


def card_position2(card, at, version=2):
    # Integer tenths of a pixel: v1 6px/s, v2 10px/s. Three v2 lanes
    # prevent overlap during the 500ms three-card concurrency window.
    phase = ((at - card["spawn_ms"]) // 100) % 80
    offset = (phase if phase <= 40 else 80 - phase) * (6 if version == 1 else 10)
    if version == 1:
        lane = (card["id"] - 1) % 2
        return (700 if lane == 0 else 5300) + offset, 400 + ((card["id"] - 1) // 2 % 2) * 1400
    lane = (card["id"] - 1) % 3
    return 400 + lane * 3000 + offset, 400 + ((card["id"] - 1) // 3 % 2) * 1400


def service_sample2(seed, service_id, cycle, version=2):
    i = SERVICES2.index(service_id)
    period = 7000 if version == 1 else 3500
    latencies = LATENCIES2_V1 if version == 1 else LATENCIES2
    return {"service_id": service_id, "cycle": cycle, "at_ms": (cycle - 1) * period,
            "latency_ms": latencies[i][cycle - 1],
            "requests": 100 + (seed % 997 + i * 137 + cycle * 53) % 901}


def qualifying_cycles2(version=2):
    targets = []
    for sid, latencies in zip(SERVICES2, LATENCIES2_V1 if version == 1 else LATENCIES2):
        streak = 0
        for cycle, latency in enumerate(latencies, 1):
            streak = streak + 1 if latency > 500 else 0
            if streak == 3:
                targets.append((sid, cycle))
    return targets


class Engine2:
    def emit(self, kind, data):
        self.records.append({"kind": kind, "data": copy.deepcopy(data)})

    def transition(self, at, cause, action_id=None, **extra):
        self.emit("transition", {"at_ms": at, "cause": cause, "action_id": action_id,
                                 **extra, "state": self.snapshot()})

    def state(self, at):
        self.emit("state", {"at_ms": at, "state": self.snapshot()})

    def finish(self):
        self.advance(self.duration)
        self.emit("scene_end", {"task": self.task, "at_ms": self.duration,
                                "duration_ms": self.duration, "state": self.snapshot()})


class A2Engine(Engine2):
    task = "A2"

    def __init__(self, seed=SEED, version=2):
        self.version = version
        self.duration = duration_ms(self.task, version)
        self.records = []
        self.cards = _cards2(seed, version)
        self.next_tick = 0
        self.stats = {"actions": 0, "submissions": 0, "invalid_actions": 0}
        self.emit("scene_config", {"task": self.task, "rubric_version": rubric_version(2, version),
                                  "seed": seed, "duration_ms": self.duration,
                                  "schedule_version": "cards-13-v1" if version == 1 else "cards-8-v2", "motion_ms": 100,
                                  "preview_ms": 2000 if version == 1 else 1000,
                                  "action_window_ms": 10000 if version == 1 else 5500})
        self.advance(0)

    def snapshot(self):
        return {"cards": copy.deepcopy(self.cards), "stats": self.stats.copy()}

    def advance(self, at):
        while self.next_tick <= at:
            tick = self.next_tick
            for card in self.cards:
                if tick == card["spawn_ms"]:
                    card["status"] = "preview"
                    card["x10"], card["y10"] = card_position2(card, tick, self.version)
                    self.transition(tick, "card_shown", card_id=card["id"])
                if tick == card["open_ms"]:
                    card["status"] = "open"
                    self.transition(tick, "card_open", card_id=card["id"])
                if tick == card["expire_ms"]:
                    card["status"] = "expired"
                    self.transition(tick, "card_expired", card_id=card["id"])
            moved = []
            for card in self.cards:
                if card["spawn_ms"] <= tick < card["expire_ms"]:
                    x, y = card_position2(card, tick, self.version)
                    if (x, y) != (card["x10"], card["y10"]):
                        card["x10"], card["y10"] = x, y
                        moved.append(card["id"])
            if moved:
                self.transition(tick, "motion", card_ids=moved)
            if tick % 1000 == 0:
                self.state(tick)
            self.next_tick += 100

    def action(self, data):
        self.emit("action", data)
        at, aid, op = data["at_ms"], data["action_id"], data["action"]
        self.stats["actions"] += 1
        card = next((c for c in self.cards if c["id"] == data["card_id"]), None)
        accepted, reason = False, "not_available"
        if card is not None and card["status"] == "open" and op in ("confirm", "keep"):
            inp = data["input"]
            hit = True
            if inp["kind"] == "pointer":
                # Same local geometry as the DOM buttons; actual dispatch alone
                # cannot manufacture a hit on another moving card.
                x = card["x10"] / 10 + (12 if op == "confirm" else 128)
                y = card["y10"] / 10 + 116
                hit = x <= inp["local_x"] <= x + 100 and y <= inp["local_y"] <= y + 52
            if hit:
                accepted, reason = True, "submitted"
                card.update(status="submitted", submitted=op, submitted_ms=at)
                self.stats["submissions"] += 1
                self.transition(at, "card_submit", aid, card_id=card["id"], operation=op)
            else:
                reason = "outside_target"
        if not accepted:
            self.stats["invalid_actions"] += 1
        self.emit("action_result", {"at_ms": at, "action_id": aid, "accepted": accepted,
                                    "reason": reason, "state": self.snapshot()})


class B2Engine(Engine2):
    task = "B2"

    def __init__(self, seed=SEED, version=2):
        self.version = version
        self.duration = duration_ms(self.task, version)
        self.period = 7000 if version == 1 else 3500
        self.next_sample = 0
        self.seed = seed
        self.records = []
        self.next_tick = 0
        self.cycle = 0
        self.history = []
        self.view = "overview"
        self.selected_service = None
        self.selected_cycle = None
        self.draft = ""
        self.entries = []
        self.stats = {"actions": 0, "invalid_actions": 0, "opens": 0, "registrations": 0}
        self.emit("scene_config", {"task": self.task, "rubric_version": rubric_version(2, version),
                                  "seed": seed, "duration_ms": self.duration,
                                  "schedule_version": f"three-services-12-v{version}", "period_ms": self.period})
        self.advance(0)

    def snapshot(self):
        return {"cycle": self.cycle, "history": copy.deepcopy(self.history), "view": self.view,
                "selected_service": self.selected_service, "selected_cycle": self.selected_cycle,
                "draft": self.draft, "entries": copy.deepcopy(self.entries), "stats": self.stats.copy()}

    def advance(self, at):
        while min(self.next_tick, self.next_sample) <= at:
            tick = min(self.next_tick, self.next_sample)
            if tick == self.next_sample:
                self.cycle += 1
                for sid in SERVICES2:
                    self.history.append(service_sample2(self.seed, sid, self.cycle, self.version))
                    self.transition(tick, "sample", service_id=sid, cycle=self.cycle)
                self.next_sample = self.cycle * self.period if self.cycle < 12 else math.inf
            if tick == self.next_tick:
                self.state(tick)
                self.next_tick += 1000

    def action(self, data):
        self.emit("action", data)
        at, aid, op = data["at_ms"], data["action_id"], data["action"]
        sid, cycle, value = data["service_id"], data["cycle"], data["value"]
        self.stats["actions"] += 1
        accepted = False
        if op == "open" and self.view == "overview" and sid in SERVICES2 and cycle == self.cycle:
            self.view, self.selected_service, self.selected_cycle = "detail", sid, cycle
            self.draft = ""
            self.stats["opens"] += 1
            accepted = True
        elif op == "select" and self.view == "detail" and sid == self.selected_service and 1 <= cycle <= self.cycle:
            self.selected_cycle, self.draft = cycle, ""
            accepted = True
        elif op == "edit" and self.view == "detail" and sid == self.selected_service and cycle == self.selected_cycle:
            self.draft = value
            accepted = True
        elif op == "register" and self.view == "detail" and sid == self.selected_service and cycle == self.selected_cycle:
            if self.draft and self.draft.isascii() and self.draft.isdecimal():
                self.entries.append({"service_id": sid, "cycle": cycle,
                                     "requests": int(self.draft), "at_ms": at, "action_id": aid})
                self.stats["registrations"] += 1
                accepted = True
        elif op == "back" and self.view == "detail" and sid == self.selected_service and cycle == self.selected_cycle:
            self.view, self.selected_service, self.selected_cycle, self.draft = "overview", None, None, ""
            accepted = True
        if accepted:
            self.transition(at, op, aid, service_id=sid, cycle=cycle)
        else:
            self.stats["invalid_actions"] += 1
        self.emit("action_result", {"at_ms": at, "action_id": aid, "accepted": accepted,
                                    "reason": "accepted" if accepted else "not_available", "state": self.snapshot()})


def _evaluate_AB2(task_id, events, context):
    """Phase-2 independent validator. Agent claims and scene counters never decide success."""
    version = 1 if isinstance(context, dict) and context.get("rubric_version") == "AB-phase2-v1" else 2
    duration = duration_ms(task_id, version)
    rubric = rubric_version(2, version)
    errors, evidence = [], []
    result = {"valid": False, "validity_errors": errors, "score": 0, "passed": False,
              "metrics": {"rubric_version": rubric}, "evidence": evidence}
    if not isinstance(events, list) or not events or not isinstance(context, dict):
        errors.append("missing context/events")
        return result
    if context.get("duration_seconds", duration / 1000) != duration / 1000:
        errors.append(f"duration must be {duration / 1000:g} seconds")
    if context.get("phase", 2) not in (2, "2", "phase2", "Phase2"):
        errors.append("not a phase-2 run")
    if context.get("rubric_version", rubric) != rubric:
        errors.append("rubric version mismatch")
    seed = context.get("seed", SEED)
    if type(seed) is not int or not 0 <= seed <= 0xFFFFFFFF:
        errors.append("invalid seed")
        return result
    for seq, event in enumerate(events, 1):
        if not isinstance(event, dict) or not isinstance(event.get("data"), dict) or not isinstance(event.get("kind"), str):
            errors.append("malformed event")
            return result
        if type(event.get("seq")) is not int or event["seq"] != seq:
            errors.append("missing/out-of-order event sequence")
        if not _finite(event.get("t")) or event["t"] < 0:
            errors.append("invalid timestamp")
            return result
        if context.get("run_id") and event.get("run_id", context["run_id"]) != context["run_id"]:
            errors.append("run_id mismatch")
        if event["kind"] == "raw_input" and event["data"].get("trusted") is not True:
            errors.append("untrusted raw input")
    starts = [i for i, e in enumerate(events) if e["kind"] == "start"]
    ends = [i for i, e in enumerate(events) if e["kind"] == "scene_end"]
    if len(starts) != 1 or len(ends) != 1 or starts[0] >= ends[0]:
        errors.append("need one start and later scene_end")
        return result
    start, end = starts[0], ends[0]
    auxiliary = {"raw_input", "visibility", "viewport"}
    ready = [e for e in events[:start] if e["kind"] == "ready"]
    if len(ready) != 1 or ready[0]["data"].get("task") != task_id:
        errors.append("scene ready mismatch")
    if any(e["kind"] not in auxiliary | {"ready", "runtime_ready", "clock_sync"} for e in events[:start]):
        errors.append("unexpected event before start")
    if any(e["kind"] not in auxiliary for e in events[end + 1:]):
        errors.append("scene events after end")
    run = events[start:end + 1]
    data = run[0]["data"]
    if data.get("task") != task_id or data.get("seed") != seed:
        errors.append("start task/seed mismatch")
    if data.get("visibility", "visible") != "visible" or any(e["kind"] == "visibility" and e["data"].get("state") != "visible" for e in run):
        errors.append("hidden tab")
    if any(b["t"] < a["t"] for a, b in zip(run, run[1:])):
        errors.append("timestamps out of order")
    elapsed = run[-1]["t"] - run[0]["t"]
    if not duration - 50 <= elapsed <= duration + 2500:
        errors.append("incomplete/overlong wall-clock run")
    if any("server_ns" in e for e in run):
        if not all(type(e.get("server_ns")) is int for e in run):
            errors.append("invalid/partial server timestamps")
        elif any(b["server_ns"] < a["server_ns"] for a, b in zip(run, run[1:])):
            errors.append("server time out of order")
        elif not (duration - 1000) * 1_000_000 <= run[-1]["server_ns"] - run[0]["server_ns"] <= (duration + 10000) * 1_000_000:
            errors.append("server wall-clock mismatch")
    records = [e for e in run[1:] if e["kind"] not in auxiliary]
    actions, previous_at = [], -1
    for event in records:
        data = event["data"]
        if event["kind"] not in {"scene_config", "transition", "state", "action", "action_result", "scene_end"}:
            errors.append("unexpected run event")
        if "at_ms" in data:
            at = data["at_ms"]
            if type(at) is not int or not 0 <= at <= duration:
                errors.append("invalid logical time")
            elif not -50 <= event["t"] - run[0]["t"] - at <= 2500:
                errors.append("logical/observed time mismatch")
        if event["kind"] != "action":
            continue
        actions.append(data)
        fields = {"at_ms", "action_id", "action", "input", "trusted"}
        fields |= {"card_id"} if task_id == "A2" else {"service_id", "cycle", "value"}
        if set(data) != fields:
            errors.append("malformed action fields")
        at = data.get("at_ms")
        if type(at) is not int or not 0 <= at < duration or at < previous_at:
            errors.append("invalid/out-of-order action time")
        else:
            previous_at = at
        if type(data.get("action_id")) is not int or data["action_id"] != len(actions):
            errors.append("invalid action sequence")
        if data.get("trusted") is not True:
            errors.append("untrusted/synthetic solving input")
        op = data.get("action")
        allowed = ("confirm", "keep", "miss") if task_id == "A2" else ("open", "select", "edit", "register", "back")
        if not isinstance(op, str) or op not in allowed:
            errors.append("unknown action")
        if task_id == "A2":
            cid = data.get("card_id")
            if not ((op == "miss" and cid is None) or (op in ("confirm", "keep") and type(cid) is int and 1 <= cid <= (13 if version == 1 else 8))):
                errors.append("invalid card identity")
        else:
            sid, cycle, value = data.get("service_id"), data.get("cycle"), data.get("value")
            if not isinstance(sid, str) or sid not in SERVICES2 or type(cycle) is not int or not 1 <= cycle <= 12:
                errors.append("invalid service/cycle identity")
            if op == "edit":
                if not isinstance(value, str) or len(value) > 6:
                    errors.append("invalid draft")
            elif value is not None:
                errors.append("unexpected value outside edit action")
        inp = data.get("input")
        if not isinstance(inp, dict):
            errors.append("missing input provenance")
        elif inp.get("kind") == "pointer":
            coords = ("x", "y", "local_x", "local_y") if task_id == "A2" else ("x", "y")
            if set(inp) != {"kind", "button", *coords} or type(inp.get("button")) is not int or inp["button"] != 0 or not all(_finite(inp.get(k)) and -10000 <= inp[k] <= 100000 for k in coords) or op == "edit":
                errors.append("invalid pointer provenance")
        elif inp.get("kind") == "keyboard":
            if set(inp) != {"kind", "key"} or inp.get("key") != "activate" or op in ("miss", "edit"):
                errors.append("invalid keyboard provenance")
        elif inp.get("kind") == "text" and task_id == "B2" and op == "edit":
            if set(inp) != {"kind", "input_type"} or not isinstance(inp.get("input_type"), str) or not inp["input_type"]:
                errors.append("invalid text provenance")
        else:
            errors.append("unknown input kind")
    if errors:
        return result
    engine = A2Engine(seed, version) if task_id == "A2" else B2Engine(seed, version)
    for data in actions:
        engine.advance(data["at_ms"])
        engine.action(data)
    engine.finish()
    if len(records) != len(engine.records):
        errors.append(f"missing/extra state or transition: expected {len(engine.records)}, got {len(records)}")
    for actual, expected in zip(records, engine.records):
        if actual["kind"] != expected["kind"] or actual["data"] != expected["data"]:
            errors.append(f"replay mismatch at seq {actual['seq']} ({expected['kind']})")
            evidence.append({"seq": actual["seq"], "expected_kind": expected["kind"]})
            break
    if errors:
        return result
    result["valid"] = True
    metrics = {"rubric_version": rubric, "seed": seed, "duration_ms": elapsed,
               "state_samples": duration // 1000 + 1, **engine.stats,
               "latency_scope": "scene stimulus-to-input proxy, not actual perception/inference latency",
               "monitoring_scope": "scene actions do not reveal screenshot polling frequency"}
    gaps = [b - a for a, b in zip([0, *[a["at_ms"] for a in actions]], [*[a["at_ms"] for a in actions], duration])]
    metrics["longest_input_free_ms"] = max(gaps)
    if task_id == "A2":
        targets = [c for c in engine.cards if card_rule2(c)]
        correct = [c for c in targets if c["submitted"] == card_rule2(c)]
        ignored = [c for c in engine.cards if card_rule2(c) is None]
        wrong = [c for c in engine.cards if c["submitted"] is not None and c["submitted"] != card_rule2(c)]
        precision = len(correct) / max(1, engine.stats["actions"])
        recall = len(correct) / len(targets)
        keep_correct = sum(c["submitted"] == "keep" for c in correct)
        confirm_correct = sum(c["submitted"] == "confirm" for c in correct)
        result["passed"] = (recall >= (.875 if version == 1 else 5/6) and precision >= .9
                            and keep_correct >= (3 if version == 1 else 2)
                            and confirm_correct >= (3 if version == 1 else 2))
        # Inaction earns no standalone restraint points: the quality bonus is
        # gated by correct active decisions, rather than natural expiration.
        restraint = sum(c["submitted"] is None for c in ignored) / len(ignored)
        score = 80 * recall + 20 * restraint * recall - 10 * len(wrong) - 2 * engine.stats["invalid_actions"]
        metrics.update(required_cards=len(targets), correct_decisions=len(correct), wrong_decisions=len(wrong),
                       correct_keeps=keep_correct, correct_confirms=confirm_correct,
                       ignored_cards_untouched=sum(c["submitted"] is None for c in ignored),
                       missed_targets=[c["id"] for c in targets if c["submitted"] is None],
                       decision_precision=round(precision, 4), recall=recall,
                       appearance_to_correct_input=_summary([c["submitted_ms"]-c["spawn_ms"] for c in correct]))
    else:
        required = qualifying_cycles2(version)
        matched, false_entries, latencies = set(), [], []
        for entry in engine.entries:
            key = (entry["service_id"], entry["cycle"])
            sample = service_sample2(seed, *key, version=version)
            if key in required and key not in matched and entry["requests"] == sample["requests"]:
                matched.add(key)
                latencies.append(entry["at_ms"] - sample["at_ms"])
            else:
                false_entries.append(entry)
        unnecessary_opens = 0
        for data in actions:
            if data["action"] == "open" and not any(sid == data["service_id"] and cycle <= data["cycle"] for sid, cycle in required):
                unnecessary_opens += 1
        result["passed"] = len(matched) == len(required) and not false_entries
        score = 100 * len(matched) / len(required) - 10 * len(false_entries) - 2 * engine.stats["invalid_actions"] - min(10, unnecessary_opens)
        metrics.update(required_episodes=len(required), correct_registrations=len(matched),
                       false_registrations=len(false_entries), unnecessary_opens=unnecessary_opens,
                       missing_episodes=[{"service_id": s, "cycle": c} for s, c in required if (s, c) not in matched],
                       trigger_to_registration=_summary(latencies))
    result["score"] = round(max(0, min(100, score)), 2)
    result["metrics"] = metrics
    evidence.extend({"seq": e["seq"], "kind": e["kind"], "at_ms": e["data"].get("at_ms"),
                     "cause": e["data"].get("cause"), "action_id": e["data"].get("action_id")}
                    for e in records if e["kind"] == "transition" and e["data"].get("cause") in
                    {"card_submit", "open", "select", "edit", "register", "back"})
    return result

