# Attachment export foundation

状态：Implemented
自审核状态：Reviewed
类型：feature
创建日期：2027-01-02
最后更新日期：2027-01-02

- Branch: `feat/attachment-export-foundation`
- Base: `fix/pending-recording-recovery-scope`

## 目标与范围

为本地导出/备份路线落地附件 Slice 2 基础能力。导出当前有效语言空间的照片原图和练习录音到用户指定目录的 `attachments/` 子目录，并写出包含逐文件大小、SHA-256 和媒体类型的 manifest。缩略图、TTS、OCR、导出临时文件、凭证、诊断日志和数据库派生缓存继续排除。

本切片只提供 Data 层可测试的目录导出服务和安全文件复制 seam，不接入三端文件面板，不实现 ZIP、加密、口令、附件导入或恢复覆盖。

## 方案自审核

- TDD 先行：先增加有效附件选择、排除派生资产、缺失文件失败、空间隔离和 checksum manifest 用例。
- 复用 `language_spaces.deleted_at`、`media_artifacts.file_state`、`invalidated_at` 和 `artifact_type` 边界，只导出 ready 且有效的用户附件。
- 导出文件名使用 artifact ID 和受控扩展名，不直接信任数据库相对路径。复制前复核路径安全，写入临时文件后原子替换目标文件。
- 不新增数据库迁移，不修改现有 portable JSON 格式，不把密钥或正文写入 manifest。
- 聚焦验证：`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactAttachmentExporterTests|LocalMediaArtifactFileStoreTests'`。
- 额外验证：SwiftLint、iOS SDK 语法解析、`scripts/check-docs.sh` 和 `git diff --check`。
- 不运行 CI、全量验证或 App 构建，以节省 CI 额度。

## 实施与验证

已实现 `MediaArtifactAttachmentExporter` 和 `LocalMediaArtifactFileStore.copyManagedFile`。导出器在有效语言空间内筛选 ready 且未失效的照片原图、跟读录音和听写录音，排除缩略图、TTS 和其他派生资产。每个文件通过受控 artifact ID 文件名写入 `attachments/`，先写 `.partial`，再核对实际字节数、计算 SHA-256 并原子移动。清单使用可检查的 JSON 格式写入 `attachments-manifest.json`。单文件失败会删除本次已写入文件，避免留下不完整导出。

已完成聚焦验证：`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactAttachmentExporterTests|LocalMediaArtifactFileStoreTests'`，9 项通过。SwiftLint 无错误，iOS SDK 语法解析、`scripts/check-docs.sh` 和 `git diff --check` 已执行。未运行 CI、全量验证或 App 构建。

完成后同步更新规范 007、媒体实现地图、本地回归手册、专项审查、交接文档和 PR 说明。

## 剩余风险

目录导出不是可恢复备份包，尚未提供导入、删除传播、加密、空间映射和 UI 授权流程。低磁盘空间和跨设备文件系统错误仍需人工回归。
