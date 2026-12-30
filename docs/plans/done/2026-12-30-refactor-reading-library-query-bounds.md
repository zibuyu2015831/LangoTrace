# 任务方案：阅读库删除列表与关系查询边界优化

状态：Verified
自审核状态：Reviewed
类型：refactor
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

用户已授权当前分支进行深入架构和性能优化、重构、测试、分批提交、远程推送和对抗式验证。本方案处理阅读库读取路径，不改变阅读文档展示语义、软删除语义或隐私边界。

## 需求与现状

只读审计发现两项高影响问题：

1. `ReadingLibraryStore.reload(includeDeleted: true)` 并发调用 active `listDocuments(false, query)` 和 `listDocuments(true, nil)`。后一个查询返回 active + softDeleted，Store 再丢弃 active，导致删除列表重复读取、解码和关系预取全部 active 文档。
2. `GRDBReadingLibraryRepository.summaries(from:)` 将所有文档 ID 拼成 `IN (?, ...)`。文档数量超过 SQLite bind 参数限制时，阅读库列表会直接失败。当前没有大列表回归测试。

这两项都由当前 UI/Data 审计确认，分别属于 `P1-READING-DELETED-DUPLICATE` 和 `P1-READING-BIND-LIMIT`。

## 目标

1. 新增 deleted-only action seam，让删除列表 SQL 直接限制 `library_status = 'softDeleted'`。
2. 保持现有 `listDocuments(includeDeleted: true)` 的兼容语义，避免静默改变已有调用方。
3. 移除关系预取对文档 ID bind 列表的依赖，使用同一筛选条件的 CTE 关联标签和合集。
4. 保留搜索、favorites、空间隔离、排序、标签合集顺序和软删除展示结果。
5. 用 UI action 测试和 Data 1,200 文档 fixture 锁定性能边界。

## 非目标

- 不在本轮实现阅读库分页或虚拟列表。最终 summary 数组仍由页面需要完整保留。
- 不改变搜索语法、阅读文档 schema、标签/合集关系表或软删除生命周期。
- 不把 relation 查询改成读取整个空间的所有关系。CTE 必须复用当前文档筛选条件。

## 来源 finding 与 work item

- `2026-12-30` reading library audit → `P1-READING-DELETED-DUPLICATE` → 增加 deleted-only action 和 repository 方法。
- `2026-12-30` reading library audit → `P1-READING-BIND-LIMIT` → CTE relation prefetch，不再构造 document ID placeholder 列表。

## 约束映射与验证路径

- `docs/spec/007-data-storage-migration-export-and-attachments.md` 要求阅读主数据按 language space 隔离，并保持本地 SQLite/GRDB repository 边界。
- `docs/spec/004-swiftui-architecture.md` 要求页面通过 action/store seam 读取，不直接操作数据库。
- `docs/spec/009-testing-and-verification.md` 要求 Data/UI 行为先有 package 单元测试，跨平台构建交由 CI。

## 涉及代码和文档

- `Packages/LangoTraceData/Sources/LangoTraceData/GRDBReadingLibraryRepository.swift`
- `Packages/LangoTraceData/Tests/LangoTraceDataTests/Reading/GRDBReadingLibraryRepositoryTests.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingActions.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingLibraryStore.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/Reading/ReadingLibraryStoreTests.swift`
- `LangoTraceApp/AppEnvironment.swift`
- `docs/architecture/002-system-map.md`
- `docs/review/rounds/2026-12-30-reading-library-query-bounds/README.md`

## 实施方案

1. 先修改 UI/Data 测试。UI 测试要求 deleted-only action 被调用，Data 测试插入超过 SQLite 常见 bind-limit 的文档并要求列表成功，旧实现应分别编译失败或运行失败。
2. 在 `ReadingLibraryActions` 增加 `listDeletedDocuments`，为旧测试和 disabled action 提供兼容默认实现。App 注入 repository 的 deleted-only 方法，Store reload 使用新 seam。
3. 在 Data repository 增加 `listDeletedDocuments(spaceID:)`。内部复用列表筛选构造，但直接加入 `library_status = 'softDeleted'`。
4. 将标签和合集 relation 预取改为 `visible_documents` CTE，复用当前 space/status/favorite/search 条件，不再拼接 document ID bind 列表。关系行使用 cursor 映射，保留最终 summary 数组和排序。
5. 运行 Data/UI 聚焦和全量测试、lint、docs 检查及远程完整 CI。

## 严格方案自审核记录

