# 任务方案：阅读库回收站游标分页与删除排序

状态：Verified
自审核状态：Reviewed
类型：refactor
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

用户已明确授权当前分支进行深入架构与性能评估、重构、分批提交、远程推送和对抗式验证。本方案属于该授权范围，处理阅读库回收站对全部 soft-deleted 文档一次性物化的问题。

## 需求与现状

`ReadingLibraryStore.reload()` 在首次加载时并发调用 `ReadingLibraryActions.listDeletedDocuments`。生产 Data 实现通过 `GRDBReadingLibraryRepository.listDeletedDocuments` 读取当前语言空间全部 soft-deleted 文档，再由 `summaries` 物化关系数组。iPhone、iPad 和 macOS 都把完整数组交给 `ForEach`，回收站规模增长后会出现数据库读取、内存占用和 SwiftUI diff 峰值。

现有 active library 已使用 `ReadingLibraryPageRequest` 的 keyset cursor，回收站仍沿用旧全量路径。回收站与 active library 的时间语义不同，应按 `deleted_at DESC, updated_at DESC, title ASC, id ASC` 独立排序，避免使用 `last_opened_at` 误导恢复顺序。

## 目标

1. 在 Core 建立独立的 deleted-only cursor、page request 和 page contract。
2. Data 使用 `LIMIT + 1`、稳定 NULL-safe cursor 和 page-only relation prefetch，只物化当前回收站页。
3. 为回收站排序增加覆盖索引，并保持 space 隔离、softDeleted 状态和关系数据边界。
4. Store 支持首屏回收站页面、load-more、去重、取消和 generation stale guard。
5. 三端回收站展开后继续加载下一页，恢复或删除操作后重置回收站分页状态。
6. 保留旧 `listDeletedDocuments` action 作为兼容 fallback，但 AppEnvironment 生产注入新 page seam。

## 非目标

- 不改变软删除、恢复和 active library 的数据语义。
- 不为 active library 重新设计 cursor。
- 不实现回收站搜索、筛选或批量永久删除。
- 不在本轮重构完整 `AppEnvironment.bootstrap()`。
- 不宣称真实设备 Instruments 长列表曲线已完成，保留为独立验证风险。

## 证据与决策依据

- `reading_deleted_audit -> P1-READING-DELETED-FULL-MATERIALIZE -> 独立 deleted cursor/page seam + Store load-more`。
- `docs/spec/012-reading-learning-domain.md` 规定阅读库列表、软删除和恢复边界。
- `docs/spec/007-data-storage-migration-export-and-attachments.md` 规定本地优先数据生命周期和软删除语义。
- `docs/architecture/002-system-map.md` 已记录 active library 分页和回收站未分页边界。
- 当前调用图确认生产回收站仍走 `listDeletedDocuments`，并在三端完整 `ForEach`。

## 约束映射与验证路径

- Core / Data / UI 单元测试必须靠近所属 Package，遵守 `docs/README.md` 的 TDD 约束。
- Data 查询必须保持 `space_id`、`library_status = 'softDeleted'` 和 relation page-only 边界。
- UI 状态必须沿用现有 generation、取消和 action seam，不把数据库读取放回主 actor 同步路径。
- 跨端构建和完整验证交给 GitHub Actions，避免本机多模拟器编译消耗磁盘。

## 涉及代码文件

- `Packages/LangoTraceCore/Sources/LangoTraceCore/ReadingLibrary.swift`
- `Packages/LangoTraceCore/Tests/LangoTraceCoreTests/Reading/ReadingLibraryPageTests.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/GRDBReadingLibraryRepository.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/AppDatabasePerformanceMigration.swift`
- `Packages/LangoTraceData/Tests/LangoTraceDataTests/Reading/GRDBReadingLibraryRepositoryTests.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingActions.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingLibraryStore.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingViewComponents.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingViews.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/Reading/ReadingLibraryStoreTests.swift`
- `LangoTraceApp/AppEnvironment.swift`

