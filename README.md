<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/media/glide-night.png">
    <img src="./docs/media/glide-day.png" width="100%" alt="Glide — a floating command bar for macOS">
  </picture>
</p>

<p align="center">
  <a href="https://github.com/AaronStone1683/Glide/releases/download/v0.24.3/Glide.dmg"><b>↓ &nbsp;Download Glide.dmg v0.24.3</b></a> &nbsp; · &nbsp; Apple silicon &nbsp; · &nbsp; macOS 15+ &nbsp; · &nbsp; 8.7 MB
</p>

<h3 align="center">Give your Mac a task. Follow up in the same bar.</h3>

<p align="center">
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-291F26?style=flat-square&amp;logo=apple">
  <img alt="Apple silicon" src="https://img.shields.io/badge/Apple-silicon-673044?style=flat-square">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-AppKit%20%2B%20SwiftUI-D9421E?style=flat-square&amp;logo=swift&amp;logoColor=white">
  <img alt="Source 0.24.3" src="https://img.shields.io/badge/source-0.24.3-AE2741?style=flat-square">
  <a href="./LICENSE"><img alt="MIT" src="https://img.shields.io/badge/license-MIT-47343B?style=flat-square"></a>
</p>

<p align="center">
  <b>English</b> · <a href="./README.zh-CN.md">简体中文</a>
  &nbsp; · &nbsp; <a href="#install">Install</a>
  &nbsp; · &nbsp; <a href="#setup">Setup</a>
  &nbsp; · &nbsp; <a href="#usage">Usage</a>
  &nbsp; · &nbsp; <a href="#development">Development</a>
</p>

Type **“In Chrome, search for SwiftUI.”** Once the results appear, try **“Open the first result.”** Glide remembers recent requests in that app. After each action, it takes a fresh look at the window so the model can decide what to do next.

<table>
  <tr>
    <td width="50%" align="center">
      <a href="./docs/media/meeting.mp4"><img width="100%" src="./docs/media/meeting.gif" alt="Glide sets a meeting for 4 PM tomorrow and checks the WeCom confirmation"></a>
      <br><b>Schedule a meeting in WeCom for 4 PM tomorrow</b>
      <br><a href="./docs/media/meeting.mp4?raw=true">▶ Watch demo · 0:44</a>
    </td>
    <td width="50%" align="center">
      <a href="./docs/media/browser.mp4"><img width="100%" src="./docs/media/browser.gif" alt="Glide opens 2048 in Chrome and merges numbered tiles"></a>
      <br><b>Open 2048 in Chrome and play a few moves</b>
      <br><a href="./docs/media/browser.mp4?raw=true">▶ Watch demo · 0:34</a>
    </td>
  </tr>
</table>

<sub>Click either preview to watch the original screen recording at normal speed. The GIFs show the full screen at 4× speed.</sub>

<a id="install"></a>

## Install Glide

