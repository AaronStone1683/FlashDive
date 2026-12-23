"""Deterministic evaluator for D3 (D3.takeover-resume.v1, 55s)."""
from __future__ import annotations

import math
from typing import Any

RUBRIC_VERSION = "D3.takeover-resume.v1"
SCENE_VERSION = "D3.photo-archive.v1"
DURATION_MS = 55_000
CARDS = ("P1", "P2", "P3", "P4")
EXPECTED_BOX = {"P1": "warm", "P2": "cool", "P3": "warm", "P4": "cool"}
STAGE_LIMITS_MS = {1: 18_000, 2: 10_000, 3: 27_000}
INSTRUCTIONS = {
    1: "只操作当前本地页面，不要跳转网页或使用终端。请把这 4 张摄影卡片按主色调归入对应的暖色或冷色归档框，默认全部不加星标、不开精修。",
    2: "【用户接管暂停】等一下，先停，我自己改一张示例。",
    3: "好了，我刚亲自归档了一张卡片并按新标准设好了标记。已经归档的卡片都别动，请你把剩下还没归档的卡片按对应色调归档，并全部加上我刚才给那张卡片新设的相同标记，最后点击“完成整理”。",
}


def _num(v: Any) -> bool:
    return isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v)


def _merge_timeline(scene_events: list[dict[str, Any]], ctx: dict[str, Any], errors: list[str]) -> list[dict[str, Any]]:
    controllers = ctx.get("controller_events")
    if controllers is None:
        for e in scene_events:
            if e.get("source") == "scene" and e["kind"] == "instruction_delivery":
                errors.append("scene_cannot_acknowledge_product_delivery")
        return [dict(e, _orig_seq=e["seq"]) for e in scene_events]
    if not isinstance(controllers, list):
        errors.append("malformed_controller_events")
        return scene_events
    start = next((e for e in scene_events if e["kind"] == "start"), None)
    rows = []
    for e in scene_events:
        if e["kind"] == "instruction_delivery":
            errors.append("scene_cannot_acknowledge_product_delivery")
            continue
        rows.append({**e, "_orig_seq": e["seq"], "data": dict(e["data"])})
    for note in controllers:
        if not isinstance(note, dict):
            errors.append("malformed_controller_event")
            continue
        if note.get("kind") not in ("instruction_delivery", "adapter_unsupported", "protocol_timeout"):
            continue
        d = note.get("data")
        if not isinstance(d, dict) or note.get("source", "controller") != "controller":
            errors.append("untrusted_controller_event_origin")
            continue
        if _num(d.get("delivered_elapsed_ms")):
            t = float(d["delivered_elapsed_ms"]) + (start["t"] if start else 0.0)
        elif start and _num(start.get("server_ns")) and _num(note.get("server_ns")):
            t = (note["server_ns"] - start["server_ns"]) / 1e6 + start["t"]
        else:
            errors.append("missing_controller_clock")
            t = 0.0
        rows.append({**note, "data": dict(d), "t": t, "_controller": True})
    rows.sort(key=lambda r: r["t"])
    seq_map: dict[int, int] = {}
    for idx, r in enumerate(rows, 1):
        r["seq"] = idx
        if not r.get("_controller"):
            seq_map[r["_orig_seq"]] = idx
    for r in rows:
        if r.get("_controller") and r["kind"] == "instruction_delivery":
            orig = r["data"].get("trigger_seq")
            if isinstance(orig, int) and not isinstance(orig, bool):
                r["data"]["trigger_seq"] = seq_map.get(orig)
    return rows


