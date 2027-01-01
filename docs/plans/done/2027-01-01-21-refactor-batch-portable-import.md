# 批量导入的语句复用和提前取消

状态：Verified
类型：refactor
自审核状态：Reviewed
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

依据用户整体评估与性能优化授权。检查规范 007、009、ADR-005 和 2026-06-18 导出备忘录。保持 v1 和完整性校验，不扩展备份范围，不变更 schema。

## 严格方案自审核记录

1. GRDBLocalExportService 在同一写事务内为每条记录与记忆调用 Database.execute，重复准备相同 SQL。仅在当前事务内复用两条 Statement。避免跨连接缓存和拼接 SQL，继续以 changesCount 在每次执行后计数。对照新库导入与全重复两种负载，若无可测收益则放弃优化。
2. 取消检查目前在解码与完整性校验之后。用已取消任务及损坏输入证明优先中止，避免无用工作。独立反查同 ID 混合、可空外键、时间精度、故障中断、空集合与跨空间关联。持续遵守主数据范围、本地处理和单事务回滚。无法中断 Foundation 正在进行的一次同步解码。
3. 在 LocalExportServiceTests 先运行红灯与基线。swift test --package-path Packages/LangoTraceData --filter LocalExportServiceTests。可选 LANGOTRACE_IMPORT_BENCHMARK=1 仅测合成数据，不设易抖动时间断言。检查格式、文档与 PR 定向验证，App 由 CI 策略决定。

## 验证记录

已取消的任务在两条路径原先均报 malformed。优化后 18 项通过，覆盖空包、混合冲突、不覆盖、空关联交替绑定、保留小数时间、写入故障回滚和跨空间保护。单包 debug、内存库、2,000 条记录和 2,000 条记忆、含解析与校验不计建库、7 次中位数。新库从 415.46 ms 降至 87.12 ms（4.77 倍），全重复从 400.45 ms 降至 70.89 ms（5.65 倍）。追加空包测试后复测 85.93 和 69.96 ms。仅适用于这组本机合成数据。

## 独立反查补充

复核整包与流式写入时发现数据库的默认字节排序和 v1 规定的 Swift 字符串排序可能不同。外部导入允许非 ASCII ID。先构造含组合字符的合法记录和记忆，分别经导入和两种导出测试往返。如果首轮失败，使用 GRDB 内置的 Swift 字符串排序，仅调整流式扫描顺序，不改变包版本、用户可见顺序、校验规则和表结构。代价为流式扫描时需排序，核实后通过同一数据包测试。

流式回环红灯为 checksumMismatch。改为 GRDB 内置 swiftCompare 后 19 项全部通过。SwiftLint 仍有既有 InvalidComponent 枚举测试的复杂度提示，无错误。

## 合并与验证

[PR #51](https://github.com/zibuyu2015831/LangoTrace/pull/51) 已合并，[Build & Test](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53079327184) 通过。
