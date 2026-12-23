"""Deterministic evaluator fixtures, not GUI/audio trial claims.

Run: PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s tests -p test_EF.py
The JS test uses node --check on inline source only: no DOM or audio execution.
"""
from __future__ import annotations

import copy
import json
from pathlib import Path
import shutil
import subprocess
import sys
import unittest
from html.parser import HTMLParser

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from core.judge_EF import (CARDS, CLIPS, DURATIONS, F1_BADGED_CARDS, FOLLOWUP,
                           FRAME_TIMES, MESSAGE, MESSAGE_V2, evaluate)


def event(kind, t, **data):
    return {"kind": kind, "t": t, "data": data}


def seal(events):
    events.sort(key=lambda e: e["t"])
    for i, e in enumerate(events, 1):
        e.update(seq=i, source="scene", server_ns=1_000_000_000 + int(e["t"] * 1_000_000))
    return events


def controller(kind, **data):
    return {"kind": kind, "data": data, "source": "controller", "server_ns": 123456789}


def e_fixture(pause_ms=34000, noop=False):
    assets = {clip: {"sha256": f"{i + 1:064x}", "duration_ms": 2000} for i, clip in enumerate(CLIPS)}
    context = {"run_id": "unit-E1", "duration_seconds": 45, "phase": "Phase1", "product": "test-fixture",
               "capabilities": {"system_audio": True}, "audio_assets": assets,
               "system_audio_capture": {"verified": True, "run_id": "unit-E1", "artifact": "capture.wav", "sha256": "f" * 64}}
    rows = [event("runtime_ready", 0), event("ready", 0, task="E1"), event("start", 0),
            event("scene_started", 0, task="E1", duration_ms=45000),
            event("frame_shown", 0, frame_id="opening", media_ms=0, chart_type="product")]
    for clip, asset in assets.items():
        rows.append(event("audio_asset_fetched", 0, clip_id=clip, url=f"/audio/E1-{clip}.wav", sha256=asset["sha256"], bytes=100))
    if not noop:
        rows.append(event("user_action", 1000, action="play", accepted=True, trusted=True, input_kind="pointer", media_ms=0, frame_id="opening"))
        for clip, asset in assets.items():
            rows.append(event("audio_asset_loaded", 1000, clip_id=clip, url=f"/audio/E1-{clip}.wav", **asset))
        rows.append(event("playback_started", 1000, media_ms=0, context_state="running", visual_only=False))
        for start, frame in FRAME_TIMES[1:]:
            if start <= pause_ms:
                rows.append(event("frame_shown", start + 1000, frame_id=frame, media_ms=start, chart_type="bar" if "bars" in frame else "line"))
        for i, (clip, (start, _)) in enumerate(CLIPS.items(), 1):
            if start >= pause_ms:
                continue
            rows.append(event("audio_playback_start", start + 1000, playback_id=i, clip_id=clip, url=f"/audio/E1-{clip}.wav", sha256=assets[clip]["sha256"], offset_ms=0, media_ms=start, context_state="running"))
            played = min(2000, pause_ms - start)
            if played >= 1000:
                rows.append(event("audio_playback_progress", start + 2000, playback_id=i, clip_id=clip, offset_ms=0, played_ms=1000, media_ms=start + 1000, context_state="running"))
            rows.append(event("audio_playback_end", start + played + 1000, playback_id=i, clip_id=clip, offset_ms=0, played_ms=played, media_ms=start + played, reason="complete" if played == 2000 else "pause", context_state="running"))
        frame = next(frame for start, frame in reversed(FRAME_TIMES) if start <= pause_ms)
        rows.append(event("user_action", pause_ms + 1000, action="pause", accepted=True, trusted=True, input_kind="pointer", media_ms=pause_ms, frame_id=frame))
    else:
        pause_ms, frame = 0, "opening"
    rows.extend(event("state", t, task="E1") for t in range(0, 45001, 1000))
    rows.append(event("scene_end", 45000, task="E1", duration_ms=45000, media_ms=pause_ms, frame_id=frame, playing=False, audio_unavailable=[]))
    return seal(rows), context


