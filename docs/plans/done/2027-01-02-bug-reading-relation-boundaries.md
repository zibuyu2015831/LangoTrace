# 合并前阅读关联与查词事件检查

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 范围与方案自审核

复核 #164、#185、#186 和 #189。存储规范 007 要求空间隔离。数据库中集合、标签和关联表各自有外键，并未保证彼此空间相同。解释缓存按锚点替换时还可能同时替换另一主键冲突行。事件标识或查词内容中的空字符可能导致匹配前缀或截断。采用同事务的查询和写入约束，保留合法同锚点更新、软删除和正常阅读流程。不改变表结构、同步或导出策略，架构备忘录中的完整恢复和其他主数据导出继续延后。

先在 Data 的 ReadingLibrarySpaceBoundaryTests、ReadingExplanationCacheRepositoryTests 和 AnalysisLedgerMigrationAndRepositoryTests 构造异常关联、主键冲突和空字符删除，再对查询、替换和写入加约束。聚焦命令 `swift test --package-path Packages/LangoTraceData --filter 'ReadingLibrary|ReadingExplanationCache|AnalysisLedgerMigration'`。复验 SwiftFormat、SwiftLint、文档及集成 PR Build & Test。历史异常关联只能过滤，无法还原已截断的内容。

## 验证结果

3 个新增测试先失败，共 11 处断言。修复后扩展运行 Data 的 35 个套件，377 项中 364 项通过，13 项按需跳过。见[专项审查](../../review/rounds/2027-01-02-reading-relation-boundaries/README.md)。最终远端验证见 [#204](https://github.com/zibuyu2015831/LangoTrace/pull/204)。
