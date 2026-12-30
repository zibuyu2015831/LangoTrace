# 异步 AppEnvironment 启动专项审查

- 审查类型：专项审查
- 启动时间：2026-12-30
- 完成时间：2026-12-30
- 状态：Verified
- 代码快照：`1ab0117`
- 触发原因：`LangoTraceApp.init()` 同步打开持久数据库、执行 v1–v35 migration 并构造依赖图，可能阻塞首帧，且 main window 与 macOS Settings 没有共享 readiness gate。

## 当前事实源

- `docs/plans/done/2026-12-30-refactor-async-app-bootstrap.md`
- `docs/architecture/002-system-map.md`
- `docs/architecture/notes/2026-12-30-launch-bootstrap-main-actor-notes.md`
- `docs/spec/004-swiftui-architecture.md`
- `LangoTraceApp/AppEnvironment.swift`
- `LangoTraceApp/LangoTraceApp.swift`
- `LangoTraceApp/SharedAppDatabaseFactory.swift`
- `LangoTraceAppTests/AppBootstrapStateTests.swift`

## 审查发现与处理

| ID | 级别 | 发现 | 处理 |
| --- | --- | --- | --- |
| P1-BOOTSTRAP-MAIN-BLOCK | P1 | App 初始化同步执行数据库打开和 migration | `AppBootstrapState` 在 utility detached task 中打开 database，App 首帧先显示 loading gate |
| P1-BOOTSTRAP-PARTIAL-GRAPH | P1 | environment / session 在启动中没有统一 ready 边界 | 只在已打开 pool 和完整 graph 构造后原子发布 environment 与 session，main / Settings 共享同一 state |
| P1-BOOTSTRAP-RETRY | P1 | 打开失败和重试没有统一 generation / cancellation 保护 | loading / failed / retry / cancel 状态、generation guard 和安全错误 gate，旧 completion 不能覆盖新尝试 |
| P2-BOOTSTRAP-POOL-REUSE | P2 | detached 打开后若重新调用 factory 会重复打开数据库 | `SharedAppDatabaseFactory(preopenedDatabase:)` 注入同一个 `AppDatabase`，所有 repository 复用同一个 pool |

## 验证记录

- TDD red：新增 bootstrap state 测试先于实现运行，旧代码无法找到 state。
- Bootstrap state：3 tests 通过，覆盖 success、failure 和 retry。
- AppTests 全量：35 tests 通过。
- 固定 SwiftFormat 0.64.8 lint、`git diff --check` 和 `scripts/check-docs.sh` 通过。
- GitHub Actions `52690331280` 全绿，覆盖 Package 测试、三端构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace。
- `52688049827` 约 15 分钟排队后未执行步骤即取消，按平台容量事件记录，不作为代码失败。

## 剩余风险

1. action graph 组装仍在 MainActor，ready 后的 graph 构造耗时需要 Instruments 观测。
2. 旧同步 `AppEnvironment.bootstrap(databaseURL:)` 仍保留为测试 / 兼容入口，后续可迁移调用方。
3. 真实设备冷启动、migration 失败和磁盘损坏的人机文案仍需手动验证。
