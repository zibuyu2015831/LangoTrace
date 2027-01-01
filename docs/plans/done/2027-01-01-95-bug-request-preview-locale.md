# 请求预览的本地草稿标识与界面语言

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 自审核

用户授权持续开发。核对产品本地优先原则、ADR-005、ADR-008、规范 003、005 第 4.3 节、006、008 至 010。iPad 与 Mac 请求卡在真实外发投影下也显示本地草稿，标题和描述依赖全局语言，语伴确认时缓存了解析后的文案。目录中 30 个 requestPreview 键有 18 个仅有中英文。外发说明应服从当前场景语言，不改正文、目标语和提供方。只修正展示，保留数据来源、确认代次、接收方检查和用户显式触发。无新增 Provider、网络、日志或权限。

## TDD 与风险

先在 UI 的 RequestPreviewCardTests 覆盖投影、不可用、草稿三种状态的真实标识，模拟全局英语与窗口语言不一致，检查所有键和格式占位符。CompanionConsentPreviewTests 覆盖同一份授权说明切换语言仍保持接收方、内容类别和代次，旧授权不复活。使用 swift test --package-path Packages/LangoTraceUI --jobs 2 --filter 'RequestPreviewCardTests|CompanionConsentPreviewTests|PremiumUIBehaviorTests|CompanionMemoryPreviewModelTests|InterfaceLanguageReactivityTests'。SwiftFormat、SwiftLint、scripts/check-docs.sh。CI 仅跑现有受影响范围。风险为长句换行、翻译术语与系统读屏，待实机和语言审校。

## 对抗复核修订

构造错误投影后，八个语言用例都出现空白条目。不能只过滤错误项后继续承诺其余项目安全。AppEnvironment 的异步缓存尚未就绪、读取失败、未配置都可能返回 nil，无法据此宣称不会发送。没有可靠预览时统一显示「暂时无法确认发送内容」，不显示外发清单、排除承诺或草稿锁。按 AIRequestProjections 两个材料工厂检查仅单个记录正文或学习文本、接收方和模型非空、类别不冲突。此为界面状态，不能据此推断实际请求会被拦截。

## 验证结果

先复现 18 个缺译键，新增窗口语言接口前测试编译失败。对抗用例在八种语言下复现空白类别，加入错误投影和不确定状态检查后通过。上述过滤器另加 CompanionCandidatePresentationTests、CompanionTopicSourcing、PageClosureStateTests，共 8 组 79 项通过。7 个 Swift 文件通过格式和静态检查。30 个预览键覆盖八种语言，格式参数保持一致。手动项见[专项审查](../../review/rounds/2027-01-01-request-preview-locale/README.md)。未更改发送逻辑或配置刷新机制。
