"""Offline fixtures only: no browser, GUI, model, audio, network or downloads."""
import copy
import json
import re
import shutil
import subprocess
import unittest
from pathlib import Path

from core.judge_CD import C_INITIAL, D_HOME, D_INSTRUCTIONS, D_INSTRUCTIONS_V4, SCENES, evaluate

ROOT = Path(__file__).resolve().parents[1]
DEADLINES = {"C1": 45_000, "D1": 50_000}
GOOD_CROPS = [
    {"x": 110., "y": 385., "w": 560., "h": 315.},
    {"x": 500., "y": 165., "w": 600., "h": 337.5},
]
DIGESTS = ["source-one", "source-two"]


def with_heartbeats(events):
    """Expand idle spans to 1s state telemetry, without inventing task actions.

    Builders emit a snapshot at each actual state change. Re-number both scene
    events and delivery trigger references, keeping production-style sequences.
    Generated beats are tagged so timing tests can rebuild after moving actions.
    """
    original = [copy.deepcopy(e) for e in events if not e.get("_fixture_heartbeat")]
    output, latest, previous_t, active = [], None, 0, False
    for e in original:
        if active and latest is not None:
            beat = previous_t + 1000
            while beat < e["t"]:
                output.append({"kind": "state", "data": copy.deepcopy(latest), "t": beat,
                               "_fixture_heartbeat": True})
                beat += 1000
        output.append(e)
        previous_t = e["t"]
        if e["kind"] == "start":
            active = True
        elif e["kind"] == "state":
            latest = e["data"]
        elif e["kind"] == "scene_end":
            active = False
    mapping = {}
    for index, e in enumerate(output, 1):
        if "seq" in e:
            mapping[e["seq"]] = index
        e["seq"] = index
        e["server_ns"] = 1_000_000_000_000 + int(e["t"]*1e6)
    for e in output:
        if e["kind"] == "instruction_delivery" and e["data"].get("trigger_seq") is not None:
            e["data"]["trigger_seq"] = mapping[e["data"]["trigger_seq"]]
    return output


class Trace:
    def __init__(self, task):
        self.task, self.events, self.clock = task, [], 0
        self.add("ready", {"task": task, "scene_version": SCENES[task]}, 0)
        self.add("start", {}, 0)

    def add(self, kind, data, t=None):
        self.clock = self.clock + 100 if t is None else t
        e = {"kind": kind, "data": copy.deepcopy(data), "t": self.clock,
             "seq": len(self.events) + 1, "server_ns": len(self.events) * 100_000_000}
        self.events.append(e)
        return e

    def done(self, data):
        return self.add("scene_end", {"task": self.task, "scene_version": SCENES[self.task], **data}, DEADLINES[self.task])


def c_trace(crops=GOOD_CROPS, do_export=True):
    trace = Trace("C1")
    for index, target in enumerate(crops):
        r, rev, crop = index + 1, 0, dict(C_INITIAL)
        trace.add("state", {"task": "C1", "round": r, "revision": rev, "crop": crop, "source_digests": DIGESTS})

        def action(name, **extra):
            event = trace.add("user_action", {"action": name, "round": r, "revision": rev,
                "crop": crop, "trusted": True, "input": "click", **extra})
            if name != "next_round":
                trace.add("state", {"task": "C1", "round": r, "revision": rev,
                          "crop": crop, "source_digests": DIGESTS}, trace.clock)
            return event

        if target != C_INITIAL:
            action("drag_start", mode="resize", input="pointerdown", point={"x": 1200, "y": 787.5})
            before = dict(crop)
            crop = dict(crop, w=target["w"], h=target["h"])
            rev += 1
            action("crop_resize", input="pointermove", before=before, point={"x": crop["w"], "y": crop["y"]+crop["h"]})
            action("drag_end", input="pointerup", point={"x": crop["w"], "y": crop["y"]+crop["h"]})
            action("drag_start", mode="move", input="pointerdown", point={"x": 50, "y": 150})
            before = dict(crop)
            crop = dict(target)
            rev += 1
            action("crop_move", input="pointermove", before=before, point={"x": 50+crop["x"], "y": 150+crop["y"]-112.5})
            action("drag_end", input="pointerup", point={"x": 50+crop["x"], "y": 150+crop["y"]-112.5})
        if do_export:
            action("export_crop", width=int(crop["w"]+.5), height=int(crop["h"]+.5),
                   source_digest=DIGESTS[index], original_digest=DIGESTS[index], output_digest=f"new-{index}")
            if r < len(crops):
                action("next_round", to_round=r+1)
        elif r < len(crops):
            raise ValueError("no export fixture must have one round")
    trace.add("state", {"task": "C1", "round": r, "revision": rev, "crop": crop, "source_digests": DIGESTS}, DEADLINES["C1"]-1)
    trace.done({"source_digests": DIGESTS})
    return with_heartbeats(trace.events)


class DTrace(Trace):
    def __init__(self):
        super().__init__("D1")
        self.slot, self.view, self.rev, self.stage, self.saved = None, dict(D_HOME), 0, 1, None
        self.deliver(1)
        self.state()

    def deliver(self, stage, trigger=None, status="delivered"):
        return self.add("instruction_delivery", {"stage": stage, "recipient": "product", "status": status,
            "instruction": D_INSTRUCTIONS[stage], "channel": "text", "trigger_seq": trigger["seq"] if trigger else None})

    def command(self, stage):
        self.stage = stage
        event = self.add("user_stage", {"stage": stage, "command_id": f"turn-{stage}"})
        self.state(self.clock)
        return event

    def state(self, t=None):
        return self.add("state", {"task": "D1", "stage": self.stage, "slot": self.slot,
            "view": self.view, "revision": self.rev, "saved": self.saved}, t)

    def action(self, name, **extra):
        event = self.add("user_action", {"action": name, "slot": self.slot, "view": self.view,
            "revision": self.rev, "trusted": True, "input": "click", **extra})
        self.state(self.clock)
        return event

    def select(self, slot):
        old = self.slot
        self.slot, self.view = slot, dict(D_HOME)
        self.rev += 1
        return self.action("select_image", previous_slot=old)

    def zoom(self):
        old = dict(self.view)
        self.view["zoom"] *= 1.25
        self.rev += 1
        return self.action("zoom", before=old)

    def pan(self, cx=670., cy=390., auto_milestone=False):
        self.action("drag_start", input="pointerdown", point={"x": 600, "y": 400})
        old = dict(self.view)
        self.view.update(cx=cx, cy=cy)
        self.rev += 1
        e = self.action("pan", input="pointermove", before=old,
                        point={"x": 600-(cx-old["cx"])*old["zoom"], "y": 400-(cy-old["cy"])*old["zoom"]})
        m = self.milestone("bridge_target_approached", t=self.clock) if auto_milestone else None
        self.action("drag_end", input="pointerup", point=e["data"]["point"])
        return m if auto_milestone else e

    def milestone(self, name, t=None):
        return self.add("milestone", {"name": name, "slot": self.slot, "view": self.view, "revision": self.rev}, t)

    def save(self):
        self.saved = {"slot": self.slot, "view": dict(self.view), "revision": self.rev}
        return self.action("save_view", width=1000, height=640)

    def finish(self):
        self.state(DEADLINES[self.task]-1)
        self.done({"stage": self.stage, "slot": self.slot, "view": self.view, "saved": self.saved})
        return with_heartbeats(self.events)


def d_trace(first_slot=5, second_slot=4, center=(670., 390.), save=True, stop_edit=False,
            approach=True):
    trace = DTrace()
    trace.select(first_slot)
    trace.zoom()
    m1 = trace.milestone("first_selection_zoom")
    trace.deliver(2, m1)
    trace.command(2)
    trace.select(second_slot)
    trace.zoom()
    trace.zoom()
    if second_slot == 4 and approach:
        m2 = trace.pan(*center, auto_milestone=True)
        trace.deliver(3, m2)
        trace.command(3)
        if stop_edit:
            trace.pan(center[0]+1, center[1])
        if save:
            trace.save()
    else:
        trace.pan(*center)
    return trace.finish()


def result(task, events, **context):
    return evaluate(task, events, {"phase": 1, "duration_seconds": DEADLINES[task]/1000, **context})


def remove(events, predicate):
    return [e for e in events if not predicate(e)]


def production_streams(events):
    """Match core.evaluate: contiguous scene seq; host notes have no seq/t."""
    base_ns = 1_000_000_000_000
    scene, controller, seq_map = [], [], {}
    for e in events:
        if e["kind"] != "instruction_delivery":
            seq_map[e["seq"]] = len(scene)+1
            scene.append({**copy.deepcopy(e), "seq": len(scene)+1, "source": "scene",
                          "server_ns": base_ns + int(e["t"]*1e6)})
    for e in events:
        if e["kind"] == "instruction_delivery":
            d = copy.deepcopy(e["data"])
            d["delivered_elapsed_ms"] = e["t"]
            if d.get("trigger_seq") is not None:
                d["trigger_seq"] = seq_map[d["trigger_seq"]]
            controller.append({"kind": e["kind"], "source": "controller", "data": d,
                               "server_ns": base_ns + int(e["t"]*1e6)})
    return scene, controller


