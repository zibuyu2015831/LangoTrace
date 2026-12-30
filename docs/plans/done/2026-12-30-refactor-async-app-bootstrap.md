# 任务方案：异步 AppEnvironment 启动与数据库打开

状态：Verified
自审核状态：Reviewed
类型：refactor
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

用户已授权当前分支进行架构与性能评估、重构、分批提交、远程推送和对抗式验证。本方案处理 App 初始化同步打开 SQLite / migration 阻塞首帧的问题。

## 现状与证据

`LangoTraceApp.init()` 同步调用 `AppEnvironment.bootstrap()`。首次 `SharedAppDatabaseFactory.database()` 会在主线程创建目录、打开 `DatabasePool`、执行 PRAGMA 和当前 v35 migration，同时构造完整 action graph。已有 `AppSessionState.restoreLanguageSpaceAsync()` 只移出了语言空间读取，不能消除首次数据库打开和 migration 阻塞。

架构备忘录 `docs/architecture/notes/2026-12-30-launch-bootstrap-main-actor-notes.md` 已明确不应只把单次 `database()` 包入 detached task，必须同时定义 environment readiness、失败、取消和重试。

## 目标

1. App 首帧先进入轻量 loading gate，数据库打开和 migration 在 utility detached task 中执行。
2. 数据库打开完成后，回到 MainActor 构造完整 `AppEnvironment`，所有 repository / action 复用同一个已打开 `AppDatabase`。
3. `AppBootstrapState` 统一管理 loading、ready、failed、retry、cancel 和 generation stale guard。
4. main window 和 macOS Settings 只在同一 environment/session ready 后读取依赖，避免半初始化 graph。
5. 保留同步 `AppEnvironment.bootstrap(databaseURL:)` 作为测试和兼容入口，不改变既有测试语义。

## 非目标

- 不在本轮把整个 `AppEnvironment` 标成 Sendable，也不跨 actor 传递完整 action graph。
- 不改变数据库 schema、migration 内容、Provider 隐私边界和 session 数据语义。
- 不实现启动耗时 Instruments 埋点或真实设备首帧曲线，只建立可测的后台打开边界。

## 方案自审核记录

审核日期：2026-12-30
审核方式：`bootstrap_async_audit`、`bootstrap_async_design` 只读审查和 App 调用图核验

第一轮发现：

- P1：直接在 detached task 中构造完整 `AppEnvironment` 会把大量非 Sendable repository、closure 和 action graph 跨 actor 传递，违反当前模块边界。
- P1：只异步打开数据库但仍让 main window 先创建空 `AppSessionState`，可能在 environment 未 ready 时误判 onboarding 或读取错误 repository。
- P2：数据库打开失败若没有统一 retry / generation，旧任务可能在重试后覆盖新状态。

修订：只把 `AppDatabase` 作为 `@unchecked Sendable` 的单个跨 actor 值从 detached open 返回，MainActor 再用 preopened database 构造 graph。`AppBootstrapState` 在 ready 时同时发布 environment 和 session，main / settings 共享同一对象。失败只保留安全状态，不展示 SQLite path 或原始错误。

允许进入实现：是。

## TDD / 测试落点

先新增 `LangoTraceAppTests/AppBootstrapStateTests.swift` 失败测试：

- loading 初始状态和成功后同时拥有 environment / session。
- open 失败进入 failed，retry 会清理旧状态并重新尝试。
- 旧 generation 的 completion 不能覆盖新 retry。
- cancel 不发布半初始化 environment。

`AppEnvironmentBootstrapTests` 新增 async preopened database 测试，确认 schema head 和 production bridge 仍可用。

## 实施步骤

1. 为 `SharedAppDatabaseFactory` 增加 preopened `AppDatabase` 注入，保证 graph 复用同一 pool。
2. 将 `AppEnvironment.bootstrap` 的 graph body 抽成 factory 参数版本，并保留 URL wrapper。
3. 新增 `AppBootstrapState`，detached 只做 database open，MainActor 完成 graph / session 原子发布。
4. 重构 `LangoTraceApp` 使用 bootstrap gate，loading / failed 不创建半初始化 root 内容，main / settings 复用 ready state。
5. 先跑 App bootstrap 聚焦测试，再跑 AppTests 和固定 SwiftFormat / SwiftLint / docs 检查。
6. 远程 CI 验证三端构建和 macOS AppTests，更新 architecture note、system map、spec、review round 和 CI history。

## 文档影响

完成后更新 `docs/architecture/notes/2026-12-30-launch-bootstrap-main-actor-notes.md`、`docs/architecture/002-system-map.md`、`docs/spec/004-swiftui-architecture.md`、`docs/review/INDEX.md`、专项 review round 和 `docs/development/003-ci-run-history.md`。

## 剩余风险

- graph assembly 仍在 MainActor，数据库打开和 migration 的主阻塞会移出，但 action graph 构造耗时需要后续 Instruments 评估。
- `AppEnvironment.bootstrap(databaseURL:)` 兼容入口仍是同步 API，未来测试可逐步迁移到 async 入口。
- 真实设备冷启动、磁盘损坏和 migration 失败的人机文案仍需人工验证。

## 实施记录

- TDD red：新增 `AppBootstrapStateTests` 后，旧代码无法找到 bootstrap state，确认测试先行。
- 代码提交：`1ab0117 perf(app): move database bootstrap off main actor`。
- 聚焦测试：`xcodebuild -project LangoTrace.xcodeproj -scheme LangoTrace-macOS -destination 'platform=macOS' -only-testing:LangoTraceAppTests/AppBootstrapStateTests test CODE_SIGNING_ALLOWED=NO`，3 tests 通过。
- AppTests 全量：35 tests 通过。
- 固定 SwiftFormat 0.64.8 lint、`git diff --check` 和 `scripts/check-docs.sh` 通过。
- GitHub Actions `52690331280` 全绿，覆盖全部 Package 测试、XcodeGen、iPhone / iPad / macOS 构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace。
- GitHub Actions `52688049827` 在 macOS runner 排队约 15 分钟后未执行步骤即取消，记录为平台容量事件，不作为代码结论。
