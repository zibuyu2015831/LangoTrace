# 阅读正文编辑时的外键查找成本

状态：In Progress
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
