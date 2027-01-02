# 阅读库入口的有效空间边界

- 审查类型：专项审查
- 日期：2027-01-02
- 启动时间：2027-01-02
- 代码快照：`d85d72f01d395e7639386588b2d5a9b82115b1c0`
- 状态：Verified

## 1. 触发原因

阅读库列表和正文读取直接按 space_id 查询。软删除空间仍保留子行，异常空间 ID 可能按 C 字符串前缀命中。

## 2. 审查范围

阅读列表、回收站、分页、正文、导入文档、导入批次、编辑、收藏、删除、恢复、阅读进度和 AI 解释记录。保留有效空间中的回收站语义。

## 3. 相关源码与测试

GRDBReadingLibraryRepository、ActiveLanguageSpace、ReadingLibraryQuerySupport、ReadingLibrarySpaceBoundaryTests 以及既有阅读仓储和结构测试。

## 4. 结论摘要

所有读取和写入在数据库连接内核对有效语言空间。导入 item 和 complete batch 还核对 batch_id 与空间一致。文档操作共享 requireDocumentRow。异常空间直接返回空或 notFound，不创建阅读结构、搜索索引或生命周期事件。查询辅助函数从大文件移出以满足 SwiftLint 文件长度规则。

## 5. 对抗检查

首轮两个测试共 13 处失败。补充了异常 ID、已软删除空间、跨空间正文、导入批次和写入入口。70 项阅读聚焦测试通过。

## 6. 验证

SwiftFormat 通过，SwiftLint 无错误，生产文件通过 iOS SDK 语法解析。未运行 CI、全量验证或 App 构建。

## 7. 剩余风险

需在真机验证空间删除时正在导入的批次、阅读窗口刷新和文件选择取消。未量化失效空间短路对大文档导入内存峰值的影响。
