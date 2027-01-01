# 文档审查：练习历史、文件交换、时间线与搜索

- 审查类型：专项审查
- 日期：2027-01-01
- 启动时间：2027-01-01
- 完成时间：2027-01-01
- 代码快照：`a6b1ed0463dcf0a5ccbda0d302c8697507bbe5a7`
- 状态：Verified

## 1. 触发原因

上一轮[专项审查](../2027-01-01-practice-and-validation/README.md)后，练习恢复、三端文件权限与本地检索均有变化。测试入口还指向早期原型，可能遗漏真实入口和失败路径。导出备忘录的摘要也容易让人把部分数据交换当成完整恢复。

## 2. 审查范围

PR #48 至 #58。核对每个合并提交、相关测试、平台入口、数据边界和工作流。各方案内的测试数可能重叠，不合计为独立用例数。

## 3. 相关源码、脚本和配置

- Data 包的 `GRDBPracticeRepository`、`GRDBLocalExportService` 和本地检索，App 的文件服务装配与沙盒权限。
- UI 包的 `PortableTransferStore`、`EntryTimeline`、`MemoryWorkspace`、`SearchPaletteStore` 和三端入口。
- `.github/workflows/ci.yml`、`scripts/changed_validation_scope.py` 和 `Tests/Tooling`。

## 4. 结论摘要

三端都能预览并合并同一语言空间的明文文件。文件限制为 32 MiB，仅含记录和已沉淀记忆。搜索在当前空间执行。重新分析后仅恢复仍匹配当前句子的历史。App 的远端同步保持禁用。没有修改核心产品决策。

## 5. 问题清单

| ID | 独立反例 | 已完成的修正与验证 |
| --- | --- | --- |
| DATA-1 | 重建句子后外键置空、相同 ID 换文本、其他空间、已删记录 | [续练](../../../plans/done/2027-01-01-16-bug-practice-session-reanalysis.md)校验空间、记录、材料、位置、文本和方式，保留匹配历史 |
| DATA-2 | 文件计数错误、软删来源、跨空间 ID 冲突、写入中途失败 | [严格校验](../../../plans/done/2027-01-01-17-bug-portable-import-scope.md)，失败时整体回滚 |
| UI-1 | 选择取消、保存中、预览后文件被替换、任务启动前取消 | [Mac 文件面板](../../../plans/done/2027-01-01-18-feature-mac-portable-transfer.md)与[移动端](../../../plans/done/2027-01-01-19-feature-mobile-portable-transfer.md)使用同一预览和确认流程。[文案](../../../plans/done/2027-01-01-20-feature-transfer-localizations.md)覆盖八种界面语言 |
| DATA-3 | 组合字符导致流式导出再导入校验失败，同 ID 多次导入 | [批量导入](../../../plans/done/2027-01-01-21-refactor-batch-portable-import.md)按事务复用语句，流式扫描与 v1 排序一致 |
| UI-2 | 23 和 25 小时的本地日、相同时间、单日集中写入 | [时间线](../../../plans/done/2027-01-01-22-refactor-timeline-day-ranges.md)按日历切分降序记录，复用连续区间 |
| UI-3 | 记录总数未变、旧请求迟到、候选消失、重复提交 | [记忆工作区](../../../plans/done/2027-01-01-23-bug-timeline-deposit-refresh.md)按空间更新，保留快照并支持重试。99 项通过，默认跳过 1 项基准 |
| UI-4 | 改查询后立即回车、跨空间命中、索引中断、窗口语言与全局值不同 | [三端路由](../../../plans/done/2027-01-01-24-feature-local-search-routes.md)清除旧选择。[语言和重试](../../../plans/done/2027-01-01-28-bug-search-palette-locale.md)用 320 pt 宽渲染验证中英法页脚，原生输入框留给设备验证 |
| DATA-4 | 同时导入记录和记忆可掩盖缺失的记忆更新触发器 | [分批导入测试](../../../plans/done/2027-01-01-27-refactor-imported-search-freshness.md)在临时内存库注入故障，三个断言失败。移除故障后通过，重复导入不增加修订号 |
| CI-1 | 干净检出漏检提交内的尾随空白，单改工具测试也触发三端构建 | [工具预检](../../../plans/done/2027-01-01-26-refactor-tooling-preflight.md)验证实际差异和离线 Python 测试。未知路径仍触发完整验证 |

## 6. 文档修改记录

更新[入口](../../../README.md#2-当前实现状态)、[系统地图](../../../architecture/002-system-map.md)、[导出备忘录](../../../architecture/notes/2026-06-18-export-backup-deferred-slices.md)与[测试入口](../../../testing/README.md)。新增[三端验收清单](../../../testing/local-workflow-regression.md)。保留过去的审查记录和其他在研方案。

## 7. 用户澄清

按用户授权分批实施，使用本机定向测试，并行处理云端验证。无待澄清项。

## 8. 延后项和原因

真机录音、文件提供者及授权弹窗、动态字体与 VoiceOver、键盘与多窗口焦点、真实 Provider、大规模磁盘库表现仍需相应设备、配置或独立样本。阅读搜索只定位到文档。

## 9. 验证命令与结果

- 每项聚焦命令、红灯和合并证据见上表。#50 首轮 CI 检出英文错误提示问题，修改文案后保留原守卫并通过复验。
- 本机 debug 合成样本。2,000 条按日分组，单日集中时中位数从 30.853 ms 降至 0.055 ms，每日 20 条从 2.620 ms 降至 0.143 ms，每日 1 条从 2.125 ms 降至 1.774 ms。内存库导入 2,000 条记录与 2,000 条记忆，新库从 415.46 ms 降至 87.12 ms，全重复从 400.45 ms 降至 70.89 ms。
- `scripts/check-docs.sh`、变更文档相对链接与锚点检查、`git diff --check origin/main`。核对验收清单中测试过滤条件能匹配真实测试。
- [#56](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53082528435) 修改工作流，云端完整验证耗时 12 分 37 秒。Ubuntu 运行 32 项工具测试。7 个 Swift 包逐项通过 1,713 项，跳过 3 项基准。iPhone、iPad、Mac 构建及 Mac 应用测试通过。此处计数只针对该 PR 受测版本。
- [#57](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53082960205) 仅改 Data 测试和方案，Build & Test 用时 2 分 24 秒，Data 包实际通过 341 项，跳过 2 项基准，无应用构建。两次时长均不含排队。按逐项结果更正上一轮 #46 的记录。
- [#58](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53084067935) 的 UI 包、三端构建和 Mac 应用测试通过，Build & Test 用时 7 分 50 秒，跳过独立时间线基准。
- 核对搜索和文件交换相关的 49 个键，在 8 种界面语言中共 392 个非空值，计数占位符一致。仅检查资源覆盖，译文质量仍需母语审校。

## 10. 剩余风险

性能测量不涵盖 SwiftUI 渲染、启动或设备端文件提供者。范围分类依赖包关系，需要随包依赖更新。明文文件含私人正文，不包含附件、复习进度或凭证。备份、真实同步与发布体验均需独立验证。
