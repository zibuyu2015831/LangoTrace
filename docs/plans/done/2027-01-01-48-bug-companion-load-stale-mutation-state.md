# 修复语伴旧加载结果覆盖当前 mutation 状态

状态：Verified
自审核状态：已完成
类型：bugfix
创建日期：2027-01-01
最后更新日期：2027-01-01

## 问题

`CompanionChatStore.load()` 已经用 `loadGeneration` 防止旧线程和旧沉淀候选 ID 回写，但旧加载在读取 `depositedCandidateIDs` 期间仍会直接修改共享的 `mutationFailure`。当用户快速触发两次加载时，旧请求失败可能覆盖新请求建立的错误状态或清除新状态。

## 方案自审核

- 目标边界：只修复 `CompanionChatStore` 的异步状态提交，不改变 repository、持久化 schema 或用户可见文案。
- TDD 落点：在 `CompanionChatStoreTests` 增加旧加载失败不能覆盖最新 mutation 状态的行为测试，先验证失败，再添加 generation guard。
- 最小实现：把沉淀候选 ID读取期间产生的 `mutationFailure` 暂存为局部值，只有 generation 仍然最新时才提交。
- 聚焦验证：`swift test --package-path Packages/LangoTraceUI --filter CompanionChatStoreTests`。
- 完整验证：交由 PR 的远程 Build & Test 执行，不在本机运行全量验证脚本。
- 文档影响：architecture system map 和本地回归手册补充 stale mutation 状态保护，完成后移动本方案到 `docs/plans/done/`。
- 剩余风险：未运行真实三端交互和设备级并发验证，依赖状态机单测与远程构建覆盖。

## 实施记录


## 实施记录

- 先新增 `CompanionChatStoreTests.staleDepositedIDFailureCannotOverwriteLatestMutationState`，确认修复前旧失败会把最新 `.unavailable` 覆盖为 `.other`。
- 将候选 ID读取期间的失败保存为局部值，并在 generation 校验后一次性提交，避免旧 load 修改共享状态。
- 更新 system map 与本地回归手册，记录该 stale-result 防护。
- 聚焦验证：`swift test --package-path Packages/LangoTraceUI --jobs 2 --filter CompanionChatStoreTests`，15 tests passed。
