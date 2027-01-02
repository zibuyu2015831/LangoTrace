# 日常口语与正式书面生成风格

状态：Implemented
自审核状态：Reviewed
类型：feature
创建日期：2027-01-02
最后更新日期：2027-01-02

## 目标与依据

按用户授权在 #161 `d7c1fc5e` 上独立推进。已核对产品主参考 §9、Prompt 工作流、规范 005、008、009、ADR-005、Prompt 目录、既有简单入门提示词、选择器与失败恢复方案。沿用详情页既有菜单、按空间保存的偏好、显式生成、现有权限与八种界面语言。复核发现 iPad 和 Mac 的预览缓存始终使用默认生成 ID，选择其他模式后与真实请求不一致。

## 方案自审核

1. 增加 `builtin.learning_material.generate_spoken.v1` 和 `builtin.learning_material.generate_formal.v1`，版本 1，任务 learningMaterialGeneration，沿用 learning_material.v1 与现有解析器。只变换语域，不凭空加入对话、收件人或新事实。保留原自然和简单的提示词字节。英文原文和中文审阅版登记在 Prompt 目录。
2. 按同一有序枚举组织渲染、目录和 App 菜单。无 ID 默认自然表达，未知或跨任务 ID 不能借用默认提示词发送。现有选择器交互不变。预览只在已有缓存投影副本上应用已登记 ID，不污染缓存。禁止曝光未知 ID、正文和凭证。
3. 仅发送当前记录正文、来源、母语与目标语代码、学习等级和长度桶。不附带历史、照片、音频、OCR 或个人记忆。不改变提交数据格式、重分析和已有结果，不增加自动生成或新网络权限。不引入自定义模板。
4. 先测试目录、渲染和模拟 HTTP 请求与结果元数据、跨任务拒绝、八种语言、选择后主动生成及预览。运行 AI 的 PromptPreset 与 LearningMaterialGenerationService 聚焦测试，UI 的 PromptPresetSelection、ThreePlatformPresentationCopy、PageClosureState、RequestPreviewStore 聚焦测试，macOS 装配仅选请求预览测试。用现有缓存单包本地测试，禁用全量与 CI。检查文档、格式与组合分支。真实模型语域质量、读屏和设备呈现仍需人工验收。

## 实施与专项复核

代码快照 `37272c15d3cd15aa7c46ba76526e5dcc56ab2376`。新增两种内置风格，用有序的 `LearningMaterialGenerationStyle` 统一注册、选择和渲染。按 `style` 渲染的类型化入口替代旧的任意字符串入口。生成前校验 ID，开始、实际调用失败和成功时均使用对应 ID。预览只修改按记录生成的副本。该快照未改动拦截或取消操作的通用回调，可能使用默认 ID。后续修复见[拦截与取消操作使用本次生成风格](2027-01-02-bug-generation-operation-preset.md)。

专项复核涵盖选择、偏好、预览、请求、元数据和错误。沿用原有系统提示词中固定的结构化契约，不改变发送范围、模型参数或本地存储。对照 #161 自然、简单与分析提示词原始字节一致。新风格的英文系统提示词和完整用户消息样例与运行时比对通过。任务只新增既有能力的内置语域与本地文案，没有新的 Provider、数据、权限或隐私边界，专项检查直接记入本方案，不再单建审查轮次。

- 红测时目录与渲染缺少两种风格，UI 检查发现八语共 32 条文案缺失和两处预览未使用选择。
- 本地 `swift test --package-path Packages/LangoTraceAI --jobs 2 --no-parallel --filter 'GenerationStyleTests|PromptPreset|learningMaterialGeneration|learningMaterialService|learningMaterialPromptRegistry|RequestPreview'` 通过 43 项。含模拟 HTTP 请求、解析结果元数据、带空字符或尾空格的非法 ID、跨任务调用和提示词文档逐字核对。
- 本地 `swift test --package-path Packages/LangoTraceUI --jobs 2 --no-parallel --filter 'PromptPresetSelection|ThreePlatformPresentationCopy|PageClosureState|RequestPreviewStore'` 通过 38 项，含选择、保存失败、八语文案、预览接线和缓存更新。
- 组合版本 macOS Debug 用 `AppEnvironmentBootstrapTests` 中的 `testPreviewTracksCommittedSettingsWithoutCredentialsOrRestart`、`testUnregisteredGenerationStyleIsRejectedBeforeUsingProvider` 验证四种菜单选项、预览缓存不受污染、未知 ID 被拒绝。两项通过。之后仅增补 AI 测试与文档，未更改生产代码。未使用付费 Provider，未测真实模型输出、iOS 屏幕或读屏。