## 参考文档和代码

- `docs/spec/012-reading-learning-domain.md`
- `docs/spec/007-data-storage-migration-export-and-attachments.md`
- `docs/architecture/002-system-map.md`
- `docs/plans/done/2026-12-30-refactor-reading-library-cursor-pagination.md`
- `Packages/LangoTraceData/Sources/LangoTraceData/GRDBReadingLibraryRepository.swift` 的 active page 实现
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingLibraryStore.swift` 的 active cursor 状态保护

## 实施方案

### Phase 0：TDD contract probe

1. 先在 Core 新增 deleted cursor/page 测试，锁定删除时间排序、NULL `deleted_at` cursor、limit clamp 和独立类型。
2. 在 Data 新增 1,200 个 deleted fixture 的分页失败测试，锁定 space/status 隔离、deleted_at 排序、页边界和 page-only relation 读取。
3. 在 UI 新增首屏、append、去重、stale reload 和 restore reset 失败测试。

### Phase 1：Core / Data

1. 新增 `ReadingDeletedLibraryPageCursor`、`ReadingDeletedLibraryPageRequest` 和 `ReadingDeletedLibraryPage`。
2. 在 repository 增加 `listDeletedDocumentsPage(spaceID:request:)`，使用独立排序和 cursor predicate。
3. 复用 page summary relation helper，但只传入当前页 document IDs。
4. 新增索引 `(space_id, library_status, deleted_at DESC, updated_at DESC, title ASC, id ASC)`，通过 migration 追加，不修改既有 migration。

### Phase 2：UI / App seam

1. 增加 `listDeletedDocumentsPage` action，默认实现只作为兼容 fallback。
2. Store 保存 deleted cursor、`canLoadMoreDeleted`、`isLoadingMoreDeleted` 和独立 task，首屏 active / deleted 并发加载保持现有行为。
3. restore、soft delete、space replacement 和 reload 使 deleted generation / cursor 正确失效。
4. iPhone、iPad、macOS 回收站末项触发 deleted load-more，并保留空态和恢复按钮行为。
5. AppEnvironment 注入真实 Data page action。

### Phase 3：文档与对抗式验证

1. 运行 Core、Data、UI 聚焦测试和包级全量测试。
2. 用固定 SwiftFormat、SwiftLint changed-path 检查、`scripts/check-docs.sh` 和 `git diff --check` 收口。
3. 检查旧全量 action 只剩兼容 / 测试调用点。
4. 更新 spec、system map、active plan、review round 和 CI history。
5. 远程 CI 完成三端构建、AppTests、Package 测试和静态检查后归档方案。

## 严格方案自审核记录

审核日期：2026-12-30
审核方式：隔离审查（`reading_deleted_audit`）与主会话调用图核验
审核轮次：第一轮 / 第二轮
未使用隔离审查的原因：不适用，已使用只读子代理。

第一轮架构审查发现：

- P1：回收站在 Data 和 UI 都是无界数组，真实用户可见，必须采用独立 deleted cursor，不能复用 active 的 `last_opened_at` cursor。
- P1：如果只增加 Data page 而不改 Store，首屏读取仍然无界，必须同时改 action seam、Store 和三端末项触发。
- P2：旧 `listDeletedDocuments` 需要保留兼容 fallback，但生产 AppEnvironment 必须明确注入 page seam，避免文档把 fallback 当作生产路径。

第二轮测试和落地审查修订：

- 先失败测试明确覆盖 1,200 条 fixture、NULL deleted_at、页边界、关系页内读取、stale completion 和 restore reset。
- migration 只追加索引，不改既有 schema 语义，验证命令包含 Data migration tests。
- 真实设备 Instruments 不纳入本轮完成标准，写入剩余风险，避免把 SQL / 单元测试证据扩大为帧率结论。
- 允许进入实现：是。用户确认记录已授权本轮架构与性能重构。

## TDD / 测试落点

- Core `ReadingLibraryPageTests.swift`
  - `deletedPageRequestClampsLimitAndNormalizesCursorInputs`
  - `deletedPageCursorPreservesNullableDeletedAt`
- Data `GRDBReadingLibraryRepositoryTests.swift`
  - `listDeletedDocumentsPageUsesDeletedAtOrderingAndSpaceScope`
  - `listDeletedDocumentsPageReturnsNextCursorAndReadsRelationsForPageOnly`
  - `listDeletedDocumentsPageHandlesNullableDeletedAtBoundary`
  - `listDeletedDocumentsPageDoesNotMaterializeAllDeletedRows`
- UI `ReadingLibraryStoreTests.swift`
  - `reloadLoadsFirstDeletedPage`
  - `loadMoreDeletedDocumentsAppendsWithoutDuplicates`
  - `staleDeletedLoadCannotOverwriteNewSpace`
  - `restoreResetsDeletedPagination`

先失败用例必须在生产 seam 尚不存在时失败，再实施最小代码变更。

## 验证命令

聚焦验证：

```bash
swift test --package-path Packages/LangoTraceCore --filter ReadingLibraryPageTests
swift test --package-path Packages/LangoTraceData --filter GRDBReadingLibraryRepositoryTests
swift test --package-path Packages/LangoTraceUI --filter ReadingLibraryStoreTests
```

轻量收口：

```bash
logs/swiftformat-bin-0.64.8/swiftformat --lint . --exclude .build,build,DerivedData,LangoTrace.xcodeproj --cache ignore
git diff --check
scripts/check-docs.sh
```

完整验证：由 GitHub Actions `CI` 运行 Package tests、XcodeGen、三端构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace。

## 文档影响检查

本任务改变阅读库 Data action contract、回收站 UI 状态和阅读性能边界。完成后更新 `docs/spec/012-reading-learning-domain.md`、`docs/architecture/002-system-map.md`、`docs/review/INDEX.md`、专项 review round 和 `docs/development/003-ci-run-history.md`。不改变产品北极星、ADR、同步或隐私边界。

## 实施记录

- 方案创建与自审核：2026-12-30。
- 代码提交：`94bbf8c perf(reading): paginate deleted library queries`、`fb41f18 perf(reading): stream deleted library pages in UI`、`2c00b1d test(reading): split deleted pagination suites`。
- Core 聚焦：`swift test --package-path Packages/LangoTraceCore --filter ReadingLibraryPageTests`，4 tests 通过。
- Data 聚焦：deleted repository suite 3 tests、AppDatabase migration suite 18 tests、reading repository suite 28 tests 通过。
- UI 聚焦：existing `ReadingLibraryStoreTests` 22 tests、deleted pagination suite 4 tests 通过。
- 固定 SwiftFormat 0.64.8 lint、SwiftLint changed-path 检查、`git diff --check` 通过。
- GitHub Actions `52682741862` 的 Package 测试、XcodeGen、iPhone / iPad / macOS 构建、macOS AppTests、Python tooling、SwiftLint 和 SwiftFormat 均通过。该 run 的 docs 检查因为本方案当时仍含占位文本而失败，已在本次文档收口中补齐，不把该次失败误记为代码失败。

## 完成标准

- 1,200+ deleted fixture 可以分页读取，单页只物化当前关系数组。
- deleted_at 排序、NULL cursor、space/status 隔离和 next cursor 有 Data 回归保护。
- 三端回收站支持展开后的 load-more，restore 和 stale completion 有 UI 测试保护。
- AppEnvironment 生产路径注入 deleted page action，旧全量 action 只作为兼容 fallback。
- Package 测试、远程 CI、文档检查和 review round 收口完成。

## 剩余风险

- 真实设备长列表内存与滚动帧率仍需 Instruments 或人工验证。
- 兼容 fallback 若被外部测试或未来调用方使用，仍可能全量读取，需后续移除旧 action 或增加调用方门禁。
- AppEnvironment 首次数据库打开和 migration 仍在主线程，本方案不扩大为完整 bootstrap 重构。
