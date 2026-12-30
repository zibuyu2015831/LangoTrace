# 本地搜索索引新鲜度与准备状态收敛

状态：User Approved  
自审核状态：Reviewed  
类型：refactor  
创建日期：2026-12-30  
最后更新日期：2026-12-30

## 用户确认记录

用户已授权对当前分支和 worktree 进行架构、性能、交互和文档优化，并允许在必要时重构现有实现。该授权覆盖本方案的本地搜索派生索引、数据库迁移、UI 准备状态和对应测试。未改变产品、本地优先、Provider 隐私或同步决策。

## 需求或问题描述

本地搜索面板在每次打开时都以全量 rebuild 作为新鲜度保证。当前 `GRDBLocalSearchRepository` 只在显式 rebuild 时写入 FTS，Entry、LearningMaterial 或 MemoryItem 发生变更后不会维护全局 `search_index`。这带来两个问题：

1. 直接调用搜索 seam 时可能得到陈旧结果，搜索面板只能依赖打开时的全量重建来掩盖问题。
2. 每次打开面板都会对当前空间执行一次完整写事务和逐行 FTS 重建，即使主数据没有变化，也会阻塞同库写入并放大长内容空间的 IO。

`SearchPaletteStore.prepare()` 在异步 rebuild 前就把 `didPrepare` 设为真，App 装配层又吞掉 rebuild 错误。失败后同一面板无法重试，用户只能看到空结果而没有可见错误。

## 现状与证据

- `Packages/LangoTraceData/Sources/LangoTraceData/GRDBLocalSearchRepository.swift` 的 `rebuildSearchIndex` 每次删除并重建一个空间的全部 entries、active memory items 和 reading documents。
- `Packages/LangoTraceData/Sources/LangoTraceData/GRDBLearningContentRepository.swift` 和 `GRDBMemoryItemRepository.swift` 的主数据写路径没有更新全局 `search_index`。
- `Packages/LangoTraceUI/Sources/LangoTraceUI/SearchPaletteStore.swift` 在 await 前设置 `didPrepare`，没有失败状态或准备任务协同。
- `LangoTraceApp/AppEnvironment.swift` 通过 `try?` 吞掉 search rebuild 错误。
- `docs/spec/007-data-storage-migration-export-and-attachments.md` 当前仍把 rebuild-on-open 描述为 v1 维护路径，需要更新为按空间来源指纹跳过无变化重建，并保留显式 repair rebuild。
- 现有测试显式调用 `rebuildSearchIndex`，没有覆盖主数据变更后 ensure 的失效判断、相同来源跳过和准备失败可重试。

来源审查：`2026-12-30-architecture-performance-review` 的本地搜索复查，发现索引陈旧和重复全量 rebuild 风险。该复查不是新的产品决策，仅作为本方案的性能与正确性证据。

## 目标、范围和非目标

目标：

- 新增 v36 搜索来源状态表和相关 SQLite source-revision triggers，按 language space 记录派生索引 schema 版本、当前来源 revision 和已索引 revision。
- 新增 `ensureSearchIndex(spaceID:)`。来源 revision 未变化时只做轻量状态检查，来源变化或状态缺失时才在一个写事务内重建并提交状态。
- 保留 `rebuildSearchIndex` 作为显式 repair/backfill 入口，并让它同步状态。
- 减少重建中已经 `removeAll` 后逐条重复 DELETE 的 FTS 写入。
- 让搜索面板只在准备成功后标记 ready，失败可见且可以重试，重复 prepare 不重复启动 rebuild。
- 通过 Data、UI 和迁移测试锁定上述行为。

非目标：

- 本轮不引入跨空间搜索。
- 本轮不把 FTS 变成同步或导出真源。
- 本轮不实现每次主数据写入的增量 FTS upsert。来源指纹保证面板打开和显式 ensure 时的正确性，增量写入仍保留为后续可选优化。
- 本轮不修改 reading hit 的 block 定位模型、不做查询结果缓存，也不引入后台常驻索引线程。

## 约束映射与验证路径

- `docs/workflows/add-storage-migration.md`：新增 schema 必须有 migration、事务边界、迁移测试和派生数据可重建策略。
- `docs/spec/007-data-storage-migration-export-and-attachments.md`：FTS 是本地可重建派生数据，不进入同步和必需导出。
- `docs/spec/009-testing-and-verification.md`：本机只做包级轻量测试，跨模块和完整构建交给 CI。
- `docs/review/README.md`：数据库 schema / Repository 变化触发专项审查和 review round。
- `docs/architecture/002-system-map.md`：系统地图需记录新的按空间 ensure 行为和 schema 头。

## 实施方案

1. Core 扩展 `LocalSearchRepository` 的 `ensureSearchIndex` contract，并保留默认 fallback 到 `rebuildSearchIndex`，避免测试替身和未来实现被迫同时迁移。
2. Data 新增 v36 `search_index_space_state`，以 `(space_id)` 为主键，记录 `source_revision`、`indexed_source_revision`、`index_schema_version` 和 `updated_at`。Entries、current learning material、可搜索 memory 字段、reading document 内容状态和当前结构 block 的相关写入由 SQLite trigger 推进对应 space 的 source revision，避免每次打开都扫描长文本，也避免相同长度文本替换的聚合碰撞。
3. Data 实现 ensure。先在同一 writer 边界读取 source revision 和状态，revision 与 schema 都相同则跳过 rebuild，否则清理并 cursor 重建，成功后写入 indexed revision。显式 rebuild 总是执行并更新状态。重建插入路径使用 insert-only writer，避免 `removeAll` 后每行再次 DELETE。
4. UI 将 `LocalSearchActions.rebuildIndex` 改为 throwing action。`SearchPaletteStore` 只在 ensure 成功后设置 `didPrepare`，准备失败保留可重试状态，重复调用在 indexing 期间直接复用当前准备过程，不再启动第二次 action。搜索视图提供本地化的失败提示和 Retry 操作。
5. AppEnvironment 连接 `ensureSearchIndex`，不再吞掉 ensure 错误。搜索查询仍保持本地错误降级，但准备失败不再静默伪装成零结果。
6. 更新 spec、system map、migration 事实、review round 和 CI 历史，保证文档不再把“每次打开都全量 rebuild”写成当前实现。

