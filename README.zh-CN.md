<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/media/flashdive-night.png">
    <img src="./docs/media/flashdive-day.png" width="100%" alt="FlashDive">
  </picture>
</p>

<p align="center"><a href="./README.md">English</a> · <b>简体中文</b></p>

<p align="center">
  <b>一款受 Skydive 启发的开源原生 macOS 桌面助手。</b><br>
  用文字或语音告诉 FlashDive 要做什么。它会观察目标窗口，点击、输入、滚动，并在每次操作后重新核对画面。
</p>

<p align="center">
  <a href="https://github.com/AaronStone1683/FlashDive/releases/latest"><img alt="最新版本" src="https://img.shields.io/badge/release-latest-AE2741?style=flat-square&amp;logo=github"></a>
  <img alt="macOS 15+ Apple silicon" src="https://img.shields.io/badge/macOS-15%2B%20Apple%20silicon-291F26?style=flat-square&amp;logo=apple">
  <img alt="Swift 原生" src="https://img.shields.io/badge/Swift-AppKit%20%2B%20SwiftUI-D9421E?style=flat-square&amp;logo=swift&amp;logoColor=white">
  <a href="./LICENSE"><img alt="MIT 许可" src="https://img.shields.io/badge/license-MIT-47343B?style=flat-square"></a>
</p>

<p align="center">
  <a href="https://github.com/AaronStone1683/FlashDive/releases/latest/download/FlashDive.dmg"><b>↓ 下载 FlashDive.dmg</b></a>
  &nbsp; · &nbsp; <a href="#first-open">首次打开被拦截？</a>
  &nbsp; · &nbsp; <a href="mailto:zhiyugege@gmail.com?subject=FlashDive%20invite">申请邀请码</a>
  &nbsp; · &nbsp; <a href="#source">源码安装</a><br>
  <sub>
    <a href="#demo">演示</a> &nbsp;·&nbsp;
    <a href="#features">核心特性</a> &nbsp;·&nbsp;
    <a href="#how-it-works">工作原理</a> &nbsp;·&nbsp;
    <a href="#install">下载安装</a> &nbsp;·&nbsp;
    <a href="#quick-start">快速上手</a> &nbsp;·&nbsp;
    <a href="#privacy-safety">隐私与安全</a> &nbsp;·&nbsp;
    <a href="#source">源码构建</a> &nbsp;·&nbsp;
    <a href="#faq">常见问题</a>
  </sub>
</p>

---

<a id="demo"></a>

## 演示

<table>
  <tr>
    <td width="50%" align="center" valign="top">
      <a href="https://github.com/AaronStone1683/FlashDive/releases/download/v0.35.1/FlashDive-Newsroom.mp4"><img src="./docs/media/demo-newsroom.webp" width="100%" alt="打开最新一篇新闻，把标题复制到文本编辑。"></a><br>
      <b>Chrome → 文本编辑</b> &nbsp;·&nbsp; <a href="https://github.com/AaronStone1683/FlashDive/releases/download/v0.35.1/FlashDive-Newsroom.mp4">↓ MP4 · 0:16</a><br>
      <sub>打开最新一篇新闻，把标题复制到文本编辑。</sub>
    </td>
    <td width="50%" align="center" valign="top">
      <a href="https://github.com/AaronStone1683/FlashDive/releases/download/v0.35.1/FlashDive-Hearts.mp4"><img src="./docs/media/demo-hearts.webp" width="100%" alt="在 Desmos 里依次输入两个方程，画出双层爱心。"></a><br>
      <b>函数作图</b> &nbsp;·&nbsp; <a href="https://github.com/AaronStone1683/FlashDive/releases/download/v0.35.1/FlashDive-Hearts.mp4">↓ MP4 · 0:19</a><br>
      <sub>在 Desmos 里依次输入两个方程，画出双层爱心。</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center" valign="top">
      <a href="https://github.com/AaronStone1683/FlashDive/releases/download/v0.35.1/FlashDive-Shopping.mp4"><img src="./docs/media/demo-shopping.webp" width="100%" alt="选完绿色改成黑色，再选大容量，标出总价和月供。"></a><br>
      <b>连续修改需求</b> &nbsp;·&nbsp; <a href="https://github.com/AaronStone1683/FlashDive/releases/download/v0.35.1/FlashDive-Shopping.mp4">↓ MP4 · 0:29</a><br>
      <sub>选完绿色改成黑色，再选大容量，标出总价和月供。</sub>
    </td>
    <td width="50%" align="center" valign="top">
      <a href="https://github.com/AaronStone1683/FlashDive/releases/download/v0.35.1/FlashDive-2048.mp4"><img src="./docs/media/demo-2048.webp" width="100%" alt="让 FlashDive 玩一局，合出 16 就停。"></a><br>
      <b>语音玩 2048</b> &nbsp;·&nbsp; <a href="https://github.com/AaronStone1683/FlashDive/releases/download/v0.35.1/FlashDive-2048.mp4">↓ MP4 · 0:32</a><br>
      <sub>让 FlashDive 玩一局，合出 16 就停。</sub>
    </td>
  </tr>
