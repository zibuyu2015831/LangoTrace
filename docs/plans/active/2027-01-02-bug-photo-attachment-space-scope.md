# Photo attachment language-space boundary

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

- Branch: `fix/photo-attachment-space-scope`
- Base: `fix/dictionary-lookup-space-scope`

## 目标与范围

让照片附件仓储的插入、读取、显示路径和缩略图更新都服从有效语言空间和记录归属边界。保持现有缩略图优先、原图回退、删除级联和路径去重行为。

## 方案自审核

- TDD 先行：增加缺失或已删除空间、跨空间 entry、异常 ID 和已删除 entry 的失败用例。
- 使用同一数据库连接检查活动空间和 entry 所属空间。无效读取返回空集合或 nil，写入抛出 `LanguageSpaceError.notFound`。
- 不改变媒体文件清理策略，也不新增迁移。
- 聚焦验证：`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'PhotoAttachmentRepositoryTests|PhotoImportPipelineTests'`。
- 额外验证：SwiftFormat、SwiftLint、iOS SDK 语法解析和 `scripts/check-docs.sh`。
- 不运行 CI、全量验证或 App 构建，以节省额度和本机资源。

## 实施与验证

实现后补充最终代码快照、专项审查和交接文档。当前状态已先登记，生产改动必须在失败测试后进行。

## 剩余风险

真实文件系统清理、照片选择器取消和多窗口旧记录仍需三端人工回归。此切片不增加拍照、OCR 或附件导出能力。
