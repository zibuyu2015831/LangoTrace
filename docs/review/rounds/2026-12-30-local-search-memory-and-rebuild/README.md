# 本地搜索记忆索引与重建路径专项审查

- 审查类型：专项审查
- 启动时间：2026-12-30
- 完成时间：2026-12-30
- 状态：Verified
- 代码快照：`42f2624`
- 触发原因：`SearchObjectKind` 已包含 `memoryItem`，E7 `memory_items` 也已落地，但 E9 rebuild 仍跳过记忆。entries、reading documents 和 blocks 的 rebuild 还会一次性 `fetchAll`，造成空间级内存峰值。

## 当前事实源

- `docs/plans/done/2026-12-30-refactor-local-search-memory-and-rebuild.md`
- `docs/architecture/002-system-map.md`
- `docs/spec/007-data-storage-migration-export-and-attachments.md`
- `Packages/LangoTraceData/Sources/LangoTraceData/GRDBLocalSearchRepository.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/MacMainView.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/PadMainView.swift`

## 审查发现与处理

| ID | 级别 | 发现 | 处理 |
| --- | --- | --- | --- |
| SEARCH-01 | P1 | memory group 永远为空，旧注释错误地认为 E7 尚未落地 | rebuild 新增 active `memory_items` cursor，text、note 和示例文本进入 FTS，soft-deleted rows 排除 |
| SEARCH-02 | P1 | entries、learning text、reading documents 和 blocks 通过多个 `fetchAll` 同时驻留 | entries 改为带 current learning text 的 cursor，reading 改为按 document 排序的 cursor，当前文档外的 blocks 不再保留 |
| SEARCH-03 | P2 | Memory hit 在 Mac 选择时 `break`，iPad 只处理 entry | Mac 进入 Memory section 的 overview，iPad 回到 workspace，点击结果有明确反馈 |
| SEARCH-04 | P2 | rebuild 失败时可能留下部分索引 | 保持单一 `DatabaseWriter.write` 事务，删除与三类重建仍原子提交 |

## 验证记录

- TDD red：active memory 搜索用例在生产实现尚未接入 memory index 时失败。
- `swift test --package-path Packages/LangoTraceData --disable-sandbox --filter LocalSearchTests` 通过，11 tests。
- `swift test --package-path Packages/LangoTraceUI --disable-sandbox --filter Search` 通过，7 tests / 2 suites。
- `swift test --package-path Packages/LangoTraceData --disable-sandbox` 通过，306 tests / 34 suites。
- `swift test --package-path Packages/LangoTraceUI --disable-sandbox` 通过，643 tests / 101 suites。
- macOS `xcodebuild build` 通过。
- SwiftLint 通过，0 serious findings，本机当前仓库 warning 总数为 530。
- 远程 CI run `52634814369` 在 `42f2624` 上触发，因 macOS runner 容量在队列等待约 15 分钟后被平台取消，未执行代码步骤。随后 run `52637298465` 在 `6ee01a4` 上成功完成全部 Package、三端构建、macOS AppTests、SwiftLint、SwiftFormat、docs 和 whitespace 门禁。此前 run `52630316953` 暴露同一 SwiftFormat release asset 漂移，已由 `42f2624` 修复。
- 真实长文档 / 大空间 Instruments 曲线仍未采样。

## 剩余风险

1. 当前仍是 rebuild-on-open，写路径增量维护尚未实现。
2. 单个超大 reading document 的正文仍需在内存中拼接，按 block 建索引需要格式和结果语义设计。
3. iPad memory hit 返回工作区但没有定位到具体 memory item，后续可增加可寻址 memory route。
