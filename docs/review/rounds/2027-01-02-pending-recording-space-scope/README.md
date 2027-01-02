# Pending 练习录音的有效空间边界

- 审查类型：专项审查
- 日期：2027-01-02
- 代码快照：`01fce4d7191297403b891a9a6c1c76be74f5f895`
- 状态：Verified

## 1. 触发原因

全局 staging 清理通过 `pendingPracticeRecordingIDs()` 保留所有 pending 练习录音。已删除语言空间或已软删除练习会话的预约仍会保护对应的 staging 文件，造成无法回收的孤立文件。

## 2. 审查范围

pending 练习录音 ID 查询，以及它对全局媒体 staging 清理保护集合的影响。限定语言空间、归属或类型的清理路径保持原有不扫描共用 staging 的行为。

## 3. 结论摘要

pending ID 查询 JOIN `practice_sessions` 和 `language_spaces`，要求会话未软删除、空间未删除，同时保留未失效的 pending 录音。已删除空间或已软删除会话的预约不再阻止全局 staging 清理，底层数据库历史行仍由录音维护流程处理。

## 4. 对抗检查

先增加已删除空间和已软删除会话 pending 录音的回归用例。原实现仍返回这些录音 ID，修复后媒体仓储和本地媒体 facade 相关 34 项测试全部通过。

## 5. 验证

`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactRepositoryTests/pendingPracticeRecordingIDsIgnoreDeletedLanguageSpaces|MediaArtifactRepositoryTests|LocalMediaArtifactStoreTests'` 通过。SwiftLint 对生产和测试文件无错误，iOS SDK 语法解析和 `scripts/check-docs.sh` 通过。未运行 CI、全量验证或 App 构建。

## 6. 剩余风险

暂存清理仍依赖文件系统时间和 staging 文件名解析。真机低磁盘空间、应用中断和空间删除同时发生时仍需人工回归。
