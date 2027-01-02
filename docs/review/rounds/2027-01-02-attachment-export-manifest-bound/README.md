# 附件导出 manifest 大小上限专项审查

状态：Verified
审查日期：2027-01-02
代码快照：`777db9fe`
对应方案：[`2027-01-02-bug-attachment-export-manifest-bound.md`](../../../plans/active/2027-01-02-bug-attachment-export-manifest-bound.md)

## 触发原因

附件导出器此前会把完整 manifest 编码成 `Data` 并直接写入目录。只读校验器虽然已有 1 MiB 上限，导出阶段仍可能先生成过大的 manifest。

## 变更核对

- `MediaArtifactAttachmentExporter` 新增 `maxManifestBytes`，默认 1 MiB。
- 非正配置抛出 `invalidManifestLimit`，不会创建目标目录。
- 编码后的 manifest 超限抛出 `manifestTooLarge`，沿用目录级失败清理。
- 默认导出、目标目录保护、附件实际字节数和 SHA-256 校验保持不变。
- 规范、实现地图、回归手册、deferred 备忘录和任务方案已同步。

## 对抗式检查

1. 以 1 字节上限导出空附件空间，确认超限且目标目录不存在。
2. 以 0 字节上限导出，确认配置错误在文件系统写入前失败。
3. 复跑完整导出路径，确认照片和练习录音仍生成有效 manifest。
4. 复跑已有目标拒绝、缺失源清理、非法 artifact ID 和全部 validator 用例。
5. 检查上限只约束编码后的 manifest，不替代附件内容、总量和哈希校验。

## 验证结果

```text
swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactPackageValidatorTests|MediaArtifactAttachmentExporterTests'
14 tests in 2 suites passed
```

- SwiftLint：通过，无输出。
- iOS SDK 语法解析：通过。仅有本机 iOS sysroot 与 macOS 目标架构提示。
- `scripts/check-docs.sh`：通过。
- `git diff --check`：通过。
- 未运行 `scripts/verify.sh`、App 构建或远端 CI，以节省本地资源和 CI 额度。

## 剩余风险

- 当前是在 JSONEncoder 生成 `Data` 后检查大小，编码瞬间仍可能产生较高内存峰值。
- ZIP、加密、磁盘空间预检、导入恢复和三端构建仍未完成。
