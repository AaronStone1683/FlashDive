<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/media/glide-night.png">
    <img src="./docs/media/glide-day.png" width="100%" alt="Glide">
  </picture>
</p>

<p align="center"><a href="./README.md">English</a> · <b>简体中文</b></p>

<p align="center">
  <b>Glide 是一款受 Skydive 启发的开源 macOS 桌面助手。</b><br>
  用文字或语音告诉 Glide 要做什么。它会查看目标窗口，点击、输入、滚动，并在操作后重新观察画面。
</p>

<p align="center">
  <a href="https://github.com/AaronStone1683/Glide/releases/download/v0.25.0/Glide.dmg"><b>↓ 下载 Glide.dmg · v0.25.0</b></a>
  &nbsp; · &nbsp; <a href="mailto:zhiyugege@gmail.com?subject=Glide%20invite">申请邀请码</a>
  &nbsp; · &nbsp; <a href="#source">源码安装</a><br>
  <sub>Apple silicon &nbsp; · &nbsp; macOS 15+ &nbsp; · &nbsp; 8.8 MB &nbsp; · &nbsp; <a href="./LICENSE">MIT</a></sub>
</p>

## 演示

<table>
  <tr>
    <td width="50%" align="center">
      <a href="./docs/media/zhihu.mp4"><img width="100%" src="./docs/media/zhihu.jpg" alt="搜索知乎，浏览问题和回答"></a>
      <br><b>搜索知乎，浏览问题和回答</b>
      <br><a href="./docs/media/zhihu.mp4?raw=true">▶ 查看原片 · 0:57</a>
    </td>
    <td width="50%" align="center">
      <a href="./docs/media/2048.mp4"><img width="100%" src="./docs/media/2048.jpg" alt="在 Chrome 打开 2048 并移动方块"></a>
      <br><b>在 Chrome 打开 2048 并移动方块</b>
      <br><a href="./docs/media/2048.mp4?raw=true">▶ 查看原片 · 0:33</a>
    </td>
  </tr>
</table>

## 下载与安装

1. 在搭载 Apple 芯片、运行 macOS 15 或更高版本的 Mac 上[下载 Glide.dmg](https://github.com/AaronStone1683/Glide/releases/download/v0.25.0/Glide.dmg)。安装包已包含运行所需的文件。
2. 打开 DMG，把 **Glide** 拖到 **Applications（应用程序）**，推出磁盘映像。从「应用程序」打开 Glide。
3. 这个版本使用临时签名，未经 Apple 公证。如果 macOS 阻止打开，请先核对[安装包校验值](https://github.com/AaronStone1683/Glide/releases/download/v0.25.0/Glide.dmg.sha256)。确认来源可信后，按 [Apple 的说明](https://support.apple.com/zh-cn/102445)在「系统设置 → 隐私与安全性」中选择「仍要打开」。

已有 **Local signature** 本机签名版的用户，请沿用下方[源码更新流程](#source)，以保留原有签名身份。

## 首次使用

### 1. 开启权限

点击悬浮框右侧的滑杆图标打开 **Settings**。点击下列权限可跳转至「系统设置 → 隐私与安全性」，为 **Glide** 开启对应开关。

| 权限 | 用途 |
| --- | --- |
| Accessibility · 辅助功能 | 点击、输入文字和使用快捷键 |
| Screen Recording · 屏幕与系统音频录制 | 查看目标窗口，判断下一步操作 |
| Microphone · 麦克风、Speech Recognition · 语音识别 | 首次使用语音时按提示允许，纯文字操作无需开启 |

如果列表中没有 Glide，请先从「应用程序」启动它，再点击 Settings 中的对应权限。若系统提供 **＋**，可手动添加 `/Applications/Glide.app`。按系统提示退出并重新打开 Glide。

### 2. 选择一种接入方式

**使用邀请码，免配 API**

发邮件至 [zhiyugege@gmail.com](mailto:zhiyugege@gmail.com?subject=Glide%20invite) 申请 Glide 邀请码。收到后，打开发布版的 **Settings**，在 **Invite code** 粘贴邀请码，点击 **Activate**。看到 **Invite active** 即可使用 DeepSeek 和 Jev。邀请码在本机验证，模型调用需要联网。请勿公开分享邀请码。

**使用自己的 API Key**

在 **Settings → Developer** 中填写以下两项，然后点击 **Save in Keychain**。

| 输入框 | 密钥来源与用途 |
| --- | --- |
| Ark API key | 在[火山方舟控制台](https://console.volcengine.com/ark)获取可调用 Ark Coding 接口的密钥。Glide 通过该接口调用 DeepSeek 进行视觉规划，模型标识为 `deepseek-v4-1-flash-1214-261214`。 |
| Jev API key | 在 [TypeSafe 控制台](https://console.typesafe.ai/)获取，用于判断语音指令是否已经说完整。留空时，Glide 默认用 DeepSeek 判断。 |

邀请码或个人密钥保存在这台 Mac 的登录钥匙串里。切换接入方式会替换已保存的凭据。点击 **Forget** 可清除当前配置。使用个人密钥会消耗对应账户的额度。

## 文字与语音

在悬浮框中输入「打开浏览器」，按 **Return**。打开后可以接着输入「搜索知乎」。**Target → Automatic** 会自动寻找应用，也可以手动指定目标。点击 Settings 中的时钟图标，在 **Activity** 查看执行记录。

在 **Settings → Language** 选择普通话或美式英语，再从 **Voice** 选择语音模式。

- **Dictate · 听写**。点击声波按钮说话，检查转写文字后按 **Return** 执行。
- **Live Voice · 连续语音**。在 **Start decision** 选择 Jev 或 DeepSeek。清空输入框，点击声波按钮，试着说「打开浏览器」，稍停后再说「搜索明天上海的天气」。Glide 会自动判断何时开始，完整指令首次未触发时，会在停顿约一秒后再判断一次。后续指令可在任务执行期间继续说。
- **暂停和停止**。说「暂停」可中断当前任务并保持监听。按 **Esc** 或再点一次声波按钮可结束连续监听与执行。常用人名、应用名可以填在 **Voice vocabulary** 中，用逗号分隔。

> [!IMPORTANT]
> Glide 可以直接操作前台应用。请先在没有敏感信息的测试窗口中试用。音频在本机识别，语音判断服务会收到转写片段和上一条语音指令。视觉任务会将指令、近期上下文、动作记录、目标窗口截图及可见文字发给火山方舟上的 DeepSeek。按 Esc 可停止后续操作，已发送的消息或已保存的修改不会自动撤销。

<a id="source"></a>

## 从源码安装

需要 Apple 芯片、macOS 15 或更高版本，以及包含 macOS 15 或更新 SDK 的 Xcode 或命令行工具。源码构建默认使用个人 API Key，邀请码适用于上面的发布版 DMG。

```sh
git clone https://github.com/AaronStone1683/Glide.git
cd Glide
./build.sh
open build/Glide.app
```

如果计划经常自行更新，可以使用本机固定签名。先退出 Glide，在项目目录选择对应的命令。

| 场景 | 命令 |
| --- | --- |
| 首次安装到 `~/Applications` | `./install-local.sh --setup` |
| 将 `/Applications` 中的临时签名版备份并迁移为本机签名版 | `./install-local.sh --migrate` |
| 更新已安装的本机签名版 | `git pull --ff-only` 后运行 `./install-local.sh` |

首次设置会在登录钥匙串中创建本机代码签名证书和不可导出的私钥。按脚本输出的路径打开应用。迁移后可能需要重新授权，并在 **Developer** 中配置个人密钥。
