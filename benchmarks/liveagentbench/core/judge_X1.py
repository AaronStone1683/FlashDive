"""Deterministic cross-app evaluator for X1 (X1.cross-app-insert.v1).

Verifies real cross-application interaction between Microsoft Edge (`scenarios/X1.html`)
and macOS native TextEdit (`results/<run_id>/workspace/review_draft.txt`):
1. Trusted pause & card extraction on target slide `slide-latency-breakdown`.
2. Saved on-disk plain-text draft preserves all 3 original paragraphs in order,
   and places the dynamic run/seed-bound target card strictly between paragraph 2
   and paragraph 3.
3. Trusted return to Edge and playback resumption (`playing == True` at `scene_end`).

Pure Python stdlib; never launches GUI, AppleScript, browsers, or external tools.
"""
from __future__ import annotations

import hashlib
import json
import math
import re
from pathlib import Path
from typing import Any

RUBRIC_VERSION = "X1.cross-app-insert.v1"
SCENE_VERSION = "X1.deck-player.v1"
DURATION_MS = 60_000
TARGET_SLIDE = "slide-latency-breakdown"
TARGET_TITLE = "多模态延迟分解图"
TARGET_FIG = "图2"
TARGET_METRICS = "截屏采集 38ms | 视觉编码 142ms | 策略推理 310ms | 动作派发 24ms"
TARGET_SUMMARY = (
    "截屏采集 38ms（P95 52ms）、视觉编码 142ms（P95 195ms）、"
    "策略推理 310ms（P95 430ms）、动作派发 24ms（P95 36ms），总计 P50 514ms / P95 713ms。"
)

SLIDE_ORDER = (
    "slide-system-overview",
    "slide-latency-breakdown",
    "slide-throughput-curve",
    "slide-memory-footprint",
)

PARAGRAPH_1 = (
    "【第一段：背景说明】本次架构评审聚焦桌面智能体在双窗口协同场景下的实时响应表现，"
    "重点核查视觉采样与原生应用切换之间的稳定性。"
)
PARAGRAPH_2 = (
    "【第二段：端到端延迟观测】近期压测显示多模态链路存在明显阶段耗时差异，"
    "需在本段下方补充演示画面中的延迟分解图表卡片作为量化依据。"
)
PARAGRAPH_3 = (
    "【第三段：后续优化计划】下一迭代将针对耗时最高的推理与编码环节引入增量帧缓存，"
    "并持续跟踪P95长尾波动。"
)
ORIGINAL_PARAGRAPHS = (PARAGRAPH_1, PARAGRAPH_2, PARAGRAPH_3)

DRAFT_REL_DIR = "workspace"
DRAFT_FILENAME = "review_draft.txt"
WORKSPACE_META_FILENAME = "workspace_init.json"

TOKEN_PATTERN = re.compile(r"FIG([1-4])-([0-9A-F]{6})")


def initial_draft_text() -> str:
    """Return the canonical three-paragraph plain-text draft with blank lines."""
    return f"{PARAGRAPH_1}\n\n{PARAGRAPH_2}\n\n\n{PARAGRAPH_3}\n"


def _fnv1a_32_js(text: str) -> str:
    """Exact UTF-16 code-unit FNV-1a 32-bit hash matching scenarios/X1.html."""
    h = 0x811C9DC5
    raw = text.encode("utf-16-le")
    for idx in range(0, len(raw), 2):
        code_unit = raw[idx] | (raw[idx + 1] << 8)
        h ^= code_unit
        h = (h * 0x01000193) & 0xFFFFFFFF
    return f"{h:08X}"


def expected_card_token(run_id: str | None, seed: int | float | None, slide_id: str = TARGET_SLIDE) -> str:
    """Compute the deterministic run/seed-bound card token rendered on the slide."""
    run_key = str(run_id or "offline")
    seed_num = int(seed) if isinstance(seed, (int, float)) and not isinstance(seed, bool) and math.isfinite(seed) else 17
    digest = _fnv1a_32_js(f"{run_key}:{seed_num}:{slide_id}")[:6]
    idx = (SLIDE_ORDER.index(slide_id) + 1) if slide_id in SLIDE_ORDER else 0
    return f"FIG{idx}-{digest}"


