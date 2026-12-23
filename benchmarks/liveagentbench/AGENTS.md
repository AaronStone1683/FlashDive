Project: real-mac live desktop-agent benchmark. No VM, no new user, no global resets.
Only task-local files and benchmark-owned tabs/windows. Never modify user browser tabs, accounts, calendars, permissions, or unrelated apps.
No secrets in argv/files/logs. Run GUI trials serially. Subagents must not launch/control GUI or run model requests unless explicitly delegated.
Use Python stdlib + plain HTML/JS (no downloads/dependencies without approval/skill).
Evaluation may inspect backend events; tested Glide receives only its normal screenshot/input pipeline, never fixture answers or oracle state.
Immutable run artifacts; retain failures; version rubric/config changes. Do not loosen thresholds to make Glide pass.
Use the contributor's own Git identity. Never commit personal paths, signing pins or credential helpers.
For local candidates, reuse the checkout's fixed --candidate slot; never launch a new app path per model. Do not automate system consent dialogs.
