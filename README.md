<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/media/glide-night.png">
    <img src="./docs/media/glide-day.png" width="100%" alt="Glide — a floating command bar for macOS">
  </picture>
</p>

<h3 align="center">Give your Mac a task. Follow up in the same bar.</h3>

<p align="center">
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-172C50?style=flat-square&amp;logo=apple">
  <img alt="Apple silicon" src="https://img.shields.io/badge/Apple-silicon-2862DA?style=flat-square">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-AppKit%20%2B%20SwiftUI-E45432?style=flat-square&amp;logo=swift&amp;logoColor=white">
  <img alt="Version 0.20.1" src="https://img.shields.io/badge/version-0.20.1-367FCF?style=flat-square">
  <a href="./LICENSE"><img alt="MIT" src="https://img.shields.io/badge/license-MIT-168575?style=flat-square"></a>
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
      <a href="./docs/media/browser.mp4"><img width="100%" src="./docs/media/browser.gif" alt="Moving tiles in 2048 in Chrome"></a>
      <br><b>Find and play 2048 in Chrome</b>
      <br><a href="./docs/media/browser.mp4?raw=true">▶ Watch demo · 0:44</a>
    </td>
    <td width="50%" align="center">
      <a href="./docs/media/gmail.mp4"><img width="100%" src="./docs/media/gmail.gif" alt="Composing a message and checking the Gmail confirmation"></a>
      <br><b>Compose and send in Gmail</b>
      <br><a href="./docs/media/gmail.mp4?raw=true">▶ Watch demo · 0:16</a>
    </td>
  </tr>
</table>

<sub>Previews are sped up. Both demos use screen recordings. The Gmail edit hides account details, recipients and the inbox.</sub>

<a id="install"></a>

## Install from source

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

**Daily use** · Install to `~/Applications/Glide.app` with a consistent local signing identity. This helps macOS recognize Glide across updates.

```sh
./install-local.sh --setup
open "$HOME/Applications/Glide.app"
```

The first setup creates a self-signed certificate and a non-exportable private key in your login keychain. The signing helper and public certificate live in `~/Library/Application Support/Glide/LocalSigning/`. Setup leaves system trust and permission decisions to you.

<details>
<summary><b>Update an existing daily installation</b></summary>

Quit Glide first, then run these commands from the checkout. Keep the original signing identity and helper.

```sh
git pull --ff-only
./install-local.sh
./install-local.sh --check
open "$HOME/Applications/Glide.app"
```

For a quick build, run `./build.sh` again. macOS may ask for permissions again after an ad hoc rebuild.

</details>

<a id="setup"></a>

## First run

1. Type `Open Safari` and press <kbd>Return</kbd>. With **Target → Automatic**, a recognized app launch runs locally without a model key.
2. Click the **sliders** in the bar. Under **Model**, choose a provider below and configure its credentials. Glide ships without keys.
3. For visual tasks, use **Accessibility** and **Screen Recording** in Settings to open the corresponding panes under **System Settings → Privacy & Security**. Enable Glide for both, then quit and reopen the same copy if macOS requests it.

| Model in Settings | What you need |
| --- | --- |
| **DeepSeek** · default | A Volcengine Ark API key with access to `deepseek-v4-1-flash-1214-261214` on the Ark Coding endpoint. Enter it in **Ark API key**. |
| **GPT-6.3 Astra** | A **Portdan API key** with access to `gpt-6.3-astra`. This route uses the third-party service at `portdan.com`. |
| **Local GPT** | A separately installed CodexBridge running at `http://127.0.0.1:8317/v1`, serving `codex-local`. Glide reads `~/Library/Application Support/CodexBridge/key`. The bridge uses Codex in the cloud. |

> [!IMPORTANT]
> Visual tasks can send your command, recent requests, action history, window images and visible text to the selected provider. Glide can click, type, save files and send messages without asking at every step. Start in a test window with non-sensitive data. **Esc** stops further actions. It cannot undo a send or a save.

<a id="usage"></a>

## Use the floating bar

| Try typing | What to watch for |
| --- | --- |
| `In Chrome, search for SwiftUI` | Glide can open the app automatically. If two apps have similar names, pick the running app under **Target**. |
| `Open the first result` | Follow up in the same app. **New session** clears the conversation and restores automatic targeting. |
| `In VS Code, create a new txt file on the Desktop containing Hello world` | Use a fresh file. Check the saved name, location and contents. macOS may ask for Desktop access. |

- **Run or redirect** · Press <kbd>Return</kbd> or click the arrow to run. Submitting a new instruction during a task cancels the current run and starts the new request.
- **Review** · Click the clock in Settings for **Activity**. If a task stops after a window change, bring the target window forward and check **Target** before retrying.
- **Take over** · Click **Stop** or press <kbd>Esc</kbd>. Leave the target window in front and the pointer idle while Glide works. Keep **Pointer → System** for the first run.

<a id="development"></a>

## Development

Start with the [floating bar](./Sources/Home.swift) and [app selection](./Sources/AppTarget.swift). The [visual loop](./Sources/DiveLoop.swift) connects [window capture](./Sources/DiveWindows.swift), the [model and action protocol](./Sources/DiveProtocol.swift) and [input dispatch](./Sources/DiveInput.swift). The [conversation](./Sources/HomeConversation.swift) keeps up to three short requests and their outcomes in memory for the same running app. Switching models clears this context.

| Command | Purpose |
| --- | --- |
| `./verify.sh` | After building, run local checks for parsing, cancellation, matching, OCR and a 12-target click exercise. |
| `./live-test.sh` | Open a test window and exercise real clicks and typing. Allow the test runner access if prompted and leave the pointer idle. |
| `./Artwork/render.sh` | Regenerate the bundled artwork and app icon. |

These checks run locally. Model availability, website changes and dialog layouts can affect real tasks.

<p align="center"><img src="./Assets/Icon.png" width="48" alt="Glide"><br><sub>Glide for macOS &nbsp;·&nbsp; <a href="./LICENSE">MIT License</a></sub></p>
