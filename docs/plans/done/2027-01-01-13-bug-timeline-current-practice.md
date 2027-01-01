# 时间线待练习只认当前材料

状态：Verified
类型：bug
自审核状态：Reviewed
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

按用户本轮分支开发和定向验证授权执行。依赖 #43 当前句子匹配，独立提交。

## 严格方案自审核记录

1. 按存储规范 007、练习规范 013 §7 和架构备忘录的软删除边界，审查发现仓库和异步投影各有一份只匹配 entry_id 的 EXISTS。换材料、重分析和软删会话可能隐藏待练记录。共享只读 SQL，保留事务边界和取消检查，不修改历史会话、媒体、迁移或同步。
2. 反向核查完成录音和可播放性的区别。引用仍在而文件失效应保持完成，听写和回译不改变时间线跟读筛选。材料缺失不入字典，存在但未练为 false。沿用 #43 句子定位规则，不复用跨模式进度计数。
3. 先在 GRDBPracticeReadinessTests 对同步读取与异步投影写失败用例，再运行 swift test --package-path Packages/LangoTraceData --filter 'GRDBPracticeReadinessTests|LearningContentProjectionReaderTests|GRDBPracticeRepositoryTests'。补做 SwiftFormat、SwiftLint、文档检查，由 PR 验证受影响的包及应用。剩余风险为真机超大库延迟未测。

## 验证记录

两条读取路径在旧材料、删除、错模式、替换句子下共出现 8 次错误判定。修复后新增跨空间、直接 ID、失效媒体反例，18 项定向测试通过。启用稠密基准时完整快照 21.80 ms、仅进度 3.30 ms（同 #43 条件），两者进度一致。SwiftFormat、SwiftLint 和文档检查通过。专项核对规范 013 和数据库外键，不改变写入策略。

## 合并验证

[PR #45](https://github.com/zibuyu2015831/LangoTrace/pull/45) 已合并，[Build & Test](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53072945064) 通过。
