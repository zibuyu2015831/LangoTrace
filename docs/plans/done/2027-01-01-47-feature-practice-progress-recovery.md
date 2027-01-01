# 练习列表进度读取失败可见化与重试

状态：Verified
类型：feature
自审核状态：Reviewed
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

依据本轮用户授权自主推进、TDD、分批 PR 和独立对抗检查执行。目标是修复练习列表将进度读取失败静默保留为旧值或零值的问题，不改变练习数据模型、评分语义或同步边界。

## 严格方案自审核记录

架构上由 `LearningContentStore` 持有练习进度读取状态，保留上一次成功快照，失败时不伪装成空进度。`PracticeView` 显示本地错误和重试动作，重试沿用同一 repository seam。增加可注入的刷新 action 仅用于测试和未来异步装配，不让 View 访问数据库。取消或过期任务不能覆盖新空间状态。无 schema、网络、权限、Provider 或导出变化。

TDD 先在 `PracticeListRefreshTests` 写失败用例，断言失败状态、旧快照保持和重试成功。再改 `LearningContentStore` 与练习页。新增 `ThreePlatformPresentationCopyTests` 的八语 key 检查。聚焦验证使用 `swift test --package-path Packages/LangoTraceUI --jobs 2 --filter 'PracticeListRefreshTests|ThreePlatformPresentationCopyTests|LearningContentStoreTests'`。不运行本机全量验证，App 构建交 PR CI。

独立对抗检查重点覆盖取消、重复刷新、空 entries、失败后重试、空间切换和多语言资源缺失。剩余风险是真机错误呈现和长文案布局需 CI / 人工验收。


## 验证与独立对抗检查

首个聚焦测试先因 `LearningContentStore` 缺少刷新 action 和公开失败状态而编译失败。实现后 `PracticeListRefreshTests`、`LearningContentStoreTests` 和 `ThreePlatformPresentationCopyTests` 共 33 项通过。失败测试验证最后成功进度快照保留、选中记录不变、重试成功后状态恢复。空 entries 直接进入 ready，取消或过期 generation 不提交结果。SwiftFormat、SwiftLint（既有文件长度告警）、差异检查和 `scripts/check-docs.sh` 通过。未运行本机全量构建，应用构建由 PR CI 验证。
