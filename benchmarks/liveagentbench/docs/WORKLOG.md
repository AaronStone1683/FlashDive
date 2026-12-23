# Compact v2 · 历史评测记录

仅记录旧场景的实测条件和局限，不适用于当前无落点预览的 A1。原始成绩见 [fix2](compact-v2-fix2.md) 和 [safe](compact-v2-safe.md)。

## Scope / acceptance
- Run GUI trials serially. Do not change system permissions or user data, or persist secrets.
- Stage 1: A1 Tetris (continuous spatial control), B1 job monitor (sparse transitions), C1 visual composition/crop (spatial precision), D1 referential mid-task correction (live collaboration), E1 audio+visual pause (time-aligned multimodal), F1 historical visual retrieval (memory).
- Stage 2 only after first run/fix/rerun: A2 conditional moving-card sorting; B2 sustained-threshold monitor; C2 layout replication; D2 coarse-to-fine material selection or control handoff; E2 paired audio-to-screen item selection; F2 observed-demonstration transfer. Exact second manifests reviewed for nonredundancy before execution.
- All controlled scenes on real Edge, native Glide screen-capture/model/event pipeline. This is initially a controlled GUI subset, NOT claims about complete native-mac app coverage or Live Web. No use of DOM state or backend oracle by tested Glide.
- Valid benchmark execution != Glide success. Unsupported microphone/system-audio/live-text must be explicit; never quietly substitute text/captions and call it voice.
- Keep original failed run immutable. Freeze manifest/HTML/shared runtime hashes per run. Version rubric corrections and re-evaluate originals visibly if scorer is wrong.
- Unit tests/replay are harness validation, never counted as a real-product pass.

## Architecture
- Local Python stdlib scene server, shared JS event transport, seeded local material, deterministic offline judges.
- Independent scene events timestamps/seq + product trace screenshots + setup/end browser captures. No claim of full independent video if recorder authorization unavailable.
- Product adapter only controls normal Glide UI and supplies configured credentials through a private FIFO; never selects task targets on product's behalf.
- One OS desktop lock per run; backend/unit tests can run parallel to development, no other GUI agents.

## 2026-12-23：补跑与完整复核

- 续跑 `compact-v2-fix2`，验证原 App SHA-256 后补齐 D1～F2。发现一次启动进程信息未就绪、一次前台标签已聚焦但尚未变为可见。固定签名检查仍然强制；启动阶段仅重试只读身份发现、锁定 PID；正常 Run 不自动重投。开场前等待指定 URL 同时拥有焦点和可见性，截图后再次确认。比赛中丢失可见性不抢回控制。原失败运行保持原样。
- 收回 `!research && file==nil` 下允许坐标点击忽略像素变化、同窗 hover 即可点击的过宽策略。常规操作和研究模式均重新核验整窗、落点、拖拽端点及遮挡；仅在重新识别相同唯一文字时允许悬停变化。背景运动不证明提交类按钮可重复；只读豁免需命中经 AX 核验的对象。保留可逆 move 重试。主动 Stop 不再记作流提前结束。
- `compact-v2-safe` 同版连续 12 题，演示音轨随 run 冻结；检查原始指令、正常 Run 证据、Edge 目标、每段 start/end、对应轨迹数量和已停止状态。每个有效样本的评分输入及结果在临时目录独立重放对照，12/12 与原评分 JSON 一致；146 个冻结文件及产品事件文件 SHA-256 核对通过。317 项离线测试通过。
- 局限：A2 11 次过期，0 派发；仍缺可靠移动目标追踪。B2 未打开详情，不能断言失败源于输入限制；另外 `actions` 的原文输入限制使非指令中的新数字难以录入，历史表滚动时列头不固定，这题同时考察导航和转录而非纯监控。D1/D2 仅送达两轮，规则要求未在 25s 内触发调整完成不得补发第三轮。F1 收藏错卡，F2 无正确迁移。E 系统音频不支持，未用字幕或外部 ASR 代答。
- 12/12 有效只表示本轮实测和判分链路完整，不代表所有产品能力或全部交互分支已通过。两版各题单次，不能将变化直接归因于某次代码修改。测试结束时 Glide idle，WebBridge 测试会话无剩余标签，临时服务器已停止。
