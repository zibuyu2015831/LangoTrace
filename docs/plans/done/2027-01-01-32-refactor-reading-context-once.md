# 消除阅读长文的逐句全文扫描

状态：Verified
类型：refactor
自审核状态：Reviewed
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

依据本轮性能、TDD、轻量验证与独立复核授权。核对规范 004、005、009、012、架构系统地图及分块阅读备忘录。保持现有解释范围和字符单位，不更改 Provider、权限、请求内容、缓存键、数据库和原文解析。

## 严格方案自审核记录

1. 现有渲染器传入预切句子，但 Core 每句仍对全部段落重复 trim、对全文 trim 和 count、在当前段线性重找句子。对每篇文章建立一次不可变上下文，只保留短文原规范化文本或长文段落。段号定位相邻段，句号和 ID 同时匹配才走直接索引，其余走兼容查找。段落上下文和输入文档身份保持在当次渲染范围内。原有单次调用继续可用。
2. 不扩大长文的相邻段或首尾段范围，短文阈值仍按 Swift Character 的 1200 判断。保留空段位置、首尾空白、组合字符、乱序预切与来源身份。非法段号必须安全降级。仅对本地合成样本计时，明确是否包含解析、UI 布局和实际打开，不以绝对时间作为日常 CI 门槛。
3. 先补 ReadingMarkdownBlockRendererTests 的结构回归和可选基准，采集旧实现。Core 单独补 ReadingTextSegmentationTests 的上下文与错误输入回归。先后定向运行 swift test --package-path Packages/LangoTraceCore --jobs 3 --filter 'ReadingTextSegmentationTests|ReadingSelectionContextTests' 和 LANGOTRACE_READING_BENCHMARK=1 swift test --package-path Packages/LangoTraceUI --jobs 3 --filter 'ReadingMarkdownBlockRendererTests|ReadingDocumentStoreSelectionTests'。SwiftFormat、SwiftLint、差异和文档检查，依赖与平台构建交远端。

## 验证记录与复查

结构守卫在旧 renderer 先失败，Core 也未提供预计算接口。完成后 Core 两套 15 项和 UI 两套 10 项通过（显式开启基准）。反查 1,200 个组合表情与多一个字符的分界、首尾段、空段编号、极端非法段号、过期句号下的 ID 回退与来源锚点一致性。上一版本越界段号可能直接访问非法下标，现降级到当前段。未改解释或语音调用时机。SwiftLint 仅有既有函数长度和参数数目提示。

本机 debug，每段两句的合成 Markdown，预热一次再测三次取中位数。包含解析、分句、上下文与来源标识、展示模型构建。排除数据库、应用启动、原生视图排版与绘制。复测用现有测试产物执行同一基准。

| 段数 | 改动前 ms | 改动后 ms | 复测 ms |
| --- | --- | --- | --- |
| 32 | 5.032 | 5.934 | 4.546 |
| 128 | 25.816 | 21.315 | 17.941 |
| 768 | 397.344 | 111.577 | 111.016 |

768 段首测比值约 3.56 倍，短文有波动。无应用整体提速推论。独立审查还发现原生选区与分句的字符单位可能不一致，另行验证，不在这组性能对照中调整。

## 合并与验证

[PR #63](https://github.com/zibuyu2015831/LangoTrace/pull/63) 已合并至 main（`447db93`），[Build & Test](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53089478100) 通过。
