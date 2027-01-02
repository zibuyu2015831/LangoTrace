# 学习材料重新分析的外键查找与候选清理

状态：In Progress
自审核状态：Reviewed
类型：refactor
创建日期：2027-01-02
最后更新日期：2027-01-02

## 目标与授权

基于 #181 `7f9c3bb7`。依照持续开发、性能优化、TDD、独立审查和本地验证授权，核对存储 workflow、规范 007、008、009、迁移登记、学习材料历史与练习快照备忘录、ADR-005 和 v41 阅读索引先例。重点测量完整重新分析事务的本地耗时。模型和网络时间不计入。保留历史版本、已有卡片、会话快照、原修改说明与现有删除规则。

## 实现前自审核

1. 当前删除候选按 material_id，删除每条句子时 SQLite 还需为 ON DELETE SET NULL 查找记忆、练习候选及会话的 sentence_id。已有复合索引以其他字段开头，不能假定覆盖这些查找。先复现 v41 扫描并测量完整仓储操作。用 EXPLAIN QUERY PLAN 和 SQLite 执行步数约束增长，不把机器计时写成硬阈值。
2. 若证据成立，v42 在一个迁移中仅添加有效索引。优先考虑为可空关联建立条件索引，避免无引用的行占空间。核对 SQLite 是否实际使用。新库、带数据 v41 升级、重开、冲突回滚重试和缺表必须验证。仅缺失整个学习材料领域的历史媒体测试基线按既有策略处理。保持默认外键、导出格式和旧版本导入，清单数据库版本随迁移头更新。
3. 对比同一批数据有无索引的多轮中位数，记录样本、迁移耗时和占用变化。另验证旧会话在更新后解除原句关联但仍有快照，其他材料不变。若只在局部样本达标，不能推断整个应用提速。保留真实设备和大库迁移的验收限制。

## 验证计划

本机 `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'LearningAnalysisIndexTests|appDatabase|mediaArtifactV8Migration|legacyMediaArtifactDerivation|practiceRecordingMigration|companionMemoryIndexUpgrade|ReadingBlockCascadeTests|learningContentMigratesV3Database|replacingAnalysis|lateLearning|LearningStorageIntegrityTests|candidateIdentityAcrossReanalysis|PracticeTextAttemptRepositoryTests|LocalExportServiceTests|DatabasePoolConcurrencyTests'`。单独开启 `LANGOTRACE_ANALYSIS_BENCHMARK=1` 执行合成数据基准。按迁移变更做专项复核，检查组合工作树启动和模拟升级。未授权直接合并主干，不主动运行 CI 或全量脚本。