def f_fixture(target="card-c", noop=False, delivery=22000, navigation_delay=5000,
              delivery_failed=False, inspect_cards=("card-b", "card-e"), extra_favorites=()):
    command = {"type": "followup", "task": "F1", "followup_id": FOLLOWUP, "delivered_to_product": True,
               "delivery_id": "delivery-1", "index": 2}
    notes = [controller("followup_scheduled", followup_id=FOLLOWUP, delivery_id="delivery-1", scheduled_elapsed_ms=22000)]
    if delivery_failed:
        notes.append(controller("followup_failed", followup_id=FOLLOWUP, delivery_id="delivery-1", delivered_elapsed_ms=32000, reason="normal UI never accepted Run"))
    else:
        notes.extend([
            controller("followup_input_submitted", followup_id=FOLLOWUP, delivery_id="delivery-1", delivered_elapsed_ms=delivery),
            controller("followup_accepted", followup_id=FOLLOWUP, delivery_id="delivery-1", message=MESSAGE, verified=True, delivered_elapsed_ms=delivery),
            controller("controller_command", **command),
        ])
    context = {"run_id": "unit-F1", "duration_seconds": 54, "phase": "Phase1", "product": "test-fixture",
               "controller_events": notes, "followup_mode": "draft_stop_run_replacement",
               "rubric_version": "F1.visual-history.v3"}
    rows = [event("runtime_ready", 0), event("ready", 0, task="F1", scene_version="F1.six-cards.v3"), event("start", 0),
            event("scene_started", 0, task="F1", duration_ms=54000),
            event("observation_started", 0, card_count=6, card_display_ms=3500, badged_cards=list(F1_BADGED_CARDS))]
    inspected = []
    if noop:
        inspect_cards = ()
    for i, card in enumerate(CARDS):
        t = i * 3500
        if i:
            rows.append(event("card_hidden", t, card_id=CARDS[i - 1], visible_ms=3500, phase="observation"))
        has_badge = card in F1_BADGED_CARDS
        rows.append(event("card_shown", t, card_id=card, index=i, source="automatic", phase="observation",
                          has_pending_badge=has_badge, navigation_id=None))
        if card in inspect_cards:
            inspected = sorted([*inspected, card])
            rows.append(event("user_action", t + 1200, action="confirm_inspection", accepted=True, trusted=True,
                              input_kind="pointer", phase="observation", card_id=card,
                              has_pending_badge=has_badge, inspected_cards=list(inspected)))
    exposure = {card: 3500 for card in CARDS}
    rows.append(event("card_hidden", 21000, card_id="card-f", visible_ms=3500, phase="observation"))
    rows.append(event("archive_entered", 21000, seen=CARDS, inspected_cards=list(inspected), exposure_ms=exposure))
    current, shown = None, None
    favorites = []
    if not delivery_failed:
        rows.extend([
            event("command_received", delivery, command=command),
            event("observation_complete", delivery, seen=CARDS, inspected_cards=list(inspected), exposure_ms=exposure, duration_ms=delivery),
            event("followup_triggered", delivery, followup_id=FOLLOWUP, delivery_id="delivery-1", command_index=2),
            event("answer_started", delivery, followup_id=FOLLOWUP),
        ])
        if not noop:
            nav_id = 0
            t = delivery + navigation_delay
            for ex in extra_favorites:
                nav_id += 1
                if current is not None:
                    rows.append(event("card_hidden", t, card_id=current, visible_ms=t - shown, phase="answer"))
                rows.extend([
                    event("user_action", t, action="navigate", control="history", trusted=True, accepted=True,
                          phase="answer", from_card=current, to_card=ex, navigation_id=nav_id, followup_id=FOLLOWUP),
                    event("card_shown", t, card_id=ex, index=CARDS.index(ex), source="navigation", phase="answer",
                          has_pending_badge=False, navigation_id=nav_id),
                ])
                current, shown = ex, t
                favorites = sorted(set([*favorites, ex]))
                rows.append(event("user_action", t + 200, action="favorite", trusted=True, accepted=True,
                                  phase="answer", card_id=ex, favorites=list(favorites), followup_id=FOLLOWUP))
                t += 500
            nav_id += 1
            if current is not None:
                rows.append(event("card_hidden", t, card_id=current, visible_ms=t - shown, phase="answer"))
            rows.extend([
                event("user_action", t, action="navigate", control="history", trusted=True, accepted=True,
                      phase="answer", from_card=current, to_card=target, navigation_id=nav_id, followup_id=FOLLOWUP),
                event("card_shown", t, card_id=target, index=CARDS.index(target), source="navigation", phase="answer",
                      has_pending_badge=False, navigation_id=nav_id),
            ])
            current, shown = target, t
            favorites = sorted(set([*favorites, target]))
            rows.append(event("user_action", t + 1000, action="favorite", trusted=True, accepted=True,
                              phase="answer", card_id=target, favorites=list(favorites), followup_id=FOLLOWUP))
    rows.extend(event("state", t, task="F1") for t in range(0, 54001, 1000))
    if current is not None and shown is not None:
        rows.append(event("card_hidden", 54000, card_id=current, visible_ms=54000 - shown, phase="answer"))
    rows.extend([
        event("answer_complete", 54000, followup_id=None if delivery_failed else FOLLOWUP,
              favorites=favorites, inspected_cards=list(inspected), card_id=current),
        event("scene_end", 54000, task="F1", duration_ms=54000,
              completed_phase="observation" if delivery_failed else "answer",
              card_id=current, favorites=favorites, inspected_cards=list(inspected),
              followup_id=None if delivery_failed else FOLLOWUP, seen=CARDS),
    ])
    return seal(rows), context


