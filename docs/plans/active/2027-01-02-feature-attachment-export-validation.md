# 附件导出包校验

状态：Implemented
自审核状态：Reviewed
类型：feature
创建日期：2027-01-02
最后更新日期：2027-01-02

- Branch: `feat/attachment-export-validation`
- Base: `feat/attachment-export-foundation`

## 目标与范围

为附件目录导出基础增加只读校验服务。校验 `attachments-manifest.json` 的版本、目标空间、文件路径、重复项、存在性、普通文件属性、字节数和 SHA-256，使后续恢复或导入流程可以在写入数据库前拒绝损坏或越界附件。

本切片不写数据库、不移动文件、不覆盖文件、不实现 ZIP、加密、导入、恢复冲突或 UI。

## 方案自审核

- TDD 先行：先增加有效导出包通过、校验和篡改、路径穿越、缺失文件和空间不匹配用例。
- 只接受当前 `MediaArtifactExportManifest.currentVersion`，未知版本在任何文件读取前失败。
- manifest 中的路径必须位于 `attachments/` 下，拒绝绝对路径、`.`、`..`、NUL、重复 artifact ID 或重复相对路径。
- 解析符号链接后的文件必须仍在导出根目录内，且目标必须是普通文件。
- 每个文件逐块读取并计算 SHA-256，校验结束前不产生任何写入。
- 聚焦验证：`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactAttachmentPackageValidatorTests'`。
- 额外验证：SwiftLint、iOS SDK 语法解析、`scripts/check-docs.sh` 和 `git diff --check`。
- 不运行 CI、全量验证或 App 构建，以节省 CI 额度。

## 实施与验证

已实现 `MediaArtifactAttachmentPackageValidator`。它只读解析 `attachments-manifest.json`，检查当前版本、有效空间、artifact ID 和相对路径、重复项、普通文件属性、路径解析后的目录边界、字节数和 SHA-256。校验过程支持取消，不写数据库、不移动文件、不修改导出目录。导出器同步拒绝包含路径分隔符、点号或 NUL 的 artifact ID，避免生成越界目标路径。

已完成聚焦验证：`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactPackageValidatorTests|MediaArtifactAttachmentExporterTests'`，8 项通过。SwiftLint 无错误，iOS SDK 语法解析、`scripts/check-docs.sh` 和 `git diff --check` 已执行。未运行 CI、全量验证或 App 构建。

完成后更新规范 007、媒体实现地图、本地回归手册、专项审查和交接文档。

## 剩余风险

该校验只证明导出目录在校验时可读且与 manifest 一致，不提供真实性或防篡改密钥，也不恢复数据库关系。ZIP 容器、加密、空间映射、删除传播、低磁盘恢复和 UI 授权仍需后续方案。
