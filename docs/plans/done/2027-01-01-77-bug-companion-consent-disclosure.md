# 语伴画像和话题授权的准确披露

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 授权和严格自审核

用户授权主动处理体验和隐私问题。对照 ADR-005、006、008、规范 003、005、006、008、009、010、授权预览模型、Prompt 注册表和 LM03-S4a。普通对话的授权卡误用显式提取标签，写作风格缺乏等级上限信息，已有两个全局授权与单会话开关的范围不清。默认配置名和模型缺失仍能显示占位并写入长期选择。

- 授权卡单列当前选择可能附加的内容、普通对话上下文、排除项。显示跨空间和提供方切换时的授权范围。明确可能选取至多五条生活事实、条件性的风格等级和单条话题正文，避免暗示每次都有相关资料。提供方与模型必须具名。沿用一张卡一次决策，不改外发、默认设置和撤销逻辑。
- TDD 在 CompanionConsentPreviewTests 先覆盖两类授权、缺失身份、重复或缺少基本类别、混入不同授权、八语言文案和普通对话与提取的标签区分。保留既有授权过期测试。聚焦 swift test --package-path Packages/LangoTraceUI --jobs 2 --filter 'Companion|RequestPreview'。SwiftFormat、SwiftLint、scripts/check-docs.sh，三端构建交 CI。风险为翻译语气、长文本可访问性和小窗口需后续设备验收。

## 结果

新增披露和翻译测试先失败。对抗检查再加入占位接收方和重复排除类别，两者修复后上述聚焦命令 108 项通过，20 个字段覆盖八种语言。SwiftFormat、SwiftLint 与 scripts/check-docs.sh 通过。专项审查见 [披露审查](../../review/rounds/2027-01-01-companion-consent-disclosure/README.md)。三端构建由 PR CI 执行，真机大字与读屏仍需验收。
