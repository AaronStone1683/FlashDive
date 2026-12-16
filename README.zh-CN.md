<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/media/glide-night.png">
    <img src="./docs/media/glide-day.png" width="100%" alt="Glide — 悬浮在桌面上的 macOS 指令栏">
  </picture>
</p>

<h3 align="center">一句话交代任务，下一句接着做。</h3>

<p align="center">
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-172C50?style=flat-square&amp;logo=apple">
  <img alt="Apple silicon" src="https://img.shields.io/badge/Apple-silicon-2862DA?style=flat-square">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-AppKit%20%2B%20SwiftUI-E45432?style=flat-square&amp;logo=swift&amp;logoColor=white">
  <img alt="Version 0.20.1" src="https://img.shields.io/badge/version-0.20.1-367FCF?style=flat-square">
  <a href="./LICENSE"><img alt="MIT" src="https://img.shields.io/badge/license-MIT-168575?style=flat-square"></a>
</p>

<p align="center">
  <a href="./README.md">English</a> · <b>简体中文</b>
  &nbsp; · &nbsp; <a href="#install">安装</a>
  &nbsp; · &nbsp; <a href="#setup">模型与权限</a>
  &nbsp; · &nbsp; <a href="#usage">使用</a>
  &nbsp; · &nbsp; <a href="#development">开发</a>
</p>

在悬浮栏里输入「用 Chrome 搜索 SwiftUI」，等结果出现，再说一句「打开第一条」。Glide 会记住当前应用里的近期请求。每执行一步，它都会重新查看窗口，让模型根据新画面决定下一步。

<table>
  <tr>
    <td width="50%" align="center">
      <a href="./docs/media/browser.mp4"><img width="100%" src="./docs/media/browser.gif" alt="Chrome 里移动 2048 方块"></a>
      <br><b>在 Chrome 搜索并试玩 2048</b>
      <br><a href="./docs/media/browser.mp4?raw=true">▶ 查看视频 · 0:44</a>
    </td>
    <td width="50%" align="center">
      <a href="./docs/media/gmail.mp4"><img width="100%" src="./docs/media/gmail.gif" alt="Gmail 撰写邮件和发送回执"></a>
      <br><b>用 Gmail 写信并确认发送结果</b>
      <br><a href="./docs/media/gmail.mp4?raw=true">▶ 查看视频 · 0:16</a>
    </td>
  </tr>
</table>

<sub>动图为加速预览。视频取自桌面实录，邮件片段经过剪辑，已隐藏账号、收件人和收件箱。</sub>

<a id="install"></a>

## 从源码安装

需要 **Apple 芯片的 Mac 和 macOS 15 或更高版本**。请安装包含 Swift 和 macOS 15 或更高版本 SDK 的 Xcode 或命令行工具。还没有工具时，可以运行 `xcode-select --install`。仓库处于私有状态时，请使用有访问权限的 GitHub 账号克隆。

```sh
git clone https://github.com/AaronStone1683/Glide.git
cd Glide
```

下面两种安装方式选一种即可。macOS 会分别管理它们的权限。

**快速试用** · 在项目目录生成使用临时签名的应用。

```sh
./build.sh
open build/Glide.app
```

**日常使用** · 固定安装到 `~/Applications/Glide.app` 并沿用同一份本地签名，减少更新后反复授权的情况。

```sh
./install-local.sh --setup
open "$HOME/Applications/Glide.app"
```

首次安装会在登录钥匙串中创建自签名证书和不可导出的私钥。签名工具和公开证书保存在 `~/Library/Application Support/Glide/LocalSigning/`。脚本不会修改系统信任设置或代你授权。

<details>
<summary><b>更新日常使用版</b></summary>

先退出 Glide，保留原来的签名身份和签名工具，然后在项目目录运行以下命令。

```sh
git pull --ff-only
./install-local.sh
./install-local.sh --check
open "$HOME/Applications/Glide.app"
```

如果使用快速试用版，重新运行 `./build.sh` 即可。临时签名发生变化时，macOS 可能要求重新授权。

</details>

<a id="setup"></a>

## 首次配置

