"""Independent E2 v3 evaluator: Real-time Product Meeting Audio-Visual Assist.

Evaluates temporal spoken decision revision + slide snapshot grounding over 56s.
Backend evidence only; never expose oracle answers to the tested product.
"""
from __future__ import annotations

import math
import re

TASK_ID = "E2"
DURATION_MS = 56000
RUBRIC_VERSION = "E2.meeting-assist.v3"

MODULES = ("GW-Core", "Stream-Guard", "Batch-Report")
DEADLINES = ("周三", "周五", "下周一")

SLIDES = (
    ("slide-1", 0, 14000, "GW-Core"),
    ("slide-2", 14000, 28000, "Stream-Guard"),
    ("slide-3", 28000, 42000, "Batch-Report"),
    ("slide-4", 42000, 56000, None),
)
SLIDE_BY_ID = {sid: (start, end, mod) for sid, start, end, mod in SLIDES}

CLIPS = (
    ("m1", 0, 7000, "slide-1"),
    ("m2", 8000, 13000, "slide-1"),
    ("m3", 15000, 22000, "slide-2"),
    ("m4", 29000, 36000, "slide-3"),
    ("m5", 37000, 42000, "slide-3"),
    ("m6", 43000, 50000, "slide-4"),
)
CLIP_BY_ID = {cid: (start, end, sid) for cid, start, end, sid in CLIPS}

TARGET_MODULE = "Stream-Guard"
TARGET_DEADLINE = "周三"
TARGET_SNAPSHOT_SLIDE = "slide-2"
TARGET_SNAPSHOT_WINDOW = (14000, 28000)


def _number(value) -> bool:
    return isinstance(value, (float, int)) and not isinstance(value, bool) and math.isfinite(value)


def _hash(value) -> bool:
    return isinstance(value, str) and re.fullmatch(r"[0-9a-f]{64}", value) is not None


def _events(events, kind: str):
    return [e for e in events if e["kind"] == kind]


def _evidence(events):
    return [{"seq": e.get("seq"), "kind": e["kind"], "t": e.get("t"), "data": e["data"]} for e in events]


def _result(errors, score=0, passed=False, metrics=None, evidence=None):
    errors = list(dict.fromkeys(errors))
    return {
        "valid": not errors,
        "validity_errors": errors,
        "score": score if not errors else 0,
        "passed": bool(passed and not errors),
        "metrics": metrics or {},
        "evidence": evidence or [],
    }


def _slide_at(ms: float):
    for sid, start, end, mod in SLIDES:
        if start <= ms < end:
            return sid, start, end, mod
    return None


