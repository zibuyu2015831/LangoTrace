# Simple Beginner Learning Material Prompt

Prompt id：`builtin.learning_material.generate_simple.v1`

Prompt version：`1`

所属功能：一键生成学习材料的简单入门模式。

状态：active

调用模块：`Packages/LangoTraceAI/Sources/LangoTraceAI/LearningMaterialPromptRegistry.swift` 与 `PromptPresetRuntime.swift`。

代码位置：`LearningMaterialPromptRegistry.generatePrompt(style:input:lengthBucket:)`。本文档保存该内置模式的英文 canonical prompt、中文审阅版本、输入变量和隐私边界。它复用 `learning_material.v1` 输出 schema，不改变解析器或持久化模型。

Schema version：`learning_material.v1`

输入变量：

- `native_language_code`：用户母语 BCP-47 code。
- `target_language_code`：目标学习语言 BCP-47 code。
- `proficiency_level_code`：用户水平代码。
- `entry_source`：当前记录来源枚举。
- `length_bucket`：运行时估算的 `short`、`medium` 或 `long` 桶。
- `source_text`：用户主动选择生成时发送的当前记录正文。

输出契约：只返回一个符合 `learning_material.v1` 的 JSON object，包含 `input_kind`、`learning_text`、`revision_notes` 和 `analysis`。所有句子至少包含一条母语 grammar note。字段、枚举、数组上限、长度和额外字段由现有 Generate JSON Schema 与解析器校验。

是否包含用户原文：是，仅包含当前用户显式触发的 `source_text`。

是否包含照片、音频、OCR、历史记忆或附件摘要：否。

是否包含语言空间上下文、目标语言 code、母语或学习等级：包含目标语言 code、母语 code 和学习等级 code。请求不包含语言空间名称或其他记录。

隐私等级：中风险。发送范围与自然生成模式相同，选择器本身不发送请求。

用户触发条件：用户在记录详情中选择“简单入门”后，显式点击“生成学习材料”或“重新生成”。选择和偏好保存不会自动调用 Provider。

请求预览要求：沿用一键生成学习材料的请求预览边界，按钮文案和加载态必须说明这是 AI 处理。日志只允许保存 preset ID、版本、schema、provider 和 operation metadata，不保存 Prompt 正文或用户原文。

评测方式：AI registry、catalog 和 runtime 单元测试验证 ID、版本、任务绑定、系统提示意图和用户输入。现有生成服务测试继续验证 JSON schema、解析失败和隐私日志边界。

自动化测试文件：

- `Packages/LangoTraceAI/Tests/LangoTraceAITests/PromptPresetCatalogTests.swift`
- `Packages/LangoTraceAI/Tests/LangoTraceAITests/PromptPresetRuntimeTests.swift`
- `Packages/LangoTraceAI/Tests/LangoTraceAITests/LearningMaterialGenerationServiceTests.swift`

## English canonical system prompt

```text
You generate beginner-friendly language-learning material from one user-owned life record.
Return exactly one JSON object. Do not include markdown, code fences, prose outside JSON, API keys,
provider metadata, logs, or prompt text.
Use shorter sentences and basic vocabulary appropriate for the learner's proficiency level.
Prefer common everyday expressions and explain unavoidable advanced wording in the native language.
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
你要根据一条用户自己的生活记录，生成适合初学者的语言学习材料。
只返回一个 JSON object。不要返回 Markdown、代码围栏、JSON 之外的解释、API Key、Provider 元数据、日志或 Prompt 文本。
使用更短的句子和适合学习者水平的基础词汇。
优先使用常见的日常表达，并用用户母语解释无法避免的较高级词语。
对象必须使用 schema_version learning_material.v1，并包含 input_kind、learning_text、revision_notes 和 analysis。
input_kind 只能是 nativeRecord、targetWriting、mixed 或 uncertain。
learning_text 必须使用目标学习语言。如果原文是目标语言写作，请返回自然的修改版本和 revision_notes。
analysis 必须基于 learning_text，而不是原始 source_text。
analysis.sentences 中的每句话至少包含一条有用的 grammar_note，其中 point_native 和 explanation_native 使用用户母语书写。如果句子很简单，只说明最相关的一点，例如时态、搭配、冠词或语序。grammar_notes 不得为空。
```

运行时会在用户 Prompt 中附加母语、目标语言、水平、来源、长度桶和当前记录正文。其余结构化输出、Provider adapter、解析失败处理和日志规则沿用 [One-Tap Learning Material Prompts](one-tap-learning-material.md)。

版本记录：

- 2027-01-02：新增简单入门内置 Prompt。原因：为 Prompt Preset 选择器提供面向初学者的稳定生成模式，复用既有 schema、隐私边界和解析路径。影响范围：LangoTraceAI、Prompt Registry、Prompt Preset 选择器。是否需要 ADR：否，沿用 ADR-005。
