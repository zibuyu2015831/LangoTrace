# 任务方案：启动取消与重试的数据库打开串行化

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

用户已授权当前分支进行架构与性能评估、重构、分批提交、远程推送和对抗式验证。本方案修复最终对抗审查发现的启动取消竞态。

## 需求或 bug 描述

`AppBootstrapState.cancel()` 只取消外层 task。数据库打开和 migration 在独立 detached task 中运行，旧 detached task 可能继续执行。用户取消后立即重试时，新的启动可能与旧数据库打开并发运行。

## 复现方式

注入一个忽略取消、等待外部 gate 的 `openDatabase`。启动后调用 `cancel()`，立即调用 `retry()`。旧实现会允许两个 opener 同时进入 gate，且 `cancel()` 无法等待旧 detached task 退出。

## 预期行为

取消会使旧 generation 失效。旧数据库打开即使不能立刻响应取消，也必须在新的 retry 开始前完成。旧结果不能发布 environment 或 session，且同一时间最多只有一个数据库 opener。

## 现状与根因

`AppBootstrapState.start()` 通过 `Task.detached(...).value` 等待数据库打开，但没有保留 detached task 的独立生命周期。外层 task 的取消不会自动取消 detached task，`cancel()` 还会丢弃外层 task 引用，因此 retry 没有串行等待点。

置信度：95%

置信度依据：`AppBootstrapState` 当前实现、最终对抗审查结果和可注入 `openDatabase` 的测试 seam。

备选原因：完整 graph 的 MainActor 组装仍可能影响 ready 首帧，但它不能解释取消后 opener 并发，因此不属于本 bug 的根因。

## 目标与范围

1. 保留并等待上一轮 bootstrap task，确保取消后 retry 不与旧数据库 opener 并发。
2. 让数据库 opener task 接收取消请求，并继续用 generation guard 丢弃过期结果。
3. 保留自定义 `databaseURL` 到 preopened graph，使设置页磁盘占用读取使用正确路径。
4. 增加取消期间 retry 的并发回归测试。

## 非目标

- 不把完整 `AppEnvironment` 标记为 `Sendable`。
- 不改变 SQLite schema、migration、数据删除语义或 Provider 隐私边界。
- 不把不可取消的底层文件系统操作伪装成可中断。此类操作必须先结束，新的 retry 才能开始。

## 来源与约束映射

- `2026-12-30-async-app-bootstrap` review round 的剩余风险：取消与重试的启动生命周期需要继续硬化。
- `docs/spec/004-swiftui-architecture.md`：production database open / migration 在 utility detached task，完整 graph 不跨 actor。
- `docs/architecture/notes/2026-12-30-launch-bootstrap-main-actor-notes.md`：启动失败、取消、重试和 generation guard 必须有明确边界。

## 严格方案自审核记录

审核日期：2026-12-30
审核方式：`final_adversarial_audit` 只读对抗审查与主会话代码核验
审核轮次：第一轮、第二轮

发现摘要：

- P1：取消只作用于外层 task，detached opener 可能继续运行，retry 可能并发打开 SQLite。
- P2：preopened graph 丢失自定义 database URL，设置页 usage projection 可能读取默认数据库路径。

写回修改：保留上一轮 bootstrap task 并在新启动前等待其结束，cancel 只使 generation 失效并请求取消，preopened bootstrap 接受 database URL；新增 opener gate 并发回归测试。

仍需用户确认的问题：无。当前用户授权覆盖架构性能修复和测试。

是否允许进入实现：是。

## TDD / 测试落点

先在 `LangoTraceAppTests/AppBootstrapStateTests.swift` 新增 `testCancelThenRetrySerializesDatabaseOpeners`。测试用 actor gate 让第一个 opener 忽略取消直到释放，取消后立即 retry，断言最终 ready 且 opener 最大并发数为 1。旧实现应先失败，因为 retry 会进入第二个 opener。

聚焦验证：

```sh
xcodegen generate
xcodebuild -project LangoTrace.xcodeproj -scheme LangoTrace-macOS -destination 'platform=macOS' -only-testing:LangoTraceAppTests/AppBootstrapStateTests test CODE_SIGNING_ALLOWED=NO
```

完整验证：远程 GitHub Actions `Build & Test`。本机不运行全量三端构建。

## 实施方案

1. 调整 `AppBootstrapState.start()`，保留上一轮 task，取消并等待其完成后再创建新 generation。
2. 保留 detached opener 的 task 生命周期，`cancel()` 请求取消但不丢弃未完成 task。
3. 让 `AppEnvironment.bootstrap(preopenedDatabase:databaseURL:)` 保留 settings usage 的数据库路径。
4. 运行先失败测试、聚焦测试、AppTests 和静态检查。
5. 更新 active plan、架构备忘录、system map、review index 与专项 round，提交并推送。

## 实施记录

- TDD red：加入 `testCancelThenRetrySerializesDatabaseOpeners` 后，旧实现出现两个 opener 同时进入 gate，`startedBeforeRelease` 和 `maximumActiveCount` 均为 2。
- 代码提交：`b1edc28 fix(app): serialize canceled bootstrap retries`，SwiftFormat 修复：`c2b5a5c fix(app): satisfy bootstrap SwiftFormat lint [ci]`。
- 聚焦测试：`xcodebuild -project LangoTrace.xcodeproj -scheme LangoTrace-macOS -destination 'platform=macOS' -only-testing:LangoTraceAppTests/AppBootstrapStateTests -only-testing:LangoTraceAppTests/AppEnvironmentBootstrapTests test CODE_SIGNING_ALLOWED=NO`，11 tests 通过。
- 本地静态检查：`scripts/check-docs.sh` 和 `git diff --check` 通过。
- 远程 Build & Test：`52694246044`、`52696349315` 均因 macOS runner 排队约 15 分钟未执行步骤而取消，`52698521776` 暴露两处 SwiftFormat `redundantSelf`，由 `c2b5a5c` 修复。`52701556323` 对 `c2b5a5c` 全绿，覆盖全部 Package 测试、XcodeGen、iPhone / iPad / macOS 构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace。

## 文档影响检查

已检查并更新 `docs/architecture/notes/2026-12-30-launch-bootstrap-main-actor-notes.md`、`docs/architecture/002-system-map.md`、`docs/spec/004-swiftui-architecture.md`、`docs/review/INDEX.md`、`docs/development/003-ci-run-history.md` 和新增专项 review round。

## 完成标准

- 取消后 retry 的 opener 最大并发数为 1。
- 旧 generation 不能发布 ready graph。
- 自定义 database URL 传递到 settings usage service。
- 聚焦测试、AppTests、SwiftFormat、docs check 和远程 CI 通过。

## 剩余风险

- 如果底层 SQLite 打开或 migration 本身不可取消，cancel API 只能使 UI 状态立即回到 idle，新的 retry 会等待旧操作结束。
- graph assembly 仍在 MainActor，需要后续 Instruments 评估 ready 首帧。
