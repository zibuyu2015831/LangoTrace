# 照片附件的有效空间边界

- 审查类型：专项审查
- 日期：2027-01-02
- 代码快照：`346da09969b97013253243b20af3738d03fbe3e9`
- 状态：Verified

## 1. 触发原因

照片附件仓储按 `entry_id` 直接读取和更新，插入只依赖单列外键。已删除空间的附件仍可被读取，跨空间的 entry 与 space 组合也可能写入。`PhotoImportPipeline` 还绕过仓储直接写入媒体和附件表。

## 2. 审查范围

`GRDBEntryPhotoAttachmentRepository` 的插入、列表、显示路径、缩略图更新，`PhotoImportPipeline` 的 staging 前置校验和 metadata 写事务，以及照片清理后的路径回退行为。

## 3. 结论摘要

仓储现在在同一数据库连接核对有效空间、entry 归属和原图 artifact 归属。读取和路径查询通过 entry 与 language space 的有效 JOIN 过滤失效行。缩略图更新只允许有效附件。流水线在 staging 前和写事务内双重核对 scope，阻止直接 SQL 绕过。

## 4. 对抗检查

先加入跨空间、已删除空间、空字符 ID 和流水线绕过用例。原实现出现外键错误、跨空间写入、失效空间读取和文件已落盘后才失败。修复后照片附件与导入聚焦共 16 项全部通过。

## 5. 验证

`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'PhotoAttachmentRepositoryTests|PhotoImportPipelineTests'` 通过。SwiftFormat 通过，SwiftLint 对生产文件无错误，生产文件通过 iOS SDK 语法解析。未运行 CI、全量验证或 App 构建。

## 6. 剩余风险

真实照片选择器取消、文件系统低空间、并发删除空间和多窗口旧记录仍需三端人工回归。此切片不增加照片导出、同步、拍摄或 OCR。
