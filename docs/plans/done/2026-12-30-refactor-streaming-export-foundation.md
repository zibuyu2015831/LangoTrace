# 任务方案：本地导出流式写入基础设施

状态：Done
自审核状态：Verified
类型：refactor
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

用户已授权当前分支进行架构和性能综合优化、重构、分批提交、远程推送和对抗式验证。本方案处理当前导出路径的内存峰值问题，保留 v1 导出格式和隐私边界。

## 需求与现状

`GRDBLocalExportService.exportPackage` 通过 `Row.fetchAll` materialize 全部 entries 和 memories，`payloadChecksum` 再次编码完整数组，`exportPackageData` 最后编码完整包 `Data`。大数据量导出会同时保留快照数组、校验缓冲和最终 JSON。当前 macOS file panel 和附件打包仍是 deferred Slice 2，本方案只落地可复用的 Data 层流式写入 seam。

## 目标

- 保留现有 `exportPackage` / `exportPackageData` / import API 的兼容行为。
- 在同一个 `DatabaseReader.read` 快照内使用两次 cursor pass，第一遍计算记录数和 v1 canonical checksum，第二遍按 JSON 包结构写出有限大小的 chunk。
- 暴露可测试的 byte sink API，不绑定文件面板或 URL，后续 fileExporter 可直接适配。
- 取消或 sink 写入失败时停止 cursor 并向调用方传播错误，不产生半成品成功结果。
- 证明流式输出与现有 `exportPackageData` 解码结果、记录顺序、manifest 和 checksum 一致。

## 非目标

- 不实现 macOS `fileExporter` / `fileImporter`。
- 不把照片、练习录音或其他附件加入导出包。
- 不扩展 learning material、reading、practice 主数据导出范围。
- 不实现加密备份、口令 KDF、同步或流式 import。

## 证据与约束映射

- `docs/spec/007-data-storage-migration-export-and-attachments.md` §4 要求导出区分主数据、派生数据和 secrets，凭证与派生缓存必须排除。
- `docs/architecture/notes/2026-06-18-export-backup-deferred-slices.md` 将 file panel、附件打包、加密备份和其余主数据列为独立 deferred slices。
- `docs/decisions/005-local-first-and-user-owned-providers.md` 要求本地优先和敏感凭证排除边界保持不变。
- 现有 `LangoTraceExportFormat.payloadChecksum` 是 v1 兼容事实源，流式实现不能改变 canonical bytes。

## 严格方案自审核记录

审核日期：2026-12-30
审核方式：主会话自审核，结合 export_streaming_audit 子代理审查
审核轮次：第一轮和第二轮

发现与修订：

- P1：两次独立数据库读取可能让 manifest 和 payload 来自不同状态。修订为在同一次 `DatabaseReader.read` 快照内完成 checksum pass 和 write pass。
- P1：直接新增 URL writer 会把文件系统和 Data 层耦合。修订为 `@Sendable` byte sink，文件面板适配留在 App Slice 2。
- P1：重算 checksum 若手工拼 JSON 可能破坏 v1 兼容。修订为新增 Core canonical streaming hasher，并以旧数组 checksum 回归锁定字节一致性。
- P2：流式 API 可能在取消后继续扫库。修订为 cursor row 边界检查 `Task.checkCancellation()`，sink 错误原样传播。
- P2：现有 Data API 仍需保持内存测试与 import 兼容。修订为新 API 独立增加，不改旧方法语义。

是否允许进入实现：是。用户的综合优化授权覆盖本方案。

## TDD / 测试落点

- `Packages/LangoTraceCore/Tests/LangoTraceCoreTests/ImportExportTests.swift`
  - streaming checksum 与现有 array checksum 相同。
  - 空 entries / 空 memories 与多记录排序边界一致。
- `Packages/LangoTraceData/Tests/LangoTraceDataTests/ImportExport/LocalExportServiceTests.swift`
  - sink 输出与 `exportPackageData` 解码后得到相同的 PortableExportPackage。
  - 大批量记录的 chunk 数量和单 chunk 上限受控。
  - sink failure / task cancellation 不返回成功结果。

## 验证命令

```bash
swift test --package-path Packages/LangoTraceCore --disable-sandbox --filter ImportExportTests
swift test --package-path Packages/LangoTraceData --disable-sandbox --filter LocalExportServiceTests
swift test --package-path Packages/LangoTraceData --disable-sandbox
scripts/check-docs.sh
git diff --check
```

完整三端构建遵循仓库 CI 策略。导出 foundation 不改变 App target，macOS build 作为收口验证。

## 实施与验证结果

- `LangoTraceExportPayloadHasher` 保持 v1 checksum canonical bytes，并通过 Core 回归测试。
- `writeExportPackage` 在一个 read snapshot 内完成 checksum/count pass 和 bounded chunk write pass。
- Data 导出测试覆盖 decode-equivalence、chunk 上限和 sink failure。Core focused、Data focused 与 Data 全量测试均通过。

## 文档影响检查

完成后更新 `docs/architecture/002-system-map.md` 导出数据流与性能事实，新增专项 review round，更新 `docs/architecture/notes/2026-06-18-export-backup-deferred-slices.md` 明确流式 foundation 已完成而 file panel、附件、加密和其余主数据仍 deferred。计划移入 `docs/plans/done/`。

## 完成标准

- 新 API 在一个 read snapshot 中完成两次 cursor pass。
- 流式输出保持 v1 JSON 语义和 checksum 兼容。
- 内存峰值不再随导出记录总量线性保存 snapshot 数组。
- 旧 API、import、secret exclusion 回归测试保持通过。
- 聚焦、Data 全量和文档检查通过。

## 剩余风险

- sink 仍由调用方负责落盘和原子文件替换，macOS fileExporter 尚未接线。
- 导出和 import 仍只覆盖 entries 与 deposited memory，其他主数据和附件继续按 E10 deferred slices 管理。
