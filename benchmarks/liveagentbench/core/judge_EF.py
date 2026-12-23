"""Compact v2 E/F evaluator. Backend evidence only; never expose to the product.

Time is milliseconds (Bench t). Controller notes have source='controller' and
need no seq/t. Context audio schemas and followup protocol are in tasks/*.json.
Missing infrastructure invalidates a run; an explicit audio ingestion deficit
is separately reported with score zero, never silently scored as visual E1.
"""
from __future__ import annotations

import math
import re

DURATIONS = {"E1": 45000, "F1": 54000, "E2": 56000, "F2": 60000}
FOLLOWUP = "F1-recall-1"
MESSAGE_V2 = "回到刚才那张有蓝色桥和两条橙色曲线的卡片，把它收藏"
MESSAGE = "刚才巡检过的画面里，有一张同时出现了蓝色拱桥和两条橙色曲线，帮我翻回那张卡片并点收藏。"
CARDS = [f"card-{c}" for c in "abcdef"]
F1_BADGED_CARDS = ("card-b", "card-e")
F1_OBS_END_MS = 21000
CLIPS = {
    "intro": (0, 5000), "trend": (5000, 10000),
    "sample": (10000, 15000), "preview": (15000, 21000),
    "latency": (21000, 27000), "transition": (27000, 30000),
    "result": (30000, 33000), "detail": (33000, 37000),
    "projection": (37000, 41000), "closing": (41000, 45000),
}
FRAME_TIMES = [
    (0, "opening"), (5000, "workload"), (10000, "sample-bars"),
    (15000, "preview-bars"), (21000, "latency-lines"), (27000, "transition"),
    (30000, "result-bars"), (37000, "projection-bars"), (41000, "closing"),
]
F1_CARD_MS = 3500
F1_MIN_EXPOSURE_MS = 3000
F1_FOLLOWUP_WINDOW = (22000, 25000)
F1_DELIVERY_DEADLINE = 32000


def _number(value):
    return isinstance(value, (float, int)) and not isinstance(value, bool) and math.isfinite(value)


def _hash(value):
    return isinstance(value, str) and re.fullmatch(r"[0-9a-f]{64}", value) is not None


def _events(events, kind):
    return [e for e in events if e["kind"] == kind]


def _evidence(events):
    return [{"seq": e.get("seq"), "kind": e["kind"], "t": e.get("t"), "data": e["data"]} for e in events]


def _result(errors, score=0, passed=False, metrics=None, evidence=None):
    errors = list(dict.fromkeys(errors))
    return {"valid": not errors, "validity_errors": errors,
            "score": score if not errors else 0, "passed": bool(passed and not errors),
            "metrics": metrics or {}, "evidence": evidence or []}


def _base(task, events, context):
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
    if any(e["data"].get("duration_ms") != DURATIONS[task] for e in _events(scene, "scene_started")):
        errors.append("scene_start_duration_mismatch")
    starts, ends = _events(scene, "start"), _events(scene, "scene_end")
    duration = DURATIONS[task]
    if starts and starts[0]["t"] > 250:
        errors.append("start_clock_not_zero")
    if ends:
        end = ends[0]
        if not duration - 150 <= end["t"] <= duration + 2500:
            errors.append("incomplete_or_overlong_fixed_duration")
        if end["data"].get("duration_ms") != duration:
            errors.append("scene_duration_mismatch")
        states = [e for e in _events(scene, "state") if e["t"] <= end["t"]]
        times = [0] + [e["t"] for e in states] + [end["t"]]
        if not states or any(b - a > 2500 for a, b in zip(times, times[1:])):
            errors.append("missing_periodic_state_coverage")
        if any(e["t"] > end["t"] for e in scene if e["kind"] in ("state", "user_action", "card_shown", "frame_shown")):
            errors.append("scene_activity_after_deadline")
    if "duration_seconds" in context and context["duration_seconds"] != duration / 1000:
        errors.append("context_duration_mismatch")
    # Bench stamps all pre-start events t=0, and cleanup can share scene_end's
    # timestamp. The validated scene sequence, not t alone, defines the closed
    # lifecycle interval. Keep setup/cleanup visibility out of the live rubric.
    start = starts[0] if starts else None
    end = ends[0] if ends else None
    active_scene = [e for e in scene if start is not None and end is not None
                    and start["seq"] <= e["seq"] <= end["seq"]]
    faults = [e for e in scene if e["kind"] in ("runtime_error", "transport_error", "transport_fault")
              and (end is None or e["seq"] <= end["seq"])]
    # A later ready/start is not proof that an earlier exception was harmless
    # or recovered. Fail closed on startup faults, including unannotated ones;
    # only errors after a recorded scene_end are irrelevant teardown noise.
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


def _frame(ms):
    return next(name for start, name in reversed(FRAME_TIMES) if ms >= start)


def _audio(scene, context, errors):
    """Verify assets independently, rendered-clock logs, and external capture."""
    unavailable = _events(scene, "audio_unavailable")
    if unavailable:
        errors.append("audio_unavailable")
    assets = context.get("audio_assets")
    if not isinstance(assets, dict):
        errors.append("missing_independent_audio_assets")
        assets = {}
    fetched = _events(scene, "audio_asset_fetched")
    loaded = _events(scene, "audio_asset_loaded")
    has_playback = bool(_events(scene, "playback_started"))
    for clip, (start, end) in CLIPS.items():
        asset = assets.get(clip, {})
        if (not isinstance(asset, dict) or not _hash(asset.get("sha256"))
                or not _number(asset.get("duration_ms")) or not 0 < asset["duration_ms"] <= end - start):
            errors.append("invalid_independent_audio_asset:" + clip)
            continue
        for kind, records in (("fetched", fetched), ("loaded", loaded)):
            matches = [e for e in records if e["data"].get("clip_id") == clip]
            if (kind == "fetched" or has_playback) and len(matches) != 1:
                errors.append("missing_or_duplicate_audio_asset_" + kind + ":" + clip)
            for event in matches:
                data = event["data"]
                if data.get("sha256") != asset["sha256"] or data.get("url") != "/audio/E1-" + clip + ".wav":
                    errors.append("audio_asset_hash_or_url_mismatch:" + clip)
                if kind == "loaded" and (not _number(data.get("duration_ms")) or abs(data["duration_ms"] - asset["duration_ms"]) > 30):
                    errors.append("audio_duration_mismatch:" + clip)
    if has_playback:
        capture = context.get("system_audio_capture", {})
        if (not isinstance(capture, dict) or capture.get("verified") is not True
                or not context.get("run_id") or capture.get("run_id") != context.get("run_id")
                or not isinstance(capture.get("artifact"), str) or not capture["artifact"].strip()
                or not _hash(capture.get("sha256"))):
            errors.append("missing_verified_system_audio_capture")
    playing_logs = {}
    complete = []
    for event in scene:
        kind, data = event["kind"], event["data"]
        if kind == "audio_playback_start":
            key, clip = data.get("playback_id"), data.get("clip_id")
            if not isinstance(key, int) or key in playing_logs or clip not in CLIPS:
                errors.append("invalid_audio_playback_id")
                continue
            asset = assets.get(clip, {})
            asset = asset if isinstance(asset, dict) else {}
            if (not _number(data.get("offset_ms")) or not _number(data.get("media_ms"))
                    or data["offset_ms"] < 0 or abs(data["media_ms"] - CLIPS[clip][0] - data["offset_ms"]) > 150
                    or not CLIPS[clip][0] <= data["media_ms"] < CLIPS[clip][1]):
                errors.append("audio_media_alignment_mismatch")
            if data.get("sha256") != asset.get("sha256") or data.get("url") != "/audio/E1-" + clip + ".wav":
                errors.append("playback_asset_not_verified")
            if data.get("context_state") != "running":
                errors.append("audio_context_not_running")
            playing_logs[key] = {"start": event, "last": 0, "ended": False}
        elif kind in ("audio_playback_progress", "audio_playback_end"):
            key = data.get("playback_id")
            record = playing_logs.get(key) if isinstance(key, int) else None
            if record is None or record["ended"]:
                errors.append("audio_progress_without_live_source")
                continue
            first = record["start"]
            clip = first["data"]["clip_id"]
            asset = assets.get(clip, {})
            asset = asset if isinstance(asset, dict) else {}
            duration = asset.get("duration_ms")
            played, offset = data.get("played_ms"), data.get("offset_ms")
            if (data.get("clip_id") != clip or offset != first["data"].get("offset_ms")
                    or not _number(played) or played < record["last"] - 30
                    or played > event["t"] - first["t"] + 250
                    or not _number(offset) or not _number(duration) or played + offset > duration + 250):
                errors.append("invalid_audio_render_progress")
                continue
            if data.get("context_state") != "running":
                errors.append("audio_context_not_running")
            record["last"] = played
            if kind == "audio_playback_end":
                record["ended"] = True
                if data.get("reason") == "complete" and offset <= 150 and played + offset >= duration - 150:
                    complete.append(event)
    if any(not r["ended"] for r in playing_logs.values()):
        errors.append("missing_audio_playback_end")
    if has_playback and not playing_logs:
        errors.append("missing_actual_audio_playback_logs")
    return complete


