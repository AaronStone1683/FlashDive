<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/media/flashdive-night.png">
    <img src="./docs/media/flashdive-day.png" width="100%" alt="FlashDive">
  </picture>
</p>

<p align="center"><b>English</b> · <a href="./README.zh-CN.md">简体中文</a></p>

<p align="center">
  <b>An open-source, native macOS desktop assistant inspired by Skydive.</b><br>
  Type or speak a request. FlashDive looks at the target window, clicks, types, or scrolls, then checks the screen again.
</p>

<p align="center">
  <a href="https://github.com/AaronStone1683/FlashDive/releases/latest"><img alt="Latest release" src="https://img.shields.io/badge/release-latest-AE2741?style=flat-square&amp;logo=github"></a>
  <img alt="macOS 15+ Apple silicon" src="https://img.shields.io/badge/macOS-15%2B%20Apple%20silicon-291F26?style=flat-square&amp;logo=apple">
  <img alt="Swift native" src="https://img.shields.io/badge/Swift-AppKit%20%2B%20SwiftUI-D9421E?style=flat-square&amp;logo=swift&amp;logoColor=white">
  <a href="./LICENSE"><img alt="License MIT" src="https://img.shields.io/badge/license-MIT-47343B?style=flat-square"></a>
</p>

<p align="center">
  <a href="https://github.com/AaronStone1683/FlashDive/releases/latest/download/FlashDive.dmg"><b>↓ Download FlashDive.dmg</b></a>
  &nbsp; · &nbsp; <a href="#first-open">First launch blocked?</a>
  &nbsp; · &nbsp; <a href="mailto:zhiyugege@gmail.com?subject=FlashDive%20invite">Request an invite</a>
  &nbsp; · &nbsp; <a href="#source">Build from source</a><br>
  <sub>
    <a href="#demo">Demo</a> &nbsp;·&nbsp;
    <a href="#features">Highlights</a> &nbsp;·&nbsp;
    <a href="#how-it-works">How it works</a> &nbsp;·&nbsp;
    <a href="#install">Install</a> &nbsp;·&nbsp;
    <a href="#quick-start">Quick start</a> &nbsp;·&nbsp;
    <a href="#privacy-safety">Privacy &amp; safety</a> &nbsp;·&nbsp;
    <a href="#source">Build</a> &nbsp;·&nbsp;
    <a href="#faq">FAQ</a>
  </sub>
</p>

---

<a id="demo"></a>

## Demo

<table>
  <tr>
    <td width="50%" align="center" valign="top">
      <a href="https://github.com/AaronStone1683/FlashDive/releases/download/v0.35.1/FlashDive-Newsroom.mp4"><img src="./docs/media/demo-newsroom.webp" width="100%" alt="Open the latest story and copy its headline into TextEdit."></a><br>
      <b>Chrome → TextEdit</b> &nbsp;·&nbsp; <a href="https://github.com/AaronStone1683/FlashDive/releases/download/v0.35.1/FlashDive-Newsroom.mp4">↓ MP4 · 0:16</a><br>
      <sub>Open the latest story and copy its headline into TextEdit.</sub>
    </td>
    <td width="50%" align="center" valign="top">
      <a href="https://github.com/AaronStone1683/FlashDive/releases/download/v0.35.1/FlashDive-Hearts.mp4"><img src="./docs/media/demo-hearts.webp" width="100%" alt="Plot two equations to draw a heart inside a heart."></a><br>
      <b>Graphing in Desmos</b> &nbsp;·&nbsp; <a href="https://github.com/AaronStone1683/FlashDive/releases/download/v0.35.1/FlashDive-Hearts.mp4">↓ MP4 · 0:19</a><br>
      <sub>Plot two equations to draw a heart inside a heart.</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center" valign="top">
      <a href="https://github.com/AaronStone1683/FlashDive/releases/download/v0.35.1/FlashDive-Shopping.mp4"><img src="./docs/media/demo-shopping.webp" width="100%" alt="Switch colors, choose more storage and highlight the price."></a><br>
      <b>Changing your mind</b> &nbsp;·&nbsp; <a href="https://github.com/AaronStone1683/FlashDive/releases/download/v0.35.1/FlashDive-Shopping.mp4">↓ MP4 · 0:29</a><br>
      <sub>Switch colors, choose more storage and highlight the price.</sub>
    </td>
    <td width="50%" align="center" valign="top">
      <a href="https://github.com/AaronStone1683/FlashDive/releases/download/v0.35.1/FlashDive-2048.mp4"><img src="./docs/media/demo-2048.webp" width="100%" alt="Play until a 16 tile appears, then stop."></a><br>
      <b>Voice control in 2048</b> &nbsp;·&nbsp; <a href="https://github.com/AaronStone1683/FlashDive/releases/download/v0.35.1/FlashDive-2048.mp4">↓ MP4 · 0:32</a><br>
      <sub>Play until a 16 tile appears, then stop.</sub>
    </td>
  </tr>
