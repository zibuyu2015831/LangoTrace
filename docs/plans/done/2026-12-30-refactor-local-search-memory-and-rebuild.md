# 任务方案：补齐记忆搜索并降低索引重建峰值

状态：User Approved
自审核状态：Reviewed
类型：refactor
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

用户已授权当前分支进行全面架构、性能和交互优化。本方案修复搜索模型与数据库能力之间的偏差，并降低重建索引时一次性加载所有 entries、learning text、reading documents 和 blocks 的内存峰值。

## 需求与现状

`SearchObjectKind` 已包含 `memoryItem`，`search_index` 也支持该类别，但 `GRDBLocalSearchRepository.rebuildSearchIndex` 仍只重建 entries 和 reading documents，并保留“memory_items 尚未落地”的过期注释。当前搜索结果中的记忆分组永远为空。重建实现还通过 `Row.fetchAll` 同时 materialize 多个集合，语言空间内容增大时会放大内存峰值。

## 目标

- 将 active `memory_items` 的 text、note 和示例文本加入本地 FTS 索引。
- Mac 选中 memory hit 后进入 Memory 工作区，iPad 选中后回到工作区，避免结果可见但点击无效。
- entries、memory items 和 reading document blocks 改用 cursor 逐行读取，保持现有排序、过滤、搜索文本和 stale structure 排除语义。
- 保持 index rebuild 在单一 write transaction 内的原子性。

## 非目标

- 不引入网络搜索、Provider 请求或同步索引。
- 不改变 FTS schema、SearchHit 结构、分组上限或 snippet 算法。
- 不把 learner_memory_facts 系统级记忆混入当前 language-space 搜索，继续只索引 `memory_items`。
- 不实现增量索引，本轮只优化现有 rebuild-on-open 维护路径。

## 严格方案自审核记录

审核日期：2026-12-30
审核方式：主会话自审核，结合 `SearchObjectKind`、数据库 schema、Mac / iPad selection route 和既有 FTS 测试。

发现与修订：

- P1：memory group 是永远空的，注释与 E7 已落地状态冲突。修订为索引 active `memory_items`，并锁定 soft-delete 排除。
- P1：一次性 `fetchAll` 会同时保留多个大集合。修订为 entries 和 memory cursor，reading 使用按 document 排序的单 cursor，内存中最多保留当前 reading document 的 block body。
- P2：Mac memory hit 当前 `break`，iPad 只处理 entry。修订为 Mac 进入 memory section，iPad 回到 workspace，避免点击后无反馈。
- P2：全文 body 仍需构建给 FTS。修订为只按当前文档聚合，不试图把正文拆成不兼容的索引格式。

是否允许进入实现：是。用户综合优化授权覆盖本方案。

## TDD / 测试落点

先在 Data `LocalSearchTests` 增加 active memory 可搜索和 soft-deleted memory 不可搜索用例。生产实现随后加入 memory cursor 和索引重建。现有 reading structure 版本测试继续作为游标改写回归。

## 验证命令

```bash
swift test --package-path Packages/LangoTraceData --disable-sandbox --filter LocalSearchTests
swift test --package-path Packages/LangoTraceUI --disable-sandbox --filter Search
swift test --package-path Packages/LangoTraceData --disable-sandbox
swift test --package-path Packages/LangoTraceUI --disable-sandbox
scripts/check-docs.sh
git diff --check
```

## 文档影响检查

完成后更新 `docs/architecture/002-system-map.md` 的 FTS 数据流与性能事实，更新 `docs/spec/007-data-storage-migration-export-and-attachments.md` 的 E9 事实，新增专项 review round，并将本方案移入 `docs/plans/done/`。

## 完成标准

- active memory item 可以通过 text、note 或 example 文本搜索到。
- soft-deleted memory item 不进入索引。
- 三类重建路径不再使用生产 `Row.fetchAll` materialize 全部内容。
- Mac / iPad 搜索选择具备明确工作区行为。
- Data、UI 聚焦和全量测试通过，文档检查通过。

## 剩余风险

- 重建仍是 rebuild-on-open，尚未做按写入增量维护。
- 单个超大 reading document 的正文仍需在内存中拼接，后续可评估按 block 建索引的格式变更。
- 真实大库内存曲线仍需 Instruments 或压力基准验证。
