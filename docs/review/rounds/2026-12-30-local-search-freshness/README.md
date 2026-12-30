# 本地搜索索引新鲜度专项审查

- 审查类型：专项审查
- 启动时间：2026-12-30
- 完成时间：2026-12-30
- 状态：Verified
- 代码快照：`dd55758c5019a27e588b014b3d0f021159188269`
- 触发原因：搜索面板每次打开都执行全量 rebuild，主数据变化后缺少统一 freshness gate，且准备失败会被吞掉并阻止重试。

## 当前事实源

- `docs/plans/active/2026-12-30-refactor-local-search-freshness.md`
- `docs/architecture/002-system-map.md`
- `docs/spec/007-data-storage-migration-export-and-attachments.md`
- `Packages/LangoTraceData/Sources/LangoTraceData/GRDBLocalSearchRepository.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/AppDatabaseSearchFreshnessMigration.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/SearchPaletteStore.swift`

## 审查发现与处理

| ID | 级别 | 发现 | 处理 |
| --- | --- | --- | --- |
| SEARCH-FRESHNESS-01 | P1 | 相同数据反复打开搜索面板会执行完整 FTS 写事务，主数据变更后又可能出现陈旧索引。 | v36 增加 `search_index_space_state` 和 source-revision triggers。`ensureSearchIndex` 在 revision 与 schema 都相同时跳过 rebuild，来源变化或状态缺失时在同一 writer transaction 内修复。 |
| SEARCH-FRESHNESS-02 | P1 | `SearchPaletteStore.prepare()` 在异步 action 完成前设置 ready，App 装配又吞掉错误，失败无法恢复。 | ready 只在 ensure 成功后设置。失败状态可见并提供 Retry，准备中的重复调用复用同一任务。 |
| SEARCH-FRESHNESS-03 | P2 | rebuild writer 已先清空 FTS 后仍逐行执行重复 DELETE，放大长内容空间的写放大。 | 增加 insert-only rebuild path，保留显式 rebuild 作为 repair 入口。 |
| SEARCH-FRESHNESS-04 | P2 | 未来新增可搜索字段或绕过受控写路径时，freshness trigger 可能漏记。 | 将 trigger 覆盖范围和扩展责任写入 plan、spec 与剩余风险。 |

## 验证记录

- TDD red：新增 source revision、migration、ensure skip/rebuild、准备失败重试和重复 prepare 用例后再实现生产路径。
- Data 聚焦：`swift test --package-path Packages/LangoTraceData --filter LocalSearchTests`，14 tests passed。
- UI 聚焦：`swift test --package-path Packages/LangoTraceUI --filter SearchPaletteStoreTests`，9 tests passed。
- 远程完整 CI：GitHub Actions `52724635813` 在 `dd55758` 上成功，覆盖 Package tests、XcodeGen、三端构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace。
- 文档检查：`scripts/check-docs.sh` 与 `git diff --check` 通过。

## 剩余风险

1. 首次建立某个空间的索引仍需要一次完整 rebuild，这是派生索引初始化成本。
2. SQLite trigger 依赖已登记的可搜索字段，未来直接 SQL 写入或新字段需要同步 migration 和测试。
3. 搜索读取仍以 stale-result guard 处理快速改词，底层 SQLite read 没有主动取消。
4. reading hit 仍提供文档级定位，block 级跳转由后续方案承接。

