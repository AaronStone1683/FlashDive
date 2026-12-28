# Window-relative grounding checks

The geometry test is offline. It does not activate Chrome, invoke accessibility APIs, call a model, send keystrokes or read the desktop.

| Projection test | Reference build 6110e97 | New projection |
|---|---:|---:|
| Full-width page | 6/6 | 6/6 |
| 56 pt left sidebar | 0/6 | 6/6 |
| 56 pt right sidebar | 0/6 | 6/6 |

The reference run checked the previous coordinate converter with the same window, CSS box and focus dimensions. The new run injects a matching AX web-area rectangle for narrow layouts. Each group uses 80%, 100% and 125% zoom, two different editor heights, and a negative desktop origin. These are projection checks with synthetic geometry. They do not measure the availability or latency of AX web areas on a real Mac.

Run `./check-dual.sh` to reproduce the current matrix. It checks both coordinate axes, editor identity, identity-preserving empty-field correction, rejection of ambiguous or occupied fields, and no automatic write by the structure branch. Missing, shifted or mismatched narrow-page calibration must fall back. The calibrated position can only adjust a literal fill near the edge of one empty editor. The existing uninterrupted click and write path remains in use.

Run `node --test Tests/ChromeGesture.test.cjs` and `python3 Tests/CheckChrome.py` to check the single-site grant and the extension in isolated headless Chromium. The latter uses a temporary browser profile, an intercepted fixture page and a private IPC socket. It checks that textarea, search, default input and contenteditable labels work and editor contents never appear in the snapshot.

For a later interactive session, reload the included unpacked extension and test actual left/right sidebars, different display scales, focus movement, late DOM changes and disabled accessibility. If no matching AX web area is available, expect fallback instead of a guessed click. An older browser extension lacks the empty-field bit and cannot authorize an edge correction.
