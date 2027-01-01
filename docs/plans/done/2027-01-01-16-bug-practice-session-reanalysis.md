# 重新分析后恢复相同句子的练习会话

状态：Verified
类型：bug
自审核状态：Reviewed
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

按本轮整体评估、分支开发和定向验证授权执行。覆盖练习规范 013、数据规范 007 和学习内容实现地图，采纳架构备忘录中回译差异字段必须为空的写入边界，保留本地历史与录音策略。

## 严格方案自审核记录

1. 重新分析会删除并重建句子行。外键置空后卡片和时间线按位置及目标句匹配，续练查询却排除空引用，重新进入还会新建会话。共用当前句子匹配及完成判据，在同一写事务中验证当前空间、记录、材料和句子，恢复原会话时只重新关联句子引用。保留原录音、作答、时间和快照，无迁移。
2. 反例包括同位置新目标、原 ID 被重复使用、软删、跨空间、错练习方式及多次重分析。已有精确关联优先。作答不能冒用其他会话的空间或练习方式。历史仍可按会话 ID 回读，不得自动把不同文本当成同一道题。
3. 先在 PracticeTextAttemptRepositoryTests 和 GRDBPracticeRepositoryTests 复现，运行 swift test --package-path Packages/LangoTraceData --filter 'GRDBPracticeRepositoryTests|PracticeTextAttemptRepositoryTests|GRDBPracticeReadinessTests|LearningContentProjectionReaderTests'，再做格式、文档和反向检查。依赖包与 App 交给 PR。未实测设备录音和多窗口竞争。

## 验证记录

重新分析两次、复用新 ID 改写原文、跨空间和已删记录进入、作答归属错误等场景先出现 12 个失败断言。修复后，独立加入跟读录音恢复与软删隔离反例，4 套 31 项定向测试通过（含稠密基准，进度读取 3.35 ms）。SwiftLint 和 SwiftFormat 无阻断错误。对照 2026-05-26 练习录音备忘录，不迁移快照或媒体所有权，未改变外发策略。规范 013 已同步更新。

## 合并与验证

[PR #48](https://github.com/zibuyu2015831/LangoTrace/pull/48) 已合并，[Build & Test](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53076769145) 通过。
