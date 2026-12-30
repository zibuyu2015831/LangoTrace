# 文档审查：学习内容 projection 对抗式硬化

审查类型：专项审查
日期：2026-12-30
代码快照：14372e5dcfb28c498026ada59436e50b0955a46b
状态：Verified
当前事实源：`docs/plans/done/2026-12-30-bug-learning-content-projection-hardening.md`、`docs/architecture/002-system-map.md`、`docs/spec/004-swiftui-architecture.md`
后续覆盖记录：none
可作为依据：Yes

## 1. 触发原因

对 `2026-12-30-learning-content-projection` 的实现进行对抗式检查时，发现 selection 语义、practice session 旁路读取、SQLite bind 上限、跨空间脏关联、读取失败诊断和写后 refresh 失败的一致性边界仍需硬化。

## 2. 发现与处理

| 编号 | 严重度 | 发现 | 处理 |
| --- | --- | --- | --- |
| HARDEN-PROJECTION-01 | P1 | 显式选择可能被刷新覆盖，且同 space 的 stale entry 可短暂成为 selected | projection 模式只保留 Store 内 transient selection，增加当前 entries membership guard，并使用 canonical entry；兼容同步路径保留 repository selection |
| HARDEN-PROJECTION-02 | P1 | `practiceSession(for:)` 仍会同步读取 repository | production projection path 从 rendering cache 构造 PracticeSessionState |
| HARDEN-PROJECTION-03 | P1 | material 数量超过 SQLite bind 参数上限会令句子批量查询失败 | sentence rows 改用 space/current material join，不再动态生成 `IN` 参数 |
| HARDEN-PROJECTION-04 | P1 | candidate、entry、material 的空间或归属字段不一致时可能投影脏数据 | materials、sentences、memory、practice、readiness 查询同时约束 active entry、material space 和 entry 关联 |
| HARDEN-PROJECTION-05 | P2 | projection 读取失败缺少诊断证据 | reader 记录非敏感 `learning_content.repository_read_failed` event 后继续抛错，Store 保留旧 snapshot |
| HARDEN-PROJECTION-06 | P2 | create/delete 后异步 refresh 失败会让 UI 停留旧记录 | Store 先更新本地 entries、rendering、practice 和 readiness 快照，再触发 refresh |

## 3. 验证结果

已通过：

- `swift test --package-path Packages/LangoTraceData --disable-sandbox`，296 tests / 34 suites。
- `swift test --package-path Packages/LangoTraceUI --disable-sandbox`，636 tests / 100 suites。
- `swift test --package-path Packages/LangoTraceData --disable-sandbox --filter LearningContentProjectionReaderTests`，4 tests。
- `swift test --package-path Packages/LangoTraceUI --disable-sandbox --filter LearningContentStoreTests`，20 tests。
- `xcodebuild -scheme LangoTrace-macOS -destination 'platform=macOS,arch=arm64' build`，`BUILD SUCCEEDED`。
- `scripts/check-docs.sh` 和 `git diff --check`。

构建仍有两个既有 warning。一个来自 `CompanionChatActions` 的 Environment closure 可比性提示，另一个是 Xcode AppIntents metadata 无 framework dependency。它们没有阻断构建，也未在本轮扩大范围。

完整 `scripts/verify.sh`、iOS / iPadOS 构建和宿主 AppTests 仍按仓库策略放 GitHub Actions。此前两次完整 CI 运行在 macOS runner 队列未取得执行位前被取消，因此不把跨平台 CI 写成通过。

## 4. 剩余风险

- projection reader 仍使用 DatabaseQueue，尚无 DatabasePool 并发读吞吐。
- SQLite read transaction 不能被任意中断，取消保证旧结果不应用，但不能保证底层查询立即停止。
- projection reader 首次 selection 仍按当前空间最新 entry，跨 Store 重建的 transient selection 恢复不属于本轮范围。
- 初始 projection 等待期间没有独立 loading phase，首屏空态与加载态暂未区分，后续可单独补 UI load state。
- export 仍是 Data API，photo display 仍缺少带尺寸参数的完整 thumbnail seam。
