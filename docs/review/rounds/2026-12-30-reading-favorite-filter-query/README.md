# 阅读库收藏筛选查询专项审查

- 审查类型：专项审查
- 启动时间：2026-12-30
- 完成时间：2026-12-30
- 状态：Verified
- 代码快照：`7ed3d5e`
- 触发原因：阅读库收藏筛选原本在主 actor 对全量 summary 做内存过滤，Data repository 已有 SQL filter 能力却未通过 App action seam 使用，收藏视图承担了不必要的数据库关系预取和 SwiftUI diff 工作。

## 当前事实源

- `docs/plans/done/2026-12-30-refactor-reading-favorite-filter-query.md`
- `docs/architecture/002-system-map.md`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingActions.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingLibraryStore.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/GRDBReadingLibraryRepository.swift`

## 审查发现与处理

| ID | 级别 | 发现 | 处理 |
| --- | --- | --- | --- |
| P2-READING-FAVORITE-FILTER-MATERIALIZE | P2 | `.favoritesOnly` 只在 `filteredDocuments` 内存过滤，全量文档 summary 和关系数组已经完成 materialize | `ReadingLibraryActions.listDocuments` 携带 `ReadingLibraryFilter`，App adapter 传入 repository，SQL 直接应用 `is_favorite = 1` |
| P1-READING-FAVORITE-STALE-RELOAD | P1 | 筛选 chip 变化不会发起查询，异步列表切换可能继续展示旧结果 | `updateLibraryFilter` 取消旧 reload、发起 active 列表查询，并沿用 list generation guard |
| P2-READING-FACET-CONTRACT | P2 | collection / tag 仍依赖完整文档关系生成筛选选项，直接下推会让选项随当前结果消失 | 本轮明确 scope-down，只下推收藏。分页和 facet 查询列为独立后续方案 |

## 验证记录

- TDD red / green：新增 UI action filter 记录与切换 reload 测试，以及 Data favorites SQL query 测试。
- UI 聚焦与全量：`swift test --package-path Packages/LangoTraceUI --disable-sandbox`，648 tests / 101 suites 通过。
- Data 聚焦与全量：`swift test --package-path Packages/LangoTraceData --disable-sandbox`，311 tests / 34 suites 通过。
- SwiftFormat 0.64.8 lint、SwiftLint、`scripts/check-docs.sh` 和 `git diff --check` 通过。
- 远程完整 CI：`52663117789` 在 `7ed3d5e` 通过 Core / Data / AI / Speech / Sync / LearnerModel / UI 测试、XcodeGen、iPhone / iPad / macOS 构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace。

## 剩余风险

1. collection / tag 仍在内存过滤，超大阅读库仍需要分页与 facet 查询契约才能完全收敛 materialization。
2. 收藏筛选变更使用异步 reload，收藏写入后当前行仍保留本地更新，下一次筛选切换会以 SQL 结果重新对齐。真实设备上的长列表帧率和内存曲线仍需分页方案与 Instruments 验证。
3. 收藏筛选只影响 active 列表，删除列表继续使用独立 deleted-only seam，符合回收站展示语义。
