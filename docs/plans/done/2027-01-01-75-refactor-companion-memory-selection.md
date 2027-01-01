# 限制语伴读取生活事实的规模

状态：Verified
自审核状态：Reviewed
类型：refactor
创建日期：2027-01-01
最后更新日期：2027-01-01

## 授权与严格自审核

用户授权分支开发和针对性测试。按存储工作流核对 ADR-006、008、存储规范 007、隐私规范 005、008、测试规范 009、学习者记忆安全备忘录、系统地图与导出格式。原路径加载并排序全部可见生活事实，每次回复只使用五条。保留两层授权、只使用 global 且未软删除、按时近性与种类轮选，不使用 salience。保留画像全量读取。无新增外发内容、同步或导出字段。

- Data 先覆盖 v36 现有数据升级、再打开、索引计划和导出头。v37_add_companion_memory_index 只加可重建部分索引，不含正文，GRDB 迁移事务失败回滚。更新 schemaVersion，文件兼容性仍由 formatVersion 决定。
- LearnerModel 先写结果对照，覆盖类别偏斜、空库、同时间、已删及隐藏数据和重置。在同一读取快照按每类最多五条获取，再复用纯函数。论证为任何一类对最终五条至多贡献五条。按时间和 SQLite 字节顺序处理同时间 ID，避免 SQL 截断与 Swift 排序不一致。App 只改有授权的上下文获取。
- 独立对抗检查选择顺序、极端偏斜、查询计划和大样本基准。成本为升级建立索引、后续维护以及小库的固定查询时间。swift test --package-path Packages/LangoTraceData --jobs 2 --filter 'appDatabaseCurrentSchema|companionMemoryIndex|LocalExportServiceTests'，另按阶段只跑 LearnerModel 的 MemoryFacts 和 CompanionMemory 测试。SwiftFormat、SwiftLint、scripts/check-docs.sh 及专项审查。App 与跨包验证交 CI。

## 实施和独立对抗验证

初次升级测试在版本、索引和临时排序三项失败。v37 后 Data 聚焦 29 项通过。新增选择测试首先因无受限接口失败。实现后核对偏斜、同时间 Unicode ID、稀有类别、隐藏、软删和重置。实际生产 SQL 使用四次有界索引搜索，未出现临时排序。LearnerModel 聚焦 19 项通过。App 装配复用缓存进行 Swift 6 类型检查，SwiftFormat 通过，SwiftLint 提示原有长度、复杂度和元组。

LANGOTRACE_MEMORY_READ_BENCHMARK=1 运行 CompanionMemoryReadTests.sample，内存 SQLite、Debug、七轮中位数，单次 UNION ALL 结合缓存语句并逐行解码。5 条混合 0.146 → 0.213 ms，10000 条混合 57.283 → 0.298 ms，10000 条同类 57.111 → 0.251 ms。每轮对照原全量路径的选取结果。此前分四次取数的 5 条和大量混合数据中位数分别为 0.260 和 0.373 ms。保留单语句，接受小库 0.067 ms 的代价。此为内存读取和筛选局部指标。专项审查见 2027-01-01-companion-memory-selection。
