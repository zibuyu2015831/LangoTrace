# 任务方案：Language Companion 加载结果 stale guard

状态：Done
自审核状态：Reviewed
类型：refactor
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

用户已明确授权当前分支进行架构与性能综合优化、重构、分批提交、远程推送和对抗式验证。本方案属于该授权范围，处理 Companion 页面重复加载时旧异步结果覆盖新状态的问题。

## 需求与 bug 描述

Language Companion 的 `CompanionChatStore.load()` 可能由页面 `.task`、清空操作和删除操作重复调用。当前每次调用都会执行异步 `loadThread`，随后再异步读取 `depositedCandidateIDs`。实现没有加载代际或取消保护，较早请求在较晚请求之后返回时，会把旧 thread、旧消息、旧 profile 开关和旧存入状态写回页面。

### 复现方式

1. 打开同一个 Companion 页面，启动一次 `load()`。
2. 在第一次 `loadThread` 尚未返回时触发 `clear()` 或 `deleteFrom(id:)`，后者会再次调用 `load()`。
3. 让后发的加载先完成，再让先发的加载完成。
4. 当前实现会接受两次结果，最终 UI 状态取决于返回顺序，可能显示已清除前的旧消息。

### 预期行为

只有最近一次 `load()` 的结果可以更新 `CompanionChatStore`。被后续加载取代的旧请求可以完成底层读取，但不得改变 phase、thread、messages、profile、consent、deposited IDs 或 failure 状态。

### 实际行为

每次 `load()` 都直接写入状态。没有 generation、任务取消或 stale-result guard。

### 根因分析

`CompanionChatStore` 是 `@MainActor`，但 `loadThread` 和 `depositedCandidateIDs` 是异步 action。`load()` 没有保存请求 token，也没有在两个 await 返回后核对调用是否仍是最新加载，因此状态写回缺少 source-of-truth 保护。

置信度：95%

置信度依据：当前生产实现 `CompanionChatStore.load()` 的两处异步边界均没有 token / cancellation 检查，`deleteFrom` 和 `clear` 都会在写操作后再次调用 `load()`，`CompanionChatView` 的 `.task` 也会调用一次初始加载。

备选原因：底层 repository 是否返回旧数据取决于数据库完成顺序，但即使 repository 每次都正确读取，UI 仍会按返回顺序接受过期结果。该方案只修复 UI 状态竞态，不改变 repository 数据语义。

## 现状

- `CompanionChatStore.load()` 先设置 `.loading`，等待 `actions.loadThread`，写入 thread 和消息，再等待 `actions.depositedCandidateIDs` 并最终设置 `.ready`。
- `deleteFrom(id:)` 和 `clear()` 写入后直接 `await load()`。
- `CompanionChatView` 的 `.task` 在重连环境 action 后执行 `await store.load()`。
- `send()`、候选提取和批量 deposit 都有自己的 in-flight 布尔状态。加载是唯一没有 stale-result 保护的主要异步状态路径。

## 目标、范围和非目标

### 目标

1. 为 Companion 加载引入单调递增的 generation token。
2. 在 `loadThread` 和 `depositedCandidateIDs` 两个 await 返回后都验证 token。
3. 旧加载结果不得更新任何可见状态。
4. 保持现有首次加载、清空、删除、不可用和 consent 行为。
5. 用确定性的异步测试锁定返回顺序竞态。

### 非目标

- 不改变 Companion repository、数据库 schema、删除语义或消息排序。
- 不改变发送、候选提取、Memory 注入或 Topic sourcing 的产品行为。
- 不实现完整 AppEnvironment 异步 bootstrap。审计发现 App 初始化仍同步执行数据库打开与 v1-v34 migration，该问题需要独立的启动架构方案。
- 不把底层 action 强制改成可取消协议，本轮只保护 UI 状态提交边界。

## 证据与决策依据

- `Packages/LangoTraceUI/Sources/LangoTraceUI/CompanionChatStore.swift`：`load()` 无 generation，且含两个异步写回边界。
- `Packages/LangoTraceUI/Sources/LangoTraceUI/CompanionChatView.swift`：`.task` 触发初次加载。
- 同一 store 的 `deleteFrom` / `clear`：写操作后再次加载。
- `CompanionChatActions` 的 action closure 均为 `Sendable` async seam，可在测试中用 continuation 构造确定性返回顺序。
- `LangoTraceApp/AppEnvironment.swift`、`SharedAppDatabaseFactory.swift`、`Packages/LangoTraceData/Sources/LangoTraceData/AppDatabase.swift`：启动数据库和 migration 仍是同步主线程路径，本轮记录为后续独立架构风险，不混入 Companion 修复。

## 来源 finding 与 work item

- `ui-async-audit-2026-12-30 -> P1 companion-load-stale-result -> Companion generation guard + regression test`。
- 本任务不是 reading pagination work item，不修改阅读库分页、筛选或 repository 文件。

## 约束映射与验证路径

- `docs/README.md` §1.4：行为变化先写失败单元测试，再改生产代码。
- `docs/spec/004-swiftui-architecture.md`：异步状态由 store / presentation model 管理，View 不直接承载 repository 读取。
- `docs/spec/009-testing-and-verification.md`：UI 状态机与 source-boundary 优先通过可自动化测试验证。
- `docs/review/README.md`：异步状态、启动闭环和架构变化完成后进行文档影响判断。

## 涉及代码文件

- `Packages/LangoTraceUI/Sources/LangoTraceUI/CompanionChatStore.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/Companion/CompanionChatStoreTests.swift`

## 参考代码与文档

