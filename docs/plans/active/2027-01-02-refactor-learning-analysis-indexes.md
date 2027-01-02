# 学习材料重新分析的外键查找与候选清理

状态：Implemented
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

本机 `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'LearningAnalysisIndexTests|appDatabase|mediaArtifactV8Migration|legacyMediaArtifactDerivation|practiceRecordingMigration|companionMemoryIndexUpgrade|ReadingBlockCascadeTests|learningContentMigratesV3Database|replacingAnalysis|lateLearning|LearningStorageIntegrityTests|candidateIdentityAcrossReanalysis|PracticeTextAttemptRepositoryTests|LocalExportServiceTests|DatabasePoolConcurrencyTests|MediaArtifactPhotoMigrationTests|MemoryItemRepositoryTests|LearningContentProjectionReaderTests|PortableImportValidationTests'`。单独开启 `LANGOTRACE_ANALYSIS_BENCHMARK=1` 执行合成数据基准。按迁移变更做专项复核，检查组合工作树启动和模拟升级。未授权直接合并主干，不主动运行 CI 或全量脚本。

## 实现与独立复核

代码快照 `98db218907a683bfe0c63f417266badfa0a69b47`。v41 的两条候选删除和三处外键检查扫描整表，初次测试 5 项共 15 处失败。v42 新增两条按材料查找的索引和三条非空句子引用索引。EXPLAIN QUERY PLAN 已逐项确认命中。合成库从 2 份材料扩大至 128 份，清理一份材料的 SQLite 指令数在 v41 从 3,691 增至 203,779，v42 均为 2,021。

第一版只检查学习材料相关表是否全部缺失。分别删除材料表和句子表，均能在缺表时错误完成升级。增加必需表检查后，逐张缺失和同时删除四张表、仍保留修改说明与操作表的六种情况都会阻止 v42 登记。另用最后一个索引同名冲突验证前四个索引和迁移标记回滚，排除冲突能重试。校验了重新分析后会话快照、其他材料的关联以及外键一致性。

## 本机测量和限制

上述 Data 聚焦集实际通过 146 项，10 项按需测试跳过。扩大基准样本后单独重跑 LearningAnalysisIndexTests 的常规 4 项通过。再用 `LANGOTRACE_ANALYSIS_BENCHMARK=1 swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --skip-build --filter 'benchmarkAnalysisReplacement|boundedWork'`，2 项通过，执行步数测试与前组重叠。

| 材料数 | 无新增索引 | v42 | 加速 | 首次打开升级 | SQLite 已用页增量 |
| --- | --- | --- | --- | --- | --- |
| 3,000 | 66.570 ms | 2.254 ms | 29.5 倍 | 35.64 ms | 1,605,632 字节 |
| 12,000 | 256.409 ms | 2.281 ms | 112.4 倍 | 158.00 ms | 6,856,704 字节 |

本机 Swift Debug、SQLite 内存库。每份材料初始有 10 句、10 个记忆候选、6 个练习候选和 6 条相关会话。重复替换同一份材料，每次写入 20 句以及两类候选和操作摘要。在同一库交替切换索引和顺序，每组 6 次，各去除首样本后取中位数。计时为完整 replaceAnalysis 调用，不含建索引、网络、模型或 UI。升级单独计时，包含 AppDatabase 初始化。空间按已用页算，不代表文件峰值。仍需真机持久化大库评估升级、普通写入放大、磁盘峰值和低空间失败。

## 组合验证

`f04385ce4b773d47da55bec96b5419d1ec341be6` 合入本地组合工作树后，XcodeGen 再生成无差异。相对 main 的 110 个变更 Swift 文件通过 SwiftFormat，SwiftLint 117 条警告，无错误。用 iOS SDK 做了 #181、#182 生产代码语法解析。仅在本地 macOS arm64 Debug 关闭签名，以独立标识运行 6 项应用测试，通过。三次启动验证详见[专项复核](../../review/rounds/2027-01-02-learning-analysis-indexes/README.md)。未跑全量验证。
