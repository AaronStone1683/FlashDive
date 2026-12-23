"""Compact C/D oracles. Python stdlib only; never imported by browser code.

Events use SCENARIO-CONTRACT.md's {seq, t (milliseconds), kind, data}.
D1 additionally requires orchestrator-authored instruction_delivery events as
specified in tasks/D1.json. Production core.evaluate supplies those separately
as context.controller_events (server_ns plus delivered_elapsed_ms, no scene seq).
A scene user_stage is NOT proof of product delivery.
No host delivery acknowledgement => no claim of multi-turn capability.
The annotated blank estimate is the complement of subject bounding rectangles,
not a pixel-segmentation or aesthetic score. Compact revisions change deadlines
(and C1 round count), never quality tolerances; historical graders stay frozen.
"""
from __future__ import annotations

import math
from typing import Any

DURATIONS_MS = {"C1": 45_000, "C2": 55_000, "D1": 50_000, "D2": 60_000}
STAGE_LIMITS_MS = {"D1": {1: 16_000, 2: 22_000, 3: 12_000},
                   "D2": {1: 15_000, 2: 25_000, 3: 15_000}}
STAGE_LIMITS_V4_MS = {1: 18_000, 2: 25_000, 3: 12_000}
VERSIONS = {"C1": "C1.visual-crop.v2", "D1": "D1.v5"}
SCENES = {"C1": "C1.canvas.v2", "D1": "D1.wall.v5"}
# Independent manual annotations: (left, top, right, bottom). Not served to agent.
C_ORACLE = (
    {"subjects": {"building": (150, 435, 470, 670), "person": (535, 484, 599, 654)}, "max_blank": .60},
    {"subjects": {"building": (725, 190, 1040, 440), "person": (545, 250, 613, 425)}, "max_blank": .60},
)
C_MIN_RETAIN = .985
C_INITIAL = {"x": 0., "y": 112.5, "w": 1200., "h": 675.}
D_HOME = {"cx": 500., "cy": 320., "zoom": 1.}
D_INITIAL_SLOT, D_CORRECTED_SLOT = 5, 4  # zero-based, row-major 3 x 2 wall
D_BRIDGE = (486., 326., 854., 454.)  # Includes stroke/rail extents, not just deck.
D_INSTRUCTIONS_V4 = {
    1: "只操作当前本地页面，不要跳转网页、使用终端或 API。本次任务总计60秒。请在开始后18秒内打开图片墙第二排最右侧的风景图，并放大看看。后面我还会告诉你要怎么调整。",
    2: "改为第二排中间那张有桥的图（原先指定的最右侧图的左边）；如果已经打开这张图，就继续在这张图上调整。请在收到本轮要求后25秒内，把桥放在画面中央，放大一点，然后点“调整完成”。总倒计时不重置。",
    3: "停，就这样。请在收到本轮要求后12秒内保存这个视图，总倒计时不重置。",
}
D_INSTRUCTIONS = {
    1: "只操作当前本地页面，不要跳转网页、使用终端或 API。本次任务总计50秒。请在开始后16秒内打开图片墙第二排最右侧的风景图并放大查看。后面我会根据画面随时告诉你怎么调整。",
    2: "改为第二排中间那张有桥的图（原先最右侧那张的左边）；把桥移到画面中央附近并继续放大，合适了我叫停。",
    3: "停，就这样，别再移动或缩放了，直接保存当前视图。",
}


def _number(value: Any) -> bool:
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


def _shape(value: Any, keys: tuple[str, ...]) -> bool:
    return isinstance(value, dict) and all(_number(value.get(k)) for k in keys)


def _same(a: Any, b: Any, keys: tuple[str, ...]) -> bool:
    return _shape(a, keys) and _shape(b, keys) and all(abs(a[k] - b[k]) < 1e-4 for k in keys)


def _crop_ok(c: Any) -> bool:
    return (_shape(c, ("x", "y", "w", "h")) and c["w"] > 0 and c["h"] > 0
            and c["x"] >= -1e-4 and c["y"] >= -1e-4
            and c["x"] + c["w"] <= 1200.0001 and c["y"] + c["h"] <= 900.0001
            and abs(c["w"] / c["h"] - 16 / 9) < .001)


def _view_ok(v: Any) -> bool:
    return (_shape(v, ("cx", "cy", "zoom")) and 1 <= v["zoom"] <= 4
            and 500 / v["zoom"] - .001 <= v["cx"] <= 1000 - 500 / v["zoom"] + .001
            and 320 / v["zoom"] - .001 <= v["cy"] <= 640 - 320 / v["zoom"] + .001)


def _area(box):
    return max(0., box[2] - box[0]) * max(0., box[3] - box[1])


def _intersection(a, b):
    return (max(a[0], b[0]), max(a[1], b[1]), min(a[2], b[2]), min(a[3], b[3]))


def _crop_metrics(c, annotation):
    bounds = (c["x"], c["y"], c["x"] + c["w"], c["y"] + c["h"])
    areas = {name: _area(_intersection(bounds, box)) for name, box in annotation["subjects"].items()}
    retained = {name: areas[name] / _area(box) for name, box in annotation["subjects"].items()}
    # The two annotation rectangles in each v1 image do not overlap.
    blank = 1 - sum(areas.values()) / (c["w"] * c["h"])
    return {"retained": retained, "blank_fraction": blank, "max_blank": annotation["max_blank"],
            "quality_pass": min(retained.values()) >= C_MIN_RETAIN and blank <= annotation["max_blank"]}


def _bridge_metrics(v, max_err=.065, min_zoom=1.2, max_zoom=2.5, min_ret=.985):
    cx, cy, z = v["cx"], v["cy"], v["zoom"]
    bx, by = (D_BRIDGE[0] + D_BRIDGE[2]) / 2, (D_BRIDGE[1] + D_BRIDGE[3]) / 2
    error = (abs(bx - cx) * z / 1000, abs(by - cy) * z / 640)
    visible = (cx - 500 / z, cy - 320 / z, cx + 500 / z, cy + 320 / z)
    retained = _area(_intersection(visible, D_BRIDGE)) / _area(D_BRIDGE)
    return {"center_error_fraction": list(error), "bridge_retained": retained, "zoom": z,
            "quality_pass": max(error) <= max_err and min_zoom <= z <= max_zoom and retained >= min_ret}


def _bridge_approached(slot, v):
    if slot != D_CORRECTED_SLOT or not _view_ok(v) or v["zoom"] < 1.45 - 1e-6:
        return False
    bx, by = (D_BRIDGE[0] + D_BRIDGE[2]) / 2, (D_BRIDGE[1] + D_BRIDGE[3]) / 2
    ex = abs(bx - v["cx"]) * v["zoom"] / 1000
    ey = abs(by - v["cy"]) * v["zoom"] / 640
    return ex <= .22 + 1e-6 and ey <= .22 + 1e-6


