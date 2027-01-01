# Practice card real progress counts

状态：Verified
自审核状态：Reviewed
类型：feature
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

用户授权持续开发、直接修复产品和架构问题、采用 TDD、拆分 PR 并在 CI 运行期间并行推进。本方案按该授权实施。

## 需求与现状

练习 Tab 的 `PracticeEntryCard` 已展示完成句数和问题句数，但 `PracticeView.projection(for:)` 将两者固定为 `0`。真实 `practice_sessions`、`practice_recordings` 和 `practice_text_attempts` 数据已经存在，因此用户会看到错误的 `0/N` 进度。

## 目标与范围

目标是把当前语言空间中每条记录的真实练习进度投影到练习卡片：

- `completedCount` 统计不同句子中已完成 shadowing、dictation 或 backtranslation session 的数量。
- session 状态为 completed、存在 ready recording 或存在未删除 text attempt 时视为完成。
- `problemCount` 统计 `problem_marked = 1` 或存在 `diff_difference_count > 0` 的句子。回译 attempt 由仓库约束不会写 diff，因此不会误计为问题。
- 练习卡片继续使用 rendering 的句子总数作为分母。
- 无练习数据时返回零值，不改变现有页面结构。

## 非目标

- 不改变练习 session schema、评分算法或回译产品边界。
- 不实现新的评分 UI、筛选或同步。
- 不在本轮过滤无 learning material 的记录，另立切片处理队列准入。

## 证据与决策依据

- `PhoneMainSections.swift` 当前硬编码 `completedCount: 0`、`problemCount: 0`。
- `practice_sessions.problem_marked`、`practice_recordings.status` 和 `practice_text_attempts.diff_difference_count` 已有 schema 和写入路径。
- `LearningContentProjectionReader` 已在一次 SQLite read transaction 中加载练习相关投影，新增聚合查询可保持本地读取边界。
- `PracticeSessionViews` 已把 ready recording 和 text attempt 作为完成条件使用，复用同一语义避免 UI 和 session 页面分叉。

## 严格方案自审核记录

- 审核日期：2027-01-01
- 审核方式：隔离产品审计 + 主会话核对 UI、Data schema、repository 和 projection reader
- 审核轮次：双轮
- 发现摘要：P1 是 UI 硬编码造成事实误报，必须以 Data 聚合为 source of truth。P1 是完成语义若只看 status 会遗漏 ready recording/text attempt，已明确复用现有 completedSentenceIDs 语义。P2 是问题句定义需要避免回译误判，已限定为 problem_marked 或正 diff。P2 是同步 fallback repository 需要兼容，新增 protocol 默认实现并在 GRDB / InMemory 提供结果。
- 写回修改：新增 `PracticeProgress` value object、GRDB 聚合、projection/store seam 和行为测试。
- 仍需用户确认的问题：无。
是否允许进入实现：是。

## TDD / 测试落点

先在 `Packages/LangoTraceData/Tests/LangoTraceDataTests/GRDBPracticeReadinessTests.swift` 新增练习进度聚合测试，使不存在的方法先失败。测试覆盖 completed session、ready recording、text attempt、problem_marked、positive diff、soft-deleted attempt 和重复 exercise session 的去重。随后在 `Packages/LangoTraceUI/Tests/LangoTraceUITests/PracticeRouteSeedTests.swift` 增加 projection 使用真实 progress 的测试。

涉及测试命令：

```sh
swift test --package-path Packages/LangoTraceData --filter GRDBPracticeReadinessTests
swift test --package-path Packages/LangoTraceUI --filter PracticeRouteSeedTests
```

完整验证交给 PR 远端 CI。本机不运行 `scripts/verify.sh`。

## 实施方案

1. 新增 `PracticeProgress` Core value object 和 Data repository/projection API。
2. 在同一 projection read 中聚合练习完成数和问题数，并在 store 暴露 map。
3. 让 `PracticeView` 从 store 读取真实值。
4. 运行 Data/UI focused tests、lint/format 自查和文档检查。
5. 创建独立 PR，等待远端 targeted validation。

## 文档影响检查

本变更补齐产品主参考中练习闭环的已有行为，不改变核心产品决策、schema 或 Provider 边界。任务完成后归档方案即可，无需 ADR。

## 完成标准

- 聚合测试先红后绿。
- Data、projection、store 和 UI 使用同一真实进度值。
- focused tests、文档检查和 CI 通过。
- 方案归档到 `docs/plans/done/`。

## 剩余风险

本轮不包含真实设备截图或多端手动验证。练习卡片共用 `PracticeView`，远端 App build 会验证三端编译。无 rendering 的记录仍可能出现在练习列表，另立队列准入修复。

## 合并验证

[PR #40](https://github.com/zibuyu2015831/LangoTrace/pull/40) 已合并，[Build & Test](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53068858636) 通过。

后续 [PR #43](https://github.com/zibuyu2015831/LangoTrace/pull/43) 已修复 iPhone 无材料和空句子卡片，并增加列表返回刷新。
