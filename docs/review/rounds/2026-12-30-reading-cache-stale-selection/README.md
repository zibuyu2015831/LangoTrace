# 阅读解释缓存旧选择回写专项审查

- 审查类型：专项审查
- 启动时间：2026-12-30
- 完成时间：2026-12-30
- 状态：Verified
- 代码快照：`776428f`
- 触发原因：同一文档内切换句子时，异步 `lookupBySentenceID` 只校验 document ID 和 content revision，旧缓存结果可能覆盖新选择。

## 当前事实源

- `docs/plans/done/2026-12-30-bug-reading-cache-stale-selection.md`
- `docs/architecture/002-system-map.md`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingDocumentStore+Cache.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/Reading/ReadingDocumentStoreExplanationCacheTests.swift`

## 审查发现与处理

| ID | 级别 | 发现 | 处理 |
| --- | --- | --- | --- |
| P1-READING-CACHE-STALE-SELECTION | P1 | 同一文档内切换选择后，旧 cache lookup 没有 generation guard，可能写入旧 explanation result 和 cache entry | 回填任务捕获 generation、document ID、space ID，await 后用 `isCurrent` 守卫再写 UI 状态 |

## 验证记录

- TDD red：actor gate 先挂起旧 sentence lookup，再切换到第二句，旧实现将第一句结果写回，测试失败。
- TDD green：generation guard 后缓存专项测试通过。
- `swift test --package-path Packages/LangoTraceUI --disable-sandbox --filter ReadingDocumentStoreExplanationCacheTests`，8 tests / 1 suite 通过。
- `swift test --package-path Packages/LangoTraceUI --disable-sandbox`，647 tests / 101 suites 通过。
- SwiftFormat 0.64.8 对两个变更文件检查通过，SwiftLint 仅既有 type-name warning。
- 远程 CI `52655760832` 在 `776428f` 通过所有步骤。

## 剩余风险

1. 快速连续选择仍可能产生多个被取消的 repository read，后续可独立评估任务去重。
2. 本轮只硬化解释缓存，TTS 和 AI 请求沿用已有 generation guard。
