# 语伴授权、异步写入与提取范围专项审查

- 审查类型：专项审查
- 日期：2027-01-01
- 启动时间：2027-01-01
- 完成时间：2027-01-01
- 代码快照：`23c4138506cafb52d08f11a5dd2e37c83b3679ab`
- 状态：Verified

## 1. 触发原因

[上轮](../2027-01-01-companion-history-and-entry-scope/README.md)完成分页和显式记录授权后，提取仍发送完整历史。授权、清空重试和跨窗口写回也发现了会影响隐私与数据完整性的路径。

## 2. 审查范围

核对 ADR-008、规范 005、007、008、010。覆盖授权、时间顺序、候选与摘要，不改变同步、导出、数据库结构或 Provider 类型。

## 3. 相关源码、脚本和配置

核对 UI 的 CompanionChatStore、CompanionChatView、CompanionMemoryPreviewModel、CompanionChatActions、Localizable.xcstrings，Data 的 GRDBCompanionRepository、History 和 Turn 扩展，AppEnvironment+Companion 的发送与提取装配，以及 AI 现有投影、脱敏和摘要策略。

## 4. 结论摘要

用户能看到授权范围。清空重试按失败标识核对。旧请求不能写回已变化的会话。提取以当前选择的已加载消息为限。摘要只处理水位后的内容。

## 5. 问题清单

| 检查 | 复现与结果 |
| --- | --- |
| [首次授权](../../../plans/done/2027-01-01-51-bug-companion-consent-preview.md) | 空投影、缺少写作风格或其他窗口先决定时，不写入新的全局授权。 |
| [重试](../../../plans/done/2027-01-01-52-bug-companion-mutation-retry-scope.md) | 清空失败后交错五种操作，旧重试或旧确认不得再次触发清空。 |
| [摘要](../../../plans/done/2027-01-01-53-refactor-companion-incremental-summary-history.md) | 单次读快照取增量。删除水位消息后能重新生成摘要。 |
| [跨窗口](../../../plans/done/2027-01-01-54-bug-companion-stale-reply-writes.md) | 清空后同序号替换仍能识别。旧摘要、旧回复在写事务内被拒绝。 |
| [新草稿](../../../plans/done/2027-01-01-55-bug-companion-draft-and-operation-ownership.md) | 重输相同内容、迟到流式回调和提取完成事件均保留新状态。 |
| [提取](../../../plans/done/2027-01-01-56-feature-companion-extraction-window.md) | 任意终点至多 50 条。越界、缺失、乱序、跨空间拒绝，旧候选不再计入本次结果。 |

## 6. 文档修改记录

修订[入口](../../../README.md)、[系统地图](../../../architecture/002-system-map.md)、[隐私规范](../../../spec/008-permissions-local-privacy-and-diagnostics.md)和[本地回归](../../../testing/local-workflow-regression.md)。

## 7. 用户澄清

沿用用户授权的并发分支、定向测试与独立复核，无待澄清事项。

## 8. 延后项和原因

真实设备菜单和读屏、真实 Provider 限额、跨窗口设备交互需单独验收。未外发个人数据。

## 9. 验证命令与结果

各方案给出 swift test 过滤器。提取 Data 29 项及复核 21 项、UI 80 项通过，前几批用例与其重叠。SwiftFormat、SwiftLint 和 scripts/check-docs.sh 无错误。App 平台构建及集成夹具由各 PR 的 Build & Test 验证。

## 10. 剩余风险

条数上限无法保证单条超长消息适合模型上下文。已外发数据无法撤回。当前版本判断依赖会话消息仅追加或尾删，未来原地编辑需要额外版本控制。
