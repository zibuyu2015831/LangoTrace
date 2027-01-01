# 回译点评的语言空间校验

状态：Verified
自审核状态：Reviewed
类型：bug
最后更新日期：2027-01-01
创建日期：2027-01-01

## 用户确认记录

本轮用户授权持续修复、独立分支与 PR，无需逐项确认。遵守 ADR-005 和规范 005、008、013。

## 严格方案自审核记录

1. 架构审查根据独立错误审计复核 App 装配。读取失败后空字符串仍能发送，软删除空间也可能返回对象。先验证空间存在、可用且目标语言有效，再读配置和凭证。服务另行拒绝空白目标语言或等级。显式点击和原五项输入保持不变，无迁移或新增日志字段。
2. 对抗审查覆盖直接调用服务绕开 App、缺失或已删除空间、取消与有效请求。使用单独错误类型和双语提示，保留本地答案。无请求时不生成外发记录。语言上下文在触发时读取，无法撤回已发出的请求。
3. 先在 PracticeBacktranslationReviewServiceTests 以捕获客户端证明空值会外发，再覆盖 App 装配、分类映射和 UI 失败状态。聚焦命令为 swift test --package-path Packages/LangoTraceAI --filter PracticeBacktranslationReviewServiceTests。AppTests 和跨包构建由远程 Build & Test 验证。
4. 文档专项检查发现规范 013 正文仍称点评未实现，与同文档 E5 Slice 2 记录和现有入口矛盾，可能误判隐私边界。修订正文并保留历史。

## 实施验证

捕获客户端在修复前收到缺少上下文的请求，修复后请求数为零。AI 服务 9 项、UI 会话 10 项通过，包含有效请求、失败保留输入和显式触发。App 装配测试在 CI 执行。

## 合并验证

[PR #41](https://github.com/zibuyu2015831/LangoTrace/pull/41) 已合并，[Build & Test](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53069874740) 通过。