审核日期：2026-12-30
审核方式：`/root/reading_library_audit` 只读审计 + 主会话代码核验
审核轮次：完整双轮

第一轮问题与修订：

- P1：如果直接改变 `includeDeleted: true` 语义，可能影响旧调用方。修订为新增 deleted-only 方法，保留原方法行为。
- P1：如果关系查询只按 space 读取，会把搜索结果之外的标签合集加载进内存。修订为 relation 查询使用同一筛选条件的 `visible_documents` CTE。
- P2：CTE 参数顺序容易错位。修订为 CTE 复用原始 `StatementArguments`，不额外增加 relation bind 参数，并加入搜索/favorite/soft-delete 回归。

第二轮测试和落地审查：

- TDD UI 用例锁定 Store 不再通过 `includeDeleted: true` 读取全量 active 列表。
- TDD Data 用例使用 1,200 个最小 reading document rows，旧 placeholder 实现必须触发 bind-limit，CTE 实现必须成功并保持顺序。
- relation CTE 只选 metadata，不读取正文 body，保持现有窄列约束。
- 新 action seam 不新增权限、网络、schema 或敏感日志边界。

是否允许进入实现：是。用户综合优化授权覆盖本方案。

## TDD / 测试落点

- UI：`ReadingLibraryStoreTests` 新增 deleted-only action 请求断言。
- Data：`GRDBReadingLibraryRepositoryTests` 新增 1,200 文档列表测试和 deleted-only repository 测试。
- 先失败行为：`loadsDocumentsForCurrentLanguageSpaceOnly` 的 deleted-only action 断言、`documentListingHandlesMoreThanSQLiteBindLimit`。

聚焦验证：

```bash
swift test --package-path Packages/LangoTraceData --disable-sandbox --filter GRDBReadingLibraryRepositoryTests
swift test --package-path Packages/LangoTraceUI --disable-sandbox --filter ReadingLibraryStoreTests
```

完整验证：

```bash
swift test --package-path Packages/LangoTraceData --disable-sandbox
swift test --package-path Packages/LangoTraceUI --disable-sandbox
swiftformat --lint . --exclude .build,build,DerivedData,LangoTrace.xcodeproj --cache ignore
swiftlint --no-cache
scripts/check-docs.sh
git diff --check
```

## 文档影响检查

完成后更新 system map 的阅读列表读取事实，并创建专项 review round。产品主参考、ADR 和数据 schema 规范不需要改变。

## 完成标准

- deleted-only reload 不再读取并过滤 active 文档。
- 1,200+ 文档列表不因 relation bind-limit 失败，搜索/favorite/软删除结果保持正确。
- Data/UI 聚焦和全量测试、远程 CI、lint、文档检查通过。
- 代码、system map、review round 和任务方案同步，方案移入 `docs/plans/done/`。

## 剩余风险

- 阅读列表仍返回完整 summary 数组，极大文档库的 UI 虚拟化和分页需要独立方案。
- CTE relation 查询会重复执行筛选子查询两次，后续可通过 SQLite query plan 和真实 fixture 再评估是否需要 MATERIALIZED CTE 或临时表。


## 实施记录

- UI `ReadingLibraryActions` 增加 `listDeletedDocuments`，旧调用方获得过滤兼容实现，Store reload 直接并发 active 与 deleted-only 查询。
- `GRDBReadingLibraryRepository.listDeletedDocuments` 直接约束 `library_status = softDeleted`。列表关系预取改为复用可见文档条件的 `visible_documents` CTE，标签和合集都通过 `Row.fetchCursor` 读取。
- 新增 UI action 请求测试、Data deleted-only 测试和 1,200 文档 bind-limit 回归。
- TDD red 先因 action seam 缺失编译失败，green 后通过。
- 本地验证：Data package 309 tests / 34 suites，UI package 646 tests / 101 suites，SwiftFormat 0 files require formatting，SwiftLint 仅既有基线 warning。
- 远程 CI：`52651337025` 在 `604406e` 的 SwiftFormat 检查失败，原因是新增测试未按 0.64.8 规则格式化。已在 `03d1135` 修正，`52652765837` 完整通过。

远程 CI 通过后，方案按完成标准归档。

## 实施后复核

- 保留 `listDocuments(includeDeleted: true)` 的原兼容语义，避免破坏其他调用方。
- CTE 仍复用 space、状态、favorite 和 search 条件，未扩大关系数据读取范围。
- 本轮未引入 migration、网络请求、权限变化或敏感数据路径。
