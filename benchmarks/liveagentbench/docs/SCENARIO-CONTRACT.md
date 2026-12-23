# Scenario contract v1

All paths are relative to `benchmarks/liveagentbench/`. Scenario development and offline validation do not require GUI automation, model requests or app installation.

Each scenario is one self-contained `scenarios/ID.html` (plain JS/CSS/canvas, no external URLs). Include `<script src="/shared.js"></script>` before own code. All displayed content is task material; no evaluator answers/rubric hints in page. Use Chinese visible instructions + large 18px+ controls; fit desktop viewport ~1400x760, allow smaller >=1000x650. Native DOM buttons with accessible names; canvas actual visual elements (not hidden semantic answers). No sound auto-play until start/user gesture.

Shared runtime provided by main:
- `Bench.id`, `Bench.runId`, `Bench.seed` (number).
- `Bench.emit(kind, data={})`: append event with monotonically increasing seq and performance-relative timestamp; transport asynchronous ordered queue, faults surfaced.
- `Bench.onStart(fn)`: register callback; runtime waits for controller start command, then emits start, sets clock and invokes fn once. Never autoplay on load.
- `Bench.elapsed()`: milliseconds since scene start.
- `Bench.onCommand(fn)`: receives task/user-stage objects sent by orchestrator (for scripted user actions only, never to solve agent's task). Scenes must not show user-followup messages intended for Glide unless task explicitly visual.
- `Bench.finish(data={})`: emit scene_end once. Does NOT imply successful task.
- `Bench.emit('ready', {task:'A1'})` when scene initialized; runtime itself emits runtime_ready.
- use trusted DOM event `ev.isTrusted` for every event representing agent action; log `trusted` and input kind/coordinates. Synthetic smoke tests allowed, but live judge must reject synthetic solving events (operator scheduled stage changes not agent actions).
- Runtime handles runId query `?run=<uuid>&seed=17`, loads script; server stores every event. Emit `state` periodically (1/sec or after meaningful change), with all objective current-state fields to evaluate later, but state not displayed except legitimate UI.
- Scenes run fixed wall-clock durations, not controlled by agent success/failure assertions. Agent clicking 'done' must not create pass. End logs counts, stop movement but retain final display.
- Events and screenshots should let an independent evaluator reconstruct transitions. Include time-specific events (spawn/move/lock/target_shown/user_action etc.).

Every pair owner also creates `core/judge_AB.py` / `judge_CD.py` / `judge_EF.py` and `tests/test_AB.py` etc. Interface `evaluate(task_id: str, events: list[dict], context: dict) -> dict` returns {valid:bool, validity_errors:list[str], score:0..100, passed:bool, metrics:dict, evidence:list}. Server events retain original fields {kind,data,t,seq} and add server_ns. context {run_id, duration_seconds, phase, product, ...}. Invalid run distinct from agent failure. tests require all-success fixture, no-op fixture score0/no pass, wrong action, incomplete run invalid, out-of-order/missing events if applicable, synthetic solving actions invalid or zero. Don't infer capability deficits solely from wrong final outcome.

Task manifest per task `tasks/ID.json`: id/category/name/instruction/duration_seconds/startup_grace_seconds/interaction_mode (text/voice/system_audio)/requirements/seed/rubric_version. Instructions natural, no target coordinate/action scripts; tell agent local page only, no navigating away/no terminal/API use. No model-specific accommodation. Main launches real fixed Glide on Edge and controls only setup/declared user instructions.
