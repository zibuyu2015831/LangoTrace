# Practice session language-space boundary

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

- Branch: `fix/practice-session-space-scope`
- Base: `fix/media-artifact-space-scope`

## 目标与范围

让练习会话读取、录音序号、可用录音、听写和回译作答都核对所属语言空间仍然有效。空间失效后隐藏练习投影，保留底层历史记录，不改变条目删除后仍可读取会话快照的既有语义。

## 方案自审核

- TDD 先行：增加已删除空间会话读取、录音准备和文本作答隐藏用例。
- 通过 `practice_sessions.language_space_id`、`practice_text_attempts.language_space_id`、`practice_recordings.language_space_id` 和 `language_spaces.deleted_at` 的 JOIN 复用现有空间边界。
- 不新增迁移，不改变练习快照、录音或作答 schema。
- 聚焦验证：`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'GRDBPracticeRepositoryTests|PracticeTextAttemptRepositoryTests|RecordingCommitTests'`。
- 额外验证：SwiftFormat、SwiftLint、iOS SDK 语法解析和 `scripts/check-docs.sh`。
- 不运行 CI、全量验证或 App 构建，以节省 CI 和本机资源。

## 实施与验证

状态：Implemented

最终代码快照：`c00b1225f5224724db9cd27b4fc2d429bb17af9b`

已更新练习数据规范、专项审查索引、专项审查及交接文档，记录最终代码快照与聚焦测试结果。

## 剩余风险

空间删除后的练习窗口刷新和取消时序仍需人工回归。历史练习数据保留在本地，后续导出和同步边界仍需独立审查。