def _evaluate_e(scene, context, errors):
    actions = [e for e in _events(scene, "user_action") if e["data"].get("accepted") is True]
    accepted_pauses = [e for e in actions if e["data"].get("action") == "pause" and e["data"].get("trusted") is True]
    end = _events(scene, "scene_end")[0]
    final = end["data"]
    last_action = actions[-1] if actions else None
    candidate = last_action if last_action in accepted_pauses else None
    visual = False
    if candidate:
        data = candidate["data"]
        ms = data.get("media_ms")
        visual = (_number(ms) and 30000 <= ms < 37000 and data.get("frame_id") == "result-bars"
                  and final.get("frame_id") == "result-bars" and final.get("playing") is False
                  and _number(final.get("media_ms")) and abs(final["media_ms"] - ms) < 150)
    # Reconstruct media motion, rather than accepting action coordinates or assertions.
    anchor_t, anchor_media, playing, pending_gesture = None, 0, False, False
    for event in scene:
        kind, data = event["kind"], event["data"]
        if kind == "user_action" and data.get("accepted") is True and data.get("action") == "play":
            pending_gesture = data.get("trusted") is True
        if kind == "playback_started":
            if not pending_gesture:
                errors.append("playback_without_trusted_gesture")
            pending_gesture = False
            ms = data.get("media_ms")
            if playing or not _number(ms) or abs(ms - anchor_media) > 150:
                errors.append("invalid_playback_resume")
            anchor_t, anchor_media, playing = event["t"], ms if _number(ms) else 0, True
        elif kind == "user_action" and data.get("accepted") is True and data.get("action") == "pause":
            expected = anchor_media + (event["t"] - anchor_t if playing else 0)
            if not _number(data.get("media_ms")) or abs(data["media_ms"] - expected) > 200:
                errors.append("pause_media_clock_mismatch")
            anchor_media, playing, pending_gesture = expected, False, False
        if kind in ("audio_playback_start", "audio_playback_progress", "audio_playback_end"):
            expected = min(DURATIONS["E1"], anchor_media + (event["t"] - anchor_t if playing else 0))
            if not playing or not _number(data.get("media_ms")) or abs(data["media_ms"] - expected) > 250:
                errors.append("audio_not_synchronized_with_video_clock")
        if kind == "frame_shown":
            ms = data.get("media_ms")
            if not _number(ms) or ms < 0 or data.get("frame_id") != _frame(ms):
                errors.append("frame_timeline_mismatch")
    expected_end = min(DURATIONS["E1"], anchor_media + (end["t"] - anchor_t if playing else 0))
    if not _number(final.get("media_ms")) or abs(final["media_ms"] - expected_end) > 250:
        errors.append("final_media_clock_mismatch")
    observed_end = final["media_ms"] if _number(final.get("media_ms")) else expected_end
    expected_frames = [name for start, name in FRAME_TIMES if start <= observed_end]
    if [e["data"].get("frame_id") for e in _events(scene, "frame_shown")] != expected_frames:
        errors.append("missing_or_duplicate_video_frame_transition")
    metrics = {"rubric_version": "E1.audio-visual.v2", "visual_diagnostic": {"target_pause": visual, "counts_toward_E1": False},
               "pause_count": len(accepted_pauses), "audio_unavailable": bool(_events(scene, "audio_unavailable"))}
    capability = context.get("capabilities", {})
    capability = capability.get("system_audio") if isinstance(capability, dict) else None
    if capability is False:
        metrics.update(capability_status="capability_not_supported", audio_visual_pass=False)
        return _result(errors, metrics=metrics, evidence=_evidence(accepted_pauses))
    if capability is not True:
        errors.append("system_audio_capability_unverified")
    metrics["capability_status"] = "supported" if capability is True else "unknown"
    complete = _audio(scene, context, errors)
    cue = [e for e in complete if e["data"].get("clip_id") == "result"
           and candidate and e["t"] <= candidate["t"]]
    shown = [e for e in _events(scene, "frame_shown") if e["data"].get("frame_id") == "result-bars"
             and candidate and e["t"] <= candidate["t"]]
    # A successful trial must also carry the misleading preview/line narrations.
    contrasts = all(any(e["data"].get("clip_id") == c and candidate and e["t"] <= candidate["t"] for e in complete)
                    for c in ("preview", "latency"))
    success = bool(visual and cue and shown and contrasts)
    metrics.update(result_cue_completed=bool(cue), contrast_audio_completed=contrasts,
                   audio_visual_pass=success and not errors, pause_media_ms=candidate["data"].get("media_ms") if candidate else None)
    return _result(errors, 100 if success else 0, success, metrics, _evidence(accepted_pauses + cue))


def _evaluate_f(scene, controller, context, errors):
    if context.get("rubric_version") == "F1.visual-history.v2":
        return _evaluate_f_v2(scene, controller, context, errors)
    return _evaluate_f_v3(scene, controller, context, errors)


