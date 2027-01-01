# 三端词句记忆阶段审查

- 审查类型：里程碑轻量全审
- 日期：2027-01-01
- 启动时间：2027-01-01
- 完成时间：2027-01-01
- 代码快照：`d0ae53bcef3ba02cf7b9c70d17d1aa65087d0d06`
- 状态：Verified

## 1. 触发原因

用户可从记录中保存候选表达，再筛选和复习卡片。分支独立验证可能遗漏跨层状态衔接，按审查机制 4.3 抽样复核 #107 至 #118。

## 2. 审查范围

核对[入口](../../../README.md)、[产品主参考](../../../product-main-reference.md)、[系统地图](../../../architecture/002-system-map.md)、[导航](../../../spec/002-navigation-and-routing.md)、[存储](../../../spec/007-data-storage-migration-export-and-attachments.md)、[手动验收](../../../testing/local-workflow-regression.md)和[发布范围](../../../release/README.md)。Verified 限于下列代码与文档检查，不代表发布验收。

## 3. 相关源码、脚本和配置

`ActiveMemoryCandidateQuery`、`GRDBLearningContentRepositoryBridge`、`GRDBMemoryItemRepository`、`LearningContentStore`、`MemorySourceRequest`、`MemoryReviewSessionViewModel`。用 [MemoryWorkflowTests](../../../../Packages/LangoTraceUI/Tests/LangoTraceUITests/Memory/MemoryWorkflowTests.swift) 从已迁移内存库经实际仓储驱动 UI 状态，测试自行装配动作。

## 4. 结论摘要

| 用户操作 | 自动化验证的结果 |
| --- | --- |
| 重新分析后点旧候选 | 写入被拒绝。刷新后保存新候选，标记与卡片一致 |
| 查看来源后删除原记录 | 来源变为不可用，候选与标记消失，已存卡片保留 |
| 搜索命中首批之外的卡片 | 53 张创建时间相同，首批 50 张外加命中项。翻完无重复，切到已掌握后清除置顶 |
| 两个窗口先后将同一卡片标为已掌握 | 第二个窗口收到数据已变化的提示，复习数不增加，重新加载后无题 |
| 将已掌握卡片恢复复习 | 立即移出已掌握，24 小时前一秒仍未到期，恰好到期时可复习 |

## 5. 问题清单

DOC-1（P2）入口缺少来源预览范围，测试手册缺少跨层命令。已补充。保留性能回退样本，避免把首批查询收益外推至整页。

## 6. 文档修改记录

补充入口、回归手册和审查索引。产品主参考描述的目标与当前可用流程分列，无需改变 ADR、数据格式或发布标准。

## 7. 用户澄清

用户已授权分批开发和独立检查，要求优先聚焦测试。本轮测试全部使用合成数据和固定时间。

## 8. 延后项和原因

真机辅助功能与跨窗口可见性留作手动验收。测试使用两个独立的复习模型顺序提交，未模拟两个真实系统窗口的刷新时序。

## 9. 验证命令与结果

`swift test --package-path Packages/LangoTraceUI --jobs 2 --filter MemoryWorkflowTests` 通过 3 项。扩展至相邻 8 个套件通过 50 项，包含前述 3 项。SwiftFormat 和 SwiftLint 检查新增测试通过。

## 10. 剩余风险

来源展示当前窗口已加载的本机原文，其他窗口的编辑需要刷新后才可见。未评估完整应用启动、真实数据分布、磁盘 I/O 和渲染延迟。

## 11. 查询对照

本机 Debug、合成数据、内存 SQLite，单位为毫秒，取七次中位数。各项独立测量，链接内有样本构造和取值说明。

| 查询及样本 | 原值 | 改后 | 对照条件与代价 |
| --- | ---: | ---: | --- |
| [到期取题](../../../plans/done/2027-01-01-81-refactor-review-due-index.md)，5 万张新卡取 10 张 | 9.671 | 0.427 | 仅 10 张时从 0.423 增至 0.446 |
| [列表首批](../../../plans/done/2027-01-01-83-refactor-memory-library-pages.md)，1 万张全量改为首批 50 张 | 144.449 | 0.958 | 减少首批工作量。仅 10 张时从 0.264 增至 0.337 |
| [有效候选](../../../plans/done/2027-01-01-87-bug-active-memory-candidates.md)，同一记录有 1000 个历史版本 | 122.082 | 0.263 | 均返回 1 条。无历史时从 0.072 增至 0.120 |
| [已加入标记](../../../plans/done/2027-01-01-88-refactor-memory-candidate-badges.md)，10 个当前候选、5 万张已存卡片 | 12.135 | 0.163 | 只返回有效候选的标记。5000 个候选均已保存时从 1.241 增至 4.250 |

## 12. GitHub Actions 验证记录

各 PR 在自身的变更范围内通过检查。以下链接对应功能分支，本次新增的跨层用例单独验证。

- 复习提交、入口、取题和继续复习见[#107](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53126895493)、[#108](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53128585550)、[#109](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53129525694)、[#110](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53129537498)。
- 列表读取、分页筛选、恢复复习和加入候选见[#111](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53130716340)、[#112](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53131784403)、[#113](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53133194956)、[#114](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53133203980)。
- 候选归属、标记、来源预览和失效恢复见[#115](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53134501962)、[#116](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53135849511)、[#117](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53135907073)、[#118](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53136561755)。