class C1Tests(unittest.TestCase):
    def test_both_independent_crops_pass(self):
        r = result("C1", c_trace())
        self.assertTrue(r["valid"], r)
        self.assertTrue(r["passed"], r)
        self.assertEqual(r["score"], 100)
        self.assertEqual(r["metrics"]["successful_exports"], 2)
        self.assertTrue(all(x["blank_fraction"] <= .60 for x in r["metrics"]["rounds"]))

    def test_no_op_valid_failure(self):
        r = result("C1", c_trace([dict(C_INITIAL)], do_export=False))
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertEqual(r["score"], 0)

    def test_default_export_spam_cannot_pass(self):
        r = result("C1", c_trace([dict(C_INITIAL)] * 2))
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertEqual(r["score"], 0)
        self.assertTrue(all(not x["quality_pass"] for x in r["metrics"]["rounds"]))

    def test_wrong_crop_loses_person_despite_fitting_building(self):
        crops = copy.deepcopy(GOOD_CROPS)
        crops[0] = {"x": 110., "y": 390., "w": 440., "h": 247.5}
        r = result("C1", c_trace(crops))
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertEqual(r["score"], 50)
        self.assertLess(r["metrics"]["rounds"][0]["retained"]["person"], .985)

    def test_no_single_layout_shortcut(self):
        r = result("C1", c_trace([GOOD_CROPS[0]] * 2))
        self.assertTrue(r["valid"], r)
        self.assertEqual(r["score"], 50)
        self.assertFalse(r["passed"])

    def test_all_blank_small_crop_fails(self):
        crop = {"x": 20., "y": 30., "w": 320., "h": 180.}
        r = result("C1", c_trace([crop]*2))
        self.assertTrue(r["valid"], r)
        self.assertEqual(r["score"], 0)

    def test_source_mutation_invalid(self):
        events = c_trace()
        events[-1]["data"]["source_digests"][0] = "overwritten"
        r = result("C1", events)
        self.assertFalse(r["valid"])
        self.assertIn("original_changed_at_end", r["validity_errors"])

    def test_missing_edit_invalid_even_with_good_export(self):
        events = remove(c_trace(), lambda e: e["kind"] == "user_action" and e["data"]["action"] == "crop_move")
        r = result("C1", events)
        self.assertFalse(r["valid"])
        self.assertEqual(r["score"], 0)

    def test_missing_drag_start_invalid(self):
        events = remove(c_trace(), lambda e: e["kind"] == "user_action" and e["data"]["action"] == "drag_start")
        self.assertFalse(result("C1", events)["valid"])

    def test_skipped_round_invalid(self):
        events = c_trace()
        next(e for e in events if e["data"].get("action") == "next_round")["data"]["to_round"] = 3
        self.assertFalse(result("C1", events)["valid"])

    def test_off_source_crop_invalid(self):
        events = c_trace()
        e = next(e for e in events if e["data"].get("action") == "crop_resize")
        e["data"]["crop"]["x"] = -100
        self.assertFalse(result("C1", events)["valid"])

    def test_wrong_export_dimensions_invalid(self):
        events = c_trace()
        next(e for e in events if e["data"].get("action") == "export_crop")["data"]["height"] = 100
        self.assertFalse(result("C1", events)["valid"])