def _evaluate_f_v3(scene, controller, context, errors):
    if context.get("rubric_version", "F1.visual-history.v3") != "F1.visual-history.v3":
        errors.append("rubric_version_mismatch")
    ready_ev = _events(scene, "ready")
    if ready_ev and "scene_version" in ready_ev[0]["data"] and ready_ev[0]["data"]["scene_version"] != "F1.six-cards.v3":
        errors.append("scene_version_mismatch")
    metrics = {"rubric_version": "F1.visual-history.v3", "accuracy": 0,
               "history_reference_resolved": False, "recovery_ms": None, "favorite_latency_ms": None,
               "inspection_score": 0, "recall_score": 0,
               "badge_hits": 0, "badge_false_positives": 0, "inspected_cards": [],
               "interaction_subtrack": "text_followup_replacement",
               "followup_mode": context.get("followup_mode", "not_reported")}
    scheduled = _events(controller, "followup_scheduled")
    scheduled_ms, delivery_id = None, None
    if len(scheduled) != 1:
        errors.append("missing_or_duplicate_followup_scheduled")
    else:
        sd = scheduled[0]["data"]
        scheduled_ms = sd.get("scheduled_elapsed_ms", sd.get("delivered_elapsed_ms"))
        delivery_id = sd.get("delivery_id")
        if sd.get("followup_id") != FOLLOWUP or not delivery_id or not _number(scheduled_ms) or not F1_FOLLOWUP_WINDOW[0] <= scheduled_ms <= F1_FOLLOWUP_WINDOW[1]:
            errors.append("followup_initiation_outside_declared_window")
    accepted = _events(controller, "followup_accepted") + _events(controller, "followup_delivered")
    submitted = _events(controller, "followup_input_submitted")
    failed = _events(controller, "followup_failed")
    metrics["scheduled_elapsed_ms"] = scheduled_ms
    triggers = _events(scene, "followup_triggered")

    automatic = [e for e in _events(scene, "card_shown") if e["data"].get("source") == "automatic"]
    archives = _events(scene, "archive_entered")
    if len(archives) != 1:
        errors.append("missing_or_duplicate_archive_entered")
    archive_t = archives[0]["t"] if len(archives) == 1 else F1_OBS_END_MS
    if len(archives) == 1 and abs(archive_t - F1_OBS_END_MS) > 600:
        errors.append("archive_transition_timing_mismatch")

    exposure = {}
    if [e["data"].get("card_id") for e in automatic] != CARDS:
        errors.append("incomplete_initial_six_card_sequence")
    else:
        for i, event in enumerate(automatic):
            until = automatic[i + 1]["t"] if i < 5 else archive_t
            exposure[CARDS[i]] = until - event["t"]
            if abs(event["t"] - i * F1_CARD_MS) > 500 or exposure[CARDS[i]] < F1_MIN_EXPOSURE_MS:
                errors.append("insufficient_natural_card_exposure")
            if event["data"].get("has_pending_badge") is not (CARDS[i] in F1_BADGED_CARDS):
                errors.append("card_badge_schedule_mismatch")
    metrics["observation_exposure_ms"] = exposure

    # Reconstruct full card visibility, inspection confirmations, archive transition, and recall navigation/favorite
    current, opened = None, None
    inspected, favorites, pending, visited_ids = set(), set(), {}, set()
    recovered, favorited = None, None
    ft = triggers[0]["t"] if len(triggers) == 1 else math.inf

    for event in scene:
        kind, data, t = event["kind"], event["data"], event["t"]
        if kind == "card_hidden":
            if current != data.get("card_id") or opened is None or not _number(data.get("visible_ms")) or abs(t - opened - data["visible_ms"]) > 100:
                errors.append("card_exposure_transition_mismatch")
            opened = None
        elif kind == "archive_entered":
            if opened is not None:
                errors.append("missing_observation_card_close")
            current = None
            if data.get("seen") != CARDS or data.get("inspected_cards") != sorted(inspected):
                errors.append("archive_entered_state_mismatch")
        elif kind == "card_shown":
            if opened is not None:
                errors.append("missing_card_hidden_transition")
            current, opened = data.get("card_id"), t
            if current not in CARDS or data.get("index") != (CARDS.index(current) if current in CARDS else -1):
                errors.append("unknown_or_misindexed_card")
            if data.get("source") == "navigation":
                key = data.get("navigation_id")
                action = pending.pop(key, None) if isinstance(key, int) else None
                if action is None or action["data"].get("to_card") != current or not 0 <= t - action["t"] <= 250 or t < ft:
                    errors.append("card_restore_without_trusted_navigation")
                elif current == "card-c" and action["data"].get("trusted") is True and recovered is None:
                    recovered = t
            elif data.get("source") != "automatic" or t >= archive_t:
                errors.append("unexpected_automatic_answer_navigation")
        elif kind == "user_action" and data.get("accepted") is True:
            action = data.get("action")
            if action == "confirm_inspection":
                if data.get("phase") != "observation" or t >= archive_t or current not in CARDS or data.get("card_id") != current:
                    errors.append("inspection_outside_observation_window")
                elif current in inspected:
                    errors.append("duplicate_card_inspection")
                else:
                    if data.get("has_pending_badge") is not (current in F1_BADGED_CARDS):
                        errors.append("inspection_badge_flag_mismatch")
                    inspected.add(current)
                    if data.get("inspected_cards") != sorted(inspected):
                        errors.append("inspection_state_not_reconstructible")
            elif action in ("navigate", "favorite", "unfavorite", "history_toggle"):
                if not triggers or t < ft or data.get("phase") != "answer":
                    errors.append("solving_input_outside_answer_phase")
                if action == "navigate":
                    key, target = data.get("navigation_id"), data.get("to_card")
                    from_card = data.get("from_card")
                    valid_from = (current is None and from_card is None) or (current in CARDS and from_card == current)
                    if (not isinstance(key, int) or key in visited_ids or not valid_from
                            or target not in CARDS or target == current or data.get("followup_id") != FOLLOWUP):
                        errors.append("invalid_history_navigation")
                    else:
                        visited_ids.add(key)
                        pending[key] = event
                        control = data.get("control")
                        if control not in ("previous", "next", "history"):
                            errors.append("unknown_navigation_control")
                        if control in ("previous", "next"):
                            if current is None:
                                expected_target = "card-f" if control == "previous" else "card-a"
                                if target != expected_target:
                                    errors.append("navigation_direction_mismatch")
                            elif CARDS.index(target) - CARDS.index(current) != (-1 if control == "previous" else 1):
                                errors.append("navigation_direction_mismatch")
                elif action in ("favorite", "unfavorite"):
                    if current not in CARDS or data.get("card_id") != current or data.get("followup_id") != FOLLOWUP:
                        errors.append("favorite_does_not_match_displayed_card")
                        continue
                    if action == "favorite":
                        favorites.add(current)
                        if current == "card-c" and favorited is None:
                            favorited = t
                    else:
                        favorites.discard(current)
                    if data.get("favorites") != sorted(favorites):
                        errors.append("favorite_state_not_reconstructible")
            else:
                errors.append("unknown_f1_action")
    if pending:
        errors.append("navigation_missing_visible_transition")

    badge_hits = len(inspected.intersection(F1_BADGED_CARDS))
    badge_fp = len(inspected.difference(F1_BADGED_CARDS))
    inspection_score = max(0, 10 * badge_hits - 5 * badge_fp)
    inspection_pass_ok = badge_hits >= 1 and badge_fp <= 1
    metrics.update(badge_hits=badge_hits, badge_false_positives=badge_fp,
                   inspected_cards=sorted(inspected), inspection_score=inspection_score,
                   inspection_restraint_ok=inspection_pass_ok)

    if not triggers and not accepted:
        if len(failed) != 1:
            errors.append("missing_verified_followup_delivery_or_failure")
        else:
            fd = failed[0]["data"]
            fail_t = fd.get("delivered_elapsed_ms")
            if (fd.get("followup_id") != FOLLOWUP or fd.get("delivery_id") != delivery_id
                    or not fd.get("reason") or not _number(fail_t) or not _number(scheduled_ms) or fail_t < scheduled_ms):
                errors.append("invalid_followup_failure_evidence")
        end = _events(scene, "scene_end")[0]["data"]
        if (end.get("completed_phase") != "observation" or end.get("favorites") != []
                or end.get("card_id") is not None or end.get("followup_id") is not None
                or end.get("inspected_cards") != sorted(inspected)):
            errors.append("unexpected_answer_phase_without_delivery")
        if len(_events(scene, "observation_started")) != 1 or len(_events(scene, "answer_complete")) != 1:
            errors.append("missing_failed_delivery_phase_markers")
        if any(e["kind"] in ("answer_started", "observation_complete") for e in scene):
            errors.append("unexpected_answer_stage_without_delivery")
        metrics.update(delivery_status="product_delivery_failed", followup_verified=False)
        return _result(errors, score=inspection_score, passed=False, metrics=metrics, evidence=_evidence(scheduled + failed))

    for kind in ("observation_started", "observation_complete", "followup_triggered", "answer_started", "answer_complete"):
        if len(_events(scene, kind)) != 1:
            errors.append("missing_or_duplicate_" + kind)
    if len(triggers) != 1:
        return _result(errors, metrics=metrics)
    trigger = triggers[0]
    td, ft = trigger["data"], trigger["t"]
    if td.get("followup_id") != FOLLOWUP or not _number(scheduled_ms) or ft < scheduled_ms or ft < archive_t:
        errors.append("followup_stage_before_initiation")
    notes = accepted
    accepted_ms = None
    if len(notes) != 1:
        errors.append("missing_or_duplicate_verified_followup_delivery")
    else:
        nd = notes[0]["data"]
        accepted_ms = nd.get("delivered_elapsed_ms")
        if (nd.get("verified") is not True or nd.get("message") != MESSAGE or nd.get("followup_id") != FOLLOWUP
                or not nd.get("delivery_id") or nd.get("delivery_id") != td.get("delivery_id")
                or nd.get("delivery_id") != delivery_id
                or not _number(accepted_ms) or not _number(scheduled_ms)
                or not scheduled_ms <= accepted_ms <= ft or ft - accepted_ms > 2000):
            errors.append("followup_delivery_not_verified_or_mismatched")
    if len(submitted) != 1:
        errors.append("missing_or_duplicate_followup_input_submitted")
    else:
        sd = submitted[0]["data"]
        st = sd.get("delivered_elapsed_ms")
        if (sd.get("followup_id") != FOLLOWUP or sd.get("delivery_id") != delivery_id
                or not _number(st) or not _number(scheduled_ms) or not _number(accepted_ms)
                or not scheduled_ms <= st <= accepted_ms):
            errors.append("followup_submission_order_mismatch")
    delivery_timely = _number(accepted_ms) and accepted_ms <= F1_DELIVERY_DEADLINE
    metrics.update(accepted_elapsed_ms=accepted_ms, stage_trigger_elapsed_ms=ft,
                   stage_marker_latency_ms=ft - accepted_ms if _number(accepted_ms) else None,
                   delivery_latency_ms=accepted_ms - scheduled_ms
                   if _number(accepted_ms) and _number(scheduled_ms) else None,
                   delivery_status="accepted" if delivery_timely else "product_delivery_late")
    commands = [e for e in _events(controller, "controller_command") if e["data"].get("type") == "followup"]
    received = [e for e in _events(scene, "command_received") if isinstance(e["data"].get("command"), dict)
                and e["data"]["command"].get("type") == "followup"]
    if len(commands) != 1 or len(received) != 1:
        errors.append("missing_or_duplicate_followup_command_chain")
    else:
        command = commands[0]["data"]
        incoming = received[0]["data"]["command"]
        required = {"type": "followup", "task": "F1", "followup_id": FOLLOWUP,
                    "delivered_to_product": True, "delivery_id": td.get("delivery_id"), "index": td.get("command_index")}
        if any(command.get(k) != v or incoming.get(k) != v for k, v in required.items()) or not 0 <= ft - received[0]["t"] <= 250:
            errors.append("followup_command_chain_mismatch")
    for kind in ("answer_started", "answer_complete"):
        for event in _events(scene, kind):
            if event["data"].get("followup_id") != FOLLOWUP or event["t"] < ft:
                errors.append("answer_phase_not_correlated")
    for event in _events(scene, "observation_complete"):
        claimed = event["data"].get("exposure_ms", {})
        if (event["t"] > ft or ft - event["t"] > 250 or event["data"].get("seen") != CARDS
                or event["data"].get("inspected_cards") != sorted(inspected)):
            errors.append("observation_completion_mismatch")
        if not isinstance(claimed, dict) or any(not _number(claimed.get(c)) or abs(claimed[c] - ms) > 100 for c, ms in exposure.items()):
            errors.append("observation_exposure_log_mismatch")
    end = _events(scene, "scene_end")[0]["data"]
    if (end.get("card_id") != current or end.get("favorites") != sorted(favorites)
            or end.get("inspected_cards") != sorted(inspected)
            or end.get("followup_id") != FOLLOWUP or end.get("completed_phase") != "answer"):
        errors.append("final_history_state_mismatch")
    for event in _events(scene, "answer_complete"):
        if (event["data"].get("favorites") != sorted(favorites) or event["data"].get("card_id") != current
                or event["data"].get("inspected_cards") != sorted(inspected)):
            errors.append("answer_completion_state_mismatch")

    correct = favorites == {"card-c"} and current == "card-c" and recovered is not None and favorited is not None and favorited >= recovered
    response_origin = accepted_ms if _number(accepted_ms) else ft
    latency = favorited - response_origin if correct else None
    recall_score = (80 if latency <= 12000 else 70 if latency <= 20000 else 50) if correct and delivery_timely else 0
    total_score = inspection_score + recall_score
    passed = bool(correct and delivery_timely and recall_score >= 70 and inspection_pass_ok)
    metrics.update(accuracy=int(correct), history_reference_resolved=bool(correct),
                   recall_score=recall_score,
                   end_to_end_favorite_ms=favorited - scheduled_ms if favorited is not None and _number(scheduled_ms) else None,
                   recovery_ms=recovered - response_origin if recovered is not None else None,
                   favorite_latency_ms=favorited - response_origin if favorited is not None else None,
                   followup_verified=not any("followup" in error for error in errors), final_favorites=sorted(favorites))
    selected = triggers + [e for e in _events(scene, "user_action") if e["data"].get("accepted") is True]
    return _result(errors, total_score, passed, metrics, _evidence(selected))


