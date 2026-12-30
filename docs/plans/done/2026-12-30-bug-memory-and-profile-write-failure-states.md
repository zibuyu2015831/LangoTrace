# 任务方案：记忆复习与学习者资料写入失败状态

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

用户已授权当前分支进行架构与性能综合优化、重构、分批提交、远程推送和对抗式验证。本方案处理上一轮运行期审查发现的记忆复习与 Learner Profile 写入失败被伪装成成功的问题，直接进入实现。

## 需求或 bug 描述

Memory review 和 Learner Profile 的 App actions 当前把 GRDB 错误转换为空结果或 `Void`。UI 因此会在数据库写入失败后继续推进复习卡片、清空草稿、刷新列表或显示下一状态，用户无法判断数据是否真正保存。

## 复现方式

1. 注入会抛错的 `recordReviewOutcome` 或 `markMastered` action，提交当前复习卡片。
2. 观察旧实现仍增加 `reviewedCount` 并推进到下一张卡片。
3. 注入会抛错的 Learner Profile `addFact`、`deleteFact` 或 `resetAllFacts` action。
4. 观察旧实现仍清空草稿、刷新 presentation 或显示删除后的结果。
5. 快速重复点击 mutation，观察多个异步写入没有 busy barrier。

## 预期行为

- 持久化 action 保留错误，失败时当前复习卡片和 profile 草稿保持不变。
- UI 暴露可测试的失败状态与重试入口，不能把失败呈现为成功。
- 同一 store 的 mutation 在执行期间串行化，重复点击不会重复推进或覆盖较新的状态。
- Learner Profile action context 可在空间目标语言或等级更新时刷新，避免复用旧上下文。

## 现状与根因

- `MemoryReviewActions` 和 `LearnerProfileActions` 使用不抛错的 `async -> Void` / 可选返回闭包。
- `AppEnvironment+Memory.swift`、`AppEnvironment+LearnerProfile.swift` 使用 `try?`，把数据库故障降级为空或成功。
- `MemoryReviewSessionViewModel` 和 `LearnerProfileStore` 无 mutation busy / failure state，成功后的 UI 变更紧跟 action 调用发生。
- `LearnerProfileView` 只在初始化时把 language code 和 level 写入 Store，同一 `spaceID` 的上下文变更不会重建 Store。

置信度：98%

置信度依据：运行期对抗式审查直接定位生产代码的 `try?`、`Void` action 和无 busy 状态，并且现有 UI 单元测试只覆盖成功路径。

备选原因：GRDB transaction 本身已经提供原子写入，问题不在事务边界，而在 App / UI seam 丢失了错误和操作生命周期。

## 目标与范围

1. 将 Memory review 和 Learner Profile 的持久化 action 改为 `async throws`。
2. 为两个 Store 增加明确的 failed / busy 状态，失败时保留可重试上下文。
3. 给 Learner Profile Store 增加可更新 context 的 seam，并让 view 在语言空间投影变化时同步。
4. 先写失败测试，再补最小生产实现与本地化失败文案。

## 非目标

- 本轮不处理 Companion credential / history 错误传播、搜索假空结果或长历史分页。
- 不改变 memory schema、复习调度算法或 Learner Profile snapshot 计算规则。
- 不引入全局 mutation scheduler。每个 UI Store 只保证自身操作的串行与 stale guard。

## 来源与约束映射

- `2026-12-30` 运行期对抗式审查 findings：Memory review persistence failure、Learner Profile persistence failure、profile context stale。
- `docs/spec/004-swiftui-architecture.md`：异步 UI 状态必须有明确生命周期、失败态和 stale result guard。
- `docs/spec/007-data-storage-migration-export-and-attachments.md`：主数据写入失败不能被伪装成派生成功。

## 涉及文件

- `Packages/LangoTraceUI/Sources/LangoTraceUI/MemoryReviewActions.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/MemoryReviewSessionView.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/LearnerProfileActions.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/LearnerProfileStore.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/LearnerProfileView.swift`
- `LangoTraceApp/AppEnvironment+Memory.swift`
- `LangoTraceApp/AppEnvironment+LearnerProfile.swift`
- 对应 UI tests 与 `Localizable.xcstrings`