1. 在悬浮栏输入 `打开 Safari`，按 <kbd>Return</kbd>。保持 **Target → Automatic**，单纯打开能识别的应用可以在本机完成，无需模型密钥。
2. 点悬浮栏上的**滑杆图标**进入设置。在 **Model** 选择下表中的一个模型并配置凭据。项目不附带密钥。
3. 执行视觉任务前，点设置里的 **Accessibility** 和 **Screen Recording**，前往「系统设置 → 隐私与安全性」，为 Glide 开启「辅助功能」和「屏幕与系统音频录制」。如果 macOS 提示重启应用，请退出并重新打开刚才授权的那一份。

| 设置中的模型 | 配置方法 |
| --- | --- |
| **DeepSeek** · 默认 | 在 **Ark API key** 中填写火山方舟密钥。该密钥需要有权在方舟 Coding 接口调用 `deepseek-v4-1-flash-1214-261214`。 |
| **GPT-6.3 Astra** | 在 **Portdan API key** 中填写能调用 `gpt-6.3-astra` 的密钥。请求发往第三方服务 `portdan.com`。 |
| **Local GPT** | 另行安装并启动 CodexBridge，在 `http://127.0.0.1:8317/v1` 提供 `codex-local`。Glide 从 `~/Library/Application Support/CodexBridge/key` 读取密钥，桥接服务仍会调用云端 Codex。 |

> [!IMPORTANT]
> 视觉任务可能把指令、近期请求、动作记录、窗口截图和可见文字发给所选服务。Glide 可以直接点击、输入、保存文件和发送消息，执行过程中不会逐步确认。建议先在不含敏感信息的测试窗口试用。按 **Esc** 可以停止后续操作，已经发出的消息或保存的文件不会自动撤销。

<a id="usage"></a>

## 使用悬浮栏

| 试着输入 | 操作提示 |
| --- | --- |
| `用 Chrome 搜索 SwiftUI` | Glide 会尝试自动打开目标应用。如果有重名，在 **Target** 中指定已打开的应用。 |
| `打开第一条结果` | 在同一个应用里可以接着提要求。点 **New session** 清空对话并恢复自动选取应用。 |
| `用 VS Code 在桌面新建一个 txt 文件，内容是 Hello world` | 使用新文件，完成后核对保存位置、文件名和内容。macOS 可能要求允许访问桌面。 |

- **执行或改口** · 按 <kbd>Return</kbd> 或点箭头开始。执行中提交新指令，会取消当前任务并开始处理新请求。
- **查看记录** · 点设置里的时钟图标打开 **Activity**。如果任务在切换窗口后停止，先把目标窗口切回前台，核对 **Target** 再试。
- **手动接管** · 点 **Stop** 或按 <kbd>Esc</kbd>。初次使用建议保留 **Pointer → System**，执行时让目标窗口保持在前台，暂时不要移动鼠标。

<a id="development"></a>

## 参与开发

从[悬浮栏](./Sources/Home.swift)和[应用选择](./Sources/AppTarget.swift)开始阅读。[视觉执行循环](./Sources/DiveLoop.swift)负责串联[窗口捕获](./Sources/DiveWindows.swift)、[模型与动作协议](./Sources/DiveProtocol.swift)和[输入执行](./Sources/DiveInput.swift)。[会话模块](./Sources/HomeConversation.swift)在内存中保留同一运行中应用最近三次请求的摘要和执行状态。切换模型会清空这段上下文。

| 命令 | 用途 |
| --- | --- |
| `./verify.sh` | 构建后检查解析、取消、匹配、文字识别和 12 个目标的点击表现。 |
| `./live-test.sh` | 打开测试窗口，执行真实点击和输入。若系统提示，请给测试进程授权，测试时不要移动鼠标。 |
| `./Artwork/render.sh` | 重新生成应用内置插画和图标。 |

这些测试在本机运行。实际任务还会受到模型可用性、网页改版和对话框布局的影响。

<p align="center"><img src="./Assets/Icon.png" width="48" alt="Glide"><br><sub>Glide for macOS &nbsp;·&nbsp; <a href="./LICENSE">MIT License</a></sub></p>