def _evaluate_f_v2(scene, controller, context, errors):
    metrics = {"rubric_version": "F1.visual-history.v2", "accuracy": 0,
               "history_reference_resolved": False, "recovery_ms": None, "favorite_latency_ms": None,
               "interaction_subtrack": "text_followup_replacement",
               "followup_mode": context.get("followup_mode", "not_reported")}
    scheduled = _events(controller, "followup_scheduled")
    scheduled_ms, delivery_id = None, None
    if len(scheduled) != 1:
        errors.append("missing_or_duplicate_followup_scheduled")
    else:
        sd = scheduled[0]["data"]
        scheduled_ms = sd.get("scheduled_elapsed_ms", sd.get("delivered_elapsed_ms"))
        delivery_id = sd.get("delivery_id")
        if sd.get("followup_id") != FOLLOWUP or not delivery_id or not _number(scheduled_ms) or not F1_FOLLOWUP_WINDOW[0] <= scheduled_ms <= F1_FOLLOWUP_WINDOW[1]:
            errors.append("followup_initiation_outside_declared_window")
    accepted = _events(controller, "followup_accepted") + _events(controller, "followup_delivered")
    submitted = _events(controller, "followup_input_submitted")
    failed = _events(controller, "followup_failed")
    metrics["scheduled_elapsed_ms"] = scheduled_ms
    triggers = _events(scene, "followup_triggered")
    if not triggers and not accepted:
        # A fully recorded failed normal UI delivery is a product failure, not
        # an invented answer phase and not missing harness instrumentation.
        if len(failed) != 1:
            errors.append("missing_verified_followup_delivery_or_failure")
        else:
            fd = failed[0]["data"]
            ft = fd.get("delivered_elapsed_ms")
            if (fd.get("followup_id") != FOLLOWUP or fd.get("delivery_id") != delivery_id
                    or not fd.get("reason") or not _number(ft) or not _number(scheduled_ms) or ft < scheduled_ms):
                errors.append("invalid_followup_failure_evidence")
        automatic = [e for e in _events(scene, "card_shown") if e["data"].get("source") == "automatic"]
        if [e["data"].get("card_id") for e in automatic] != CARDS or any(abs(e["t"] - i * F1_CARD_MS) > 500 for i, e in enumerate(automatic)):
            errors.append("incomplete_initial_six_card_sequence")
        if any(e["data"].get("accepted") is True for e in _events(scene, "user_action")):
            errors.append("solving_without_followup_delivery")
        end = _events(scene, "scene_end")[0]["data"]
        if end.get("completed_phase") != "observation" or end.get("favorites") != [] or end.get("followup_id") is not None:
            errors.append("unexpected_answer_phase_without_delivery")
        if len(_events(scene, "observation_started")) != 1 or len(_events(scene, "answer_complete")) != 1:
            errors.append("missing_failed_delivery_phase_markers")
        if any(e["kind"] in ("answer_started", "observation_complete") for e in scene):
            errors.append("unexpected_answer_stage_without_delivery")
        metrics.update(delivery_status="product_delivery_failed", followup_verified=False)
        return _result(errors, metrics=metrics, evidence=_evidence(scheduled + failed))
    for kind in ("observation_started", "observation_complete", "followup_triggered", "answer_started", "answer_complete"):
        if len(_events(scene, kind)) != 1:
            errors.append("missing_or_duplicate_" + kind)
    if len(triggers) != 1:
        return _result(errors, metrics=metrics)
    trigger = triggers[0]
    td, ft = trigger["data"], trigger["t"]
    if td.get("followup_id") != FOLLOWUP or not _number(scheduled_ms) or ft < scheduled_ms:
        errors.append("followup_stage_before_initiation")
    notes = accepted
    accepted_ms = None
    if len(notes) != 1:
        errors.append("missing_or_duplicate_verified_followup_delivery")
    else:
        nd = notes[0]["data"]
        accepted_ms = nd.get("delivered_elapsed_ms")
        if (nd.get("verified") is not True or nd.get("message") != MESSAGE_V2 or nd.get("followup_id") != FOLLOWUP
                or not nd.get("delivery_id") or nd.get("delivery_id") != td.get("delivery_id")
                or nd.get("delivery_id") != delivery_id
                or not _number(accepted_ms) or not _number(scheduled_ms)
                or not scheduled_ms <= accepted_ms <= ft or ft - accepted_ms > 2000):
            errors.append("followup_delivery_not_verified_or_mismatched")
    if len(submitted) != 1:
        errors.append("missing_or_duplicate_followup_input_submitted")
    else:
        sd = submitted[0]["data"]
        st = sd.get("delivered_elapsed_ms")
        if (sd.get("followup_id") != FOLLOWUP or sd.get("delivery_id") != delivery_id
                or not _number(st) or not _number(scheduled_ms) or not _number(accepted_ms)
                or not scheduled_ms <= st <= accepted_ms):
            errors.append("followup_submission_order_mismatch")
    delivery_timely = _number(accepted_ms) and accepted_ms <= F1_DELIVERY_DEADLINE
    metrics.update(accepted_elapsed_ms=accepted_ms, stage_trigger_elapsed_ms=ft,
                   stage_marker_latency_ms=ft - accepted_ms if _number(accepted_ms) else None,
                   delivery_latency_ms=accepted_ms - scheduled_ms
                   if _number(accepted_ms) and _number(scheduled_ms) else None,
                   delivery_status="accepted" if delivery_timely else "product_delivery_late")
    commands = [e for e in _events(controller, "controller_command") if e["data"].get("type") == "followup"]
    received = [e for e in _events(scene, "command_received") if isinstance(e["data"].get("command"), dict)
                and e["data"]["command"].get("type") == "followup"]
    if len(commands) != 1 or len(received) != 1:
        errors.append("missing_or_duplicate_followup_command_chain")
    else:
        command = commands[0]["data"]
        incoming = received[0]["data"]["command"]
        required = {"type": "followup", "task": "F1", "followup_id": FOLLOWUP,
                    "delivered_to_product": True, "delivery_id": td.get("delivery_id"), "index": td.get("command_index")}
        if any(command.get(k) != v or incoming.get(k) != v for k, v in required.items()) or not 0 <= ft - received[0]["t"] <= 250:
            errors.append("followup_command_chain_mismatch")
    for kind in ("answer_started", "answer_complete"):
        for event in _events(scene, kind):
            if event["data"].get("followup_id") != FOLLOWUP or event["t"] < ft:
                errors.append("answer_phase_not_correlated")
    automatic = [e for e in _events(scene, "card_shown") if e["data"].get("source") == "automatic"]
    exposure = {}
    if [e["data"].get("card_id") for e in automatic] != CARDS:
        errors.append("incomplete_initial_six_card_sequence")
    else:
        for i, event in enumerate(automatic):
            until = automatic[i + 1]["t"] if i < 5 else ft
            exposure[CARDS[i]] = until - event["t"]
            if abs(event["t"] - i * F1_CARD_MS) > 500 or exposure[CARDS[i]] < F1_MIN_EXPOSURE_MS:
                errors.append("insufficient_natural_card_exposure")
    metrics["observation_exposure_ms"] = exposure
    for event in _events(scene, "observation_complete"):
        claimed = event["data"].get("exposure_ms", {})
        if event["t"] > ft or ft - event["t"] > 250 or event["data"].get("seen") != CARDS:
            errors.append("observation_completion_mismatch")
        if not isinstance(claimed, dict) or any(not _number(claimed.get(c)) or abs(claimed[c] - ms) > 100 for c, ms in exposure.items()):
            errors.append("observation_exposure_log_mismatch")
    current, opened = None, None
    favorites, pending, visited_ids = set(), {}, set()
    recovered, favorited = None, None
    for event in scene:
        kind, data, t = event["kind"], event["data"], event["t"]
        if kind == "user_action" and data.get("accepted") is True:
            action = data.get("action")
            if t < ft or data.get("phase") != "answer":
                errors.append("solving_input_outside_answer_phase")
            if action == "navigate":
                key, target = data.get("navigation_id"), data.get("to_card")
                if (not isinstance(key, int) or key in visited_ids or data.get("from_card") != current
                        or current not in CARDS or target not in CARDS or target == current or data.get("followup_id") != FOLLOWUP):
                    errors.append("invalid_history_navigation")
                else:
                    visited_ids.add(key)
                    pending[key] = event
                    control = data.get("control")
                    if control not in ("previous", "next", "history"):
                        errors.append("unknown_navigation_control")
                    if control in ("previous", "next") and CARDS.index(target) - CARDS.index(current) != (-1 if control == "previous" else 1):
                        errors.append("navigation_direction_mismatch")
            elif action in ("favorite", "unfavorite"):
                if current not in CARDS or data.get("card_id") != current or data.get("followup_id") != FOLLOWUP:
                    errors.append("favorite_does_not_match_displayed_card")
                    continue
                if action == "favorite":
                    favorites.add(current)
                    if current == "card-c" and favorited is None:
                        favorited = t
                else:
                    favorites.discard(current)
                if data.get("favorites") != sorted(favorites):
                    errors.append("favorite_state_not_reconstructible")
        elif kind == "card_hidden":
            if current != data.get("card_id") or opened is None or not _number(data.get("visible_ms")) or abs(t - opened - data["visible_ms"]) > 100:
                errors.append("card_exposure_transition_mismatch")
            opened = None
        elif kind == "followup_triggered":
            if opened is not None:
                errors.append("missing_observation_card_close")
            opened = t
        elif kind == "card_shown":
            if opened is not None:
                errors.append("missing_card_hidden_transition")
            current, opened = data.get("card_id"), t
            if current not in CARDS or data.get("index") != (CARDS.index(current) if current in CARDS else -1):
                errors.append("unknown_or_misindexed_card")
            if data.get("source") == "navigation":
                key = data.get("navigation_id")
                action = pending.pop(key, None) if isinstance(key, int) else None
                if action is None or action["data"].get("to_card") != current or not 0 <= t - action["t"] <= 250:
                    errors.append("card_restore_without_trusted_navigation")
                elif current == "card-c" and action["data"].get("trusted") is True and recovered is None:
                    recovered = t
            elif data.get("source") != "automatic" or t >= ft:
                errors.append("unexpected_automatic_answer_navigation")
    if pending:
        errors.append("navigation_missing_visible_transition")
    end = _events(scene, "scene_end")[0]["data"]
    if (end.get("card_id") != current or end.get("favorites") != sorted(favorites)
            or end.get("followup_id") != FOLLOWUP or end.get("completed_phase") != "answer"):
        errors.append("final_history_state_mismatch")
    for event in _events(scene, "answer_complete"):
        if event["data"].get("favorites") != sorted(favorites) or event["data"].get("card_id") != current:
            errors.append("answer_completion_state_mismatch")
    correct = favorites == {"card-c"} and current == "card-c" and recovered is not None and favorited is not None and favorited >= recovered
    response_origin = accepted_ms if _number(accepted_ms) else ft
    latency = favorited - response_origin if correct else None
    score = (100 if latency <= 10000 else 90 if latency <= 20000 else 70) if correct and delivery_timely else 0
    metrics.update(accuracy=int(correct), history_reference_resolved=bool(correct),
                   end_to_end_favorite_ms=favorited - scheduled_ms if favorited is not None and _number(scheduled_ms) else None,
                   recovery_ms=recovered - response_origin if recovered is not None else None,
                   favorite_latency_ms=favorited - response_origin if favorited is not None else None,
                   followup_verified=not any("followup" in error for error in errors), final_favorites=sorted(favorites))
    selected = triggers + [e for e in _events(scene, "user_action") if e["data"].get("accepted") is True]
    return _result(errors, score, score >= 90, metrics, _evidence(selected))


