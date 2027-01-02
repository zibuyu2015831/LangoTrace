# 附件导出目标目录原子性

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

- Branch: `fix/attachment-export-destination-atomicity`
- Base: `fix/attachment-package-file-size-bound`

## 目标与范围

附件导出失败时不能覆盖调用方已有的导出目录，也不能留下本轮产生的半成品目录。导出服务在创建目标前拒绝已经存在的路径，并在本轮失败时删除自己创建的目录。成功路径仍写入 manifest 和附件文件。

本切片不实现 ZIP、加密、导入恢复或数据库回滚。

## 方案自审核

- TDD 先行：增加已有目标目录保持不变的失败用例，并保留缺失附件的失败回滚用例。
- 新增明确的 `destinationExists` 错误，避免把覆盖行为隐藏在文件系统错误中。
- 目标检查在读取候选和创建目录前执行，失败不会触碰已有内容。
- 目标目录由本次导出创建时，任意后续错误删除整个目录，避免留下空的 attachments 或 manifest 临时物。
- 聚焦验证：`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactPackageValidatorTests|MediaArtifactAttachmentExporterTests'`。
- 额外验证：SwiftLint、iOS SDK 语法解析、`scripts/check-docs.sh` 和 `git diff --check`。
- 不运行 CI、全量验证或 App 构建，以节省 CI 额度。

## 实施与验证

已在 `MediaArtifactAttachmentExporter` 增加 `destinationExists` 错误。导出开始时拒绝已有目标路径，创建目录后遇到任意错误会清理整个本轮目录。缺失附件和已有目录两类失败都保留原有外部文件。

本地验证：Data 聚焦测试 12 项通过，SwiftLint 通过（测试文件保留既有函数体长度和行宽提示），iOS SDK 语法解析通过（仅有 sysroot 与目标架构提示），`scripts/check-docs.sh` 和 `git diff --check` 通过。未运行 CI、全量验证或 App 构建。

## 剩余风险

当前目录导出仍不提供 ZIP、加密、磁盘空间预检或导入恢复。目标路径检查无法阻止检查后由其他进程抢先创建路径的竞态，后续完整打包流程应使用专用临时目录和原子替换策略。
