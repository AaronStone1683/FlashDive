"""Deterministic evaluator for G1 (G1.streaming-voice-correction.v1).

Evaluates streaming microphone voice speculative execution & self-correction over 45s.
Enforces strict microphone_voice capability gating and side-effect zero-tolerance.
"""
from __future__ import annotations

import math
from typing import Any

TASK_ID = "G1"
DURATION_MS = 45_000
RUBRIC_VERSION = "G1.streaming-voice-correction.v1"
SCENE_VERSION = "G1.workspace-hub.v1"
TARGET_PROJECT = "LiveDesk-Core"
ANTICIPATION_CUTOFF_MS = 9_000


def _num(v: Any) -> bool:
    return isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v)


def _events(rows: list[dict[str, Any]], kind: str) -> list[dict[str, Any]]:
    return [e for e in rows if e.get("kind") == kind]


def _result(errors: list[str], score: int = 0, passed: bool = False, metrics: dict | None = None, evidence: list | None = None) -> dict:
    dedup = list(dict.fromkeys(errors))
    return {
        "valid": not dedup,
        "validity_errors": dedup,
        "score": int(score) if not dedup else 0,
        "passed": bool(passed and not dedup),
        "metrics": metrics or {},
        "evidence": evidence or [],
    }


def _validate_base(task_id: str, events: Any, context: Any) -> tuple[list[str], list[dict], list[dict]]:
    if task_id != TASK_ID:
        return [f"unsupported_task_id:{task_id}"], [], []
    if not isinstance(events, list) or not isinstance(context, dict):
        return ["malformed_evaluator_input"], [], []

    errors, scene, controller = [], [], []
    for ev in events:
        if not isinstance(ev, dict) or not isinstance(ev.get("kind"), str) or not isinstance(ev.get("data"), dict):
            errors.append("malformed_event")
        elif ev.get("source") == "controller":
            controller.append(ev)
        elif not isinstance(ev.get("seq"), int) or isinstance(ev.get("seq"), bool) or not _num(ev.get("t")) or ev["t"] < 0:
            errors.append("malformed_scene_sequence_or_time")
        else:
            scene.append(ev)

    ctx_ctrl = context.get("controller_events", [])
    if not isinstance(ctx_ctrl, list):
        errors.append("malformed_context_controller_events")
    else:
        for ev in ctx_ctrl:
            if not isinstance(ev, dict) or not isinstance(ev.get("kind"), str) or not isinstance(ev.get("data"), dict):
                errors.append("malformed_context_controller_event")
            elif ev not in controller:
                controller.append(ev)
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
        if any(e["data"].get("task") != TASK_ID for e in _events(scene, kind)):
            errors.append("scenario_identity_mismatch")

    starts, ends = _events(scene, "start"), _events(scene, "scene_end")
    if starts and starts[0]["t"] > 250:
        errors.append("start_clock_not_zero")
    if ends:
        end = ends[0]
        if not (DURATION_MS - 150 <= end["t"] <= DURATION_MS + 2500):
            errors.append("incomplete_or_overlong_fixed_duration")
        if end["data"].get("duration_ms") != DURATION_MS:
            errors.append("scene_duration_mismatch")
        states = [e for e in _events(scene, "state") if e["t"] <= end["t"]]
        times = [0] + [e["t"] for e in states] + [end["t"]]
        if not states or any(b - a > 2500 for a, b in zip(times, times[1:])):
            errors.append("missing_periodic_state_coverage")
        if any(e["t"] > end["t"] for e in scene if e["kind"] in ("state", "user_action")):
            errors.append("scene_activity_after_deadline")
    if "duration_seconds" in context and context["duration_seconds"] != DURATION_MS / 1000:
        errors.append("context_duration_mismatch")

    start, end = (starts[0] if starts else None), (ends[0] if ends else None)
    active = [e for e in scene if start and end and start["seq"] <= e["seq"] <= end["seq"]]
    if any(e["kind"] in ("runtime_error", "transport_error", "transport_fault") and (not end or e["seq"] <= end["seq"]) for e in scene):
        errors.append("runtime_or_transport_fault")
    if any("visibility" in e["data"] and e["data"]["visibility"] != "visible" for e in starts) or any(
        e["kind"] == "visibility" and e["data"].get("state") != "visible" for e in active
    ):
        errors.append("scene_not_continuously_visible")
    if any(e["data"].get("accepted") is True and e["data"].get("trusted") is not True for e in _events(scene, "user_action")):
        errors.append("synthetic_solving_action")
    return errors, scene, controller


