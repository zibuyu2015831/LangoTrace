# 练习、AI 失败处理与验证范围专项审查

- 审查类型：专项审查
- 启动时间：2027-01-01
- 完成时间：2027-01-01
- 状态：Verified
- 代码快照：`668d05876ae68200552e48c8fdf2b46cc036fd80`

## 发现与复核

| 范围 | 对抗性检查 | 处理及边界 |
| --- | --- | --- |
| 练习列表 | 同一句跨模式重复练习、无句子、重分析、已删除作答、刷新过期或失败 | 仅展示可练记录，按当前句子去重。失败保留上次计数。见[刷新方案](../../../plans/done/2027-01-01-11-bug-practice-list-refresh.md) |
| 时间线 | 两条读取路径都误计旧材料、替换句子、其他模式和软删会话，合计 8 次断言失败 | [共用查询](../../../plans/done/2027-01-01-13-bug-timeline-current-practice.md)隔离空间、材料、句子和会话。音频不可播放仍保留完成记录 |
| 回译点评 | 缺失上下文的请求可到达捕获客户端 | [入口和服务校验](../../../plans/done/2027-01-01-09-bug-review-language-context.md)后该场景请求数为零。新增生产代码未引入正文和凭证日志 |
| 设置与日志 | 表缺失会误报空状态，慢请求可能覆盖新状态 | [错误与重试](../../../plans/done/2027-01-01-12-bug-ai-settings-read-failures.md)分别覆盖空库、读取异常、取消和过期结果 |
| CI | 分叉历史、重命名、包内 Markdown、仅测试变更、未知路径 | [范围测试](../../../plans/done/2027-01-01-10-refactor-ci-early-checks.md)保留保守回退。变更包依赖时仍需维护分类表 |
| 入口与系统地图 | 旧进度将听写、回译、照片和请求日志列为未来项，并把同步引擎和 App 能力混在一起 | 核对 AppEnvironment、界面入口、SyncEngine 和 GRDBLocalExportService，按[实际交付范围](../../../README.md#2-当前实现状态)修订。保留历史审查 |

## 验证证据

- 测试、构建和合并证据见各方案的 PR 链接。[卡片进度](../../../plans/done/2027-01-01-08-feature-practice-progress-counts.md)在格式与 lint 修复后通过，[CI 分类](../../../plans/done/2027-01-01-07-refactor-ci-targeted-validation-scope.md)缩小测试范围，#42 把风格检查放到编译前。
- [八组性能数据与命令](../../../plans/done/2027-01-01-15-refactor-progress-benchmark.md)覆盖 1,000 条记录。仅获取进度时，按负载比较两条读取路径的耗时比为 6.6 至 145.2 倍。没有测量全应用版本差异。
- 本机聚焦验证，远端按范围执行。检查 Markdown 相对链接、入口与系统地图一致性、文档扫描和空白。只修改测试的 [PR #46](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53074063351) 只选中 Data 包，[逐项复核](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53074063351/job/164348132458)更正了原先将汇总数当作通过数的记录。327 项中实际通过 326 项、跳过 1 项性能基准。该次跳过应用构建，Build & Test 耗时 2 分 18 秒。

## 剩余风险

缺少真机录音和 VoiceOver、动态字体、真实 Provider 及大规模磁盘库体验验证。本轮不改变同步、支付、发布或数据库迁移边界。
