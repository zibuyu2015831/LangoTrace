# 语伴已沉淀候选读取失败传播

状态：Implemented - Pending focused test
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 目标

语伴加载已沉淀候选 ID 时，数据库读取失败必须显示本地 mutation failure，不再伪装成“没有候选已加入”。

## 方案自审核

- `depositedCandidateIDs` action 改为 `async throws`，复用已有 `CompanionMutationFailure`。
- Store 在加载和批量沉淀后的 read-back 两条路径都保留失败状态，并使用空集合作为安全展示值。
- App 层把数据库不可用和读取错误映射为 UI-safe failure。
- 不改变候选沉淀数据、不新增 migration，也不触发网络请求。

## TDD 与验证

- 增加加载阶段读取失败测试。
- 聚焦命令：`swift test --package-path Packages/LangoTraceUI --filter CompanionDepositStoreTests`。
- 辅助检查：`scripts/check-docs.sh`、`git diff --check`。

## 剩余风险

- 其他 MemoryDepositActions 仍有 best-effort 读取路径，后续另拆 UI 入口错误状态切片。
