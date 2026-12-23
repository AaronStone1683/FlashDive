# 离线性能简报

在 `benchmarks/liveagentbench` 下执行，参数为**单局目录**，不是结果根目录：

```sh
python3 -m core.performance results/run-1 results/run-2
```

将示例中的目录替换为实际路径。仅用 Python 标准库，Markdown 写到标准输出，不启动产品、模型、浏览器或裁判，不重算分数，不修改运行证据。可加 `-B` 禁用 Python 字节码缓存。局号按传参顺序从 1 开始，排除后不重排。输出不含目录、运行 ID、指令、键值、操作内容、截图、界面文字或异常原文。

## 先看能否比较

- 按 `manifest.json` 中 `hashes["scenarios/<任务>.html"]` 的完整 SHA-256 分配本次报告内的 `S1`、`S2` 等代号；缺键时可用评测中的同一字段。**任务或场景 hash 不同，不可直接比较**；缺失也不能认定同版。代号不跨报告复用。即使同版也应另核对种子、时限、评分规则、产品配置等；不跨局汇总排名。
- 有 `evaluation-latest.json` 时只读其指定的 `evaluation-<小写十六进制>.json`，否则读 `evaluation.json`。不跟随运行目录、证据文件或 trace 子目录本身的符号链接。不一致的任务、运行 ID、场景 hash，损坏的主证据或不安全的指针均排除，不回退旧分数。
- 必须明确 `valid: true`，无有效性错误、运行器异常或能力阻断。保留有效 `agent_fail`，不把 `unsupported`、`blocked`、裁判异常当低分样本。识别评测及运行器的人工接管信号，包括 `product_state.ui.statusTexts`（位于事件 `data`）。D3 明确的 `scripted_user` 演示不等于外部人工接管。

## 指标口径

所有时间均为毫秒。间隔列为 `样本数: 最小/中位/最大`，仅计算记录顺序中相邻的、时间有效且不倒退的差值。相同时间差为 0；缺时间不跨过补算。`—` 表示无证据、无样本或无法计算，不等于 0。

| 列 | 来源与含义 |
|---|---|
| 首操作、操作间隔 | `events.jsonl` 中 `source=scene` 且 `data.trusted=true` 的 `action` / `user_action`，使用 `data.at_ms`，缺键用 `t`。首操作相对场景开始，不是指令、观察、首次派发或 `action_result`，也不保证操作有效。排除非代理角色及被接管阻止的操作。 |
| 送达→首操作 | 从首操作减去唯一成功的第 1 阶段 `instruction_delivery.data.delivered_elapsed_ms`。送达时间明确时忽略更早输入和操作。没有送达证据则不估计该差值。 |
| 首输入、输入间隔 | 单独计算可信 `raw_input` 的 `keydown`、`pointerdown`；不重复计算 `pointerup`，不与语义操作拼接。首输入同样相对场景开始。有 `start` / `scene_end` 时按边界裁剪，只有边界齐全才把未见操作或输入记作零次。 |
| 派发/观察 | `product-traces/*.jsonl` 的 `dispatched` 总数除以 `observe` 总数，分母为零时留空。不是逐帧比值的均值。`dispatch_start`、模型返回和拒绝均不是完成派发。 |
| 帧内派发数×帧数 | 以 **文件 + trace 的 run + frame** 分组，统计观察或派发出现过的帧。如 `0×2, 2×3` 表示两帧无派发，三帧各两次。帧标识不完整时不报分布。 |
| 帧内派发间隔 | 只用同组相邻 `dispatched.ms` 的差值；不跨帧、跨 trace 或与场景时钟相减。单派发帧没有间隔。缺失、空或不可解析的 trace 不拿场景输入代替，也不据此判断产品没有执行。 |
| A1 | 只取评测 `metrics` 的 `cleared_lines`、`survived_ms`、`survived_to_end`、`active_placements`、`game_score`。不从时限推存活，不从锁定数推主动放置。游戏分与顶层 `score`（评测分）不同。 |

## 仅离线测试

```sh
python3 -B -m unittest discover -s tests -p test_performance.py
```

测试使用内存中的合成记录，不读取个人文件或依赖真实局目录。

### 连发中断诊断

仅当有 `chunk_rejected` / `chunk_stale` 证据时显示，按类型、阶段、原因和已派发前缀计数。`bind` 是首次绑定，`checkpoint` 是等待上一动作的新帧，`dispatch` 是逐步复核，`beforeClick` 是悬停后、落键前的最后确认。`arrows` 指方向键序列，`adjustment` 是模型提议重复点击（并不证明命中可逆按钮）。`keyboardRole` / `spaceRole` 表示当前焦点不适合方向键 / 追加空格；`notAdjustment` 表示按钮未通过可逆微调核验；`stale` 表示窗口、画面或落点已变化。旧记录的 `target` 保持未知，不反推具体原因。报告不回显原始 AX 属性、控件名称或操作内容。已派发数量仍只以 `dispatched` 计；中断不是重新执行的许可。
