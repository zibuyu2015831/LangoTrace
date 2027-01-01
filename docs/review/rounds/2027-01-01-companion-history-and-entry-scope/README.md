# 语伴历史读取与显式记录授权专项审查

- 审查类型：专项审查
- 日期：2027-01-01
- 启动时间：2027-01-01
- 完成时间：2027-01-01
- 代码快照：`841a30e379f681fb2655119b985499195968b146`
- 状态：Verified

## 1. 触发原因

长会话打开时读取全部消息。历史为空时，发送路径还可能把上次未用的记录带到普通入口。两处都涉及个人内容的读取范围。

## 2. 审查范围

覆盖本地消息分页、会话复用、显式记录带入和 Provider 请求准备。核对 ADR-005、ADR-008 和规范 005、007、008。无需数据库迁移或新增权限。

## 3. 相关源码、脚本和配置

核对 Core 的 CompanionMessagePage、Data 的 GRDBCompanionRepository 与 Context 扩展、UI 的 CompanionChatStore / Actions / View、AppEnvironment+Companion 和 AI 的 CompanionConversationEngine、CompanionPromptRegistry。

## 4. 结论摘要

页面首次读取最近 50 条消息。每次打开仅使用本次明确带入的有效记录，保留独立授权的主动选题。引擎对正文继续执行结构化脱敏。

## 5. 问题清单

| 编号 | 对抗检查 | 处置 |
| --- | --- | --- |
| PERF-1 | 万条消息、缺号、翻页中清空、外来页 | [分页方案](../../../plans/done/2027-01-01-49-feature-companion-history-pagination.md)按序号取一页并多读一行，拒绝过期与无进展结果。 |
| PRIV-1 | 记录 A 打开后退出，普通入口首发或从 B 进入已有会话 | [授权方案](../../../plans/done/2027-01-01-50-bug-companion-explicit-entry-scope.md)将一次性来源绑定到当前页面，成功发送、清空或删除后撤销。 |
| PRIV-2 | 复用会话传入跨空间或已删除的记录，等待摘要时正文变化 | 事务内验证空间与来源，发送前再查同空间有效正文并逐字节核对。 |

## 6. 文档修改记录

修订[系统地图](../../../architecture/002-system-map.md)、[隐私规范](../../../spec/008-permissions-local-privacy-and-diagnostics.md)和[本地回归](../../../testing/local-workflow-regression.md)。保留历史决策。

## 7. 用户澄清

用户授权自主实现并要求聚焦测试。无需调整既有隐私决策。

## 8. 延后项和原因

设备滚动与读屏、多窗口实际交互、真实 Provider 验收需单独进行。未使用个人记录做测试。

## 9. 验证命令与结果

两份方案记录了 swift test 过滤器。分页 Data 16 项、UI 65 项通过，授权 Data 31 项、UI 61 项通过，测试集存在重叠。SwiftFormat、SwiftLint 和 scripts/check-docs.sh 无错误。App 装配和平台构建由 PR CI 执行。

## 10. 剩余风险

本机万条合成短消息首屏查询和映射中位耗时约降至原来的 1/134。结果不能外推到网络、渲染和整机。外发开始后无法撤回。