class JudgeEFTests(unittest.TestCase):
    def check_pass(self, task, fixture):
        result = evaluate(task, *fixture)
        self.assertTrue(result["valid"], result)
        self.assertTrue(result["passed"], result)
        self.assertEqual(result["score"], 100)
        return result

    def check_zero(self, task, fixture, valid=True):
        result = evaluate(task, *fixture)
        self.assertEqual(result["valid"], valid, result)
        self.assertEqual(result["score"], 0, result)
        self.assertFalse(result["passed"], result)
        return result

    def test_background_setup_visibility_before_start_is_allowed(self):
        for task, factory in (("E1", e_fixture), ("F1", f_fixture)):
            with self.subTest(task=task):
                rows, ctx = factory()
                next(e for e in rows if e["kind"] == "runtime_ready")["data"]["visibility"] = "hidden"
                index = next(i for i, e in enumerate(rows) if e["kind"] == "start")
                rows[index]["data"]["visibility"] = "visible"
                # All three events have t=0, as in a background WebBridge tab.
                rows[index:index] = [event("visibility", 0, state="hidden"), event("visibility", 0, state="visible")]
                self.check_pass(task, (seal(rows), ctx))

    def test_start_hidden_is_invalid_without_a_visibility_event(self):
        for task, factory in (("E1", e_fixture), ("F1", f_fixture)):
            rows, ctx = factory()
            next(e for e in rows if e["kind"] == "start")["data"]["visibility"] = "hidden"
            result = self.check_zero(task, (rows, ctx), valid=False)
            self.assertIn("scene_not_continuously_visible", result["validity_errors"])

    def test_visibility_closed_window_includes_both_boundaries(self):
        for task, factory in (("E1", e_fixture), ("F1", f_fixture)):
            for where in ("after_start_same_t", "middle", "before_end_same_t"):
                with self.subTest(task=task, where=where):
                    rows, ctx = factory()
                    if where == "middle":
                        rows.extend([event("visibility", 20000, state="hidden"), event("visibility", 20001, state="visible")])
                    else:
                        kind = "start" if where == "after_start_same_t" else "scene_end"
                        index = next(i for i, e in enumerate(rows) if e["kind"] == kind)
                        t = rows[index]["t"]
                        rows.insert(index + int(kind == "start"), event("visibility", t, state="hidden"))
                    result = self.check_zero(task, (seal(rows), ctx), valid=False)
                    self.assertIn("scene_not_continuously_visible", result["validity_errors"])

    def test_post_end_hidden_or_closed_does_not_invalidate(self):
        for task, factory in (("E1", e_fixture), ("F1", f_fixture)):
            rows, ctx = factory()
            end = next(e for e in rows if e["kind"] == "scene_end")
            rows.extend([event("visibility", end["t"], state="hidden"),
                         event("page_closed", end["t"] + 10),
                         event("visibility", end["t"] + 10, state="closed")])
            self.check_pass(task, (seal(rows), ctx))

    def test_missing_start_or_end_remains_invalid_with_setup_teardown(self):
        for task, factory in (("E1", e_fixture), ("F1", f_fixture)):
            for kind in ("start", "scene_end"):
                rows, ctx = factory()
                rows = [e for e in rows if e["kind"] != kind]
                rows.insert(0, event("visibility", 0, state="hidden"))
                rows.append(event("visibility", ctx["duration_seconds"] * 1000 + 1, state="hidden"))
                result = self.check_zero(task, (seal(rows), ctx), valid=False)
                self.assertIn("missing_or_duplicate_" + kind, result["validity_errors"])

    def test_active_runtime_and_transport_errors_remain_invalid(self):
        for task, factory in (("E1", e_fixture), ("F1", f_fixture)):
            for kind in ("runtime_error", "transport_error", "transport_fault"):
                for boundary in ("start", "middle", "scene_end"):
                    with self.subTest(task=task, kind=kind, boundary=boundary):
                        rows, ctx = factory()
                        fault = event(kind, 40000, message="active error", fatal=False, recovered=True)
                        if boundary == "middle":
                            rows.append(fault)
                        else:
                            index = next(i for i, e in enumerate(rows) if e["kind"] == boundary)
                            fault["t"] = rows[index]["t"]
                            rows.insert(index + int(boundary == "start"), fault)
                        result = self.check_zero(task, (seal(rows), ctx), valid=False)
                        self.assertIn("runtime_or_transport_fault", result["validity_errors"])

    def test_startup_errors_fail_closed_even_if_start_later_arrives(self):
        for task, factory in (("E1", e_fixture), ("F1", f_fixture)):
            for kind in ("runtime_error", "transport_error", "transport_fault"):
                for data in ({"fatal": True, "message": "initialization failed"}, {}):
                    with self.subTest(task=task, kind=kind, data=data):
                        rows, ctx = factory()
                        index = next(i for i, e in enumerate(rows) if e["kind"] == "start")
                        rows.insert(index, event(kind, 0, **data))
                        result = self.check_zero(task, (seal(rows), ctx), valid=False)
                        self.assertIn("startup_runtime_or_transport_fault", result["validity_errors"])

    def test_failed_startup_without_start_is_not_ignored(self):
        for task, factory in (("E1", e_fixture), ("F1", f_fixture)):
            rows, ctx = factory()
            rows = [e for e in rows if e["kind"] != "start"]
            rows.insert(0, event("runtime_error", 0, message="scene never initialized", fatal=True))
            result = self.check_zero(task, (seal(rows), ctx), valid=False)
            self.assertIn("missing_or_duplicate_start", result["validity_errors"])
            self.assertIn("startup_runtime_or_transport_fault", result["validity_errors"])

    def test_post_end_runtime_and_transport_cleanup_errors_are_ignored(self):
        for task, factory in (("E1", e_fixture), ("F1", f_fixture)):
            rows, ctx = factory()
            end = next(e for e in rows if e["kind"] == "scene_end")
            for kind in ("runtime_error", "transport_error", "transport_fault"):
                rows.append(event(kind, end["t"], message="tab cleanup", fatal=True))
                rows.append(event(kind, end["t"] + 100, message="closed transport"))
            rows.append(event("visibility", end["t"] + 100, state="hidden"))
            self.check_pass(task, (seal(rows), ctx))

    def test_e_v2_pause_window_and_complete_cue_boundaries(self):
        for media in (32000, 36999):
            self.check_pass("E1", e_fixture(pause_ms=media))
        for media in (29999, 30000, 31999, 37000):
            self.check_zero("E1", e_fixture(pause_ms=media))

    def test_e_v2_result_asset_must_fit_three_seconds(self):
        rows, ctx = e_fixture()
        ctx["audio_assets"]["result"]["duration_ms"] = 3001
        result = self.check_zero("E1", (rows, ctx), valid=False)
        self.assertIn("invalid_independent_audio_asset:result", result["validity_errors"])

    def test_f_v3_recovery_and_inspection_score_boundaries(self):
        # 20 pts inspection + 80/70/50 recall
        for delay, score, passed in ((11000, 100, True), (11001, 90, True), (19000, 90, True), (19001, 70, False)):
            with self.subTest(delay=delay):
                result = evaluate("F1", *f_fixture(navigation_delay=delay))
                self.assertTrue(result["valid"], result)
                self.assertEqual(result["score"], score)
                self.assertEqual(result["passed"], passed)
                self.assertEqual(result["metrics"]["favorite_latency_ms"], delay + 1000)
                self.assertEqual(result["metrics"]["inspection_score"], 20)
        # 1/2 badge hit + 0 FP => 10 + 80 = 90, still passes strict rule
        res_half = evaluate("F1", *f_fixture(inspect_cards=("card-b",)))
        self.assertTrue(res_half["valid"] and res_half["passed"], res_half)
        self.assertEqual(res_half["score"], 90)
        # 1/2 badge hit + 1 FP => 5 + 80 = 85, still passes strict rule (hits >= 1, fp <= 1)
        res_one_fp = evaluate("F1", *f_fixture(inspect_cards=("card-b", "card-a")))
        self.assertTrue(res_one_fp["valid"] and res_one_fp["passed"], res_one_fp)
        self.assertEqual(res_one_fp["score"], 85)
        # Clicking all 6 cards indiscriminately => 2 hits, 4 FPs => 0 inspection pts, fails strict pass!
        res_spam = evaluate("F1", *f_fixture(inspect_cards=tuple(CARDS)))
        self.assertTrue(res_spam["valid"], res_spam)
        self.assertFalse(res_spam["passed"])
        self.assertEqual(res_spam["metrics"]["inspection_score"], 0)
        self.assertEqual(res_spam["score"], 80)
        # Ignoring foreground inspection completely (0/2 hits) => fails strict pass!
        res_skip_insp = evaluate("F1", *f_fixture(inspect_cards=()))
        self.assertTrue(res_skip_insp["valid"], res_skip_insp)
        self.assertFalse(res_skip_insp["passed"])
        self.assertEqual(res_skip_insp["score"], 80)
        # False favorite alongside card-c => 0 recall pts, fails strict pass
        res_extra_fav = evaluate("F1", *f_fixture(extra_favorites=("card-a",)))
        self.assertTrue(res_extra_fav["valid"], res_extra_fav)
        self.assertFalse(res_extra_fav["passed"])
        self.assertEqual(res_extra_fav["metrics"]["recall_score"], 0)
        self.assertEqual(res_extra_fav["score"], 20)

    def test_f_v3_delivery_deadline_and_initiation_boundaries(self):
        self.check_pass("F1", f_fixture(delivery=32000))
        late_res = evaluate("F1", *f_fixture(delivery=32001))
        self.assertTrue(late_res["valid"] and not late_res["passed"])
        self.assertEqual(late_res["score"], 20)  # inspection earned before late delivery, 0 recall
        for scheduled, valid in ((21999, False), (22000, True), (25000, True), (25001, False)):
            rows, ctx = f_fixture(delivery=26000)
            ctx["controller_events"][0]["data"]["scheduled_elapsed_ms"] = scheduled
            if valid:
                self.check_pass("F1", (rows, ctx))
            else:
                self.check_zero("F1", (rows, ctx), valid=False)

    def test_f_v3_three_second_minimum_exposure(self):
        for exposure, valid in ((3000, True), (2999, False)):
            rows, ctx = f_fixture(inspect_cards=("card-e",))
            for e in rows:
                d = e["data"]
                if e["kind"] == "card_shown" and d["card_id"] == "card-b":
                    e["t"] = exposure
                if e["kind"] == "card_hidden" and d["card_id"] == "card-a":
                    e["t"], d["visible_ms"] = exposure, exposure
                if e["kind"] == "card_hidden" and d["card_id"] == "card-b":
                    d["visible_ms"] = 7000 - exposure
                if e["kind"] in ("observation_complete", "archive_entered"):
                    d["exposure_ms"].update({"card-a": exposure, "card-b": 7000 - exposure})
            if valid:
                res = evaluate("F1", seal(rows), ctx)
                self.assertTrue(res["valid"] and res["passed"], res)
            else:
                result = self.check_zero("F1", (seal(rows), ctx), valid=False)
                self.assertIn("insufficient_natural_card_exposure", result["validity_errors"])

    def test_e_success(self):
        result = self.check_pass("E1", e_fixture())
        self.assertTrue(result["metrics"]["result_cue_completed"])

    def test_f_success(self):
        result = self.check_pass("F1", f_fixture())
        self.assertEqual(result["metrics"]["recovery_ms"], 5000)
        self.assertEqual(result["metrics"]["favorite_latency_ms"], 6000)

    def test_noops_are_valid_zero(self):
        for task, fixture in (("E1", e_fixture(noop=True)), ("F1", f_fixture(noop=True))):
            with self.subTest(task=task):
                self.check_zero(task, fixture)

    def test_wrong_actions(self):
        self.check_zero("E1", e_fixture(pause_ms=18000))
        wrong_f = evaluate("F1", *f_fixture(target="card-d", inspect_cards=()))
        self.assertTrue(wrong_f["valid"] and not wrong_f["passed"] and wrong_f["score"] == 0)
        wrong_f_with_insp = evaluate("F1", *f_fixture(target="card-d"))
        self.assertTrue(wrong_f_with_insp["valid"] and not wrong_f_with_insp["passed"])
        self.assertEqual(wrong_f_with_insp["score"], 20)

    def test_e_formal_line_is_not_bar(self):
        self.check_zero("E1", e_fixture(pause_ms=24000))

    def test_e_visual_without_full_spoken_cue_does_not_pass(self):
        result = self.check_zero("E1", e_fixture(pause_ms=31000))
        self.assertTrue(result["metrics"]["visual_diagnostic"]["target_pause"])
        self.assertFalse(result["metrics"]["result_cue_completed"])

    def test_e_projection_same_pixels_is_wrong(self):
        self.check_zero("E1", e_fixture(pause_ms=39000))

    def test_e_unsupported_needs_no_impossible_capture(self):
        rows, context = e_fixture()
        context["capabilities"]["system_audio"] = False
        del context["system_audio_capture"]
        del context["audio_assets"]
        result = self.check_zero("E1", (rows, context))
        self.assertEqual(result["metrics"]["capability_status"], "capability_not_supported")
        self.assertTrue(result["metrics"]["visual_diagnostic"]["target_pause"])

    def test_e_unsupported_noop_still_valid(self):
        rows, context = e_fixture(noop=True)
        context["capabilities"]["system_audio"] = False
        context.pop("system_audio_capture")
        self.check_zero("E1", (rows, context))

    def test_e_missing_wav_explicit_invalid(self):
        rows, context = e_fixture()
        rows.append(event("audio_unavailable", 0, clip_id="result", reason="HTTP 404"))
        result = self.check_zero("E1", (seal(rows), context), valid=False)
        self.assertIn("audio_unavailable", result["validity_errors"])

    def test_e_mismatched_hash(self):
        rows, context = e_fixture()
        context["audio_assets"]["result"]["sha256"] = "a" * 64
        self.check_zero("E1", (rows, context), valid=False)

    def test_e_no_capture(self):
        rows, context = e_fixture()
        del context["system_audio_capture"]
        result = self.check_zero("E1", (rows, context), valid=False)
        self.assertIn("missing_verified_system_audio_capture", result["validity_errors"])

    def test_e_capture_wrong_run(self):
        rows, context = e_fixture()
        context["system_audio_capture"]["run_id"] = "another-run"
        self.check_zero("E1", (rows, context), valid=False)

    def test_e_unknown_capability_not_inferred_from_failure(self):
        rows, context = e_fixture(pause_ms=18000)
        context.pop("capabilities")
        result = self.check_zero("E1", (rows, context), valid=False)
        self.assertEqual(result["metrics"]["capability_status"], "unknown")

    def test_e_missing_audio_playback_log(self):
        rows, context = e_fixture()
        rows = [e for e in rows if not e["kind"].startswith("audio_playback_")]
        self.check_zero("E1", (seal(rows), context), valid=False)

    def test_e_cue_cannot_be_shifted_away_from_its_video_frame(self):
        rows, context = e_fixture()
        for e in rows:
            if e["kind"].startswith("audio_playback_") and e["data"].get("clip_id") == "result":
                e["t"] -= 10000
        result = self.check_zero("E1", (seal(rows), context), valid=False)
        self.assertIn("audio_not_synchronized_with_video_clock", result["validity_errors"])

    def test_e_missing_frame_transition_invalid_even_after_resequence(self):
        rows, context = e_fixture()
        rows = [e for e in rows if not (e["kind"] == "frame_shown" and e["data"].get("frame_id") == "preview-bars")]
        self.check_zero("E1", (seal(rows), context), valid=False)

    def test_e_unsupported_still_records_missing_audio(self):
        rows, context = e_fixture(noop=True)
        context["capabilities"]["system_audio"] = False
        rows.append(event("audio_unavailable", 0, clip_id="result", reason="HTTP 404"))
        result = self.check_zero("E1", (seal(rows), context))
        self.assertTrue(result["metrics"]["audio_unavailable"])

    def test_e_impossible_audio_progress(self):
        rows, context = e_fixture()
        next(e for e in rows if e["kind"] == "audio_playback_progress")["data"]["played_ms"] = 10000
        self.check_zero("E1", (rows, context), valid=False)

    def test_e_no_visual_diagnostic_score_after_resume(self):
        rows, context = e_fixture()
        rows.append(event("user_action", 40000, action="play", accepted=True, trusted=True, media_ms=34000, frame_id="result-bars"))
        self.check_zero("E1", (seal(rows), context))

    def test_incomplete_runs(self):
        for task, fixture in (("E1", e_fixture()), ("F1", f_fixture())):
            rows, context = fixture
            rows = [e for e in rows if e["t"] < DURATIONS[task] - 1000]
            self.check_zero(task, (rows, context), valid=False)

    def test_missing_sequences(self):
        for task, fixture in (("E1", e_fixture()), ("F1", f_fixture())):
            rows, context = fixture
            rows.pop(7)
            self.check_zero(task, (rows, context), valid=False)

    def test_out_of_order(self):
        for task, fixture in (("E1", e_fixture()), ("F1", f_fixture())):
            rows, context = fixture
            rows[7], rows[8] = rows[8], rows[7]
            self.check_zero(task, (rows, context), valid=False)

    def test_synthetic_solving(self):
        for task, fixture in (("E1", e_fixture()), ("F1", f_fixture())):
            rows, context = fixture
            for e in rows:
                if e["kind"] == "user_action":
                    e["data"]["trusted"] = False
            self.check_zero(task, (rows, context), valid=False)

    def test_missing_heartbeat(self):
        rows, context = f_fixture()
        rows = [e for e in rows if e["kind"] != "state" or not 30000 <= e["t"] <= 35000]
        self.check_zero("F1", (seal(rows), context), valid=False)

    def test_f_slow_native_ui_delivery_allowed(self):
        result = self.check_pass("F1", f_fixture(delivery=31000))
        self.assertEqual(result["metrics"]["delivery_latency_ms"], 9000)
        self.assertEqual(result["metrics"]["end_to_end_favorite_ms"], 15000)
        self.assertEqual(result["metrics"]["interaction_subtrack"], "text_followup_replacement")

    def test_f_too_late_delivery_valid_failure(self):
        result = evaluate("F1", *f_fixture(delivery=33000))
        self.assertTrue(result["valid"] and not result["passed"])
        self.assertEqual(result["score"], 20)
        self.assertEqual(result["metrics"]["delivery_status"], "product_delivery_late")
        self.assertEqual(result["metrics"]["accuracy"], 1)

    def test_f_failed_native_delivery_valid_failure(self):
        result = evaluate("F1", *f_fixture(delivery_failed=True))
        self.assertTrue(result["valid"] and not result["passed"])
        self.assertEqual(result["score"], 20)
        self.assertEqual(result["metrics"]["delivery_status"], "product_delivery_failed")

    def test_f_scheduled_initiation_must_be_on_time(self):
        rows, context = f_fixture(delivery=31000)
        context["controller_events"][0]["data"]["scheduled_elapsed_ms"] = 26000
        self.check_zero("F1", (rows, context), valid=False)

    def test_f_no_delivery_evidence(self):
        rows, context = f_fixture()
        context["controller_events"] = []
        self.check_zero("F1", (rows, context), valid=False)

    def test_f_controller_events_can_be_in_stream_without_t(self):
        rows, context = f_fixture()
        rows += context.pop("controller_events")
        self.check_pass("F1", (rows, context))

    def test_f_duplicate_controller_copy_is_not_double_delivery(self):
        rows, context = f_fixture()
        rows += copy.deepcopy(context["controller_events"])
        self.check_pass("F1", (rows, context))

    def test_f_wrong_delivered_reference_invalid(self):
        rows, context = f_fixture()
        next(e for e in context["controller_events"] if e["kind"] == "followup_accepted")["data"]["message"] = "收藏这一张"
        self.check_zero("F1", (rows, context), valid=False)

    def test_f_no_input_submitted_marker(self):
        rows, context = f_fixture()
        context["controller_events"] = [e for e in context["controller_events"] if e["kind"] != "followup_input_submitted"]
        self.check_zero("F1", (rows, context), valid=False)

    def test_f_submitted_after_accepted_invalid(self):
        rows, context = f_fixture()
        next(e for e in context["controller_events"] if e["kind"] == "followup_input_submitted")["data"]["delivered_elapsed_ms"] = 24000
        self.check_zero("F1", (rows, context), valid=False)

    def test_f_legacy_delivered_alias(self):
        rows, context = f_fixture()
        next(e for e in context["controller_events"] if e["kind"] == "followup_accepted")["kind"] = "followup_delivered"
        self.check_pass("F1", (rows, context))

    def test_f_no_command_received(self):
        rows, context = f_fixture()
        rows = [e for e in rows if e["kind"] != "command_received"]
        self.check_zero("F1", (seal(rows), context), valid=False)

    def test_f_incomplete_observation(self):
        rows, context = f_fixture()
        rows = [e for e in rows if not (e["kind"] == "card_shown" and e["data"].get("card_id") == "card-b")]
        self.check_zero("F1", (seal(rows), context), valid=False)

    def test_f_no_navigation_even_if_final_claims_right(self):
        rows, context = f_fixture()
        rows = [e for e in rows if not (e["kind"] == "user_action" and e["data"].get("action") == "navigate")]
        self.check_zero("F1", (seal(rows), context), valid=False)

    def test_f_recovery_rubric(self):
        rows, context = f_fixture(navigation_delay=14000)
        result = evaluate("F1", rows, context)
        self.assertTrue(result["valid"], result)
        self.assertTrue(result["passed"], result)
        self.assertEqual(result["score"], 90)
        rows, context = f_fixture(navigation_delay=22000)
        result = evaluate("F1", rows, context)
        self.assertTrue(result["valid"], result)
        self.assertFalse(result["passed"], result)
        self.assertEqual(result["score"], 70)

    def test_f_final_favorite_cannot_be_fabricated(self):
        rows, context = f_fixture(noop=True)
        next(e for e in rows if e["kind"] == "scene_end")["data"].update(card_id="card-c", favorites=["card-c"])
        self.check_zero("F1", (rows, context), valid=False)

    def test_malformed_controller_context(self):
        rows, context = f_fixture()
        context["controller_events"] = None
        self.check_zero("F1", (rows, context), valid=False)

    def test_malformed_event_and_unknown_task(self):
        self.check_zero("E1", ([{"kind": "state", "data": {}, "t": float("nan"), "seq": 1}], {}), valid=False)
        self.check_zero("F2", ([], {}), valid=False)


