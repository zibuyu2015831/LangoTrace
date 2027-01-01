# 启动环境装配的主线程边界备忘录

状态：Implemented
创建日期：2026-12-30

## 适用范围

适用于 `LangoTraceApp` 的 App 初始化、`AppEnvironment.bootstrap()`、`SharedAppDatabaseFactory` 和 SQLite / GRDB migration 打开路径。

## 已确认事实

`LangoTraceApp` 现在先创建 `AppBootstrapState`。production 首次数据库打开由 utility detached task 执行 `AppDatabase.persistent(at:)`，包括目录创建、`DatabasePool` 打开、PRAGMA 和 AppDatabase 注册的迁移。MainActor 收到已打开的 `AppDatabase` 后再组装 `AppEnvironment`。

语言空间恢复的查询继续通过 `AppSessionState.restoreLanguageSpaceAsync()` 移到 detached utility task。`AppBootstrapState` 负责 loading / ready / failed / retry / cancellation generation，WindowGroup 和 Settings 共享同一 environment / session。数据库 opener task 会被显式保存和取消，新的 retry 先等待上一轮 bootstrap task 结束，再开始下一次 SQLite open / migration；重复 retry 通过 request ID 合并，旧任务不会清理新任务的引用。preopened database graph 继续接收原始 database URL，settings usage projection 不会回退到默认路径。

## 剩余设计问题

1. 完整 action graph 的 MainActor 组装仍可能影响 ready 后的首帧，需要后续 Instruments 观测并按依赖分段。
2. Keychain、媒体目录、AI request preview cache 和 settings status 的 warm-up 仍未建立统一启动阶段指标。
3. 需要在真实设备上记录冷启动、migration 和失败重试的首帧 / 总耗时。

## 已实施边界

本轮没有只包装单个 `database()` 调用。`AppBootstrapState` 先完成数据库 readiness，再在 MainActor 组装 graph，并以 generation guard、取消、失败和 retry 保护三端 placeholder。取消无法中断的底层打开操作时，UI 可以立即回到 idle，但新的 retry 会等待旧操作结束，避免并发打开同一 SQLite。

## 关联事实源

- `LangoTraceApp/LangoTraceApp.swift`
- `LangoTraceApp/AppEnvironment.swift`
- `LangoTraceApp/SharedAppDatabaseFactory.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/AppDatabase.swift`
- `docs/plans/done/2026-12-30-refactor-launch-restore-off-main-actor.md`
- `docs/plans/done/2026-12-30-refactor-async-app-bootstrap.md`
- `docs/plans/done/2026-12-30-bug-bootstrap-cancellation-serialization.md`
