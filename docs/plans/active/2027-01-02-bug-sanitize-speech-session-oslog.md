# TTS 音频会话日志去除原始错误描述

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 目标

避免 `TTSAudioPlaybackService` 在公开级别的 OSLog 中写入 `AVAudioSession` 原始错误描述。平台错误可能包含设备路径、路由信息或系统内部细节，日志只保留稳定类别和当前音频会话类别。

## 范围

- 将 `error.localizedDescription` 替换为固定的 `sessionActivationFailed` 类别。
- 保留当前 TTS 播放失败映射、软失败行为和音频会话类别字段。
- 通过源代码契约测试锁定不再使用公开原始错误描述。

## 不做什么

- 不改变 AVAudioSession 激活策略。
- 不改变 `TTSAudioPlaybackEngineError` 或播放回调。
- 不修改持久化数据库、导出格式或用户可见文案。

## TDD 与验证

先在 Speech package 测试中加入失败契约，确认生产源码不含 `error.localizedDescription, privacy: .public`，并要求固定 `sessionActivationFailed` 文案，再改生产代码。聚焦命令为：

`swift test --package-path Packages/LangoTraceSpeech --jobs 2 --no-parallel --filter TTSAudioPlaybackPrivacyTests`

完成后运行 `scripts/check-docs.sh` 和 `git diff --check`。不运行全量验证脚本。

## 风险

日志中的既有历史原始描述不会回溯清理。平台系统日志本身仍可能包含系统生成的其他诊断信息，本切片只收紧本服务写入的字段。

## 实施与验证记录

- 生产日志改为固定 `sessionActivationFailed` 类别，保留音频会话类别，不再公开 `localizedDescription`。
- TDD 先失败后通过。隐私契约与既有播放服务聚焦测试共通过 8 项，命令为 `swift test --package-path Packages/LangoTraceSpeech --jobs 2 --no-parallel --filter 'TTSAudioPlaybackPrivacyTests|TTSAudioPlaybackServiceTests'`。
- `scripts/check-docs.sh` 和 `git diff --check` 已通过。恢复开发后，与 App 生成日志修复一并提交到 fix/public-error-log-privacy，复用一次 CI。重新运行 Speech 聚焦测试通过 8 项，SwiftFormat 0.64.8 与 SwiftLint 无错误。
