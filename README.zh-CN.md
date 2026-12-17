<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/media/glide-night.png">
    <img src="./docs/media/glide-day.png" width="100%" alt="Glide — 悬浮在桌面上的 macOS 指令栏">
  </picture>
</p>

<p align="center">
  <a href="https://github.com/AaronStone1683/Glide/releases/download/v0.24.3/Glide.dmg"><b>↓ &nbsp;下载 Glide.dmg v0.24.3</b></a> &nbsp; · &nbsp; Apple silicon &nbsp; · &nbsp; macOS 15+ &nbsp; · &nbsp; 8.7 MB
</p>

<h3 align="center">一句话交代任务，下一句接着做。</h3>

<p align="center">
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-291F26?style=flat-square&amp;logo=apple">
  <img alt="Apple silicon" src="https://img.shields.io/badge/Apple-silicon-673044?style=flat-square">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-AppKit%20%2B%20SwiftUI-D9421E?style=flat-square&amp;logo=swift&amp;logoColor=white">
  <img alt="Source 0.24.3" src="https://img.shields.io/badge/source-0.24.3-AE2741?style=flat-square">
  <a href="./LICENSE"><img alt="MIT" src="https://img.shields.io/badge/license-MIT-47343B?style=flat-square"></a>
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
      <a href="./docs/media/meeting.mp4"><img width="100%" src="./docs/media/meeting.gif" alt="企微中选定明天下午 4 点，保存后出现预约成功提示"></a>
      <br><b>在企业微信预约明天下午 4 点的会议</b>
      <br><a href="./docs/media/meeting.mp4?raw=true">▶ 观看演示 · 0:44</a>
    </td>
    <td width="50%" align="center">
      <a href="./docs/media/browser.mp4"><img width="100%" src="./docs/media/browser.gif" alt="Glide 在 Chrome 中打开 2048，移动并合并方块"></a>
      <br><b>在 Chrome 里打开 2048，试玩几步</b>
      <br><a href="./docs/media/browser.mp4?raw=true">▶ 观看演示 · 0:34</a>
    </td>
  </tr>
</table>

<sub>点击动图可观看原速、完整的桌面录屏。动图以 4 倍速预览全屏画面。</sub>

<a id="install"></a>

## 安装 Glide

