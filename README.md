<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/media/glide-night.png">
    <img src="./docs/media/glide-day.png" width="100%" alt="Glide">
  </picture>
</p>

<p align="center"><b>English</b> · <a href="./README.zh-CN.md">简体中文</a></p>

<p align="center">
  <b>Glide is an open-source macOS desktop assistant inspired by Skydive.</b><br>
  Type or speak a request. Glide looks at the target window, clicks, types or scrolls, then checks the screen again.
</p>

<p align="center">
  <a href="https://github.com/AaronStone1683/Glide/releases/download/v0.25.0/Glide.dmg"><b>↓ Download Glide.dmg · v0.25.0</b></a>
  &nbsp; · &nbsp; <a href="mailto:zhiyugege@gmail.com?subject=Glide%20invite">Request an invite</a>
  &nbsp; · &nbsp; <a href="#source">Build from source</a><br>
  <sub>Apple silicon &nbsp; · &nbsp; macOS 15+ &nbsp; · &nbsp; 8.8 MB &nbsp; · &nbsp; <a href="./LICENSE">MIT</a></sub>
</p>

## Demos

<table>
  <tr>
    <td width="50%" align="center">
      <a href="./docs/media/zhihu.mp4"><img width="100%" src="./docs/media/zhihu.jpg" alt="Find Zhihu and browse questions and answers"></a>
      <br><b>Find Zhihu and browse questions and answers</b>
      <br><a href="./docs/media/zhihu.mp4?raw=true">▶ Original recording · 0:57</a>
    </td>
    <td width="50%" align="center">
      <a href="./docs/media/2048.mp4"><img width="100%" src="./docs/media/2048.jpg" alt="Open 2048 in Chrome and play a few moves"></a>
      <br><b>Open 2048 in Chrome and play a few moves</b>
      <br><a href="./docs/media/2048.mp4?raw=true">▶ Original recording · 0:33</a>
    </td>
  </tr>
</table>

## Download and install

1. [Download Glide.dmg](https://github.com/AaronStone1683/Glide/releases/download/v0.25.0/Glide.dmg) on an Apple silicon Mac running macOS 15 or later. The DMG includes everything you need to run Glide.
2. Open the disk image, drag **Glide** into **Applications**, eject the disk image and launch Glide from Applications.
3. This build is ad hoc signed and has no Apple notarization. If macOS blocks it, check the [SHA-256 checksum](https://github.com/AaronStone1683/Glide/releases/download/v0.25.0/Glide.dmg.sha256). If you trust the download, follow [Apple’s instructions](https://support.apple.com/en-us/102445) to use **Open Anyway** in **System Settings → Privacy & Security**.

If Settings already shows **Local signature**, follow the [source update instructions](#source) to keep your signing identity.

## First run

### 1. Grant permissions

Click the sliders on the floating bar to open **Settings**. Click a permission to open **System Settings → Privacy & Security**, then enable **Glide**.

| Permission | What it allows |
| --- | --- |
| Accessibility | Click, type and use keyboard shortcuts |
| Screen Recording, listed as Screen & System Audio Recording on some versions | Inspect the target window before each action |
| Microphone and Speech Recognition | Transcribe speech on your Mac. These are requested when you first use voice and are optional for typing. |

If Glide is missing, open it from Applications and click the permission in Glide Settings again. Where available, use the **＋** button to add `/Applications/Glide.app`. Quit and reopen Glide if macOS asks.

### 2. Choose how to connect

**Use an invite code to skip API setup**

Email [zhiyugege@gmail.com](mailto:zhiyugege@gmail.com?subject=Glide%20invite) to request a Glide invite. In the release build, open **Settings**, paste the code into **Invite code** and click **Activate**. Once you see **Invite active**, DeepSeek and Jev are ready. Activation works offline. Model requests require an internet connection. Keep your code private.

**Use your own API keys**

Open **Settings → Developer**, fill in the fields below and click **Save in Keychain**.

| Field | Where to get the key |
| --- | --- |
| Ark API key | Use the [Volcengine Ark console](https://console.volcengine.com/ark). Your key needs access to `deepseek-v4-1-flash-1214-261214` on the Ark Coding endpoint. DeepSeek plans actions from the target window. |
| Jev API key | Get a key from the [TypeSafe console](https://console.typesafe.ai/). Jev decides when a spoken request is actionable. Leave this field empty to use DeepSeek for that decision. |

Glide saves your invite or personal keys in the Mac login keychain. Switching access methods replaces the saved credentials. Click **Forget** to remove them. Personal keys use your own provider quota.

## Type or speak

Type **“Open the browser”** in the floating bar and press **Return**. When the browser opens, try **“Search for Zhihu.”** Leave **Target → Automatic** enabled to let Glide find the app, or select one yourself. Open the clock icon in Settings to see **Activity**.

Choose Mandarin or US English under **Settings → Language**, then select a **Voice** mode.

- **Dictate** turns speech into a draft. Click the waveform, speak, review the text and press **Return** to run it.
- **Live Voice** starts tasks automatically. Choose Jev or DeepSeek under **Start decision**. With an empty bar, click the waveform and say “Open the browser.” Pause, then say “Search for tomorrow’s weather in Shanghai.” If the first decision on a complete phrase is to wait, Glide checks again after about a second of silence. You can continue speaking during a task.
- **Pause or stop.** Say “pause” to interrupt the task and keep listening. Press **Esc** or click the waveform again to stop both listening and execution. Add names or app titles to **Voice vocabulary**, separated by commas.

> [!IMPORTANT]
> Glide can act directly in the foreground app. Try it in a test window without sensitive data first. Audio stays on your Mac. The voice decision service receives transcript segments and the last voice command. Visual tasks send instructions, recent context, actions, target window images and visible text to DeepSeek through Ark. Esc stops future actions. It cannot undo a sent message or saved change.

<a id="source"></a>

## Build from source

Use an Apple silicon Mac with macOS 15 or later and Xcode or Command Line Tools with the macOS 15 SDK or newer. Source builds use your own API keys by default. For invite access, download the release DMG above.

```sh
git clone https://github.com/AaronStone1683/Glide.git
cd Glide
./build.sh
open build/Glide.app
```

For frequent local updates, use a consistent local signing identity. Quit Glide, then choose the command that matches your installation.

| Installation | Command |
| --- | --- |
| First install into `~/Applications` | `./install-local.sh --setup` |
| Back up and migrate an ad hoc build in `/Applications` | `./install-local.sh --migrate` |
| Update a locally signed copy | Run `git pull --ff-only`, then `./install-local.sh` |

Setup creates a local signing certificate and a non-exportable private key in your login keychain. Launch the app at the path printed by the script. After migration, you may need to grant permissions again and enter personal keys in **Developer**.
