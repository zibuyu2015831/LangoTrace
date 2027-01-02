# 阅读解释缓存的有效空间边界

- 审查类型：专项审查
- 日期：2027-01-02
- 代码快照：`2424566dab2120a1431b7e6082b00e4b1b1aae9c`
- 状态：Verified

## 1. 触发原因

`GRDBReadingExplanationCacheRepository` 保存了 `spaceID`，但按锚点、句子和句子标记读取没有 JOIN 文档与语言空间。已删除空间的解释结果仍可命中，插入和过期清理也没有核对空间生命周期。

## 2. 审查范围

缓存插入、source anchor lookup、sentence lookup、已解释句子集合、按 ID 删除和按 revision 清理。主阅读文档的软删除和恢复语义保持不变。

## 3. 结论摘要

插入在同一写事务核对 `reading_documents.space_id`、文档状态和活动语言空间。所有读取通过 active document/language-space JOIN 过滤。删除和过期清理使用同样的有效归属 EXISTS 条件，失效空间只保留不可见的可重建行。

## 4. 对抗检查

先加入已删除空间的插入、读取和清理用例。原实现仍能命中旧缓存、接受新缓存并删除失效空间的行。修复后解释缓存、阅读库和空间边界聚焦共 37 项全部通过。

## 5. 验证

`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'ReadingExplanationCacheRepositoryTests|ReadingLibrarySpaceBoundaryTests|GRDBReadingLibraryRepositoryTests'` 通过。SwiftFormat 通过，SwiftLint 对生产文件无错误，生产文件通过 iOS SDK 语法解析。未运行 CI、全量验证或 App 构建。

## 6. 剩余风险

真机阅读窗口在空间删除后的刷新、取消和缓存重建时序仍需人工回归。此切片不改变 AI 请求、缓存版本或阅读主数据恢复流程。
