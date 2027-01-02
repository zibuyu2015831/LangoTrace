# 学习材料迟到响应与取消的一致性

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 范围和授权

基于 #179 `8d3a5d92`。按用户持续推进、独立审查、TDD 和本机验证授权，参考存储与 AI workflow、规范 005、007、008、009、学习材料实现地图、ADR-005 及语言空间和练习快照备忘录。操作状态与材料持久化属于同一个本地事务。没有新网络请求、提示词、数据库结构、权限、凭证或日志字段。

## 实现前自审核

- 当前生成检查持久化取消，重新分析却可在取消后删除旧句子、重建候选并将结果标为新鲜。两者都会用完成时的正文计算哈希，可能将旧请求标到其他窗口新编辑的正文上。成功落库后迟到的取消还能改写操作状态。
- 先用 Data 测试复现取消后返回、成功后取消、同一结果重复到达、另一窗口修改原文或学习文本、当前材料已被替换、摘要归属冲突。核对取消和失败不触碰原材料与候选。成功操作需要绑定发起时的文本，在写事务内比较与发起时相同规则去首尾空白后的 UTF-8 字节，并核对活跃空间、当前材料、记录及操作归属。事务外读一次再写存在竞态，不采用。保持无操作摘要的本地导入和测试入口。旧操作不做回填。
- 复核同一操作 ID 终态的写入顺序、取消错误归类以及重复写。使用带条件的冲突更新替代逐列重复规则。已提交成功不撤回，取消先提交则拒绝完成。App 写入入口传原请求输入，取消和保存冲突走现有错误提示。不得泄露文本。相同内容的独立并行请求排序与不同服务商返回质量不在范围内。

## 验证计划

本地 `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'lateLearning|savingGeneratedMaterial|replacingAnalysis|operationSummaries|editingLearningText|secondGenerationForSameEntry|candidateIdentityAcrossReanalysis|updatingEntryBody|repositoryLoadsMaterialByID|deletingEntryHidesActiveLearningContent|sentenceAnalysisReturns|PracticeTextAttemptRepositoryTests'`。在组合工作树生成 Xcode 工程，macOS Debug 只执行相关 App 测试，隔离库复核启动。按存储变更专项检查，更新学习材料实现地图、规范、测试手册及交接。合并前保留正常门禁，本轮不触发 CI。

## 结果

代码快照 `716ae61952cd26cf2a636484da28f7d5f40fa9a1`。两个原 API 反例产生 6 处断言失败，带原始输入的测试随后因缺少参数和过期错误无法编译。修复后按计划运行 Data 38 项全部通过，调整测试辅助函数排版后复跑 13 项通过。新增操作冲突检查和材料读写在同一事务完成。操作 ID、关联键和摘要中的文本字段在绑定前检查空字符。当前版本仍保留无摘要的本机直接写入入口，App 的生成与分析均走带摘要入口。

组合 `262b92d6cf29eccb93c051485f31299003e52404` 上用 XcodeGen 和 macOS arm64 Debug 验证。修复新测试未处理 Task.value 抛错的问题后，`AppEnvironmentBootstrapTests` 的 `testLearningCommitDistinguishesCancellationFromStaleInputs`、`testCancelledTaskDoesNotStartLearningCommit` 及 #178 三项测试全部通过。启动和静态检查见[交接记录](2027-01-02-docs-development-handoff.md)，一致性风险见[专项复核](../../review/rounds/2027-01-02-learning-result-ownership/README.md)。实际模型和多窗口点击留给人工检查。