> **Already using a locally signed build?** If Settings shows **Local signature**, use the [local update script](#development). Replacing that copy with the DMG changes its signing identity and may require fresh permissions.

1. [Download Glide.dmg v0.24.3](https://github.com/AaronStone1683/Glide/releases/download/v0.24.3/Glide.dmg) on an Apple silicon Mac running macOS 15 or later. For a private repository, sign in with a GitHub account that has access.
2. Open the disk image and drag **Glide** into **Applications**. Eject the image and launch Glide from Applications. The disk image includes the app and its resources. No source checkout, Xcode or command line tools are required.
3. If upgrading, quit the earlier app first. Glide has a separate app identity from OpenDive, so grant access to Glide and enter your own key.

This build is ad hoc signed and has no Apple notarization. If macOS blocks it, verify the source and [SHA-256 checksum](https://github.com/AaronStone1683/Glide/releases/download/v0.24.3/Glide.dmg.sha256) before following [Apple’s guidance for opening apps safely](https://support.apple.com/en-us/102445). Keep system protections enabled.

<a id="setup"></a>

## First run

1. Type `Open Safari` and press <kbd>Return</kbd>. With **Target → Automatic**, a recognized app launch runs locally without a model key.
2. Click the **sliders** and enter your **Ark API key**. Visual tasks use **DeepSeek** through Volcengine Ark. The key needs access to `deepseek-v4-1-flash-1214-261214` on the Ark Coding endpoint. Glide ships without keys. The DMG build keeps keys for this session. In the signed local build, choose **Save in Keychain** after entering or changing keys. **Forget** removes both saved keys.
3. For visual tasks, use **Accessibility** and **Screen Recording** in Settings to open the corresponding panes under **System Settings → Privacy & Security**. Enable Glide for both, then quit and reopen the same copy if macOS requests it.

> [!IMPORTANT]
> Visual tasks can send your command, recent requests, action history, window images and visible text to DeepSeek via Ark. Glide can click, type, save files and send messages without asking at every step. Start in a test window with non-sensitive data. **Esc** stops further actions. It cannot undo a send or a save.

<a id="usage"></a>

## Use the floating bar

| Try typing | What to watch for |
| --- | --- |
| `In Chrome, search for SwiftUI` | Glide can open the app automatically. If two apps have similar names, pick the running app under **Target**. |
| `Open Chrome` → `Open Gmail` | Submit these separately. The second request stays in the browser unless you specify another app. |
| `Open the first result` | Follow up in the same app. **New session** clears the conversation and restores automatic targeting. |
| `In VS Code, create a new txt file on the Desktop containing Hello world` | Use a fresh file. Check the saved name, location and contents. macOS may ask for Desktop access. |

- **Run or redirect** · Press <kbd>Return</kbd> or click the arrow to run. Submitting a new instruction during a task cancels the current run and starts the new request.
- **Review** · Click the clock in Settings for **Activity**. If a task stops after a window change, bring the target window forward and check **Target** before retrying.
- **Take over** · Click **Stop** or press <kbd>Esc</kbd>. Leave the target window in front and the pointer idle while Glide works. Keep **Pointer → System** for the first run.

### Open an entry or close one tab

- `Open Clash` matches Clash Verge when the first word uniquely identifies the app. Exact names take precedence.
- `Close the current tab` sends one close command to the browser. `Close Example tab` looks for a visible title and its close button. Closing the last tab can close the window.
- `Close Clash` targets the front window using standard macOS window controls. `Quit Clash` asks the app to quit normally.

If a name cannot be resolved, Glide reads visible desktop text locally. The desktop image is never uploaded or saved. DeepSeek may receive the matched window to locate a control. Follow-ups stay in the previous app unless you specify another app or request a desktop lookup. Hidden labels, icon-only entries and duplicate titles can prevent a match. Check **Activity** before retrying a close.

### When a task gets stuck

Glide v0.24.3 uses the v0.21.0 visual loop. DeepSeek receives the same full instructions with each window screenshot and chooses one action at a time. Thinking stays off. If the model returns `confirm`, Glide stops immediately. For a missing label or an unchanged click target, Glide can request a new plan up to twice before stopping.

After a drag, Glide can follow a new window opened by the same app within 2.5 seconds. It captures a fresh frame and discards the original coordinates. Switching to a different app or an unrelated existing window still stops the task.

Click the clock to open **Activity**. Errors stay in the log without opening a popover. When the model hands control back, **Edit original request** restores the instruction to an empty bar for review. Check what already happened before resubmitting, especially after a possible send or save. Pressing **Esc** or taking over stops the task.

### Live Voice · continuous commands

1. In **Settings → Voice**, choose **Live Voice**. Set **Start decision** to **Jev** and enter your TypeSafe key. You can explicitly choose **DeepSeek** to use your Ark key for this decision instead. Visual planning still needs Ark.
2. Click the orange waveform on the empty bar. Say “Open the browser”, then “Search for the weather in Shanghai”. The bars respond to your voice. Type a command to switch to the send arrow.
3. Say “pause” to halt the current operation and keep listening for another instruction. A correction cancels pending visual steps and uses a fresh window observation. Press **Esc** or click the waveform again to end listening and execution. Typing into Glide also ends listening.

**Speak in steps.** Glide finds boundaries from punctuation, conjunctions, pauses between recognized words and final transcripts. Jev decides whether a segment is actionable. Glide keeps incomplete speech for the next decision. DeepSeek plans one action per window observation, with follow-ups queued in spoken order.

During uninterrupted speech, Glide also checks stable prefixes. It may launch a uniquely named app or try one navigation step, such as scrolling or clicking a unique visible label. It records the step and checks a new frame before continuing. A partial prefix cannot type data. Recognition changes, ambiguous targets, icon-only controls and network latency can delay action.

**Help recognition.** Enter up to 24 comma-separated names or technical terms in **Settings → Voice vocabulary**. These hints stay in local preferences and apply the next time you start the mic. Check the actual address before sending.

Audio stays on the Mac. The selected decision service receives partial transcripts and the previous voice command. Each decision may use API credit. The Jev request contains no window image. An unavailable service stops listening and logs the problem in **Activity** without switching providers. Background speech and recognition errors can trigger actions. Use a test window first. Stopping cannot undo completed operations.

### Dictate a command

In **Settings → Voice**, choose **Dictate** for manual submission. Click the orange waveform or the microphone next to your draft and grant Microphone and Speech Recognition access when prompted. **Settings → Language** offers Mandarin by default and US English. Recognition runs on device. If your language is unavailable, check **System Settings → Keyboard → Dictation** and your input device.

1. Position the caret or select text to replace. Start speaking when the orange waveform starts moving.
2. Click the waveform again or press <kbd>Return</kbd> once to finish dictation. Pauses and recognition results never run a task. Click **×** or press <kbd>Esc</kbd> while dictating to restore the original draft.
3. Review names, dates and file paths. When the arrow returns, click it or press <kbd>Return</kbd> to run the edited command. Submitted text follows the same path as typed instructions.

<a id="development"></a>

## Development

Start with the [floating bar](./Sources/Home.swift) and [app selection](./Sources/AppTarget.swift). The [visual loop](./Sources/DiveLoop.swift) connects [window capture](./Sources/DiveWindows.swift), the [model and action protocol](./Sources/DiveProtocol.swift) and [input dispatch](./Sources/DiveInput.swift). The [conversation](./Sources/HomeConversation.swift) keeps up to three short requests and their outcomes in memory for the same running app.

### Install from source

Use an **Apple silicon Mac running macOS 15 or later**. Install Xcode or the Command Line Tools with Swift and the macOS 15 SDK or newer. Run `xcode-select --install` if you need the tools. Cloning a private repository requires a GitHub account with access.

```sh
git clone https://github.com/AaronStone1683/Glide.git
cd Glide
```

Choose one of the following builds. They use separate macOS permission entries.

**Quick try** · Build an ad hoc signed app in the checkout.

```sh
./build.sh
open build/Glide.app
```

**Daily use** · Locally signed builds

Quit Glide first and choose the command that matches your installation.

| Existing installation | Run once |
| --- | --- |
| Ad hoc Glide in `/Applications` | `./install-local.sh --migrate` backs up the old app and replaces it in place |
| No installation | `./install-local.sh --setup` installs to `~/Applications/Glide.app` |

Setup creates a self-signed certificate and a non-exportable private key in the login keychain. Keep the signing helper, public certificate and location marker in `~/Library/Application Support/Glide/LocalSigning/`. macOS may ask again for Accessibility, Screen Recording, Microphone or Speech Recognition when you first migrate. The installer leaves system trust and privacy decisions to macOS.

Look for **Local signature** in Settings. **Save in Keychain** stores both Ark and Jev keys in the login keychain. Normal launches restore saved keys and the voice mode with the mic off. Tests and temporary CLI sessions use separate credentials.

<details>
<summary><b>Update an existing daily installation</b></summary>

Quit Glide and update the checkout. Run the commands below and reopen the app at the printed path. Avoid replacing it with an ad hoc DMG build.

```sh
./install-local.sh
./install-local.sh --check
```

The installer reuses the signing identity and path, checks both builds’ designated requirements and keeps the old installation on a mismatch. macOS can still request permission renewals. This local flow does not download or install GitHub releases in the background.

</details>

### Checks and packaging

| Command | Purpose |
| --- | --- |
| `./check-home.sh` | Check bar resizing, marked text, rapid typing, draft recovery and Return behavior. |
| `./check-voice.sh` | Test interrupted decisions, early launch and follow-ups offline. Add `--jev` and provide the key on stdin to replay synthetic Mandarin through Jev. Desktop actions are intercepted. |
| `./check-voice.sh --form` | Supply Ark and Jev keys on separate stdin lines, in that order. Tests early navigation in a disposable project dashboard with synthesized Mandarin. Requires Accessibility and Screen Recording. DeepSeek receives the test window image. |
| `./check-home.sh --speech` | Include on-device recognition of synthesized Mandarin and English samples without recording a microphone. |
| `./package.sh` | With `dmgbuild==2.0.0` on your packaging path, build `build/Glide.dmg` and its checksum. |
| `./verify.sh` | After building, run local checks for parsing, cancellation, matching, OCR and a 12-target click exercise. |
| `./live-test.sh` | Open a test window and exercise real clicks and typing. Allow the test runner access if prompted and leave the pointer idle. |
| `./Artwork/render.sh` | Regenerate the app icon, console artwork and light and dark README banners. |

These checks run locally. Model availability, website changes and dialog layouts can affect real tasks.

<p align="center"><img src="./Assets/Icon.png" width="48" alt="Glide"><br><sub>Glide for macOS &nbsp;·&nbsp; <a href="./LICENSE">MIT License</a></sub></p>
