# 文档审查：学习内容批量投影与异步读取

审查类型：专项审查
日期：2026-12-30
代码快照：693603614e2cbd92051f4c7ae3e40429331b2bae
状态：Verified
当前事实源：`docs/plans/done/2026-12-30-refactor-learning-content-projection.md`、`docs/architecture/002-system-map.md`、`docs/spec/004-swiftui-architecture.md`、`docs/spec/007-data-storage-migration-export-and-attachments.md`
后续覆盖记录：none
可作为依据：Yes

## 1. 触发原因

前一轮性能硬化已给 `LearningContentStore` 加入 rendering cache，但只读路径仍在主 actor 上依次读取 entries、selected entry、memory、settings、practice readiness，并在首屏逐条读取 rendering 和 practice items。该路径会放大首屏延迟和 SwiftUI body 重绘成本，因此触发 Data read boundary、UI Store 状态、AppEnvironment 注入和任务方案的专项文档检查。

## 2. 审查范围

- `Packages/LangoTraceData/Sources/LangoTraceData/LearningContentProjection.swift`
- `Packages/LangoTraceData/Tests/LangoTraceDataTests/LearningContentProjectionReaderTests.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/GRDBLearningContentRepositoryBridge.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/LearningContentStore.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/LangoTraceRootView.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/LearningContentStoreTests.swift`
- `LangoTraceApp/AppEnvironment.swift`
- `LangoTraceApp/LangoTraceApp.swift`
- `docs/architecture/002-system-map.md`
- `docs/plans/done/2026-12-30-refactor-learning-content-projection.md`

## 3. 发现与处理

| 编号 | 严重度 | 发现 | 处理 |
| --- | --- | --- | --- |
| PROJECTION-01 | P1 | Store reload 在主 actor 上顺序调用多个同步 repository read，首屏 latency 随数据量叠加 | 新增 `LearningContentProjectionReader`，在一个 SQLite read transaction 内批量加载 active entries、current materials、sentences、memory、practice 和 readiness |
| PROJECTION-02 | P1 | rendering 首次访问有 material / sentence / candidate 的 N+1 读取 | projection 直接按 material / entry 分组构造 `LearningRendering` 和 practice item cache，页面读取只访问内存 |
| PROJECTION-03 | P1 | 异步空间切换可能被旧结果覆盖，失败时清空页面会闪烁 | Store 使用 generation token、取消检查和 latest-wins。加载失败保留原 snapshot，不发布半成品状态 |
| PROJECTION-04 | P2 | settings capability 在 bridge 和新 reader 中存在重复静态列表 | 抽到 `LearningContentProjection.defaultSettingsCapabilities`，两个路径共享同一事实源 |
| PROJECTION-05 | P2 | 直接捕获现有非 Sendable repository 做 detached read 会制造竞态 | 使用独立 `@unchecked Sendable` reader，只在 async closure 结束前消费 GRDB rows，跨边界只传 Sendable projection 值 |

## 4. 文档与架构处理

- `docs/architecture/002-system-map.md` 已补充 projection reader、AppEnvironment 注入和 latest-wins 数据流。
- active plan 已完成并移入 `docs/plans/done/`，记录 TDD 落点、验证命令和剩余风险。
- 未修改 ADR。该实现延续 SQLite / GRDB、本地优先和 Store action seam 决策。
- 未修改 schema 或迁移头，因此不需要数据迁移专项方案。

## 5. 验证结果

已通过：

- `swift test --package-path Packages/LangoTraceData --disable-sandbox`，294 tests。
- `swift test --package-path Packages/LangoTraceUI --disable-sandbox`，634 tests。
- `swift test --package-path Packages/LangoTraceUI --disable-sandbox --filter LearningContentStoreTests`，18 tests。
- `xcodebuild -scheme LangoTrace-macOS -destination 'platform=macOS,arch=arm64' build`。
- `scripts/check-docs.sh` 和 `git diff --check`。

完整 `scripts/verify.sh`、iOS / iPadOS 构建和宿主 AppTests 仍按仓库设备策略放 GitHub Actions。此前两次手动触发的完整 CI run 因 macOS runner 队列未取得执行位而取消，不能将其写成通过。

## 6. 分批提交与远程状态

- `693603614e2cbd92051f4c7ae3e40429331b2bae` `perf(ui): load learning content through async projection`

代码批次已推送到 `origin/arch/performance-review`。文档收口将作为后续独立提交推送。

## 7. 剩余风险

- reader 仍基于 `DatabaseQueue`，没有获得 `DatabasePool` 的并发读吞吐，迁移需要独立跨 package 方案。
- SQLite read transaction 无法被任意中断。取消保证旧结果不应用，不能保证底层查询立即停止。
- `practiceSession(for:)` 和少数写后即时读取仍使用同步 repository fallback。
- export 仍是 Data API，photo display 仍缺少带尺寸参数的完整 thumbnail seam。
- CI macOS runner 仍需恢复后补齐三端构建和宿主 AppTests 证据。
