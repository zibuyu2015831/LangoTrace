# 附件导出包校验专项审查

状态：Verified

## 审查范围

- 任务方案：`docs/plans/active/2027-01-02-feature-attachment-export-validation.md`
- 代码快照：`6b2dc37a5f6981d09651f58345209a7b33112480`
- 基础分支：`feat/attachment-export-foundation`
- 范围：附件目录 manifest 只读校验、导出 artifact ID 路径保护和 Data 聚焦测试

## 对抗式检查

- 未知 manifest 版本在读取任何附件前拒绝。
- 校验要求 manifest 空间有效，并可由调用方绑定到期望空间。
- artifact ID 与相对路径必须唯一，拒绝 NUL、绝对路径、`.`、`..`、路径分隔符和路径名不匹配。
- 逐组件检查目录和普通文件，解析后的路径必须仍在包根目录下，拒绝符号链接越界。
- 逐块核对文件大小和 SHA-256，文件缺失、篡改或读取失败都停止校验。
- 校验服务只读，不写数据库、不移动、不覆盖、不删除导出包。
- 导出器拒绝不安全 artifact ID，避免数据库中的异常值生成越界目标路径。

## 验证记录

- `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactPackageValidatorTests|MediaArtifactAttachmentExporterTests'`
  - 8 项通过，2 个 suite 通过。
- SwiftLint 对变更 Swift 文件通过，无错误。
- iOS SDK 语法解析通过。输出只有当前 SDK 与 macOS 目标不一致的环境警告。
- `scripts/check-docs.sh` 通过。
- `git diff --check` 通过。

本轮没有运行 `scripts/verify.sh`、全量 App 构建或远端 CI，以节省 CI 额度并保持本地聚焦验证策略。

## 剩余风险

- 校验只证明目录在校验时与 manifest 一致，不提供真实性或防篡改密钥。
- 尚未将校验器接入 ZIP、数据库恢复、导入确认或三端文件面板。
- 尚未实现空间映射、删除传播、低磁盘恢复和加密备份。
