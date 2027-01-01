---
title: 导出/备份 deferred 切片与恢复入口（E10）
summary: E10 仅落地 Slice 1（非敏感主数据导出/导入引擎）；macOS 文件面板、附件打包、加密备份、其余主数据表 deferred，本备忘录记录恢复入口。
keywords: export | import | backup | encryption | E10 | deferred
related_files: docs/plans/active/2026-06-11-13-feature-import-export-backup.md | docs/spec/007-data-storage-migration-export-and-attachments.md
verified_at: 2026-06-18
---

# 导出/备份 deferred 切片（E10，2026-06-18）

E10 在批量 run 中按切片落地。**Slice 1 已实现并 CI 绿**：Core `ImportExport`（PortableEntry/Memory snapshot、ExportManifest、SHA-256 payload checksum、format-version 门）+ Data `GRDBLocalExportService`（导出 entries + deposited memory 为明文 JSON 包、preview、verify-before-write 同 id skip 合并）。无新 migration；无加密（secrets 是**排除**而非保护，核心决策 9）。

以下 **deferred**，各有明确恢复入口：

1. **macOS 文件面板 UI（2027-01-01 已接入，下述为原计划）**：`fileExporter`/`fileImporter`、`com.apple.security.files.user-selected.read-write` entitlement、security-scoped URL、目录包写盘。接线点 `MacWorkspaceContentView.swift` 的 `.importExport` case（当前仍 unavailable 占位）。引擎 `GRDBLocalExportService.exportPackageData`/`importPackage(packageData:)` 已就绪，Slice 2 只需把 Data 接到文件面板。
2. **附件文件打包（Slice 2）**：照片原图 / 练习录音的 `attachments/` 打包是对 `media_artifacts` 默认 excluded-from-export policy 的显式用户授权覆盖；缩略图 + TTS 文件不打包（可重建）。需 macOS 文件 IO + 逐文件 SHA-256。
3. **加密 / 口令备份包（独立方案）**：依赖当前**不存在**的 KDF / 密钥管理 / 加密-at-rest 安全存储（现仅有 Keychain 存 AI key 引用）。在该基础设施落地前不实现；凭证永不进导出包（决策 9）。
4. **其余主数据表导出**：learning_materials(+sentences/revision_notes)、reading 域主表、practice_sessions/practice_text_attempts、entry_photo_attachments 元数据。Slice 1 引擎格式（manifest + snapshot 家族 + checksum + 同 id skip）已证明，扩展为机械添加 snapshot 类型 + 读/写 SQL。

**永久排除**（非 deferred）：keychain 列 / secret_presence / provider+TTS 配置、ai_request_logs 与各 operation 摘要（诊断/运行期）、memory_candidates/practice_candidates/search_index/reading_document_search_index/reading_explanation_cache/tts_audio_artifacts（可重建派生，决策 12）、app_state（设备本地）。


## 2026-12-30：流式导出 foundation 已落地

在保留 Slice 1 格式和隐私边界的前提下，新增了可复用的流式写入基础设施：

- Core `LangoTraceExportPayloadHasher` 逐条生成 v1 canonical payload checksum，和原有数组 checksum 保持字节兼容。
- Data `GRDBLocalExportService.writeExportPackage` 在一个 `DatabaseReader.read` 快照内执行两次 cursor pass，第一遍统计并校验，第二遍通过 bounded byte sink 输出 JSON。调用方可控制 chunk 上限，sink 失败和任务取消会传播，旧 `exportPackageData` 与 import API 保持不变。
- 本轮没有接入 macOS `fileExporter` / `fileImporter`，没有把照片或练习录音打进包，也没有实现加密备份、其余主数据导出或流式 import。这些边界继续由后续 Slice 方案负责。

对应任务方案和审查记录：

- `docs/plans/done/2026-12-30-refactor-streaming-export-foundation.md`
- `docs/review/rounds/2026-12-30-streaming-export-foundation/README.md`

## 2027-01-01 文件面板与空间隔离

iPhone 设置、iPad 与 Mac 工作台通过系统文件面板读写单个 JSON。macOS 沙盒授权仅限用户选择的文件，iOS 通过系统选择器访问。按规范 007 采用 32 MiB 上限，同空间确认导入，双向均排除附件和凭证。导出前按当前可见记录筛选记忆关联。导入旧文件时保留独立记忆，不复活已删除来源。后续大文件支持需同时处理流式导入、用户确认期间的不可变快照和取消清理。
