# 附件包单文件大小上限专项审查

状态：Verified
审查日期：2027-01-02
代码快照：`843bf595`
对应方案：[`2027-01-02-bug-attachment-package-file-size-bound.md`](../../../plans/active/2027-01-02-bug-attachment-package-file-size-bound.md)

## 触发原因

附件包校验已经具备 manifest 大小上限和声明总大小上限，但单个附件仍可通过异常大的 `byteSize` 进入文件读取阶段。导入恢复尚未实现，本轮先补上恢复前目录校验的单文件预算边界。

## 变更核对

- `MediaArtifactAttachmentPackageValidator` 新增可选 `maxFileBytes`，默认保持不限制。
- manifest 中的单文件 `byteSize` 在打开文件前检查，超限抛出 `fileBytesTooLarge`。
- 负数单文件上限拒绝为 `invalidManifest`，不改变既有总大小上限行为。
- 实际字节数、SHA-256、路径、空间和普通文件校验继续执行，声明上限不替代完整性校验。
- 规范 007、media-artifacts 实现地图和本地回归手册已同步当前事实。

## 对抗式检查

1. 先用 6 字节上限验证 7 字节附件在文件打开前失败。
2. 用 7 字节上限验证同一附件可以继续通过全部实际字节数和哈希校验。
3. 复跑 manifest 上限、总大小上限、路径穿越、重复项、空间不匹配、缺失文件和篡改内容用例。
4. 检查默认 `nil` 配置不改变原有验证路径。
5. 检查 `Int64` 比较和负数配置，不使用隐式窄化或无界读取。

## 验证结果

```text
swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactPackageValidatorTests|MediaArtifactAttachmentExporterTests'
11 tests in 2 suites passed
```

- SwiftLint：通过。
- iOS SDK 语法解析：通过。仅有本机 iOS sysroot 与 macOS 目标架构提示。
- `scripts/check-docs.sh`：通过。
- `git diff --check`：通过。
- 未运行 `scripts/verify.sh`、App 构建或远端 CI，以节省本地资源和 CI 额度。

## 剩余风险

- 上限仍依赖 manifest 声明值，真实字节数和 SHA-256 校验仍是必要的后续步骤。
- ZIP、加密、导入恢复、磁盘空间预检、失败清理和用户可见错误反馈仍未实现。
- 三端构建与签名环境未在本轮复验。
