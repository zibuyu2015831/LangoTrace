# 阅读库删除列表与关系查询边界专项审查

- 审查类型：专项审查
- 启动时间：2026-12-30
- 完成时间：2026-12-30
- 状态：Verified
- 代码快照：`03d1135`
- 触发原因：阅读库删除列表重复读取 active 文档，关系预取通过文档 ID `IN` 列表构造 SQLite bind 参数，存在大文档库失败和不必要内存工作的风险。

## 当前事实源

- `docs/plans/done/2026-12-30-refactor-reading-library-query-bounds.md`
- `docs/architecture/002-system-map.md`
- `Packages/LangoTraceData/Sources/LangoTraceData/GRDBReadingLibraryRepository.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingActions.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingLibraryStore.swift`

## 审查发现与处理

| ID | 级别 | 发现 | 处理 |
| --- | --- | --- | --- |
| P1-READING-DELETED-DUPLICATE | P1 | `reload(includeDeleted: true)` 读取 active + deleted 全量列表，再在 Store 丢弃 active 项 | 新增 deleted-only action 和 repository 方法，SQL 直接过滤 `softDeleted` |
| P1-READING-BIND-LIMIT | P1 | 标签 / 合集 relation 预取把所有文档 ID 拼成 `IN (?, ...)`，文档规模增长后可能触发 SQLite bind-limit | relation 查询改为同一可见文档筛选条件的 `visible_documents` CTE，不再生成文档 ID 参数列表 |
| P2-READING-RELATION-MATERIALIZE | P2 | relation 查询通过 `fetchAll` 先物化中间 Row 数组 | 标签和合集 relation 行改用 cursor，最终仍只保留页面所需 summary 和按文档聚合的名称数组 |

## 验证记录

- TDD red：UI 测试先要求 deleted-only seam，旧 `ReadingLibraryActions` 初始化器因缺少参数而编译失败。
- TDD green：deleted-only action 请求和 repository 行为通过。
- Data 聚焦测试：`swift test --package-path Packages/LangoTraceData --disable-sandbox --filter GRDBReadingLibraryRepositoryTests`，21 tests / 2 suites。
- UI 聚焦测试：`swift test --package-path Packages/LangoTraceUI --disable-sandbox --filter ReadingLibraryStoreTests`，14 tests / 1 suite。
- Data 全量测试：309 tests / 34 suites 通过。
- UI 全量测试：646 tests / 101 suites 通过。
- SwiftFormat 0.64.8 lint 通过，SwiftLint 仅既有基线 warning。
- 远程完整 CI：`52651337025` 在 `604406e` 完成其余构建和测试步骤，但 SwiftFormat 失败。`03d1135` 已按 CI 使用的 0.64.8 规则修正，`52652765837` 已通过所有步骤。

## 剩余风险

1. 阅读库仍返回完整 summary 数组，超大库的分页和虚拟列表需要独立方案。
2. 两个 relation 查询各自执行一次可见文档 CTE，后续可用真实数据和 SQLite query plan 评估是否需要进一步减少重复筛选。
3. 本轮未覆盖真实设备上的大规模导入人工体验，仍需在分页或批量导入方案中补充。