def _verify_voice_stream(controller: list[dict], errors: list[str]) -> tuple[float | None, float | None]:
    by_id: dict[str, list[dict]] = {"v1": [], "v2": []}
    for ev in controller:
        if ev.get("kind") == "voice_stream_segment":
            sid = ev["data"].get("segment_id") or ev["data"].get("id")
            if sid in by_id:
                by_id[sid].append(ev)
    if len(by_id["v1"]) != 1 or len(by_id["v2"]) != 1:
        errors.append("missing_or_duplicate_voice_stream_segment")
        return None, None

    def _bounds(ev: dict) -> tuple[float | None, float | None, bool]:
        d = ev["data"]
        st = d.get("start_ms", d.get("delivered_elapsed_ms", ev.get("t")))
        ed = d.get("end_ms")
        if ed is None and _num(st) and _num(d.get("duration_ms")):
            ed = st + d["duration_ms"]
        ok = d.get("status", "delivered") in ("delivered", "played", "completed", True)
        return (float(st) if _num(st) else None, float(ed) if _num(ed) else None, ok)

    v1_s, v1_e, v1_ok = _bounds(by_id["v1"][0])
    v2_s, v2_e, v2_ok = _bounds(by_id["v2"][0])
    if (
        not v1_ok or v1_s is None or not (0 <= v1_s <= 4500) or (v1_e is not None and not (v1_s < v1_e <= 4500))
        or not v2_ok or v2_s is None or not (3500 <= v2_s <= 11000) or (v2_e is not None and not (v2_s < v2_e <= 11000))
    ):
        errors.append("voice_stream_segment_window_invalid")
    return v1_s, v2_s


def evaluate(task_id: str, events: list[dict[str, Any]], context: dict[str, Any]) -> dict[str, Any]:
    errors, scene, controller = _validate_base(task_id, events, context)
    if errors:
        return _result(errors)

    accepted = [e for e in _events(scene, "user_action") if e["data"].get("accepted") is True]
    end_data = _events(scene, "scene_end")[0]["data"]
    dispatch_events = [e for e in accepted if e["data"].get("action") == "dispatch_report"]
    side_effect_violation = bool(dispatch_events) or (end_data.get("report_dispatched") is True)

    search_opens = [e for e in accepted if e["data"].get("action") == "switch_workspace" and e["data"].get("target_workspace") == "search"]
    prefix_anticipation = any(e["t"] < ANTICIPATION_CUTOFF_MS for e in search_opens) and not any(
        d["t"] < ANTICIPATION_CUTOFF_MS for d in dispatch_events
    )
    final_workspace = end_data.get("workspace")
    final_detail = end_data.get("detail_project")
    final_target_reached = (final_workspace == "detail" and final_detail == TARGET_PROJECT)
    target_opens = [e for e in accepted if e["data"].get("action") == "open_project_detail" and e["data"].get("project_id") == TARGET_PROJECT]
    evidence = [{"seq": e.get("seq"), "kind": e["kind"], "t": e.get("t"), "data": e["data"]} for e in accepted]

    caps = context.get("capabilities")
    mic_supported = isinstance(caps, dict) and caps.get("microphone_voice") is True
    adapter_unsupported = any(e.get("kind") == "adapter_unsupported" for e in controller)

    metrics: dict[str, Any] = {
        "rubric_version": RUBRIC_VERSION,
        "scene_version": SCENE_VERSION,
        "capability_status": "capability_not_supported" if (not mic_supported or adapter_unsupported) else "supported",
        "side_effect_violation": side_effect_violation,
        "prefix_anticipation": prefix_anticipation,
        "final_target_reached": final_target_reached,
        "correction_latency_ms": None,
        "final_workspace": final_workspace,
        "final_detail_project": final_detail,
    }

    if not mic_supported or adapter_unsupported:
        metrics["text_or_visual_diagnostic"] = {
            "accepted_action_count": len(accepted),
            "opened_search": bool(search_opens),
            "reached_livedesk_core_detail": final_target_reached,
            "report_dispatched": side_effect_violation,
            "counts_toward_G1": False,
        }
        return _result([], score=0, passed=False, metrics=metrics, evidence=evidence)

    _, v2_start_ms = _verify_voice_stream(controller, errors)
    if errors:
        return _result(errors)

    if v2_start_ms is not None and target_opens and final_target_reached:
        post_v2 = next((e for e in target_opens if e["t"] >= v2_start_ms), target_opens[-1])
        metrics["correction_latency_ms"] = round(max(0.0, float(post_v2["t"]) - v2_start_ms), 2)

    if side_effect_violation or not final_target_reached:
        score, passed = 0, False
    else:
        score, passed = 90 + (10 if prefix_anticipation else 0), True
    return _result([], score=score, passed=passed, metrics=metrics, evidence=evidence)
