# 任务方案：启动语言空间恢复移出主 actor

状态：Done
自审核状态：Reviewed
类型：refactor
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

用户已授权当前分支进行深入架构与性能评估、重构、分批提交、远程推送和对抗式验证。本方案针对启动阶段已确认的同步数据库读取，授权在不改变启动路由和数据语义的前提下优化。

## 需求与现状

`LangoTraceApp.rootContent` 的 `.task` 当前直接调用 `AppSessionState.restoreLanguageSpace()`。该方法在 `@MainActor` 上同步创建 repository，并执行 `currentLanguageSpace()` 与 `listActiveLanguageSpaces()`。在 GRDB 实现中，当前空间读取还可能修复当前标记，因此这些工作会阻塞主 actor，影响首屏交互和恢复失败页面的响应。

## 目标

1. 生产启动和恢复重试使用异步恢复路径。
2. repository 读取在 detached utility task 中执行，结果回到 MainActor 应用。
3. 通过 generation 丢弃过期恢复结果，保持重试和取消后的状态一致。
4. 保留同步 `restoreLanguageSpace()` 供现有同步编辑流程和测试使用，不改变创建、切换、删除语义。

## 非目标

- 不在本轮重构完整 `AppEnvironment.bootstrap()`。首次数据库打开和 migration 仍然是已记录的后续主线程风险。
- 不改变语言空间 schema、路由、恢复失败展示或数据一致性规则。
- 不把 repository 或 Keychain 内容写入 detached task 的非 Sendable 闭包边界。

## 证据与决策依据

- `LangoTraceApp.init()` 同步调用 `AppEnvironment.bootstrap()`，首次 database open / migration 发生在 App 初始化路径。
- `.task` 目前同步调用 `restoreLanguageSpace()`。
- `LanguageSpaceRepository` 是 `Sendable`，GRDB repository 已声明 `@unchecked Sendable`，适合在显式 detached utility task 中执行只读恢复查询。

## 实施方案

1. 增加异步恢复方法，设置 restoring 状态后捕获 repository factory。
2. 在 detached utility task 中创建 repository 并读取 current / active spaces，返回不可变 snapshot。
3. 回到 MainActor 后校验 generation 和取消状态，再更新 published 状态与 repository cache。
4. 生产 root task 和恢复失败重试改用异步方法。
5. 增加 AppTests，验证异步恢复结果、失败状态、重复恢复保护和过期结果丢弃。

## 严格方案自审核记录

审核日期：2026-12-30
审核方式：主会话自审核，结合 App 初始化调用图、repository Sendable 契约和现有 AppSessionStateTests
审核轮次：双轮

第一轮发现与修订：

- P1：直接删除同步 API 会影响现有创建 / 选择 / 删除动作和测试。修订为新增异步恢复 API，保留同步 API。
- P1：重试期间旧查询可能覆盖新状态。修订为每次异步恢复分配 generation，提交结果前核对 generation。
- P1：只读查询不能在 MainActor 上完成。修订为显式 detached utility task，MainActor 仅负责状态提交。
- P2：完整 bootstrap 仍然同步打开数据库。列入非目标和 architecture note，避免把局部优化写成启动性能完全解决。

第二轮落地检查：

- TDD 先添加异步恢复测试，再实现方法和生产调用点。
- 无 schema、网络、Keychain、Provider 或敏感数据外发变化。
- 本地验证为 AppTests / 相关 package 测试和静态检查，跨端构建交由远程 CI。

仍需用户确认的问题：无。用户综合优化授权覆盖本方案。
是否允许进入实现：是。

## TDD / 测试落点

- `LangoTraceAppTests/AppSessionStateTests.swift`
- 先失败用例覆盖异步恢复成功、失败和过期结果。

## 验证命令

```bash
xcodebuild test -project LangoTrace.xcodeproj -scheme LangoTrace -destination 'platform=macOS'
swiftformat --lint . --exclude .build,build,DerivedData,LangoTrace.xcodeproj --cache ignore
swiftlint --no-cache
scripts/check-docs.sh
git diff --check
```

完整三端构建和 AppTests 由 GitHub Actions `CI` 执行。

## 文档影响检查

完成后更新 `docs/architecture/002-system-map.md`、`docs/review/INDEX.md`、专项 review round 和 CI history。同步记录完整 `AppEnvironment.bootstrap()` 仍在主线程打开数据库的后续风险。

## 完成标准

- 生产 root task 和恢复重试不再直接调用同步恢复查询。
- 过期异步结果不会覆盖后续恢复状态。
- AppTests 和远程 CI 全绿。
- 文档明确局部优化边界与剩余 bootstrap 风险。

## 剩余风险

- 首次 `AppEnvironment.bootstrap()` 仍同步执行数据库 open / migration，完整异步 bootstrap 需要独立设计和更大范围的 placeholder state 改造。
- detached task 仍可能在取消后完成底层数据库读取，generation 只保证结果不会提交到 UI。

## 完成记录

- 代码提交：`702ec6d`。
- `AppSessionStateTests` 12 tests 全绿，覆盖 detached off-main restore、失败、取消和同步 API 回归。
- 生产 root task 与恢复重试已使用 `restoreLanguageSpaceAsync()`，同步编辑 API 保持兼容。
- 首次 `AppEnvironment.bootstrap()` 的数据库 open / migration 仍在 App 初始化主线程，已写入 `docs/architecture/notes/2026-12-30-launch-bootstrap-main-actor-notes.md`，作为独立后续设计入口。
- 远程完整 CI 已通过 GitHub Actions workflow dispatch run `52672628936`，结果已追加到 `docs/development/003-ci-run-history.md`。
