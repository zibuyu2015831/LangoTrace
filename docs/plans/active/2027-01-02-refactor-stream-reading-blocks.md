# 阅读结构按段构建与取消

状态：Implemented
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

## 专项核对和复现

代码快照 `268944b5c8dddd35094ef328f2bb9dc1d4242cd4`，[PR #167](https://github.com/zibuyu2015831/LangoTrace/pull/167)。两条路径共用段识别。扫描按 64 KiB 检查取消，只在 LF、CRLF 或单独 CR 处断行。数据层跳过行内格式和纯文本拼接并逐块写入原事务，保留段类型、UTF-16 范围、句子全局序号、正文版本及失败回滚。单个代码围栏、行、切句与全文索引仍可能较大。初次解码和单次系统调用没有中途停止的保证。

- 上述 Core 过滤加 `LANGOTRACE_READING_BLOCK_SAMPLE=1` 通过 25 项。Data 使用相同开关通过 17 项、另跳过两个独立迁移基准。UI 单测 `ReadingMarkdownBlockRendererTests` 通过 4 项、另跳过渲染基准。随后抽出单行分类函数，复测 Core 11 项、Data 14 项通过，均属先前范围。
- 独立比较时临时引入 c52ef7f6 的原解析器，固定种子生成 1200 组多语言与混合标记样本，以及 35 组跨扫描边界样本。对比完整展示结果、纯文本字节、各段类型、文本字节、原文范围和顺序，全部一致。已移除临时副本。保留围栏、Unicode、跨界 CRLF、长行末尾标记、任务取消和访问者失败用例。
- 六个 Swift 文件通过 SwiftFormat。 SwiftLint 有 18 条长度、复杂度或换行警告，无错误。未改 schema、导出格式和权限。组合检查不等同于设备启动。

独立运行 `LANGOTRACE_READING_BLOCK_SAMPLE=1 swift test --package-path Packages/LangoTraceCore --jobs 2 --no-parallel --filter ReadingBlockStreamTests.measure` 与 `LANGOTRACE_READING_BLOCK_SAMPLE=1 swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter ReadingStructureBuildTests.measureLongImport`。本机 macOS Debug，四次去首取中位数。原版本以相同输入对完整 parse 返回的 blocks 累加 UTF-8 长度，新版本在存储回调累加，均排除 SQL。单段为 1 MiB 英文无行内标记，短行为 10000 行带粗体和中文的 CRLF 标题。

| 阶段 | 旧版 | 优化后 |
| --- | --- | --- |
| 单段写库前分段 | 113.54 ms | 0.057–0.059 ms |
| 单段完整 Markdown 解析 | 113.98 ms | 0.107–0.110 ms |
| 万行写库前分段 | 39.14 ms | 8.14–8.35 ms |
| 万行完整 Markdown 解析 | 40.29 ms | 31.19–31.59 ms |
| 单段内存库完整导入 | 214.93 ms | 96.68–98.55 ms |

完整导入含计词、正文落库、结构与索引，排除建库及回读断言。以上均为合成数据，不能作为所有文本或设备提速倍数。
