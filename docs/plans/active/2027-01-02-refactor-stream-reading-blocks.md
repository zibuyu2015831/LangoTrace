# 阅读结构按段构建与取消

状态：In Progress
自审核状态：Reviewed
类型：refactor
创建日期：2027-01-02
最后更新日期：2027-01-02

## 授权和范围

用户授权自主架构改进、小步分支、测试驱动与本地聚焦验证。本次基于 #166 `c52ef7f6`。核对存储规范 007、阅读域规范 012、测试规范 009、存储 workflow、E10 备忘录、阅读参考映射和 v41 重建方案。保留原正文、持久化结构、Grapheme 与 UTF-16 范围、版本、权限、离线边界及写事务。界面要求完整 Markdown 和 inline runs。写库只用段类型、内容和来源范围。

## 实现前自审核

现有 rebuildStructure 先对整个字符串 split，再逐行数 Character、从行首重走到行末、创建格式标记和全篇纯文本。此时无法中途取消。大文件转换为大量短行也会一次性持有全部块。用同一套段识别规则逐个输出，供展示路径收集和数据路径消费。禁止另写一套数据层语法。行扫描只在原文的 LF、CRLF 与 CR 断开，保留其他 Unicode 分隔符和原 UTF-16 位置。按固定长度检查取消，允许上游消费失败立即传播。代码围栏、未闭合围栏、行末空行、HTML 回退和组合字符需保留旧结果。应用仍以同一写事务重建，出错或取消整体回滚。单个段落、Foundation 切句以及词数统计的延迟分别衡量，避免把某一步优化外推到整次导入。

## TDD 与验证

先由 Core ReadingBlockStreamTests 度量旧版词数统计、Markdown 和切句路径，对照长单行与短行。补充固定旧输出和失败用例，验证同一渲染语义、UTF-16 位置、边界取消与写入失败。Data 复用 ReadingStructureBuildTests 的回滚、重试、复用语句与额外边界数据。使用 `swift test --package-path Packages/LangoTraceCore --jobs 2 --no-parallel --filter 'ReadingBlockStreamTests|ReadingMarkdownRenderingTests|ReadingTextSegmentationTests|ReadingWordCountTests'`，Data 使用 `ReadingStructureBuildTests|LocalExportServiceReadingTests|ReadingBlockCascadeTests`。性能测试默认关闭。独立复查原输出和取消时序，核对 SwiftFormat、SwiftLint、文档和本地组合。无 schema 或文件格式变化，专项检查写入本方案，最终主干保留 Build & Test。本分支不触发 CI。

## 第一轮基准和对抗修订

旧解析入口用测试适配层复现超长行在取消前已交付、取消后继续处理，合计七处失败。旧输出固定用例通过。1 MiB 单段计词约 91 ms，完整 Markdown 约 114 ms，切句约 2.5 ms。按段消费后完整内存库导入从约 215 降至 97 ms。新展示路径仍耗时约 64 ms，因为纯 ASCII 长段也做四遍规范匹配。对长 ASCII 且不含任何受支持的行内起始标记时跳过搜索，非 ASCII 保留规范等价查找。用旧解析器独立比对边界及合成样本后再收口。计词仍是写入侧主要成本，单独优化并验证。
