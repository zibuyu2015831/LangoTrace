# 附件导出磁盘空间预检

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

- Branch: `fix/attachment-export-disk-preflight`
- Base: `fix/attachment-export-manifest-bound`

## 目标与范围

附件导出开始复制文件前，按候选附件声明大小和 manifest 上限预估最低需求，并读取目标卷的可用容量。容量不足或无法读取时提前失败，目标目录不应创建。容量读取器可注入，便于测试低空间和文件系统异常。

本切片不实现 ZIP、加密、导入恢复或精确文件系统 metadata 开销估算。

## 方案自审核

- TDD 先行：注入返回零容量的读取器，验证导出在文件复制前抛出低空间错误。
- 需求下限由候选附件声明总量加 manifest 上限组成，使用 Int64 溢出检查。
- 默认读取目标目录父路径所在卷的 `volumeAvailableCapacityForImportantUsage`。
- 无法取得容量时明确失败，不把未知容量当作足够。
- 聚焦验证：`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactPackageValidatorTests|MediaArtifactAttachmentExporterTests'`。
- 额外验证：SwiftLint、iOS SDK 语法解析、`scripts/check-docs.sh` 和 `git diff --check`。
- 不运行 CI、全量验证或 App 构建，以节省 CI 额度。

## 实施与验证

已在 `MediaArtifactAttachmentExporter` 增加容量预检。默认读取目标卷的 `volumeAvailableCapacityForImportantUsage`，也支持注入读取器。预检需求为候选附件声明总量加 manifest 上限，负数、溢出、容量缺失和容量不足均在写入前返回明确错误。

本地验证：Data 聚焦测试 16 项通过，SwiftLint 通过，iOS SDK 语法解析通过（仅有 sysroot 与目标架构提示），`scripts/check-docs.sh` 和 `git diff --check` 通过。未运行 CI、全量验证或 App 构建。

## 剩余风险

容量是预检瞬间的近似值，检查后仍可能被其他进程消耗。文件系统 metadata、目录项和加密容器开销未精确计入，完整恢复流程仍需独立设计。
