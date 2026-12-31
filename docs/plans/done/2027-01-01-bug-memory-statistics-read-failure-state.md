# Memory 统计读取失败状态

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

用户已授权持续开发、直接修复缺陷并通过独立 PR 推进。本方案沿用该授权。

## 需求或 bug 描述

Phone Memory 页面使用 `try?` 读取 `MemoryReviewActions.statistics`，数据库失败时将统计回退为 `.zero`，用户会看到伪造的零统计。

## 现状描述

`MemoryReviewActions.statistics` 已经是 `async throws`，App 装配也保留了 repository 错误。只有 `MemoryView.reloadDeposited()` 在消费时吞掉错误并写入零值。

## 目标、范围和不做什么

目标是保留统计读取错误并复用 Memory 页面已有错误面板。

本轮范围：

- 在 `MemoryView` 中捕获 statistics 读取失败。
- 读取失败时清空统计值并显示错误面板。
- 增加 action 层错误传播测试。

不做：

- 不改变统计查询、复习调度或数据库 schema。
- 不新增独立重试按钮。

## 证据与决策依据

- `MemoryReviewActions.statistics` 的 contract 已是 `async throws`。
- `MemoryView.reloadDeposited()` 当前使用 `try? ... ?? .zero`。
- 既有 `MemoryDepositFailure` 可表达本地记忆读取失败，页面已有对应错误面板。

## 约束映射与验证路径

- `docs/README.md` §1.4：行为变更先测试后实现。
- `docs/spec/009-testing-and-verification.md`：本地聚焦 UI Package 测试，完整 Build & Test 交给 CI。
- `docs/architecture/002-system-map.md`：本地数据读取失败应进入 unavailable / failure 状态，不伪装为空业务数据。

## 涉及的代码文件路径

- `Packages/LangoTraceUI/Sources/LangoTraceUI/PhoneMainSections.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/MemoryDepositActionsTests.swift`

## 严格方案自审核记录

审核日期：2027-01-01
审核方式：主会话自审核，基于前序错误传播审查结果
审核轮次：双轮
未使用隔离审查的原因：本轮只消费已有 throwing action 和错误面板，改动集中在一个页面状态方法与一个 action 测试文件。

第一轮发现：

- P1：统计失败不能清空并继续显示旧值。实现时先清空统计，再执行读取。
- P2：统计失败不能覆盖同一轮已发生的 deposit 列表错误。实现时只在无既有错误时写入统计错误。

第二轮发现：

- P1：先写 `statisticsFailurePropagates` 失败测试，再改生产代码。
- P2：现有错误面板已覆盖本地记忆读取失败，不新增本地化 key。

写回修改：明确状态清空顺序和错误优先级，复用既有 UI。
仍需用户确认的问题：无。
是否允许进入实现：是。

## TDD / 测试落点

- Package：`Packages/LangoTraceUI`
- 文件：`Tests/LangoTraceUITests/MemoryDepositActionsTests.swift`
- 先失败用例：`statisticsFailurePropagates`
- 聚焦验证：`swift test --package-path Packages/LangoTraceUI --filter MemoryDepositActionsTests`
- 完整验证：PR GitHub Actions `Build & Test`

## 实施方案

1. 先为 `MemoryReviewActions.statistics` 增加 throwing 传播测试。
2. 在 `MemoryView.reloadDeposited()` 中捕获 statistics 失败，清空统计并保留错误状态。
3. 运行聚焦测试和文档检查，创建独立 PR。

## 实施记录

- 增加 `statisticsFailurePropagates`，验证 `MemoryReviewActions.statistics` 保留本地读取错误。
- `MemoryView.reloadDeposited()` 捕获统计读取错误，清空统计并复用已有 Memory 失败面板。
- 列表、候选 ID 和统计错误按先发生的错误保留，避免后续读取覆盖更早的诊断状态。
- 聚焦测试：`swift test --package-path Packages/LangoTraceUI --filter MemoryDepositActionsTests`，5/5 通过。
- 文档检查：`scripts/check-docs.sh`，通过。
- 差异检查：`git diff --check`，通过。

## 文档影响检查

只修正既有错误状态，不改变产品或架构决策。完成后运行 `scripts/check-docs.sh`，CI 通过后归档方案。

## 完成标准

- 统计读取错误不再显示零统计。
- 聚焦测试、Docs & Sanity 和 Build & Test 通过。

## 最终验证

- GitHub Actions Build & Test：通过。
- Docs & Sanity：通过。
- 初次 CI 失败原因为 SwiftFormat 空行规则，已修正并通过重跑。

## 剩余风险

- 复习会话加载和保存错误已有独立失败状态，本轮不改。
- 页面没有显式重试按钮，重新进入或空间切换会重新加载。
