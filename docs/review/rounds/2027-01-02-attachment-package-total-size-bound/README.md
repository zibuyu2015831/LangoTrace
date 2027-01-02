# 附件包总大小上限专项审查

状态：Verified

## 审查范围

- 任务方案：`docs/plans/active/2027-01-02-bug-attachment-package-total-size-bound.md`
- 代码快照：`6411e5a79f7d3681f3b6a437d5bfa819d2e83ae8`
- 基础分支：`fix/attachment-manifest-size-bound`
- 范围：manifest 声明总大小预检、Int64 溢出保护和附件校验回归

## 对抗式检查

- 调用方可以传入总字节数上限，超限包在读取附件前失败。
- 负数上限被视为非法 manifest 配置。
- 每个声明的 byteSize 必须非负，累加使用 `addingReportingOverflow`，溢出立即失败。
- 默认总大小上限为 nil，现有校验调用保持兼容。
- 逐文件实际字节数和 SHA-256 校验仍然执行，声明值不能替代内容校验。

## 验证记录

- `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactPackageValidatorTests|MediaArtifactAttachmentExporterTests'`
  - 10 项通过，2 个 suite 通过。
- SwiftLint 对变更 Swift 文件通过，无错误。
- iOS SDK 语法解析通过。输出只有当前 SDK 与 macOS 目标不一致的环境警告。
- `scripts/check-docs.sh` 通过。
- `git diff --check` 通过。

本轮没有运行 `scripts/verify.sh`、全量 App 构建或远端 CI，以节省 CI 额度。

## 剩余风险

- 总大小上限依赖 manifest 声明值，仍需逐文件校验。
- 尚未执行真实卷空间预检，单文件上限、ZIP 解压限制、导入失败清理、加密和恢复流程仍需后续方案。
