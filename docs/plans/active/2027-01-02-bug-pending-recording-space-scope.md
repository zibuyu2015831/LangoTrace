# Pending practice recording cleanup space boundary

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

- Branch: `fix/pending-recording-space-scope`
- Base: `fix/practice-session-space-scope`

## 目标与范围

让全局暂存清理只保留有效语言空间中、未软删除练习会话的 pending 练习录音。空间或会话失效后不再保护其暂存文件，允许清理回收孤立文件，底层历史行仍由独立维护流程处理。

## 方案自审核

- TDD 先行：增加已删除空间 pending 录音不再进入暂存保护集合的用例。
- 通过 `practice_recordings.language_space_id`、`practice_sessions.language_space_id`、`practice_sessions.soft_deleted_at` 和 `language_spaces.deleted_at` 的 JOIN 复用现有空间边界。
- 不新增迁移，不改变练习录音 schema 或文件命名。
- 聚焦验证：`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactRepositoryTests/pendingPracticeRecordingIDs|LocalMediaArtifactStoreTests'`。
- 额外验证：SwiftFormat、SwiftLint、iOS SDK 语法解析和 `scripts/check-docs.sh`。
- 不运行 CI、全量验证或 App 构建，以节省 CI 和本机资源。

## 实施与验证

状态：In progress

最终代码快照：`01fce4d7191297403b891a9a6c1c76be74f5f895`

实现后更新媒体资产规范、专项审查索引、专项审查及交接文档，记录最终代码快照与聚焦测试结果。

## 剩余风险

暂存清理仍依赖文件系统时间和 staging 文件名解析。历史练习数据保留在本地，后续导出和同步边界仍需独立审查。
