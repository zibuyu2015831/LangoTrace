# Pending 练习录音与恢复资格边界

- 审查类型：专项审查
- 日期：2027-01-02
- 代码快照：`f005fa09bdd3a689f87016a13db85aecfc15640f`
- 状态：Verified

## 1. 触发原因

中断录音恢复器只接受仍属于有效语言空间、未删除记录、current 学习材料和未软删除会话的 pending 预约。全局 staging 清理的保护查询只检查会话和空间，已删除记录或旧材料的预约仍会保护无法恢复的文件。

## 2. 审查范围

`pendingPracticeRecordingIDs()` 的保护集合，以及它对全局 staging 清理的影响。查询条件与 `PracticeRecordingRecovery.candidates` 的归属和生命周期条件保持一致。

## 3. 结论摘要

pending ID 查询现在 JOIN practice session、language space、current learning material 和 entry，并要求所有归属有效。删除记录或切换旧材料后，预约不再阻止 staging 文件回收。

## 4. 对抗检查

先加入删除 entry 和设置材料非 current 的回归用例。原实现仍返回 pending ID，修复后媒体仓储和本地媒体 facade 相关 35 项测试全部通过。

## 5. 验证

`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactRepositoryTests|LocalMediaArtifactStoreTests'` 通过。SwiftLint 对生产和测试文件无错误，iOS SDK 语法解析和 `scripts/check-docs.sh` 通过。未运行 CI、全量验证或 App 构建。

## 6. 剩余风险

暂存清理仍依赖文件系统时间和 staging 文件名解析。真机低磁盘空间、应用中断和空间删除同时发生时仍需人工回归。
