# 记忆标记查询顺序专项审查

- 审查类型：专项审查
- 日期：2027-01-01
- 启动时间：2027-01-01
- 完成时间：2027-01-01
- 代码快照：`6002163a26ac1a835d47fcf2134b0944ffacce65`
- 状态：Verified

## 1. 触发原因

复查上一轮标记查询在候选远多于已保存卡片时的开销，同时对照没有有效标记的空间。

## 2. 审查范围

限定为记录候选的已加入判断。复核系统地图、规范 007、历史材料备忘录、方案 88、92 和已迁移数据库中的查询计划。语伴批量标记另有独立契约。

## 3. 相关源码、脚本和配置

`ActiveMemoryCandidateQuery.depositedIDs`、`GRDBMemoryItemRepository.depositedEntryCandidateIDs`、`MemoryItemRepositoryTests`。列表和写前检查仍共享同一套有效性条件。保留原索引与数据库版本。

## 4. 结论摘要

先按空间与来源查保存状态，匹配后再读取记录和当前材料。无有效卡片或没有非空来源时提前结束。缓存语句对照中 5000 个候选仅保存 10 个，从 1.490 降至 0.426 毫秒。各组数值和方法见[方案 92](../../../plans/done/2027-01-01-92-refactor-memory-badge-query-study.md)。

## 5. 问题清单

DATA-1（P2）稀疏命中时读取大量无关材料。更换连接顺序后通过查询计划测试。DATA-2（P2）初版遇到全部软删除时有额外遍历。用 SQLite 虚拟机步数复现，补回有效卡片检查后通过。

## 6. 文档修改记录

系统地图补充查询顺序与快速排除条件。用户流程、存储契约和测试入口不变。

## 7. 用户澄清

本轮依照用户授权继续优化，使用轻量单包验证。

## 8. 延后项和原因

混合存在无来源的有效卡片和有来源的已删卡片时，两个检查都可能通过，仍按候选逐条验证。观察到实际压力前不增加额外索引。

## 9. 验证命令与结果

`swift test --package-path Packages/LangoTraceData --jobs 2 --filter 'MemoryItemRepository|candidateIdentityAcrossReanalysis|LearningContentProjectionReader|CompanionBatchDepositTests|secondGenerationForSameEntry'` 通过 43 项。SwiftFormat、SwiftLint 通过。

## 10. 剩余风险

验证以本机内存库为限，其他 SQLite 版本的执行计划可能变化。调整候选、来源、材料相关索引时应复核查询计划和快速排除测试。
