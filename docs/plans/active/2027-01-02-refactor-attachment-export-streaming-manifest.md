# 附件导出 manifest 流式编码

状态：Implemented
自审核状态：Reviewed
类型：refactor
创建日期：2027-01-02
最后更新日期：2027-01-02

- Branch: `perf/attachment-export-streaming-manifest`
- Base: `fix/attachment-export-disk-preflight`

## 目标与范围

附件导出器不再一次性编码完整 manifest `Data`。在保留 manifest 可解码格式、大小上限、取消和失败清理的前提下，逐块写入 `.partial` 文件，并在完成后原子移动，降低大量附件导出时的瞬时内存峰值。

本切片不改变附件筛选、哈希、磁盘预检、ZIP、加密或导入恢复。

## 方案自审核

- TDD 落点：复用有效导出解码、manifest 超限清理和完整聚焦回归，确保编码行为和错误边界不变。
- 每次写块前检查取消，写入累计字节超过上限立即失败。
- manifest 先写 `.partial`，成功后移动到最终文件，失败删除 partial 并由外层清理目录。
- JSON 字符串字段继续交给 JSONEncoder 做转义，避免手写转义错误。
- 聚焦验证：`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactPackageValidatorTests|MediaArtifactAttachmentExporterTests'`。
- 额外验证：SwiftLint、iOS SDK 语法解析、`scripts/check-docs.sh` 和 `git diff --check`。
- 不运行 CI、全量验证或 App 构建，以节省 CI 额度。

## 实施与验证

已将 manifest 写入改为逐块 JSON 编码。每个附件条目单独编码后写入 `.partial` 文件，累计大小和取消在每个块前检查，成功后原子移动到 `attachments-manifest.json`。外层失败清理继续删除整个导出目录。

本地验证：Data 聚焦测试 16 项通过，SwiftLint 通过，iOS SDK 语法解析通过（仅有 sysroot 与目标架构提示），`scripts/check-docs.sh` 和 `git diff --check` 通过。未运行 CI、全量验证或 App 构建。

## 剩余风险

返回值仍保留完整文件元数据数组，manifest JSON 本身不再一次性驻留。文件句柄写入期间的磁盘错误仍需依赖失败清理，未来完整备份包仍需独立方案。
