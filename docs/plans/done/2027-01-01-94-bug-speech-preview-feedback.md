# 设置页样例试听反馈

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 自审核

按用户授权独立修复。复核 TTS workflow、规范 003、005 至 011、ADR-005、TTS 和本地媒体备忘录。AppEnvironment 忽略播放错误，试听按钮固定显示两秒播放态。测试 Provider 成功与本机能否启动试听是两个独立事实。修正本地反馈，保留探测状态。保留语言空间、端点与 voice 作用域和固定低敏测试文本。无新 AI 请求、文件、缓存、fingerprint、同步、备份、权限或日志。短期资源只在用户点击后交 Speech 播放，过期时提示手动重新测试，不自动联网。

## 交互与风险

启动中禁用重复点击。仅在启动成功后短暂反馈，避免暗示能跟踪真实结束时间。失败在原行下方提供本地化提示，不显示异常详情。缺失样例引导关闭后重测，播放失败可以原地重试。替换样例或退出页面应撤销待处理的状态更新，避免旧任务覆盖新结果。已开始的短音频仍按 Speech 既有生命周期结束。紧凑面板容纳多行提示，兼顾读屏。对照设计规范及 huashu-design 的信息层级与状态反馈原则。

## 验证

先在 UI 的 SpeechPreviewFeedbackTests 复现错误、重试、重复触发、失效样例、取消和迟到结果。用 swift test --package-path Packages/LangoTraceUI --jobs 2 --filter 'SpeechPreviewFeedbackTests|TTSProviderSettingsTests|AIProviderSettingsProbeTests'，补查本地化覆盖。SwiftFormat、SwiftLint、scripts/check-docs.sh。App 总装配的必要改动交远端 CI，完整三端检查按现有范围器运行。使用合成资源，无真实音频播放或远端请求。对照人工检查更新文档。

## 对抗复核补充

等待内存资源的过程中关闭面板，原播放服务没有检查取消，即使 UI 已丢弃结果，仍可能启动播放器。保留原播放生命周期，在读取前后及启动前检查取消。先在 Speech 的 TTSAudioPreviewPlaybackServiceTests 用在读取阶段取消的合成存储验证错误分类和未创建播放器。单独运行 swift test --package-path Packages/LangoTraceSpeech --jobs 2 --filter cancelledPreviewRead。不会触发实际播放。

## 结果

先因反馈类型与抛错动作缺失而失败。补齐反馈后，原两语标签与新增文案的覆盖断言失败，随后扩到八语。Speech 合成存储在读取时取消，初版返回样例缺失，增加检查后正确抛出取消。UI 在原过滤器外增加 AIProviderSettingsStoreTests、InterfaceLanguageReactivityTests 和 AIProviderSettingsMoreTests，合计 78 项通过。Speech 取消测试 1 项通过，SwiftFormat 通过，SwiftLint 仅报旧文件既有提示。

以 ImageRenderer 检查 280 点宽的 macOS 合成行。先发现标签回退英文，补齐后发现德文单字母折行，改用 ViewThatFits 后复看德文、俄文重试和中文失效状态。临时探针与截图已移除。未操作真实音频、远程 Provider 或真机读屏。详见[专项审查](../../review/rounds/2027-01-01-speech-preview-feedback/README.md)。
