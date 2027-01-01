# 返回练习首页时刷新可练内容

状态：Verified
类型：bug
自审核状态：Reviewed
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

本轮授权继续开发、界面判断与定向测试。依赖 #40 的卡片数据，单独提交便于复核。

## 严格方案自审核记录

1. 依据独立产品审计和界面评审，缺材料或零句的卡片可点击却没有练习内容，有进度还会显示待练习。沿用规范 002、003、006、010、013，保留原生卡片和语伴入口。列表仅展示带句子的当前记录，空状态引导生成学习材料，卡片与 VoiceOver 共用进度。
2. 反例包括重分析后句子引用被置空、错位索引、删除的文本作答、同一句多种练习。合并同步和异步查询，按当前句子匹配，缺 ID 时要求位置和文本一致。维持 #40 的问题句定义，回译不判错。无迁移，架构备忘录中的回译约束仍由写入端执行。
3. 仅在列表出现时异步刷新进度，不重载所有正文和分析。旧任务取消、投影代次改变或读取失败时保留新快照。保持时间线筛选和各模式续练的既有独立语义。
4. 先在 GRDBPracticeReadinessTests、PracticeRouteSeedTests 和 LearningContentStoreTests 复现反例，再运行 swift test --package-path Packages/LangoTraceData --filter 'GRDBPracticeReadinessTests|LearningContentProjectionReaderTests' 及对应 UI 过滤测试，执行 SwiftLint、SwiftFormat 与文档检查。完整应用构建交给 PR。剩余风险是未手动验证真机导航与 VoiceOver。

## 验证与性能记录

- 缺少当前句子匹配的进度查询先出现误计，修复后 Data 定向测试含基准共 19 项通过，UI 59 项通过。额外覆盖已失效录音、软删作答、读取错误、刷新保留选择与删除后的列表缓存失效。
- 在本机 Debug、内存 GRDB 中运行 `LANGOTRACE_BENCHMARK_PROGRESS=1 swift test --package-path Packages/LangoTraceData --filter benchmarkProgressRefresh`，预热一次，取七次中位数。1,000 条记录、5,000 句、100 次练习时完整快照 19.82 ms，仅刷新进度 0.77 ms。两种读取结果一致。
- 加设 `LANGOTRACE_BENCHMARK_PROGRESS_DENSE=1` 切换成 1,000 个听写会话各 5 次无差异作答。开发版查询的 EXPLAIN 显示按语言空间与练习类型反复查找作答。把类型条件移至外层会话后，进度读取中位数由 233.86 ms 降到 3.63 ms。此数据用于定位开发中引入的查询性能风险，未测整机体验。默认 CI 不运行计时基准。

## 合并验证

[PR #43](https://github.com/zibuyu2015831/LangoTrace/pull/43) 已合并，[Build & Test](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53072895006) 通过。