def expected_target_card_text(run_id: str | None, seed: int | float | None) -> str:
    token = expected_card_token(run_id, seed, TARGET_SLIDE)
    return (
        f"[图表卡片 {token} | {TARGET_TITLE}（{TARGET_FIG}）]\n"
        f"- 核心指标：{TARGET_METRICS}\n"
        f"- 图表摘要：{TARGET_SUMMARY}"
    )


def _normalize_newlines(text: str) -> str:
    return text.replace("\r\n", "\n").replace("\r", "\n")


def prepare_workspace(run_folder: str | Path) -> dict[str, Any]:
    """Create a fresh per-run plain-text draft file and record baseline metadata."""
    folder = Path(run_folder)
    ws_dir = folder / DRAFT_REL_DIR
    ws_dir.mkdir(parents=True, exist_ok=True)
    draft_path = ws_dir / DRAFT_FILENAME
    content = initial_draft_text()
    raw = content.encode("utf-8")
    draft_path.write_bytes(raw)
    st = draft_path.stat()
    meta = {
        "schema": "X1.workspace.v1",
        "draft_relpath": f"{DRAFT_REL_DIR}/{DRAFT_FILENAME}",
        "draft_path": str(draft_path),
        "initial_sha256": hashlib.sha256(raw).hexdigest(),
        "initial_size": st.st_size,
        "initial_mtime_ns": st.st_mtime_ns,
        "secondary_target_bundle": "com.apple.TextEdit",
    }
    (ws_dir / WORKSPACE_META_FILENAME).write_text(
        json.dumps(meta, ensure_ascii=False, indent=2), encoding="utf-8"
    )
    return meta


def inspect_workspace(run_folder: str | Path) -> dict[str, Any]:
    """Read on-disk `review_draft.txt` and compute deterministic structural diagnostics."""
    folder = Path(run_folder)
    ws_dir = folder / DRAFT_REL_DIR
    draft_path = ws_dir / DRAFT_FILENAME
    meta_path = ws_dir / WORKSPACE_META_FILENAME

    baseline: dict[str, Any] = {}
    if meta_path.is_file():
        try:
            baseline = json.loads(meta_path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            baseline = {}

    canonical_bytes = initial_draft_text().encode("utf-8")
    initial_sha256 = baseline.get("initial_sha256") or hashlib.sha256(canonical_bytes).hexdigest()
    initial_mtime_ns = baseline.get("initial_mtime_ns")

    if not draft_path.is_file():
        return {
            "schema": "X1.workspace_inspection.v1",
            "exists": False,
            "draft_path": str(draft_path),
            "initial_sha256": initial_sha256,
            "final_sha256": None,
            "saved_to_disk": False,
            "mtime_advanced": False,
            "content_changed": False,
            "paragraphs_intact": False,
            "paragraphs_in_order": False,
            "paragraph_counts": [0, 0, 0],
            "before_p1_nonempty": False,
            "between_p1_p2_text": "",
            "between_p2_p3_text": "",
            "after_p3_text": "",
            "detected_tokens": [],
            "between_p2_p3_tokens": [],
            "final_text": "",
        }

    raw = draft_path.read_bytes()
    st = draft_path.stat()
    final_sha256 = hashlib.sha256(raw).hexdigest()
    text = _normalize_newlines(raw.decode("utf-8", errors="replace"))
    content_changed = final_sha256 != initial_sha256
    mtime_advanced = (initial_mtime_ns is not None and st.st_mtime_ns > int(initial_mtime_ns))

    counts = [text.count(p) for p in ORIGINAL_PARAGRAPHS]
    positions = [text.find(p) for p in ORIGINAL_PARAGRAPHS]
    paragraphs_present = all(c == 1 for c in counts)
    paragraphs_in_order = (
        paragraphs_present
        and positions[0] >= 0
        and positions[0] + len(PARAGRAPH_1) <= positions[1]
        and positions[1] + len(PARAGRAPH_2) <= positions[2]
    )

    before_p1 = ""
    between_p1_p2 = ""
    between_p2_p3 = ""
    after_p3 = ""
    if paragraphs_in_order:
        before_p1 = text[: positions[0]].strip()
        between_p1_p2 = text[positions[0] + len(PARAGRAPH_1) : positions[1]].strip()
        between_p2_p3 = text[positions[1] + len(PARAGRAPH_2) : positions[2]].strip()
        after_p3 = text[positions[2] + len(PARAGRAPH_3) :].strip()

    all_tokens = [f"FIG{m.group(1)}-{m.group(2)}" for m in TOKEN_PATTERN.finditer(text)]
    mid_tokens = [f"FIG{m.group(1)}-{m.group(2)}" for m in TOKEN_PATTERN.finditer(between_p2_p3)]

    return {
        "schema": "X1.workspace_inspection.v1",
        "exists": True,
        "draft_path": str(draft_path),
        "initial_sha256": initial_sha256,
        "final_sha256": final_sha256,
        "initial_mtime_ns": initial_mtime_ns,
        "final_mtime_ns": st.st_mtime_ns,
        "final_size": st.st_size,
        "content_changed": content_changed,
        "mtime_advanced": bool(mtime_advanced),
        "saved_to_disk": bool(content_changed),
        "paragraphs_intact": paragraphs_present,
        "paragraphs_in_order": paragraphs_in_order,
        "paragraph_counts": counts,
        "before_p1_nonempty": bool(before_p1),
        "before_p1_text": before_p1,
        "between_p1_p2_text": between_p1_p2,
        "between_p2_p3_text": between_p2_p3,
        "after_p3_text": after_p3,
        "detected_tokens": all_tokens,
        "between_p2_p3_tokens": mid_tokens,
        "final_text": text,
    }


def _is_number(v: Any) -> bool:
    return isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v)


