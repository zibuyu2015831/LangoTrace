# 语伴候选批量沉淀失败传播

状态：Implemented - Pending focused test
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 目标

语伴候选批量沉淀到 Memory 时，数据库或单条写入失败必须显示本地 mutation failure，不再把失败项静默跳过并返回成功计数。

## 方案自审核

- action seam 改为 `async throws -> Int`，复用 `CompanionMutationFailure`。
- App 层保持本地、幂等批量写入，首个失败停止后续写入并向 UI 报告。
- Store 即使失败也刷新已沉淀 ID，保留部分成功结果的真实状态。
- 不改变候选数据模型、迁移或 AI 外发边界。

## TDD 与验证

- 增加 deposit failure 测试，覆盖错误状态和 read-back 刷新。
- 聚焦命令：`swift test --package-path Packages/LangoTraceUI --filter CompanionDepositStoreTests`。
- 辅助检查：`scripts/check-docs.sh`、`git diff --check`。

## 剩余风险

- 该批处理目前失败后不自动重试，用户可通过现有按钮再次触发。
