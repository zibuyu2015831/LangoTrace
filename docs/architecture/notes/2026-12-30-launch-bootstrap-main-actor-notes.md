# 启动环境装配的主线程边界备忘录

状态：Accepted
创建日期：2026-12-30

## 适用范围

适用于 `LangoTraceApp` 的 App 初始化、`AppEnvironment.bootstrap()`、`SharedAppDatabaseFactory` 和 SQLite / GRDB migration 打开路径。

## 已确认事实

`LangoTraceApp.init()` 同步调用 `AppEnvironment.bootstrap()`。首次 `databaseFactory.database()` 会同步执行 `AppDatabase.persistent(at:)`，包括目录创建、`DatabasePool` 打开、PRAGMA 和 v1–v34 migration。该路径发生在 SwiftUI App 初始化的主线程边界。

语言空间恢复的查询已通过 `AppSessionState.restoreLanguageSpaceAsync()` 移到 detached utility task，但这只覆盖恢复查询，不覆盖 environment graph 的首次数据库打开和 migration。

## 后续任务必须重新决策的问题

1. 是否把 `AppEnvironment` 改成可异步装配的状态机，由首屏先展示轻量启动状态，再在后台创建完整 action graph。
2. 哪些 action 可以在 environment 尚未完成时使用 disabled seam，哪些 action 必须等数据库和媒体目录准备完成。
3. 数据库打开失败、migration 失败、取消和重试如何在三端统一呈现，避免半初始化的 action graph 被页面读取。
4. 如何把 Keychain、媒体目录、AI request preview cache 和 settings status 的 warm-up 排序到可观测的启动阶段中。
5. 需要哪些启动耗时和首帧指标，才能在 Instruments 或 CI 中确认优化收益。

## 不应在当前切片提前实现的内容

不要只把单个 `database()` 调用包进 detached task。完整方案需要定义 environment readiness、失败恢复、取消和三端 placeholder UI，避免多个独立后台任务产生不一致依赖图。

## 关联事实源

- `LangoTraceApp/LangoTraceApp.swift`
- `LangoTraceApp/AppEnvironment.swift`
- `LangoTraceApp/SharedAppDatabaseFactory.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/AppDatabase.swift`
- `docs/plans/active/2026-12-30-refactor-launch-restore-off-main-actor.md`
