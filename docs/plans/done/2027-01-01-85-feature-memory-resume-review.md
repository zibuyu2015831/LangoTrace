# 已掌握卡片重新加入复习

状态：Verified
自审核状态：Reviewed
类型：feature
创建日期：2027-01-01
最后更新日期：2027-01-01

## 自审核

用户授权持续推进。核对 E8 已确认的手动恢复、规范 002 至 004、006 至 010、ADR-004、系统地图、页面清单、参考指南 §3.4 和沉淀记忆备忘录。原调度器和 Repository 支持从掌握恢复，但 UI 无入口。现有调度规则恢复后 24 小时到期，保留累计次数和上次复习，不能承诺立即出现。三端共用卡片操作，操作文字说明时间。现有 UPDATE RETURNING 的权威结果直接返回用于局部更新，避免页面深处恢复后全表重读或跳回第一页。

只允许当前可见且已掌握的完整快照提交，防止重复和过期操作。成功时全部视图替换原位，已掌握视图移除但保留续页锚点，刷新统计。失败留卡重试，冲突作废列表重新加载。跨筛选提交不得覆盖新范围。无数据列、调度算法、请求、导出或权限变化。

## TDD 与风险

先改 Data MemoryItemRepositoryTests 的恢复用例，UI MemoryLibraryStateTests 覆盖恢复、双击、过期项、冲突、失败后重试和八种语言。swift test --package-path Packages/LangoTraceData --jobs 2 --filter resumeReviewRequeues，UI --filter 'MemoryLibraryState|MemoryReviewSession|MemoryReviewHosting'，Swift 6 单文件 App 装配检查，SwiftFormat、SwiftLint、scripts/check-docs.sh。三端构建交 CI。剩余风险为换日时间显示、窗口并发、辅助输入和跨平台真机适配。更新 007 和手册。

## 结果

Data 先因恢复未返回结果失败，UI 先因缺少操作后因漏译失败。最终 Data 单项通过，独立增强为带历史复习次数和不同完成时间的用例后再次通过。UI 27 项通过，含跨页保留、已掌握筛选移除、并发重复触发、失败和冲突。Swift 6 类型检查 AppEnvironment+Memory.swift、SwiftFormat、scripts/check-docs.sh 通过。SwiftLint 只余掌握领域用语提示。详见[专项审查](../../review/rounds/2027-01-01-memory-resume-review/README.md)。
