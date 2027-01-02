# Media artifact language-space boundary

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

- Branch: `fix/media-artifact-space-scope`
- Base: `fix/photo-attachment-space-scope`

## 目标与范围

让 TTS 媒体 artifact 的 reservation、ready lookup、清理和失效操作服从有效语言空间。练习录音继续使用既有会话与空间校验，不改变录音发布契约。

## 方案自审核

- TDD 先行：增加已删除空间的 TTS reservation、lookup、cleanup 和 invalidation 用例，并保留有效空间缓存命中行为。
- 复用同一数据库连接的 `hasActiveLanguageSpace` seam。失效空间的写操作拒绝或短路，lookup 返回 miss，cleanup 返回空集合。
- 不改变 artifact schema、文件策略或媒体清理类型白名单。
- 聚焦验证：`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactRepositoryTests|MediaCleanupBoundaryTests|LocalMediaArtifactStoreTests'`。
- 额外验证：SwiftFormat、SwiftLint、iOS SDK 语法解析和 `scripts/check-docs.sh`。
- 不运行 CI、全量验证或 App 构建，以节省 CI 和本机磁盘。

## 实施与验证

实现后更新媒体实现地图、专项审查和交接文档，记录最终代码快照与聚焦测试结果。

## 剩余风险

真实 TTS Provider、文件 move 失败补偿和低磁盘清理仍需人工验证。此切片不改变网络请求、语音合成或附件导出能力。
