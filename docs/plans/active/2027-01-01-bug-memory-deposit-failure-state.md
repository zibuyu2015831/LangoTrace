# Memory 手动加入失败状态

状态：Implemented - Pending focused test
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 目标

手机 Memory 页面手动加入记忆失败时，显示明确的本地存储错误，不再把失败显示成无变化或静默忽略。

## 方案自审核

- `MemoryDepositActions.depositCandidate` 改为 `async throws -> Bool`，保留成功返回值语义。
- App 层将数据库不可用和写入错误映射到 UI-safe `MemoryDepositFailure`。
- Memory 页面只在成功后标记已加入，失败保留原候选并显示重试提示。
- 本轮只处理写入动作，列表和已加入 ID 的读取错误另拆后续切片。

## TDD 与验证

- 增加 `MemoryDepositActionsTests`，覆盖写入失败传播。
- 聚焦命令：`swift test --package-path Packages/LangoTraceUI --filter MemoryDepositActionsTests`。
- 辅助检查：`scripts/check-docs.sh`、本地化 JSON 解析和 `git diff --check`。

## 剩余风险

- Pad / Mac Memory 列表读取仍有 best-effort 降级路径，后续单独治理。
