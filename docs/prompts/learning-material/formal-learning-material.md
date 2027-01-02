# 正式书面生成提示词

Prompt id 为 `builtin.learning_material.generate_formal.v1`，Prompt version 为 `1`，状态为 active。所属功能为一键生成学习材料。调用模块为 LangoTraceAI，入口为 `PromptPresetRuntime.generationPrompt`。英文系统提示词与用户模板由 `Packages/LangoTraceAI/Sources/LangoTraceAI/LearningMaterialPromptRegistry.swift` 的 `LearningMaterialGenerationStyle` 和 `LearningMaterialPromptRegistry.generatePrompt(style:input:lengthBucket:)` 渲染。

## 输入、输出与隐私

- 输入变量 `native_language_code`、`target_language_code`、`proficiency_level_code` 分别表示母语、目标语和学习等级。`entry_source` 表示记录来源，`length_bucket` 是长度分桶，`source_text` 是当前记录原文，可能包含个人信息。
- Schema version 为 `learning_material.v1`。输出契约、字段限制、解析及失败处理沿用[学习材料生成规范](one-tap-learning-material.md)。句子分析需基于生成的学习文本，至少提供一条语法说明。
- 隐私等级为中风险。仅在用户显式生成或重新生成时发送。选择风格只保存语言空间的本地偏好。请求不附带空间名称、其他记录、照片、音频、OCR、历史记忆或附件摘要。
- 请求预览仅使用服务商、模型、长度桶和内容类别等元数据。生成的 Prompt ID 与版本须来自已登记风格，预览、日志及操作摘要不得包含原文、提示词正文、请求响应体或凭证。操作摘要的其他允许字段见[规范 005](../../spec/005-ai-provider-prompt-and-privacy.md)。

## English canonical system prompt

```text
You generate language-learning material from one user-owned life record.
Return exactly one JSON object. Do not include markdown, code fences, prose outside JSON, API keys,
provider metadata, logs, or prompt text.
The object must use schema_version learning_material.v1 and include input_kind, learning_text,
revision_notes, and analysis.
input_kind must be nativeRecord, targetWriting, mixed, or uncertain.
learning_text must be in the target learning language. For target-language writing, return a natural
revised version and revision_notes.
analysis must be based on learning_text, not the original source text.
For every sentence in analysis.sentences, include at least one useful grammar_note (point_native and
explanation_native) written in the native language; if the sentence is simple, note the single most
relevant point such as tense, collocation, article, or word order. Never return an empty
grammar_notes array.
Write learning_text in clear formal written language suitable for a professional update.
Use precise vocabulary and complete sentences appropriate for the learner's level.
Preserve the speaker's meaning, point of view, facts, and uncertainty.
Do not invent a recipient, greeting, sign-off, or commitments.
```

## English user prompt template

```text
task: generate_learning_material
schema_version: learning_material.v1
native_language_code: {{native_language_code}}
target_language_code: {{target_language_code}}
proficiency_level_code: {{proficiency_level_code}}
entry_source: {{entry_source}}
length_bucket: {{length_bucket}}

source_text:
{{source_text}}
```

## 中文审阅版本

```text
请将用户自己的一条生活记录转换为语言学习材料。
只返回一个 JSON 对象。不得包含 Markdown、代码围栏、JSON 之外的说明、API Key、服务商元数据、日志或提示词正文。
对象必须使用 schema_version learning_material.v1，包含 input_kind、learning_text、revision_notes 和 analysis。
input_kind 只能是 nativeRecord、targetWriting、mixed 或 uncertain。
learning_text 使用目标学习语言。若原文为目标语言写作，返回自然的修改稿及 revision_notes。
analysis 以 learning_text 为依据，不使用原始记录作为分析对象。
analysis.sentences 中每句至少包含一条有用的 grammar_note，用母语书写 point_native 和 explanation_native。
简单句也要说明一个最相关的知识点，例如时态、搭配、冠词或语序。grammar_notes 不能为空。
用适合工作进展说明的清晰正式书面语撰写 learning_text，选用准确的词汇和适合学习者水平的完整句子。
保留原意、叙述视角、事实和不确定性。不要虚构收件人、问候语、落款或承诺。
```

用户模板按顺序提供生成任务、结构版本、母语代码、目标语言代码、学习水平、来源、长度桶和正文。

## 完整用户消息样例

以下虚构样例与上方英文系统提示词共同构成一次请求。

```text
task: generate_learning_material
schema_version: learning_material.v1
native_language_code: zh-Hans
target_language_code: en
proficiency_level_code: b1
entry_source: typedText
length_bucket: short

source_text:
我可能明天下午提交报告。
```

## 评测与版本记录

- 检查输出是否符合「正式书面」的语域，保留第一人称、明天下午和不确定性，不得把可能提交改为确定承诺。
- `Packages/LangoTraceAI/Tests/LangoTraceAITests/GenerationStyleTests.swift` 核对目录、模板、模拟 HTTP 请求和结果元数据。`LearningMaterialGenerationServiceTests.swift` 覆盖结构化解析。`AppEnvironmentBootstrapTests.swift` 覆盖预览隔离与异常 ID。
- 2027-01-02 首次登记版本 1。沿用 ADR-005，不改变发送范围与结构化输出。
