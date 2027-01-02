# 附件 manifest 大小上限专项审查

状态：Verified

## 审查范围

- 任务方案：`docs/plans/active/2027-01-02-bug-attachment-manifest-size-bound.md`
- 代码快照：`55790c85ecda2701a752a684fccc4ee2effcea50`
- 基础分支：`feat/attachment-export-validation`
- 范围：附件 manifest 读取上限、取消传播、Data 聚焦测试和路径校验回归

## 对抗式检查

- 文件属性超过上限时在 JSON 解码前拒绝。
- 文件在属性检查后继续增长时，分块读取最多只保留上限加一个字节，不会无界分配。
- 清单读取每个块检查取消，文件读取异常不会暴露正文。
- 默认上限为 1 MiB，测试可传入更小上限。
- 既有版本、空间、路径、重复项、普通文件、字节数和 SHA-256 校验继续通过。

## 验证记录

- `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactPackageValidatorTests|MediaArtifactAttachmentExporterTests'`
  - 9 项通过，2 个 suite 通过。
- SwiftLint 对变更 Swift 文件通过，无错误。
- iOS SDK 语法解析通过。输出只有当前 SDK 与 macOS 目标不一致的环境警告。
- `scripts/check-docs.sh` 通过。
- `git diff --check` 通过。

本轮没有运行 `scripts/verify.sh`、全量 App 构建或远端 CI，以节省 CI 额度。

## 剩余风险

- 上限只约束 manifest，不限制附件单文件大小、总包大小或导入目标磁盘空间。
- 尚未接入 ZIP、加密、导入恢复和三端文件面板。
