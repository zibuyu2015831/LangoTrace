# 文档审查：DatabasePool 本地数据库并发基础设施

审查类型：专项审查
日期：2026-12-30
代码快照：6f00dd4
状态：Verified
当前事实源：`docs/plans/done/2026-12-30-refactor-database-pool-foundation.md`、`docs/architecture/002-system-map.md`
后续覆盖记录：none
可作为依据：Yes

## 1. 触发原因

性能审查确认持久化 `AppDatabase` 仍使用 `DatabaseQueue`，所有生产读请求共用单一 SQLite 连接。GRDB 已提供 WAL 下的 `DatabasePool` reader pool，当前阶段可以在不改变 schema 和业务语义的情况下消除这一基础设施瓶颈。

## 2. 发现与处理

| 编号 | 严重度 | 发现 | 处理 |
| --- | --- | --- | --- |
| DBPOOL-01 | P1 | 持久化数据库的读路径被单一 DatabaseQueue 串行化 | `AppDatabase.persistent(at:)` 改为 `DatabasePool`，保留 WAL 和现有 SQLite tuning |
| DBPOOL-02 | P1 | repository 与 projection 直接依赖具体 DatabaseQueue，无法承接 pool | 写入型 Data 类型改为 `any DatabaseWriter`，只读 projection 改为 `any DatabaseReader`，保留 `databaseQueue:` initializer 标签和内存 queue fixture |
| DBPOOL-03 | P1 | 直接替换成 DatabasePool 会破坏 SQLite `:memory:` fixture 的共享语义 | `AppDatabase.inMemory()` 继续创建 DatabaseQueue，并通过同一 writer seam 运行 migration |
| DBPOOL-04 | P2 | 并发迁移可能改变事务边界或暴露半写入状态 | 新增固定数量 reader / writer task 测试，验证持久 pool migration、并发 workload 和成对写入的原子可见性 |
| DBPOOL-05 | P2 | pool readonly connection 的 busy timeout 与 writer 配置不同，容易被测试误判 | pragma 测试改为通过 writer 检查应用的五秒 busy policy，并在计划中记录 GRDB reader 的独立默认策略 |

## 3. 验证结果

已通过：

- `swift test --package-path Packages/LangoTraceData --disable-sandbox --filter DatabasePoolConcurrencyTests`，4 tests。
- `swift test --package-path Packages/LangoTraceData --disable-sandbox`，302 tests / 34 suites。
- `swift build --package-path Packages/LangoTraceData --disable-sandbox`。
- `git diff --cached --check` 在实现提交前通过。

父任务仍需在共享 worktree 收口后运行 `scripts/check-docs.sh`、macOS build 和 CI 级别验证。

## 4. 剩余风险

- 内存数据库仍是 DatabaseQueue，这是 SQLite `:memory:` 共享语义的有意限制。
- DatabasePool 只提供单文件 writer + bounded reader pool，不解决跨进程同步、文件损坏恢复或同步引擎问题。
- GRDB readonly connection 使用独立的 busy timeout，应用当前只固定 writer 的五秒策略。
- `databaseQueue` 是保留的内部兼容命名，实际类型已经是 `any DatabaseWriter`，后续可在不影响 fixture 的批次中统一改名为 `databaseWriter`。