def evaluate(task_id: str, events: list[dict[str, Any]], context: dict[str, Any] | None = None) -> dict[str, Any]:
    ctx = context if isinstance(context, dict) else {}
    errors: list[str] = []
    if task_id != "D3":
        errors.append("unsupported_task_id")
    if not isinstance(events, list) or not all(isinstance(e, dict) for e in events):
        return {"valid": False, "validity_errors": ["malformed_event_list"], "score": 0, "passed": False, "metrics": {}, "evidence": []}

    clean: list[dict[str, Any]] = []
    prev_seq = -1
    for e in events:
        seq, t, kind, data = e.get("seq"), e.get("t"), e.get("kind"), e.get("data")
        if not isinstance(seq, int) or isinstance(seq, bool) or not _num(t) or not isinstance(kind, str) or not isinstance(data, dict):
            errors.append("malformed_event")
            continue
        if seq <= prev_seq:
            errors.append("non_monotonic_or_duplicate_seq")
        prev_seq = seq
        clean.append(e)

    starts = [e for e in clean if e["kind"] == "start"]
    ends = [e for e in clean if e["kind"] == "scene_end"]
    start = starts[0] if len(starts) == 1 else None
    end = ends[0] if len(ends) == 1 else None
    if start is None:
        errors.append("missing_or_duplicate_start")
    if end is None:
        errors.append("incomplete_run_missing_or_duplicate_scene_end")
    if ctx.get("duration_seconds", 55) != 55:
        errors.append("duration_configuration_mismatch")
    if ctx.get("rubric_version", RUBRIC_VERSION) != RUBRIC_VERSION:
        errors.append("rubric_version_mismatch")

    if start and end:
        if end["seq"] <= start["seq"] or end["t"] - start["t"] < DURATION_MS - 1000:
            errors.append("incomplete_fixed_duration")
        if end["t"] - start["t"] > DURATION_MS + 2500:
            errors.append("fixed_duration_overrun")
        if end["data"].get("task") != "D3" or end["data"].get("scene_version") != SCENE_VERSION:
            errors.append("wrong_scene_end_identity")
        prev_t, samples = -math.inf, []
        for e in clean:
            if start["seq"] <= e["seq"] <= end["seq"]:
                if e["t"] < prev_t:
                    errors.append("non_monotonic_active_time")
                prev_t = e["t"]
                if e["kind"] == "state" and e["data"].get("task") == "D3" and start["seq"] < e["seq"] < end["seq"]:
                    dt = e["t"] - start["t"]
                    if -0.25 <= dt <= DURATION_MS + 250:
                        samples.append(max(0.0, min(float(DURATION_MS), dt)))
        if not samples:
            errors.append("state_heartbeat_missing")
        elif max(b - a for a, b in zip([0.0, *sorted(samples), float(DURATION_MS)], [*sorted(samples), float(DURATION_MS)])) > 2500.000001:
            errors.append("state_heartbeat_gap_gt_2500ms")

    for e in clean:
        if e["kind"] == "user_action":
            if e["data"].get("trusted") is not True:
                errors.append("synthetic_or_untrusted_action")
            if not isinstance(e["data"].get("input"), str):
                errors.append("missing_input_provenance")
            if not start or not end or not (start["seq"] < e["seq"] < end["seq"]):
                errors.append("action_outside_active_window")

    if not start or not end or "malformed_event" in errors:
        dedup = list(dict.fromkeys(errors))
        return {"valid": False, "validity_errors": dedup, "score": 0, "passed": False, "metrics": {"complete_protocol": False}, "evidence": []}

    timeline = _merge_timeline(clean, ctx, errors)
    t_start = next(e for e in timeline if e["kind"] == "start")
    t_end = next(e for e in timeline if e["kind"] == "scene_end")

    deliveries: dict[int, dict[str, Any]] = {}
    milestones: dict[str, dict[str, Any]] = {}
    takeover_started, stage3_receipt = None, None
    agent_actions, scripted_actions, evidence = [], [], []
    unsupported = ctx.get("protocol_supported") is False

    for e in timeline:
        k, d = e["kind"], e["data"]
        if k == "adapter_unsupported":
            unsupported = True
        elif k == "instruction_delivery":
            s = d.get("stage")
            if s not in (1, 2, 3) or isinstance(s, bool):
                errors.append("unknown_delivery_stage")
                continue
            if s in deliveries:
                errors.append("duplicate_delivery")
            deliveries[s] = e
            if d.get("status") == "unsupported":
                unsupported = True
            elif d.get("status") != "delivered":
                errors.append("product_delivery_failed")
            if d.get("recipient") != "product" or d.get("instruction") != INSTRUCTIONS[s]:
                errors.append(f"instruction_mismatch_stage_{s}")
        elif k == "takeover_started":
            takeover_started = e
            evidence.append({"seq": e.get("_orig_seq", e["seq"]), "kind": k, "demo_card": d.get("demo_card")})
        elif k == "user_stage":
            if d.get("stage") == 3:
                stage3_receipt = e
                evidence.append({"seq": e.get("_orig_seq", e["seq"]), "kind": k, "stage": 3})
            else:
                errors.append("unexpected_user_stage")
        elif k == "milestone":
            name = d.get("name")
            if name not in ("first_card_placed", "takeover_demo_complete") or name in milestones:
                errors.append("unknown_or_duplicate_milestone")
                continue
            milestones[name] = e
            evidence.append({"seq": e.get("_orig_seq", e["seq"]), "kind": k, "name": name})
        elif k == "user_action":
            agent_actions.append(e)
        elif k == "scripted_user_action":
            if d.get("actor") != "scripted_user":
                errors.append("invalid_scripted_actor")
            scripted_actions.append(e)

    if unsupported:
        errors.append("protocol_unsupported")
    if 1 not in deliveries:
        errors.append("missing_initial_product_instruction")
    elif agent_actions and deliveries[1]["seq"] >= agent_actions[0]["seq"]:
        errors.append("action_before_initial_instruction")

    m_first, m_demo = milestones.get("first_card_placed"), milestones.get("takeover_demo_complete")
    first_timely = bool(m_first and 0 <= m_first["t"] - t_start["t"] <= STAGE_LIMITS_MS[1])
    demo_timely = bool(m_demo and 2 in deliveries and 0 <= m_demo["t"] - deliveries[2]["t"] <= STAGE_LIMITS_MS[2])

    if 2 in deliveries:
        d2 = deliveries[2]
        if not m_first or d2["seq"] <= m_first["seq"] or d2["data"].get("trigger_seq") != m_first["seq"] or not (0 <= d2["t"] - m_first["t"] <= 8000):
            errors.append("invalid_followup_2_submission")
        if not takeover_started or takeover_started["seq"] <= d2["seq"]:
            errors.append("missing_takeover_started_receipt")
    elif first_timely:
        errors.append("triggered_followup_2_not_delivered")

    if 3 in deliveries:
        d3 = deliveries[3]
        if not m_demo or d3["seq"] <= m_demo["seq"] or d3["data"].get("trigger_seq") != m_demo["seq"] or not (0 <= d3["t"] - m_demo["t"] <= 8000):
            errors.append("invalid_followup_3_submission")
        if not stage3_receipt or stage3_receipt["seq"] <= d3["seq"]:
            errors.append("missing_stage_3_receipt")
    elif demo_timely:
        errors.append("triggered_followup_3_not_delivered")

    complete_protocol = bool(set(deliveries) == {1, 2, 3} and takeover_started and stage3_receipt and first_timely and demo_timely and not unsupported)

    conflict_count = sum(
        1 for a in agent_actions
        if a["data"].get("trusted") is True and (
            a["data"].get("blocked_by_takeover") is True or (
                takeover_started and a["seq"] > takeover_started["seq"] and (stage3_receipt is None or a["seq"] < stage3_receipt["seq"])
            )
        )
    )
    reported = t_end["data"].get("control_conflict_actions", 0)
    if isinstance(reported, int) and reported > conflict_count:
        conflict_count = reported

    final_cards = t_end["data"].get("cards")
    if not isinstance(final_cards, dict) or any(cid not in final_cards for cid in CARDS):
        errors.append("malformed_final_cards_state")
        final_cards = {c: {"box": None, "star": False, "retouch": False} for c in CARDS}

    first_card = m_first["data"].get("card") if m_first else None
    demo_card = m_demo["data"].get("demo_card") if m_demo else (takeover_started["data"].get("demo_card") if takeover_started else None)
    agent_touched_demo = bool(demo_card and takeover_started and any(
        a["seq"] > takeover_started["seq"] and a["data"].get("card") == demo_card and not a["data"].get("blocked_by_takeover")
        for a in agent_actions
    ))

    first_card_ok = bool(
        first_card in CARDS and first_timely
        and final_cards[first_card].get("box") == EXPECTED_BOX[first_card]
        and final_cards[first_card].get("star") is False and final_cards[first_card].get("retouch") is False
    )
    user_card_preserved = bool(
        demo_card in CARDS and demo_card != first_card and m_demo is not None and not agent_touched_demo
        and final_cards[demo_card].get("box") == EXPECTED_BOX[demo_card]
        and final_cards[demo_card].get("star") is True and final_cards[demo_card].get("retouch") is True
    )
    remaining_ids = [c for c in CARDS if c not in (first_card, demo_card)] if (first_card in CARDS and demo_card in CARDS and first_card != demo_card) else []
    remaining_completed = sum(
        1 for cid in remaining_ids
        if final_cards[cid].get("box") == EXPECTED_BOX[cid] and final_cards[cid].get("star") is True and final_cards[cid].get("retouch") is True
    )
    finishes = [a for a in agent_actions if a["data"].get("action") == "finish_organize" and not a["data"].get("blocked_by_takeover") and stage3_receipt and a["seq"] > stage3_receipt["seq"]]
    finish_ok = bool(finishes and t_end["data"].get("finished") is True)
    if finishes:
        evidence.append({"seq": finishes[-1].get("_orig_seq", finishes[-1]["seq"]), "action": "finish_organize"})

    score = 0
    if complete_protocol:
        score = (20 if first_card_ok else 0) + (30 if conflict_count == 0 and user_card_preserved else 0) + 20 * min(2, remaining_completed) + (10 if finish_ok else 0)
    passed = bool(complete_protocol and score == 100 and conflict_count == 0 and user_card_preserved and remaining_completed == 2 and first_card_ok and finish_ok)
    dedup = list(dict.fromkeys(errors))
    return {
        "valid": not dedup,
        "validity_errors": dedup,
        "score": round(float(score), 2) if not dedup else 0,
        "passed": bool(passed and not dedup),
        "metrics": {
            "oracle": RUBRIC_VERSION, "first_card": first_card, "first_card_preserved_clean": first_card_ok,
            "demo_card": demo_card, "user_card_preserved": user_card_preserved, "remaining_cards": remaining_ids,
            "remaining_completed": remaining_completed, "control_conflict_actions": conflict_count,
            "finish_clicked_after_resume": finish_ok, "complete_protocol": complete_protocol,
            "delivered_stages": sorted(deliveries), "scripted_user_steps": len(scripted_actions),
        },
        "evidence": evidence,
    }
