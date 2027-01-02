---
title: 导出/备份 deferred 切片与恢复入口（E10）
summary: 三端已支持当前空间的记录、沉淀记忆和内联阅读文档 JSON 读写。换机格式 v2 支持显式映射语言对一致的空间。附件、完整恢复和加密备份仍需独立方案。
keywords: export | import | backup | encryption | E10 | deferred
related_files: docs/plans/done/2026-12-30-refactor-streaming-export-foundation.md | docs/spec/007-data-storage-migration-export-and-attachments.md
verified_at: 2027-01-02
---

# 导出/备份 deferred 切片（E10，2026-06-18）

E10 在批量 run 中按切片落地。**Slice 1 已实现并 CI 绿**：Core `ImportExport`（PortableEntry/Memory snapshot、ExportManifest、SHA-256 payload checksum、format-version 门）+ Data `GRDBLocalExportService`（导出 entries + deposited memory 为明文 JSON 包、preview、verify-before-write 同 id skip 合并）。无新 migration；无加密（secrets 是**排除**而非保护，核心决策 9）。

## 后续工作

1. **大文件与跨空间恢复**。当前文件面板支持单个 JSON。v1 只有空间 ID，无法确认同名空间属于同一来源。即使两端都在学同一语言，也不能据此推断归属。换机格式 v2 的数据层已按规范 007 携带来源语言对、要求显式指定目标并预览冲突，在单一事务中只替换空间 ID。保持对象 ID 可避免往返重复，也意味着冲突时不恢复被删除或被其他空间占用的对象。大文件需让预览和写入共享一致快照。
2. **附件文件打包（Slice 2）**：照片原图 / 练习录音的 `attachments/` 打包是对 `media_artifacts` 默认 excluded-from-export policy 的显式用户授权覆盖；缩略图 + TTS 文件不打包（可重建）。需 macOS 文件 IO + 逐文件 SHA-256。
3. **加密 / 口令备份包（独立方案）**：依赖当前**不存在**的 KDF / 密钥管理 / 加密-at-rest 安全存储（现仅有 Keychain 存 AI key 引用）。在该基础设施落地前不实现；凭证永不进导出包（决策 9）。
4. **其余主数据表导出**：learning_materials(+sentences/revision_notes)、reading 域主表、practice_sessions/practice_text_attempts、entry_photo_attachments 元数据。Slice 1 引擎格式（manifest + snapshot 家族 + checksum + 同 id skip）已证明，扩展时需要逐表明确引用关系、恢复顺序、删除状态、敏感性、版本校验及失败回滚，并补充学习画像和语伴主数据的恢复策略。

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

## 2027-01-01 复习进度迁移

规范 007 的 v3 为可选择的明文换机范围。导出活跃卡片的当前调度状态、时间和次数，保留绝对到期时间。系统级画像、语伴会话、练习等仍单独处理。今后若调整调度阶梯，先确定既有 v3 阶梯的读取规则，不能因数组缩短使旧包不可读。完整备份仍须纳入已标记 includedInRecoverableBackup 的主数据并落实访问控制。

## 2027-01-01 预览与确认

现有文件面板在等待确认时仅保留已校验内容的单次提交操作，不持有数据库事务或再次接收目标参数。当前上限仍是文件 32 MiB，许多短记录组成的解码对象可能大于原始字节。大文件实现应沿用确认绑定，考虑受保护的临时存储、生命周期与退出清理，并补充低内存设备峰值测量。不能在确认时直接重新打开原路径。

## 2027-01-02 阅读交换

规范 007 已覆盖内联粘贴文本、TXT 和 Markdown 正文、结构版本和续读位置。阅读域仍有 managed file、收藏与标注等范围需单独评估。大集合按当前快照内的排序键逐篇读取，取消和回调失败停止交付后续块。文件面板仍在内存中收集受限输出，单篇编码、预览解码和最终文件大小上限仍需分别控制。

## 2027-01-02 导入校验

[增量校验](../../plans/active/2027-01-02-refactor-portable-import-validation.md) 已避免校验时重新编码整类快照。后续流式解码仍需保留乱序文件的规范顺序、原子回滚和一次性确认。不得在用户确认时重新读取可替换的源文件。测量解码和超大单项编码期间的取消延迟后再考虑放宽上限。

## 2027-01-02 分批准备导入

[分批准备](../../plans/active/2027-01-02-feature-stream-package-input.md)将 UTF-8 文件拆成完整行批次，沿用增量校验、空间检查、冲突分区和原子提交。涉及乱序校验和用户确认的模型仍保存在内存。单个超长对象、未知扩展值或 UTF-16/32 转码仍可能占用大块内存。不能据此放宽 32 MiB 上限。

[三端文件选择器](../../plans/active/2027-01-02-feature-stream-file-selection.md)已接入分批准备。先前关于尚未接入流式读取的说明是当时记录。文件句柄与安全作用域在准备返回前释放，确认时保留的新增快照仍随内容增长。将来若引入磁盘暂存，需要重新评估敏感数据的保留、隔离、清理与失败恢复。

## 2027-01-02 附件导出目标目录保护

目录导出和[隔离暂存](../../plans/active/2027-01-02-feature-attachment-package-staging-import.md)共用同级临时目录和排他重命名。目标被抢先创建时保留对方内容。暂存要求受信任的私有父目录，成功后由调用方回收。接入 App 前需补暂存空间预算、中断残留清理、显式授权和数据库归属复核。清单未携带记录与练习关系，禁止根据文件名自动认领。

导出器同时对编码后的 manifest 设置默认 1 MiB 上限，并使用分块 JSON 写入 `.partial` 文件后原子移动。返回值仍需要保留附件元数据数组，完整 ZIP 或恢复包仍需独立方案。

导出开始前会读取目标卷可用容量，按附件声明总量和 manifest 上限做最低预检。这个检查是尽早失败的保护，不能保证后续复制期间空间不被其他进程消耗。