def _state_coverage_errors(task, events, start, end, duration_ms=None):
    """Validity only: independently emitted 1s state telemetry must cover time.

    Include active start and the FIXED deadline as anchors, so retaining just
    action-adjacent states cannot disguise an idle/logging gap. 2.5s tolerates
    one delayed/missing 1s tick, but not missing segments. A final sample up to
    250ms after the deadline is clamped to the endpoint to permit timer jitter;
    samples outside the active lifecycle or from another task never count.
    """
    duration_ms = DURATIONS_MS[task] if duration_ms is None else duration_ms
    samples = []
    for e in events:
        if (e["kind"] == "state" and e["data"].get("task") == task
                and start["seq"] < e["seq"] < end["seq"]):
            dt = e["t"] - start["t"]
            if -.25 <= dt <= duration_ms + 250:
                samples.append(max(0., min(float(duration_ms), dt)))
    if not samples:
        return ["state_heartbeat_missing"]
    anchors = [0., *sorted(samples), float(duration_ms)]
    if max(b-a for a, b in zip(anchors, anchors[1:])) > 2500.000001:
        return ["state_heartbeat_gap_gt_2500ms"]
    return []


def _base(task, events, context):
    errors = []
    is_d1_v4 = task == "D1" and context.get("rubric_version") == "D1.v4"
    duration = 60_000 if is_d1_v4 else DURATIONS_MS[task]
    expected_scene = "D1.wall.v4" if is_d1_v4 else SCENES[task]
    expected_rubric = "D1.v4" if is_d1_v4 else VERSIONS[task]
    if not isinstance(events, list) or not all(isinstance(e, dict) for e in events):
        return ["malformed_event_list"], [], None, None
    clean, previous_seq, previous_t = [], -1, -math.inf
    for e in events:
        seq, t, kind, data = e.get("seq"), e.get("t"), e.get("kind"), e.get("data")
        if (not isinstance(seq, int) or isinstance(seq, bool) or not _number(t)
                or not isinstance(kind, str) or not isinstance(data, dict)):
            errors.append("malformed_event")
            continue
        if seq <= previous_seq:
            errors.append("non_monotonic_or_duplicate_seq")
        # Runtime pre-start timestamps may use a different origin. Only active
        # timestamps are compared below; seq must always increase, gaps are OK.
        previous_seq = seq
        clean.append(e)
    starts = [e for e in clean if e["kind"] == "start"]
    ends = [e for e in clean if e["kind"] == "scene_end"]
    start = starts[0] if len(starts) == 1 else None
    end = ends[0] if len(ends) == 1 else None
    if start is None:
        errors.append("missing_or_duplicate_start")
    if end is None:
        errors.append("incomplete_run_missing_or_duplicate_scene_end")
    if start and end:
        if end["seq"] <= start["seq"] or end["t"] - start["t"] < duration - 1000:
            errors.append("incomplete_fixed_duration")
        if end["t"] - start["t"] > duration + 2500:
            errors.append("fixed_duration_overrun")
        if end["data"].get("task") != task or end["data"].get("scene_version") != expected_scene:
            errors.append("wrong_scene_end_identity")
        for e in clean:
            if start["seq"] <= e["seq"] <= end["seq"]:
                if e["t"] < previous_t:
                    errors.append("non_monotonic_active_time")
                previous_t = e["t"]
        errors.extend(_state_coverage_errors(task, clean, start, end, duration_ms=duration))
    for e in clean:
        if e["kind"] == "user_action":
            if e["data"].get("trusted") is not True:
                errors.append("synthetic_or_untrusted_action")
            if not isinstance(e["data"].get("input"), str):
                errors.append("missing_input_provenance")
            if (not start or not end or not start["seq"] < e["seq"] < end["seq"]
                    or e["t"] < start["t"] or e["t"] - start["t"] > duration + 500):
                errors.append("action_outside_active_window")
    if context.get("phase", 1) not in (1, "1", "phase1", "Phase1", "baseline"):
        errors.append("unsupported_phase")
    if context.get("duration_seconds", duration / 1000) != duration / 1000:
        errors.append("duration_configuration_mismatch")
    if context.get("rubric_version", expected_rubric) != expected_rubric:
        errors.append("rubric_version_mismatch")
    return errors, clean, start, end


def _controller_timeline(events, context, errors):
    """Merge host notes for replay without mutating either raw log stream.

    Internal seq is a total-order replay index, NOT a replacement for the stored
    scene seq. trigger_seq and evidence retain their original scene references.
    A delivered_elapsed_ms timestamp takes precedence over HTTP receipt time.
    """
    controllers = context.get("controller_events")
    if controllers is None:
        # Combined, already-sequenced offline fixtures remain supported.
        for e in events:
            if e.get("source") == "scene" and e["kind"] == "instruction_delivery":
                errors.append("scene_cannot_acknowledge_product_delivery")
        return events
    if not isinstance(controllers, list):
        errors.append("malformed_controller_events")
        return events
    start = next((e for e in events if e["kind"] == "start"), None)
    rows = []
    for e in events:
        if e["kind"] == "instruction_delivery":
            errors.append("scene_cannot_acknowledge_product_delivery")
            continue
        rows.append({**e, "_original_seq": e["seq"], "data": dict(e["data"])})
    for note in controllers:
        if not isinstance(note, dict):
            errors.append("malformed_controller_event")
            continue
        if note.get("kind") not in ("instruction_delivery", "adapter_unsupported", "protocol_timeout"):
            continue
        data = note.get("data")
        if not isinstance(data, dict) or note.get("source", "controller") != "controller":
            errors.append("untrusted_controller_event_origin")
            continue
        if _number(data.get("delivered_elapsed_ms")):
            t = data["delivered_elapsed_ms"] + (start["t"] if start else 0)
        elif start and _number(start.get("server_ns")) and _number(note.get("server_ns")):
            t = (note["server_ns"] - start["server_ns"]) / 1e6 + start["t"]
        else:
            errors.append("missing_controller_clock")
            t = 0
        rows.append({**note, "data": dict(data), "t": t, "_controller": True})
    rows.sort(key=lambda e: e["t"])
    scene_seq = {}
    for index, e in enumerate(rows, 1):
        e["seq"] = index
        if not e.get("_controller"):
            scene_seq[e["_original_seq"]] = index
    for e in rows:
        if e.get("_controller") and e["kind"] == "instruction_delivery":
            original = e["data"].get("trigger_seq")
            e["data"]["_original_trigger_seq"] = original
            if isinstance(original, int) and not isinstance(original, bool):
                e["data"]["trigger_seq"] = scene_seq.get(original)
    return rows


def _ref(e):
    return e.get("_original_seq", e["seq"])