## 严格方案自审核记录

审核日期：2026-12-30  
审核方式：主会话自审核，并结合只读搜索性能审查结果  
审核轮次：第一轮和第二轮覆盖  
未使用额外隔离方案审查的原因：当前已有只读性能审查代理返回了代码证据，本方案由主会话逐项核对相关 workflow、spec、Core contract、migration registry、Data tests 和 UI tests。

发现摘要：

- P1：全量 rebuild 没有来源状态，且主数据写路径不维护全局 FTS，导致重复 IO 和陈旧窗口。已纳入 v36 ensure 和 SQLite source-revision triggers 测试。
- P1：prepare 在 await 前标记完成，错误被吞掉后无法重试。已改为 throwing action、成功后标记和可见 retry。
- P2：增量写路径仍未接入 FTS。作为明确非目标保留，ensure 在用户打开搜索或调用 repair 时保证结果重新与主数据对齐。
- P2：source-revision triggers 只覆盖本轮已知会影响搜索文本的列。未来新增可搜索来源或绕过受控写路径的表变更时，必须同步扩展 trigger 和 migration 测试。

写回修改：补充了 migration id、事务边界、错误传播、准备状态、测试落点、非目标和残余风险，明确 ensure 是用户路径的 freshness gate，rebuild 是 repair 入口。

仍需用户确认的问题：无。用户的架构和性能优化授权已覆盖本方案。

是否允许进入实现：是。

## TDD / 测试落点

先失败测试：

- `Packages/LangoTraceData/Tests/LangoTraceDataTests/Search/LocalSearchTests.swift`
  - `ensureSearchIndexSkipsRebuildWhenSourceRevisionIsUnchanged`
  - `ensureSearchIndexRebuildsAfterEntryMutation`
  - `migrationCreatesSearchIndexSpaceState`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/Search/SearchPaletteStoreTests.swift`
  - `prepareDoesNotMarkReadyWhenIndexPreparationFails`
  - `prepareCanRetryAfterFailure`
  - `duplicatePrepareCallsShareOnePreparation`

聚焦命令：

```bash
swift test --package-path Packages/LangoTraceData --filter LocalSearchTests
swift test --package-path Packages/LangoTraceUI --filter SearchPaletteStoreTests
```

完整验证：跨模块构建、AppTests、SwiftLint、SwiftFormat、文档检查交给 GitHub Actions `Build & Test`，本机不主动运行 `scripts/verify.sh`。

## 文档影响检查

需要更新：

- `docs/spec/007-data-storage-migration-export-and-attachments.md`
- `docs/architecture/002-system-map.md`
- `docs/review/INDEX.md`
- 新增 `docs/review/rounds/2026-12-30-local-search-freshness/README.md`
- `docs/development/003-ci-run-history.md`

不需要更新：产品主参考、ADR、同步、导出和隐私决策。FTS 仍是本地可重建派生数据。

## 完成标准

- v36 migration 在新库和旧 v35 库上可重复执行，状态表按空间隔离。
- 同一 source revision ensure 不执行 FTS rebuild，entry / material / memory / reading 可搜索来源变化后 ensure 会重建。
- 显式 rebuild 会清理 stale rows 并同步来源状态。
- 搜索准备失败可见、可重试，重复 prepare 不触发重复 action。
- Data 和 UI 聚焦测试通过，CI `Build & Test` 通过。
- `scripts/check-docs.sh`、`git diff --check` 通过，active plan 归档到 done，review round 标为 Verified。

## 剩余风险

- source revision 依赖已登记的 SQLite trigger。未来新增可搜索字段或直接 SQL 写路径时，若没有同步登记 trigger，可能延迟一次重建。
- 读取长内容的首次 ensure 仍会产生一次完整 rebuild，这是派生索引首次建立的必要成本。
- 搜索读取 cancellation 仍依赖 stale-result guard，底层 SQLite read 不会在用户快速改词时主动中止。
- reading hit 仍是文档级定位，block 级跳转另行规划。

## 实施记录

- 2026-12-30：完成 Core `ensureSearchIndex` contract、Data v36 freshness migration、source-revision triggers、insert-only rebuild writer 和 UI preparation failure/retry 状态。
- 2026-12-30：聚焦验证通过。
  - `swift test --package-path Packages/LangoTraceData --filter LocalSearchTests`，14 tests passed。
  - `swift test --package-path Packages/LangoTraceUI --filter SearchPaletteStoreTests`，9 tests passed。
- 2026-12-30：补充 `AppEnvironment` 的 ensure 接线、本地化失败提示、spec 007 和系统地图事实更新。
- 2026-12-30：远程 CI `52711267743` 首次执行时暴露 companion extraction 回归测试的异步 capture 时序竞态，Core / Data 已通过。该问题属于同批次测试修复，已在 `e184dd9` 改为同步锁保护捕获并重新触发完整 CI `52713609914`。
- 2026-12-30：远程 CI `52724635813` 在代码快照 `dd55758` 上完整通过。Package tests、XcodeGen、三端构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace 全部通过。

当前状态：Verified，已归档到 `docs/plans/done/`。