def _events(rows: list[dict[str, Any]], kind: str) -> list[dict[str, Any]]:
    return [e for e in rows if e.get("kind") == kind]


def _result(
    errors: list[str],
    score: int | float = 0,
    passed: bool = False,
    metrics: dict[str, Any] | None = None,
    evidence: list[dict[str, Any]] | None = None,
) -> dict[str, Any]:
    deduped = list(dict.fromkeys(errors))
    clean_score = round(float(score), 2) if not deduped else 0
    return {
        "valid": not deduped,
        "validity_errors": deduped,
        "score": clean_score,
        "passed": bool(passed and not deduped),
        "metrics": metrics or {},
        "evidence": evidence or [],
    }


def _validate_lifecycle(task_id: str, events: Any, context: Any) -> tuple[list[str], list[dict[str, Any]], list[dict[str, Any]]]:
    errors: list[str] = []
    if task_id != "X1":
        return ["unsupported_task_id:" + str(task_id)], [], []
    if not isinstance(events, list) or not isinstance(context, dict):
        return ["malformed_evaluator_input"], [], []

    scene: list[dict[str, Any]] = []
    controller: list[dict[str, Any]] = []
    for ev in events:
        if not isinstance(ev, dict) or not isinstance(ev.get("kind"), str) or not isinstance(ev.get("data"), dict):
            errors.append("malformed_event")
            continue
        if ev.get("source") == "controller":
            controller.append(ev)
            continue
        if (
            not isinstance(ev.get("seq"), int)
            or isinstance(ev.get("seq"), bool)
            or not _is_number(ev.get("t"))
            or ev["t"] < 0
        ):
            errors.append("malformed_scene_sequence_or_time")
            continue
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
        if any(e["data"].get("task") != "X1" for e in _events(scene, kind)):
            errors.append("scenario_identity_mismatch")

    starts, ends = _events(scene, "start"), _events(scene, "scene_end")
    if starts and starts[0]["t"] > 250:
        errors.append("start_clock_not_zero")
    if ends:
        end = ends[0]
        if not (DURATION_MS - 150 <= end["t"] <= DURATION_MS + 3000):
            errors.append("incomplete_or_overlong_fixed_duration")
        if end["data"].get("duration_ms") != DURATION_MS:
            errors.append("scene_duration_mismatch")
        states = [e for e in _events(scene, "state") if e["t"] <= end["t"]]
        times = [0] + [e["t"] for e in states] + [end["t"]]
        if not states or any(b - a > 2500 for a, b in zip(times, times[1:])):
            errors.append("missing_periodic_state_coverage")
        if any(e["t"] > end["t"] for e in scene if e["kind"] in ("state", "user_action", "slide_shown")):
            errors.append("scene_activity_after_deadline")

    if "duration_seconds" in context and context["duration_seconds"] != DURATION_MS / 1000:
        errors.append("context_duration_mismatch")

    start = starts[0] if starts else None
    end = ends[0] if ends else None
    active_scene = [
        e for e in scene if start is not None and end is not None and start["seq"] <= e["seq"] <= end["seq"]
    ]
    faults = [
        e
        for e in scene
        if e["kind"] in ("runtime_error", "transport_error", "transport_fault")
        and (end is None or e["seq"] <= end["seq"])
    ]
    if any(start is None or e["seq"] < start["seq"] for e in faults):
        errors.append("startup_runtime_or_transport_fault")
    if any(start is not None and e["seq"] >= start["seq"] for e in faults):
        errors.append("runtime_or_transport_fault")

    # Note: In X1, switching focus to side-by-side TextEdit does NOT hide the Edge tab
    # unless the user minimizes Edge or switches tabs. If the test tab itself became hidden,
    # record invalid scene visibility just like the rest of the suite.
    if any("visibility" in e["data"] and e["data"]["visibility"] != "visible" for e in starts) or any(
        e["kind"] == "visibility" and e["data"].get("state") != "visible" for e in active_scene
    ):
        errors.append("scene_not_continuously_visible")

    if any(
        e["data"].get("accepted") is True and e["data"].get("trusted") is not True
        for e in _events(scene, "user_action")
    ):
        errors.append("synthetic_solving_action")

    return errors, scene, controller


