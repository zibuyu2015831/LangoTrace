# 任务方案：阅读库游标分页与服务端筛选

状态：Done
自审核状态：Reviewed
类型：refactor
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

用户已明确授权当前分支进行深入架构与性能评估、重构、分批提交、远程推送和对抗式验证。本方案承接阅读库审计遗留的全量 materialization 风险，覆盖 Data 查询契约、Store 状态和三端列表触底加载。

## 需求与现状

`GRDBReadingLibraryRepository.listDocuments` 当前把一个语言空间内的全部文档摘要和关系数组一次性读取到内存。iPhone、iPad 和 macOS 页面再通过 `filteredDocuments` 对 collection / tag 做主 actor 内存过滤，筛选变化也没有重新查询。此前的 deleted-only、bind-limit 和收藏 SQL 优化减少了重复工作，但没有解决大资料库的结果集、SwiftUI diff 和关系数组峰值。

## 目标

1. 建立稳定的 keyset cursor 页面契约，排序沿用 `last_opened_at DESC, updated_at DESC, title ASC, id ASC`，每页有明确上限和 `nextCursor`。
2. 将 favorites、collection、tag 和 search 条件下推到 Data SQL，保持 language space、active status 和软删除隔离。
3. 独立返回当前空间的 collection / tag facet 选项，避免第一页或当前筛选结果导致菜单选项消失。
4. Store 只保留已加载页面，支持取消、generation 防 stale、去重和 `loadMore`。
5. 三端阅读列表在最后一项出现时自动触发下一页，不改变文档打开、收藏、软删除、恢复和详情语义。

## 非目标

- 不分页回收站列表，回收站继续使用已有 deleted-only 查询。
- 不改变 reading document schema、导出格式、软删除规则或隐私外发边界。
- 不为历史已发布数据设计迁移，cursor 仅是可重建的 UI 查询状态。
- 不在本轮引入服务端全文搜索引擎，保留现有 search index + LIKE 语义。

## 证据与决策依据

- reading audit 和 `docs/plans/done/2026-12-30-refactor-reading-library-query-bounds.md` 将完整 summary 数组和分页列为明确后续风险。
- `docs/spec/012-reading-learning-domain.md` 要求阅读库支持 list / search / filter / open，并要求异步列表请求具备 generation 防护。
- 当前 v34 hot-read index 已覆盖阅读列表排序，keyset cursor 可复用现有排序字段。
- collection / tag 目前只在 UI 内存过滤，导致筛选后仍物化整个空间，属于可由 action / repository 契约直接收敛的高影响路径。

来源 finding 与 work item：

- `2026-12-30` reading remaining audit → `P1-READING-FULL-LIST-MATERIALIZE` → keyset page seam + Store load-more。
- `2026-12-30` reading remaining audit → `P1-READING-FILTER-IN-MEMORY` → collection / tag / favorite SQL filters + facet seam。

## 约束映射与验证路径

- `docs/spec/004-swiftui-architecture.md`：三端 UI 通过 Store / action seam 访问 Data，不直接操作 GRDB。
- `docs/spec/007-data-storage-migration-export-and-attachments.md`：reading data 以 language space 为边界，summary 不携带正文。
- `docs/spec/009-testing-and-verification.md`：先写 Package 单元测试，跨端重验证交由 GitHub Actions。
- `docs/spec/012-reading-learning-domain.md`：异步 reload、筛选和 stale completion 必须有状态边界。

## 涉及代码与文档

- `Packages/LangoTraceCore/Sources/LangoTraceCore/ReadingLibrary.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/GRDBReadingLibraryRepository.swift`
- `Packages/LangoTraceData/Tests/LangoTraceDataTests/Reading/GRDBReadingLibraryRepositoryTests.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingActions.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingLibraryStore.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingViews.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingViewComponents.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/Reading/ReadingLibraryStoreTests.swift`
- `LangoTraceApp/AppEnvironment.swift`
- `docs/spec/012-reading-learning-domain.md`
- `docs/architecture/002-system-map.md`
- `docs/review/INDEX.md`

## 实施方案

1. 先在 Core / Data / UI 测试中加入页面大小、cursor 顺序、SQL filters、facet 选项和 Store load-more 的失败用例。
2. 在 Core 定义 `ReadingLibraryPageRequest`、`ReadingLibraryPageCursor` 和 `ReadingLibraryPage`，限制 page size 并保持 Sendable。
3. Data 以 `EXISTS` 下推 collection / tag 条件，使用动态 cursor 条件保持 NULL `last_opened_at` 的稳定顺序，读取 `limit + 1` 判断 `nextCursor`，并以独立 facet 查询返回可用选项。
4. UI action 新增 page seam，保留旧列表 seam 作为测试 / 兼容 fallback。Store 以 generation、取消任务、页面去重和 append 处理首次加载与触底加载。
5. 三端列表在最后一项出现时调用 `loadMore()`，按钮、筛选和详情交互保持显式且不自动触发 AI / TTS。
6. 运行 Data / UI 聚焦和全量测试，执行 SwiftFormat、SwiftLint、docs 检查，并由远程 CI 完成三端构建。

