# 附件包总大小上限

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

- Branch: `fix/attachment-package-total-size-bound`
- Base: `fix/attachment-manifest-size-bound`

## 目标与范围

为附件导出包只读校验增加可配置的 manifest 总字节数上限。校验先检查 manifest 中声明的附件总大小，再读取任何附件内容。调用方可以在低磁盘或受限导入场景传入上限，超限包应立即失败。

默认不设置总大小上限，保持现有目录校验兼容。本切片不执行磁盘写入、不计算卷空间、不实现导入恢复、ZIP 或加密。

## 方案自审核

- TDD 先行：增加总大小超限在附件读取前失败的测试，保留未超限包通过测试。
- 使用溢出安全的 `Int64` 累加，拒绝负数声明和超过调用方上限的总大小。
- 只使用 manifest 声明值做预检，逐文件实际字节数和 SHA-256 校验继续执行。
- 聚焦验证：`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactPackageValidatorTests'`。
- 额外验证：SwiftLint、iOS SDK 语法解析、`scripts/check-docs.sh` 和 `git diff --check`。
- 不运行 CI、全量验证或 App 构建，以节省 CI 额度。

## 实施与验证

已为 `MediaArtifactAttachmentPackageValidator` 增加可选的 `maxTotalBytes`。校验在读取附件前遍历 manifest 声明值，使用 `Int64.addingReportingOverflow` 累加并拒绝负数、溢出和超出调用方上限的总大小。默认不设总大小上限，保留现有行为。

已完成聚焦验证：`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactPackageValidatorTests|MediaArtifactAttachmentExporterTests'`，10 项通过。SwiftLint 无错误，iOS SDK 语法解析和 `git diff --check` 已执行。`scripts/check-docs.sh` 将在文档收口后执行。未运行 CI、全量验证或 App 构建。

完成后更新规范 007、媒体实现地图、本地回归手册、专项审查和交接文档。

## 剩余风险

该上限依赖 manifest 声明值，不能替代逐文件实际校验或真实磁盘空间预检。磁盘容量、单文件大小、ZIP 解压炸弹和导入失败清理仍需后续方案。