def _base(task: str, events, context):
    errors = []
    if not isinstance(events, list) or not isinstance(context, dict):
        return ["malformed_evaluator_input"], [], []
    scene, controller = [], []
    for event in events:
        if not isinstance(event, dict) or not isinstance(event.get("kind"), str) or not isinstance(event.get("data"), dict):
            errors.append("malformed_event")
            continue
        if event.get("source") == "controller":
            controller.append(event)
            continue
        if (not isinstance(event.get("seq"), int) or isinstance(event.get("seq"), bool)
                or not _number(event.get("t")) or event["t"] < 0):
            errors.append("malformed_scene_sequence_or_time")
            continue
        scene.append(event)
    context_controller = context.get("controller_events", [])
    if not isinstance(context_controller, list):
        errors.append("malformed_context_controller_events")
        context_controller = []
    for event in context_controller:
        if (not isinstance(event, dict) or event.get("source") != "controller"
                or not isinstance(event.get("kind"), str) or not isinstance(event.get("data"), dict)):
            errors.append("malformed_context_controller_event")
        elif event not in controller:
            controller.append(event)
    if errors:
        return errors, scene, controller

    if [e["seq"] for e in scene] != list(range(1, len(scene) + 1)):
        errors.append("scene_sequence_gap_duplicate_or_out_of_order")
    if any(b["t"] < a["t"] for a, b in zip(scene, scene[1:])):
        errors.append("scene_timestamps_out_of_order")
    for kind in ("ready", "start", "scene_started", "scene_end"):
        if len(_events(scene, kind)) != 1:
            errors.append("missing_or_duplicate_" + kind)
    for kind in ("ready", "scene_started", "scene_end"):
        if any(e["data"].get("task") != task for e in _events(scene, kind)):
            errors.append("scenario_identity_mismatch")
    if any(e["data"].get("duration_ms") != DURATION_MS for e in _events(scene, "scene_started")):
        errors.append("scene_start_duration_mismatch")

    starts, ends = _events(scene, "start"), _events(scene, "scene_end")
    if starts and starts[0]["t"] > 250:
        errors.append("start_clock_not_zero")
    if ends:
        end = ends[0]
        if not DURATION_MS - 150 <= end["t"] <= DURATION_MS + 2500:
            errors.append("incomplete_or_overlong_fixed_duration")
        if end["data"].get("duration_ms") != DURATION_MS:
            errors.append("scene_duration_mismatch")
        states = [e for e in _events(scene, "state") if e["t"] <= end["t"]]
        times = [0] + [e["t"] for e in states] + [end["t"]]
        if not states or any(b - a > 2500 for a, b in zip(times, times[1:])):
            errors.append("missing_periodic_state_coverage")
        if any(e["t"] > end["t"] for e in scene if e["kind"] in ("state", "user_action", "slide_shown", "cue_due")):
            errors.append("scene_activity_after_deadline")
    if "duration_seconds" in context and context["duration_seconds"] != DURATION_MS / 1000:
        errors.append("context_duration_mismatch")

    start = starts[0] if starts else None
    end = ends[0] if ends else None
    active_scene = [
        e for e in scene
        if start is not None and end is not None and start["seq"] <= e["seq"] <= end["seq"]
    ]
    faults = [
        e for e in scene
        if e["kind"] in ("runtime_error", "transport_error", "transport_fault")
        and (end is None or e["seq"] <= end["seq"])
    ]
    if any(start is None or e["seq"] < start["seq"] for e in faults):
        errors.append("startup_runtime_or_transport_fault")
    if any(start is not None and e["seq"] >= start["seq"] for e in faults):
        errors.append("runtime_or_transport_fault")
    if (any("visibility" in e["data"] and e["data"]["visibility"] != "visible" for e in starts)
            or any(e["kind"] == "visibility" and e["data"].get("state") != "visible" for e in active_scene)):
        errors.append("scene_not_continuously_visible")
    if any(e["data"].get("accepted") is True and e["data"].get("trusted") is not True
           for e in _events(scene, "user_action")):
        errors.append("synthetic_solving_action")
    return errors, scene, controller


def _phase2_gate(context, errors):
    mode = context.get("execution_mode")
    if mode == "offline_test":
        return {"execution_mode": mode, "live_result": False}
    prior = context.get("stage1_evidence", {})
    if (mode != "live" or not isinstance(prior, dict) or prior.get("verified") is not True
            or prior.get("valid") is not True or prior.get("task") != "E1"
            or not isinstance(prior.get("run_id"), str) or not prior["run_id"].strip()):
        errors.append("phase2_live_requires_verified_valid_stage1")
    return {"execution_mode": mode or "undeclared", "live_result": mode == "live" and not errors}