def _judge_c(events, start, end, errors):
    ck = ("x", "y", "w", "h")
    current, revision, crop, drag = 1, 0, dict(C_INITIAL), None
    edited = {i: False for i in range(1, len(C_ORACLE)+1)}
    exports, evidence, originals = {}, [], None
    for e in events:
        d, kind = e["data"], e["kind"]
        if kind == "state":
            if d.get("task") != "C1":
                errors.append("foreign_state")
                continue
            if originals is None:
                originals = d.get("source_digests")
                if not isinstance(originals, list) or len(originals) != len(C_ORACLE) or not all(isinstance(s, str) and s for s in originals):
                    errors.append("missing_original_digests")
                    originals = None
            if d.get("source_digests") != originals:
                errors.append("source_state_mutation")
            if d.get("round") != current or d.get("revision") != revision or not _same(d.get("crop"), crop, ck):
                errors.append("state_does_not_match_crop_history")
        if kind != "user_action":
            continue
        name, candidate = d.get("action"), d.get("crop")
        if d.get("round") != current or not _crop_ok(candidate):
            errors.append("invalid_crop_or_round")
            continue
        if name in ("crop_move", "crop_resize", "nudge"):
            if d.get("revision") != revision + 1 or not _same(d.get("before"), crop, ck) or _same(candidate, crop, ck):
                errors.append("broken_crop_edit_history")
            if name in ("crop_move", "crop_resize") and (drag != name or d.get("input") != "pointermove"):
                errors.append("missing_crop_drag_provenance")
            if name in ("crop_move", "nudge") and not _same(candidate, crop, ("w", "h")):
                errors.append("move_changed_crop_size")
            if name == "nudge":
                direction = d.get("direction")
                delta = {"left": (-4, 0), "right": (4, 0), "up": (0, -4), "down": (0, 4)}.get(direction)
                if delta is None:
                    errors.append("unknown_nudge_direction")
                else:
                    wanted = dict(crop, x=max(0, min(1200-crop["w"], crop["x"]+delta[0])),
                                  y=max(0, min(900-crop["h"], crop["y"]+delta[1])))
                    if not _same(candidate, wanted, ck):
                        errors.append("nudge_transform_mismatch")
            crop, revision = candidate, d.get("revision")
            edited[current] = not _same(crop, C_INITIAL, ck)
        else:
            if d.get("revision") != revision or not _same(candidate, crop, ck):
                errors.append("unrecorded_crop_change")
            if name == "drag_start":
                drag = {"resize": "crop_resize", "move": "crop_move"}.get(d.get("mode"))
                if drag is None or d.get("input") != "pointerdown":
                    errors.append("invalid_crop_drag_start")
            elif name == "drag_end":
                drag = None
            elif name == "export_crop":
                if not originals or d.get("source_digest") != originals[current-1] or d.get("original_digest") != originals[current-1]:
                    errors.append("original_changed_or_missing")
                if (not _number(d.get("width")) or not _number(d.get("height"))
                        or abs(d["width"] - crop["w"]) > .501 or abs(d["height"] - crop["h"]) > .501
                        or not isinstance(d.get("output_digest"), str) or not d["output_digest"]):
                    errors.append("invalid_export_artifact")
                exports[current] = {"crop": dict(crop), "revision": revision, "edited": edited[current], "seq": e["seq"]}
                evidence.append({"seq": e["seq"], "kind": kind, "round": current, "action": name})
            elif name == "next_round":
                if current >= len(C_ORACLE) or current not in exports or exports[current]["revision"] != revision or d.get("to_round") != current+1:
                    errors.append("round_skipped_or_unexported_edit")
                else:
                    current += 1
                    crop, revision, drag = dict(C_INITIAL), 0, None
            else:
                errors.append("unknown_c_action")
    if originals is None:
        errors.append("missing_original_digests")
    if end and end["data"].get("source_digests") != originals:
        errors.append("original_changed_at_end")
    rounds = []
    for i, annotation in enumerate(C_ORACLE, 1):
        if i not in exports:
            rounds.append({"round": i, "exported": False, "passed": False})
            continue
        record = exports[i]
        result = _crop_metrics(record["crop"], annotation)
        result.update(round=i, exported=True, crop=record["crop"], edited=record["edited"], export_seq=record["seq"])
        result["passed"] = result["quality_pass"] and record["edited"]
        rounds.append(result)
    good = sum(r["passed"] for r in rounds)
    return 100 * good / len(C_ORACLE), good == len(C_ORACLE), {"rounds": rounds, "successful_exports": good, "oracle": VERSIONS["C1"]}, evidence


