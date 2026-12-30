# 阅读库回收站分页专项审查

- 审查类型：专项审查
- 启动时间：2026-12-30
- 完成时间：2026-12-30
- 状态：Verified
- 代码快照：`2c00b1d`
- 触发原因：回收站仍将当前语言空间全部 soft-deleted 文档和关系数组一次性物化，长时间使用会造成数据库读取、内存和 SwiftUI diff 峰值。

## 当前事实源

- `docs/plans/done/2026-12-30-refactor-reading-trash-pagination.md`
- `docs/spec/012-reading-learning-domain.md`
- `docs/architecture/002-system-map.md`
- `Packages/LangoTraceCore/Sources/LangoTraceCore/ReadingLibrary.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/GRDBReadingLibraryRepository.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingLibraryStore.swift`

## 审查发现与处理

| ID | 级别 | 发现 | 处理 |
| --- | --- | --- | --- |
| P1-READING-DELETED-FULL-MATERIALIZE | P1 | deleted-only 查询和三端列表按空间全量物化 | Core / Data 增加独立 deleted page contract，Store 与三端末项触发 load-more |
| P1-READING-DELETED-ORDER | P1 | 回收站旧路径没有稳定的删除时间排序契约 | 使用 `deleted_at DESC, updated_at DESC, title ASC, id ASC`，NULL-safe cursor 和 v35 覆盖索引 |
| P2-READING-DELETED-STALE | P2 | restore、空间切换和触底加载可能交叉覆盖 | deleted generation、取消、space guard、去重和 restore reset |
| P2-READING-DELETED-COMPAT | P2 | 旧 full-list action 仍可被兼容调用方使用 | 生产 AppEnvironment 注入 page seam，旧 action 明确降级为 fallback，并记录后续移除风险 |

## 验证记录

- TDD red：Core、Data 和 UI 新增 page contract / action seam 测试先于生产实现，确认旧代码无法编译。
- Core：`ReadingLibraryPageTests` 4 tests 通过。
- Data：deleted repository 3 tests、AppDatabase migration 18 tests、reading repository 28 tests 通过。
- UI：existing `ReadingLibraryStoreTests` 22 tests、deleted pagination suite 4 tests 通过。
- 固定 SwiftFormat 0.64.8 lint、SwiftLint changed-path 检查、`git diff --check` 通过。
- GitHub Actions `52682741862` 的 Package 测试、三端构建、macOS AppTests、Python tooling、SwiftLint 和 SwiftFormat 通过。该 run 的 Check docs 只因 active plan 占位文本未在代码提交时更新而失败，已在本轮文档收口中修复。

## 剩余风险

1. 真实设备的回收站长列表内存曲线和滚动帧率仍需 Instruments 或人工长列表验证。
2. 旧 `listDeletedDocuments` fallback 若被外部测试或未来调用方使用，仍可能全量读取。后续应迁移剩余调用点并移除兼容路径。
3. 此轮未重构 `AppEnvironment.bootstrap()` 的同步数据库打开和 migration，相关架构入口继续保留在 `docs/architecture/notes/2026-12-30-launch-bootstrap-main-actor-notes.md`。
