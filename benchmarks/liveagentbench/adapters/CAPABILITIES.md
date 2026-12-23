# Glide adapter capabilities

## Evidence / scope

The benchmark is self-contained for offline checks. Product source references below refer to `../../Sources/` in a repository checkout. Historical observations are not a guarantee about the installed binary. No GUI, model, permissions, credentials or external module is required for import, `--help` or `--dry-run`.

## Setup and explicit live opt-in

Run from `benchmarks/liveagentbench/`. `tools/setup.sh --offline` creates local `tmp/` and `results/`; `tools/setup.sh` on macOS also compiles the three local Swift helpers. Neither touches the operator's `tmp/STOP`. For audio tasks provision the local fixtures separately (`python3 tools/synth_audio.py` requires an already-installed voice). Real trials additionally require the local scene server, authorized loopback WebBridge, Edge, an unlocked desktop and existing permissions.

**Live only** (trusted operator configuration; never export a key):

- `LIVEAGENTBENCH_CERT_SHA1`: 40 hex digits pinning the trusted signing certificate leaf. `LIVEAGENTBENCH_APP_SHA256`: lowercase SHA-256 of the independently verified, provider-config-capable `Contents/MacOS/Glide`. Never approve a build that ignores `--provider-config`, uses a different credential route, or cannot be trusted with the key. A signed historical binary alone is insufficient.
- `LIVEAGENTBENCH_PROVIDER_CONFIG`: path to an owner-controlled **non-secret** product JSON (direct launcher also accepts `--provider-config`). Fields: `provider` (short ASCII label), `model` (exact model ID, `LIVEAGENTBENCH_MODEL` defaults to `deepseek-v4-flash`), `endpoint` (canonical HTTPS DNS URL ending `/chat/completions`, no userinfo, port, query or fragment); optional `acceptModels` must contain only this model. Optional `reasoningEffort` follows the [product schema](../../../docs/PROVIDER-CONFIG.md#per-model-reasoning). It is preserved in the launch snapshot and checked against the app trace. Different requested efforts are not equivalent regression conditions. No implicit provider discovery. A normalized **non-secret** snapshot is kept in a private `tmp/` directory so the app never reopens the unchecked input. Keep it until the app exits.
- `LIVEAGENTBENCH_CREDENTIAL_HELPER`: absolute path to a trusted local executable (owner or root, regular file, neither it nor its enclosing directory group/world writable). No credential file. The helper takes no arguments and must obtain the static key in memory, independently authorize one fixed route, and return **only** a JSON object with `provider`, `model`, `endpoint`, `key` on its private stdout pipe. Do not log its output, embed keys in scripts, or derive its route from the public config. Shell disabled, allowlisted environment, stderr discarded, bounded timeout/output. All three route fields must match exactly. No credentials from flags, environment values, persisted snapshots, command expansion or refresh flows.
- `LIVEAGENTBENCH_PROMPT_DIR` (optional): absolute path of a trusted developer prompt directory. The app reads it once per task and records a content hash in metadata.
- `LIVEAGENTBENCH_CHUNKS=on` / `off` supplies volatile `-diveActionChunks YES` / `NO`; unset omits the argument. `context.action_chunks` and launcher `actionChunks` record the requested override or `null`, not measured behavior. No scoring change.
- `python3 -m core.run A1 --candidate` still **requires** complete metadata-only product traces, one per Run. Only add `--upstream-native` for a trusted compatible build explicitly lacking traces. It does not waive credential or UI evidence checks. No detailed-trace arming or external control tool. The runner requires the expected URL, visibility **and** document focus before starting. D3 stage 2 requires a real timed Stop and idle readback, not an extra Run. Only the launch receipt's signed PID + launch UUID may be controlled and quit by the runner; an existing instance blocks the trial.

Adapter boundary: only Glide's own AX tree, its `Command` text area, and an explicit allowlist of existing buttons. No task-app AX, synthetic keyboard/mouse events, clipboard, injected app code, private benchmark commands, or oracle/fixture data. Launch reuses the existing `--ark-key-stdin --vision-draft <bundle>` draft route; task execution still requires the normal **Run** button.

## Stable capture identity

From `benchmarks/liveagentbench/`, use your own local signing identity (see the repository’s `install-local.sh --setup` instructions for first-time installation). The benchmark builder **never creates a certificate**, writes the daily app, launches a GUI, or grants access. No provider configuration is needed to build.

```sh
python3 -m tools.build_candidate --init  # once, in a fresh checkout only
python3 -m tools.build_candidate         # subsequent source updates, with Glide closed
# Review the printed path, certificate fingerprint and binary SHA-256.
# Pin the verified values in your local environment, then configure the route above.
python3 -m core.run A1 --candidate       # live; requires server and browser bridge
```

The initial command exclusively creates `tmp/candidate-slot` containing `candidate`, for `tmp/candidate/Glide.app`. To retain an already authorized `tmp/<name>/Glide.app`, put just `<name>` in the marker instead of using `--init` (one ASCII component, letters/digits/underscore/hyphen, alphanumeric first, up to 64 characters). Never rotate it per model or build. The marker is local and must be a regular owner-controlled file. Missing or invalid slots stop candidate runs; there is no fallback to the daily app. The builder holds the runner lock, verifies signatures before and after replacement, and keeps the previous bundle in the printed staging directory. Do not launch that backup directly; restore it to the same slot while idle if needed. Never edit signed contents.

For model/effort/prompt changes keep the same binary and change only the external profile/helper or prompt directory. macOS can still show its own direct-capture confirmation even with a successful screen permission preflight. Never automate it. A blocked permission preflight or terminal first-frame focus/permission error before any model output or action stops the suite as an interrupted run; focus loss alone is not proof of a prompt. No retries or refocus during the scene.

## Normal UI capability matrix (early report)

| Capability | Product normal UI | AX-only adapter / limitation | Evidence |
|---|---|---|---|
| Arbitrary visual goal | Yes, Home `Command` editor → Run / Return / ⌘Return; goal <=1,000 Swift Characters | Set only `Command`, read back exact text, press existing Run; reject oversized input, never truncate | `CommandEditor.swift`, `Home.swift:96–118, 228–299`; `DiveLoop.swift:553–565` |
| Type a follow-up while visual task runs | Yes, Home editor remains enabled (`Add a follow-up…`) | Can set draft while Stop remains present; actual AX binding update unknown until trial | `Home.swift:220–247` |
| Submit follow-up during running | Return / ⌘Return calls `dispatchCommand`: **cancel old task, start replacement**, NOT a queue | Busy Home exposes Stop, not Run. AX-only helper cannot invoke Return. Explicit **draft → Stop → Run** replacement is possible using existing buttons; non-atomic, recorded as such. No automatic fallback to keyboard or private submit action | `Home.swift:96–118, 276–299`; `main.swift:123–135`; `CommandEditor.swift:82–87` |
| Queue typed tasks without interrupting current run | No queue in inspected Home path | Unsupported; do not score two-phase replacement as queued continuation | `Home.swift:104–110` |
| Old Console busy follow-up | Text field disabled while running; run buttons replaced by Stop | Unsupported in Console; adapter deliberately requires Home `Command` | `Interface.swift:151–154, 216–223` |
| Cancel | Home Stop (or manual Esc); user takeover also cancels | Press Stop only; do not activate/focus Glide or send Esc globally | `Home.swift:278`; `Session.swift:175–217`; `main.swift:315–320` |
| Resume budget pause | Existing `继续` increases a budget segment after validation; approval expires after 300s | Press `继续` only when exposed; never auto-extend | `Home.swift:250–251`; `DiveLoop.swift:210–229` |
| Resume a stopped/cancelled run | No suspended execution stack; resubmit a new instruction. Retains up to 3 prior goal/outcome turns for same app, each goal truncated to 320 characters | Explicit new submit; not true resume | `Session.swift:175–195`; `HomeConversation.swift` |
| Read running/state | Running Home shows Stop + progress text; budget pause shows `继续`; idle shows Run / Start Live Voice / Activity | AX-derived state only; absent/unreadable indicators yield unknown, not success. Activity is unavailable during normal running | `Home.swift:204–299` |
| Read answer / sources | Answer in Activity, automatically opens on task completion if answer exists | Read static text inside answer section, without Copy button/clipboard. Runtime grouping/order and complete visibility unknown; raw AX evidence must accompany parsing | `Home.swift:315–318, 378–416`; `DiveTaskUI.swift:31–57` |
| Microphone Live Voice | Yes, on-device ASR; microphone + Speech Recognition permission, available on-device language and configured key needed. Transcripts (not audio) go to voice decision provider | Adapter does **not** enable mic/permissions. Main may plan an explicitly delegated manual voice trial | `LiveSpeech.swift:126–177`; `Home.swift:486–498` |
| Enable mic during an existing text run | No: `LiveSpeech.start` guards `!running`, simple Home, empty draft; Start Live Voice isn't the busy text button | Unsupported; start voice from idle/empty draft before the voice-controlled task | `LiveSpeech.swift:126–130`; `Home.swift:205–209, 263–278` |
| Speech follow-up while voice task runs | Yes: normal continuation waits for active operation; explicit stop/correction cancels. Not an arbitrary durable multi-task queue | Runtime ASR, timing, provider, and physical audio behavior **unknown**, not tested | `LiveSpeech.swift:261–328` |
| Voice stop / resume | Stop phrase cancels current operation but keeps listening. Next command launches a new operation. Stopping Live Voice also cancels running work | Not a same-stack resume; typing stops Live Voice (and may cancel its task) | `LiveSpeech.swift:265–270, 386–397`; `Session.swift:56–60` |
| System audio / loopback transcription | **No implementation found** in inspected sources; microphone uses AVAudioEngine inputNode, screen capture registers only `.screen` | Unsupported by adapter; external loopback devices/workarounds **unknown**, not equivalent to native product support | `LiveSpeech.swift:146–154`; `Engine.swift:148–156` |

### Native operation primitives (product, NOT helper actions)

| Primitive | Source-supported scope |
|---|---|
| Click / move / scroll | Left/right/double click; pointer move; scroll ±1…6 units. Window validation and task-mode policy can restrict each action |
| Drag | `drag,x1,y1,x2,y2`, left mouse down → 16 linear left-drag events with 12ms sleeps → guaranteed mouse up. Same-surface/foreground/path safety checks. No configurable duration, arbitrary trajectory, right-drag or modifier-drag |
| Tap keys | `enter tab space esc left right down up`, immediate down/up |
| Hotkeys | `cmd+n cmd+s cmd+l cmd+t cmd+f cmd+a cmd+, cmd+shift+n cmd+shift+d cmd+shift+o cmd+alt+l`; safety/task restrictions still apply |
| Sustained key hold | **Not supported** by inspected visual action protocol: no keyDown/keyUp/hold/duration action or arbitrary modifier state |
| Type / paste | Limited original/approved text (usually <=240 characters), implemented via typing; not unrestricted code execution |

Evidence: `DiveProtocol.swift:48–96, 102–114`, `DiveInput.swift:58–151`. Research/answer mode has a narrower browser action allowlist (`DiveTask.swift`), so protocol support is not proof a particular real task can execute a primitive.

## Launch configuration contract

- App: `~/Applications/Glide.app` by default, or the single fixed test slot via `--candidate`. Explicit `--app-path` accepts only those same two paths. Both must have bundle ID `dev.glide.macos.local`, the pinned binary and signer, and a designated requirement tied to that ID and certificate, not a build hash.
- Model: `LIVEAGENTBENCH_MODEL` or `deepseek-v4-flash` by default. Custom IDs require explicit `--model` and `--provider-config` on the Node launcher; the config, credential helper, launch receipt and model trace must agree. An outgoing `thinking.type=disabled` does not establish server-side elimination of reasoning tokens. The launcher itself does not call a model. Launching Glide permits its HTTPS preconnect; Run permits normal product model calls.
- `--mode actions|auto|answer`, default **actions**, always passed as `-diveTaskMode <mode>` after the existing draft arguments. This overrides old persisted research settings via NSArgumentDomain, without `defaults write` or settings UI writes.
- Supplied per-segment args default to **80 steps / 120 frames / 300 seconds**, as `-diveSteps 80 -diveFrames 120 -diveSeconds 300`. Explicit ranges are steps 5…80, frames 8…120, seconds 30…900. These remain volatile launch parameters, never persistent defaults writes; there is no automatic budget continuation.
- `effectiveSettingsVerified: false` means arguments alone are not proof of effective budgets. Verify against `budget_config` in the installed product trace.
- Live receipts contain PID when discovered, mode, supplied budgets, app arguments, target and goal hash/length. `--metadata results/run.json` exclusively creates a 0600 task-local receipt, never overwriting another run. Relative goal-file paths resolve from benchmark task root.
- Keys may travel only in memory and a freshly created owner-only `0600` FIFO under a `0700` task-local temporary directory. No key in argv, environment additions, regular files or logs; no Keychain writes. Suppress provider/runtime diagnostics and app stdout/stderr; emit only allowlisted error codes.
- Refuse to launch if Glide already runs (do not quit/control another session), or if target bundle isn't uniquely running. No permission enablement or prompting by adapter. Launch does not submit until `--submit` explicitly requests normal AX Run.
- Goal input is UTF-8 file or stdin (`--goal-file -` / `--stdin`), never inline argv. Reject empty, >1,000 characters, embedded line/control characters for the line-oriented existing CLI; accept one terminal LF/CRLF from files. Preserve all other text exactly and verify AX readback before Run. Multi-line native text entry is a product capability, but the reused line-oriented launch route does not preserve it, so the adapter fails explicitly rather than silently dropping lines.

## CLI contract for main

Commands below are usage examples, **not executed GUI trials**. Run from `benchmarks/liveagentbench/` with operator-provided goal files.

```bash
# Pure input/plan validation; no helper/auth/GUI/network:
node adapters/launch_glide.mjs --goal-file tasks/goal.txt \
  --target-bundle com.microsoft.edgemac --mode actions --dry-run

# Future explicitly authorized trial: starts fixed Glide, checks draft, normal Run.
# stdout JSONL has launch_planned then run_button_pressed / launch_failed.
node adapters/launch_glide.mjs --goal-file tasks/goal.txt \
  --target-bundle com.microsoft.edgemac --mode actions --submit \
  --metadata results/run-001-launch.json

# No GUI activation; all responses are one JSON object.
tools/glide_control state --pid <PID>
tools/glide_control draft --pid <PID> --goal-file tasks/goal.txt
tools/glide_control submit --pid <PID> --goal-file tasks/goal.txt

# Busy follow-up: NOT a queue, NOT voice, NOT an atomic Return submission.
tools/glide_control replace --pid <PID> --goal-file tasks/followup.txt

tools/glide_control stop --pid <PID>
tools/glide_control activity --pid <PID>  # opens existing Activity only if idle
```

- `--goal-file -` accepts goal stdin in both programs; launcher also accepts `--stdin`. A single trailing LF/CRLF is removed, nothing else rewritten. Reject >1,000 grapheme characters before actions; Swift also checks its native `String.count` on submit. Never truncate input.
- `draft` and `replace` refuse a different nonempty existing draft unless explicitly passed `--overwrite-draft`; identical text is allowed. `submit` never overwrites: it requires exact draft equality and idle Run. All mutations require unambiguous normal Home `Command`; console/unknown/missing permissions fails closed.
- `replace` outcomes include `semantics: non_atomic_stop_then_run_replacement_not_queue`, `actionsPerformed`, `actionTimings`, `commandReadbacks`, `outcome`, `state`, `running`, `taskSuccess: null`, and `modelAccepted: null`. If the task naturally finishes while draft is set, it skips unnecessary Stop and then submits. Failures retain performed actions, their reached timing phases, and `lastObservation` when available; there is no rollback/resubmit retry.
- `state` is a bounded AX sample (24 levels, 2,000 nodes, 3s traversal budget, 150ms AX message timeout), no focus/activation and no task-app AX. `running` is true/false/**null**. Unknown/incomplete samples are not success or completion. `statusTexts` contains raw visible static AX evidence, `answer` is only an `ax_text_order_candidate`; `answerCompleteVerified` remains false. No Copy button or clipboard used.
- `locate [--target-bundle ID]` reads process metadata, not any task-app AX. `--pid` on other commands is optional only when precisely one fixed signed Glide runs. Launcher always passes the discovered PID and verifies the original target PID is unchanged.
- `continue` exists solely as an **explicit operator-authorized** press of the normal `继续` button. Main must **not** invoke it for the current unapproved budget pauses. Neither launcher nor `replace` ever grants more budget automatically.
- Open popovers block mutations other than Stop/Activity. Home Activity has no Close button in reviewed source; the adapter will not synthesize Escape/click-outside to dismiss it. If an answer auto-opens a popover, a later submit may need operator dismissal. Runtime behavior is unknown; never hide this as a passed follow-up.
- Launch refuses an existing Glide instead of quitting/restarting it. Reuse the returned PID for helper operations, or let main arrange an explicitly authorized clean session. A failed launch may leave Glide open; error metadata marks `appMayRemainRunning`. No automatic app shutdown/retry.

## AX timing hooks for D/F text replacement

Schema: **`timingSchema: "glide-control.ax-timings.v1"`**. All helper JSON responses, including failures and `--help`, include:

- `timingClock: "DispatchTime.uptimeNanoseconds"` (integer nanoseconds, monotonic uptime, not epoch time).
- `requestStartedMonotonicNs`: captured at helper entry before argument parsing, goal I/O, process discovery or AX. This is later than the runner's own subprocess/request-start time, so preserve the runner's requested event separately.
- `requestFinishedMonotonicNs`: captured while constructing the final receipt, **not** an action/submission time.
- `actionsPerformed`: unchanged mutation list; only successful AX calls add entries.
- `actionTimings: [{action, monotonicNs, phase}]`: only evidence for actual successful mutations and their verified readback phases. No requested/planned events or model acknowledgments are fabricated.
- `commandReadbacks: [{monotonicNs, phase}]`: successful exact-text observations, separated from mutations so an already-equal draft is never reported as a fresh write.
- `modelAccepted: null`: AX cannot establish this. `taskSuccess` also remains unknown/null in operation receipts.

| action | phase | Timestamp meaning |
|---|---|---|
| `set:Command` | `ax_set_succeeded` | Immediately after `AXUIElementSetAttributeValue` returns `.success`. Does **not** yet prove binding/readback or product dispatch |
| `set:Command` | `readback_verified` | Timestamp of the later successful `AXValue` read that exactly matches the goal, in a complete/unambiguous sample. Captured when the attribute was read, **not** after the rest of the AX tree walk |
| `press:Stop`, `press:Run`, `press:Activity`, `press:继续` | `ax_press_succeeded` | Immediately after the allowlisted `AXUIElementPerformAction(...AXPress...)` returns `.success`; no timestamp is emitted for a failed/timeout call |

`commandReadbacks.phase` is `draft_after_set`, `draft_existing`, or `submit_preflight`. A normal replacement has set-success → verified readback → Stop (if still running) → submission-preflight readback → Run. The `set:Command` action therefore has **two timing phases but one `actionsPerformed` entry**. When the draft was already identical, there is no `set:Command` action/timing; `draft_existing` only proves the existing contents were observed. On readback failure, preserve `ax_set_succeeded` without inventing `readback_verified`. On a later observation failure, a successful Run timing still remains in the **failure receipt**.

### Runner conversion / event semantics

Use the helper's **`press:Run` + `ax_press_succeeded`** as UI-level `submitted` evidence, not the helper start/end, call-return time, `ok` alone, a successful set, or a planned follow-up event. For this same Mac, `DispatchTime.uptimeNanoseconds` and Python `time.monotonic_ns()` use the monotonic uptime clock; the help-only offline test brackets the helper clocks with Python's clock. Convert to the scene clock with the existing same-host `start.server_ns` anchor:

```python
presses = [e for e in response.get("actionTimings", [])
           if e.get("action") == "press:Run"
           and e.get("phase") == "ax_press_succeeded"]
if len(presses) == 1:
    submitted_ns = presses[0]["monotonicNs"]
    submitted_elapsed_ms = (submitted_ns - start_ns) / 1_000_000
    # Record UI submission, even if a later helper observation failed.
    # This is NOT followup_accepted / modelAccepted / completed evidence.
else:
    # Missing/ambiguous timing => no verified submission; never synthesize now().
    submitted_elapsed_ms = None
```

Preserve negative/out-of-range conversions as protocol/clock errors rather than clamping them to zero. Keep UInt64 timestamps as integers (Python JSON preserves them); JavaScript consumers must not round integers above 2^53. The timestamp is the **AX success-return boundary**, not an instrumented event inside Glide; the product handler may execute before/after it. If AX returns a timeout/error, delivery is unverified—not proof that no effect happened—and the adapter never automatically retries Run.

- Busy D/F: call `replace --pid PID --goal-file FILE [--overwrite-draft]` and retain the whole response.
- Idle D/F: keep both `draft` and `submit` receipts (each has its own request interval); use Run from the latter for `submitted` and readback/set evidence from the former. Do not discard the draft receipt.
- The unchanged launcher's `--submit` summary currently forwards `actionsPerformed` but not the new timing fields. Main's existing **draft-only launch → direct helper submit** path preserves the needed timing receipt; this delegation leaves launcher code untouched.
- State/help/locate requests have no mutation timings. This work does not activate Glide, synthesize input, call a private submit API, change PID/owner safeguards, enable permissions, or approve budget continuation. Runtime timing hooks have not been exercised against GUI while locked.

## Runner guidance / remaining live checks

1. Use `actions` for the first real-time GUI batch, not inherited answer mode. Record launcher JSON per run in immutable runner artifacts.
2. Observe via AX `state`; on idle Activity indicator, explicitly open `activity` to expose status/answer. AX polling never raises/activates Glide (activation can cancel a run).
3. Test normal `draft` + `submit` first. Confirm exact readback and the transition to Stop or an immediate completion/error. AXPress success is not task success.
4. For interference tests distinguish **busy draft**, **two-phase replacement**, **voice continuation**, **cancel**, and **budget continue** in scenario labels. True Return-based busy submission is outside the AX-only helper.
5. Unknown until real trial: installed binary/source parity, AX node grouping and text binding notifications, complete answer visibility, permissions, model availability, target selection result, and actual task outcome. Fail closed on ambiguous UI rather than guessing.

## Validation performed in the initial delegation

- `swiftc -warnings-as-errors -module-cache-path tmp/swift-module-cache adapters/glide_control.swift -o tools/glide_control`: passed; output is Mach-O arm64. **At that stage the binary was not run**, including no helper help/locate/state calls.
- `node --check adapters/launch_glide.mjs`: passed.
- 31 offline Node checks: mode/budget/model validation, literal argv construction, UTF-8 / one-line / CRLF handling, 1,000/1,001 grapheme limits (Chinese, combining marks, emoji), cross-CWD goal/gateway resolution, stdin and dry-run receipts. Passed; no credential reads, helper execution, GUI or network. An initial test assertion miscounted the 16-character fixture as 18; corrected the assertion, not the adapter.
- Independent `tmp/defaults-probe.swift` imports Foundation only, performs no persistent writes, and demonstrated CLI budget values are `NSTaggedPointerString`, with `as? Int == nil`. This is a source/configuration limitation, not a tested GUI budget measurement.
- No Glide sources changed; no app build/install, app launch/control, real model calls, permission changes, or budget continuation were performed.

## Locked-desktop timing follow-up validation

Modified source files only: `adapters/glide_control.swift`, this document, and new `tests/test_adapter.py`. Recompiled `tools/glide_control` with `swiftc -warnings-as-errors`; **no production helper command other than `help`/`--help` was executed**. No state/locate/mutation/permission calls, model requests, GUI trials or budget approval.

`python3 -m unittest discover -s tests -p test_adapter.py -v`: **13 tests passed**. Coverage includes:

- Pure timing-journal fixtures for set/readback/Stop/Run ordering; separate request/receipt timestamps; no fabricated set on identical text; partial failures retain only reached phases; later failure retains Run; `modelAccepted` stays null; UInt64 JSON precision above 2^53.
- Timing boundary/source guards: capture immediately after real AX call, append only on `.success`, readback retains AXValue-read time; fixed signed PID/owner checks, single AX mutation sites, no activation/keyboard/permission injection or automatic Continue.
- Foundation/Dispatch-only extracted parser/goal probe (cannot call AX/process lookup even if a validation regresses): PID/argument rejection, 1,000-grapheme bounds, malformed UTF-8, one-line input, absolute/task-relative file paths and stdin.
- Production helper **help only**: empty actual-action arrays, valid timing schema, nanosecond values bracketed by Python `time.monotonic_ns()` on this host.
- Unchanged launcher pure exports and `--dry-run`: actions/auto/answer, fixed DeepSeek, budget ranges/actual argv, file/stdin paths independent of CWD; static FIFO owner/mode/no-follow/inode checks, nonblocking partial writes, cleanup, secret-output suppression and volatile defaults. No credential read, FIFO creation or launch path was executed.

The first new offline run caught a genuine helper CRLF bug: Swift `hasSuffix("\n")` does not match a CRLF grapheme. Fixed the helper's terminal-newline detection to inspect the final UTF-8 byte and remove exactly one LF/CRLF. The regression assertions were retained, and the full suite then passed. Launcher code and the other Agent's budget fix were not changed.

## 串行实测补充（2026-12-23）

以上早期静态审阅中的 unknown 和旧预算预测已由主控实测补充：`docs/compact-v2-safe.md` 中 15 段产品轨迹均确认 80/120/300，启动元数据本身不作为证明。普通文本替换路径实际送达了 D1、D2 第二轮及 F1 追问；不等同语音、原任务续接或模型正确理解。系统音频仍不支持。
