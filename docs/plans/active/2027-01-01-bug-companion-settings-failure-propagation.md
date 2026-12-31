# 语伴设置写入失败传播

状态：Implemented - Pending focused test
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 目标

语伴的 learner-profile 和 gentle-recast 设置写入失败时，保留旧 UI 状态并显示本地 mutation failure，不再把失败操作显示成成功。

## 方案自审核

- 现有 `CompanionMutationFailure` 已经是 UI-safe 错误类型，复用它而不泄露数据库错误。
- action seam 改为 `async throws`，底层 App 装配将数据库不可用映射为 `.unavailable`，其他写入错误映射为 `.other`。
- Store 仅在写入成功后更新 toggle，失败复用现有 mutation failure 展示路径。
- 不改变对话发送、隐私 consent 或外发路径。

## TDD 与验证

- 增加两个 UI 测试，覆盖设置写入失败后旧值保留和错误状态暴露。
- 聚焦命令：`swift test --package-path Packages/LangoTraceUI --filter CompanionStreamingStoreTests` 和 `--filter CompanionMemoryInjectionUITests`。
- 辅助检查：`scripts/check-docs.sh`、`git diff --check`。

## 剩余风险

- `depositAllCandidates` 仍返回 best-effort count，计划在后续独立切片处理。