## 严格方案自审核记录

审核日期：2026-12-30
审核方式：主会话自审核，结合阅读库代码调用图和既有 review round
审核轮次：双轮

第一轮发现与修订：

- P1：只把 SQL 加 LIMIT 会让 collection / tag 菜单在分页后丢失选项。修订为 page response 携带独立 facet 结果。
- P1：直接使用 `last_opened_at` 比较会在 NULL 记录间产生错误边界。修订为区分非 NULL / NULL 分支并锁定 `updated_at/title/id` tie-break。
- P1：筛选和空间切换期间旧页面可能追加到新列表。修订为首次 reload 与 load-more 共用 generation，成功前核对 space、request fingerprint 和 cursor。
- P2：三端列表触底事件可能重复触发。修订为 Store 持有 `isLoadingMore` 和 cursor guard，UI 触发采用最后一项 `.onAppear`。

第二轮落地检查：

- TDD 首个失败测试分别位于 Data page query 和 UI Store load-more，旧代码没有 page type / page action seam，必须编译或行为失败。
- 无 schema、网络、Keychain、Provider 或敏感数据外发变化。Facet 只读取本地 collection / tag 元数据。
- 本地聚焦验证为 Data / UI package tests，完整跨端构建由 CI 执行。

仍需用户确认的问题：无。用户综合优化授权覆盖本方案。
是否允许进入实现：是。

## TDD / 测试落点

- Core：`ReadingLibraryPageRequestTests` 验证 page size clamp、cursor Equatable / Sendable 语义。
- Data：`GRDBReadingLibraryRepositoryTests` 新增 `pagedListingReturnsStableCursorPages`、`pagedListingAppliesCollectionAndTagFilters`、`pagedListingReturnsFacetsOutsideCurrentPage`。
- UI：`ReadingLibraryStoreTests` 新增 `loadMoreAppendsNextPageWithoutDuplicates`、`filterChangesResetCursorAndReloadPage`、`staleLoadMoreIsDiscardedAfterSearchChange`。
- 先失败用例：调用不存在的 page seam / page types，随后实现最小 Core、Data、UI 变更。

## 验证命令

聚焦：

```bash
swift test --package-path Packages/LangoTraceCore --disable-sandbox --filter ReadingLibraryPage
swift test --package-path Packages/LangoTraceData --disable-sandbox --filter GRDBReadingLibraryRepositoryTests
swift test --package-path Packages/LangoTraceUI --disable-sandbox --filter ReadingLibraryStoreTests
```

静态：

```bash
swiftformat --lint . --exclude .build,build,DerivedData,LangoTrace.xcodeproj --cache ignore
swiftlint --no-cache
scripts/check-docs.sh
git diff --check
```

完整验证：由 GitHub Actions `CI` 运行 package tests、XcodeGen、三端构建、macOS AppTests、Python tooling、lint、format 和 docs checks。

## 文档影响检查

本任务改变 reading Data action contract、UI 列表状态和阅读性能事实。完成后更新 `docs/spec/012-reading-learning-domain.md`、`docs/architecture/002-system-map.md`、`docs/review/INDEX.md`、专项 review round 和 CI history。无需更新产品北极星、ADR、隐私或数据 schema 规范。

## 完成标准

- 1000+ 文档 fixture 可按页读取，不构造全量 summary / relation 数组。
- search / favorite / collection / tag 条件在 SQL 生效，facet 选项稳定可用。
- Store load-more、筛选重载、空间切换和 stale completion 有测试保护。
- 三端列表能继续加载后续页面，Data / UI 全量测试和远程 CI 通过。
- 方案、系统地图、spec 和 review round 与实现一致。

## 剩余风险

- SwiftUI `List` / `LazyVStack` 的真实设备内存曲线和滚动帧率仍需要 Instruments 或人工长列表验证。
- 回收站仍为完整数组，若未来回收站规模也增长，需要独立 cursor seam。

## 完成记录

- 代码提交：`702ec6d`、`40f05ef`、`35cb8f8`、`979b9c9`
- Core page contract：2 tests 全绿。
- Data reading repository：25 tests 全绿，包含 NULL `last_opened_at` cursor 和首屏 facet / 后续页跳过重复 facet 扫描。
- UI `ReadingLibraryStoreTests`：18 tests 全绿，覆盖 append、页内去重、stale load、搜索与 collection filter cursor reset。
- App / UI 通过 AppEnvironment 注入 page action，iPhone、iPad、macOS 列表末项触发下一页。
- `git diff --check` 和仓库固定 SwiftFormat 0.64.8 lint 通过。
- 远程完整 CI 已通过 GitHub Actions workflow dispatch run `52672628936`，结果已追加到 `docs/development/003-ci-run-history.md`。