## 实施方案

1. 先把失败 action 注入现有 tests，确认旧实现仍推进状态或清空草稿。
2. 通过 `async throws` 传播 repository error，App environment 仅在数据库不可用时抛出明确错误，不再 `try?` 吞掉写入失败。
3. 在 Memory review Store 中加入 `isMutating`、`failure` 和 pending item token。失败保留当前卡片，成功后才 advance。
4. 在 Learner Profile Store 中加入 `isMutating`、`failure`、context update 和 generation guard。成功后才清空 draft / reload。
5. 视图使用统一的本地化失败文案和 retry action，并禁用正在执行的 mutation 控件。

## 严格方案自审核记录

审核日期：2026-12-30
审核方式：对抗式运行期审查结果复核 + 生产代码边界检查。

- 将本轮范围收窄到 Memory review 与 Learner Profile，避免同时改动 Companion transport 和搜索错误模型。
- TDD 落点覆盖 load、mutation failure、重复点击和 context 更新，先验证旧代码失败。
- 失败态保留原有数据与 draft，避免错误回调清空用户输入。
- `async throws` 是兼容性变更，但调用点集中在 AppEnvironment、UI tests 和两个 UI view，能够在单包测试中完整验证。
- 远程 macOS runner 当前容量不稳定，必须在最终记录中区分本机包测试与远程未执行步骤。

是否允许进入实现：是，用户已在当前会话授权该范围。

## TDD / 测试落点

先失败测试：

- `Packages/LangoTraceUI/Tests/LangoTraceUITests/Memory/MemoryReviewSessionTests.swift`
  - `persistenceFailureKeepsCurrentCardAndExposesFailure`
  - `duplicateSubmitWhileSavingIsIgnored`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/LearnerProfile/LearnerProfileStoreTests.swift`
  - `addFailureKeepsDraftAndExposesFailure`
  - `contextUpdateReloadsWithLatestLanguageAndLevel`

聚焦命令：

```bash
swift test --package-path Packages/LangoTraceUI --filter MemoryReviewSessionTests --filter LearnerProfileStoreTests
```

完整 UI package 测试和远程 Build & Test 作为收口验证。

## 文档影响检查

需要更新：

- `docs/architecture/002-system-map.md` 中 Memory review 与 Learner Profile error boundary。
- `docs/review/INDEX.md`、`docs/review/health-ledger.md`。
- 新增 `docs/review/rounds/2026-12-30-memory-profile-failure-states/README.md`。
- `docs/development/003-ci-run-history.md`。

## 完成标准

- Memory review 和 Learner Profile repository failure 均能到达 UI failure state。
- 失败不会推进复习卡片、清空 profile draft 或伪造成功 presentation。
- 快速重复 mutation 不会产生重复推进或并发 reload。
- 语言空间上下文更新后，Learner Profile 使用最新 language code / level。
- 聚焦测试、UI package 测试、文档检查和代码审查记录完成。

## 剩余风险

- Companion credential / history error propagation 仍需独立方案。
- 本地化失败文案采用统一重试提示，真实 GRDB 错误不会直接展示给用户。
- 真实设备网络与多窗口交互仍需后续人工验证。

## 实施记录

- 2026-12-30：Memory review actions 改为 `async throws`，Store 增加 load / save failure state、pending mutation、retry 和 mutation busy barrier。失败时保留当前卡片，成功后才推进。
- 2026-12-30：Learner Profile actions 改为 `async throws`，Store 增加 load / save failure state、pending mutation、retry、load generation 和 context update。失败时保留 draft 或原 presentation，成功后才刷新。
- 2026-12-30：`LearnerProfileView` 以 space / target language / level 作为 task identity，空间上下文变化会刷新 Store；三端 memory/profile 写入路径均不再将 repository error 伪装成成功。
- 2026-12-30：聚焦测试 `swift test --package-path Packages/LangoTraceUI --filter MemoryReviewSessionTests --filter LearnerProfileStoreTests`，15 tests passed；完整 UI package 测试通过 673 tests / 103 suites；远程 CI `52743658611` 全部通过。
