# Pending practice recording recovery eligibility

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

- Branch: `fix/pending-recording-recovery-scope`
- Base: `fix/pending-recording-space-scope`

## 目标与范围

让全局暂存清理只保留恢复器实际能够重新核验的 pending 练习录音。记录、当前学习材料、语言空间或练习会话失效后不再保护其暂存文件，允许清理回收无法恢复的孤立文件。

## 方案自审核

- TDD 先行：增加已删除记录和非当前学习材料的 pending 录音不再进入暂存保护集合的用例。
- 通过复用 `PracticeRecordingRecovery.candidates` 的 entry、current learning material、practice session 和 language space JOIN 条件，确保清理保护与恢复资格一致。
- 不新增迁移，不改变练习录音 schema 或文件命名。
- 聚焦验证：`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactRepositoryTests/pendingPracticeRecordingIDs|LocalMediaArtifactStoreTests'`。
- 额外验证：SwiftFormat、SwiftLint、iOS SDK 语法解析和 `scripts/check-docs.sh`。
- 不运行 CI、全量验证或 App 构建，以节省 CI 和本机资源。

## 实施与验证

状态：Implemented

最终代码快照：`f005fa09bdd3a689f87016a13db85aecfc15640f`

已更新媒体资产规范、专项审查索引、专项审查及交接文档，记录最终代码快照与聚焦测试结果。

## 剩余风险

暂存清理仍依赖文件系统时间和 staging 文件名解析。历史练习数据保留在本地，后续导出和同步边界仍需独立审查。
