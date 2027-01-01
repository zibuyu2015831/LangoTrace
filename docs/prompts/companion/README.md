# Language Companion Prompt Registry

语伴的 Prompt 由 LangoTraceAI 内置 registry 管理。文档保存英文 canonical、中文审阅版本、输出边界和隐私范围。

- [主回复 Prompt](system.md)
- [滚动摘要 Prompt](summary.md)
- [候选提取 Prompt](extraction.md)
- [Style 受控片段](style.md)

当前 Prompt 的非敏感元数据由 `Packages/LangoTraceAI/Sources/LangoTraceAI/PromptPresetCatalog.swift` 统一登记。该目录不保存用户对话、生活记录、长期记忆或凭证。