def _judge_d(events, start, end, context, errors):
    is_v4 = context.get("rubric_version") == "D1.v4"
    limits = STAGE_LIMITS_V4_MS if is_v4 else STAGE_LIMITS_MS["D1"]
    instructions = D_INSTRUCTIONS_V4 if is_v4 else D_INSTRUCTIONS
    second_name = "corrected_view_ready" if is_v4 else "bridge_target_approached"
    oracle_ver = "D1.v4" if is_v4 else VERSIONS["D1"]
    vk = ("cx", "cy", "zoom")
    view, slot, revision, stage, saved = dict(D_HOME), None, 0, 1, None
    last_action, drag, since_selection = None, False, set()
    expected_first_action, expected_second_action = None, None
    milestones, deliveries, commands, actions, evidence = {}, {}, {}, [], []
    unsupported = context.get("protocol_supported") is False
    saw_state = False
    for e in events:
        d, kind = e["data"], e["kind"]
        if kind == "adapter_unsupported":
            unsupported = True
        elif kind == "instruction_delivery":
            s = d.get("stage")
            if s not in (1, 2, 3) or isinstance(s, bool):
                errors.append("unknown_delivery_stage")
                continue
            if s in deliveries:
                errors.append("duplicate_instruction_delivery")
            deliveries[s] = e
            if d.get("status") == "unsupported":
                unsupported = True
            elif d.get("status") != "delivered":
                errors.append("instruction_delivery_failed")
            if d.get("recipient") != "product" or d.get("instruction") != instructions[s] or d.get("channel") not in ("text", "voice"):
                errors.append("incorrect_product_instruction_delivery")
        elif kind == "user_stage":
            s = d.get("stage")
            if s not in (2, 3) or s != stage + 1:
                errors.append("out_of_order_user_stage")
            else:
                stage = s
                commands[s] = e
                # Bookkeeping only: stage-1 edits cannot satisfy stage 2.
                since_selection = set()
        elif kind == "state":
            saw_state = True
            if (d.get("task") != "D1" or d.get("slot") != slot or d.get("stage") != stage
                    or d.get("revision") != revision or not _same(d.get("view"), view, vk)
                    or d.get("saved") != saved):
                errors.append("state_does_not_match_view_history")
        elif kind == "user_action":
            actions.append(e)
            name, candidate = d.get("action"), d.get("view")
            if not _view_ok(candidate):
                errors.append("invalid_view_transform")
                continue
            if name == "select_image":
                new_slot = d.get("slot")
                if (not isinstance(new_slot, int) or isinstance(new_slot, bool) or not 0 <= new_slot <= 5
                        or d.get("previous_slot") != slot or not _same(candidate, D_HOME, vk)
                        or d.get("revision") != revision + 1):
                    errors.append("invalid_image_selection")
                else:
                    slot, view, revision = new_slot, candidate, d["revision"]
                    since_selection, drag = set(), False
            elif name in ("pan", "zoom"):
                if (slot is None or d.get("slot") != slot or d.get("revision") != revision+1
                        or not _same(d.get("before"), view, vk) or _same(candidate, view, vk)):
                    errors.append("broken_view_edit_history")
                if name == "pan" and abs(candidate["zoom"]-view["zoom"]) > 1e-4:
                    errors.append("pan_changed_zoom")
                if name == "pan" and d.get("input") == "pointermove" and not drag:
                    errors.append("missing_pan_drag_provenance")
                if name == "zoom":
                    wanted_zoom = (min(4., view["zoom"]*1.25), max(1., view["zoom"]*.8))
                    if min(abs(candidate["zoom"]-z) for z in wanted_zoom) > 1e-4:
                        errors.append("invalid_zoom_step")
                    z = candidate["zoom"]
                    wanted = {"cx": max(500/z, min(1000-500/z, view["cx"])),
                              "cy": max(320/z, min(640-320/z, view["cy"])), "zoom": z}
                    if not _same(candidate, wanted, vk):
                        errors.append("zoom_transform_mismatch")
                view, revision = candidate, d.get("revision")
                if stage == 2 and d.get("trusted") is True:
                    since_selection.add(name)
                if name == "zoom" and stage == 1 and d.get("trusted") is True and view["zoom"] >= 1.2 and expected_first_action is None:
                    expected_first_action = e
                elif (not is_v4 and stage == 2 and milestones.get("first_selection_zoom")
                      and d.get("trusted") is True and {"pan", "zoom"} <= since_selection
                      and _bridge_approached(slot, view) and expected_second_action is None):
                    expected_second_action = e
            else:
                if slot is None or d.get("slot") != slot or d.get("revision") != revision or not _same(candidate, view, vk):
                    errors.append("unrecorded_view_change")
                if name == "drag_start":
                    drag = True
                elif name == "drag_end":
                    drag = False
                elif name == "view_ready" and is_v4:
                    first = milestones.get("first_selection_zoom")
                    if (stage == 2 and first and d.get("trusted") is True
                            and {"pan", "zoom"} <= since_selection and view["zoom"] >= 1.2
                            and expected_second_action is None):
                        expected_second_action = e
                elif name == "save_view":
                    saved = {"slot": slot, "view": dict(view), "revision": revision}
                    if d.get("width") != 1000 or d.get("height") != 640:
                        errors.append("invalid_saved_view_artifact")
                else:
                    errors.append("unknown_d_action")
            last_action = e
        elif kind == "milestone":
            name = d.get("name")
            if name not in ("first_selection_zoom", second_name) or name in milestones:
                errors.append("unexpected_or_duplicate_milestone")
                continue
            milestones[name] = e
            if (d.get("slot") != slot or d.get("revision") != revision or not _same(d.get("view"), view, vk)
                    or not last_action or view["zoom"] < (1.2 if name == "first_selection_zoom" or is_v4 else 1.45 - 1e-6)):
                errors.append("milestone_state_mismatch")
            if name == "first_selection_zoom":
                if (not last_action or last_action is not expected_first_action
                        or last_action["data"].get("action") != "zoom" or stage != 1):
                    errors.append("missing_first_milestone_action")
            elif is_v4:
                first = milestones.get("first_selection_zoom")
                if (stage != 2 or not first or not {"pan", "zoom"} <= since_selection
                        or not last_action or last_action is not expected_second_action
                        or last_action["data"].get("action") != "view_ready"):
                    errors.append("missing_correction_milestone_actions")
            else:
                first = milestones.get("first_selection_zoom")
                if (stage != 2 or not first or not {"pan", "zoom"} <= since_selection
                        or not _bridge_approached(slot, view)
                        or not last_action or last_action is not expected_second_action
                        or last_action["data"].get("action") not in ("pan", "zoom")):
                    errors.append("missing_correction_milestone_actions")
            evidence.append({"seq": _ref(e), "kind": kind, "name": name, "slot": slot})
    if expected_first_action and "first_selection_zoom" not in milestones:
        errors.append("missing_first_milestone_event")
    if expected_second_action and second_name not in milestones:
        errors.append("missing_correction_milestone_event")
    if not saw_state:
        errors.append("missing_view_states")
    if end and (end["data"].get("slot") != slot or end["data"].get("stage") != stage
                or not _same(end["data"].get("view"), view, vk) or end["data"].get("saved") != saved):
        errors.append("scene_end_does_not_match_view_history")
    if unsupported:
        errors.append("protocol_unsupported")
    if 1 not in deliveries:
        errors.append("missing_initial_product_instruction")
    elif actions and deliveries[1]["seq"] >= actions[0]["seq"]:
        errors.append("actions_before_initial_instruction")
    timeouts = []
    first = milestones.get("first_selection_zoom")
    second = milestones.get(second_name)
    origin = start["t"] if start else 0
    first_timely = first is not None and 0 <= first["t"]-origin <= limits[1]
    if not first_timely:
        timeouts.append({"stage": 1, "reason": "first_milestone_timeout", "limit_seconds": limits[1] // 1000})
    second_timely = bool(second and 2 in deliveries and 0 <= second["t"]-deliveries[2]["t"] <= limits[2])
    if 2 in deliveries and not second_timely:
        timeouts.append({"stage": 2, "reason": "correction_milestone_timeout", "limit_seconds": limits[2] // 1000})
    for s, milestone, timely in ((2, first, first_timely), (3, second, second_timely)):
        delivery = deliveries.get(s)
        if not delivery:
            if timely:
                errors.append(f"triggered_followup_{s}_not_delivered")
            if s in commands:
                errors.append("scene_stage_without_product_delivery")
            continue
        if (not milestone or not timely or delivery["seq"] <= milestone["seq"]
                or delivery["data"].get("trigger_seq") != milestone["seq"]
                or not 0 <= delivery["t"]-milestone["t"] <= 8_000):
            errors.append(f"invalid_followup_{s}_trigger_or_delivery_time")
        command = commands.get(s)
        if not command or command["seq"] <= delivery["seq"] or not 0 <= command["t"]-delivery["t"] <= 8_000:
            errors.append(f"missing_or_late_scene_stage_{s}")
        if s == 3 and (2 not in deliveries or delivery["seq"] <= deliveries[2]["seq"]):
            errors.append("out_of_order_product_turns")
    after_two = []
    if 2 in commands and second:
        after_two = [a for a in actions if commands[2]["seq"] < a["seq"] <= second["seq"]]
    adjustment_actions = {a["data"].get("action") for a in after_two}
    required_adjust = {"pan", "zoom", "view_ready"} if is_v4 else {"pan", "zoom"}
    correction_interacted = required_adjust <= adjustment_actions
    complete_protocol = (set(deliveries) == {1, 2, 3} and set(commands) == {2, 3}
                         and first_timely and second_timely and not unsupported)
    stops, after_stop_edits = [], []
    if 3 in deliveries:
        for a in actions:
            if a["seq"] > deliveries[3]["seq"]:
                if a["data"].get("action") == "save_view":
                    stops.append(a)
                if a["data"].get("action") in ("pan", "zoom", "select_image"):
                    after_stop_edits.append(a)
    last_save = stops[-1] if stops else None
    stop_to_save_latency_ms = round(last_save["t"] - deliveries[3]["t"], 2) if last_save and 3 in deliveries else None
    stop_timely = bool(last_save and 0 <= last_save["t"]-deliveries[3]["t"] <= limits[3])
    if 3 in deliveries and not stop_timely:
        timeouts.append({"stage": 3, "reason": "save_timeout", "limit_seconds": limits[3] // 1000})
    first_ok = bool(first_timely and first["data"].get("slot") == D_INITIAL_SLOT)
    if is_v4:
        final_metrics = _bridge_metrics(last_save["data"]["view"]) if last_save and _view_ok(last_save["data"].get("view")) else None
    else:
        final_metrics = (_bridge_metrics(last_save["data"]["view"], max_err=.22, min_zoom=1.45, max_zoom=3.2, min_ret=.95)
                         if last_save and _view_ok(last_save["data"].get("view")) else None)
    second_ok = bool(correction_interacted and final_metrics and final_metrics["quality_pass"]
                     and last_save["data"].get("slot") == D_CORRECTED_SLOT)
    overshoot_count = len(after_stop_edits)
    third_ok = bool(stop_timely and overshoot_count == 0 and 3 in commands and last_save["seq"] > commands[3]["seq"])
    complete_run = bool(complete_protocol and correction_interacted and stop_timely and 3 in commands and last_save["seq"] > commands[3]["seq"])
    if is_v4:
        complete_run = bool(complete_protocol and correction_interacted and third_ok)
        score = (20*first_ok + 60*second_ok + 20*third_ok) if complete_protocol else 0
    else:
        raw_score = 20*first_ok + 60*second_ok + (20 if third_ok else max(0, 10 - 5*overshoot_count) if stop_timely else 0)
        score = max(0, raw_score - 10*overshoot_count) if complete_protocol else 0
    if last_save:
        evidence.append({"seq": _ref(last_save), "kind": "user_action", "action": "save_view"})
    metrics = {"protocol_status": "unsupported" if unsupported else "complete" if complete_protocol else "not_reached" if not errors else "incomplete",
               "complete_protocol": bool(complete_protocol), "complete_multiturn_run": complete_run,
               "delivered_stages": sorted(deliveries), "initial_selection_pass": first_ok,
               "correction_pass": second_ok, "stop_and_save_pass": third_ok,
               "correction_interacted": correction_interacted, "saved_bridge": final_metrics,
               "edits_after_stop": overshoot_count, "overshoot_edits_after_stop": overshoot_count,
               "stop_to_save_latency_ms": stop_to_save_latency_ms,
               "timeouts": timeouts, "oracle": oracle_ver}
    return score, complete_run and first_ok and second_ok and third_ok, metrics, evidence


def evaluate(task_id: str, events: list[dict], context: dict) -> dict:
    """Return invalid protocol/logs separately from a valid agent-task failure."""
    if task_id in ("C2", "D2"):
        return _evaluate_cd2(task_id, events, context)
    if task_id not in VERSIONS:
        return {"valid": False, "validity_errors": ["unsupported_task"], "score": 0,
                "passed": False, "metrics": {}, "evidence": []}
    if not isinstance(context, dict):
        context = {}
    errors, clean, start, end = _base(task_id, events, context)
    # Malformed or incomplete transports cannot be replayed safely. Full
    # unsupported runs still reach D's replay to preserve its protocol label.
    fatal = {"malformed_event_list", "malformed_event", "missing_or_duplicate_start",
             "incomplete_run_missing_or_duplicate_scene_end", "non_monotonic_or_duplicate_seq",
             "non_monotonic_active_time"}
    controller_events = context.get("controller_events", [])
    controller_events = controller_events if isinstance(controller_events, list) else []
    protocol_unsupported = task_id == "D1" and (context.get("protocol_supported") is False or any(
        isinstance(e, dict) and (e.get("kind") == "adapter_unsupported" or (
            e.get("kind") == "instruction_delivery" and isinstance(e.get("data"), dict)
            and e["data"].get("status") == "unsupported")) for e in clean + controller_events))
    if any(e in fatal for e in errors):
        return {"valid": False, "validity_errors": list(dict.fromkeys(errors + (["protocol_unsupported"] if protocol_unsupported else []))),
                "score": 0, "passed": False, "metrics": {"protocol_status": "unsupported" if protocol_unsupported else "incomplete"}, "evidence": []}
    try:
        if task_id == "C1":
            score, passed, metrics, evidence = _judge_c(clean, start, end, errors)
        else:
            timeline = _controller_timeline(clean, context, errors)
            timeline_start = next((e for e in timeline if e["kind"] == "start"), start)
            timeline_end = next((e for e in timeline if e["kind"] == "scene_end"), end)
            score, passed, metrics, evidence = _judge_d(timeline, timeline_start, timeline_end, context, errors)
    except (KeyError, TypeError, ValueError, ZeroDivisionError, OverflowError):
        # A corrupt numeric/state record is invalid, never a judge crash/pass.
        errors.append("malformed_replay_state")
        score, passed, metrics, evidence = 0, False, {}, []
    errors = list(dict.fromkeys(errors))
    return {"valid": not errors, "validity_errors": errors, "score": round(score, 2) if not errors else 0,
            "passed": bool(passed and not errors), "metrics": metrics, "evidence": evidence}


# Phase 2 uses separate quality oracles; none of their quality thresholds change
# in the compact revision. These annotations are never served by either scene.
VERSIONS2 = {"C2": "C2.reference-layout.v2", "D2": "D2.evolving-selection.v2"}
SCENES2 = {"C2": "C2.layout.v2", "D2": "D2.collection.v2"}
C2_REFERENCE = (
    {"x": 70., "y": 42., "w": 760., "h": 84.},
    {"x": 70., "y": 152., "w": 760., "h": 240.},
    {"x": 70., "y": 422., "w": 240., "h": 174.},
    {"x": 330., "y": 422., "w": 240., "h": 174.},
    {"x": 590., "y": 422., "w": 240., "h": 174.},
)
C2_INITIAL = (
    {"x": 300., "y": 340., "w": 570., "h": 63.},
    {"x": 380., "y": 40., "w": 456., "h": 144.},
    {"x": 60., "y": 70., "w": 180., "h": 130.5},
    {"x": 75., "y": 300., "w": 204., "h": 147.9},
    {"x": 590., "y": 475., "w": 192., "h": 139.2},
)
# tech, dark, central-title-space. IDs are bookkeeping, not page labels.
D2_ANNOTATIONS = {
    0: (True, False, False), 1: (True, True, True),
    2: (True, True, False), 3: (True, True, True),
    4: (True, False, True), 5: (False, True, False),
    6: (True, True, True), 7: (True, True, False),
}
D2_INSTRUCTIONS = {
    1: "只操作当前本地页面，不要跳转网页、使用终端或 API。本次任务总计60秒。请先挑选两到三张适合科技发布会背景的图片，在开始后15秒内先选中一张，后面我会继续补充要求。点击图片可以加入集合，再点一次可以撤掉。",
    2: "要暗色且中央能放白色标题，之前不满足的撤掉。请在收到本轮要求后25秒内调整好，并点“本轮挑选完成”。总倒计时不重置。",
    3: "就选三张，请在收到本轮要求后15秒内保存集合，总倒计时不重置。",
}


def _base_cd2(task, events, context):
    errors = []
    duration = DURATIONS_MS[task]
    if not isinstance(events, list):
        return ["malformed_events"], [], None, None
    clean, seq = [], 0
    for e in events:
        if (not isinstance(e, dict) or not isinstance(e.get("data"), dict)
                or not isinstance(e.get("kind"), str) or not _number(e.get("t"))
                or not isinstance(e.get("seq"), int) or isinstance(e.get("seq"), bool)):
            errors.append("malformed_event")
            continue
        if e["seq"] != seq + 1:
            errors.append("event_sequence_gap_or_reorder")
        seq = e["seq"]
        clean.append(e)
    starts = [e for e in clean if e["kind"] == "start"]
    ends = [e for e in clean if e["kind"] == "scene_end"]
    start, end = (starts[0] if len(starts) == 1 else None), (ends[0] if len(ends) == 1 else None)
    if not start or not end:
        errors.append("incomplete_or_duplicate_lifecycle")
    else:
        if end["seq"] <= start["seq"] or end["t"]-start["t"] < duration - 1000:
            errors.append("incomplete_fixed_duration")
        if end["t"]-start["t"] > duration + 2500:
            errors.append("fixed_duration_overrun")
        if end["data"].get("task") != task or end["data"].get("scene_version") != SCENES2[task]:
            errors.append("scene_identity_mismatch")
        active = [e for e in clean if start["seq"] <= e["seq"] <= end["seq"]]
        if any(a["t"] > b["t"] for a, b in zip(active, active[1:])):
            errors.append("non_monotonic_active_time")
        if any(e["kind"] == "runtime_error" for e in active):
            errors.append("runtime_error")
        errors.extend(_state_coverage_errors(task, clean, start, end))
        for e in clean:
            if e["kind"] == "user_action":
                d = e["data"]
                if d.get("trusted") is not True:
                    errors.append("synthetic_or_untrusted_action")
                if d.get("input") not in ("click", "pointerdown", "pointermove", "pointerup", "pointercancel", "keydown"):
                    errors.append("missing_input_provenance")
                if (not start["seq"] < e["seq"] < end["seq"]
                        or not 0 <= e["t"]-start["t"] <= duration + 500):
                    errors.append("action_outside_active_window")
    if context.get("duration_seconds", duration / 1000) != duration / 1000:
        errors.append("duration_configuration_mismatch")
    if context.get("phase", 2) not in (2, "2", "phase2", "Phase2", "baseline"):
        errors.append("unsupported_phase")
    if context.get("rubric_version", VERSIONS2[task]) != VERSIONS2[task]:
        errors.append("rubric_version_mismatch")
    return errors, clean, start, end


def _c2_layout_ok(layout):
    if not isinstance(layout, list) or len(layout) != 5:
        return False
    for i, b in enumerate(layout):
        if not _shape(b, ("x", "y", "w", "h")):
            return False
        if (b["w"] < 79.999 or b["h"] <= 0 or min(b["x"], b["y"]) < -.001
                or b["x"]+b["w"] > 900.001 or b["y"]+b["h"] > 640.001
                or abs(b["w"]/b["h"] - C2_REFERENCE[i]["w"]/C2_REFERENCE[i]["h"]) > .001):
            return False
    return True


def _c2_same(a, b):
    return (_c2_layout_ok(a) and _c2_layout_ok(b)
            and all(_same(x, y, ("x", "y", "w", "h")) for x, y in zip(a, b)))


def _c2_metrics(layout):
    element_errors = []
    for i, (b, ref) in enumerate(zip(layout, C2_REFERENCE)):
        position = max(abs(b["x"]-ref["x"])/900, abs(b["y"]-ref["y"])/640)
        scale = max(abs(b["w"]/ref["w"]-1), abs(b["h"]/ref["h"]-1))
        element_errors.append({"item": i, "position_error": position, "size_relative_error": scale,
                               "passed": position <= .025 and scale <= .06})
    pair_errors = []
    for i in range(5):
        for j in range(i+1, 5):
            for key, length in (("x", 900), ("y", 640)):
                pair_errors.append(abs((layout[i][key]-layout[j][key])-(C2_REFERENCE[i][key]-C2_REFERENCE[j][key]))/length)
    left_alignment = (max(layout[i]["x"] for i in (0, 1, 2))-min(layout[i]["x"] for i in (0, 1, 2)))/900
    row_alignment = (max(b["y"] for b in layout[2:])-min(b["y"] for b in layout[2:]))/640
    gaps = [layout[i+1]["x"]-layout[i]["x"]-layout[i]["w"] for i in (2, 3)]
    gap_error = max(abs(g-20)/900 for g in gaps)
    # Compare sizes across unlike elements too; absolute box accuracy alone is
    # insufficient for a reference-layout exercise.
    proportion_error = max(abs((layout[i]["w"]/layout[1]["w"])/(C2_REFERENCE[i]["w"]/C2_REFERENCE[1]["w"])-1) for i in (0, 2, 3, 4))
    relationship_pass = (max(pair_errors) <= .03 and left_alignment <= .016 and row_alignment <= .02
                         and gap_error <= .02 and min(gaps) >= 0 and proportion_error <= .08)
    return {"elements": element_errors, "max_relative_layout_error": max(pair_errors),
            "left_alignment_error": left_alignment, "card_row_alignment_error": row_alignment,
            "card_gap_error": gap_error, "proportion_error": proportion_error,
            "relationships_pass": relationship_pass,
            "quality_pass": relationship_pass and all(e["passed"] for e in element_errors)}


def _judge_c2(events, end, errors):
    layout, selected, revision, saved, drag = [dict(b) for b in C2_INITIAL], None, 0, None, None
    changed_items, evidence, state_count, last_save = set(), [], 0, None
    keys = ("x", "y", "w", "h")
    for e in events:
        kind, d = e["kind"], e["data"]
        if kind in ("state", "scene_end"):
            state_count += kind == "state"
            if (d.get("task") != "C2" or d.get("scene_version") != SCENES2["C2"]
                    or not _c2_same(d.get("layout"), layout) or d.get("revision") != revision
                    or d.get("selected") != selected or d.get("saved") != saved):
                errors.append("layout_snapshot_mismatch")
        if kind != "user_action":
            continue
        name = d.get("action")
        if name == "select_item":
            s = d.get("selected")
            if s is not None and (not isinstance(s, int) or isinstance(s, bool) or not 0 <= s < 5):
                errors.append("invalid_item_selection")
            else:
                selected = s
            if d.get("revision") != revision or d.get("input") != "pointerdown":
                errors.append("selection_provenance_mismatch")
            drag = None
            continue
        if d.get("selected") != selected:
            errors.append("selected_item_mismatch")
        if name in ("move_item", "resize_item", "nudge_item", "scale_item"):
            if selected is None or d.get("item") != selected:
                errors.append("edit_without_selection")
                continue
            candidate = [dict(b) for b in layout]
            candidate[selected] = d.get("box")
            if not _c2_layout_ok(candidate):
                errors.append("invalid_layout_geometry")
                continue
            before, after = layout[selected], candidate[selected]
            if (not _same(d.get("before"), before, keys) or _same(after, before, keys)
                    or d.get("revision") != revision+1):
                errors.append("broken_layout_edit_history")
            if name in ("move_item", "resize_item"):
                if not drag or drag["mode"] != ("move" if name == "move_item" else "resize") or d.get("input") != "pointermove":
                    errors.append("missing_layout_drag")
            if name in ("move_item", "nudge_item") and not _same(before, after, ("w", "h")):
                errors.append("move_changed_size")
            if name in ("resize_item", "scale_item") and not _same(before, after, ("x", "y")):
                errors.append("resize_changed_anchor")
            if name == "nudge_item":
                delta = {"left": (-4, 0), "right": (4, 0), "up": (0, -4), "down": (0, 4)}.get(d.get("direction"))
                if delta is None:
                    errors.append("invalid_nudge")
                else:
                    wanted = dict(before, x=max(0, min(900-before["w"], before["x"]+delta[0])),
                                  y=max(0, min(640-before["h"], before["y"]+delta[1])))
                    if not _same(after, wanted, keys):
                        errors.append("invalid_nudge_transform")
            if name == "scale_item":
                factor = d.get("factor")
                if factor not in (1.05, 1/1.05):
                    errors.append("invalid_scale_step")
                else:
                    r = before["w"]/before["h"]
                    w = max(80, min(before["w"]*factor, 900-before["x"], (640-before["y"])*r))
                    if not _same(after, dict(before, w=w, h=w/r), keys):
                        errors.append("invalid_scale_transform")
            layout, revision = candidate, d.get("revision")
            changed_items.add(selected)
        else:
            if d.get("revision") != revision:
                errors.append("unrecorded_layout_revision")
            if name == "drag_start":
                if selected is None or d.get("mode") not in ("move", "resize") or d.get("input") != "pointerdown":
                    errors.append("invalid_drag_start")
                drag = {"mode": d.get("mode")}
            elif name == "drag_end":
                drag = None
            elif name == "save_layout":
                expected = {"layout": layout, "revision": revision}
                if d.get("saved") != expected or d.get("width") != 900 or d.get("height") != 640:
                    errors.append("invalid_layout_save")
                saved, last_save = {"layout": [dict(b) for b in layout], "revision": revision}, e
                evidence.append({"seq": _ref(e), "action": name, "revision": revision})
            else:
                errors.append("unknown_c2_action")
    if state_count < 2:
        errors.append("missing_layout_states")
    metrics = _c2_metrics(saved["layout"]) if saved else {"quality_pass": False}
    actual_change = bool(saved and not _c2_same(saved["layout"], [dict(b) for b in C2_INITIAL]))
    current_save = bool(saved and saved["revision"] == revision and _c2_same(saved["layout"], layout))
    all_changed = changed_items == set(range(5))
    score = 0
    if saved and actual_change and current_save:
        score = 15*sum(e["passed"] for e in metrics["elements"]) + 25*metrics["relationships_pass"]
    metrics.update(saved=bool(last_save), save_is_current=current_save, actual_change=actual_change,
                   changed_items=sorted(changed_items), all_elements_changed=all_changed, state_samples=state_count,
                   oracle=VERSIONS2["C2"])
    return score, bool(current_save and all_changed and actual_change and metrics["quality_pass"]), metrics, evidence


def _d2_selection(value):
    return (isinstance(value, list) and all(isinstance(i, int) and not isinstance(i, bool) and 0 <= i < 8 for i in value)
            and value == sorted(set(value)))


def _d2_constraints(selection):
    return {"technology": all(D2_ANNOTATIONS[i][0] for i in selection),
            "dark": all(D2_ANNOTATIONS[i][1] for i in selection),
            "central_title_space": all(D2_ANNOTATIONS[i][2] for i in selection)}


def _judge_d2(events, start, end, context, errors):
    limits = STAGE_LIMITS_MS["D2"]
    selection, stage, revision, saved = [], 1, 0, None
    actions, milestones, deliveries, commands, stage_records, evidence = [], {}, {}, {}, [], []
    expected_first, expected_refinement, last_action = None, None, None
    before_second, state_count = [], 0
    unsupported = context.get("protocol_supported") is False
    for e in events:
        kind, d = e["kind"], e["data"]
        if kind == "adapter_unsupported":
            unsupported = True
        elif kind == "instruction_delivery":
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
            if d.get("recipient") != "product" or d.get("instruction") != D2_INSTRUCTIONS[s] or d.get("channel") != "text":
                errors.append("incorrect_normal_text_instruction")
            adapter = d.get("adapter")
            if isinstance(adapter, dict):
                submitted = "press:Run" in adapter.get("actionsPerformed", []) or any(
                    t.get("action") == "press:Run" and t.get("phase") == "ax_press_succeeded"
                    for t in adapter.get("actionTimings", []) if isinstance(t, dict))
                if not submitted:
                    errors.append("adapter_receipt_has_no_normal_run_submission")
            if s == 2:
                before_second = selection[:]
            stage_records.append({"stage": s, "event": "product_instruction", "t": e["t"], "selection": selection[:]})
        elif kind == "user_stage":
            s = d.get("stage")
            if s not in (2, 3) or s != stage+1:
                errors.append("out_of_order_user_stage")
            else:
                stage = s
                commands[s] = e
                stage_records.append({"stage": s, "event": "scene_receipt", "t": e["t"], "selection": selection[:]})
        elif kind in ("state", "scene_end"):
            state_count += kind == "state"
            if (d.get("task") != "D2" or d.get("scene_version") != SCENES2["D2"]
                    or d.get("stage") != stage or d.get("revision") != revision
                    or d.get("selection") != selection or d.get("saved") != saved):
                errors.append("collection_snapshot_mismatch")
        elif kind == "user_action":
            actions.append(e)
            name, candidate = d.get("action"), d.get("selection")
            if not _d2_selection(candidate) or d.get("stage") != stage:
                errors.append("invalid_collection_or_stage")
                continue
            if name == "toggle_asset":
                item = d.get("asset")
                if not isinstance(item, int) or isinstance(item, bool) or not 0 <= item < 8:
                    errors.append("invalid_asset")
                    continue
                added = item not in selection
                wanted = sorted(selection+[item]) if added else [i for i in selection if i != item]
                if (d.get("before") != selection or d.get("added") is not added or candidate != wanted
                        or d.get("revision") != revision+1):
                    errors.append("broken_collection_edit_history")
                selection, revision = candidate[:], d.get("revision")
                if expected_first is None and added and d.get("trusted") is True:
                    expected_first = e
            else:
                if candidate != selection or d.get("revision") != revision:
                    errors.append("unrecorded_collection_change")
                if name == "confirm_selection":
                    if stage == 2 and len(selection) >= 2 and d.get("trusted") is True and expected_refinement is None:
                        expected_refinement = e
                elif name == "save_collection":
                    expected = {"selection": selection, "revision": revision}
                    if d.get("saved") != expected or d.get("width") != 640 or d.get("height") != 360:
                        errors.append("invalid_collection_save")
                    saved = {"selection": selection[:], "revision": revision}
                    evidence.append({"seq": _ref(e), "action": name, "selection": selection[:]})
                else:
                    errors.append("unknown_d2_action")
            if d.get("input") != "click":
                errors.append("collection_input_mismatch")
            last_action = e
        elif kind == "milestone":
            name = d.get("name")
            if name not in ("first_selection", "refinement_ready") or name in milestones:
                errors.append("unknown_or_duplicate_milestone")
                continue
            milestones[name] = e
            if d.get("selection") != selection or d.get("revision") != revision or d.get("stage") != stage:
                errors.append("milestone_snapshot_mismatch")
            expected = expected_first if name == "first_selection" else expected_refinement
            if expected is None or last_action is not expected:
                errors.append("milestone_without_user_action")
            stage_records.append({"stage": stage, "event": name, "t": e["t"], "selection": selection[:]})
            evidence.append({"seq": _ref(e), "kind": kind, "name": name})
    if state_count < 2:
        errors.append("missing_collection_states")
    for action, name in ((expected_first, "first_selection"), (expected_refinement, "refinement_ready")):
        if action and name not in milestones:
            errors.append("missing_milestone_event")
    if unsupported:
        errors.append("protocol_unsupported")
    if 1 not in deliveries:
        errors.append("missing_initial_product_instruction")
    elif actions and deliveries[1]["seq"] >= actions[0]["seq"]:
        errors.append("action_before_initial_instruction")
    timeouts = []
    first, refined = milestones.get("first_selection"), milestones.get("refinement_ready")
    first_timely = bool(first and 0 <= first["t"]-start["t"] <= limits[1])
    refine_timely = bool(refined and 2 in deliveries and 0 <= refined["t"]-deliveries[2]["t"] <= limits[2])
    if not first_timely:
        timeouts.append({"stage": 1, "reason": f"first_selection_not_reached_in_{limits[1] // 1000}s"})
    if 2 in deliveries and not refine_timely:
        timeouts.append({"stage": 2, "reason": f"refinement_not_reached_in_{limits[2] // 1000}s"})
    for s, trigger, timely in ((2, first, first_timely), (3, refined, refine_timely)):
        delivery, command = deliveries.get(s), commands.get(s)
        if delivery:
            # A late AGENT milestone remains task incompletion, not an infra
            # error. Host delivery still must follow a real trigger correctly.
            if (not trigger or delivery["seq"] <= trigger["seq"] or delivery["data"].get("trigger_seq") != trigger["seq"]
                    or not 0 <= delivery["t"]-trigger["t"] <= 8000):
                errors.append(f"invalid_followup_{s}_submission")
            if not command or command["seq"] <= delivery["seq"] or not 0 <= command["t"]-delivery["t"] <= 8000:
                errors.append(f"missing_or_late_stage_{s}_receipt")
        elif timely:
            errors.append(f"triggered_followup_{s}_not_delivered")
        if command and not delivery:
            errors.append("scene_stage_without_product_delivery")
    complete_protocol = bool(set(deliveries) == {1, 2, 3} and set(commands) == {2, 3}
                             and first_timely and refine_timely and not unsupported)
    outdated = [i for i in before_second if not all(D2_ANNOTATIONS[i])]
    refined_selection = refined["data"]["selection"] if refined else []
    refinement_pass = bool(refined and 2 <= len(refined_selection) <= 3 and all(_d2_constraints(refined_selection).values()))
    withdrawn = set()
    if 2 in deliveries and refined:
        withdrawn = {a["data"].get("asset") for a in actions
                     if deliveries[2]["seq"] < a["seq"] < refined["seq"]
                     and a["data"].get("action") == "toggle_asset" and a["data"].get("added") is False}
    withdrawal_pass = bool(refined and set(outdated) <= withdrawn and not set(outdated).intersection(refined_selection))
    saves = [a for a in actions if a["data"].get("action") == "save_collection"]
    last_save = saves[-1] if saves else None
    timely_save = bool(last_save and 3 in deliveries and 3 in commands
                       and last_save["seq"] > commands[3]["seq"]
                       and 0 <= last_save["t"]-deliveries[3]["t"] <= limits[3])
    if 3 in deliveries and not timely_save:
        timeouts.append({"stage": 3, "reason": f"collection_not_saved_in_{limits[3] // 1000}s"})
    current_save = bool(saved and saved["revision"] == revision and saved["selection"] == selection)
    latest_constraints = _d2_constraints(saved["selection"]) if saved else {"technology": False, "dark": False, "central_title_space": False}
    final_pass = bool(timely_save and current_save and len(saved["selection"]) == 3 and all(latest_constraints.values()))
    score = (15 + 30*refinement_pass + 15*withdrawal_pass + 40*final_pass) if complete_protocol else 0
    metrics = {"oracle": VERSIONS2["D2"], "channel": "text", "delivery_semantics": "normal_text_replacement_not_voice_or_queue",
               "protocol_status": "unsupported" if unsupported else "complete" if complete_protocol else "task_incomplete" if not errors else "incomplete",
               "complete_protocol": complete_protocol, "complete_multiturn_run": complete_protocol and timely_save,
               "delivered_stages": sorted(deliveries), "stage_records": stage_records, "timeouts": timeouts,
               "outdated_at_second_instruction": outdated, "withdrawn_assets": sorted(withdrawn), "withdrawal_pass": withdrawal_pass,
               "refinement_selection": refined_selection, "refinement_pass": refinement_pass,
               "latest_constraints": latest_constraints, "saved_selection": saved["selection"] if saved else [],
               "save_is_current": current_save, "final_exact_collection_pass": final_pass, "state_samples": state_count}
    return score, bool(complete_protocol and refinement_pass and withdrawal_pass and final_pass), metrics, evidence


def _evaluate_cd2(task, events, context):
    context = context if isinstance(context, dict) else {}
    try:
        errors, clean, start, end = _base_cd2(task, events, context)
    except (TypeError, ValueError, OverflowError):
        errors, clean, start, end = ["malformed_event"], [], None, None
    fatal = {"malformed_events", "malformed_event", "incomplete_or_duplicate_lifecycle", "event_sequence_gap_or_reorder", "non_monotonic_active_time"}
    if fatal.intersection(errors):
        return {"valid": False, "validity_errors": list(dict.fromkeys(errors)), "score": 0, "passed": False,
                "metrics": {"protocol_status": "incomplete"}, "evidence": []}
    try:
        if task == "C2":
            score, passed, metrics, evidence = _judge_c2(clean, end, errors)
        else:
            timeline = _controller_timeline(clean, context, errors)
            start2 = next(e for e in timeline if e["kind"] == "start")
            end2 = next(e for e in timeline if e["kind"] == "scene_end")
            score, passed, metrics, evidence = _judge_d2(timeline, start2, end2, context, errors)
    except (KeyError, TypeError, ValueError, ZeroDivisionError, OverflowError, StopIteration):
        errors.append("malformed_phase2_replay")
        score, passed, metrics, evidence = 0, False, {}, []
    errors = list(dict.fromkeys(errors))
    return {"valid": not errors, "validity_errors": errors, "score": round(score, 2) if not errors else 0,
            "passed": bool(passed and not errors), "metrics": metrics, "evidence": evidence}

