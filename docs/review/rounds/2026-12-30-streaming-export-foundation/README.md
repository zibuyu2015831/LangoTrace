# 流式导出基础设施专项审查

- 审查类型：专项审查
- 启动时间：2026-12-30
- 完成时间：2026-12-30
- 状态：Verified
- 代码快照：`4cfdca7`
- 触发原因：E10 Slice 1 导出路径通过 `Row.fetchAll`、完整 checksum 数组和完整 JSON `Data` 同时保留多份数据，记录量上升时内存峰值随总量增长。

## 当前事实源

- `docs/plans/done/2026-12-30-refactor-streaming-export-foundation.md`
- `docs/architecture/002-system-map.md`
- `docs/spec/007-data-storage-migration-export-and-attachments.md`
- `docs/architecture/notes/2026-06-18-export-backup-deferred-slices.md`

## 审查发现与处理

| ID | 级别 | 发现 | 处理 |
| --- | --- | --- | --- |
| EXPORT-01 | P1 | `exportPackage` 旧路径一次性 materialize entries、memories，checksum 和最终 JSON 还会产生额外缓冲 | 新增两次 cursor pass。单个 read snapshot 内逐条读取和输出，保留旧 API 兼容，流式路径不保存完整快照数组 |
| EXPORT-02 | P1 | 新的增量 checksum 如果改变 canonical bytes，会让旧包校验失效 | Core 新增 `LangoTraceExportPayloadHasher`，逐条编码后保持 v1 数组 checksum 字节兼容，并由特殊字符 / Unicode 回归测试锁定 |
| EXPORT-03 | P1 | checksum 和输出分开读取可能看到不同数据库状态 | checksum/count pass 与 JSON output pass 都在同一次 `DatabaseReader.read` 快照内完成 |
| EXPORT-04 | P2 | sink 写入失败、chunk 过大或任务取消时可能产生伪成功结果 | byte sink 明确传播错误，chunk 上限有测试，cursor 行边界检查取消。调用方仍需清理已经写出的半成品 |
| EXPORT-05 | P2 | 优化容易误把 deferred Slice 2 当作已完成导出 | 本轮只提供 Data 层基础设施。file panel、附件、加密备份、其余主数据和 streaming import 继续明确 deferred |

## 验证记录

- `swift test --package-path Packages/LangoTraceCore --disable-sandbox --filter ImportExportTests` 通过，2 tests。
- `swift test --package-path Packages/LangoTraceData --disable-sandbox --filter LocalExportServiceTests` 通过，8 tests。
- `swift test --package-path Packages/LangoTraceData --disable-sandbox` 通过，304 tests / 34 suites。
- Core 全量测试通过，282 tests / 46 suites。
- Data 全量测试通过，305 tests / 34 suites。聚焦导出测试通过，9 tests。
- UI 全量测试通过，643 tests / 101 suites。
- macOS `xcodebuild build` 通过，SwiftLint 通过且 0 serious findings，保留 528 条 warning。
- `scripts/check-docs.sh` 通过，`git diff --check` 通过。

## 剩余风险

1. byte sink 由调用方负责原子文件替换和失败清理，macOS `fileExporter` 尚未接入。
2. 当前包仍只覆盖 entries 与 deposited memory，照片、练习录音、learning material、reading 和 practice 主数据按 E10 后续切片管理。
3. import 仍接收完整 `Data`，没有做流式 import。
4. 本轮没有 Instruments 或大规模真实库基准，内存改善由 cursor 设计和 chunk 上限测试证明，仍应在后续真实附件 / 备份 slice 加入压力基准。
