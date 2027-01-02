# 附件导出 manifest 大小上限

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

- Branch: `fix/attachment-export-manifest-bound`
- Base: `fix/attachment-export-destination-atomicity`

## 目标与范围

导出器当前会直接编码完整附件 manifest，只有导出后的只读校验器才会发现 manifest 过大。为导出阶段增加可配置的 manifest 字节数上限，默认与校验器一致为 1 MiB，超过上限时在目标目录完成前失败并清理本轮目录。

本切片不改变附件内容大小校验，不实现流式 JSON 编码、ZIP、加密或导入恢复。

## 方案自审核

- TDD 先行：新增小上限下导出失败且不留下目标目录的用例。
- 上限使用 `Int` 表示编码后的 manifest 字节数，拒绝非正配置。
- 默认上限与 `MediaArtifactAttachmentPackageValidator` 保持一致，调用方可以显式调整。
- 导出仍使用原子目标目录保护，manifest 超限会触发整目录清理。
- 聚焦验证：`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactPackageValidatorTests|MediaArtifactAttachmentExporterTests'`。
- 额外验证：SwiftLint、iOS SDK 语法解析、`scripts/check-docs.sh` 和 `git diff --check`。
- 不运行 CI、全量验证或 App 构建，以节省 CI 额度。

## 实施与验证

已在 `MediaArtifactAttachmentExporter` 增加 `maxManifestBytes`，默认 1 MiB。编码后的 manifest 超限或配置为非正数时抛出明确错误，目标目录仍由上一切片的原子保护负责清理。

本地验证：Data 聚焦测试 14 项通过，SwiftLint 通过，iOS SDK 语法解析通过（仅有 sysroot 与目标架构提示），`scripts/check-docs.sh` 和 `git diff --check` 通过。未运行 CI、全量验证或 App 构建。

## 剩余风险

当前上限在 JSONEncoder 生成 Data 后检查，不能完全避免编码瞬间的内存峰值。后续仍需评估流式 manifest 编码、磁盘空间预检和完整恢复包设计。
