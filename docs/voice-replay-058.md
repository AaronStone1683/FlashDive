# Live Voice navigation and interruption checks

Run `./check-voice-navigation.sh` on Apple Silicon. It builds the actual voice pipeline in an isolated CLI test, uses synthetic text and a mock Doubao socket with generated silence, and replaces the window and event sinks. The UI hotkey test is excluded. The test never needs a microphone, screen capture, user API key or network connection.

## Scope

- Only a standalone final utterance requesting one scroll or one browser back gesture can take the new local path. Complex, compound and ambiguous speech stays on the ordinary path.
- The target must still match the foreground window captured on the first transcript, including title stamp, selected process and session generation. A change or an obstruction cancels the local gesture. A local action receipt describes dispatch only.
- An explicit pause cancels the gate and seals the recognition segment against late finals. A fresh segment can provide another instruction. A correction with an independent new command can supersede the earlier part after the ASR endpoint. Dictated content stays intact.
- Recent app names bias the on-device Apple recognizer. Doubao receives only the user-configured custom terms as keyword hints.

## Local comparison

Against the local 0.52 checkpoint 6110e97, the 12 complete navigation phrases in VoiceNavigationChecks previously made 12 initial semantic-gate requests in text replay. With a pinned synthetic foreground surface they make 0 and deliver 12 local gestures. The 12 pause variants matched 3 times before the change and all 12 afterwards. An incremental “输入” followed by “输入暂停” used to interrupt the task, and now stays intact. The suite also exercises 20 non-local phrases, six conditional requests, delayed decisions, corrections, accidental duplicate browser navigation, and target changes.

The test prints synthetic endpoint-to-receipt timing only. It excludes speech recognition, real window lookup, hardware events, rendering and application response. Measure speech-end-to-visible-action, ASR accuracy and real interruptions separately during an interactive test window. For the real pass, repeat each phrase on a foreground document and in a browser, switch windows mid-utterance, try a sidebar and a covered center point, and check that a stopped task never resumes on a delayed response.