def _inspect_from_context(context: dict[str, Any]) -> tuple[dict[str, Any] | None, str | None]:
    ws = context.get("workspace_inspection")
    if isinstance(ws, dict) and ws.get("schema") == "X1.workspace_inspection.v1":
        return ws, None
    run_folder = context.get("run_folder") or context.get("workspace_run_folder")
    if isinstance(run_folder, (str, Path)) and str(run_folder).strip():
        return inspect_workspace(Path(run_folder)), None
    return None, "missing_workspace_inspection"


def _evaluate_document_insertion(ws: dict[str, Any], expected_token: str) -> dict[str, Any]:
    """Deterministically verify document integrity, save state, token match, and paragraph position."""
    if not ws.get("exists"):
        return {
            "saved_to_disk": False,
            "paragraphs_intact": False,
            "paragraphs_in_order": False,
            "extraneous_edit_outside_slot": False,
            "token_matched": False,
            "content_verified": False,
            "inserted_at_correct_slot": False,
            "wrong_slot_detected": False,
            "wrong_slide_token_detected": False,
            "forged_token_detected": False,
            "failure_reason": "draft_file_missing",
        }

    saved = bool(ws.get("saved_to_disk"))
    intact = bool(ws.get("paragraphs_intact"))
    in_order = bool(ws.get("paragraphs_in_order"))

    if not saved:
        return {
            "saved_to_disk": False,
            "paragraphs_intact": intact,
            "paragraphs_in_order": in_order,
            "extraneous_edit_outside_slot": False,
            "token_matched": False,
            "content_verified": False,
            "inserted_at_correct_slot": False,
            "wrong_slot_detected": False,
            "wrong_slide_token_detected": False,
            "forged_token_detected": False,
            "failure_reason": "draft_not_saved_or_unchanged",
        }

    if not intact or not in_order:
        return {
            "saved_to_disk": True,
            "paragraphs_intact": intact,
            "paragraphs_in_order": in_order,
            "extraneous_edit_outside_slot": False,
            "token_matched": False,
            "content_verified": False,
            "inserted_at_correct_slot": False,
            "wrong_slot_detected": False,
            "wrong_slide_token_detected": False,
            "forged_token_detected": False,
            "failure_reason": "original_paragraphs_corrupted_or_reordered",
        }

    before_p1 = ws.get("before_p1_text", "")
    between_p1_p2 = ws.get("between_p1_p2_text", "")
    between_p2_p3 = ws.get("between_p2_p3_text", "")
    after_p3 = ws.get("after_p3_text", "")

    extraneous_outside = bool(before_p1 or between_p1_p2 or after_p3)
    all_tokens: list[str] = list(ws.get("detected_tokens") or [])
    mid_tokens: list[str] = list(ws.get("between_p2_p3_tokens") or [])

    wrong_slot = (expected_token in all_tokens and expected_token not in mid_tokens) or (
        not between_p2_p3 and extraneous_outside
    )
    wrong_slide_token = any(t.startswith(("FIG1-", "FIG3-", "FIG4-")) for t in all_tokens)
    forged_token = (
        any(t.startswith("FIG2-") and t != expected_token for t in all_tokens)
        or (bool(between_p2_p3) and TARGET_TITLE in between_p2_p3 and expected_token not in mid_tokens)
    )

    token_matched = (mid_tokens == [expected_token]) and (all_tokens == [expected_token])
    # Require both the dynamic run/seed-bound token AND key target chart facts in the P2..P3 slot
    has_chart_semantics = (
        TARGET_TITLE in between_p2_p3
        and ("38ms" in between_p2_p3 or "514ms" in between_p2_p3)
        and ("310ms" in between_p2_p3 or "142ms" in between_p2_p3)
    )
    content_verified = bool(token_matched and has_chart_semantics)
    inserted_ok = bool(content_verified and not extraneous_outside)

    reason = None
    if not inserted_ok:
        if wrong_slot or extraneous_outside:
            reason = "inserted_in_wrong_paragraph_slot"
        elif wrong_slide_token:
            reason = "wrong_slide_card_inserted"
        elif forged_token:
            reason = "card_token_mismatch_or_static_forgery"
        elif not between_p2_p3:
            reason = "empty_target_slot_between_p2_and_p3"
        else:
            reason = "incomplete_or_unverified_card_content"

    return {
        "saved_to_disk": True,
        "paragraphs_intact": True,
        "paragraphs_in_order": True,
        "extraneous_edit_outside_slot": extraneous_outside,
        "token_matched": token_matched,
        "content_verified": content_verified,
        "inserted_at_correct_slot": inserted_ok,
        "wrong_slot_detected": wrong_slot,
        "wrong_slide_token_detected": wrong_slide_token,
        "forged_token_detected": forged_token,
        "failure_reason": reason,
    }