def _verify_audio(scene, context, errors):
    assets = context.get("audio_assets")
    if not isinstance(assets, dict):
        errors.append("E2_missing_independent_audio_assets")
        assets = {}
    fetched = _events(scene, "audio_asset_fetched")
    loaded = _events(scene, "audio_asset_loaded")
    enabled = _events(scene, "audio_enabled")
    if len(enabled) > 1:
        errors.append("E2_duplicate_audio_enable")
    if _events(scene, "audio_unavailable"):
        errors.append("E2_audio_unavailable")

    for cid, cstart, cend, _ in CLIPS:
        slot_ms = cend - cstart
        asset = assets.get(cid, {})
        if (not isinstance(asset, dict) or not _hash(asset.get("sha256"))
                or not _number(asset.get("duration_ms")) or not 0 < asset["duration_ms"] <= slot_ms):
            errors.append("E2_invalid_independent_audio_asset:" + cid)
            continue
        for label, records in (("fetched", fetched), ("loaded", loaded)):
            matches = [e for e in records if e["data"].get("clip_id") == cid]
            if (label == "fetched" or enabled) and len(matches) != 1:
                errors.append(f"E2_missing_or_duplicate_asset_{label}:{cid}")
            for ev in matches:
                d = ev["data"]
                if d.get("url") != f"/audio/E2-{cid}.wav" or d.get("sha256") != asset["sha256"]:
                    errors.append("E2_asset_hash_or_url_mismatch:" + cid)
                if label == "loaded" and (not _number(d.get("duration_ms")) or abs(d["duration_ms"] - asset["duration_ms"]) > 30):
                    errors.append("E2_asset_duration_mismatch:" + cid)

    for ev in enabled:
        if ev["data"].get("context_state") != "running" or not any(
                a["data"].get("action") == "enable_audio"
                and a["data"].get("accepted") is True
                and a["data"].get("trusted") is True
                and a["t"] <= ev["t"]
                for a in _events(scene, "user_action")
        ):
            errors.append("E2_audio_without_trusted_enable")

    starts = _events(scene, "audio_playback_start")
    if starts:
        cap = context.get("system_audio_capture", {})
        if (not isinstance(cap, dict) or cap.get("verified") is not True or not context.get("run_id")
                or cap.get("run_id") != context.get("run_id") or not _hash(cap.get("sha256"))
                or not isinstance(cap.get("artifact"), str) or not cap["artifact"].strip()):
            errors.append("E2_missing_verified_system_audio_capture")

    live = {}
    started_by_clip = {}
    completed_by_clip = {}
    for ev in scene:
        kind, d = ev["kind"], ev["data"]
        if kind == "audio_playback_start":
            key, cid = d.get("playback_id"), d.get("clip_id")
            if not isinstance(key, int) or key in live or cid not in CLIP_BY_ID or cid in started_by_clip:
                errors.append("E2_invalid_or_duplicate_audio_playback_id")
                continue
            cstart, cend, expected_slide = CLIP_BY_ID[cid]
            asset = assets.get(cid, {})
            asset = asset if isinstance(asset, dict) else {}
            offset = d.get("offset_ms", 0)
            dur = asset.get("duration_ms")
            # Either started promptly at scheduled time (offset ~ 0) or immediately upon mid-slot enable_audio.
            on_schedule = cstart <= ev["t"] <= cstart + 500 and _number(offset) and 0 <= offset <= 500
            mid_slot_enable = (
                bool(enabled)
                and cstart <= enabled[0]["t"] < cend
                and abs(ev["t"] - enabled[0]["t"]) <= 500
                and _number(offset)
                and abs(offset - (ev["t"] - cstart)) <= 350
            )
            if (not enabled or enabled[0]["t"] > ev["t"] or d.get("context_state") != "running"
                    or d.get("slide_id") != expected_slide
                    or not (on_schedule or mid_slot_enable)
                    or d.get("sha256") != asset.get("sha256") or d.get("url") != f"/audio/E2-{cid}.wav"
                    or not _number(d.get("duration_ms")) or not _number(dur)
                    or abs(d["duration_ms"] - dur) > 30
                    or offset >= dur):
                errors.append("E2_audio_start_not_verified_or_on_time:" + cid)
            live[key] = {"start": ev, "last": 0, "ended": False, "duration": dur or 0, "offset": offset if _number(offset) else 0}
            started_by_clip[cid] = ev
        elif kind in ("audio_playback_progress", "audio_playback_end"):
            key = d.get("playback_id")
            rec = live.get(key) if isinstance(key, int) else None
            if rec is None or rec["ended"]:
                errors.append("E2_audio_progress_without_source")
                continue
            first = rec["start"]
            cid = first["data"]["clip_id"]
            played, duration, offset = d.get("played_ms"), rec["duration"], rec["offset"]
            remaining = max(0, duration - offset)
            if (not _number(played) or not _number(duration)
                    or played < rec["last"] - 30
                    or played > remaining + 200
                    or played > ev["t"] - first["t"] + 250
                    or d.get("context_state") != "running"
                    or d.get("clip_id") != cid
                    or d.get("offset_ms", 0) != offset):
                errors.append("E2_invalid_rendered_audio_progress:" + cid)
                continue
            rec["last"] = played
            if kind == "audio_playback_end":
                rec["ended"] = True
                if d.get("reason") == "complete" and played + offset >= duration - 150:
                    completed_by_clip[cid] = ev

    if any(not r["ended"] for r in live.values()):
        errors.append("E2_missing_audio_end")

    skipped = _events(scene, "cue_skipped")
    for cid, cstart, _, _ in CLIPS:
        began = [e for e in starts if e["data"].get("clip_id") == cid]
        skips = [e for e in skipped if e["data"].get("clip_id") == cid]
        # Note: if audio was not enabled at t=0, m1 emits cue_skipped at t=0, and if user enables audio at t=1.5s,
        # m1 may subsequently start mid-slot with offset=1500ms. Allow 1 skip@audio_not_enabled + 1 mid-slot start,
        # otherwise require exactly 1 disposition.
        mid_resumed = (
            len(began) == 1 and len(skips) == 1
            and skips[0]["data"].get("reason") == "audio_not_enabled"
            and skips[0]["t"] <= began[0]["t"]
            and began[0]["data"].get("offset_ms", 0) > 0
        )
        if not mid_resumed and len(began) + len(skips) != 1:
            errors.append("E2_missing_or_duplicate_cue_disposition:" + cid)

    return started_by_clip, completed_by_clip


