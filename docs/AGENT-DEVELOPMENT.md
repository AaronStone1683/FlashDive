# Agent 开发与验收

生产包仍由 `build.sh` 构建，无额外 Python/Node 运行时。`Package.swift` 只用于增量编译无桌面依赖的核心检查，并非第二套应用打包流程。命令从仓库根目录运行。

## 不占用桌面的开发循环

```sh
swift run CoreChecks
bash check-prompts.sh
./check-feedback.sh
```

`CoreChecks` 编译生产使用的 `ActionProtocol`、`ActionChunk`、`DiveActionHistory`，不依赖 XCTest 或完整 Xcode。也可以逐行喂入脱敏历史回复，检查**语法与分组**，不访问网络、读取截图、操作桌面或打印指令原文：

```sh
printf '%s\n' '{"goal":"使用方向键","enabled":true,"finalSpace":false,"reply":"press,left\npress,left"}' | swift run CoreChecks --replay
```

返回 `format:true` **不代表授权或操作成功**。只适用于普通动作格式；不模拟 AX、流式传输、研究 JSON、标注、模型决策或真实界面变化。

## 仅调提示词

默认使用签入仓库的 `Prompts/*.md`，构建时复制入应用包。开发时给受信任的测试进程追加 `--prompt-dir /绝对路径`，可只覆盖部分文件。不要修改已签名包内的文件。下一个任务重新加载，执行中的任务（含跨窗读写两段）始终用同一快照。单文件上限 32 KiB，非法覆盖回退到内置版本；缺少必需资源时阻止视觉任务。开发参数启动不会自动恢复已保存的 Keychain 密钥。模型服务另见 [Provider 配置](PROVIDER-CONFIG.md)。

- `actions.md`：普通动作格式；`history.md`：历史与反馈；`research.md`：调研模式；`ink.md`：只读画笔；`transfer-read.md` / `transfer-write.md`：摘录两阶段。语音门控和额外安全说明仍在 Swift 内。
- `DiveSession` 管理任务准入与快照；`PlannerPolicy` 组合模式；`DiveStream` 等待有效流结束后交付 GUI 动作；`DiveLoop` 负责观察、预算与调度。`DocumentProgress` 维护文档阶段。
- 普通视觉任务可在设置中关闭短连发，或启动时使用 `-diveActionChunks NO`。开启并不表示每一帧都能连发。非普通模式（语音、研究、文件、跨窗转交、框选、标注等）不获得批量输入权限。
- 每次决策最多六行同类微操作：方向键可组合，空格仅限用户明确提及且焦点符合条件时作末尾一步；重复点击要求完全相同且命中同一已识别步进/缩放按钮。未知控件、提交、输入、快捷键不进入短连发。
- `ChunkTarget` 再核对真实 AX 目标。每一步消耗独立动作预算，保留独立回执；后续步骤必须有前一动作之后的原生新帧。绑定、遮挡、焦点、取消或新帧校验不通过即丢弃余项，不重放已经派发的前缀。新帧不等同于任务成功。

### 重新决策与重复保护

已派发动作的最后一行与下一次提议相同，不等于重放。普通视觉任务中，独立单步及连发末步都可为下一轮留下直接控制回执。新一轮**单步**只有同时满足以下证据，才能豁免对应的重复检查：

- 新的模型决策轮次，所依据的原生帧显示时间严格晚于上次派发；不是同一轮的中间帧、旧截图或仅重新编码的图。重建流后帧号可能重置，所以不靠帧号或像素差异判定。
- 同一应用、同一窗口、窗口跟踪版本未变；重新读取并匹配 AX 窗口和控件身份。派发前仍复核焦点或命中目标。按键仅限目标明确允许的空格，焦点必须为非编辑的 `AXWebArea` / `AXCanvas`。点击只接受同坐标、同一已核实可逆缩放/步进按钮。
- 与连发开关独立；关闭连发仍允许跨轮单步操作。同轮序列上限、空格只能作末步、预算、取消和人工接管规则不变。输入、提交、保存、删除、支付及未知按钮不能通过此机制获得豁免。没有新提议就不会自动补发。

`control_redecided` 只在此类新决策实际派发后出现，记录新旧决策轮次和控制类型，不算额外派发。重复拦截的 `check` 字段区分没有既往绑定、旧帧、窗口/控件改变及 AX 检查失败等情况。

### 连发诊断与反馈

`chunk_rejected` 记录 `kind`（方向键或重复微调）、`stage`、`reason`、受限的 `role`、`finalSpace`、`sent/count` 及可用的 AX 错误码。画面、遮挡或窗口改变另记 `chunk_stale`。不记录 AX 名称、内容或模型被拒的原文。旧版只有 `target`，无法反推出具体原因。用[离线性能简报](../benchmarks/liveagentbench/docs/PERFORMANCE.md#连发中断诊断)按阶段汇总。`chunk_end` 只表示该块的执行器退出，必须核对 `sent`，不能单凭事件名计为完成。

`lastEffect` 比较首个已派发动作前与下次观察的原始图像，不比较标注图。局部变化只用于文字提示，不代表操作成功，也不授予重试权限。逐步的新帧与目标校验不因该提示而放宽。拒绝时按实际前缀数反馈，不自动补发或替换动作。

`received.streamComplete=true` 表示收到完整的模型流，不证明动作合规或已经派发。此时 `received.elapsedMs` 在交付 GUI 提案前结束计时。取消或失败走一次性兜底，记为 `false`。旧版无该字段，耗时可能包含动作执行，不能当作纯模型延迟对比。

## 屏幕采集与授权

- 日常版和候选包各自固定路径与签名身份。[候选包固定目录](../benchmarks/liveagentbench/adapters/CAPABILITIES.md#stable-capture-identity)配置一次。模型、推理档位和 Prompt 实验不换包。屏幕权限预检与 macOS 对直接采集的单独提醒不是同一件事；不重置授权，不代点系统提示。
- `ScreenOnly` 只配置画面采集，不启用系统音频或麦克风。纯等待期间仅在同一绑定窗口、采集流正常且刚收到系统 idle 信号时复用静止画面。idle 不增加帧序号，不能确认输入成功；动作后校验、显式截图、切窗、任务结束和停止仍遵守原来的新帧或释放要求。`observe.streamStarts` 记录该窗口跟踪器的成功开流次数，可与帧数分开排查。

## 实测与发布门禁

使用 [LiveAgentBench](../benchmarks/liveagentbench/) 和[适配器说明](../benchmarks/liveagentbench/adapters/CAPABILITIES.md)。在同一签名构建、模型、场景、种子和 Prompt 下，分别以 `LIVEAGENTBENCH_CHUNKS=off` 和 `on` 启动两次独立迭代；`LIVEAGENTBENCH_PROMPT_DIR` 可指定受信任的开发资源目录。只允许串行真机试验，检测接管即停止。比较前检查 `budget_config.promptRevision` 及 `actionChunks`，不要把启动参数当作运行证据。

[性能对照](../benchmarks/liveagentbench/docs/PERFORMANCE.md) 区分端到端首操作、同次决策内派发间隔和全局间隔。[回归门禁](../benchmarks/liveagentbench/baselines/REGRESSION.md) 区分通过、退化、不可比。单题实验不能替代完整回归；变更场景时先复跑对照。不要用新成绩覆盖旧样本。
