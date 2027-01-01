# 阅读片段选句与 Unicode 高亮一致性

状态：Verified
类型：bug
自审核状态：Reviewed
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

依据本轮持续优化和分支测试授权。复核规范 005、007、009、012、架构备忘录 2026-06-06 分块选区及 2026-06-11 架构基础 Phase 3。依赖 #63 的上下文准备。现有阅读位置、手选片段与来源身份保持 Swift Character 口径，分句与结构表仍用 UTF-16。没有正文外发、权限、数据库迁移、同步或凭证变化。

## 严格方案自审核记录

1. 原生选区转换成 Swift Character 后直接和 NSString 分句 UTF-16 值比较。表情、分解音标、组合字符等可能使所属句错误，连带影响解释与朗读。画布也把整句高亮当作 Swift Character。保留存储单位，集中在匹配和显示边界转换。对用户选段只转换起点及必要时的中点，不能改变来源标识、段内位置或重新分句。
2. 拒绝负数、拆开的代理对、过期文本和越界高亮。比较首句、第二句开头、前缀含复合表情与分解字符、前后句、句间空白、无效范围、相同段位置重复文本。不得因换算失败自动选择另一句或发出 AI 和 TTS 请求。
3. 先在 ReadingSelectionContextTests 及 ReadingDocumentStoreSelectionTests 写失败用例。分别定向执行 swift test --package-path Packages/LangoTraceCore --jobs 3 --filter 'ReadingTextSegmentationTests|ReadingSelectionContextTests|TextUnitRangeTests' 与 swift test --package-path Packages/LangoTraceUI --jobs 3 --filter 'ReadingDocumentStoreSelectionTests|ReadingSelectionFilterTests|ReadingMarkdownBlockRendererTests'，核对格式、文档和 PR。真实设备选区手势仍需人工验收。

## 实施及独立反例复核

Core 初测 4 组 Unicode 前缀共 16 个断言失败，UI 初测缺少原生高亮转换。修复后 Core 26 项通过。二次检查在首句与第二句放入同一个单词，验证选择第二次出现的位置，改动同长度文本、拆开代理对、负数和 Int.max 都不能高亮。补测句间空白拖选。UI 定向运行加入 CharacterRangeConversionTests，17 项执行通过，按约定跳过 1 项性能基准。格式、差异和文档检查通过，保留已有长文件等 lint 警告。规范 012 §5 记录单位并勘误 6 月历史描述，未修改历史记录。

## 合并与验证

[PR #64](https://github.com/zibuyu2015831/LangoTrace/pull/64) 已合并至 main（`343add6`），[Build & Test](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53089836898) 通过。
