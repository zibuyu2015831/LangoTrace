# 记忆快照、分页与复习提交的空间边界

状态：In Progress
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 授权与范围

依据用户授权持续开发、小 PR、TDD 和本机聚焦测试。基于 #183 `3216d366`。对照 ADR-004、ADR-005、规范 007 的 E7/E8、008、009、学习材料历史备忘录和 MemoryDeposit 接口。学习列表已检查有效空间，记忆快照仓储还有单独的入口。保留来源被删除后卡片仍可使用、语伴来源允许空记录、分页排序、统计口径和 v34 调度索引。不调 schema、同步、AI 请求、历史存储或调度规则。

## 复现、实施与两轮自审核

1. 系统边界。在内存库插入有来源的记忆。用真实 ID 加空字符后缀查询列表、页、焦点、游标、徽标、统计和到期队列。软删父空间后验证全量读取与旧写入。只在页面检查会遗漏后台操作。用同一 GRDB 事务核对父级和绑定参数，跨空间或失效来源不可新增。保留无效目标返回空、已隐藏删除幂等，存量快照不再查原候选。
2. 并发与反证。按 ID 防护无法覆盖复习所见内容。逐项替换卡片正文、例句、来源、类别和难度，检查过期答案不能改变状态。复习、掌握和恢复共用一次条件更新，拒绝冲突沿用 MemoryReviewError.changed。加入时幂等命中也要校验参数。以复习索引、语伴批量、文件交换与搜索为回归边界，排查既有测试对已删除空间和空来源的契约。

## 验收

先在 Packages/LangoTraceData/Tests/LangoTraceDataTests/Memory/MemorySnapshotBoundaryTests.swift 复现，再修改 GRDBMemoryItemRepository.swift 和空间检查。参考 ActiveMemoryCandidateQuery 与 MemoryItemRepositoryTests。聚焦命令 `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MemorySnapshotBoundaryTests|MemoryItemRepositoryTests|MemoryLibraryPageTests|ReviewQueueIndexTests|CompanionBatchDepositTests|LearningContentProjectionReaderTests|LocalExportServiceTests|LocalSearchTests'`。检查 SQL 条件、跨空间反例、SwiftFormat、SwiftLint、组合工作树文档与静态验证。更新规范 007、回归手册、专项审查和交接。保留三端真实多窗口复测。
