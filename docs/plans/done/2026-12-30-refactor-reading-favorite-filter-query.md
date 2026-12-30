# 任务方案：阅读库收藏筛选下推

状态：Verified
自审核状态：Reviewed
类型：refactor
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

用户已明确授权当前分支进行架构与性能综合优化、重构、分批提交、远程推送和对抗式验证。本方案属于该授权范围，处理阅读库收藏筛选仍在主 actor 全量物化后才过滤的问题。

## 需求与现状

`ReadingLibraryStore` 当前把 `selectedLibraryFilter` 只应用在 `filteredDocuments` 的内存过滤中。收藏视图仍先通过 `ReadingLibraryActions.listDocuments` 读取当前空间的全部活跃文档、关系数组和摘要，再在 SwiftUI 读取时筛选。资料量增长后，收藏视图会承担不必要的 SQLite 行、关系字典、数组和 SwiftUI diff 成本。`GRDBReadingLibraryRepository.listDocuments` 已经具备 `ReadingLibraryFilter` 参数和 `is_favorite` 条件，但 App action seam 没有把该参数传入。

## 目标

1. 将 `.favoritesOnly` 作为阅读库列表查询的一部分传过 action seam，直接由 SQL 过滤。
2. 收藏筛选变化时取消旧的搜索 reload 并发起新的列表加载，保持 stale load 防护。
3. 保留 collection / tag 的现有内存筛选语义和筛选选项来源，避免本轮引入分页或 facet 契约。
4. 保持默认 `.all`、搜索、软删除列表、收藏写入和跨语言空间切换行为。

## 非目标

- 不在本轮实现阅读库分页或 load-more。
- 不把 collection / tag 筛选下推到 SQL，因为当前 UI 依赖完整文档关系生成筛选选项，需要单独的 facet 查询契约。
- 不改变阅读文档 schema、导出、软删除或隐私边界。

## 证据与决策依据

- `ReadingLibraryStore.reload` 只向 action 传递搜索词，`filteredDocuments` 仍在内存执行收藏筛选。
- `GRDBReadingLibraryRepository.listDocuments(spaceID:includeDeleted:filter:search:)` 已有可复用的收藏 SQL 条件，无需 migration。
- 当前 v34 已有匹配列表排序的 reading hot-read index，本方案只减少返回集和关系预取规模。
- `docs/plans/done/2026-12-30-refactor-reading-library-query-bounds.md` 已记录完整列表分页需要新的 UI 契约，本方案保持该边界。

来源 finding 与 work item：

- `2026-12-30` reading remaining audit → `P2-READING-FAVORITE-FILTER-MATERIALIZE` → 将收藏条件下推到 repository action seam。

## 约束映射与验证路径

- `docs/spec/004-swiftui-architecture.md`：UI 通过 action seam 访问 Data，不直接持有 GRDB。
- `docs/spec/007-data-storage-migration-export-and-attachments.md`：阅读资料查询必须保持 language space 隔离和软删除语义。
- `docs/spec/009-testing-and-verification.md`：先写 Package 单元测试，跨端完整构建交由 CI。

## 涉及代码与文档

- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingActions.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingLibraryStore.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/Reading/ReadingLibraryStoreTests.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/Reading/ReadingLibraryProgressPresentationTests.swift`
- `LangoTraceApp/AppEnvironment.swift`
- `docs/architecture/002-system-map.md`
- `docs/review/INDEX.md`
- `docs/review/rounds/2026-12-30-reading-favorite-filter-query/README.md`

## 实施方案

1. 先修改 UI fake 和测试，增加 action 收到 `ReadingLibraryFilter` 的断言，验证 `.favoritesOnly` 下发和 filter 切换会重新查询。
2. 将 `ReadingLibraryActions.listDocuments` 的闭包参数扩展为 `ReadingLibraryFilter`，默认 disabled action 与所有测试 fake 同步更新。
3. Store reload 使用当前 `selectedLibraryFilter`，`updateLibraryFilter` 在值变化时调度一次不含 deleted 的 reload。
4. App action adapter 将 filter 传入 `GRDBReadingLibraryRepository.listDocuments`。
5. 保留 `filteredDocuments` 的 collection、tag 和 favorite 保护过滤，确保旧 action 注入或异步竞态下 UI 仍不会展示非收藏项。
6. 运行 UI / Data 聚焦测试、SwiftFormat、SwiftLint 和远程 CI。完成后更新系统地图和 review round，移动方案到 done。

## 严格方案自审核记录

审核日期：2026-12-30
审核方式：主会话自审核，结合 reading remaining audit 子代理只读审计和当前调用图核验
审核轮次：双轮

第一轮发现与修订：

- P1：直接把 collection / tag 也下推会让可用筛选选项随着当前筛选结果消失。修订为本轮只下推 `.favoritesOnly`，collection / tag 保留内存语义并列入后续分页 / facet 方案。
- P1：收藏切换后如果只更新数组，SQL 过滤列表会保留已取消收藏项。修订为 `filteredDocuments` 保留保护过滤，并在筛选切换时重新加载。
- P2：旧测试 action 闭包签名会编译失败。实施步骤纳入所有 UI 测试 fake、disabled action 和 App adapter。

第二轮落地检查：

- TDD 首个失败点是 fake 记录结构和 action 闭包新增 filter 参数的编译 / 行为测试。
- 无 schema、迁移、网络、Keychain、Provider 或外发变化。
- 聚焦验证为 `swift test --package-path Packages/LangoTraceUI --disable-sandbox`，Data 侧复用既有 repository filter tests，完整验证交由 CI。

仍需用户确认的问题：无。用户综合优化授权覆盖本方案。
是否允许进入实现：是。

## TDD / 测试落点

- UI：`ReadingLibraryStoreTests` 新增 `libraryFilterChangeReloadsWithFavoritesFilter`，并让 `FakeReadingLibraryActions.ListRequest` 记录 filter。
- UI：默认 reload 测试断言 `.all` 传入，确保行为兼容。
- Data：`GRDBReadingLibraryRepositoryTests` 新增 favorites filter SQL query 回归，验证现有 repository filter 条件通过 App seam 被使用。
- 先失败用例：新增测试在 `ReadingLibraryActions` 尚未携带 filter 参数时编译失败，随后实现最小 action / store 变更。

## 验证命令

聚焦：

```bash
swift test --package-path Packages/LangoTraceUI --disable-sandbox
swift test --package-path Packages/LangoTraceData --disable-sandbox --filter GRDBReadingLibraryRepositoryTests
```

静态：

```bash
swiftformat --lint Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingActions.swift Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingLibraryStore.swift Packages/LangoTraceUI/Tests/LangoTraceUITests/Reading/ReadingLibraryStoreTests.swift Packages/LangoTraceUI/Tests/LangoTraceUITests/Reading/ReadingLibraryProgressPresentationTests.swift LangoTraceApp/AppEnvironment.swift
swiftlint lint --config .swiftlint.yml Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingActions.swift Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingLibraryStore.swift Packages/LangoTraceUI/Tests/LangoTraceUITests/Reading/ReadingLibraryStoreTests.swift Packages/LangoTraceUI/Tests/LangoTraceUITests/Reading/ReadingLibraryProgressPresentationTests.swift LangoTraceApp/AppEnvironment.swift
scripts/check-docs.sh
```

完整验证：由 GitHub Actions `CI` 在 `arch/performance-review` 运行所有 package tests、三端 build、AppTests、lint、format 和 docs checks。

## 文档影响检查

代码行为改变只影响阅读列表 action seam 和 UI 查询路径。需更新 `docs/architecture/002-system-map.md` 的阅读列表性能事实、`docs/review/INDEX.md`、新增专项 review round 和 CI history。无需更新 ADR、产品主参考、隐私、数据 schema 或 release 文档。

## 实施记录

- `e55b7a3` 实现 `ReadingLibraryFilter` action seam，Store reload 在 SQL 列表查询中传递当前收藏筛选，切换收藏筛选时触发受 generation 保护的异步 reload，App adapter 将 filter 传入 Data repository。
- `7ed3d5e` 修正 Data favorites 回归断言并推送远程。
- 本地验证：UI 全量 648 tests / 101 suites 通过，Data 全量 311 tests / 34 suites 通过。SwiftFormat 0.64.8、SwiftLint 基线检查、`git diff --check` 通过。
- 远程 CI `52663117789`（head `7ed3d5e`）通过全部 package tests、三端构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace。


## 完成标准

- 收藏筛选 action 查询携带 `.favoritesOnly`，默认列表携带 `.all`。
- 收藏筛选切换触发可取消、受 generation 保护的 reload。
- UI / Data 聚焦测试、格式检查、文档检查和远程 CI 通过。
- 方案移入 `docs/plans/done/`，review round 记录实现和剩余风险。

## 剩余风险

- collection / tag 仍在内存过滤，资料库超大时仍有全量 materialization 成本。分页和 facet 查询需要独立 UI 契约。
- 本轮没有 Instruments 或真实设备长列表曲线，收益由 SQL 调用图和测试锁定，真实设备曲线留待分页方案。
