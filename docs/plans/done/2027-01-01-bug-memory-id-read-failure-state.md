# 记忆 ID 读取失败状态

状态：In Progress
自审核状态：Reviewed
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

用户已授权对当前项目持续开发、直接修复缺陷并以独立 PR 推进。本方案沿用该授权。

## 需求或 bug 描述

`MemoryDepositActions` 的 `depositedCandidateIDs` 和 `depositedEntryIDs` 仍是 best-effort 异步读取。App Shell 通过 `try?` 将 GRDB 失败转换为空集合，UI 因此可能把“无法读取已沉淀状态”误显示为“没有已沉淀状态”。

## 现状描述

- `GRDBMemoryItemRepository` 已经以 `async throws` 暴露两类 ID 查询。
- UI seam 仍使用不抛错闭包。
- iPhone Memory 页面依赖候选 ID 显示“已加入”状态。
- iPhone / iPad 时间线依赖 entry ID 驱动 `settled` 筛选。

## 目标、范围和不做什么

目标是让两类 ID 读取保留错误语义，并在受影响页面显示已有记忆读取失败状态。

本轮范围：

- 将 `MemoryDepositActions.depositedCandidateIDs` 和 `depositedEntryIDs` 改为 `async throws`。
- App Shell 映射为 `MemoryDepositFailure`。
- Memory 页面和时间线页面捕获失败，清空派生集合并显示错误面板。
- 增加 UI action 传播测试。

不做：

- 不改变 GRDB schema、查询语义或存储策略。
- 不新增重试按钮，后续可复用页面 task 重新加载。
- 不处理其他仍存在的 best-effort 读取路径，例如 review statistics。

## 证据与决策依据

- `Packages/LangoTraceCore/Sources/LangoTraceCore/MemoryDeposit.swift` 的 Repository contract 已声明 `async throws`。
- `LangoTraceApp/AppEnvironment.swift` 当前对两条查询使用 `try?`。
- `docs/plans/done/2027-01-01-bug-memory-deposited-read-failure-state.md` 明确记录这两条路径应另拆切片。
- 遵循本地优先和错误可见性边界，不将数据库故障伪装为空业务结果。

## 约束映射与验证路径

- `docs/README.md` §1.4：行为变更采用 TDD，优先轻量单包测试。
- `docs/spec/009-testing-and-verification.md`：本地运行受影响 Package 的聚焦测试，完整 Build & Test 交给 CI。
- `docs/spec/007-data-storage-migration-export-and-attachments.md`：Repository 读取失败不能被 UI 当作空主数据。

## 涉及的代码文件路径

- `Packages/LangoTraceUI/Sources/LangoTraceUI/MemoryDepositActions.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/PhoneMainSections.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/PadMainView.swift`
- `LangoTraceApp/AppEnvironment.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/MemoryDepositActionsTests.swift`

## 严格方案自审核记录

审核日期：2027-01-01
审核方式：主会话自审核，结合已完成的架构、测试和 UI 审查结果
审核轮次：双轮
未使用隔离审查的原因：本轮仅扩展既有 seam 的错误类型和页面状态，范围已由前序审查明确，当前并发槽位用于 CI 与实施工作。

第一轮发现：

- P1：如果只修改闭包类型而不修改 UI，错误仍会被 catch 后显示为空集合。已纳入页面错误状态。
- P2：时间线筛选失败时必须清空旧集合，避免旧空间或旧读取结果继续驱动筛选。已纳入加载逻辑。

第二轮发现：

- P1：必须先增加 throwing action 测试再改生产代码。已纳入 TDD 落点。
- P2：本轮不新增全局重试机制，避免扩大范围。页面重新出现或空间切换会重新加载，剩余风险已记录。

写回修改：补充了错误状态、旧集合清理、测试落点和非目标。
仍需用户确认的问题：无，使用当前持续开发授权。
是否允许进入实现：是。

## TDD / 测试落点

- Package：`Packages/LangoTraceUI`
- 文件：`Tests/LangoTraceUITests/MemoryDepositActionsTests.swift`
- 先失败用例：`depositedCandidateIDsFailurePropagates`、`depositedEntryIDsFailurePropagates`
- 聚焦验证：`swift test --package-path Packages/LangoTraceUI --filter MemoryDepositActionsTests`
- 完整验证：由 PR 的 GitHub Actions `Build & Test` 执行

## 实施方案

1. 先扩展 action 测试，验证两类读取错误原样传播。
2. 修改 action seam 和 App Shell 注入闭包。
3. 在 iPhone Memory、iPhone 时间线和 iPad 时间线加载中捕获错误并展示已有错误面板。
4. 运行聚焦测试、SwiftFormat 自查和文档检查。
5. 创建独立 PR，等待 CI 并行运行期间继续审查。

## 实施记录

- 先新增两个 throwing action 失败测试，确认旧签名在红灯阶段拒绝 throwing closure。
- 将 `MemoryDepositActions` 两类 ID 查询改为 `async throws`，App Shell 映射数据库故障为 `MemoryDepositFailure`。
- iPhone Memory 页面、iPhone 时间线和 iPad 时间线在读取失败时清空派生集合并显示错误面板。
- 聚焦测试：`swift test --package-path Packages/LangoTraceUI --filter MemoryDepositActionsTests`，4/4 通过。
- 文档检查：`scripts/check-docs.sh`，通过。
- 代码格式自查：`git diff --check`，通过。当前本机未安装 `swiftformat`，完整格式检查交由 CI。

## 复查方法

- 检查所有 action 调用点已处理 `try` / `catch`。
- 搜索 `try? memoryItemRepository.depositedCandidateIDs` 和 `try? memoryItemRepository.depositedEntryIDs` 不应残留。
- 验证读取失败时集合为空且错误面板可见。

## 文档影响检查

本轮只修正既有错误传播，不改变产品或架构决策。完成后运行 `scripts/check-docs.sh`，任务方案在 CI 通过后移入 `docs/plans/done/`。

## 完成标准

- 两类 ID 查询均保留 throwing 语义。
- 受影响页面不再将读取失败显示为空业务结果。
- 聚焦测试通过，CI Build & Test 通过，文档检查通过。

## 最终验证

- GitHub Actions Build & Test：通过。
- Docs & Sanity：通过。
- 运行结果覆盖 Core、Data、AI、Speech、Sync、LearnerModel、UI、iOS、macOS 和 macOS AppTests。

## 剩余风险

- `MemoryReviewActions.statistics` 仍采用 best-effort fallback，属于独立错误状态切片。
- 页面错误面板当前没有显式重试按钮，依赖页面重新加载触发重试。