> **已经安装本机固定签名版？** 如果设置底部显示 **Local signature**，请用[本机更新脚本](#development)升级。用 DMG 覆盖会改变应用身份，可能需要重新授权。

1. 在搭载 Apple 芯片、运行 macOS 15 或更新版本的 Mac 上[下载 Glide.dmg v0.24.3](https://github.com/AaronStone1683/Glide/releases/download/v0.24.3/Glide.dmg)。仓库为私有时，请先登录有权限的 GitHub 账号。
2. 打开磁盘映像，将 **Glide** 拖到 **Applications（应用程序）**。推出磁盘映像，从「应用程序」启动 Glide。安装包已包含应用和资源，无需源码、Xcode 或命令行工具。
3. 从旧版升级时，先退出旧应用。Glide 与 OpenDive 的应用身份不同，需要为 Glide 单独授权并填写密钥。

此版本使用临时签名，未通过 Apple 公证。若 macOS 阻止打开，请先确认来源并核对 [SHA-256](https://github.com/AaronStone1683/Glide/releases/download/v0.24.3/Glide.dmg.sha256)，再按 [Apple 的安全指引](https://support.apple.com/zh-cn/102445) 操作。请保留系统安全保护。

<a id="setup"></a>

## 首次配置

1. 在悬浮栏输入 `打开 Safari`，按 <kbd>Return</kbd>。保持 **Target → Automatic**，单纯打开能识别的应用可以在本机完成，无需模型密钥。
2. 点击**滑杆图标**打开设置，在 **Ark API key** 输入火山方舟密钥。视觉操作使用 **DeepSeek**，需要密钥有权通过方舟 Coding 接口调用 `deepseek-v4-1-flash-1214-261214`。安装包不含密钥。DMG 版仅在本次会话保留密钥。本机固定签名版支持 **Save in Keychain**，填好或修改密钥后点一次即可。**Forget** 会清除两项密钥。
3. 执行视觉任务前，点设置里的 **Accessibility** 和 **Screen Recording**，前往「系统设置 → 隐私与安全性」，为 Glide 开启「辅助功能」和「屏幕与系统音频录制」。如果 macOS 提示重启应用，请退出并重新打开刚才授权的那一份。

> [!IMPORTANT]
> 视觉任务可能把指令、近期请求、动作记录、窗口截图和可见文字发给火山方舟上的 DeepSeek。Glide 可以直接点击、输入、保存文件和发送消息，执行过程中不会逐步确认。建议先在不含敏感信息的测试窗口试用。按 **Esc** 可以停止后续操作，已经发出的消息或保存的文件不会自动撤销。

<a id="usage"></a>

## 使用悬浮栏

| 试着输入 | 操作提示 |
| --- | --- |
| `用 Chrome 搜索 SwiftUI` | Glide 会尝试自动打开目标应用。如果有重名，在 **Target** 中指定已打开的应用。 |
| `进入浏览器` → `打开 Gmail` | 分两次提交。第二条指令沿用刚打开的浏览器，明确指定其他应用时才切换。 |
| `打开第一条结果` | 在同一个应用里可以接着提要求。点 **New session** 清空对话并恢复自动选取应用。 |
| `用 VS Code 在桌面新建一个 txt 文件，内容是 Hello world` | 使用新文件，完成后核对保存位置、文件名和内容。macOS 可能要求允许访问桌面。 |

- **执行或改口** · 按 <kbd>Return</kbd> 或点箭头开始。执行中提交新指令，会取消当前任务并开始处理新请求。
- **查看记录** · 点设置里的时钟图标打开 **Activity**。如果任务在切换窗口后停止，先把目标窗口切回前台，核对 **Target** 再试。
- **手动接管** · 点 **Stop** 或按 <kbd>Esc</kbd>。初次使用建议保留 **Pointer → System**，执行时让目标窗口保持在前台，暂时不要移动鼠标。

### 打开入口或关闭单个标签页

- `打开 Clash` 会优先匹配完整应用名。如果只有 Clash Verge 的首词符合，就打开它。
- `关掉浏览器标签页` 只发一次关闭当前标签页的指令。`关闭示例标签页` 会查找可见的标题和对应的关闭按钮。关闭最后一个标签页可能同时关闭窗口。
- `关闭 Clash` 会查找该应用最前面窗口的 macOS 标准关闭按钮。`退出 Clash` 会请求应用正常退出。

名称匹配失败时，Glide 会在本机识别桌面上的可见文字。整张桌面截图不会上传或保存。定位控件时，匹配到的窗口画面可能发给 DeepSeek。连续指令会优先沿用上个应用，也可以明确说“打开桌面上的……”来扩大查找范围。只有图标、标题重复或控件被遮挡时可能无法定位。关闭结果不明确时，请先查看 **Activity**，避免误关下一个标签页。

### 任务受阻时会发生什么

Glide v0.24.3 沿用 v0.21.0 的视觉执行流程。每轮将完整提示词与当前窗口截图交给 DeepSeek，每次只执行一个动作，保持关闭深度推理。模型返回 `confirm` 时立即停止。遇到文字定位失败或重复点击同一未变化的区域时，最多连续重新规划两次。

拖动后，如果同一应用在 2.5 秒内打开新窗口，Glide 可以跟随新窗口并重新截图。旧窗口的坐标随即失效。当前台切换到其他应用或无关的已有窗口时，任务仍会停止。

异常只记入日志，不自动弹窗。点击时钟图标打开 **Activity** 查看原因。模型交还控制后，点 **Edit original request** 可将原指令填回空白输入框。核实已执行的操作，再修改并提交。发送或保存的结果不明确时，请先手动核对，避免重复操作。按 **Esc** 或手动接管会结束任务。

### Live Voice · 连续语音操作

1. 进入 **Settings → Voice**，选择 **Live Voice**。在 **Start decision** 选择 **Jev**，输入 TypeSafe 密钥。也可以手动选择 **DeepSeek**，使用方舟密钥判断。视觉规划仍需配置方舟密钥。
2. 空白输入框右侧的橙红色声波按钮可以开始监听。试着说“打开浏览器”，接着说“搜索明天上海的天气”。声波会随音量变化。输入文字时，同一个位置会变成发送箭头。
3. 说“暂停”可以中断当前任务，继续听下一句。改口会取消待执行的视觉动作并重新观察窗口。按 **Esc** 或再次点声波按钮结束监听和执行。在 Glide 输入框打字也会结束监听。

**边说边执行。** Glide 根据转写标点、连接词、词间停顿和识别结束切分语句。Jev 判断片段能否开始执行。若需等待，Glide 会保留片段并接着听。若能执行，DeepSeek 根据当前窗口逐步操作。执行期间收到的后续指令按顺序处理，无需按回车。

不停顿地说话时，Glide 也会检查稳定的前半句。此时可以提前打开明确指定的应用，或尝试一步导航，例如滚动或点击唯一可见的文字控件。系统会记录这一步，后续用新截图继续。不会用未经断句的前半句输入数据。识别改写、目标不清楚、只有图标或网络延迟都可能让动作延后。

**改善识别。** 在 **Settings → Voice vocabulary** 填入常用人名、应用名或术语，用逗号分隔，最多使用前 24 个词。词表保存在本机，下次开启麦克风时生效。发送前请核对真实邮箱地址。

音频留在本机。所选判断服务会收到转写片段和上一条语音指令，调用可能消耗额度。Jev 请求不包含窗口截图。服务异常时会停止监听，在 **Activity** 记录原因，不自动切换服务。背景对话或识别错误可能触发操作，建议先用测试窗口。已经执行的动作不会自动撤销。

### 用语音填入指令

在 **Settings → Voice** 中选择 **Dictate**，点橙红色声波按钮或文字旁的麦克风开始听写。首次使用请允许麦克风和语音识别。默认普通话，在 **Settings → Language** 中可以改为美式英语。支持的设备使用本机识别。若语言不可用，请在「系统设置 → 键盘 → 听写」中检查语言和输入设备。

1. 先把光标放在要插入的位置，也可以选中要替换的文字。看到橙红色声波开始跳动后开始说话。
2. 再点一次声波按钮或按一次 <kbd>Return</kbd> 结束听写。暂停或识别结束都不会自动执行。点 **×** 或按 <kbd>Esc</kbd> 可在听写时恢复原稿。
3. 检查人名、日期和文件名，等箭头重新出现后，点箭头或按 <kbd>Return</kbd> 执行。语音只负责输入，提交后的文字按普通指令处理。

<a id="development"></a>

## 参与开发

从[悬浮栏](./Sources/Home.swift)和[应用选择](./Sources/AppTarget.swift)开始阅读。[视觉执行循环](./Sources/DiveLoop.swift)负责串联[窗口捕获](./Sources/DiveWindows.swift)、[模型与动作协议](./Sources/DiveProtocol.swift)和[输入执行](./Sources/DiveInput.swift)。[会话模块](./Sources/HomeConversation.swift)在内存中保留同一运行中应用最近三次请求的摘要和执行状态。

### 从源码安装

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

**日常使用** · 本机固定签名版

先退出 Glide。在项目目录按当前安装位置选择一条命令。

| 当前安装情况 | 首次执行 |
| --- | --- |
| 已将临时签名的 Glide 拖入 `/Applications` | `./install-local.sh --migrate`，备份后原位替换 |
| 尚未安装 | `./install-local.sh --setup`，安装到 `~/Applications/Glide.app` |

首次安装在登录钥匙串创建本机自签名证书和不可导出的私钥。保留 `~/Library/Application Support/Glide/LocalSigning/` 中的签名工具、公开证书和安装位置标记。首次迁移后 macOS 可能要求重新授予辅助功能、屏幕录制、麦克风或语音识别权限。脚本不修改系统信任或权限数据库。

设置底部出现 **Local signature** 即为本机版。点 **Save in Keychain** 将方舟和 Jev 密钥一并保存到登录钥匙串。正常重开时恢复密钥和语音模式，麦克风保持关闭。自动化测试和临时命令行会话单独提供密钥。

<details>
<summary><b>后续更新</b></summary>

退出 Glide，更新源码后运行以下命令。按脚本输出的路径打开应用。不要用临时签名 DMG 覆盖本机版。

```sh
./install-local.sh
./install-local.sh --check
```

脚本复用原来的签名和安装位置，核对新旧应用的签名要求。若证书或身份不匹配，保留原安装。权限由 macOS 管理，系统仍可能要求再次确认。此流程仅用于本机，不会下载或后台安装 GitHub 发布包。

</details>

### 测试和打包

| 命令 | 用途 |
| --- | --- |
| `./check-home.sh` | 检查悬浮栏伸缩、中文组字、连续输入、听写草稿及回车行为。 |
| `./check-voice.sh` | 离线检查过期决策、提前启动和连续指令。加 `--jev` 并从标准输入传入密钥，可用合成普通话实测 Jev，测试会拦截桌面动作。 |
| `./check-voice.sh --form` | 从标准输入分两行读取方舟和 Jev 密钥。使用合成语音和独立的项目面板测试提前点击。需要屏幕录制和辅助功能权限，测试窗口截图会交给 DeepSeek。 |
| `./check-home.sh --speech` | 用系统合成的普通话和英语音频测试端侧识别，无需使用麦克风。 |
| `./package.sh` | 在打包环境安装 `dmgbuild==2.0.0` 后，生成 `build/Glide.dmg` 和校验文件。 |
| `./verify.sh` | 构建后检查解析、取消、匹配、文字识别和 12 个目标的点击表现。 |
| `./live-test.sh` | 打开测试窗口，执行真实点击和输入。若系统提示，请给测试进程授权，测试时不要移动鼠标。 |
| `./Artwork/render.sh` | 重新生成应用图标、控制台背景和 README 的浅色与深色横幅。 |

这些测试在本机运行。实际任务还会受到模型可用性、网页改版和对话框布局的影响。

<p align="center"><img src="./Assets/Icon.png" width="48" alt="Glide"><br><sub>Glide for macOS &nbsp;·&nbsp; <a href="./LICENSE">MIT License</a></sub></p>
