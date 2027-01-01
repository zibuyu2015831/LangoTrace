# 本地搜索会话、结果开销与跨窗口新鲜度审查

- 审查类型：专项审查
- 日期：2027-01-01
- 启动时间：2027-01-01
- 完成时间：2027-01-01
- 代码快照：`2d1ad3774c275b47a92f9d50122bf3cbab96cb82`
- 状态：Verified

## 1. 触发原因

旧浮层准备可能在重开后返回。浮层打开期间，另一个窗口写入后仍可查到旧内容。短词和长词两条查询路径都会对所有匹配的正文排序。

## 2. 审查范围

核对规范 002、007、008，覆盖三端共用浮层、v36 版本状态、有效空间、FTS 与 LIKE 查询和失败回滚。无新增持久字段。

## 3. 相关源码、脚本和配置

检查 SearchPaletteView、SearchPaletteStore、GRDBLocalSearchRepository、AppDatabaseSearchFreshnessMigration、SearchIndexWriter、GRDBLanguageSpaceRepository 及已安装 GRDB 的取消路径。

## 4. 结论摘要

新查询按同一读快照校验有效空间和索引版本。只有需要刷新时才占用写事务，并在事务内复核。关闭取消旧任务，查询期间不涉及网络。

## 5. 问题清单

| 风险 | 复核结果 |
| --- | --- |
| [旧准备回填](../../../plans/done/2027-01-01-57-bug-search-palette-session.md) | 关闭、重开、切空间和取消均分开验证。切换界面语言仍保留输入。 |
| [匹配成本](../../../plans/done/2027-01-01-58-refactor-search-result-materialization.md) | LIKE 满组后不访问哨兵行，FTS 末行最佳命中仍排首位，同分保持行号顺序。 |
| [过期索引](../../../plans/done/2027-01-01-59-bug-search-active-space-freshness.md) | 有效空间新增、修改、软删和双查询交错通过。强制刷新失败后无旧命中泄露且可重试。缺失和软删空间不能读取正文。 |

## 6. 文档修改记录

更新[系统地图](../../../architecture/002-system-map.md)、[存储规范](../../../spec/007-data-storage-migration-export-and-attachments.md)与[回归清单](../../../testing/local-workflow-regression.md)。历史阶段方案不改写。

## 7. 用户澄清

用户授权自主决策与针对性测试。没有待确认问题。

## 8. 延后项和原因

实际设备多窗口和辅助功能、真实大库性能、实时订阅结果更新分别需要人工与后续设计验证。

## 9. 验证命令与结果

UI 的 SearchPalette 与 InterfaceLanguageReactivity 22 项通过。Data 的 LocalSearch 包含可选性能样本共 22 项通过。整合主干时保留两项回归说明，合入后重复聚焦 LocalSearch，性能样本默认关闭。各方案记录命令和测量条件。

## 10. 剩余风险

当前保证针对下一次查询。已显示的静态结果不会在无操作时主动清空。无命中和缺组时仍可能扫描完整索引。未做跨端耗时承诺。
