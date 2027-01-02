# 学习材料历史与操作表增长边界备忘录

状态：Accepted
创建日期：2026-06-16
适用范围：learning_materials、learning_material_operations、learning_material_sentences、learning_material_revision_notes、memory_candidates、practice_candidates 表
目的：记录学习材料历史与操作表的增长边界，明确未来清理候选策略与触发条件

## 背景

2027-01-02 复核。区分新版本、重新分析和操作摘要，避免按错误的增长模型清理有效数据。参见 [007](../../spec/007-data-storage-migration-export-and-attachments.md)。

## 已有设计留下的扩展点

1. 再次生成材料时，原版本退出当前状态，保留历史行。每条记录至多有一个未删除的当前版本，使用 `is_current` 判断。正文指纹只用于识别原文是否已改变。
2. 同一次操作更新对应摘要，多次操作仍可能积累。没有自动归档策略。
3. 编辑学习文本会标记分析过期。成功重新分析时，`GRDBLearningContentRepository.replaceAnalysis` 在同一事务删除该材料的原句和两类候选，再写入新分析。修改说明属于原生成版本，重新分析保留原行及其创建时间。已沉淀记忆保留自己的快照与原候选标识。
   - v42 为两类候选的材料关联和三处非空句子引用增加索引。清理仍只针对本次被替换的分析，历史材料保留策略未变。后续若清理整个材料版本，需另验材料级联删除成本。
4. 记忆候选查询依赖 `idx_learning_materials_current_per_entry`。若改变唯一约束或索引名，须同步检查查询、历史版本压力场景和迁移测试。

## 后续任务必须重新决策的问题

1. **保留策略**：是否需要保留全部操作历史？还是只保留最近 N 次操作？
2. **清理触发条件**：
   - 按时间（TTL：N 天前的操作记录自动归档 / 清理）
   - 按数量（每个 entry 最多保留 N 条操作记录）
   - 按空间（总库大小超阈值时触发清理）
   - 按状态（stale 的 analysis 及其子行何时清理）
3. **stale analysis 清理**：学习文本编辑后一直未重新分析时，需决定过期分析的展示与保留时长。
4. **同步影响**：一旦引入同步引擎，操作历史和 stale 分析是否需要同步？如果不同步，清理策略可以更激进；如果需要同步，清理前必须确保同步已完成。
5. **导出影响**：导入导出功能（E10）是否需要包含操作历史？如果不需要，清理不影响导出。

## 不应在当前阶段提前实现的内容

- 真实的自动清理任务（需要同步引擎和导出功能先确定边界）
- 基于空间阈值的清理触发（需要存储配额产品决策）
- stale analysis 自动归档（需要 E5 阅读体验收口先确认 stale 的展示需求）

## 当前最小保障

- `media_artifacts` 和 `tts_audio_artifacts` 已有基于 `invalidated_at` / `delete_after` 的清理机制（`MediaArtifactCleanupPolicy`）
- `diagnostic_events` 已有基于数量和时间的剪枝策略（`DiagnosticRetentionPolicy`：最多 1000 条 / 7 天）
- 学习材料表本身暂不清理，但可以参照 diagnostic_events 的保留策略模式设计

## 关联

- `docs/spec/007-data-storage-migration-export-and-attachments.md`：数据保留与清理
- `docs/spec/learning-content/impl.md`：learning content 实现地图
- Plan E10（导入导出与可恢复备份）：清理策略需与导出范围对齐
- Plan E11（同步引擎）：清理策略需与同步范围对齐
