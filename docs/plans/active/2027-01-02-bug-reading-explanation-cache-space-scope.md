# Reading explanation cache language-space boundary

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

- Branch: `fix/reading-explanation-cache-space-scope`
- Base: `fix/media-artifact-space-scope`

## 目标与范围

让阅读解释缓存的插入、按锚点或句子读取、句子标记读取、删除和过期清理都核对文档与有效语言空间归属。缓存仍是可重建派生数据，空间失效时不改变主阅读文档生命周期。

## 方案自审核

- TDD 先行：增加已删除空间缓存的插入拒绝、读取隐藏和清理短路用例。
- 通过 `reading_documents.space_id` 和 `language_spaces.deleted_at` 的同事务 JOIN / EXISTS 复用现有空间边界。
- 不新增迁移，不改变缓存 JSON schema、版本或解码容错。
- 聚焦验证：`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'ReadingExplanationCacheRepositoryTests|ReadingLibrarySpaceBoundaryTests|GRDBReadingLibraryRepositoryTests'`。
- 额外验证：SwiftFormat、SwiftLint、iOS SDK 语法解析和 `scripts/check-docs.sh`。
- 不运行 CI、全量验证或 App 构建，以节省 CI 和本机资源。

## 实施与验证

实现后更新阅读规范、媒体和阅读审查索引、专项审查及交接文档，记录最终代码快照与聚焦测试结果。

## 剩余风险

缓存清理仍不负责恢复已删除空间的主文档。真机阅读窗口在空间删除后的刷新和取消时序仍需人工回归。