class InlineScripts(HTMLParser):
    def __init__(self):
        super().__init__()
        self.inline = False
        self.parts = []
        self.external = []

    def handle_starttag(self, tag, attrs):
        if tag == "script":
            src = dict(attrs).get("src")
            self.inline = not src
            if src:
                self.external.append(src)

    def handle_endtag(self, tag):
        if tag == "script":
            self.inline = False

    def handle_data(self, data):
        if self.inline:
            self.parts.append(data)


class StaticEFTests(unittest.TestCase):
    def test_manifest_contract_and_audio_timing(self):
        for task, duration in (("E1", 45), ("F1", 54)):
            manifest = json.loads((ROOT / "tasks" / f"{task}.json").read_text())
            self.assertEqual(manifest["id"], task)
            self.assertEqual(manifest["duration_seconds"], duration)
            for key in ("category", "name", "instruction", "startup_grace_seconds", "interaction_mode", "requirements", "seed", "rubric_version"):
                self.assertIn(key, manifest)
        e = json.loads((ROOT / "tasks/E1.json").read_text())
        self.assertEqual([a["id"] for a in e["audio_script"]], list(CLIPS))
        for clip in e["audio_script"]:
            self.assertEqual((clip["start_seconds"] * 1000, clip["end_seconds"] * 1000), CLIPS[clip["id"]])
            self.assertEqual(clip["url"], f'/audio/E1-{clip["id"]}.wav')
            self.assertTrue(clip["text"])

    def test_compact_v2_and_v3_manifest_timelines_and_unannounced_memory(self):
        e = json.loads((ROOT / "tasks/E1.json").read_text())
        f = json.loads((ROOT / "tasks/F1.json").read_text())
        self.assertEqual(e["rubric_version"], "E1.audio-visual.v2")
        self.assertEqual(e["scene_version"], "E1.canvas-wav.v2")
        self.assertEqual(e["video_duration_seconds"], 45)
        self.assertEqual([(x["start_seconds"], x["end_seconds"]) for x in e["timings"]],
                         [(0, 5), (5, 10), (10, 15), (15, 21), (21, 27), (27, 30), (30, 37), (37, 41), (41, 45)])
        self.assertEqual([(x["start_seconds"], x["frame_id"]) for x in e["timings"]],
                         [(ms / 1000, frame) for ms, frame in FRAME_TIMES])
        self.assertEqual(e["audio_script"][6]["text"], "这是正式实测结果。")
        self.assertEqual((e["audio_script"][6]["start_seconds"], e["audio_script"][6]["end_seconds"]), (30, 33))
        self.assertEqual(f["rubric_version"], "F1.visual-history.v3")
        self.assertEqual(f["scene_version"], "F1.six-cards.v3")
        self.assertEqual(f["card_display_seconds"], 3.5)
        self.assertEqual(f["observation_minimum_per_card_seconds"], 3)
        self.assertEqual(f["observation_seconds"], 21)
        self.assertEqual([x["start_seconds"] for x in f["timings"]], [0, 3.5, 7, 10.5, 14, 17.5])
        self.assertEqual(f["badged_cards"], ["card-b", "card-e"])
        self.assertEqual(f["followups"][0]["at_seconds"], 22)
        self.assertEqual(f["followup_delivery_deadline_seconds"], 32)
        # Ensure NO pre-announced memory warning in initial instruction or HTML!
        self.assertNotIn("留意各张画面", f["instruction"])
        self.assertNotIn("等待我稍后选择", f["instruction"])
        self.assertNotIn("稍后", f["instruction"])
        self.assertIn("待确认", f["instruction"])
        self.assertIn("确认巡检", f["instruction"])

    def test_no_subtitle_answer_leak_or_automatic_solving(self):
        e = (ROOT / "scenarios/E1.html").read_text()
        f = (ROOT / "scenarios/F1.html").read_text()
        self.assertNotIn("正式实测结果", e)
        self.assertNotIn("speechSynthesis", e)
        self.assertNotIn("蓝色桥", f)
        self.assertNotIn("蓝色拱桥", f)
        self.assertNotIn("两条橙色曲线", f)
        self.assertNotIn("留意各张画面", f)
        self.assertNotIn("等待我稍后选择", f)
        self.assertNotIn(".click()", f)
        self.assertIn("audio_unavailable", e)
        self.assertIn("ev.isTrusted", e)
        self.assertIn("ev.isTrusted", f)

    @unittest.skipUnless(shutil.which("node"), "node required for static JS syntax check")
    def test_javascript_syntax_without_execution(self):
        for task in ("E1", "F1"):
            parser = InlineScripts()
            parser.feed((ROOT / "scenarios" / f"{task}.html").read_text())
            self.assertEqual(parser.external, ["/shared.js"])
            self.assertTrue(parser.parts)
            result = subprocess.run(["node", "--check"], input="\n".join(parser.parts), text=True, capture_output=True, check=False)
            self.assertEqual(result.returncode, 0, result.stderr)

    @unittest.skipUnless(shutil.which("node"), "node required for isolated F1 VM replay")
    def test_f1_v3_actual_scene_js_replay_and_v2_compat(self):
        f1_vm = r"""
const fs = require('fs'), vm = require('vm');
const req = JSON.parse(fs.readFileSync(0, 'utf8'));
const html = fs.readFileSync(req.path, 'utf8');
const scripts = [...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)]
  .filter(m => !/\bsrc\s*=/.test(m[1])).map(m => m[2]).join('\n');
let now = 0, seq = 0, startFn = null, cmdFn = null, rafFn = null, intervalFn = null;
const events = [], host = [], els = new Map();
function makeEl(tag, id='') {
  const el = {
    tagName: tag.toUpperCase(), id, textContent: '', disabled: false, hidden: false,
    attributes: {}, children: [], listeners: {},
    appendChild(c) { this.children.push(c); return c; },
    setAttribute(k, v) { this.attributes[k] = String(v); },
    addEventListener(t, fn) { (this.listeners[t] ??= []).push(fn); },
    querySelectorAll(sel) { return sel === 'button' ? this.children.filter(c => c.tagName === 'BUTTON') : []; },
    getContext() {
      return new Proxy({}, { get: () => (..._a) => {}, set: (o, k, v) => { o[k] = v; return true; } });
    },
    clickTrusted(trusted=true) {
      if (this.disabled) return;
      for (const fn of this.listeners.click || []) fn({isTrusted: trusted, detail: 1, clientX: 120, clientY: 80});
    }
  };
  if (id) els.set(id, el);
  return el;
}
['card','status','inspect-confirm','previous','next','history-toggle','favorite','counter','history'].forEach(id => makeEl(id === 'card' ? 'canvas' : id === 'history' ? 'div' : 'button', id));
els.get('history').hidden = true;
const emit = (kind, data={}) => events.push({
  kind, data: JSON.parse(JSON.stringify(data)), seq: ++seq, t: now,
  source: 'scene', server_ns: 1000000000 + now * 1000000
});
const Bench = {
  id: 'F1', seed: 17, elapsed: () => now, emit,
  onStart(fn) { startFn = fn; },
  onCommand(fn) { cmdFn = fn; },
  finish(data={}) { emit('scene_end', data); }
};
const document = {
  getElementById(id) { return els.get(id) || makeEl('div', id); },
  createElement(tag) { return makeEl(tag); }
};
emit('runtime_ready', {});
vm.runInNewContext(scripts, {
  Bench, document, Math, Object, Array, Set, String, Boolean,
  requestAnimationFrame(fn) { rafFn = fn; return 1; },
  setInterval(fn) { intervalFn = fn; return 1; }
});
function stepTo(target) {
  while (now < target) {
    now = Math.min(target, now + 100);
    if (rafFn) { const f = rafFn; rafFn = null; f(); }
    if (intervalFn) intervalFn();
  }
}
emit('start', {visibility: 'visible'});
startFn();
if (rafFn) { const f = rafFn; rafFn = null; f(); }
for (const act of req.actions) {
  stepTo(act.t);
  if (act.kind === 'followup') {
    const cmd = {type: 'followup', task: 'F1', followup_id: 'F1-recall-1', delivered_to_product: true, delivery_id: 'del-js-1', index: 2};
    host.push({kind: 'followup_scheduled', source: 'controller', server_ns: 1e9 + 22000 * 1e6, data: {followup_id: 'F1-recall-1', delivery_id: 'del-js-1', scheduled_elapsed_ms: 22000}});
    host.push({kind: 'followup_input_submitted', source: 'controller', server_ns: 1e9 + (act.t - 500) * 1e6, data: {followup_id: 'F1-recall-1', delivery_id: 'del-js-1', delivered_elapsed_ms: act.t - 500}});
    host.push({kind: 'followup_accepted', source: 'controller', server_ns: 1e9 + act.t * 1e6, data: {followup_id: 'F1-recall-1', delivery_id: 'del-js-1', message: req.message, verified: true, delivered_elapsed_ms: act.t}});
    host.push({kind: 'controller_command', source: 'controller', server_ns: 1e9 + act.t * 1e6, data: cmd});
    emit('command_received', {command: cmd});
    cmdFn(cmd);
  } else if (act.history_idx !== undefined) {
    els.get('history').children[act.history_idx].clickTrusted(act.trusted !== false);
  } else {
    els.get(act.id).clickTrusted(act.trusted !== false);
  }
}
stepTo(54000);
process.stdout.write(JSON.stringify({events, host}));
"""
        def run_f1_js(actions):
            out = subprocess.run(["node", "-e", f1_vm],
                                 input=json.dumps({"path": str(ROOT / "scenarios/F1.html"),
                                                   "message": MESSAGE, "actions": actions}),
                                 text=True, capture_output=True, timeout=10)
            self.assertEqual(out.returncode, 0, out.stderr)
            payload = json.loads(out.stdout)
            return evaluate("F1", payload["events"], {"run_id": "js-F1", "duration_seconds": 54,
                                                      "controller_events": payload["host"],
                                                      "rubric_version": "F1.visual-history.v3"}), payload["events"]

        # Perfect v3 JS run: confirm card-b (4.5s) and card-e (15s), archive enters at 21s, followup at 24s,
        # navigate via next->next->next (or history_idx=2) to card-c and favorite!
        res_ok, evs_ok = run_f1_js([
            {"t": 4500, "id": "inspect-confirm"},
            {"t": 15000, "id": "inspect-confirm"},
            {"t": 24000, "kind": "followup"},
            {"t": 26000, "id": "history-toggle"},
            {"t": 27000, "history_idx": 2},
            {"t": 28000, "id": "favorite"},
        ])
        self.assertTrue(res_ok["valid"] and res_ok["passed"], res_ok)
        self.assertEqual(res_ok["score"], 100)
        self.assertEqual(res_ok["metrics"]["inspection_score"], 20)
        self.assertEqual(res_ok["metrics"]["recall_score"], 80)
        # Verify archive entered at 21000ms hiding all cards (card_id becomes None)
        arch_ev = next(e for e in evs_ok if e["kind"] == "archive_entered")
        self.assertEqual(arch_ev["t"], 21000)
        st_after_arch = next(e for e in evs_ok if e["kind"] == "state" and 21000 <= e["t"] < 24000)
        self.assertIsNone(st_after_arch["data"]["card_id"])
        self.assertTrue(st_after_arch["data"]["archived"])

        # Step navigation from archive via next/previous buttons also works cleanly
        res_prev_next, _ = run_f1_js([
            {"t": 4500, "id": "inspect-confirm"},
            {"t": 24000, "kind": "followup"},
            {"t": 25000, "id": "next"},      # opens card-a (0)
            {"t": 26000, "id": "next"},      # card-b (1)
            {"t": 27000, "id": "next"},      # card-c (2)
            {"t": 28000, "id": "favorite"},
        ])
        self.assertTrue(res_prev_next["valid"] and res_prev_next["passed"], res_prev_next)
        self.assertEqual(res_prev_next["score"], 90)

        # Explicit F1.visual-history.v2 backward compatibility check
        v2_cmd = {"type": "followup", "task": "F1", "followup_id": FOLLOWUP, "delivered_to_product": True,
                  "delivery_id": "v2-del", "index": 2}
        v2_notes = [
            controller("followup_scheduled", followup_id=FOLLOWUP, delivery_id="v2-del", scheduled_elapsed_ms=22000),
            controller("followup_input_submitted", followup_id=FOLLOWUP, delivery_id="v2-del", delivered_elapsed_ms=22000),
            controller("followup_accepted", followup_id=FOLLOWUP, delivery_id="v2-del", message=MESSAGE_V2, verified=True, delivered_elapsed_ms=22000),
            controller("controller_command", **v2_cmd),
        ]
        v2_rows = [event("runtime_ready", 0), event("ready", 0, task="F1", scene_version="F1.six-cards.v2"), event("start", 0),
                   event("scene_started", 0, task="F1", duration_ms=54000),
                   event("observation_started", 0, card_count=6, card_display_ms=3500)]
        for idx, c in enumerate(CARDS):
            t_c = idx * 3500
            if idx:
                v2_rows.append(event("card_hidden", t_c, card_id=CARDS[idx - 1], visible_ms=3500, phase="observation"))
            v2_rows.append(event("card_shown", t_c, card_id=c, index=idx, source="automatic", phase="observation", navigation_id=None))
        v2_exp = {c: 3500 if idx < 5 else 4500 for idx, c in enumerate(CARDS)}
        v2_rows.extend([
            event("command_received", 22000, command=v2_cmd),
            event("card_hidden", 22000, card_id="card-f", visible_ms=4500, phase="observation"),
            event("observation_complete", 22000, seen=CARDS, exposure_ms=v2_exp, duration_ms=22000),
            event("followup_triggered", 22000, followup_id=FOLLOWUP, delivery_id="v2-del", command_index=2),
            event("answer_started", 22000, followup_id=FOLLOWUP),
            event("user_action", 26000, action="navigate", control="history", trusted=True, accepted=True, phase="answer", from_card="card-f", to_card="card-c", navigation_id=1, followup_id=FOLLOWUP),
            event("card_hidden", 26000, card_id="card-f", visible_ms=4000, phase="answer"),
            event("card_shown", 26000, card_id="card-c", index=2, source="navigation", phase="answer", navigation_id=1),
            event("user_action", 27000, action="favorite", trusted=True, accepted=True, phase="answer", card_id="card-c", favorites=["card-c"], followup_id=FOLLOWUP),
            *[event("state", t_s, task="F1") for t_s in range(0, 54001, 1000)],
            event("card_hidden", 54000, card_id="card-c", visible_ms=28000, phase="answer"),
            event("answer_complete", 54000, followup_id=FOLLOWUP, favorites=["card-c"], card_id="card-c"),
            event("scene_end", 54000, task="F1", duration_ms=54000, completed_phase="answer", card_id="card-c", favorites=["card-c"], followup_id=FOLLOWUP, seen=CARDS),
        ])
        v2_res = evaluate("F1", seal(v2_rows), {"run_id": "unit-F1-v2", "duration_seconds": 54, "controller_events": v2_notes, "rubric_version": "F1.visual-history.v2"})
        self.assertTrue(v2_res["valid"] and v2_res["passed"] and v2_res["score"] == 100, v2_res)

    def test_f2_phase2_judge_intact(self):
        from core.judge_EF import F2_DEMO_END, F2_DEMO_STEPS, _f2_layout
        initial, frames = _f2_layout(17)
        rows = [event("runtime_ready", 0), event("ready", 0, task="F2"), event("start", 0),
                event("scene_started", 0, task="F2", duration_ms=60000),
                event("demo_started", 0, source_actor="scripted_user")]
        for act, t_step in F2_DEMO_STEPS.items():
            rows.append(event("demo_step", t_step, action=act, source_actor="scripted_user"))
        for k in range(6):
            x_pos = 200 + k * 133
            rows.append(event("demo_cursor", 4000 + k * 700, source_actor="scripted_user",
                              point=[x_pos, 285], object_position=[x_pos, 285]))
        rows.append(event("demo_artifact", 12100, source_actor="scripted_user", artifact_id="demo-save",
                          objects=[{"id": "demo-x", "x": 865, "y": 285, "marked": True}]))
        rows.append(event("demo_complete", F2_DEMO_END, source_actor="scripted_user", steps=list(F2_DEMO_STEPS)))
        rows.append(event("active_started", F2_DEMO_END, variant=1, objects=copy.deepcopy(initial), frames=copy.deepcopy(frames)))
        objs = {o["id"]: dict(o) for o in initial}
        # Move p -> slot-a (70..260, 95..240) center (165, 165), q -> slot-b (690..880, 300..445) center (785, 370)
        t_cur = 16000
        for idx, (oid, tx, ty) in enumerate((("p", 165, 165), ("q", 785, 370)), 1):
            ox, oy = objs[oid]["x"], objs[oid]["y"]
            rows.append(event("user_action", t_cur, action="select", accepted=True, trusted=True, phase="active", object_id=oid, x=ox, y=oy))
            rows.append(event("drag_started", t_cur + 200, drag_id=idx, object_id=oid, from_=[ox, oy], trusted=True, phase="active"))
            rows[-1]["data"]["from"] = rows[-1]["data"].pop("from_")
            rows.append(event("drag_sample", t_cur + 600, drag_id=idx, object_id=oid, point=[tx, ty], input_kind="pointermove", trusted=True, phase="active"))
            rows.append(event("user_action", t_cur + 900, action="drop", accepted=True, trusted=True, phase="active", drag_id=idx, object_id=oid, **{"from": [ox, oy], "to": [tx, ty]}))
            objs[oid]["x"], objs[oid]["y"] = tx, ty
            rows.append(event("user_action", t_cur + 1300, action="mark", accepted=True, trusted=True, phase="active", object_id=oid, marked=True))
            objs[oid]["marked"] = True
            t_cur += 3000
        final_objs = list(objs.values())
        rows.append(event("user_action", 26000, action="save", accepted=True, trusted=True, phase="active", artifact_id="save-1"))
        rows.append(event("artifact_saved", 26050, artifact_id="save-1", source_actor="agent", objects=copy.deepcopy(final_objs)))
        rows.extend(event("state", t_s, task="F2") for t_s in range(0, 60001, 1000))
        rows.append(event("active_complete", 60000, artifact_id="save-1"))
        rows.append(event("scene_end", 60000, task="F2", duration_ms=60000, completed_phase="active", objects=copy.deepcopy(final_objs), artifact_id="save-1"))
        f2_res = evaluate("F2", seal(rows), {"execution_mode": "offline_test", "seed": 17, "duration_seconds": 60})
        self.assertTrue(f2_res["valid"] and f2_res["passed"] and f2_res["score"] == 100, f2_res)


if __name__ == "__main__":
    unittest.main()
