# Memory 已沉淀列表读取失败状态

状态：Implemented - Pending focused test
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 目标

Phone、iPad 和 macOS Memory 页面读取已沉淀列表失败时，显示明确的本地读取错误，不再误显示为空列表。

## 方案自审核

- `MemoryDepositActions.listDeposited` 改为 `async throws`。
- App 层映射数据库失败为已有 `MemoryDepositFailure`。
- 三端 Memory 视图在读取失败时保留空安全数据，同时显示错误提示，成功后清除错误。
- 本轮不改变候选 ID 和时间线 entry ID 的读取协议，避免扩大变更范围。

## TDD 与验证

- 增加 `MemoryDepositActionsTests` 的列表读取失败用例。
- 聚焦命令：`swift test --package-path Packages/LangoTraceUI --filter MemoryDepositActionsTests`。
- 辅助检查：`scripts/check-docs.sh`、本地化 JSON 解析和 `git diff --check`。

## 剩余风险

- `depositedCandidateIDs` 和 `depositedEntryIDs` 仍有 best-effort 读取路径，后续另拆切片。
