# 阅读库入口的有效空间边界

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 目标与范围

基于 #184 `4b65c76d`，继续采用 TDD、本机聚焦测试和小 PR。对照 ADR-004、ADR-005、规范 007、009、阅读实现地图和软删除规则。检查阅读库列表、分页、正文读取、导入、编辑和生命周期写入是否在同一数据库事务核对有效语言空间。保留回收站在有效空间中的既有语义。单条按 ID 的阅读内容仍必须要求父空间有效。

## 复现与自审核

1. 在活跃空间导入阅读文档，使用真实 ID 加空字符后缀读取列表、分页和正文。再软删除空间，检查列表、回收站、分页、正文、收藏、进度、删除和恢复写入。旧文档行保留但不可从失效空间访问。
2. 直接导入到软删除或不存在空间必须在写事务开始时拒绝，不能先建结构、搜索索引和生命周期行。跨空间的文档 ID 不得被另一空间读取或写入。
3. 统一复用 Data 包已有 `Database.hasActiveLanguageSpace`，避免每个阅读入口自定义检查。检查异步取消和文档损坏边界不被改变。阅读导出另有明确空间参数，本轮只做列表和正文回归。

## TDD 落点与验证

先在 `Packages/LangoTraceData/Tests/LangoTraceDataTests/Reading/ReadingLibrarySpaceBoundaryTests.swift` 写失败用例。聚焦命令为 `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'ReadingLibrarySpaceBoundaryTests|GRDBReadingLibraryRepositoryTests|GRDBReadingDeletedLibraryRepositoryTests|ReadingProgressAndFavoriteTests|ReadingExplanationCacheRepositoryTests|ReadingBlockCascadeTests|ReadingStructureBuildTests'`。完成后运行 SwiftFormat、SwiftLint、iOS SDK 语法解析和文档检查。未授权触发 CI，不跑全量验证。


## 实施与验证结果

阅读库列表、回收站列表、两种分页、正文读取、导入文档、编辑、收藏、删除、恢复、阅读进度、导入批次和 AI 解释的文档归属都在同一数据库连接检查有效空间。带空字符的空间 ID 在绑定前拒绝。导入 item 和 complete batch 额外核对 batch_id 与空间一致。阅读文档超过文件长度规则，查询辅助函数移入独立源文件，未改变 SQL 语义。

首轮 2 个 TDD 用例共 13 处失败。修正后阅读聚焦 70 项在 8 个 suite 全部通过。SwiftFormat 3 个文件通过，SwiftLint 无错误，生产文件通过 iOS SDK 语法解析。未跑 CI、全量验证或 App 构建。