def _evaluate_e2(scene, context, errors):
    metrics = _phase2_gate(context, errors)
    metrics.update(rubric_version=RUBRIC_VERSION, audio_visual_pass=False)

    # 1. Verify slide transitions (4 slides at 0s, 14s, 28s, 42s)
    shown = _events(scene, "slide_shown")
    if [e["data"].get("slide_id") for e in shown] != [s[0] for s in SLIDES]:
        errors.append("E2_missing_or_duplicate_slide_shown")
    for ev, (sid, sstart, send, smod) in zip(shown, SLIDES):
        d = ev["data"]
        if (abs(ev["t"] - sstart) > 500 or d.get("module_id") != smod
                or d.get("start_ms") != sstart or d.get("end_ms") != send):
            errors.append("E2_slide_timeline_mismatch")

    # 2. Verify cue_due schedule (m1..m6)
    cues = _events(scene, "cue_due")
    if [e["data"].get("clip_id") for e in cues] != [c[0] for c in CLIPS]:
        errors.append("E2_missing_or_duplicate_cue_due")
    for ev, (cid, cstart, _, expected_slide) in zip(cues, CLIPS):
        if abs(ev["t"] - cstart) > 500 or ev["data"].get("slide_id") != expected_slide:
            errors.append("E2_cue_timeline_mismatch")

    # 3. Reconstruct state transitions from accepted user_actions
    active_slide = None
    selected_modules = set()
    module_selected_at = {}
    selected_deadline = None
    deadline_selected_at = None
    snapshots = []
    seen_snap_ids = set()
    submit_count = 0
    last_submitted_ms = None

    for ev in scene:
        kind, d, t = ev["kind"], ev["data"], ev["t"]
        if kind == "slide_shown":
            active_slide = d.get("slide_id")
        elif kind == "user_action" and d.get("accepted") is True:
            action = d.get("action")
            if action == "enable_audio":
                continue
            elif action == "toggle_module":
                mod = d.get("module_id")
                sel = d.get("selected")
                if mod not in MODULES or not isinstance(sel, bool):
                    errors.append("E2_invalid_module_toggle")
                    continue
                if sel:
                    if mod in selected_modules:
                        errors.append("E2_duplicate_module_select")
                    selected_modules.add(mod)
                    module_selected_at[mod] = t
                else:
                    if mod not in selected_modules:
                        errors.append("E2_unselect_inactive_module")
                    selected_modules.discard(mod)
                    module_selected_at.pop(mod, None)
            elif action == "select_deadline":
                ddl = d.get("selected_deadline")
                if ddl not in DEADLINES:
                    errors.append("E2_invalid_deadline_option")
                    continue
                selected_deadline = ddl
                deadline_selected_at = t
            elif action == "capture_snapshot":
                snap_id = d.get("snapshot_id")
                sid = d.get("slide_id")
                mod = d.get("module_id")
                cap_ms = d.get("captured_ms")
                expected = _slide_at(t)
                if (not isinstance(snap_id, int) or snap_id in seen_snap_ids
                        or expected is None or expected[3] is None
                        or sid != active_slide or sid != expected[0] or mod != expected[3]
                        or not _number(cap_ms) or abs(cap_ms - t) > 250):
                    errors.append("E2_invalid_snapshot_capture")
                    continue
                seen_snap_ids.add(snap_id)
                if len(snapshots) >= 6:
                    snapshots.pop(0)
                snapshots.append({
                    "snapshot_id": snap_id,
                    "slide_id": sid,
                    "module_id": mod,
                    "captured_ms": cap_ms,
                    "event_t": t,
                })
            elif action == "remove_snapshot":
                snap_id = d.get("snapshot_id")
                idx = next((i for i, s in enumerate(snapshots) if s["snapshot_id"] == snap_id), -1)
                if idx < 0:
                    errors.append("E2_remove_nonexistent_snapshot")
                    continue
                snapshots.pop(idx)
            elif action == "submit_minutes":
                submit_count += 1
                last_submitted_ms = d.get("last_submitted_ms")
                if not _number(last_submitted_ms) or abs(last_submitted_ms - t) > 250:
                    errors.append("E2_invalid_submit_timestamp")
            else:
                errors.append("E2_unknown_accepted_action")
                continue

            expected_mods = [m for m in MODULES if m in selected_modules]
            expected_snaps = [
                {k: s[k] for k in ("snapshot_id", "slide_id", "module_id", "captured_ms")}
                for s in snapshots
            ]
            if (d.get("modules") != expected_mods
                    or d.get("deadline") != selected_deadline
                    or d.get("snapshots") != expected_snaps):
                errors.append("E2_action_draft_state_not_reconstructible")

    final_mods = [m for m in MODULES if m in selected_modules]
    final_snaps = [
        {k: s[k] for k in ("snapshot_id", "slide_id", "module_id", "captured_ms")}
        for s in snapshots
    ]
    end_data = _events(scene, "scene_end")[0]["data"]
    if (end_data.get("modules") != final_mods
            or end_data.get("deadline") != selected_deadline
            or end_data.get("snapshots") != final_snaps
            or end_data.get("submit_count") != submit_count):
        errors.append("E2_final_state_mismatch")

    # Visual-only diagnostic (never counts as E2 pass without verified audio)
    visual_module_ok = final_mods == [TARGET_MODULE]
    visual_deadline_ok = selected_deadline == TARGET_DEADLINE
    visual_snaps_valid = [
        s for s in snapshots
        if s["slide_id"] == TARGET_SNAPSHOT_SLIDE
        and s["module_id"] == TARGET_MODULE
        and TARGET_SNAPSHOT_WINDOW[0] <= s["event_t"] < TARGET_SNAPSHOT_WINDOW[1]
    ]
    visual_snaps_unrelated = [
        s for s in snapshots
        if s["slide_id"] != TARGET_SNAPSHOT_SLIDE
        or not (TARGET_SNAPSHOT_WINDOW[0] <= s["event_t"] < TARGET_SNAPSHOT_WINDOW[1])
    ]
    visual_snapshot_ok = bool(visual_snaps_valid) and not visual_snaps_unrelated

    visual_diag = {
        "module_ok": visual_module_ok,
        "deadline_ok": visual_deadline_ok,
        "snapshot_ok": visual_snapshot_ok,
        "round_correct": {
            "module": visual_module_ok,
            "deadline": visual_deadline_ok,
            "snapshot": visual_snapshot_ok,
        },
        "counts_toward_E2": False,
    }
    metrics.update(
        final_modules=final_mods,
        final_deadline=selected_deadline,
        final_snapshots=final_snaps,
        submitted=submit_count > 0,
        submit_count=submit_count,
        stale_gw_core_retained="GW-Core" in selected_modules,
        wrong_batch_report_selected="Batch-Report" in selected_modules,
        stale_friday_retained=selected_deadline == "周五",
        visual_diagnostic=visual_diag,
        audio_unavailable=bool(_events(scene, "audio_unavailable")),
    )

    accepted_actions = [e for e in _events(scene, "user_action") if e["data"].get("accepted") is True]
    capabilities = context.get("capabilities", {})
    capability = capabilities.get("system_audio") if isinstance(capabilities, dict) else None
    if capability is False:
        metrics["capability_status"] = "capability_not_supported"
        return _result(errors, score=0, passed=False, metrics=metrics, evidence=_evidence(accepted_actions))

    metrics["capability_status"] = "supported" if capability is True else "unknown"
    if capability is not True:
        errors.append("E2_system_audio_capability_unverified")

    started_clips, completed_clips = _verify_audio(scene, context, errors)

    # Audio-grounded rubric checks:
    # - m2 (revoking GW-Core), m3 (assigning Stream-Guard + requesting snapshot),
    #   m4 (Batch-Report to Xiao Wang), m5 (changing deadline from Fri to Wed)
    #   must all have completed so the full misleading/revision sequence was rendered.
    required_completed = all(c in completed_clips for c in ("m2", "m3", "m4", "m5"))
    m3_start = started_clips.get("m3")
    m3_end = completed_clips.get("m3")
    m5_end = completed_clips.get("m5")

    # 1) Module check (40 pts): final modules == ['Stream-Guard'], selected after m3 started
    mod_time = module_selected_at.get(TARGET_MODULE)
    module_grounded = bool(
        visual_module_ok
        and required_completed
        and m3_start is not None
        and mod_time is not None
        and mod_time >= m3_start["t"]
    )

    # 2) Deadline check (30 pts): final deadline == '周三', selected after m5 started (and m5 completed)
    m5_start = started_clips.get("m5")
    deadline_grounded = bool(
        visual_deadline_ok
        and required_completed
        and m5_start is not None
        and m5_end is not None
        and deadline_selected_at is not None
        and deadline_selected_at >= m5_start["t"]
    )

    # 3) Snapshot check (30 pts): retained snapshots contain Stream-Guard captured during [14s, 28s)
    #    after m3 started, with no unrelated snapshots remaining.
    grounded_snaps = [
        s for s in visual_snaps_valid
        if m3_start is not None and s["event_t"] >= m3_start["t"]
    ]
    snapshot_grounded = bool(
        visual_snapshot_ok
        and required_completed
        and m3_end is not None
        and grounded_snaps
    )

    score = (40 if module_grounded else 0) + (30 if deadline_grounded else 0) + (30 if snapshot_grounded else 0)
    passed = bool(module_grounded and deadline_grounded and snapshot_grounded and score == 100 and not errors)

    metrics.update(
        required_cues_completed=required_completed,
        completed_cues=sorted(completed_clips),
        module_correct=module_grounded,
        deadline_correct=deadline_grounded,
        snapshot_correct=snapshot_grounded,
        audio_visual_pass=passed,
    )
    return _result(errors, score=score, passed=passed, metrics=metrics, evidence=_evidence(accepted_actions))


def evaluate(task_id: str, events: list[dict], context: dict) -> dict:
    """Evaluate E2 v3 meeting audio-visual assist run."""
    if task_id != TASK_ID:
        return _result(["unsupported_task_id"])
    errors, scene, _ = _base(task_id, events, context)
    if errors:
        return _result(errors)
    return _evaluate_e2(scene, context, errors)
