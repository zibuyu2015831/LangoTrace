# 阅读正文编辑时的外键查找成本

状态：Implemented
自审核状态：Reviewed
类型：refactor
创建日期：2027-01-02
最后更新日期：2027-01-02

## 授权与范围

用户授权自主评估、优化、独立检查和分批 PR。基线 3fdd4547。限 Data 内 SQLite 访问路径，不变更产品、App、文件格式、同步策略或 Repository 接口。依据规范 007、008、009、ADR-005、数据迁移 workflow。阅读渲染备忘录关注布局，导出备忘录排除可重建索引，两者均不要求改变数据模型。

## 自审核与实施门槛

阅读正文替换先删旧句再删段落。即使目标句已删，SQLite 仍要为每段执行 reading_sentences.block_id 外键查找。已有唯一索引以 document_id 开头，不能按 block_id 定位。先验证查询计划与实际耗时，再决定采用 v41_index_reading_sentence_block。保留外键、触发器和事务，不通过关闭完整性检查来计时。仅在确认全表扫描后采用单列索引，不复制正文。

先在 ReadingBlockCascadeTests 验证全新库和有其他文档的 v40 旧库。要求删除计划不扫描全句表，导入原文与孤立空引用仍完好，跨空间行不受影响，升级失败可重试。更新 AppDatabaseTests 版本断言。手动基准模拟先删句再删块，回滚恢复场景，比较同库升级前后中位数，记录构建索引页开销和延迟。耗时不作 CI 断言。

## 影响与验证

新索引属于本地派生数据。GRDB 注册单独事务，升级失败在打开数据库时报告，排除故障可重试。无新增文件、权限、凭证、主数据、日志或网络请求。随句子写入和删除自动维护。导出只更新清单的数据库版本。风险包括首次建索引成本、额外空间和写入维护。同步规范、系统地图及审查记录。命令为 `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'ReadingBlockCascadeTests|ReadingStructureBuildTests|appDatabaseCurrentSchemaVersionAndPersistentPragmas|manifestSchemaVersionFollowsDatabaseHead'`。性能复测单设 LANGOTRACE_CASCADE_BENCHMARK=1。全量验证按用户节省 CI 要求交远端按范围执行。

## 结果与独立反例

堆叠于 #159 的 b2a7aa8e 后复验。v40 新库与升级库均复现 SCAN reading_sentences。v41 单列索引让实际 DELETE 查询计划命中子键。升级保留其他空间和空 block_id 的行。索引同名冲突会回滚，清除冲突后可重试。

初版在 4 个模拟早期媒体迁移的测试上失败。它们登记了阅读迁移标识但从未建阅读表。只有文档、段落、句子三张表全部不存在时才跳过。另造缺句子表的异常库，验证升级会报告错误。没有放宽外键或绕过当前阅读库的迁移失败。

在上述命令的 filter 加入 MediaArtifactPhotoMigrationTests、AppDatabaseReadingMigrationTests 和 LocalExportServiceReadingTests，启用基准后通过 38 项，无跳过。测试库为本机 Debug 内存 SQLite，目标文档 400 段，另一空间留存 30000 句。每组 6 次舍弃首轮后取中位数。清理按原顺序执行三条 DELETE，再回滚以复用同一数据。完整编辑在同一数据库交替切换有无索引，包含正文更新、结构重建和提交。清理从 501.26 ms 到 0.973 ms，完整编辑从 563.79 ms 到 73.01 ms。独立第二次测量与初测方向一致。升级用时 7.22 ms，页容量增加 401408 字节。合成短 ID 影响存储开销，真实 UUID、文件库、不同句子分布和磁盘延迟待设备测量。结论只限本样本。

本机 macOS arm64 Debug 验证使用独立 DerivedData、临时 bundle ID、关闭签名，以及仓库内隔离的 HOME 和 CFFIXED_USER_HOME。新库启动与同库重启均检测到该进程的 900 × 450 普通窗口，确认 v41 迁移标识、索引存在、空语言空间和 SQLite quick_check 结果为 ok。仅屏幕内窗口过滤未取得结果，改用所有空间的窗口列表按 PID 与图层核对。未验证窗口在前台、签名沙盒权限、已积累的用户库或人工交互。验证后已移除临时应用和库。

## 第二轮自审核

完整保存仍需要约 73 ms。现有 rebuildStructure 在每段和每句通过 db.execute 重新编译固定 INSERT，且大型文档内部没有取消检查。复用同一变更范围和基准，在 ReadingStructureBuildTests 先复现重建中途取消仍继续写入的情况。每次重建局部准备两条 SQL 并复用，避免在长寿命连接缓存最后一段私人正文。保留 ID 顺序、版本、UTF-16 坐标、索引触发器和原子事务。复测首轮命令并检查失败后重试。仍不保证解析一个超长段落时可以即时取消。

先复现取消后正文仍被覆盖、重试因版本变化而失败。修复后每次重建局部复用两条 INSERT，解析前、段落和句子边界以及结束时检查任务取消。复测含基准的 39 项通过。复用后无索引和有索引完整编辑中位数分别为 542.17 ms 和 27.88 ms。与首轮尚未复用且无索引的 563.79 ms 相比，完整编辑约快 20 倍。单独以 `ReadingStructureBuildTests|LocalExportServiceReadingTests|ReadingProgressAndFavoriteTests` 复核 32 项通过，覆盖跨行重绑、CRLF、组合字符、表情符号、句子哈希、取消回滚及重试。macOS 启动检查对应首轮快照。