</table>

点击预览下载原速短片（1920 × 1248，60 fps）。录制时预先打开目标页面，用脚本输入指令或向语音识别模块播放合成语音。FlashDive 实时规划并执行操作。视频为静音版，配有英文字幕。

[早期演示 · 2048 与知乎 ↗](https://github.com/AaronStone1683/FlashDive/releases/download/v0.35.1/FlashDive-Demo.mp4)

<a id="features"></a>

## 核心特性

- **纯 Swift 原生轻量**：基于 AppKit 与 SwiftUI 直接构建，不依赖 Python、Node 或 Electron 运行时，安装包不足 10 MB。
- **观察–执行–复核闭环**：每一步操作前先查看目标窗口画面，逐步执行单个明确动作，并在界面更新后重新核对结果。
- **连续语音（Live Voice）** 默认在 Mac 上转写普通话或美式英语，也可以启用豆包实时语音识别。点击声波按钮后，FlashDive 会判断何时开始执行，并接收后续指令。
- **语音分句（源码版）** 根据标点、连接词和短暂停顿识别任务边界。明确的应用启动可在本机判断，其他请求由 **Jev** 或 **DeepSeek** 判断是否可以开始。
- **邀请码免配或自带 Key**：发布版支持离线激活邀请码，也可在 **Developer** 中填入个人 Ark / TypeSafe API Key，统一存入 macOS 登录钥匙串。
- **随时接管**：按 **Esc**、说「暂停」，或直接移动鼠标、敲击键盘，均可立即中止执行。

<a id="how-it-works"></a>

## 工作原理

FlashDive 将「语音启动判断」与「视觉动作规划」拆分协作。可在本机或通过豆包实时转写。当指令确认可执行后，FlashDive 捕获目标窗口画面与可见文字，交由 DeepSeek 规划下一步操作并执行，再重新观察窗口变化，直到任务完成或由你主动接管。

```mermaid
flowchart LR
    T["文字输入"] --> P
    V["本机或豆包转写<br/>连续语音"] --> L{"本地分句"}
    L -->|明确启动应用| E
    L -->|其他请求| G{"启动判断<br/>Jev 或 DeepSeek"}
    G -->|ready| P["视觉规划<br/>DeepSeek（方舟）"]
    W["目标窗口<br/>画面与可见文字"] --> P
    P -->|逐步执行单步动作| E["macOS 执行器<br/>辅助功能与键鼠输入"]
    E --> W
    U["用户：Esc、说「暂停」<br/>或键鼠接管"] -.->|立即停止| E
```

<a id="install"></a>

## 下载与安装

> 需要搭载 **Apple 芯片**、运行 **macOS 15 或更高版本**的 Mac。

**旧版升级**　先退出旧版，在原安装目录将旧应用重命名为 `FlashDive.app`，再按原安装方式更新。请勿同时保留两份应用。原邀请码仍然有效，macOS 可能要求重新授权。使用 MCP 的用户请同步修改[启动路径](./docs/MCP.md)。

1. [下载最新版 FlashDive.dmg](https://github.com/AaronStone1683/FlashDive/releases/latest/download/FlashDive.dmg)（独立安装包，无需 Xcode 或额外运行环境）。
2. 打开 DMG，将 **FlashDive** 拖到 **Applications（应用程序）**，推出磁盘映像，然后从「应用程序」启动 FlashDive。

如果 Settings 中已显示 **Local signature（本机签名）**，请沿用下方[源码更新流程](#source)，以保留原有签名身份与系统权限。

<a id="first-open"></a>

### 首次启动被拦截（“FlashDive” Not Opened）

当前版本使用临时签名，尚未经过 Apple 公证。如果 macOS 提示 Apple 无法验证 FlashDive 是否包含恶意软件，请先点 **完成（Done）**。

1. 确认 DMG 来自本项目的 [GitHub Releases](https://github.com/AaronStone1683/FlashDive/releases)，并核对同一版本的 [`FlashDive.dmg.sha256`](https://github.com/AaronStone1683/FlashDive/releases/latest/download/FlashDive.dmg.sha256)。仅在来源可信且校验值一致时继续。
2. 打开 **苹果菜单 → 系统设置 → 隐私与安全性**，向下滚动到 **安全性**，找到提到 FlashDive 的提示。
3. 点击 **仍要打开（Open Anyway）**，按 macOS 提示确认打开。如需密码，请在系统对话框中输入 Mac 登录密码。

没看到按钮？它通常只在尝试打开后约一小时内出现。请从「应用程序」再次打开 FlashDive，然后回到上述位置。若系统提示应用已损坏或将损坏电脑，请停止安装。[Apple 官方说明](https://support.apple.com/zh-cn/102445)

<details>
<summary>如何核对下载文件？</summary>

如果 DMG 保存在默认的「下载」文件夹，请在「终端」中运行以下命令，将输出的 64 位十六进制字符串与[对应版本](https://github.com/AaronStone1683/FlashDive/releases)的 `FlashDive.dmg.sha256` 文件中的值进行对比。

```sh
shasum -a 256 ~/Downloads/FlashDive.dmg
```

</details>

<a id="quick-start"></a>

## 快速上手

### 1. 开启权限

点击悬浮框右侧的滑杆图标打开 **Settings**，点击下方对应权限即可跳转至「系统设置 → 隐私与安全性」为 **FlashDive** 开启开关。

| 权限 | 用途 |
| --- | --- |
| **Accessibility · 辅助功能** | 点击、输入文字和使用快捷键 |
| **Screen Recording · 屏幕录制** *（部分系统显示为「屏幕与系统音频录制」）* | 每次操作前查看目标窗口画面 |
| **Microphone · 麦克风、Speech Recognition · 语音识别** | 语音输入需要麦克风，使用 Apple Speech 时还需要语音识别权限。纯文字无需开启 |

如果权限列表中没有 FlashDive，请先从「应用程序」启动它，再点击 Settings 中的对应权限。若系统提供 **＋** 按钮，可手动添加 `/Applications/FlashDive.app`，并按提示退出后重新打开 FlashDive。

### 2. 选择接入方式

**方式 A — 使用邀请码（免配 API）**

发邮件至 [zhiyugege@gmail.com](mailto:zhiyugege@gmail.com?subject=FlashDive%20invite) 申请 FlashDive 邀请码。收到后，在发布版中打开 **Settings**，将邀请码粘贴到 **Invite code** 并点击 **Activate**。看到 **Invite active** 后即可使用 DeepSeek 与 Jev。邀请码在本机离线验证，模型调用需要联网。请勿公开分享邀请码。

**方式 B — 使用自己的 API Key**

打开 **Settings → Developer**，填写以下两项后点击 **Save in Keychain**。

| 输入框 | 密钥来源与用途 |
| --- | --- |
| **Ark API key** | 在[火山方舟控制台](https://console.volcengine.com/ark)获取可调用 Ark Coding 接口的密钥，需具备 `deepseek-v4-1-flash-1214-261214` 权限，用于 DeepSeek 视觉规划。 |
| **Jev API key** *（可选）* | 在 [TypeSafe 控制台](https://console.typesafe.ai/)获取，用于语音启动判断和可选的视觉复核。留空时，FlashDive 默认使用 DeepSeek 进行判断。 |

在 v0.47 源码构建版中，视觉与 AX 或 DOM 并行规划低风险点击，谁先通过校验就执行谁。即使指令没有照抄控件名，导航按钮、菜单和输入框聚焦也能优先执行。导航点击无明显效果时，最多尝试一次经过校验的不同落点。已识别的输入框聚焦后不会自动补点。开启 **Settings → Jev visual recovery** 后，仍无法推进时可请求 Jev 重新定位。详见[双路与 Chrome 安装指南](docs/v0.46.zh-CN.md)。

从 v0.47 源码构建时，可选用[双路规划](docs/v0.46.zh-CN.md)。先激活邀请码或保存主密钥，再到 **Settings → Developer** 输入另一把方舟 Key，点击 **Save second key**，返回设置打开 **Parallel planning**。符合条件的步骤可能多用一次方舟请求。清空第二个密钥并保存即可移除，原有授权会保留。 可选开启 **Structure context** 传递分组标题并使用已授权的 Chrome 扩展。

邀请码或个人密钥均保存在这台 Mac 的登录钥匙串中。切换接入方式会替换已保存凭据；点击 **Forget** 可立即清除。使用个人密钥将消耗对应账户的额度。

### 3. 文字与语音操作

- **文字输入**　直接输入「打开浏览器」，按 **Return** 或点发送箭头。打开后可以继续输入「搜索知乎」。在 **Settings** 中把 **Target** 设为 **Automatic** 可自动选择应用，点时钟图标可查看 **Activity**。
- **浏览器续接（v0.52.0 源码版）**　打开搜索结果页后，可以接着说「打开第二条结果」。FlashDive 会先核对上一次操作的浏览器窗口。窗口和标题仍匹配时，最多带入紧邻的上一条已完成指令。原窗口不可用时，将它调到前台再试。另起任务时可以直接说出网站名，或在设置里选择 **New session**。
- **连续语音**　在 **Settings → Live Voice → Local language** 选择本地识别语言。输入框为空时，点击声波按钮启动 **Live Voice**，说「打开浏览器」，稍作停顿后继续说「搜索明天上海的天气」。FlashDive 会自动判断何时执行，任务运行时也能继续说。可在 **Start decision** 选择 Jev 或 DeepSeek。
- **豆包实时识别（可选）**　先激活邀请码或保存开发者密钥，再按[火山引擎接入指南](https://docs.volcengine.com/docs/doubao-voice/realtime-voice-access-guide?lang=zh)开通流式语音识别 2.0。在 **Settings → Live Voice → Volcengine Speech API key** 填入独立的语音服务密钥，点击 **Save & use Doubao**。邀请码不包含这项服务。监听时音频和自定义热词会发给火山引擎，可能产生费用。
- **切换识别方式**　等到 **Listening…** 再说话。在 **Activity** 查看实际使用的服务。豆包连接失败时，本次监听自动切到已启用且可用的 SenseVoice 或 Apple Speech。断线时请重说未完成的指令。重新开启麦克风会再尝试豆包。关闭 **Prefer Doubao ASR** 可仅用本地转写，**Remove key** 只删除语音密钥。
- **源码版的短停顿**　在自动选择目标时，试试「打开日历，然后查看明天的安排」。如果应用名完整且唯一，FlashDive 可以先打开日历，保留后半句。对于不容易继续补长的中文应用名，静音至少 180 毫秒且转写稳定至少 150 毫秒也可触发。英文名或数字结尾会等待分句。Activity 中的 `Local pause` 和 `Local clause` 表示本地触发。改口可以取消尚未派发的操作，已经打开的应用会留在桌面上。
- **从语音切回文字**　开始打字会停止监听并中止当前语音任务。手动输入的内容会保留，等你发送。清空输入框后需再次点击声波按钮才会开始监听。
- **暂停、停止与自定义词表**：说「暂停」可中断当前任务并保持监听；按 **Esc** 或再点一次声波按钮可同时停止监听与执行。常用人名、应用名和术语可填入 **Voice vocabulary**（逗号分隔）以提升识别准确度。

### 4. 使用 v0.35 的画笔和语音

- **边说边操作**　说「打开浏览器」，等窗口出现后接着说「搜索明天上海的天气」。听到清晰的分句或短暂停顿时，FlashDive 会判断是否开始。在当前窗口里，一句话说完前最多可先做两次导航，例如点开菜单或滚动。已经发生的操作无法由语音改口自动撤销。
- **屏幕画笔**　点击悬浮框的画笔或在输入框聚焦时按 **⌥D**，悬浮框和已开启的 Live Voice 仍可使用。可用画笔、荧光笔、箭头、椭圆、矩形和橡皮擦，点色块换色，点小圆点切换粗细。在画布上用 **⌘Z** 撤销、**⇧⌘Z** 重做。点 **Done** 保留笔迹并操作下方应用。按 **Esc** 或右键画笔选择 **Clear ink** 清空。
- **用笔迹提问**　在同一窗口圈出文字或用箭头指向目标，看到选区按钮后输入或说「翻译这里」「这个控件有什么用」或「把选中的标题复制到备忘录」。画笔会在提交时退出。**下一条视觉任务会将手绘笔迹合成到整个目标窗口截图，并附上标记位置发给模型。** 点选区按钮可取消引用并保留笔迹。选区只用一次，两分钟后过期。页面滚动、内容变化或切换窗口后，请清除并重新标记。
- **让 FlashDive 边画边讲**　把目标窗口放在前台，输入或说「圈出主标题，标出下一步在哪里，配一句字幕」。语音指令稳定后，FlashDive 会先检查整组标注，再逐笔绘制曲线、高亮、旋转椭圆和箭头，添加文字标签和底部字幕。系统支持时用 Metal 播放笔迹动画，开启“减少动态效果”后直接显示。文字标注可按截图识别出的文字边界定位，标签会用短线指向目标。滚动、切换窗口或约 12 秒后，AI 标注消失。标注不会编辑下层文档。普通操作仍然每次只执行一步。
- **桌面插画**　试着说「在右边画一艘火箭」。常见物体由模型选择本地矢量图，按轮廓描线、上色。抽象图形可用曲线绘制。图库采用 [Microsoft Fluent Emoji](https://github.com/microsoft/fluentui-emoji) 的扁平化图形，随应用附带 [MIT 许可](Assets/FluentEmoji-LICENSE.txt)。
- **快捷键**　在 **Settings → Global shortcuts** 开启。按 **⌃⇧⌘V** 切换语音，按 **⌃⇧⌘G** 显示或隐藏输入框，按 **⌥D** 在其他应用中呼出画笔。默认关闭。
- **框选提问**　输入框获得焦点后按 **⇧⌘R**，或点 **Settings → Select area**，在同一应用窗口内拖出一个矩形。输入「这个按钮是做什么的？」后在 **Activity** 查看答案。选区供下一条指令使用，等待超过两分钟或窗口位置变化时请重选。**模型收到的是带蓝框的完整目标窗口**，请先隐藏敏感内容。
- **跨应用摘录**　先说「搜索 DeepSeek 最近的新闻」，完成后再说「把刚才的搜索结果复制到备忘录」。FlashDive 最多保留 8 轮任务，每轮 15 分钟。也可以说「把当前页面第一篇文章的标题加到备忘录里」。FlashDive 会先从来源窗口选取原文，再切换到指定应用，写入后通过截图核对。一次最多摘录 3 条。若页面要求登录，请先完成登录再重试。若没有匹配内容，请直接提供文字。**Settings → New session** 清空任务记忆，**Activity → Clear** 单独清空日志。
- **查看执行情况**　时钟图标打开 **Activity**。可查看语音判定、截图、文字识别、模型和输入耗时。画面未变且动作重复时，FlashDive 会尝试换路径，仍无法推进时写入停止原因。
- **MCP**　按[本地配置指南](docs/MCP.md)让客户端通过标准输入输出启动独立的 FlashDive 进程。普通启动不运行 MCP 服务。每个外部任务都需单独允许一次。

<a id="privacy-safety"></a>

## 隐私与安全

### 数据去向说明

| 数据类型 | 去向 | 触发时机 |
| --- | --- | --- |
| **麦克风音频与自定义热词** | 默认在本机转写，开启豆包后发给火山引擎 | 仅在使用豆包监听时发送，包含停顿时的环境音 |
| **邀请码与 API Key** | **仅保存在 macOS 登录钥匙串** | 本地加密存储；可随时点击 **Forget** 删除 |
| **遥测与使用统计** | **无** | 永不采集 |
| **语音转写片段与上一条语音指令** | Jev（TypeSafe）或 DeepSeek（火山方舟） | 仅在 **Live Voice** 启动判断时 |
| **当前窗口截图、指令、应用、上次点击、可选标签和近期动作提示** | Jev（TypeSafe） | 仅开启视觉复核且实际导航点击无明显变化且无可用备选时 |
| **当前指令、应用名、近期动作名称、筛选后的控件名称、角色与中心点、上一步反馈及可选的分组标题** | DeepSeek（第二把火山方舟 Key） | 开启双路规划且当前目标窗口有可用控件时 |
| **指令、近期上下文、明确要求的跨应用摘录、动作记录、目标窗口截图、手绘指代及可见文字** | DeepSeek（经由火山方舟） | 执行视觉任务期间 |

### 安全控制

- **随时中断与接管**：按 **Esc** 可立即停止监听与执行；在视觉任务执行过程中，移动鼠标或敲击键盘也会触发用户接管并立刻停止。
- **敏感操作暂停确认**：遇到密码输入、支付、删除或未明确授权的对外发送时，模型会返回 `confirm` 暂停执行并将控制权交还给你。
- **先在测试窗口试用**：FlashDive 会直接操作前台应用，请先在无敏感信息的窗口中熟悉使用。停止操作可阻止后续动作，但无法自动撤销已发出的消息或已保存的修改。

<a id="source"></a>

## 源码构建与验证

需要 **Apple 芯片 Mac**、**macOS 15 或更高版本**，以及包含 macOS 15 或更新 SDK 的 **Xcode 或命令行工具（Command Line Tools）**。源码构建默认使用个人 API Key；如需使用邀请码，请下载上方发布版 DMG。

```sh
git clone https://github.com/AaronStone1683/FlashDive.git
cd FlashDive
./build.sh
open build/FlashDive.app
```

### 在频繁编译时保留系统权限

普通 `./build.sh` 每次都会生成新的临时签名，导致 macOS 隐私权限失效。若需频繁本地更新，请先退出 FlashDive，再按场景执行本机固定签名脚本：

| 场景 | 命令 |
| --- | --- |
| 首次安装到 `~/Applications` | `./install-local.sh --setup` |
| 将 `/Applications` 中的临时签名版备份并迁移为本机签名版 | `./install-local.sh --migrate` |
| 更新已安装的本机签名版 | `git pull --ff-only && ./install-local.sh` |

`--setup` 会在登录钥匙串中创建本机代码签名证书和不可导出的私钥。请按脚本输出的路径打开应用；迁移后可能需要重新授权，并在 **Developer** 中配置个人密钥。

### 本地校验与离线测试

```sh
./verify.sh        # 对 build/FlashDive.app 运行内置校验套件
./check-home.sh    # 离线首页 UI 检查（附加 --speech 可运行本地语音样本检查）
./check-feed.sh    # 用合成画面检查取帧和点击保护（加 --tsan 可检测数据竞争）
./check-voice.sh   # 离线语音回放检查（默认无需联网与 API Key）
./check-feedback.sh
./check-memory.sh
./check-ink-reference.sh
./check-ink-text.sh
./check-transfer.sh
python3 Tests/CheckMCP.py build/FlashDive.app/Contents/MacOS/FlashDive
```

<a id="faq"></a>

## 常见问题

<details>
<summary><b>为什么 macOS 提示“无法验证开发者”并阻止打开？</b></summary>

当前发布版尚未经过 Apple 公证。请参阅[首次打开指引](#first-open)，核对下载文件并找到「仍要打开」按钮。

</details>

<details>
<summary><b>为什么从源码重新编译后，辅助功能或屏幕录制权限失效了？</b></summary>

`./build.sh` 每次编译都会生成新的临时签名，而 macOS 会将隐私权限绑定到签名身份上。先运行一次 `./install-local.sh --setup`，后续使用 `./install-local.sh` 更新即可跨版本保留权限。

</details>

<details>
<summary><b>支持 Intel 芯片的 Mac 或 macOS 14 吗？</b></summary>

不支持。FlashDive 面向 Apple 芯片（`arm64`）构建，要求 macOS 15 或更高版本。

</details>

<details>
<summary><b>没有 Jev API Key 可以用 Live Voice 吗？</b></summary>

可以。在 **Settings → Developer** 中将 **Jev API key** 留空，FlashDive 会自动使用 DeepSeek（复用你的 Ark API key）进行语音启动判断。若使用发布版邀请码，则默认同时配置好 DeepSeek 与 Jev。

</details>

<details>
<summary><b>我的邀请码和 API Key 存在哪里？</b></summary>

统一保存在本机 macOS 登录钥匙串中，不会写入明文配置文件。切换接入方式会覆盖旧凭据，点击 **Forget** 即可立即清除。

</details>

<a id="contributing"></a>

## 参与贡献

欢迎提交 Issue 与 Pull Request。提交 PR 前请先在本地完成编译并通过离线检查：

```sh
./build.sh
./check-home.sh
./check-voice.sh
```

## 开源协议

基于 [MIT 协议](./LICENSE) 开源。
