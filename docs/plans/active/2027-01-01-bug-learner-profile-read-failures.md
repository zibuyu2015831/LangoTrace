# 学习画像派生读取失败传播

状态：Implemented - Pending focused test
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 目标

学习画像读取 blind spot 和 band 时，底层数据库或派生查询失败必须传播给上层失败状态，不能伪装成空列表或缺少 band。

## 方案自审核

- `LearnerProfileSnapshotBuilder.snapshot` 已经是 `async throws`，无需新增错误包装类型。
- 只移除两处 `try?` 降级，保持无 provider 时的合法空值语义。
- 失败发生在本地读取阶段，不触发 AI、网络或数据写入。
- 先覆盖 blind spot 和 band 两条失败路径，再运行 LearnerModel Package 聚焦测试。

## TDD 与验证

- `LearnerProfileSnapshotTests` 增加 blind spot / band provider 抛错用例。
- 聚焦命令：`swift test --package-path Packages/LangoTraceLearnerModel --filter LearnerProfileSnapshotTests`
- 辅助检查：`scripts/check-docs.sh`、`git diff --check`

## 剩余风险

- AppEnvironment 仍有其他 capability 读取使用 `try?`，本 PR 不扩大范围，后续按独立错误状态切片处理。
