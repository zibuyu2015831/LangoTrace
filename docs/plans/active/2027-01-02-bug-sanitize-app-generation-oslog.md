# App 生成日志去除原始错误描述

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 用户确认记录

用户已授权自主推进隐私和可靠性修复。本任务只调整 AppEnvironment 的 OSLog 文本，不改变业务错误传播、持久化失败分类或用户可见文案。

## 需求与现状

`LangoTraceApp/AppEnvironment.swift` 的学习材料生成与分析闭包在 credentialMissing 和 unknown 分支把 `String(describing: error)` 以 `.public` 写入 `generationLogger`。错误实例描述可能包含底层 Keychain、GRDB、URLSession 或 Provider 信息，违反最小披露边界。

## 目标与范围

- credentialMissing 日志只保留固定 `credentialMissing` 类别。
- unknown 日志只保留固定 `unknown` 类别。
- 生成和分析的业务返回、持久化 failure category、AI request log 保持不变。
- 仅修改 AppEnvironment 的四处日志调用，并增加 source-contract 测试。
- 不处理已独立修复的 Data diagnostic sanitizer，也不处理 Speech 音频 session 日志。

## TDD 落点

先在 `LangoTraceAppTests/AppEnvironmentGenerationLogPrivacyTests.swift` 读取 `LangoTraceApp/AppEnvironment.swift`，断言四个 catch 分支使用固定类别且不含 `String(describing: error), privacy: .public`。该测试在生产代码未修改时失败。再替换四处日志文本，运行测试转绿。

聚焦验证：

- `xcodebuild -project LangoTrace.xcodeproj -scheme LangoTrace-macOS -destination 'platform=macOS' -only-testing:LangoTraceAppTests/AppEnvironmentGenerationLogPrivacyTests test`
- 如环境无法完成 App 测试，至少执行 `xcodebuild ... build` 或由 CI 运行完整 App target。
- `scripts/check-docs.sh`
- `git diff --check`

## 自审核

- 业务返回不依赖日志内容，因此替换不会改变生成/分析状态机。
- credentialMissing 枚举没有关联 payload，但固定类别更稳定，也避免未来错误扩展泄露。
- unknown 可能来自数据库或框架错误，固定类别可避免路径、SQL 或响应内容进入公开 OSLog。
- source-contract 测试验证隐私边界，避免依赖不可观测 OSLog 采集。

## 剩余风险

历史 OSLog 已写出的内容无法通过本次源码修改回溯清理。Speech `TTSAudioPlaybackService.swift` 仍公开音频 session 的 `localizedDescription`，需另开低优先级评估。

## 实施与验证记录

- 已在分支 `fix/app-log-error-sanitization` 完成提交 `83a1cefd`，将四处公开原始错误描述改为固定类别文本。
- 先运行 source-contract 测试得到预期失败，随后生产代码修改后测试通过。
- 聚焦命令 `xcodebuild -project LangoTrace.xcodeproj -scheme LangoTrace-macOS -destination 'platform=macOS' -only-testing:LangoTraceAppTests/AppEnvironmentGenerationLogPrivacyTests test` 通过，执行 1 个测试。
- `scripts/check-docs.sh` 通过，`git diff --check` 通过。
- 构建输出只有 App Intents 元数据工具提示缺少 AppIntents.framework 依赖的 warning，不影响测试结果。
