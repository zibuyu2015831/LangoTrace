# 附件导出基础专项审查

状态：Verified

## 审查范围

- 任务方案：`docs/plans/active/2027-01-02-feature-attachment-export-foundation.md`
- 代码快照：`877f1d5f6ea1443ba9023ad2eea345d346dcddfe`
- 代码范围：Core 导出 manifest、Data 文件复制 seam、附件目录导出服务和 Data 聚焦测试
- 依赖范围：照片原图引用、练习录音 typed metadata、有效语言空间和媒体文件状态

## 对抗式检查

- 查询同时限制有效语言空间、ready 状态和未失效媒体，已删除空间不会导出。
- 照片必须存在 ready 的 `entry_photo_attachments` 引用，练习录音必须存在 `practice_recording_artifacts` 引用。
- 缩略图、TTS、pending、失效和其他派生资产不会进入候选集合。
- 导出文件名只使用 artifact ID 和受控扩展名，不把数据库相对路径直接暴露到目标目录。
- 复制先写 `.partial`，随后核对实际字节数并计算 SHA-256，单文件失败会删除本次已写文件。
- 缺失文件和空间隔离均有自动化用例。测试还验证失败时不留下 manifest 或已写入的前置文件。
- manifest 只保存 artifact 元数据和校验信息，不保存正文、密钥、凭证或诊断日志。

## 验证记录

- `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactAttachmentExporterTests|LocalMediaArtifactFileStoreTests'`
  - 9 项通过，2 个 suite 通过。
- `/opt/homebrew/bin/swiftlint lint --quiet ...`
  - 退出成功，无错误。仓库既有风格警告不影响本切片。
- `xcrun swiftc -parse -sdk "$(xcrun --sdk iphoneos --show-sdk-path)" ...`
  - 退出成功。命令输出仅有当前 SDK 与 macOS 目标不一致的环境警告。
- `scripts/check-docs.sh`
  - 通过。
- `git diff --check`
  - 通过。

本轮没有运行 `scripts/verify.sh`、全量 App 构建或远端 CI，以节省 CI 额度并保持本机轻量验证策略。

## 剩余风险

- 当前是目录导出基础，不是可恢复备份包。ZIP、加密、口令、导入、删除传播、空间映射和恢复覆盖仍需独立方案。
- 当前没有三端文件面板、系统授权流程或低磁盘空间人工验收。
- 数据库中的 `byte_size` 与实际文件不一致会使导出失败，调用方仍需提供用户可重试的错误反馈。