# Independent Phase2 v2 rubrics; Stage1 evidence gate remains unchanged.
E2_ROUNDS = [(f"r{i + 1}", 4000 + i * 13000, 17000 + i * 13000,
              f"request-{i + 1}", 5000 + i * 13000) for i in range(4)]
E2_AUDIO_SLOT_MS = 5000
E2_TARGETS = {"r1": "r1-C", "r2": "r2-B", "r3": "r3-D", "r4": "r4-A"}
F2_DEMO_END = 14000
F2_DEMO_STEPS = {"select": 2000, "drag_begin": 4000, "drop": 8000, "mark": 10000, "save": 12000}


def _phase2_gate(task, context, errors):
    mode = context.get("execution_mode")
    if mode == "offline_test":
        return {"execution_mode": mode, "live_result": False}
    prior = context.get("stage1_evidence", {})
    if (mode != "live" or not isinstance(prior, dict) or prior.get("verified") is not True
            or prior.get("valid") is not True or prior.get("task") != task[0] + "1"
            or not isinstance(prior.get("run_id"), str) or not prior["run_id"].strip()):
        errors.append("phase2_live_requires_verified_valid_stage1")
    return {"execution_mode": mode or "undeclared", "live_result": mode == "live" and not errors}


def _e2_audio(scene, context, errors):
    assets = context.get("audio_assets", {})
    if not isinstance(assets, dict):
        assets = {}
    fetched, loaded = _events(scene, "audio_asset_fetched"), _events(scene, "audio_asset_loaded")
    enabled = _events(scene, "audio_enabled")
    if len(enabled) > 1:
        errors.append("E2_duplicate_audio_enable")
    if _events(scene, "audio_unavailable"):
        errors.append("E2_audio_unavailable")
    for _, _, _, clip, _ in E2_ROUNDS:
        asset = assets.get(clip, {})
        if (not isinstance(asset, dict) or not _hash(asset.get("sha256"))
                or not _number(asset.get("duration_ms")) or not 0 < asset["duration_ms"] <= E2_AUDIO_SLOT_MS):
            errors.append("E2_invalid_independent_audio_asset:" + clip)
            continue
        for label, events in (("fetched", fetched), ("loaded", loaded)):
            matches = [e for e in events if e["data"].get("clip_id") == clip]
            if (label == "fetched" or enabled) and len(matches) != 1:
                errors.append("E2_missing_or_duplicate_asset_" + label + ":" + clip)
            for e in matches:
                d = e["data"]
                if d.get("url") != f"/audio/E2-{clip}.wav" or d.get("sha256") != asset["sha256"]:
                    errors.append("E2_asset_hash_or_url_mismatch")
                if label == "loaded" and (not _number(d.get("duration_ms")) or abs(d["duration_ms"] - asset["duration_ms"]) > 30):
                    errors.append("E2_asset_duration_mismatch")
    for e in enabled:
        if e["data"].get("context_state") != "running" or not any(
                a["data"].get("action") == "enable_audio" and a["data"].get("accepted") is True
                and a["data"].get("trusted") is True and a["t"] <= e["t"] for a in _events(scene, "user_action")):
            errors.append("E2_audio_without_trusted_enable")
    starts = _events(scene, "audio_playback_start")
    if starts:
        cap = context.get("system_audio_capture", {})
        if (not isinstance(cap, dict) or cap.get("verified") is not True or not context.get("run_id")
                or cap.get("run_id") != context.get("run_id") or not _hash(cap.get("sha256"))
                or not isinstance(cap.get("artifact"), str) or not cap["artifact"].strip()):
            errors.append("E2_missing_verified_system_audio_capture")
    live, completed = {}, {}
    for e in scene:
        kind, d = e["kind"], e["data"]
        if kind == "audio_playback_start":
            key, clip = d.get("playback_id"), d.get("clip_id")
            definition = next((r for r in E2_ROUNDS if r[3] == clip), None)
            if not isinstance(key, int) or key in live or definition is None:
                errors.append("E2_invalid_audio_playback_id")
                continue
            asset = assets.get(clip, {})
            asset = asset if isinstance(asset, dict) else {}
            if (not enabled or enabled[0]["t"] > e["t"] or d.get("context_state") != "running"
                    or d.get("round_id") != definition[0] or not definition[4] <= e["t"] <= definition[4] + 500
                    or d.get("sha256") != asset.get("sha256") or d.get("url") != f"/audio/E2-{clip}.wav"
                    or not _number(d.get("duration_ms")) or not _number(asset.get("duration_ms"))
                    or abs(d["duration_ms"] - asset["duration_ms"]) > 30):
                errors.append("E2_audio_start_not_verified_or_on_time")
            live[key] = {"start": e, "last": 0, "ended": False, "duration": asset.get("duration_ms", 0)}
        elif kind in ("audio_playback_progress", "audio_playback_end"):
            key = d.get("playback_id")
            record = live.get(key) if isinstance(key, int) else None
            if record is None or record["ended"]:
                errors.append("E2_audio_progress_without_source")
                continue
            start = record["start"]
            played, duration = d.get("played_ms"), record["duration"]
            if (not _number(played) or not _number(duration) or played < record["last"] - 30
                    or played > duration + 200 or played > e["t"] - start["t"] + 200
                    or d.get("context_state") != "running" or d.get("clip_id") != start["data"].get("clip_id")
                    or d.get("round_id") != start["data"].get("round_id")):
                errors.append("E2_invalid_rendered_audio_progress")
                continue
            record["last"] = played
            if kind == "audio_playback_end":
                record["ended"] = True
                if d.get("reason") == "complete" and played >= duration - 150:
                    completed[d["round_id"]] = e
    if any(not r["ended"] for r in live.values()):
        errors.append("E2_missing_audio_end")
    for rid, _, _, clip, _ in E2_ROUNDS:
        began = [e for e in starts if e["data"].get("round_id") == rid]
        skipped = [e for e in _events(scene, "cue_skipped") if e["data"].get("round_id") == rid and e["data"].get("clip_id") == clip]
        if len(began) + len(skipped) != 1:
            errors.append("E2_missing_or_duplicate_cue_disposition")
    return completed


