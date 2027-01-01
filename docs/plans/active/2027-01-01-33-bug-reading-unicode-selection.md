# 阅读片段选句与 Unicode 高亮一致性

状态：User Approved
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
