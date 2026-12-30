# 任务方案：DatabasePool 本地数据库并发基础设施

状态：Done
自审核状态：Reviewed
类型：refactor
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

用户已授权对当前分支进行架构和性能综合优化、重构、分批提交、远程推送和对抗式测试。本方案承接性能审查中确认的 `DatabaseQueue` 串行读写风险，属于授权范围内的基础设施重构。

## 证据与范围

当前 `AppDatabase`、17 个 Data 生产类型和多个 projection / import seam 直接持有 `DatabaseQueue`。生产持久数据库因此所有读请求共用单一连接。GRDB `DatabasePool` 提供独立 writer 与 reader pool，适合 WAL 下的并发本地读。该批次只迁移生产持久数据库和 repository 类型边界，不改变 schema、migration head、业务语义或导出格式。

## 目标

- `AppDatabase.persistent(at:)` 使用 `DatabasePool`，配置保持 WAL、busy timeout、外键、synchronous、checkpoint 和 journal size 约束。
- `AppDatabase` 对外暴露 `DatabaseWriter` 兼容 seam，写入型 repository 依赖 `DatabaseWriter`，只读 projection 依赖 `DatabaseReader`，不再要求具体 `DatabaseQueue`。
- `AppDatabase.inMemory()` 保留 `DatabaseQueue`，避免 SQLite `:memory:` 多连接不共享状态，同时通过相同 writer seam 覆盖 tests。
- 迁移器使用 `DatabaseWriter`，让 migration 在 queue 和 pool 两种 fixture 上保持同一行为。
- 通过并发 fixture 验证多 reader 可以并行读取、writer 事务仍保持原子性、foreign key 和 migration 正常。
- 保留 `init(databaseQueue:)` 的源码兼容标签，但参数抽象为 `DatabaseWriter`，现有测试 fixture 不需要使用具体 queue API。

## 非目标

- 不新增 schema migration。
- 不修改业务 repository 查询、导出内容、媒体文件策略或 SwiftUI 行为。
- 不把 `DatabaseQueue` 全部从测试 fixture 删除，内存数据库继续使用 queue。
- 不在本批次引入跨进程锁、同步引擎或备份格式变化。

## 实施步骤

1. 在 Data tests 先加入 persistent pool / writer seam / concurrent read and write atomicity failing tests。
2. 将 `AppDatabase` 存储字段和 initializer 抽象为 `DatabaseWriter`，persistent factory 改为 `DatabasePool`，inMemory factory 继续 queue。
3. 将 Data 生产类型的 `DatabaseQueue` 属性和显式 initializer 参数改为 `DatabaseWriter`，保留现有外部标签。
4. 更新 projection reader、photo import pipeline、export service 等直接持有 queue 的边界。
5. 运行 Data 全量测试和 focused concurrency tests，再运行 macOS build。
6. 更新 system map、architecture review round 和 done plan，记录 queue 仍只存在于 in-memory fixture 的事实。

## TDD 落点

- `Packages/LangoTraceData/Tests/LangoTraceDataTests/AppDatabaseTests.swift`
  - persistent factory 返回 writer-backed pool 行为。
  - persistent writer 保持五秒 busy timeout，reader 继续受 GRDB pool 的 readonly connection 策略管理。
  - concurrent read transactions can complete while writers are active under WAL。
  - writer transaction remains atomic while concurrent readers see consistent snapshots。
  - foreign keys and migrations remain enabled through abstract writer seam.
- `Packages/LangoTraceData/Tests/LangoTraceDataTests/DatabasePoolConcurrencyTests.swift`
  - dedicated stress fixture with bounded readers and deterministic synchronization.
- Existing repository test suites remain the regression matrix for queue and pool-backed `AppDatabase` behavior.

## 方案自审核记录

- P1：不能直接把 `DatabaseQueue` 替换为 `DatabasePool` 的类型名。已修订为 `DatabaseWriter` seam，并保留 in-memory queue，避免 `:memory:` 多连接隔离。
- P1：迁移必须在 writer 上运行且不改变事务语义。`DatabaseMigrator.migrate(DatabaseWriter)` 和 `writeWithoutTransaction` 均由 GRDB protocol 支持。
- P2：所有 repository 类型都需要一起抽象，否则 pool 只停留在 AppDatabase 表层。已将生产 Data 类型纳入同一批次。
- P2：并发测试不能依赖时间偶然性。使用固定数量的 reader task、短事务和 WAL file fixture，验证 reader workload 与 writer atomicity，不把 wall-clock overlap 当作断言。

## 验证命令

```bash
swift test --package-path Packages/LangoTraceData --disable-sandbox --filter DatabasePoolConcurrencyTests
swift test --package-path Packages/LangoTraceData --disable-sandbox
xcodebuild -scheme LangoTrace-macOS -destination 'platform=macOS,arch=arm64' build
scripts/check-docs.sh
git diff --check
```

## 剩余风险

- in-memory tests 仍使用 `DatabaseQueue`，不能证明生产 persistent pool 在所有平台的连接回收行为。
- `DatabasePool` 仍是单个本地文件的 writer + bounded reader pool。GRDB 对 pool readonly connection 使用独立的默认十秒 busy timeout，当前测试明确检查 writer 的五秒应用策略，不把 reader timeout 误当作 writer 配置。该池不会解决跨进程同步或文件系统损坏恢复。
- GitHub Actions 三端 build 仍需 runner 可用后补充。

## 完成记录

- 实现提交：`6f00dd4`。
- `swift test --package-path Packages/LangoTraceData --disable-sandbox --filter DatabasePoolConcurrencyTests`：4 tests passed。
- `swift test --package-path Packages/LangoTraceData --disable-sandbox`：302 tests / 34 suites passed。
- `swift build --package-path Packages/LangoTraceData --disable-sandbox`：Build complete。
- `scripts/check-docs.sh`、macOS build 和跨平台 CI 留给父任务在共享 worktree 收口时统一验证，避免重复占用本机资源。