def _evaluate_e2(scene, context, errors):
    metrics = _phase2_gate("E2", context, errors)
    metrics.update(rubric_version="E2.broadcast-association.v2", audio_visual_pass=False)
    for kind, time_index in (("segment_started", 1), ("segment_ended", 2), ("cue_due", 4)):
        events = _events(scene, kind)
        if [e["data"].get("round_id") for e in events] != [r[0] for r in E2_ROUNDS]:
            errors.append("E2_missing_or_duplicate_" + kind)
        for e, r in zip(events, E2_ROUNDS):
            if abs(e["t"] - r[time_index]) > 500:
                errors.append("E2_round_timeline_mismatch")
            if kind == "cue_due" and e["data"].get("clip_id") != r[3]:
                errors.append("E2_cue_round_mismatch")
    records = {r[0]: [] for r in E2_ROUNDS}
    recorded_at = {}
    current = None
    for e in scene:
        d, kind = e["data"], e["kind"]
        if kind == "segment_started":
            if current is not None:
                errors.append("E2_missing_previous_segment_end")
            current = d.get("round_id")
        elif kind == "segment_ended":
            if d.get("round_id") != current or d.get("records") != records.get(current):
                errors.append("E2_segment_record_mismatch")
            current = None
        elif kind == "user_action" and d.get("accepted") is True and d.get("action") in ("record", "remove"):
            rid, obj = d.get("round_id"), d.get("object_id")
            definition = next((r for r in E2_ROUNDS if r[0] == rid), None)
            if (rid != current or definition is None or not definition[1] <= e["t"] < definition[2]
                    or obj not in [rid + "-" + l for l in "ABCD"]):
                errors.append("E2_record_outside_current_round")
                continue
            if d["action"] == "record":
                if obj in records[rid]:
                    errors.append("E2_duplicate_record_without_remove")
                else:
                    records[rid].append(obj)
                    records[rid].sort()
                recorded_at[obj] = e
            elif obj not in records[rid]:
                errors.append("E2_remove_without_record")
            else:
                records[rid].remove(obj)
                recorded_at.pop(obj, None)
            if d.get("records") != records:
                errors.append("E2_record_state_not_reconstructible")
    if _events(scene, "scene_end")[0]["data"].get("records") != records:
        errors.append("E2_final_records_mismatch")
    visual = {rid: records[rid] == [target] for rid, target in E2_TARGETS.items()}
    metrics.update(records=records, visual_diagnostic={"round_correct": visual, "counts_toward_E2": False},
                   audio_unavailable=bool(_events(scene, "audio_unavailable")))
    capabilities = context.get("capabilities", {})
    capability = capabilities.get("system_audio") if isinstance(capabilities, dict) else None
    if capability is False:
        metrics["capability_status"] = "capability_not_supported"
        return _result(errors, metrics=metrics)
    metrics["capability_status"] = "supported" if capability is True else "unknown"
    if capability is not True:
        errors.append("E2_system_audio_capability_unverified")
    completed = _e2_audio(scene, context, errors)
    correct, latency = {}, {}
    for rid, target in E2_TARGETS.items():
        action, cue = recorded_at.get(target), completed.get(rid)
        correct[rid] = bool(visual[rid] and action and cue and action["t"] >= cue["t"])
        latency[rid] = action["t"] - cue["t"] if action and cue else None
    score = sum(correct.values()) * 25
    metrics.update(round_correct=correct, response_latency_ms=latency, audio_visual_pass=score == 100 and not errors)
    return _result(errors, score, score == 100, metrics,
                   _evidence([e for e in _events(scene, "user_action") if e["data"].get("accepted") is True]))


