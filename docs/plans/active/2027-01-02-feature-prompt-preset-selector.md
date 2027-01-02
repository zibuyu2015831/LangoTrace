# Prompt Preset 选择器与默认生成模式

状态：User Approved
自审核状态：Reviewed
类型：feature
创建日期：2027-01-02
最后更新日期：2027-01-02

## 用户确认记录

用户已授权自主推进开发。本切片堆叠在 Prompt Preset 偏好持久化之后，把两个内置学习材料生成模式接入三端共享记录详情入口。

## 需求与现状

当前 runtime 只暴露自然生成模式，偏好 repository 已能按语言空间保存 opaque preset ID。产品需要让普通用户选择可理解的学习意图，而不是编辑 Prompt 正文。

## 目标

- 新增“自然表达”和“简单入门”两个内置 generation preset，复用同一结构化输出 schema 和 parser。
- 在 AI catalog、runtime resolver、Prompt 文档和测试中登记第二个内置 preset。
- App Shell 装配 Core/Data 偏好 repository，LearningContentStore 读取并保存当前语言空间的 generation preset。
- 记录详情三端提供共享 preset 选择菜单，选择后下一次显式生成使用对应 preset。
- 保存失败显示可恢复的错误状态，不吞掉 repository 错误。

## 不做什么

- 不支持自定义 Prompt 编辑、导入导出、同步或长期记忆变量。
- 不改变分析 preset，重新分析继续使用内置 analysis preset。
- 不自动生成或发送请求，选择器只改变下一次用户显式触发的生成请求。

## 方案自审核记录

- UI package 不依赖 AI package。选项通过环境注入，Core 只保存 opaque ID，App Shell 负责把 AI catalog 映射为 UI 文案 key。
- 语言空间偏好通过 `PromptPresetPreferenceRepository` 持久化，避免全局 UserDefaults 和跨空间泄漏。
- 仅显示已由 App catalog 注入的内置选项，store 保存前仍由模型校验非空，runtime resolver 在请求前做最终 ID / task 校验。
- 先写 AI registry、store 和 presentation model 失败测试，再接入生产路径。

## TDD / 测试落点

- AI package `LearningMaterialPromptRegistryTests.swift`、`PromptPresetCatalogTests.swift`、`PromptPresetRuntimeTests.swift` 覆盖第二个 preset 的 metadata、模板 ID 和 runtime 解析。
- UI package 新增 `PromptPresetSelectionTests.swift` 覆盖选项去重、默认选择和 store 读取 / 保存状态。
- 既有 `LearningContentStore` generation tests 增加断言输入携带已保存 preset ID。

聚焦命令：

`swift test --package-path Packages/LangoTraceAI --jobs 2 --no-parallel --filter 'LearningMaterialPromptRegistryTests|PromptPresetCatalogTests|PromptPresetRuntimeTests'`

`swift test --package-path Packages/LangoTraceUI --jobs 2 --no-parallel --filter PromptPresetSelectionTests`

## 隐私与 Prompt 影响

第二个 preset 仍只发送当前记录正文、母语 / 目标语言 code、学习等级和 entry source。请求预览继续披露 `.currentEntryBody`，日志只记录 preset ID / version / provider 元数据。完整英文 canonical Prompt 与中文审阅版本写入 `docs/prompts/learning-material/simple-beginner-learning-material.md`。

## 剩余风险

当前选择器只覆盖两个内置 generation preset。自定义 preset 的正文存储、版本迁移、导入导出、同步和专家编辑器需要独立任务。

## 实现记录（2027-01-02）

- AI Registry 新增 `builtin.learning_material.generate_simple.v1`，复用 `learning_material.v1` schema，并通过 runtime catalog 校验后渲染简单入门 system prompt。
- App Shell 装配 `GRDBPromptPresetPreferenceRepository`，通过 UI environment 注入两个内置选项和 per-language-space preference repository。
- `LearningContentStore` 增加偏好加载、保存、清除和失败状态，并将所选 opaque preset ID 传入下一次显式生成请求。
- 三端共享记录详情加入生成模式 Menu，选择器只展示 App 注入的内置选项，保存失败保留可见错误状态。
- 新增英文 canonical Prompt 与中文审阅文档，并补充 AI 与 UI focused tests。

聚焦验证：

- `swift test --package-path Packages/LangoTraceAI --jobs 2 --no-parallel --filter 'LearningMaterialGenerationServiceTests|PromptPresetCatalogTests|PromptPresetRuntimeTests'`，30 tests passed。
- `swift test --package-path Packages/LangoTraceUI --jobs 2 --no-parallel --filter LearningContentStoreTests`，24 tests passed。
- `swift test --package-path Packages/LangoTraceUI --jobs 2 --no-parallel --filter PromptPresetSelectionTests`，2 tests passed。
- `scripts/check-docs.sh` passed，`git diff --check` passed，targeted SwiftLint only reported existing file length and style warnings。

待 PR 验证：App Shell 的 macOS / iOS 编译由 CI Build & Test 执行，避免在本机重复消耗完整构建时间。

## App 装配复核

运行 53236252827 暴露 iPhone 编译失败。App 已通过 environment 传入偏好仓库，根视图只从 Environment 取值，但调用方重复传入初始化参数。按现有 SwiftUI 依赖边界只保留环境注入，避免新增第二个依赖来源。先用 PromptPresetSelectionTests 覆盖根视图装配，再删除冗余实参。保留三端 CI 构建作为最终编译检查。此次不修改 Prompt 或请求内容。