</table>

Click a preview to download the full clip at 1× speed (1920 × 1248, 60 fps). Each recording starts on an open page. A script types the prompts or feeds synthesized speech to the recognizer. FlashDive plans and performs the actions live. The clips are silent with English captions.

[Earlier demo · 2048 and Zhihu ↗](https://github.com/AaronStone1683/FlashDive/releases/download/v0.35.1/FlashDive-Demo.mp4)

<a id="features"></a>

## Highlights

- **Native & lightweight.** Built purely in Swift (AppKit + SwiftUI) with no Python, Node, or Electron runtime — under 10 MB on disk.
- **See–act–verify loop.** Observes the target window before each step, performs one focused action at a time, and verifies the updated frame before continuing.
- **Live Voice** transcribes Mandarin or US English on your Mac by default, with optional Doubao streaming recognition. Click the waveform to start listening. FlashDive decides when to act and queues follow-up requests as you speak.
- **Voice commands in source builds** use punctuation, transitions and short pauses to separate tasks. Clear requests to open an app can run locally. **Jev** or **DeepSeek** decides when other requests are ready.
- **Zero-setup invite or BYOK.** Activate the release DMG offline with an invite code, or plug in your own Ark and TypeSafe API keys stored in your macOS login Keychain.
- **Instant takeover.** Press **Esc**, say **“pause”**, or move your mouse / press a key to stop active execution immediately.

<a id="how-it-works"></a>

## How it works

FlashDive separates speech readiness from visual action planning. Audio is transcribed on your Mac or by Doubao. Once a request is ready, FlashDive captures the target window, asks DeepSeek for the next concrete action, executes it, and re-observes the window until the task finishes or you take over.

```mermaid
flowchart LR
    T["Typed command"] --> P
    V["Local or Doubao ASR<br/>Live Voice"] --> L{"Local speech rules"}
    L -->|Direct app launch| E
    L -->|Other requests| G{"Start decision<br/>Jev or DeepSeek"}
    G -->|ready| P["Visual planner<br/>DeepSeek via Ark"]
    W["Target window<br/>frame & visible text"] --> P
    P -->|one action at a time| E["macOS executor<br/>Accessibility & input"]
    E --> W
    U["You: Esc, pause,<br/>or mouse / keyboard"] -.->|stop immediately| E
```

<a id="install"></a>

## Download and install

> Requires an **Apple silicon Mac** running **macOS 15 or later**.

**Upgrading from an earlier release?** Quit the old app and rename it to `FlashDive.app` in place before updating through the same installation channel. Keep only one copy. Existing invite codes still work. macOS may ask for permissions again. MCP users should update the [executable path](./docs/MCP.md).

1. [Download the latest FlashDive.dmg](https://github.com/AaronStone1683/FlashDive/releases/latest/download/FlashDive.dmg) (self-contained; no Xcode or runtime setup needed).
2. Open the disk image, drag **FlashDive** into **Applications**, eject the disk image, and launch FlashDive from Applications.

If Settings already shows **Local signature**, use the [source update instructions](#source) instead so your local signing identity and permissions stay intact.

<a id="first-open"></a>

### Seeing “FlashDive” Not Opened on first launch?

This release uses an ad hoc signature and has not been notarized by Apple. If macOS says Apple could not verify that FlashDive is free of malware, click **Done**.

1. Confirm the DMG came from this project’s [GitHub Releases](https://github.com/AaronStone1683/FlashDive/releases). Only continue if you trust the source and the checksum matches [`FlashDive.dmg.sha256`](https://github.com/AaronStone1683/FlashDive/releases/latest/download/FlashDive.dmg.sha256) from the same release.
2. Open **Apple menu → System Settings → Privacy & Security**. Scroll down to **Security** and find the message about FlashDive.
3. Click **Open Anyway** and confirm when prompted. If macOS asks for a password, enter your Mac login password in the system dialog.

Missing the button? It usually appears for about an hour after a launch attempt. Open FlashDive from Applications again, then return to Privacy & Security. If macOS says the app is damaged or will harm your Mac, stop the installation. [Apple’s guide](https://support.apple.com/en-us/102445)

<details>
<summary>How do I verify the download?</summary>

If you saved the DMG in Downloads, run this command in Terminal. Compare the 64 hexadecimal characters in the output with the value in `FlashDive.dmg.sha256` from the [same release](https://github.com/AaronStone1683/FlashDive/releases).

```sh
shasum -a 256 ~/Downloads/FlashDive.dmg
```

</details>

<a id="quick-start"></a>

## Quick start

### 1. Grant permissions

Click the sliders icon on the floating bar to open **Settings**. Click each permission row to jump to **System Settings → Privacy & Security** and enable **FlashDive**.

| Permission | What it allows |
| --- | --- |
| **Accessibility** | Click, type, and send keyboard shortcuts |
| **Screen Recording** *(Screen & System Audio Recording on some versions)* | Inspect the target window before each action |
| **Microphone & Speech Recognition** | Live Voice needs microphone access. Apple Speech also needs Speech Recognition. Typing requires neither. |

If FlashDive does not appear in a list, launch it from **Applications** and click the permission in FlashDive Settings again. Where available, use the **＋** button to add `/Applications/FlashDive.app`, then quit and reopen FlashDive if macOS prompts you.

### 2. Choose how to connect

**Option A — Use an invite code (no API setup)**

Email [zhiyugege@gmail.com](mailto:zhiyugege@gmail.com?subject=FlashDive%20invite) to request a FlashDive invite. In the release build, open **Settings**, paste the code into **Invite code**, and click **Activate**. Once you see **Invite active**, DeepSeek and Jev are ready. Activation works offline; model requests require an internet connection. Keep your code private.

**Option B — Use your own API keys**

Open **Settings → Developer**, fill in the fields below, and click **Save in Keychain**.

| Field | Where to get the key |
| --- | --- |
| **Ark API key** | Get a key from the [Volcengine Ark console](https://console.volcengine.com/ark) with access to `deepseek-v4-1-flash-1214-261214` on the Ark Coding endpoint. Used by DeepSeek for visual action planning. |
| **Jev API key** *(optional)* | Get a key from the [TypeSafe console](https://console.typesafe.ai/). Used for voice decisions and optional visual recovery. Leave empty to use DeepSeek for that decision. |

In v0.47 source builds, vision and AX or DOM race to propose a low-risk click. A verified button, menu or text field can win even if its label differs from your wording. If a navigation click has no visible effect, FlashDive can try one distinct, verified alternative before asking Jev. Focusing a recognized text field does not trigger a second click. Enable **Settings → Jev visual recovery** to allow this last step.

In v0.47 source builds you can also enable **Parallel planning**. Activate an invite or save your primary key first. Under **Settings → Developer**, enter a different Ark key and click **Save second key**. Return to Settings and switch on **Parallel planning**. This can add one Ark request per eligible step. To remove the key, clear the second field and save it. Your primary access stays intact.

**Optional Chrome integration**. Enable **Structure context** to include visible headings and groups. Run `bash "/Applications/FlashDive.app/Contents/Resources/install-chrome.sh"`, then open `chrome://extensions`, enable Developer mode and load the unpacked folder `~/Library/Application Support/FlashDive/Chrome`. Click the extension on a site to grant or revoke access. Without a usable DOM, FlashDive can still use macOS Accessibility or vision.

FlashDive saves your invite code or personal keys in the Mac login Keychain. Switching access methods replaces the saved credentials; click **Forget** to remove them. Personal keys draw from your own provider quota.

### 3. Type or speak

- **Type a command.** Enter “Open Safari” and press **Return** or click the send arrow. Then try “Search for Zhihu.” Leave **Target** on **Automatic** to let FlashDive choose the app. Open the clock in Settings to review **Activity**.
- **Browser follow-ups in v0.52.0 source builds.** After opening a results page, try “Open the second result.” FlashDive checks the previous browser window before acting. It includes at most the last completed request when the window and title still match. If the original window is unavailable, bring it forward and retry. For a new task, name the site or choose **New session** in Settings.
- **Live Voice.** Choose the on-device language in **Settings → Live Voice → Local language**. With the bar empty, click the waveform and say “Open Safari.” Pause, then say “Search for tomorrow’s weather in Shanghai.” FlashDive decides when to act and keeps listening during tasks. Choose Jev or DeepSeek under **Start decision**.
- **Short pauses in source builds** With automatic targeting, try “Open Calendar, then show tomorrow’s schedule.” FlashDive can launch a uniquely identified app and keep the rest of the request. A distinct Chinese app name can also trigger after 180 ms of silence and 150 ms of stable text. Names ending in Latin letters or digits wait for a clause boundary. Look for `Local pause` or `Local clause` in Activity. Corrections can cancel pending actions. Apps that have already opened stay open.
- **Switch back to typing.** Typing stops listening and cancels the active voice task. Your text stays in the bar until you send it. Clearing the bar leaves the microphone off until you click the waveform again.
- **Doubao streaming recognition (optional).** Activate an invite or save developer access first. [Enable streaming ASR 2.0 with Volcengine](https://docs.volcengine.com/docs/doubao-voice/realtime-voice-access-guide?lang=zh), enter its separate key under **Settings → Live Voice → Volcengine Speech API key** and click **Save & use Doubao**. Invites do not include this service. Volcengine receives live audio and custom vocabulary while listening. Charges may apply.
- **Switching recognizers.** Wait for **Listening…** before speaking. Check **Activity** for the active recognizer. If Doubao disconnects, repeat the unfinished command after local recognition starts. FlashDive uses SenseVoice when installed and enabled, otherwise Apple Speech. Restart the mic to retry Doubao. Turn off **Prefer Doubao ASR** for local transcription or click **Remove key** to delete just the speech key.
- **Pause, stop & vocabulary.** Say **“pause”** to interrupt the current task while keeping the mic listening. Press **Esc** or click the waveform again to stop both listening and execution. Add names or app titles to **Voice vocabulary** (comma-separated) to improve recognition.

### 4. Try drawing and voice in v0.35

- **Speak in stages.** Say “Open my browser”, then “Search for tomorrow’s weather in Shanghai”. FlashDive checks meaningful breaks and short pauses. While you finish a thought, it can take up to two navigation steps in the current window, such as opening a menu or scrolling. Corrections cannot undo actions already taken.
- **Draw on screen.** Click the brush or focus the bar and press **⌥D**. The bar stays visible and Live Voice can keep listening. Choose a pen, marker, arrow, oval, rectangle or eraser. Tap a color or the width dot. Use **⌘Z** and **⇧⌘Z** on the canvas. Click **Done** to keep the ink and interact with the app underneath. Press **Esc** or right-click the brush and choose **Clear ink** to erase it.
- **Point with ink.** Circle text or point an arrow inside one window. When the selection button appears, type or say “Translate this” or “Copy the marked title to Notes”. **The next visual request sends the entire target window image with your marks and their positions to the model.** Click the selection button to detach the reference and keep the drawing. It is single-use and expires after two minutes. Clear and redraw if you scroll, the content changes, or you switch windows.
- **Ask for a walkthrough.** Bring a window forward and say “Circle the title, point to the next step and explain it in a caption.” Once your phrase is stable, FlashDive checks the drawing before playing back curves, highlights, rotated ovals, arrows, labels and captions. Strokes animate with Metal when available and appear immediately with Reduce Motion. Labels can point to text detected in the current screenshot. AI marks clear on scroll, when you change windows or after about 12 seconds.
- **Draw an illustration.** Try “Draw a rocket on the right.” FlashDive traces and colors a vector chosen by the model for familiar objects. It can draw custom curves for abstract shapes. The offline catalog uses [Microsoft Fluent Emoji](https://github.com/microsoft/fluentui-emoji) flat vectors under the [MIT license](Assets/FluentEmoji-LICENSE.txt). An annotation leaves the underlying document unchanged. Regular UI actions still run one step at a time.
- **Global shortcuts** are off by default. Enable them in **Settings → Global shortcuts**. Press **⌃⇧⌘V** to toggle Live Voice and **⌃⇧⌘G** to show or hide the bar. With global shortcuts enabled, **⌥D** also works from other apps.
- **Ask about an area.** Focus the bar and press **⇧⌘R**, or choose **Settings → Select area**. Drag inside one window, ask “What does this button do?” and open **Activity** to see the answer. The selection applies to the next command. Reselect after two minutes or if the window moves. **The model sees the full target window with a blue outline.** Hide sensitive content first.
- **Copy excerpts between apps.** Try “Search for news about DeepSeek”, then “Copy the previous results to Notes”. FlashDive keeps up to eight turns in memory for 15 minutes each. You can also say “Copy the first article title on this page to Notes”. FlashDive reads the source window, switches to the named app and checks the inserted text against the new screenshot. If the page requires sign-in, open it yourself and retry. FlashDive can copy up to three matching excerpts verbatim. If nothing matches, provide the text directly. **Settings → New session** resets task memory. Clear the separate activity log with **Activity → Clear**.
- **Inspect progress.** Open **Activity** with the clock icon to see voice decisions, capture, OCR, model and input times. If the same actions recur on unchanged screens, FlashDive can try a different route and log why it stopped.
- **MCP.** Follow the [local setup guide](docs/MCP.md) to start a separate FlashDive process over stdio. The normal app starts no MCP server. Approve each external task once.

<a id="privacy-safety"></a>

## Privacy and safety

### What stays on your Mac vs. what leaves it

| Data | Where it goes | When |
| --- | --- | --- |
| **Microphone audio & custom vocabulary** | Local by default, Volcengine with Doubao enabled | Only streamed while Doubao is listening, including background audio during pauses |
| **Invite code & API keys** | **Stays in your macOS login Keychain** | Stored locally; click **Forget** to delete |
| **Telemetry & analytics** | **None** | Never collected |
| **Transcript segments & last voice command** | Jev (TypeSafe) or DeepSeek (Volcengine Ark) | During **Live Voice** start decisions |
| **Current window image, request, app, last click, optional label and recent action hints** | Jev (TypeSafe) | After ineffective navigation clicks when no valid alternative remains and visual recovery is on |
| **Command, app, recent action names and filtered control names, roles, centers, last effect and optional group headings** | DeepSeek via a second Ark key | During parallel planning when the focused window exposes usable controls |
| **Instructions, recent context, explicitly requested cross-app excerpts, action history, target window images, selected ink & visible text** | DeepSeek via Volcengine Ark | During visual task execution |

### Safety controls

- **Immediate interrupt.** Press **Esc** to stop both listening and execution. During active visual runs, moving the mouse or pressing keys triggers operator takeover and halts the task immediately.
- **Sensitive actions pause for review.** FlashDive is instructed to stop and hand control back (`confirm`) on passwords, payments, deletions, or unconfirmed external sends.
- **Test safely first.** FlashDive acts directly in the foreground app. Try it in a test window without sensitive data first — stopping prevents future actions, but cannot undo an already-sent message or saved change.

<a id="source"></a>

## Build from source

Requires an **Apple silicon Mac**, **macOS 15 or later**, and **Xcode or Command Line Tools** with the macOS 15 SDK or newer. Source builds use your own API keys by default; for invite access, download the release DMG above.

```sh
git clone https://github.com/AaronStone1683/FlashDive.git
cd FlashDive
./build.sh
open build/FlashDive.app
```

### Keep permissions across local rebuilds

Ad hoc builds get a new signature on each rebuild, which resets macOS privacy permissions. For regular local updates, quit FlashDive and install a consistent local signing identity:

| Scenario | Command |
| --- | --- |
| First install into `~/Applications` | `./install-local.sh --setup` |
| Back up and migrate an ad hoc build from `/Applications` | `./install-local.sh --migrate` |
| Update an existing locally signed copy | `git pull --ff-only && ./install-local.sh` |

`--setup` creates a local signing certificate and non-exportable private key in your login Keychain. Launch the app at the path printed by the script. After migration, you may need to re-grant permissions and enter personal keys under **Developer**.

### Verification and local checks

```sh
./verify.sh        # Run built-in verification against build/FlashDive.app
./check-home.sh    # Offline home UI checks (add --speech for local speech fixtures)
./check-feed.sh    # Check frame delivery and click guards with synthetic images (add --tsan for Thread Sanitizer)
./check-voice.sh   # Offline voice replay checks (no network or keys by default)
./check-feedback.sh
./check-memory.sh
./check-ink-reference.sh
./check-ink-text.sh
./check-transfer.sh
python3 Tests/CheckMCP.py build/FlashDive.app/Contents/MacOS/FlashDive
```

<a id="faq"></a>

## FAQ

<details>
<summary><b>Why does macOS say FlashDive cannot be verified?</b></summary>

Apple has not notarized this release. See the [first launch guide](#first-open) to check your download and locate **Open Anyway**.

</details>

<details>
<summary><b>Why did Accessibility or Screen Recording stop working after I rebuilt from source?</b></summary>

`./build.sh` produces an ad hoc signature that changes on every compile, and macOS binds privacy permissions to the app’s signing identity. Use `./install-local.sh --setup` once and update with `./install-local.sh` so your permissions carry over across rebuilds.

</details>

<details>
<summary><b>Does FlashDive support Intel Macs or macOS 14?</b></summary>

No. FlashDive targets Apple silicon (`arm64`) and requires macOS 15 or later.

</details>

<details>
<summary><b>Do I need a Jev API key to use Live Voice?</b></summary>

No. If you leave the **Jev API key** field empty under **Settings → Developer**, FlashDive automatically uses DeepSeek (via your Ark key) for voice start decisions. If you have an invite code in the release DMG, both DeepSeek and Jev are configured for you.

</details>

<details>
<summary><b>Where are my invite code and API keys stored?</b></summary>

They are stored in your macOS login Keychain under FlashDive’s service entry, never written to plain-text config files. Switching between an invite code and developer keys replaces the saved entry, and clicking **Forget** removes it immediately.

</details>

<a id="contributing"></a>

## Contributing

Issues and pull requests are welcome. Before opening a PR, build the app and run the offline checks:

```sh
./build.sh
./check-home.sh
./check-voice.sh
```

## License

Released under the [MIT License](./LICENSE).
