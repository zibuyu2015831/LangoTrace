# 记忆快照、分页与复习的空间边界

- 审查类型：专项审查
- 日期：2027-01-02
- 启动时间：2027-01-02
- 代码快照：`ede5555fc47a8405d8f4cbe598503966a0568fa9`
- 状态：Verified

## 1. 触发原因

记忆仓储独立于学习列表。异常空间 ID、软删除空间和被修改的旧卡片可能绕过页面边界。

## 2. 审查范围

记忆列表、分页焦点、续页游标、徽标、到期队列、统计、复习写回、候选沉淀和语伴的空来源卡片。文件导出和搜索只做回归。

## 3. 相关源码与测试

GRDBMemoryItemRepository、ActiveMemoryCandidateQuery、ActiveLanguageSpace、MemorySnapshotBoundaryTests、MemoryItemRepositoryTests、MemoryLibraryPageTests、ReviewQueueIndexTests 和 CompanionBatchDepositTests。

## 4. 结论摘要

读写事务先核对有效空间。输入和分页 ID 拒绝空字符。候选沉淀核对空间和 live entry。复习条件同时比较来源、卡片内容和调度快照。已保存快照不因候选失效而重新读取。

## 5. 对抗检查

首轮五个反例共 37 处失败。修复后重复验证真实 ID 的空字符后缀、空间软删除、跨空间记录、十类卡片字段编辑、语伴空 entry_id 和已保存快照。

## 6. 验证

Data 聚焦 136 项通过，5 项按需样本跳过。SwiftFormat 通过，SwiftLint 无错误，生产文件通过 iOS SDK 语法解析。未运行 CI、全量验证或 App 构建。

## 7. 剩余风险

需在真机多窗口检查空间删除、复习页面旧卡片冲突、分页中途切换空间和低磁盘行为。保留来源删除后的快照语义未改变。
