# 媒体派生资产的有效空间边界

- 审查类型：专项审查
- 日期：2027-01-02
- 代码快照：`e466885520465e378071ec7f2765c7c3d07d520e`
- 状态：Verified

## 1. 触发原因

TTS 媒体仓储的 reservation、ready lookup、清理和批量失效只按 artifact 行过滤，没有检查父语言空间是否已软删除。已删除空间仍可能命中缓存，或继续创建、清理和失效媒体 metadata。

## 2. 审查范围

`GRDBMediaArtifactRepository` 的 TTS reservation、TTS/practice lookup、内部 active artifact 查询、空间限定的 cleanup 和 invalidation。练习录音保留原有 `PracticeRecordingPublication` 会话归属校验。

## 3. 结论摘要

TTS reservation、ready 标记和按 ID 的缓存维护在同一写事务要求有效空间。TTS 和练习录音 lookup 通过 active language-space JOIN 过滤失效行。空间限定的 cleanup 与 invalidation 在同一数据库连接检查有效空间，失效空间分别返回空集合或短路，不触碰历史 metadata。

## 4. 对抗检查

先加入已删除空间的 reservation、lookup、cleanup、invalidation、reservation 后 ready 以及按 ID maintenance 用例。原实现命中失效缓存、复用旧 reservation、返回清理候选、写入失效时间并在删除后继续标记 ready 或更新时间。修复后媒体仓储、清理和 facade 聚焦共 38 项全部通过。

## 5. 验证

`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactRepositoryTests|MediaCleanupBoundaryTests|LocalMediaArtifactStoreTests'` 通过。SwiftFormat 通过，SwiftLint 对生产文件无错误，生产文件通过 iOS SDK 语法解析。未运行 CI、全量验证或 App 构建。

## 6. 剩余风险

真实 TTS Provider、文件 move 失败补偿和低磁盘清理仍需人工验证。此切片不改变网络请求、语音合成或附件导出能力。
