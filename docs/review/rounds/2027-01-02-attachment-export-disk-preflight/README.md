# 附件导出磁盘空间预检专项审查

状态：Verified
审查日期：2027-01-02
代码快照：`7ba30ca7`
对应方案：[`2027-01-02-bug-attachment-export-disk-preflight.md`](../../../plans/active/2027-01-02-bug-attachment-export-disk-preflight.md)

## 触发原因

附件导出此前会直接开始复制，低磁盘时只能依赖中途写入失败。需要在目标目录创建和附件复制前尽早拒绝明显无法容纳的导出请求。

## 变更核对

- 导出器读取目标目录父路径所在卷的可用容量。
- 最低需求为候选附件声明总量加 manifest 上限，使用 `Int64` 溢出检查。
- 容量不足抛出 `insufficientDiskSpace`，容量无法读取抛出 `diskCapacityUnavailable`。
- 候选负数大小和需求累加溢出分别返回明确错误。
- 容量读取器可注入，测试不依赖真实低磁盘环境。
- 预检失败发生在目标目录创建前，已有目标保护和失败清理继续有效。

## 对抗式检查

1. 注入零容量读取器，确认导出在复制前失败且目标目录不存在。
2. 复跑默认系统容量读取，确认正常导出仍能通过。
3. 复跑 manifest 上限、已有目录拒绝、缺失源清理、非法 artifact ID 和 validator 回归。
4. 检查需求计算包含 manifest 预算并保持 `Int64` 溢出安全。
5. 确认容量预检没有取代后续实际字节数和 SHA-256 校验。

## 验证结果

```text
swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactPackageValidatorTests|MediaArtifactAttachmentExporterTests'
15 tests in 2 suites passed
```

- SwiftLint：通过，无输出。
- iOS SDK 语法解析：通过。仅有本机 iOS sysroot 与 macOS 目标架构提示。
- `scripts/check-docs.sh`：通过。
- `git diff --check`：通过。
- 未运行 `scripts/verify.sh`、App 构建或远端 CI，以节省本地资源和 CI 额度。

## 剩余风险

- 预检和实际复制之间存在时间窗口，其他进程仍可能消耗空间。
- 文件系统 metadata、目录项、加密容器和压缩开销未精确计入。
- ZIP、加密、导入恢复和三端构建仍未完成。
