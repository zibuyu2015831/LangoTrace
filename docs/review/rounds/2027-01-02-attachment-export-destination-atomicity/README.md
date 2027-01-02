# 附件导出目标目录原子性专项审查

状态：Verified
审查日期：2027-01-02
代码快照：`b2b835aa`
对应方案：[`2027-01-02-bug-attachment-export-destination-atomicity.md`](../../../plans/active/2027-01-02-bug-attachment-export-destination-atomicity.md)

## 触发原因

附件导出服务此前会在已有目标目录内写入并覆盖同名文件。任一后续附件缺失或 manifest 写入失败时，已存在的目标内容可能被破坏，失败目录也可能留下半成品。

## 变更核对

- 导出开始时检查目标路径，已有文件或目录统一抛出 `destinationExists`。
- 目标检查发生在候选读取和目标目录创建前，不会触碰已有内容。
- 本轮创建目标目录后，复制、哈希或 manifest 写入任一失败都会删除整个目录。
- 既有 manifest、附件筛选、字节数和 SHA-256 校验保持不变。
- 测试夹具改用结构化输入，相关 SwiftLint 错误和新增行宽提示已清理。

## 对抗式检查

1. 预先创建带有 marker 文件的目标目录，确认导出失败且 marker 内容不变。
2. 让候选集合中后续附件缺失，确认已复制的前置附件、manifest 和整个目标目录都会被清理。
3. 复跑有效导出，确认照片原图和练习录音仍能生成完整 manifest。
4. 复跑非法 artifact ID，确认目标路径不会在失败前被创建。
5. 检查取消、文件 hash 和实际字节数路径没有被目标目录保护改写。

## 验证结果

```text
swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactPackageValidatorTests|MediaArtifactAttachmentExporterTests'
12 tests in 2 suites passed
```

- SwiftLint：通过，无输出。
- iOS SDK 语法解析：通过。仅有本机 iOS sysroot 与 macOS 目标架构提示。
- `scripts/check-docs.sh`：通过。
- `git diff --check`：通过。
- 未运行 `scripts/verify.sh`、App 构建或远端 CI，以节省本地资源和 CI 额度。

## 剩余风险

- 目标检查和目录创建之间仍存在其他进程抢先创建路径的竞态。
- 当前仍是目录导出基础，不包含 ZIP、加密、磁盘空间预检、导入恢复或原子替换。
- 三端构建与签名环境未在本轮复验。
