# FlashDive 0.60.1 · Conditional outcome review

Normal planning still returns one executable action. The first line can be dispatched immediately. After a click, an optional line starting with `~` can describe the visible item. The app checks its format and samples it without waiting. This hint is untrusted. It never becomes an instruction, a confirmed milestone, a structural-planner input or a log entry.

The visual loop retains one encoded pre-click frame in memory. A subsequent action replaces or discards it. Reuse requires the same window, bounds, title stamp and action version. A small change or a change away from the click can leave the target ambiguous. If no name is available, the next regular visual request can include the earlier image once for that action. Only the latest image is for targeting. This may increase image tokens even when no extra request is made.

An extra DeepSeek request is reserved for suspected premature completion, blocked progress, a loop or a suspicious change of direction. After weak feedback, a click on the same control or near the old coordinates is checked **before** dispatch. A positive result ends the task. An uncertain result stops it. A request to continue cannot authorize that same click. There is one review per action version, up to three per execution loop. A continuous run of weak feedback triggers the generic stall check only once. Explicit repeat risk and disputed completion are separate signals. Jev remains a separate click recovery path.

The review receives the current image and, when available, the matching previous image, the previous point, a filtered name if available, progress and the proposed action. The confirmed waiting condition and the requested follow-up are distinguished. Screenshots go to the configured primary visual provider. No new screenshot storage or additional provider is required.

## Regression checks

Run `./check-feedback.sh`, `./check-dual.sh` and `./check-watch.sh`. The tests exercise request construction, image ordering, evidence isolation, streaming annotations, trigger selection, request limits, arbitration and window monitoring.

Use a controlled browser profile for live checks. In the practice page, open the second item and repeat with new names. Deliberately select the first item as a negative control. Try one correct and one incorrect PDF, a window that never opened, and an extra window. For a waiting task, compare page events with dispatched clicks and the final result. A positive review requires visible evidence. Track completion separately from the number of clicks and extra requests.

## Design references

- [MiniSkydive action history and cycle detection](https://github.com/MiG-NJU/MiniSkydive/blob/71742efba690059208d39fcbf070f58c3f7e0af2/src/skydive_agent/agent/runtime.py#L985-L993)
- [SlimSkydive target and position matching](https://github.com/Mosi-AI/SlimSkydive/blob/899f60875e7d80a3fe3490176dafbbd2b1d7e937/Sources/SlimSkydiveCore/Actions.swift#L171-L191)