- `Packages/LangoTraceUI/Sources/LangoTraceUI/CompanionChatActions.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/CompanionChatView.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingDocumentStore.swift`
- `docs/spec/004-swiftui-architecture.md`
- `docs/spec/009-testing-and-verification.md`
- `docs/review/README.md`

## 实施方案

1. 先在 `CompanionChatStoreTests.swift` 增加两个并发加载测试，使用 actor / continuation 控制第一、第二次 `loadThread` 的完成顺序。首个失败断言要求旧结果不能覆盖第二次结果。
2. 在 `CompanionChatStore` 增加主 actor 内部 generation 计数。每次 `load()` 开始时递增并捕获 token。
3. 在 `loadThread` 返回后核对 token。若已过期，立即丢弃结果，不写入 thread 或消息。
4. 在 `depositedCandidateIDs` 返回后再次核对 token。若已过期，不写入 deposited IDs、failure 或 `.ready`。
5. 保持旧请求可以自然完成，不引入 detached task，也不把 action closure 改成新的取消契约。
6. 运行聚焦 UI 测试、UI package 全量测试、format/lint 和 diff 检查。
7. 新增 review round，记录 stale guard 证据、验证结果和未纳入的 AppEnvironment bootstrap 风险，随后将方案归档。

## 严格方案自审核记录

审核日期：2026-12-30
审核方式：主会话自审核，结合 Companion store、View、Actions 和现有 UI 测试核对
审核轮次：双轮
未使用隔离审查的原因：当前已有 UI 异步审计子代理正在并行检查更大范围，当前 work item 只涉及一个独立 store 和其测试，主会话已核对完整调用链并采用最小可回归方案。

发现摘要：

- P1：旧 `loadThread` 结果可以覆盖清空 / 删除触发的新加载，属于用户可见 stale state。必须增加 generation guard。
- P1：仅在第一个 await 后检查 token 不够，`depositedCandidateIDs` 也可能覆盖新加载状态。方案改为两个 await 边界都检查。
- P2：取消底层 action 不是本轮必需，过度扩大 closure contract。保留自然完成并丢弃结果，避免引入不可控取消语义。
- P2：AppEnvironment.bootstrap 同步打开数据库并执行 migration 是独立高影响风险。若混入本轮会扩大启动图改造范围，改列为非目标和后续入口。

写回修改：

- 明确两个 await 边界的 stale guard。
- 明确不修改 action cancellation contract。
- 明确 AppEnvironment bootstrap 只记录证据，不在本轮实现。
- 补充确定性返回顺序测试和验证命令。

仍需用户确认的问题：无。用户已授权当前分支性能和架构优化，且本方案不改变产品契约。
是否允许进入实现：允许。

## TDD / 测试落点

- Package：`Packages/LangoTraceUI`
- 测试文件：`Tests/LangoTraceUITests/Companion/CompanionChatStoreTests.swift`
- 首个失败用例：`staleLoadResultCannotOverwriteLatestLoad`
- 先失败原因：当前 store 没有 generation，第一请求的旧 thread 在第二请求完成后仍会写入。
- 第二个回归用例：`staleDepositedIDsCannotOverwriteLatestLoad`
- 聚焦验证：
  - `swift test --package-path Packages/LangoTraceUI --disable-sandbox --filter CompanionChatStoreTests`
- 完整验证：
  - `swift test --package-path Packages/LangoTraceUI --disable-sandbox`
  - `swift test --package-path Packages/LangoTraceData --disable-sandbox`
  - `scripts/check-docs.sh`
  - `git diff --check`

## 文档影响检查

- 需要新增 `docs/review/rounds/2026-12-30-companion-load-stale-guard/README.md`，记录本轮 P1 修复和测试证据。
- 需要更新 `docs/review/INDEX.md`，登记 focused review round。
- 需要更新 `docs/architecture/002-system-map.md` 的 Companion UI 状态流，注明重复加载只接受最新 generation。
- 不需要更新产品主参考、ADR、数据库 spec 或 workflow，本轮不改产品边界、数据模型或 Provider 契约。

## 复查方法

- 运行两个并发返回顺序测试，确认旧 thread 和旧 deposited IDs 均不能覆盖最新加载。
- 检查 `CompanionChatStore.load()` 在每个 await 返回后都有 token guard。
- 运行 UI package 全量测试和 docs/diff 检查。
- 对照 review round、system map 和 plan 的代码快照，确认文档只声明已实现的状态保护。

## 完成标准

- 旧加载结果无法覆盖最新加载的任何可见状态。
- 聚焦和 UI package 测试通过。
- review round、system map 和 review index 已更新。
- plan-vs-shipped 对账完成并将 plan 移入 `docs/plans/done/`。

## 剩余风险

- 旧 action 底层读取仍会完成并消耗少量 IO，generation guard 只丢弃结果，不主动取消不可取消的 repository action。
- AppEnvironment.bootstrap 的同步 DB 打开与 migration 仍可能占用启动主线程，需要独立 active plan 设计异步环境装配和占位 UI。
- 测试覆盖 store 状态竞态，没有真实 SwiftUI view lifecycle 或 Instruments 时间线证据。

## 完成记录

- 代码提交：`702ec6d`。
- `CompanionChatStoreTests` 新增 stale thread 与 stale deposited IDs 两个确定性回归，UI package 全量测试通过。
- `CompanionChatStore.load()` 在两个异步边界检查 monotonic generation，旧 action 结果不会覆盖最新页面状态。
- AppEnvironment bootstrap 的同步数据库打开风险已记录到 `docs/architecture/notes/2026-12-30-launch-bootstrap-main-actor-notes.md`，未在本方案扩大为完整异步 environment 重构。
- 远程完整 CI 已通过 GitHub Actions workflow dispatch run `52672628936`，结果已追加到 `docs/development/003-ci-run-history.md`。
