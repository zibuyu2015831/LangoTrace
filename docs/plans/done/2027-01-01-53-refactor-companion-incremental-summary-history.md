# 语伴滚动摘要增量读取

状态：Verified
自审核状态：Reviewed
类型：refactor
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录与问题

用户授权持续推进性能优化，基于 #82。#79 解决首屏读取问题。App 每次需要折叠摘要时仍会读取全部会话，再以水位排除已经摘要的消息。万条会话即使只需折叠两条也会重复物化整段历史。依据 AppEnvironment+Companion.loadCompanionSendState 和 foldCompanionSummaryIfNeeded。遵守 ADR-008、规范 005、007、008，沿用已有索引、摘要规则和脱敏流程。

## 严格自审核、范围与验证

- PERF-2 依靠 (thread_id, sequence) 直接读取严格大于水位的消息。无水位时保留首轮全历史，完整提取、短会话最近 20 条、阈值 24 条和最近 12 条原文不变。旧逻辑先去掉最近 12 条再过滤已覆盖前缀，和先排除前缀再去掉最近 12 条等价。须同时验证尾部不足 12 条及恰好 12 条。
- 不修改摘要内容、模型、schema 或同步。测试先在 GRDBCompanionRepositoryTests 的 10000 条合成样本上验证边界和隔离，App 内存库验证实际组装。针对性运行 LANGOTRACE_CHAT_BENCHMARK=1 swift test --package-path Packages/LangoTraceData --jobs 2 --filter 'GRDBCompanionRepositoryTests|CompanionRollingSummary'。本地只对比查询和映射中位耗时。App 由远端验证。同步系统地图及手册。
- 风险为摘要失效和多窗口并发。摘要读和历史读应在同一数据库快照内。已有跨网络等待的并发写入单独评估。无首次大历史摘要成本或网络提速承诺。

## 实施与独立检查

- 先用缺少 replyHistory 的测试编译红灯，历史读取移至独立扩展。摘要、计数和消息共用单个 GRDB 快照，调用者提供折叠判断，维持 AI 包负责策略。处理提取表达共用行映射函数的访问级别后，GRDBCompanionRepositoryTests、CompanionRollingSummary、CompanionRefluxMigrationAndRepositoryTests 聚焦 34 项通过。
- 万条合成短消息、内存库、Debug、7 次中位数，读取和映射完整历史 63.11725 ms，已有摘要时包含计数、读取摘要与 14 条未覆盖消息 0.340625 ms，约 185 倍。分页同轮 0.445875 ms。结果仅反映该样本本地数据库路径，不包括凭证、网络、推理、渲染。计数仍与行数相关。
- 对抗检查覆盖水位前后边界、尾部剩余 0、11、12、14 条、其他会话、清空、删除水位消息后恢复未覆盖前缀。追加用例后聚焦 8 项通过。App 装配断言 52 条中已覆盖序号 37 时仅读 38 至 51。语法及格式检查通过，App 测试走 PR CI。
- 系统地图和回归手册已检查更新。无新增外发类别、迁移、索引或数据所有权变化，专项复核见本方案。网络请求返回前在其他窗口修改会话的风险需核对写入条件。
