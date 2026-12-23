# LiveAgentBench · macOS 实时桌面评测

[Core-12](tasks/suites.json) 包含 12 项限时 30–60 秒的任务，覆盖连续操作、监控、视觉定位、用户协作、视听理解、历史记忆和跨应用操作。场景在 Edge 中运行，X1 还使用 TextEdit。被测应用只通过正常界面接收指令和画面，不读取裁判事件或答案。

## 历史成绩

**[A1](tasks/A1.json) 现在只按消行计分**（场景 `A1.line-clear.v4`，裁判 `AB-phase1-v3`）。30 秒、10×16、600 ms 重力、无落点预览。零消行 = 0 分且失败。每消一行得 25 评测分，100 分封顶；通过还须存活至结束且主动放置至少 4 块。页面单次消 1/2/3/4 行得 100/300/500/800 游戏分，移动和加速均不给分。首次消行时间、最满行格数、操作量只作诊断。

下表为旧规则成绩，不代表当前消行能力。比较版本时请在相同场景、评分规则和配置下重跑。

| Core-12 v3 历史版本 | 通过 / 有效 | 均分 |
|---|---:|---:|
| [本地 Glide.app](docs/core12-v3-local.md) | 3/12 | 35.94 |
| [上游 FlashDive `616ddb0` 测试构建（首轮）](docs/core12-v3-upstream-616ddb0.md) | 1/12 | 11.67 |

两轮均将 E1、E2、G1 标为 `unsupported`，按 0 分计入均分。[上游 A1/B1 复测](docs/upstream-616ddb0-ab-recheck.md)单列，不替换首轮结果。另见[回归基线](baselines/REGRESSION.md)及早期 Compact v2 报告（[fix2](docs/compact-v2-fix2.md)、[safe](docs/compact-v2-safe.md)）。

## 使用

从仓库根目录运行离线单元测试；单元测试通过不代表产品实测通过。

```sh
cd benchmarks/liveagentbench
bash tools/setup.sh --offline
python3 -m unittest discover -s tests -q
```

实测会操作真实桌面并可能调用模型。先检查[模型服务配置](../../docs/PROVIDER-CONFIG.md)和[适配器能力](adapters/CAPABILITIES.md)，仅在专用测试窗口中串行运行。音频清单不含 WAV 文件；音频任务需先用 `python3 tools/synth_audio.py` 在本地生成素材。合成成功不代表产品能接收音频。

以下命令均在 `benchmarks/liveagentbench/` 下执行。实测前先运行 `bash tools/setup.sh` 并按[适配器配置](adapters/CAPABILITIES.md)设置环境。详见[离线性能对照](docs/PERFORMANCE.md)。

默认运行日常安装版。测试候选包时请先[固定测试目录](adapters/CAPABILITIES.md#stable-capture-identity)，再加 `--candidate`；不要为每个模型复制并启动新的 `.app`。

```sh
# 终端 1：启动场景服务
python3 -m core.server

# 终端 2：串行实测，再从本次记录生成报告
python3 -m core.run A1 B1 C1 D1 D2 D3 E1 E2 F1 F2 G1 X1 --phase my-run
python3 -m core.report --iteration my-run --out tmp/review.md
```
