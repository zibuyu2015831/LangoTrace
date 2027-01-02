# 学习材料文本、引用和修改说明完整性

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 目标和授权

基于 #180 `dfde3bd0`。沿用自主开发、分支、TDD、独立复核与本机聚焦验证授权。对照存储和 AI workflow、规范 005、007、008、009、学习材料实现地图、内置学习材料响应契约、ADR-005、学习材料历史备忘录及 #164、#179、#180。学习材料、修改说明和用户已沉淀的记忆具有不同生命周期。保持已保存记忆不变，保留原材料版本与操作摘要。没有新 Prompt、外发字段、权限、凭证、表结构、同步、导出或自动生成路径。

## 实现前自审核

1. JSON 可合法表示空字符，长度校验不能阻止 SQLite 绑定时截断。先用模拟 HTTP 验证生成和分析拒绝 U+0000，以及重复、超界或指向不存在句子的引用。合法的空引用与按位置关联保持可用。保持原数组顺序及合法的非连续位置，校验失败仍为 invalidStructuredResponse。
2. 数据仓储另行防御本地直接调用。先验证输入、层级文本、元数据、内部标识和查询键，任何异常使事务整体回滚。检查异常读取不会命中同前缀对象，原文、当前材料、候选、操作行和用户编辑不受影响。已截断的值不可恢复。
3. 重新分析目前会删除并重插原修改说明，对已经持久化的标识再加材料前缀。用多轮分析验证标识和创建信息是否变化。修改说明属于生成时的修订，改为仅首次生成时写入。用触发器证明重分析不触碰该表。若原假设被证伪则保留原实现。
4. 独立复核用户可见文本、组合字符、转义文本、错误归类、事务回滚及历史保留策略。更新备忘录、规范、实现地图、回归手册和专项审查。没有 schema 迁移或历史回填。

## 计划验证

- `swift test --package-path Packages/LangoTraceAI --jobs 2 --no-parallel --filter 'learningMaterialGenerationService|learningMaterialAnalysisRejects|learningMaterialGenerationRejects'`
- `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'lateLearning|savingGeneratedMaterial|replacingAnalysis|operationSummaries|editingLearningText|secondGenerationForSameEntry|candidateIdentityAcrossReanalysis|updatingEntryBody|repositoryLoadsMaterialByID|deletingEntryHidesActiveLearningContent|sentenceAnalysisReturns|PracticeTextAttemptRepositoryTests|LearningStorageIntegrityTests|learningContentMigration|grdbLearningRepository|grdbBridge|MemoryItemRepositoryTests'`
- 使用本机已有包缓存，两个包串行运行。保留最终合并门禁，不启动 CI、本机全量构建或真实模型调用。

## 结果和对抗复核

代码快照 `bded9a0f20e6879110fdecf2adcd864701eb4f79`。模拟 HTTP 新增反例原有 21 处失败。Data 四项反例 26 处失败，包含重分析修改原说明行、未拒绝空字符、无效查询和内部编号。随后用前缀重合的两个材料 ID 复核外键归属，发现只检查空字符仍然能跨材料关联。新增按原始 UTF-8 比对的本批句子集合，验证记忆和练习候选两种路径。见[专项审查](../../review/rounds/2027-01-02-learning-content-integrity/README.md)。

本机 AI 21 项、Data 76 项通过。组合 `1238f85ab27ab40bfb33b791712270cd66a046e3` 另用相同 AI 筛选加 `GenerationStyleTests` 通过 25 项，使用独立临时构建目录，已清理。相对 main 的 108 个改动 Swift 文件格式通过，SwiftLint 115 条警告，无错误，iOS SDK 解析本次生产代码通过。未重复构建 App，仍需手动检查真实模型输出和失败提示。