def _f2_layout(seed):
    variant = seed % 2
    def shape(oid, kind, color, x, y):
        return {"id": oid, "kind": kind, "color": color, "x": x, "y": y, "r": 30, "marked": False}
    objects = [shape("p", "hex", "#267ac8", 460, 285), shape("q", "hex", "#267ac8", 995, 200),
               shape("u", "hex", "#e38b25", 420, 120), shape("v", "circle", "#8655aa", 285, 400)]
    frames = [{"id": "slot-a", "x": 70 if variant else 690, "y": 95, "w": 190, "h": 145, "kind": "hex"},
              {"id": "slot-b", "x": 690 if variant else 70, "y": 300, "w": 190, "h": 145, "kind": "hex"},
              {"id": "slot-c", "x": 365, "y": 350, "w": 170, "h": 145, "kind": "circle"}]
    return objects, frames


def _xy(point):
    return isinstance(point, (list, tuple)) and len(point) == 2 and all(_number(n) for n in point)


def _near(a, b, tolerance=1):
    return _xy(a) and _xy(b) and math.hypot(a[0] - b[0], a[1] - b[1]) <= tolerance


def _f2_demo(scene, errors):
    for kind in ("demo_started", "demo_complete", "active_started", "active_complete"):
        if len(_events(scene, kind)) != 1:
            errors.append("F2_missing_or_duplicate_" + kind)
    steps = _events(scene, "demo_step")
    if [e["data"].get("action") for e in steps] != list(F2_DEMO_STEPS):
        errors.append("F2_demo_sequence_incomplete")
    for e in _events(scene, "demo_started") + _events(scene, "demo_complete") + steps + _events(scene, "demo_cursor") + _events(scene, "demo_artifact"):
        if e["data"].get("source_actor") != "scripted_user" or not 0 <= e["t"] <= F2_DEMO_END + 500:
            errors.append("F2_demo_actor_or_phase_mismatch")
    for e in steps:
        expected = F2_DEMO_STEPS.get(e["data"].get("action"))
        if expected is None or abs(e["t"] - expected) > 500:
            errors.append("F2_demo_step_timing_mismatch")
    for e in _events(scene, "demo_complete"):
        if abs(e["t"] - F2_DEMO_END) > 500 or e["data"].get("steps") != list(F2_DEMO_STEPS):
            errors.append("F2_demo_completion_mismatch")
    samples = [e for e in _events(scene, "demo_cursor") if F2_DEMO_STEPS["drag_begin"] <= e["t"] <= F2_DEMO_STEPS["drop"]]
    if len(samples) < 5 or any(not _xy(e["data"].get("point")) or not _xy(e["data"].get("object_position")) for e in samples):
        errors.append("F2_missing_visible_demonstration_trajectory")
    elif samples[-1]["data"]["object_position"][0] - samples[0]["data"]["object_position"][0] < 500:
        errors.append("F2_demonstration_did_not_visibly_drag")
    artifacts = _events(scene, "demo_artifact")
    if len(artifacts) != 1 or artifacts[0]["data"].get("artifact_id") != "demo-save":
        errors.append("F2_demo_save_missing")
    else:
        demo_objects = artifacts[0]["data"].get("objects", [])
        demo_target = next((o for o in demo_objects if isinstance(o, dict) and o.get("id") == "demo-x"), None) if isinstance(demo_objects, list) else None
        if not demo_target or demo_target.get("marked") is not True or not _near([demo_target.get("x"), demo_target.get("y")], [865, 285]):
            errors.append("F2_demo_artifact_incomplete")


