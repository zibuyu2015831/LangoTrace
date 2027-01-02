# 附件包单文件大小上限

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

- Branch: `fix/attachment-package-file-size-bound`
- Base: `fix/attachment-package-total-size-bound`

## 目标与范围

为附件导出包校验增加可配置的单文件字节数上限。校验在打开附件前先检查 manifest 中声明的 `byteSize`，超限文件立即失败，降低低磁盘、超大文件和后续解压恢复风险。

默认不设置单文件上限，保持现有目录校验兼容。本切片不改变导出器、不执行磁盘写入、不实现 ZIP、加密或导入恢复。

## 方案自审核

- TDD 先行：增加单文件超限在读取文件前失败的测试，保留总量和实际文件校验。
- 使用 `Int64` 比较，拒绝负数上限配置。
- 单文件声明值、总大小声明值和实际读取大小分别校验，任何一层不替代另一层。
- 聚焦验证：`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactPackageValidatorTests'`。
- 额外验证：SwiftLint、iOS SDK 语法解析、`scripts/check-docs.sh` 和 `git diff --check`。
- 不运行 CI、全量验证或 App 构建，以节省 CI 额度。

## 实施与验证

已在 `MediaArtifactAttachmentPackageValidator` 增加可选 `maxFileBytes`。manifest 声明的单文件大小会在实际文件打开前检查，负数配置仍拒绝，默认保持不限制。

本地验证：`MediaArtifactPackageValidatorTests|MediaArtifactAttachmentExporterTests` 共 11 项通过，SwiftLint 通过，iOS SDK 语法解析通过（仅有 sysroot 与目标架构提示），`scripts/check-docs.sh` 和 `git diff --check` 通过。未运行 CI、全量验证或 App 构建。

## 剩余风险

上限依赖 manifest 声明值，仍需实际字节数和 SHA-256 校验。真实导入流程还需磁盘空间预检、失败清理、ZIP 解压限制和用户可见错误反馈。
