# FlashDive 0.60 local acceptance

## New behavior

- An explicit typed follow-up starting with “Then” or “然后” can wait for the running task. One request fits in the slot. A new explicit follow-up replaces it. An interruption clears the slot. A changed selection, failure, or expiry prevents automatic execution. An independent new request still replaces the current task.
- Ordinary successful steps use the existing planner. A suspected loop, unexplained finish, abrupt change of course or blocked step can use the same visual model for a read-only second opinion. This shares the current task and target frame with the configured visual provider and may incur an extra request. At most three of these checks are attempted in a loop. A verdict can never write or supply coordinates. Jev remains a separate recovery path for ineffective clicks.
- Prior instructions and visible facts are scoped to the session. Browser continuity relies on an authorized extension for stronger document identity. Without it the context is restricted. Confirmed text from other applications can be transferred only via explicit requests. See [memory checks](rolling-memory-057.md).
- [Voice examples](../voice-replay-058.md) and [watch mode](../v0.59.zh-CN.md) document the opt-in paths. Watch mode uses the current visible window only. It may send its screenshot to the selected model up to eight times during a two-minute watch, followed by normal planning only for explicit follow-up instructions.
- Under Activity, expand timing details and use Copy report. Durations start at task acceptance. Action and request counts are internal control-loop metrics. They exclude ASR and entry routing. A completed run is never a benchmark label on its own.

## Run without touching the desktop

From the repository root on an Apple Silicon Mac, use the system Swift toolchain, Node and Python with Playwright and its Chromium runtime already installed.

    nice -n 15 ./check-offline.sh
    node --test Tests/ChromeGesture.test.cjs
    python3 -B Tests/CheckChrome.py
    python3 -B Bench/practice.py "$(mktemp -d)/practice" --repeats 3

These replay isolated Swift checks and the [practice environment](../../Bench/practice.md). The headless voice suite bypasses the legacy window hotkey check. No cloud inference or real microphone test is included. Use the [scorer](../../Bench/README.md) to keep external observations separate from model claims.

## Interactive session only

Use an isolated browser profile and temporary documents. Compare the baseline first and keep each build at the same installed path, with only one instance running. Verify first-launch permissions, saved credential availability by status only, Chrome extension reload, typing with IME, transparent overlays, and cancel with Esc. Keep real accounts and messages out of the run. Repeat the test matrix on the same hardware. Compare final state, first correct visible effect, redundant actions, side effects and total time. Report incomplete cases and route failures in the denominator. Do not infer a user-facing speedup from the repeated-frame cache check.