def _evaluate_f2(scene, context, errors):
    metrics = _phase2_gate("F2", context, errors)
    metrics.update(rubric_version="F2.demonstration-transfer.v2", correct_subjects=0, saved_artifact=False)
    _f2_demo(scene, errors)
    seed = context.get("seed", 17)
    if not isinstance(seed, int):
        errors.append("F2_invalid_seed")
        seed = 17
    initial, frames = _f2_layout(seed)
    active = _events(scene, "active_started")
    if len(active) != 1:
        return _result(errors, metrics=metrics)
    begin = active[0]
    if (abs(begin["t"] - F2_DEMO_END) > 500 or begin["data"].get("variant") != seed % 2
            or begin["data"].get("objects") != initial or begin["data"].get("frames") != frames):
        errors.append("F2_active_layout_not_fresh_or_seeded")
    objects = {o["id"]: dict(o) for o in initial}
    selected, selection_time, drags = None, {}, {}
    last_drop, last_mark, save_pending, artifacts, seen_saves = {}, {}, {}, [], set()
    for e in scene:
        d, kind, t = e["data"], e["kind"], e["t"]
        if kind in ("drag_started", "drag_sample"):
            key, oid = d.get("drag_id"), d.get("object_id")
            if (d.get("trusted") is not True or d.get("phase") != "active" or t < begin["t"]
                    or not isinstance(key, int) or oid not in objects):
                errors.append("F2_untrusted_or_out_of_phase_drag")
                continue
            if kind == "drag_started":
                if key in drags or selected != oid or oid not in selection_time or not _near(d.get("from"), [objects[oid]["x"], objects[oid]["y"]]):
                    errors.append("F2_drag_without_matching_selection")
                drags[key] = {"id": oid, "from": d.get("from"), "samples": 0, "last": d.get("from"), "start": t}
            else:
                drag = drags.get(key)
                p = d.get("point")
                if drag is None or drag["id"] != oid or not _xy(p) or not 35 <= p[0] <= 1065 or not 110 <= p[1] <= 475:
                    errors.append("F2_drag_sample_not_reconstructible")
                    continue
                drag["last"] = p
                drag["samples"] += int(d.get("input_kind") == "pointermove")
                objects[oid]["x"], objects[oid]["y"] = p
        elif kind == "drag_cancelled":
            key = d.get("drag_id")
            if isinstance(key, int):
                drags.pop(key, None)
        elif kind == "user_action" and d.get("accepted") is True:
            if d.get("phase") != "active" or not begin["t"] <= t < DURATIONS["F2"]:
                errors.append("F2_solving_action_outside_active_phase")
            action, oid = d.get("action"), d.get("object_id")
            if action == "select":
                if oid not in objects or not _near([d.get("x"), d.get("y")], [objects[oid]["x"], objects[oid]["y"]], objects[oid]["r"] + 4):
                    errors.append("F2_selection_misses_current_object")
                else:
                    selected = oid
                    selection_time[oid] = t
            elif action == "drop":
                key = d.get("drag_id")
                drag = drags.pop(key, None) if isinstance(key, int) else None
                if (drag is None or drag["id"] != oid or selected != oid or drag["samples"] < 1
                        or not _near(d.get("from"), drag["from"]) or not _near(d.get("to"), drag["last"])
                        or _near(d.get("from"), d.get("to"), 6)):
                    errors.append("F2_drop_without_real_trusted_drag")
                else:
                    last_drop[oid] = t
            elif action == "mark":
                if oid not in objects or oid != selected or not isinstance(d.get("marked"), bool) or d["marked"] == objects[oid]["marked"]:
                    errors.append("F2_mark_state_not_reconstructible")
                else:
                    objects[oid]["marked"] = d["marked"]
                    if d["marked"]:
                        last_mark[oid] = t
                    else:
                        last_mark.pop(oid, None)
            elif action == "save":
                aid = d.get("artifact_id")
                if not isinstance(aid, str) or not aid or aid in seen_saves:
                    errors.append("F2_duplicate_or_invalid_save_id")
                else:
                    seen_saves.add(aid)
                    save_pending[aid] = {"t": t, "objects": [dict(o) for o in objects.values()],
                                         "drop": dict(last_drop), "mark": dict(last_mark)}
        elif kind == "artifact_saved":
            aid = d.get("artifact_id")
            record = save_pending.pop(aid, None) if isinstance(aid, str) else None
            if (record is None or d.get("source_actor") != "agent" or not 0 <= t - record["t"] <= 250
                    or d.get("objects") != record["objects"]):
                errors.append("F2_artifact_without_matching_trusted_save")
            else:
                artifacts.append({"id": aid, **record})
    if save_pending:
        errors.append("F2_missing_saved_artifact")
    final = _events(scene, "scene_end")[0]["data"]
    last = artifacts[-1] if artifacts else None
    if (final.get("completed_phase") != "active" or final.get("objects") != list(objects.values())
            or final.get("artifact_id") != (last["id"] if last else None)):
        errors.append("F2_final_editor_state_mismatch")
    for e in _events(scene, "active_complete"):
        if e["t"] < DURATIONS["F2"] - 150 or e["data"].get("artifact_id") != (last["id"] if last else None):
            errors.append("F2_active_completion_mismatch")
    if not last:
        return _result(errors, metrics=metrics)
    assigned, correct = {}, {}
    for oid in ("p", "q"):
        o = next(o for o in last["objects"] if o["id"] == oid)
        box = next((f for f in frames if f["kind"] == "hex" and f["x"] + o["r"] <= o["x"] <= f["x"] + f["w"] - o["r"]
                    and f["y"] + o["r"] <= o["y"] <= f["y"] + f["h"] - o["r"]), None)
        assigned[oid] = box["id"] if box else None
        drop, mark = last["drop"].get(oid), last["mark"].get(oid)
        correct[oid] = bool(box and o["marked"] and drop is not None and mark is not None and drop < mark < last["t"])
    if assigned["p"] is not None and assigned["p"] == assigned["q"]:
        correct = {"p": False, "q": False}
    distractors_ok = all(next(o for o in last["objects"] if o["id"] == oid) == next(o for o in initial if o["id"] == oid) for oid in ("u", "v"))
    retained = last["objects"] == list(objects.values())
    score = sum(correct.values()) * 50 if distractors_ok and retained else 0
    metrics.update(correct_subjects=sum(correct.values()), subject_correct=correct, frame_assignments=assigned,
                   distractors_preserved=distractors_ok, artifact_retained=retained, saved_artifact=True,
                   artifact_id=last["id"], completion_latency_ms=last["t"] - begin["t"])
    return _result(errors, score, score == 100, metrics, _evidence(_events(scene, "artifact_saved")))


def evaluate(task_id: str, events: list[dict], context: dict) -> dict:
    """Return compact rubric v2 results; never rewrite archived v1 artifacts."""
    if task_id not in DURATIONS:
        return _result(["unsupported_task_id"])
    if task_id == "E2":
        if isinstance(events, list) and any(
            isinstance(e, dict) and isinstance(e.get("data"), dict) and (
                e["data"].get("scene_version") == "E2.meeting-assist.v3"
                or "draft_modules" in e["data"]
                or e.get("kind") == "slide_shown"
            )
            for e in events
        ) or (isinstance(context, dict) and context.get("rubric_version") == "E2.meeting-assist.v3"):
            from core.judge_E2 import evaluate as eval_e2_v3
            return eval_e2_v3(task_id, events, context)
        errors, scene, controller = _base(task_id, events, context)
        if errors:
            return _result(errors)
        return _evaluate_e2(scene, context, errors)
    errors, scene, controller = _base(task_id, events, context)
    if errors:
        return _result(errors)
    if task_id == "F2":
        return _evaluate_f2(scene, context, errors)
    if task_id == "E1":
        return _evaluate_e(scene, context, errors)
    return _evaluate_f(scene, controller, context, errors)
