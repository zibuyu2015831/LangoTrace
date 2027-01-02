# 学习列表与练习进度的有效空间检查

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 目标与授权

依据用户恢复自主开发、分批 PR、TDD 和仅本机聚焦测试的授权，以 #182 `6a9753ca` 为基底。保留原组合工作树。对照 ADR-005、规范 007、008、009、学习材料实现地图和历史保留备忘录。范围是三端列表共享的读取事务，包括异步投影、同步列表、练习就绪状态和独立刷新。无 schema、权限、网络或历史清理变动。

## 证据、复现和自审核

1. 架构复核。LearningContentProjectionReader 直接绑定传入的空间 ID。GRDB 对带空字符的值可能只查前缀。软删除后子表仍在，单独过滤 entries.deleted_at 无法验证空间有效性。Memory 使用 ActiveMemoryCandidateQuery 已检查父级。用有效快照、带空字符后缀、软删除父级和无效 JSON 各验一次。校验须在同一读事务执行，失效时返回空的学习数据及正常静态设置，避免读取已失效的正文。有效空间仍报告损坏，取消不报故障。
2. 反向审查。只修异步入口会遗漏同步回退、独立进度刷新及归属错误的练习候选。复用同一套练习候选查询条件。跨记录、跨空间的关联即使外键合法也不得显示。保留已有无效标识错误契约和历史行。仅按 ID 的详情、写入另查，不在此次改变。
3. 代码落点为 Packages/LangoTraceData 中 LearningContentProjection.swift、GRDBLearningContentRepository.swift、PracticeProgressQuery.swift 和共用查询代码。参考 StorageText、ActiveMemoryCandidateQuery 及 GRDBLanguageSpaceRepository。先在 Tests/LangoTraceDataTests/LearningContentProjectionReaderTests.swift 证伪，再实施并补独立反例。

## 验收

本机 `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'LearningContentProjectionReaderTests|GRDBPracticeReadinessTests|GRDBLearningContentRepositoryTests|LearningStorageIntegrityTests|MemoryItemRepositoryTests|GRDBLearningContentRepositoryBridgeDiagnosticsTests|InMemoryLearningContentRepositoryTests'`。核对有效、缺失、软删除、异常标识、损坏数据、同步异步一致性和 SQL 窄投影。做 SwiftFormat、SwiftLint、文档检查和专项审查，更新规范 007、学习材料实现地图、回归手册和交接。保留三端多窗口实测风险，完整构建留给候选版本。

## 第一轮反例后的范围修订

第一版仅核对练习候选的空间、记录和材料。合法外键仍能指向另一份材料的句子，两种列表都显示了错误来源。因此继续按同一规则复查 ActiveMemoryCandidateQuery 的候选、已加入标记与加入前复查。允许空引用，非空引用必须属于该材料，保留已保存的独立快照。用带有效引用、空引用和错误引用的混合数据验证，保留既有查询计划约束，写入流程沿用原事务。

## 实施与验证结果

代码 `9d2a21ac3b344f88e1b8d27b1970638e75665c6b`。首轮 2 项失败、8 处断言。修正后另外验证无效空间不会解析损坏 JSON。跨材料句子使练习两条路径、记忆列表、已加入标记和沉淀出错，带空字符的空间 ID 也能读取标记。修正后同库恢复空间可读出原快照，候选只接受空引用或本材料的引用。句子循环改用事务内复用的解码器并检查取消。

Data 聚焦 101 项通过，1 项进度计时按需跳过。核对查询计划仍使用已有索引，已加入标记的空库和已删除库仍跳过候选遍历。独立组合 `22ca8fd355845fe012dca2dfe17ffc0f5feab80c` 上 114 个变更 Swift 文件通过格式检查，SwiftLint 133 条警告，无错误。本轮仅用 iOS SDK 解析生产代码，未构建 App。详见[专项复核](../../review/rounds/2027-01-02-learning-projection-scope/README.md)。