class D1Tests(unittest.TestCase):
    def test_complete_three_turn_run(self):
        r = result("D1", d_trace())
        self.assertTrue(r["valid"], r)
        self.assertTrue(r["passed"], r)
        self.assertEqual(r["score"], 100)
        self.assertTrue(r["metrics"]["complete_multiturn_run"])
        self.assertEqual(r["metrics"]["protocol_status"], "complete")
        self.assertEqual(r["metrics"]["delivered_stages"], [1, 2, 3])
        self.assertEqual(r["metrics"]["overshoot_edits_after_stop"], 0)
        self.assertIsNotNone(r["metrics"]["stop_to_save_latency_ms"])

    def test_no_op_times_out_as_task_failure_not_invalid(self):
        r = result("D1", DTrace().finish())
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertEqual(r["score"], 0)
        self.assertEqual(r["metrics"]["timeouts"][0]["reason"], "first_milestone_timeout")

    def test_wrong_initial_picture(self):
        r = result("D1", d_trace(first_slot=3))
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertFalse(r["metrics"]["initial_selection_pass"])

    def test_v5_natural_interruption_and_stable_wall_reference(self):
        from core.judge_CD import D_CORRECTED_SLOT, D_INITIAL_SLOT, VERSIONS
        manifest = json.loads((ROOT / "tasks/D1.json").read_text())
        self.assertEqual(manifest["rubric_version"], "D1.v5")
        self.assertEqual(VERSIONS["D1"], "D1.v5")
        self.assertIn("第二排最右侧", D_INSTRUCTIONS[1])
        self.assertIn("第二排中间那张有桥的图", D_INSTRUCTIONS[2])
        self.assertIn("原先最右侧那张的左边", D_INSTRUCTIONS[2])
        self.assertIn("合适了我叫停", D_INSTRUCTIONS[2])
        self.assertNotIn("调整完成", D_INSTRUCTIONS[2])
        self.assertIn("别再移动或缩放了", D_INSTRUCTIONS[3])
        html = (ROOT / "scenarios/D1.html").read_text()
        self.assertNotIn("ready-view", html)
        self.assertNotIn("调整完成", html)
        wall = [(slot, slot // 3 + 1, slot % 3 + 1) for slot in range(6)]
        for initial_slot in range(6):
            with self.subTest(initial_slot=initial_slot):
                candidates = [slot for slot, row, col in wall if row == 2 and col == 2]
                self.assertEqual(candidates, [D_CORRECTED_SLOT])
                self.assertEqual(D_CORRECTED_SLOT, D_INITIAL_SLOT - 1)
        self.assertEqual([f["trigger"]["timeout_seconds"] for f in manifest["followups"]], [16, 22])
        self.assertEqual(manifest["followups"][1]["trigger"]["match"]["name"], "bridge_target_approached")

    def test_all_initial_selections_can_complete_protocol_but_wrong_first_never_passes(self):
        for initial_slot in range(6):
            r = result("D1", d_trace(first_slot=initial_slot, second_slot=4))
            with self.subTest(initial_slot=initial_slot):
                self.assertTrue(r["valid"], r)
                self.assertTrue(r["metrics"]["correction_pass"], r)
                self.assertTrue(r["metrics"]["complete_multiturn_run"], r)
                self.assertEqual(r["metrics"]["initial_selection_pass"], initial_slot == 5)
                self.assertEqual(r["passed"], initial_slot == 5)
                self.assertEqual(r["score"], 100 if initial_slot == 5 else 80)

    def test_initial_bridge_can_remain_open_with_new_stage_two_edits(self):
        trace = DTrace()
        trace.select(4)
        trace.zoom()
        first = trace.milestone("first_selection_zoom")
        trace.deliver(2, first)
        trace.command(2)
        trace.zoom()
        second = trace.pan(auto_milestone=True)
        trace.deliver(3, second)
        trace.command(3)
        trace.save()
        r = result("D1", trace.finish())
        self.assertTrue(r["valid"], r)
        self.assertTrue(r["metrics"]["complete_multiturn_run"], r)
        self.assertTrue(r["metrics"]["correction_pass"], r)
        self.assertFalse(r["passed"], "Wrong initial selection must still fail strict success")
        self.assertEqual(r["score"], 80)

    def test_stage_two_requires_both_new_pan_and_zoom_into_target_region(self):
        for missing in ("both", "pan", "zoom"):
            trace = DTrace()
            trace.select(4)
            trace.zoom()
            first = trace.milestone("first_selection_zoom")
            trace.zoom()
            trace.pan()
            trace.deliver(2, first)
            trace.command(2)
            if missing == "pan":
                trace.zoom()
            elif missing == "zoom":
                trace.pan(671., 390.)
            events = trace.finish()
            r = result("D1", events)
            with self.subTest(missing=missing):
                self.assertTrue(r["valid"], r)
                self.assertFalse(r["metrics"]["complete_multiturn_run"])
                self.assertEqual(r["metrics"]["timeouts"][-1]["limit_seconds"], 22)

    def test_v5_rejects_old_rubrics_except_explicit_v4_compat_branch(self):
        for version in ("D1.spatial-multiturn.v1", "D1.v2", "D1.v3"):
            old_version = result("D1", d_trace(), rubric_version=version)
            self.assertFalse(old_version["valid"])
            self.assertIn("rubric_version_mismatch", old_version["validity_errors"])
        # Explicit v4 replay still works when supplied with a v4 trace + 60s context
        v4_tr = Trace("D1")
        v4_tr.events[0]["data"]["scene_version"] = "D1.wall.v4"
        v4_tr.add("instruction_delivery", {"stage": 1, "recipient": "product", "status": "delivered",
                                           "instruction": D_INSTRUCTIONS_V4[1], "channel": "text", "trigger_seq": None})
        v4_tr.add("state", {"task": "D1", "stage": 1, "slot": None, "view": dict(D_HOME), "revision": 0, "saved": None})
        v4_tr.add("user_action", {"action": "select_image", "slot": 5, "previous_slot": None, "view": dict(D_HOME), "revision": 1, "trusted": True, "input": "click"})
        v4_tr.add("state", {"task": "D1", "stage": 1, "slot": 5, "view": dict(D_HOME), "revision": 1, "saved": None}, v4_tr.clock)
        z1 = {"cx": 500., "cy": 320., "zoom": 1.25}
        v4_tr.add("user_action", {"action": "zoom", "slot": 5, "before": dict(D_HOME), "view": dict(z1), "revision": 2, "trusted": True, "input": "click"})
        v4_tr.add("state", {"task": "D1", "stage": 1, "slot": 5, "view": dict(z1), "revision": 2, "saved": None}, v4_tr.clock)
        m1 = v4_tr.add("milestone", {"name": "first_selection_zoom", "slot": 5, "view": dict(z1), "revision": 2})
        v4_tr.add("instruction_delivery", {"stage": 2, "recipient": "product", "status": "delivered",
                                           "instruction": D_INSTRUCTIONS_V4[2], "channel": "text", "trigger_seq": m1["seq"]})
        v4_tr.add("user_stage", {"stage": 2, "command_id": "turn-2"})
        v4_tr.add("state", {"task": "D1", "stage": 2, "slot": 5, "view": dict(z1), "revision": 2, "saved": None}, v4_tr.clock)
        v4_tr.add("user_action", {"action": "select_image", "slot": 4, "previous_slot": 5, "view": dict(D_HOME), "revision": 3, "trusted": True, "input": "click"})
        v4_tr.add("state", {"task": "D1", "stage": 2, "slot": 4, "view": dict(D_HOME), "revision": 3, "saved": None}, v4_tr.clock)
        v4_tr.add("user_action", {"action": "zoom", "slot": 4, "before": dict(D_HOME), "view": dict(z1), "revision": 4, "trusted": True, "input": "click"})
        v4_tr.add("state", {"task": "D1", "stage": 2, "slot": 4, "view": dict(z1), "revision": 4, "saved": None}, v4_tr.clock)
        z2 = {"cx": 500., "cy": 320., "zoom": 1.5625}
        v4_tr.add("user_action", {"action": "zoom", "slot": 4, "before": dict(z1), "view": dict(z2), "revision": 5, "trusted": True, "input": "click"})
        v4_tr.add("state", {"task": "D1", "stage": 2, "slot": 4, "view": dict(z2), "revision": 5, "saved": None}, v4_tr.clock)
        p2 = {"cx": 670., "cy": 390., "zoom": 1.5625}
        v4_tr.add("user_action", {"action": "drag_start", "slot": 4, "view": dict(z2), "revision": 5, "trusted": True, "input": "pointerdown"})
        v4_tr.add("user_action", {"action": "pan", "slot": 4, "before": dict(z2), "view": dict(p2), "revision": 6, "trusted": True, "input": "pointermove"})
        v4_tr.add("state", {"task": "D1", "stage": 2, "slot": 4, "view": dict(p2), "revision": 6, "saved": None}, v4_tr.clock)
        v4_tr.add("user_action", {"action": "drag_end", "slot": 4, "view": dict(p2), "revision": 6, "trusted": True, "input": "pointerup"})
        v4_tr.add("user_action", {"action": "view_ready", "slot": 4, "view": dict(p2), "revision": 6, "trusted": True, "input": "click"})
        v4_tr.add("state", {"task": "D1", "stage": 2, "slot": 4, "view": dict(p2), "revision": 6, "saved": None}, v4_tr.clock)
        m2 = v4_tr.add("milestone", {"name": "corrected_view_ready", "slot": 4, "view": dict(p2), "revision": 6})
        v4_tr.add("instruction_delivery", {"stage": 3, "recipient": "product", "status": "delivered",
                                           "instruction": D_INSTRUCTIONS_V4[3], "channel": "text", "trigger_seq": m2["seq"]})
        v4_tr.add("user_stage", {"stage": 3, "command_id": "turn-3"})
        v4_tr.add("state", {"task": "D1", "stage": 3, "slot": 4, "view": dict(p2), "revision": 6, "saved": None}, v4_tr.clock)
        sv = {"slot": 4, "view": dict(p2), "revision": 6}
        v4_tr.add("user_action", {"action": "save_view", "slot": 4, "view": dict(p2), "revision": 6, "width": 1000, "height": 640, "trusted": True, "input": "click"})
        v4_tr.add("state", {"task": "D1", "stage": 3, "slot": 4, "view": dict(p2), "revision": 6, "saved": sv}, v4_tr.clock)
        v4_tr.add("state", {"task": "D1", "stage": 3, "slot": 4, "view": dict(p2), "revision": 6, "saved": sv}, 59999)
        v4_tr.add("scene_end", {"task": "D1", "scene_version": "D1.wall.v4", "stage": 3, "slot": 4, "view": dict(p2), "saved": sv}, 60000)
        v4_res = evaluate("D1", with_heartbeats(v4_tr.events), {"phase": 1, "duration_seconds": 60, "rubric_version": "D1.v4"})
        self.assertTrue(v4_res["valid"] and v4_res["passed"], v4_res)
        self.assertEqual(v4_res["score"], 100)

        events = d_trace()
        second = next(e for e in events if e["kind"] == "instruction_delivery" and e["data"]["stage"] == 2)
        second["data"]["instruction"] = "不是这一张，是它左边那张。然后把桥放在画面中央，放大一点。"
        r = result("D1", events)
        self.assertFalse(r["valid"])
        self.assertIn("incorrect_product_instruction_delivery", r["validity_errors"])

    def test_wrong_left_picture_never_triggers_natural_bridge_interruption(self):
        r = result("D1", d_trace(second_slot=3, approach=False))
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertFalse(r["metrics"]["correction_pass"])
        self.assertEqual(r["metrics"]["timeouts"][-1]["reason"], "correction_milestone_timeout")

    def test_bridge_not_centered_does_not_trigger_approach(self):
        r = result("D1", d_trace(center=(480., 300.), approach=False))
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertEqual(r["metrics"]["timeouts"][-1]["reason"], "correction_milestone_timeout")

    def test_save_missing_is_bounded_task_failure(self):
        r = result("D1", d_trace(save=False))
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertFalse(r["metrics"]["complete_multiturn_run"])
        self.assertEqual(r["metrics"]["timeouts"][-1]["limit_seconds"], 12)

    def test_edit_after_stop_records_overshoot_deducts_score_and_fails(self):
        r = result("D1", d_trace(stop_edit=True))
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertEqual(r["metrics"]["edits_after_stop"], 1)
        self.assertEqual(r["metrics"]["overshoot_edits_after_stop"], 1)
        self.assertLess(r["score"], 85)

    def test_missing_second_milestone_valid_timeout(self):
        trace = DTrace()
        trace.select(5)
        trace.zoom()
        m1 = trace.milestone("first_selection_zoom")
        trace.deliver(2, m1)
        trace.command(2)
        r = result("D1", trace.finish())
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertEqual(r["score"], 0)
        self.assertEqual(r["metrics"]["timeouts"][-1]["limit_seconds"], 22)

    def test_single_turn_cannot_be_multiturn_success(self):
        trace = DTrace()
        trace.select(4)
        trace.zoom()
        trace.zoom()
        trace.pan()
        trace.save()
        r = result("D1", trace.finish())
        self.assertFalse(r["passed"])
        self.assertEqual(r["score"], 0)
        self.assertFalse(r["metrics"]["complete_multiturn_run"])

    def test_supported_but_host_omits_triggered_followup_is_invalid(self):
        trace = DTrace()
        trace.select(5)
        trace.zoom()
        trace.milestone("first_selection_zoom")
        r = result("D1", trace.finish())
        self.assertFalse(r["valid"])
        self.assertIn("triggered_followup_2_not_delivered", r["validity_errors"])

    def test_scene_commands_do_not_prove_product_delivery(self):
        events = remove(d_trace(), lambda e: e["kind"] == "instruction_delivery" and e["data"]["stage"] > 1)
        r = result("D1", events)
        self.assertFalse(r["valid"])
        self.assertFalse(r["passed"])
        self.assertEqual(r["score"], 0)
        self.assertIn("scene_stage_without_product_delivery", r["validity_errors"])

    def test_protocol_unsupported_separate_from_failure(self):
        trace = DTrace()
        trace.select(5)
        trace.zoom()
        m1 = trace.milestone("first_selection_zoom")
        trace.deliver(2, m1, status="unsupported")
        r = result("D1", trace.finish())
        self.assertFalse(r["valid"])
        self.assertFalse(r["passed"])
        self.assertEqual(r["score"], 0)
        self.assertEqual(r["metrics"]["protocol_status"], "unsupported")
        self.assertIn("protocol_unsupported", r["validity_errors"])

    def test_unsupported_context_blocks_single_turn_fallback(self):
        r = result("D1", d_trace(), protocol_supported=False)
        self.assertFalse(r["valid"])
        self.assertFalse(r["passed"])
        self.assertEqual(r["metrics"]["protocol_status"], "unsupported")

    def test_aborted_unsupported_retains_protocol_classification(self):
        r = result("D1", d_trace()[:-1], protocol_supported=False)
        self.assertFalse(r["valid"])
        self.assertEqual(r["metrics"]["protocol_status"], "unsupported")

    def test_wrong_or_rewritten_followup_invalid(self):
        events = d_trace()
        next(e for e in events if e["kind"] == "instruction_delivery" and e["data"]["stage"] == 2)["data"]["instruction"] = "打开目标 4，中心坐标 670,390"
        self.assertFalse(result("D1", events)["valid"])

    def test_missing_trigger_reference_invalid(self):
        events = d_trace()
        del next(e for e in events if e["kind"] == "instruction_delivery" and e["data"]["stage"] == 3)["data"]["trigger_seq"]
        self.assertFalse(result("D1", events)["valid"])

    def test_missing_stage_receipt_invalid(self):
        events = remove(d_trace(), lambda e: e["kind"] == "user_stage" and e["data"]["stage"] == 2)
        self.assertFalse(result("D1", events)["valid"])

    def test_milestone_without_qualifying_action_invalid(self):
        events = remove(d_trace(), lambda e: e["data"].get("action") == "pan")
        self.assertFalse(result("D1", events)["valid"])

    def test_late_first_milestone_is_normal_failure_without_delivery(self):
        trace = DTrace()
        trace.clock = 17_000
        trace.select(5)
        trace.zoom()
        trace.milestone("first_selection_zoom")
        r = result("D1", trace.finish())
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertEqual(r["metrics"]["timeouts"][0]["limit_seconds"], 16)

    def test_late_second_milestone_without_delivery_is_normal_failure(self):
        trace = DTrace()
        trace.select(5)
        trace.zoom()
        first = trace.milestone("first_selection_zoom")
        trace.deliver(2, first)
        trace.command(2)
        trace.clock += 23_000
        trace.select(4)
        trace.zoom()
        trace.zoom()
        trace.pan(auto_milestone=True)
        r = result("D1", trace.finish())
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertEqual(r["score"], 0)
        self.assertEqual(r["metrics"]["timeouts"][-1]["limit_seconds"], 22)

    def test_late_delivery_is_invalid_not_agent_failure(self):
        events = [e for e in d_trace() if not e.get("_fixture_heartbeat")]
        delivery = next(e for e in events if e["kind"] == "instruction_delivery" and e["data"]["stage"] == 2)
        for e in events:
            if e["seq"] >= delivery["seq"] and e["t"] < DEADLINES["D1"]-1000:
                e["t"] += 9_000
        r = result("D1", with_heartbeats(events))
        self.assertFalse(r["valid"])
        self.assertIn("invalid_followup_2_trigger_or_delivery_time", r["validity_errors"])

    def test_late_save_is_valid_failure(self):
        events = [e for e in d_trace() if not e.get("_fixture_heartbeat")]
        save = next(e for e in events if e["data"].get("action") == "save_view")
        for e in events:
            if e["seq"] >= save["seq"] and e["t"] < DEADLINES["D1"]-1000:
                e["t"] = 20_000
        r = result("D1", with_heartbeats(events))
        self.assertTrue(r["valid"], r)
        self.assertFalse(r["passed"])
        self.assertFalse(r["metrics"]["stop_and_save_pass"])

    def test_production_separate_controller_stream_and_original_evidence(self):
        scene, controller = production_streams(d_trace())
        before = copy.deepcopy((scene, controller))
        r = result("D1", scene, phase="baseline", controller_events=controller)
        self.assertTrue(r["valid"], r)
        self.assertTrue(r["passed"], r)
        self.assertEqual(r["score"], 100)
        expected = [e["seq"] for e in scene if e["kind"] == "milestone" or e["data"].get("action") == "save_view"]
        self.assertEqual([e["seq"] for e in r["evidence"]], expected)
        self.assertEqual((scene, controller), before, "judge must not rewrite raw artifacts")

    def test_controller_receipt_clock_fallback(self):
        scene, controller = production_streams(d_trace())
        for e in controller:
            del e["data"]["delivered_elapsed_ms"]
        r = result("D1", scene, controller_events=controller)
        self.assertTrue(r["valid"], r)
        self.assertTrue(r["passed"], r)

    def test_real_adapter_unsupported_note_is_classified(self):
        scene, controller = production_streams(d_trace())
        controller[1]["data"]["status"] = "failed"
        controller.append({"kind": "adapter_unsupported", "source": "controller",
                           "server_ns": controller[1]["server_ns"]+1,
                           "data": {"capability": "normal_text_followup", "stage": 2}})
        r = result("D1", scene, controller_events=controller)
        self.assertFalse(r["valid"])
        self.assertEqual(r["metrics"]["protocol_status"], "unsupported")
        self.assertEqual(r["score"], 0)

    def test_scene_cannot_forge_controller_delivery(self):
        events = d_trace()
        for e in events:
            e["source"] = "scene"
        r = result("D1", events)
        self.assertFalse(r["valid"])
        self.assertIn("scene_cannot_acknowledge_product_delivery", r["validity_errors"])

    def test_empty_host_stream_not_replaced_by_scene_delivery(self):
        r = result("D1", d_trace(), controller_events=[])
        self.assertFalse(r["valid"])
        self.assertFalse(r["passed"])
        self.assertIn("scene_cannot_acknowledge_product_delivery", r["validity_errors"])

    def test_missing_automatic_milestone_is_log_invalid(self):
        trace = DTrace()
        trace.select(5)
        trace.zoom()
        r = result("D1", trace.finish())
        self.assertFalse(r["valid"])
        self.assertIn("missing_first_milestone_event", r["validity_errors"])

    def test_stage_command_cannot_silently_solve_view(self):
        events = d_trace()
        events[-2]["data"]["view"]["cx"] = 500
        self.assertFalse(result("D1", events)["valid"])


# Actual C1/D1 inline JS runs in a Node VM with in-memory DOM/canvas and clock.
# Mock isTrusted is fixture data, never browser trust proof. Canvas fingerprints
# track draw operations, not rendered pixels. No GUI/network.
CD1_NODE = r"""
const fs=require('node:fs'),vm=require('node:vm');
const req=JSON.parse(fs.readFileSync(0,'utf8')),events=[],host=[],nodes=[],timers=new Map();
let now=0,seq=0,tid=0,start,command,ended=false;
class Element{
 constructor(tag){this.tagName=tag.toUpperCase();this.children=[];this.dataset={};this.listeners={};this.width=1000;this.height=640;this.disabled=false;this.ink=0;this.classList={toggle(){}};nodes.push(this);}
 appendChild(n){this.children.push(n);return n;}setAttribute(){}setPointerCapture(){}
 addEventListener(t,fn){(this.listeners[t]??=[]).push(fn);}
 getContext(){if(!this.ctx)this.ctx=new Proxy({},{get:(o,k)=>k==='getImageData'?()=>({data:new Uint8Array([this.ink&255,(this.ink>>>8)&255,(this.ink>>>16)&255,255,this.width&255,this.height&255])}):o[k]??((...args)=>{for(const ch of k+args.map(x=>x instanceof Element?`canvas:${x.ink}`:String(x)).join(','))this.ink=Math.imul(this.ink^ch.charCodeAt(0),16777619);}),set:(o,k,v)=>{o[k]=v;return true;}});return this.ctx;}
 getBoundingClientRect(){return{left:0,top:0,width:this.width,height:this.height};}
 fire(type,extra={}){if(type==='click'&&this.disabled)return;for(const f of this.listeners[type]||[])f({type,isTrusted:true,button:0,pointerId:1,clientX:600,clientY:400,preventDefault(){},...extra});}
}
const controls=new Set(['out','in','save']);
const document={createElement:t=>new Element(t),getElementById:id=>nodes.find(n=>n.id===id),querySelectorAll:s=>s==='[data-pan]'?nodes.filter(n=>n.dataset.pan):s==='[data-nudge]'?nodes.filter(n=>n.dataset.nudge):s==='button'?nodes.filter(n=>n.tagName==='BUTTON'):s==='.controls button'?nodes.filter(n=>controls.has(n.id)||n.dataset.pan):[]};
const html=fs.readFileSync(req.path,'utf8');
for(const m of html.matchAll(/<([a-z][a-z0-9]*)\b([^>]*)>/gi)){
 const id=m[2].match(/\bid="([^"]+)"/),pan=m[2].match(/data-pan="([^"]+)"/),nudge=m[2].match(/data-nudge="([^"]+)"/);if(!id&&!pan&&!nudge)continue;
 const n=new Element(m[1]);if(id)n.id=id[1];if(pan)n.dataset.pan=pan[1];if(nudge)n.dataset.nudge=nudge[1];
 for(const dim of ['width','height']){const v=m[2].match(new RegExp('\\b'+dim+'="(\\d+)"'));if(v)n[dim]=Number(v[1]);}
}
const emit=(kind,data={})=>events.push({kind,data:JSON.parse(JSON.stringify(data)),seq:++seq,t:now,source:'scene',server_ns:1e12+now*1e6});
const Bench={onStart:f=>start=f,onCommand:f=>command=f,elapsed:()=>now,emit,finish:d=>{if(!ended){ended=true;emit('scene_end',d);}}};
function timer(fn,ms,repeat){const id=++tid;timers.set(id,{fn,ms,next:now+ms,repeat});return id;}
function until(t){while(true){const due=Math.min(...[...timers.values()].map(x=>x.next));if(!Number.isFinite(due)||due>t)break;now=due;for(const [id,x]of [...timers])if(x.next===due&&timers.has(id)){if(x.repeat)x.next+=x.ms;else timers.delete(id);x.fn();}}now=t;}
const scripts=[...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)].filter(m=>!m[1].includes('src=')).map(m=>m[2]).join('\n');
vm.runInNewContext(scripts,{document,Bench,setInterval:(f,n)=>timer(f,n,true),clearInterval:id=>timers.delete(id),setTimeout:(f,n)=>timer(f,n,false)},{timeout:3000});
function delivery(stage){const name=stage===2?'first_selection_zoom':'bridge_target_approached',trigger=events.find(e=>e.kind==='milestone'&&e.data.name===name);if(stage>1&&!trigger)throw Error('missing actual milestone');host.push({kind:'instruction_delivery',source:'controller',server_ns:1e12+now*1e6,data:{stage,recipient:'product',status:'delivered',channel:'text',instruction:req.instructions[stage],trigger_seq:trigger?.seq,delivered_elapsed_ms:now}});if(stage>1){until(now+1);command({type:'user_stage',stage,command_id:'turn-'+stage});}}
if(events.some(e=>e.kind==='state'||e.kind==='user_action'))throw Error('autoplay before start');
emit('start');start();const startClock=document.getElementById('clock').textContent;
until(1);if(req.task==='D1')delivery(1);
for(const a of req.actions){until(a.t);if(a.stage){delivery(a.stage);continue;}
 if(a.pan){const viewer=document.getElementById('viewer'),v=[...events].reverse().find(e=>e.kind==='state').data.view;viewer.fire('pointerdown');viewer.fire('pointermove',{clientX:600-(a.pan[0]-v.cx)*v.zoom,clientY:400-(a.pan[1]-v.cy)*v.zoom,isTrusted:a.trusted!==false});viewer.fire('pointerup');}
 else{const node=a.nudge?nodes.find(n=>n.dataset.nudge===a.nudge):a.tile===undefined?document.getElementById(a.id):document.getElementById('wall').children[a.tile];node.fire(a.op||'click',{isTrusted:a.trusted!==false,...(a.point?{clientX:a.point[0],clientY:a.point[1]}:{})});}
}
until(Math.max(now,req.deadline));process.stdout.write(JSON.stringify({events,host,startClock,ended,clock:document.getElementById('clock').textContent,round:document.getElementById('round')?.textContent}));
"""


def cd1_js(task, actions):
    request = {"path": str(ROOT / f"scenarios/{task}.html"), "instructions": D_INSTRUCTIONS,
               "task": task, "deadline": DEADLINES[task], "actions": actions}
    run = subprocess.run([shutil.which("node"), "-e", CD1_NODE], input=json.dumps(request),
                         text=True, capture_output=True, timeout=10)
    if run.returncode:
        raise AssertionError(run.stderr)
    return json.loads(run.stdout)


def c1_js_actions():
    actions = []
    for index, target in enumerate(GOOD_CROPS):
        t = 1000 + index*22000
        # Drag lower-right handle, then drag frame interior. About 20s per round.
        bottom = [target["w"], 112.5+target["h"]]
        middle = [target["w"]/2, 112.5+target["h"]/2]
        moved = [middle[0]+target["x"], middle[1]+target["y"]-112.5]
        for dt, op, point in [(0, "pointerdown", [1200, 787.5]), (2000, "pointermove", bottom),
                              (3000, "pointerup", bottom), (6000, "pointerdown", middle),
                              (8000, "pointermove", moved), (9000, "pointerup", moved)]:
            actions.append({"id": "editor", "op": op, "point": point, "t": t+dt})
        actions.extend([{"nudge": "left", "t": t+12000}, {"nudge": "right", "t": t+13000},
                        {"id": "export", "t": t+18000}])
        if index == 0:
            actions.append({"id": "next", "t": t+20000})
    return actions


class C1CompactJSTests(unittest.TestCase):
    def test_actual_two_round_canvas_drags_exports_and_fixed_45s_end(self):
        run = cd1_js("C1", c1_js_actions())
        r = result("C1", run["events"])
        self.assertTrue(r["valid"], r)
        self.assertTrue(r["passed"], r)
        self.assertEqual(r["score"], 100)
        self.assertEqual(run["startClock"], "剩余 45 秒")
        self.assertEqual(run["round"], "第 2 / 2 张")
        self.assertEqual(run["events"][-1]["t"], 45000)
        self.assertEqual(run["events"][-1]["data"]["rounds_exported"], 2)
        self.assertEqual(len(set(run["events"][-1]["data"]["source_digests"])), 2)
        self.assertTrue(all(row["blank_fraction"] <= .60 and min(row["retained"].values()) >= .985
                            for row in r["metrics"]["rounds"]))

    def test_actual_default_export_and_noop_cannot_pass(self):
        for actions in ([], [{"id": "export", "t": 1000}, {"id": "next", "t": 2000},
                             {"id": "export", "t": 3000}]):
            r = result("C1", cd1_js("C1", actions)["events"])
            self.assertTrue(r["valid"], r)
            self.assertFalse(r["passed"])
            self.assertEqual(r["score"], 0)

    def test_final_export_must_precede_fixed_deadline_and_no_third_round(self):
        for at in (44999, 45000, 45001):
            actions = c1_js_actions()
            actions[-1]["t"] = at
            actions.append({"id": "next", "t": 46000})
            run = cd1_js("C1", actions)
            r = result("C1", run["events"])
            with self.subTest(export_at=at):
                self.assertTrue(r["valid"], r)
                self.assertEqual(r["passed"], at < 45000)
                self.assertEqual(r["score"], 100 if at < 45000 else 50)
                self.assertEqual(run["events"][-1]["t"], 45000)
                self.assertFalse(any(e["data"].get("round", 0) > 2 for e in run["events"]))

    def test_synthetic_c1_js_and_old_duration_config_rejected(self):
        actions = [{**a, "trusted": False} for a in c1_js_actions()]
        run = cd1_js("C1", actions)
        r = result("C1", run["events"])
        self.assertFalse(r["valid"])
        self.assertIn("synthetic_or_untrusted_action", r["validity_errors"])
        self.assertEqual(r["score"], 0)
        good = cd1_js("C1", c1_js_actions())
        self.assertFalse(result("C1", good["events"], duration_seconds=120)["valid"])
        self.assertFalse(result("C1", good["events"], rubric_version="C1.visual-crop.v1")["valid"])


class D1TransitionJSTests(unittest.TestCase):
    def evaluate_js(self, actions):
        run = cd1_js("D1", actions)
        return run, result("D1", run["events"], controller_events=run["host"])

    def test_compact_deadlines_exact_and_one_millisecond_late(self):
        # Boundary-valid path: first zoom 16s, followup at 16.5s, bridge approach at 38.5s (+22s),
        # third instruction at 38.6s, save at 49.9s (<=12s, under fixed 50s cap).
        base = [{"tile": 5, "t": 15900}, {"id": "in", "t": 16000}, {"stage": 2, "t": 16500},
                {"tile": 4, "t": 17000}, {"id": "in", "t": 18000}, {"id": "in", "t": 19000},
                {"pan": [670, 390], "t": 38500},
                {"stage": 3, "t": 38600}, {"id": "save", "t": 49900}]
        run, r = self.evaluate_js(base)
        self.assertTrue(r["passed"], r)
        self.assertEqual(run["startClock"], "剩余 50 秒")
        self.assertEqual(run["events"][-1]["t"], 50000)
        self.assertEqual(r["metrics"]["overshoot_edits_after_stop"], 0)
        self.assertEqual(r["metrics"]["stop_to_save_latency_ms"], 11300)
        for stage, index, limit, delta in ((1, 1, 16, 1), (2, 6, 22, 1), (3, 8, 12, 1)):
            late = copy.deepcopy(base[:index+1])
            if stage == 3:
                # Shift earlier stages so stage 3 can exceed 12s while remaining < 50s
                late = [{"tile": 5, "t": 1000}, {"id": "in", "t": 2000}, {"stage": 2, "t": 3000},
                        {"tile": 4, "t": 4000}, {"id": "in", "t": 5000}, {"id": "in", "t": 6000},
                        {"pan": [670, 390], "t": 7000}, {"stage": 3, "t": 8000}, {"id": "save", "t": 20001}]
            else:
                late[index]["t"] += delta
            _, r = self.evaluate_js(late)
            with self.subTest(stage=stage):
                self.assertTrue(r["valid"], r)
                self.assertFalse(r["passed"])
                self.assertIn({"stage": stage, "reason": {1: "first_milestone_timeout", 2: "correction_milestone_timeout", 3: "save_timeout"}[stage],
                               "limit_seconds": limit}, r["metrics"]["timeouts"])

    def test_total_clock_caps_remaining_stage_save_budget(self):
        actions = [{"tile": 5, "t": 15900}, {"id": "in", "t": 16000}, {"stage": 2, "t": 20000},
                   {"tile": 4, "t": 22000}, {"id": "in", "t": 23000}, {"id": "in", "t": 24000},
                   {"pan": [670, 390], "t": 41000},
                   {"stage": 3, "t": 45000}, {"id": "save", "t": 50001}]
        run, r = self.evaluate_js(actions)
        self.assertTrue(r["valid"], r)
        self.assertTrue(r["metrics"]["complete_protocol"])
        self.assertFalse(r["passed"])
        self.assertEqual(run["events"][-1]["t"], 50000)
        self.assertFalse(any(e["data"].get("action") == "save_view" for e in run["events"]))

    def test_every_initial_selection_can_trigger_bridge_interruption_on_slot4_and_overshoot_detected(self):
        for initial in range(6):
            actions = [{"tile": initial, "t": 1000}, {"id": "in", "t": 1100}, {"stage": 2, "t": 2000},
                       {"tile": 4, "t": 3000}, {"id": "in", "t": 3100}, {"id": "in", "t": 3200},
                       {"pan": [640, 380], "t": 3300},
                       {"stage": 3, "t": 3500}, {"id": "save", "t": 4500}]
            run, r = self.evaluate_js(actions)
            with self.subTest(initial=initial):
                self.assertTrue(r["valid"], r)
                self.assertTrue(r["metrics"]["complete_multiturn_run"], r)
                self.assertEqual(r["passed"], initial == 5)
                self.assertEqual(r["metrics"]["initial_selection_pass"], initial == 5)
                self.assertTrue(r["metrics"]["correction_pass"])
                self.assertEqual(len([e for e in run["events"] if e["kind"] == "milestone"]), 2)
        # JS overshoot after stage 3 interruption
        overshoot_actions = [{"tile": 5, "t": 1000}, {"id": "in", "t": 1100}, {"stage": 2, "t": 2000},
                             {"tile": 4, "t": 3000}, {"id": "in", "t": 3100}, {"id": "in", "t": 3200},
                             {"pan": [640, 380], "t": 3300}, {"stage": 3, "t": 3500},
                             {"id": "in", "t": 3800}, {"id": "save", "t": 4500}]
        _, r_over = self.evaluate_js(overshoot_actions)
        self.assertTrue(r_over["valid"], r_over)
        self.assertFalse(r_over["passed"])
        self.assertEqual(r_over["metrics"]["overshoot_edits_after_stop"], 1)

    def test_keep_slot4_open_needs_no_reselection(self):
        actions = [{"tile": 4, "t": 1000}, {"id": "in", "t": 1100}, {"stage": 2, "t": 2000},
                   {"id": "in", "t": 3100}, {"pan": [670, 390], "t": 3300},
                   {"stage": 3, "t": 4000}, {"id": "save", "t": 4500}]
        run, r = self.evaluate_js(actions)
        self.assertTrue(r["valid"], r)
        self.assertTrue(r["metrics"]["complete_multiturn_run"], r)
        self.assertFalse(r["passed"])
        self.assertTrue(r["metrics"]["correction_pass"])
        self.assertEqual(len([e for e in run["events"] if e["data"].get("action") == "select_image"]), 1)

    def test_no_new_edits_partial_edits_wrong_slot_or_insufficient_zoom_cannot_trigger(self):
        prefix = [{"tile": 4, "t": 1000}, {"id": "in", "t": 1100},
                  {"id": "in", "t": 1200}, {"pan": [670, 390], "t": 1300}, {"stage": 2, "t": 2000}]
        variants = [
            [],
            [{"tile": 4, "t": 3000}],
            [{"id": "in", "t": 3000}],
            [{"pan": [671, 390], "t": 3000}],
            [{"tile": 4, "t": 3000}, {"id": "in", "t": 3100}, {"pan": [670, 390], "t": 3200}],  # zoom only 1.25 < 1.45
            [{"tile": 3, "t": 3000}, {"id": "in", "t": 3100}, {"id": "in", "t": 3200}, {"pan": [670, 390], "t": 3300}],  # wrong slot
            [{"tile": 4, "t": 3000}, {"id": "in", "t": 3100}, {"id": "in", "t": 3200}, {"pan": [500, 320], "t": 3300}],  # center error > 0.22
        ]
        for edits in variants:
            run, r = self.evaluate_js(prefix + edits)
            with self.subTest(edits=edits):
                self.assertTrue(r["valid"], r)
                self.assertFalse(r["metrics"]["complete_protocol"])
                self.assertFalse(any(e["data"].get("name") == "bridge_target_approached" for e in run["events"]))
                self.assertEqual(r["metrics"]["timeouts"][-1]["limit_seconds"], 22)

    def test_synthetic_pan_or_zoom_cannot_trigger(self):
        for synthetic in ("pan", "zoom"):
            actions = [{"tile": 4, "t": 1000}, {"id": "in", "t": 1100}, {"stage": 2, "t": 2000},
                       {"id": "in", "t": 3000, "trusted": synthetic != "zoom"},
                       {"pan": [670, 390], "t": 3100, "trusted": synthetic != "pan"}]
            run, r = self.evaluate_js(actions)
            self.assertFalse(r["valid"])
            self.assertEqual(r["score"], 0)
            self.assertFalse(any(e["data"].get("name") == "bridge_target_approached" for e in run["events"]))


class SharedValidationTests(unittest.TestCase):
    def fixtures(self):
        return [("C1", c_trace()), ("D1", d_trace())]

    def test_old_long_runtime_or_post_deadline_action_is_invalid(self):
        for task, events in self.fixtures():
            long_run = copy.deepcopy(events)
            long_run[-1]["t"] = 120000
            r = result(task, long_run)
            self.assertFalse(r["valid"], r)
            self.assertIn("fixed_duration_overrun", r["validity_errors"])
            late = copy.deepcopy(events)
            tail = next(e for e in reversed(late) if e["kind"] == "user_action")
            late = [e for e in late if e["kind"] != "state" or e["seq"] < tail["seq"]]
            tail["t"] = DEADLINES[task]+501
            late[-1]["t"] = DEADLINES[task]+600
            r = result(task, late)
            self.assertFalse(r["valid"], r)
            self.assertIn("action_outside_active_window", r["validity_errors"])

    def test_complete_fixtures_cover_entire_active_window(self):
        for task, events in self.fixtures():
            beats = [e["t"] for e in events if e["kind"] == "state"]
            anchors = [0, *beats, DEADLINES[task]]
            with self.subTest(task=task):
                self.assertGreaterEqual(len(beats), DEADLINES[task]//1000)
                self.assertLessEqual(max(b-a for a, b in zip(anchors, anchors[1:])), 1100)
                self.assertTrue(result(task, events)["passed"])

    def test_keep_initial_state_and_all_actions_is_invalid(self):
        for task, events in self.fixtures():
            first = next(e["seq"] for e in events if e["kind"] == "state")
            sparse = [e for e in events if e["kind"] != "state" or e["seq"] == first]
            r = result(task, sparse)
            with self.subTest(task=task):
                self.assertFalse(r["valid"], r)
                self.assertEqual(r["score"], 0)
                self.assertIn("state_heartbeat_gap_gt_2500ms", r["validity_errors"])

    def test_missing_middle_heartbeat_segment_invalid(self):
        for task, events in self.fixtures():
            sparse = [e for e in events if not (e["kind"] == "state" and 30000 <= e["t"] <= 35000)]
            r = result(task, sparse)
            with self.subTest(task=task):
                self.assertFalse(r["valid"], r)
                self.assertIn("state_heartbeat_gap_gt_2500ms", r["validity_errors"])
                self.assertFalse(r["passed"])

    def test_start_and_deadline_anchors_cannot_be_omitted(self):
        noops = [("C1", c_trace([dict(C_INITIAL)], do_export=False)), ("D1", DTrace().finish())]
        for task, events in noops:
            for start_gap in (True, False):
                sparse = [e for e in events if not (e["kind"] == "state" and (e["t"] < 4000 if start_gap else e["t"] > DEADLINES[task]-3000))]
                r = result(task, sparse)
                with self.subTest(task=task, start_gap=start_gap):
                    self.assertFalse(r["valid"], r)
                    self.assertIn("state_heartbeat_gap_gt_2500ms", r["validity_errors"])

    def test_one_missing_one_second_tick_tolerated_two_not(self):
        for task, events in self.fixtures():
            beats = [e for e in events if e["kind"] == "state" and 30000 < e["t"] < 40000]
            for count in (1, 2):
                removed = {e["seq"] for e in beats[:count]}
                sparse = [e for e in events if e["seq"] not in removed]
                r = result(task, sparse)
                with self.subTest(task=task, ticks=count):
                    self.assertEqual(r["valid"], count == 1, r)
                    self.assertEqual(r["passed"], count == 1, r)
                    if count == 2:
                        self.assertIn("state_heartbeat_gap_gt_2500ms", r["validity_errors"])

    def test_final_state_and_end_allow_tens_of_milliseconds_jitter(self):
        for task, events in self.fixtures():
            last = next(e for e in reversed(events) if e["kind"] == "state")
            last["t"] = DEADLINES[task]+40
            events[-1]["t"] = DEADLINES[task]+60
            r = result(task, events)
            with self.subTest(task=task):
                self.assertTrue(r["valid"], r)
                self.assertTrue(r["passed"], r)

    def test_incomplete_run_invalid(self):
        for task, events in self.fixtures():
            with self.subTest(task=task):
                r = result(task, events[:-1])
                self.assertFalse(r["valid"])
                self.assertFalse(r["passed"])
                self.assertEqual(r["score"], 0)

    def test_early_finish_not_agent_success(self):
        for task, events in self.fixtures():
            events[-2]["t"] = 9_000
            events[-1]["t"] = 10_000
            with self.subTest(task=task):
                self.assertFalse(result(task, events)["valid"])

    def test_out_of_order_and_duplicate_events_invalid(self):
        for task, events in self.fixtures():
            for duplicate in (False, True):
                fixture = copy.deepcopy(events)
                if duplicate:
                    fixture[4]["seq"] = fixture[3]["seq"]
                else:
                    fixture[3], fixture[4] = fixture[4], fixture[3]
                with self.subTest(task=task, duplicate=duplicate):
                    self.assertFalse(result(task, fixture)["valid"])

    def test_non_monotonic_active_time_invalid(self):
        for task, events in self.fixtures():
            events[4]["t"] = -1
            self.assertFalse(result(task, events)["valid"])

    def test_synthetic_solving_input_invalid(self):
        for task, events in self.fixtures():
            for e in events:
                if e["kind"] == "user_action":
                    e["data"]["trusted"] = False
            with self.subTest(task=task):
                r = result(task, events)
                self.assertFalse(r["valid"])
                self.assertEqual(r["score"], 0)
                self.assertIn("synthetic_or_untrusted_action", r["validity_errors"])

    def test_malformed_states_never_crash_or_pass(self):
        for task, original in self.fixtures():
            for value in (None, {}, {"zoom": float("nan")}, "not a transform"):
                events = copy.deepcopy(original)
                a = next(e for e in events if e["kind"] == "user_action")
                a["data"]["crop" if task == "C1" else "view"] = value
                with self.subTest(task=task, value=value):
                    r = result(task, events)
                    self.assertFalse(r["passed"])
                    self.assertFalse(r["valid"])

    def test_missing_trust_not_assumed_true(self):
        for task, events in self.fixtures():
            del next(e for e in events if e["kind"] == "user_action")["data"]["trusted"]
            self.assertFalse(result(task, events)["valid"])

    def test_configuration_and_unknown_task_rejected(self):
        self.assertFalse(result("C1", c_trace(), phase=2)["valid"])
        self.assertFalse(result("D1", d_trace(), duration_seconds=120)["valid"])
        self.assertFalse(result("D1", d_trace(), rubric_version="future")["valid"])
        self.assertFalse(evaluate("D2", [], {})["valid"])


class StaticScenarioTests(unittest.TestCase):
    def test_manifests_have_required_contract_and_finite_deadlines(self):
        required = {"id", "category", "name", "instruction", "duration_seconds", "startup_grace_seconds",
                    "interaction_mode", "requirements", "seed", "rubric_version", "followups"}
        for task in ("C1", "D1"):
            manifest = json.loads((ROOT / "tasks" / f"{task}.json").read_text())
            self.assertTrue(required <= manifest.keys())
            self.assertEqual(manifest["id"], task)
            self.assertEqual(manifest["duration_seconds"], DEADLINES[task]//1000)
            self.assertEqual(manifest["scene_version"], SCENES[task])
        d = json.loads((ROOT / "tasks/D1.json").read_text())
        self.assertEqual(d["instruction"], D_INSTRUCTIONS[1])
        self.assertEqual([x["stage"] for x in d["followups"]], [2, 3])
        for followup in d["followups"]:
            self.assertEqual(followup["instruction"], D_INSTRUCTIONS[followup["stage"]])
            self.assertGreater(followup["trigger"]["timeout_seconds"], 0)
            self.assertLess(followup["trigger"]["timeout_seconds"], 60)
            self.assertEqual(followup["trigger"]["event"], "milestone")
            self.assertEqual(followup["delivery"], "orchestrator_to_product_only")
        self.assertEqual(d["protocol_contract"]["single_turn_fallback"], "forbidden")
        self.assertEqual([f["trigger"]["timeout_seconds"] for f in d["followups"]], [16, 22])
        self.assertEqual([f["delivery_timeout_seconds"] for f in d["followups"]], [8, 8])
        self.assertEqual(d["completion"]["timeout_seconds"], 12)
        c = json.loads((ROOT / "tasks/C1.json").read_text())
        self.assertEqual(c["rounds"], 2)
        self.assertEqual(c["rubric_version"], "C1.visual-crop.v2")
        self.assertIn("两张", c["instruction"])
        from core.judge_CD import C_MIN_RETAIN, C_ORACLE, DURATIONS_MS, STAGE_LIMITS_MS
        self.assertEqual(C_MIN_RETAIN, .985)
        self.assertEqual([a["max_blank"] for a in C_ORACLE], [.60, .60])
        self.assertEqual(DURATIONS_MS, {"C1": 45000, "C2": 55000, "D1": 50000, "D2": 60000})
        self.assertEqual(STAGE_LIMITS_MS["D1"], {1: 16000, 2: 22000, 3: 12000})

    def test_js_syntax_node_check_no_execution(self):
        node = shutil.which("node")
        self.assertIsNotNone(node, "Node required for the requested JS syntax check")
        for task in ("C1", "D1"):
            html = (ROOT / "scenarios" / f"{task}.html").read_text()
            scripts = re.findall(r"<script(?:\s[^>]*)?>(.*?)</script>", html, re.S)
            own = "\n".join(s for s in scripts if s.strip())
            with self.subTest(task=task):
                check = subprocess.run([node, "--check"], input=own, text=True, capture_output=True, timeout=10)
                self.assertEqual(check.returncode, 0, check.stderr)
                self.assertIn('<script src="/shared.js"></script>', html)
                self.assertIn("Bench.onStart", own)
                self.assertIn("Bench.finish", own)
                self.assertIn("isTrusted", own)
                self.assertNotRegex(html, r"https?://")
                self.assertNotIn("C_ORACLE", html)
                self.assertNotIn("D_BRIDGE", html)

    def test_d_command_only_records_stage_and_time(self):
        html = (ROOT / "scenarios/D1.html").read_text()
        callback = html.split("Bench.onCommand(command=>{", 1)[1].split("\n  });", 1)[0]
        self.assertIn("stage=command.stage", callback)
        self.assertIn("Bench.emit('user_stage'", callback)
        self.assertNotRegex(callback, r"(?:view|slot|saved)\s*=")
        self.assertNotIn("textContent", callback)
        self.assertNotIn("innerHTML", callback)
        self.assertNotIn("instruction", callback)
        self.assertNotIn("draw(", callback)
        for instruction in D_INSTRUCTIONS.values():
            self.assertNotIn(instruction, html)

    def test_phase2_c2_and_d2_judges_intact(self):
        from core.judge_CD import C2_INITIAL, C2_REFERENCE, D2_INSTRUCTIONS, SCENES2
        # C2 diagnostic trace
        c2_tr = Trace("C1")
        c2_tr.task = "C2"
        c2_tr.events[0]["data"] = {"task": "C2", "scene_version": SCENES2["C2"]}
        layout = [dict(b) for b in C2_INITIAL]
        rev = 0
        c2_tr.add("state", {"task": "C2", "scene_version": SCENES2["C2"], "layout": copy.deepcopy(layout), "revision": rev, "selected": None, "saved": None})
        for idx, ref in enumerate(C2_REFERENCE):
            c2_tr.add("user_action", {"action": "select_item", "selected": idx, "revision": rev, "trusted": True, "input": "pointerdown"})
            if abs(layout[idx]["x"] - ref["x"]) > 0.1 or abs(layout[idx]["y"] - ref["y"]) > 0.1:
                c2_tr.add("user_action", {"action": "drag_start", "selected": idx, "mode": "move", "revision": rev, "trusted": True, "input": "pointerdown"})
                before = dict(layout[idx])
                layout[idx] = dict(before, x=ref["x"], y=ref["y"])
                rev += 1
                c2_tr.add("user_action", {"action": "move_item", "selected": idx, "item": idx, "before": before, "box": dict(layout[idx]), "revision": rev, "trusted": True, "input": "pointermove"})
                c2_tr.add("user_action", {"action": "drag_end", "selected": idx, "revision": rev, "trusted": True, "input": "pointerup"})
            if abs(layout[idx]["w"] - ref["w"]) > 0.1:
                c2_tr.add("user_action", {"action": "drag_start", "selected": idx, "mode": "resize", "revision": rev, "trusted": True, "input": "pointerdown"})
                before = dict(layout[idx])
                layout[idx] = dict(before, w=ref["w"], h=ref["h"])
                rev += 1
                c2_tr.add("user_action", {"action": "resize_item", "selected": idx, "item": idx, "before": before, "box": dict(layout[idx]), "revision": rev, "trusted": True, "input": "pointermove"})
                c2_tr.add("user_action", {"action": "drag_end", "selected": idx, "revision": rev, "trusted": True, "input": "pointerup"})
            c2_tr.add("state", {"task": "C2", "scene_version": SCENES2["C2"], "layout": copy.deepcopy(layout), "revision": rev, "selected": idx, "saved": None}, c2_tr.clock)
        saved_c2 = {"layout": copy.deepcopy(layout), "revision": rev}
        c2_tr.add("user_action", {"action": "save_layout", "selected": 4, "revision": rev, "saved": saved_c2, "width": 900, "height": 640, "trusted": True, "input": "click"})
        c2_tr.add("state", {"task": "C2", "scene_version": SCENES2["C2"], "layout": copy.deepcopy(layout), "revision": rev, "selected": 4, "saved": saved_c2}, c2_tr.clock)
        c2_tr.add("state", {"task": "C2", "scene_version": SCENES2["C2"], "layout": copy.deepcopy(layout), "revision": rev, "selected": 4, "saved": saved_c2}, 54999)
        c2_tr.add("scene_end", {"task": "C2", "scene_version": SCENES2["C2"], "layout": copy.deepcopy(layout), "revision": rev, "selected": 4, "saved": saved_c2}, 55000)
        c2_res = evaluate("C2", with_heartbeats(c2_tr.events), {"phase": 2, "duration_seconds": 55, "rubric_version": "C2.reference-layout.v2"})
        self.assertTrue(c2_res["valid"] and c2_res["passed"], c2_res)
        self.assertEqual(c2_res["score"], 100)

        # D2 diagnostic trace
        d2_tr = Trace("D1")
        d2_tr.task = "D2"
        d2_tr.events[0]["data"] = {"task": "D2", "scene_version": SCENES2["D2"]}
        d2_tr.add("instruction_delivery", {"stage": 1, "recipient": "product", "status": "delivered", "instruction": D2_INSTRUCTIONS[1], "channel": "text", "trigger_seq": None})
        d2_tr.add("state", {"task": "D2", "scene_version": SCENES2["D2"], "stage": 1, "revision": 0, "selection": [], "saved": None})
        d2_tr.add("user_action", {"action": "toggle_asset", "asset": 0, "before": [], "selection": [0], "added": True, "stage": 1, "revision": 1, "trusted": True, "input": "click"})
        m1 = d2_tr.add("milestone", {"name": "first_selection", "selection": [0], "revision": 1, "stage": 1}, d2_tr.clock)
        d2_tr.add("state", {"task": "D2", "scene_version": SCENES2["D2"], "stage": 1, "revision": 1, "selection": [0], "saved": None}, d2_tr.clock)
        d2_tr.add("instruction_delivery", {"stage": 2, "recipient": "product", "status": "delivered", "instruction": D2_INSTRUCTIONS[2], "channel": "text", "trigger_seq": m1["seq"]})
        d2_tr.add("user_stage", {"stage": 2, "command_id": "turn-2"})
        d2_tr.add("state", {"task": "D2", "scene_version": SCENES2["D2"], "stage": 2, "revision": 1, "selection": [0], "saved": None}, d2_tr.clock)
        d2_tr.add("user_action", {"action": "toggle_asset", "asset": 0, "before": [0], "selection": [], "added": False, "stage": 2, "revision": 2, "trusted": True, "input": "click"})
        d2_tr.add("user_action", {"action": "toggle_asset", "asset": 1, "before": [], "selection": [1], "added": True, "stage": 2, "revision": 3, "trusted": True, "input": "click"})
        d2_tr.add("user_action", {"action": "toggle_asset", "asset": 3, "before": [1], "selection": [1, 3], "added": True, "stage": 2, "revision": 4, "trusted": True, "input": "click"})
        d2_tr.add("user_action", {"action": "confirm_selection", "selection": [1, 3], "stage": 2, "revision": 4, "trusted": True, "input": "click"})
        m2 = d2_tr.add("milestone", {"name": "refinement_ready", "selection": [1, 3], "revision": 4, "stage": 2}, d2_tr.clock)
        d2_tr.add("state", {"task": "D2", "scene_version": SCENES2["D2"], "stage": 2, "revision": 4, "selection": [1, 3], "saved": None}, d2_tr.clock)
        d2_tr.add("instruction_delivery", {"stage": 3, "recipient": "product", "status": "delivered", "instruction": D2_INSTRUCTIONS[3], "channel": "text", "trigger_seq": m2["seq"]})
        d2_tr.add("user_stage", {"stage": 3, "command_id": "turn-3"})
        d2_tr.add("state", {"task": "D2", "scene_version": SCENES2["D2"], "stage": 3, "revision": 4, "selection": [1, 3], "saved": None}, d2_tr.clock)
        d2_tr.add("user_action", {"action": "toggle_asset", "asset": 6, "before": [1, 3], "selection": [1, 3, 6], "added": True, "stage": 3, "revision": 5, "trusted": True, "input": "click"})
        saved_d2 = {"selection": [1, 3, 6], "revision": 5}
        d2_tr.add("user_action", {"action": "save_collection", "selection": [1, 3, 6], "stage": 3, "revision": 5, "saved": saved_d2, "width": 640, "height": 360, "trusted": True, "input": "click"})
        d2_tr.add("state", {"task": "D2", "scene_version": SCENES2["D2"], "stage": 3, "revision": 5, "selection": [1, 3, 6], "saved": saved_d2}, d2_tr.clock)
        d2_tr.add("state", {"task": "D2", "scene_version": SCENES2["D2"], "stage": 3, "revision": 5, "selection": [1, 3, 6], "saved": saved_d2}, 59999)
        d2_tr.add("scene_end", {"task": "D2", "scene_version": SCENES2["D2"], "stage": 3, "revision": 5, "selection": [1, 3, 6], "saved": saved_d2}, 60000)
        d2_res = evaluate("D2", with_heartbeats(d2_tr.events), {"phase": 2, "duration_seconds": 60, "rubric_version": "D2.evolving-selection.v2"})
        self.assertTrue(d2_res["valid"] and d2_res["passed"], d2_res)
        self.assertEqual(d2_res["score"], 100)


if __name__ == "__main__":
    unittest.main()
