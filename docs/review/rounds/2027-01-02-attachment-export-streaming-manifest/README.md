# 附件导出 manifest 流式编码专项审查

状态：Verified
审查日期：2027-01-02
代码快照：`9132e3c7`
对应方案：[`2027-01-02-refactor-attachment-export-streaming-manifest.md`](../../../plans/active/2027-01-02-refactor-attachment-export-streaming-manifest.md)

## 触发原因

导出器此前使用 JSONEncoder 一次性构造完整 manifest `Data`。附件数量增大时，manifest 大小上限虽然能拒绝结果，却不能避免编码瞬间的内存峰值。

## 变更核对

- manifest 先写入 `.partial` 文件，再原子移动为最终文件。
- 顶层字段和每个附件条目分块写入，每个块检查取消和累计字节数。
- 字符串字段和附件条目仍由 JSONEncoder 负责转义和编码。
- 超限、取消和文件写入失败都会删除 partial，外层继续清理整个导出目录。
- 现有 manifest 解码、大小边界、磁盘预检、目标目录保护和附件完整性校验保持不变。

## 对抗式检查

1. 运行有效导出并重新解码 manifest，确认流式输出仍符合 Core Codable 模型。
2. 以 1 字节 manifest 上限触发失败，确认没有留下目标目录或 partial 文件。
3. 复跑非正上限、低空间、容量不可用、已有目标、缺失源和非法 ID 用例。
4. 检查每个写块都有取消检查，累计大小不会绕过 `maxManifestBytes`。
5. 确认返回值只保留结构化文件元数据，不再保留完整 manifest JSON Data。

## 验证结果

```text
swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactPackageValidatorTests|MediaArtifactAttachmentExporterTests'
16 tests in 2 suites passed
```

- SwiftLint：通过，无输出。
- iOS SDK 语法解析：通过。仅有本机 iOS sysroot 与 macOS 目标架构提示。
- `scripts/check-docs.sh`：通过。
- `git diff --check`：通过。
- 未运行 `scripts/verify.sh`、App 构建或远端 CI，以节省本地资源和 CI 额度。

## 剩余风险

- 返回的 `[MediaArtifactExportFile]` 仍会随附件数量增长，这是调用方需要的 manifest 结构。
- ZIP、加密、磁盘空间动态变化处理、导入恢复和三端构建仍未完成。