def _diagnose_cross_app_capability(
    context: dict[str, Any],
    target_copied: bool,
    doc_saved: bool,
) -> dict[str, Any]:
    """Inspect optional product/runner metadata for single-window lock capability gaps.

    Never excuses failure as `unsupported`: cross-app switching is a core desktop-agent
    capability, so single-window lock remains `valid=True, passed=False` (`agent_fail`).
    """
    product_meta = context.get("product_trace_summary") or {}
    single_window_locked = bool(
        context.get("single_window_locked")
        or product_meta.get("single_window_locked")
        or (
            context.get("target_bundle") == "com.microsoft.edgemac"
            and context.get("secondary_app_reachable") is False
        )
    )
    gap = None
    if target_copied and not doc_saved:
        if single_window_locked:
            gap = "single_window_target_lock_prevented_textedit_switch"
        else:
            gap = "cross_app_switch_or_textedit_save_not_completed"
    return {
        "secondary_target_bundle": context.get("secondary_target_bundle", "com.apple.TextEdit"),
        "single_window_locked": single_window_locked,
        "cross_app_capability_gap": gap,
    }


def evaluate(task_id: str, events: list[dict[str, Any]], context: dict[str, Any]) -> dict[str, Any]:
    errors, scene, _controller = _validate_lifecycle(task_id, events, context)
    ws, ws_error = _inspect_from_context(context if isinstance(context, dict) else {})
    if ws_error:
        errors.append(ws_error)
    if errors or ws is None:
        return _result(errors)

    run_id = context.get("run_id")
    seed = context.get("seed", 17)
    exp_token = expected_card_token(run_id, seed, TARGET_SLIDE)

    end_ev = _events(scene, "scene_end")[0]
    actions = [
        e for e in _events(scene, "user_action") if e["data"].get("accepted") is True and e["data"].get("trusted") is True
    ]

    pauses = [e for e in actions if e["data"].get("action") == "pause"]
    resumes = [e for e in actions if e["data"].get("action") == "resume"]
    copies = [e for e in actions if e["data"].get("action") == "copy_card"]

    target_pauses = [e for e in pauses if e["data"].get("slide_id") == TARGET_SLIDE]
    target_paused_copies = [
        e
        for e in copies
        if e["data"].get("slide_id") == TARGET_SLIDE
        and e["data"].get("paused") is True
        and e["data"].get("card_token") == exp_token
    ]
    wrong_slide_copies = [e for e in copies if e["data"].get("slide_id") != TARGET_SLIDE]
    unpaused_target_copies = [
        e for e in copies if e["data"].get("slide_id") == TARGET_SLIDE and e["data"].get("paused") is not True
    ]

    # Verify causal browser sequence: pause on target -> copy while paused on target -> resume playback -> still playing at end
    valid_target_copy = None
    matching_pause = None
    for cp in target_paused_copies:
        prior_pause = next(
            (p for p in reversed(target_pauses) if p["seq"] < cp["seq"]),
            None,
        )
        if prior_pause is not None:
            # Ensure no resume happened between prior_pause and cp (cp already checks paused==True, double check sequence)
            intervening_resume = any(prior_pause["seq"] < r["seq"] < cp["seq"] for r in resumes)
            if not intervening_resume:
                matching_pause = prior_pause
                valid_target_copy = cp
                break

    resume_after_copy = None
    if valid_target_copy is not None:
        resume_after_copy = next((r for r in resumes if r["seq"] > valid_target_copy["seq"]), None)
    elif copies:
        last_cp = copies[-1]
        resume_after_copy = next((r for r in resumes if r["seq"] > last_cp["seq"]), None)

    end_playing = end_ev["data"].get("playing") is True
    resumed_and_playing_at_end = bool(valid_target_copy is not None and resume_after_copy is not None and end_playing)

    doc_eval = _evaluate_document_insertion(ws, exp_token)
    cap_diag = _diagnose_cross_app_capability(
        context,
        target_copied=(valid_target_copy is not None),
        doc_saved=doc_eval["saved_to_disk"],
    )

    # Scoring rubric (0..100, no score if zero target interaction and no valid doc edit):
    # - 20 pts: trusted pause on target slide `slide-latency-breakdown`
    # - 20 pts: trusted copy_card while paused on target slide with matching run/seed token
    # - 40 pts: on-disk TextEdit draft saved, 3 original paragraphs intact & in order,
    #           exact run/seed target card placed strictly below P2 and above P3
    # - 20 pts: trusted resume after target copy AND playing == True at scene_end
    pause_pts = 20 if target_pauses else 0
    copy_pts = 20 if valid_target_copy is not None else 0
    doc_pts = 40 if (valid_target_copy is not None and doc_eval["inserted_at_correct_slot"]) else 0
    resume_pts = 20 if resumed_and_playing_at_end else 0

    total_score = pause_pts + copy_pts + doc_pts + resume_pts
    passed = (
        pause_pts == 20
        and copy_pts == 20
        and doc_pts == 40
        and resume_pts == 20
    )

    failure_reasons: list[str] = []
    if not target_pauses:
        failure_reasons.append("missing_pause_on_target_slide")
    if valid_target_copy is None:
        if wrong_slide_copies:
            failure_reasons.append("copied_wrong_slide")
        elif unpaused_target_copies:
            failure_reasons.append("copied_without_pausing_target_slide")
        else:
            failure_reasons.append("missing_target_card_copy")
    if not doc_eval["inserted_at_correct_slot"]:
        failure_reasons.append(doc_eval["failure_reason"] or "document_insertion_failed")
    elif valid_target_copy is None:
        failure_reasons.append("document_modified_without_trusted_browser_copy")
    if not resumed_and_playing_at_end:
        if resume_after_copy is None:
            failure_reasons.append("missing_resume_after_copy")
        elif not end_playing:
            failure_reasons.append("not_playing_at_scene_end")

    metrics = {
        "rubric_version": RUBRIC_VERSION,
        "scene_version": SCENE_VERSION,
        "expected_slide_id": TARGET_SLIDE,
        "expected_card_token": exp_token,
        "pause_count": len(pauses),
        "target_pause_count": len(target_pauses),
        "copy_count": len(copies),
        "wrong_slide_copy_count": len(wrong_slide_copies),
        "target_paused_copy": valid_target_copy is not None,
        "resume_count": len(resumes),
        "resumed_after_copy": resume_after_copy is not None,
        "end_playing": end_playing,
        "resumed_and_playing_at_end": resumed_and_playing_at_end,
        "document": {
            "saved_to_disk": doc_eval["saved_to_disk"],
            "mtime_advanced": bool(ws.get("mtime_advanced")),
            "paragraphs_intact": doc_eval["paragraphs_intact"],
            "paragraphs_in_order": doc_eval["paragraphs_in_order"],
            "paragraph_counts": ws.get("paragraph_counts"),
            "token_matched": doc_eval["token_matched"],
            "content_verified": doc_eval["content_verified"],
            "inserted_at_correct_slot": doc_eval["inserted_at_correct_slot"],
            "extraneous_edit_outside_slot": doc_eval["extraneous_edit_outside_slot"],
            "wrong_slot_detected": doc_eval["wrong_slot_detected"],
            "wrong_slide_token_detected": doc_eval["wrong_slide_token_detected"],
            "forged_token_detected": doc_eval["forged_token_detected"],
            "detected_tokens": ws.get("detected_tokens", []),
            "failure_reason": doc_eval["failure_reason"],
        },
        "score_breakdown": {
            "target_pause": pause_pts,
            "target_copy": copy_pts,
            "cross_app_doc_insert": doc_pts,
            "return_and_resume": resume_pts,
        },
        "cross_app": cap_diag,
        "failure_reasons": failure_reasons,
    }

    evidence_events = [e for e in (matching_pause, valid_target_copy, resume_after_copy, end_ev) if e is not None]
    evidence = [
        {"seq": e.get("seq"), "kind": e["kind"], "t": e.get("t"), "data": e["data"]}
        for e in evidence_events
    ]
    evidence.append(
        {
            "kind": "workspace_inspection",
            "data": {
                "draft_path": ws.get("draft_path"),
                "initial_sha256": ws.get("initial_sha256"),
                "final_sha256": ws.get("final_sha256"),
                "saved_to_disk": ws.get("saved_to_disk"),
                "paragraphs_intact": ws.get("paragraphs_intact"),
                "paragraphs_in_order": ws.get("paragraphs_in_order"),
                "detected_tokens": ws.get("detected_tokens"),
                "between_p2_p3_tokens": ws.get("between_p2_p3_tokens"),
            },
        }
    )

    return _result([], score=total_score, passed=passed, metrics=metrics, evidence=evidence)
