# Prompt Preset 运行时选择接线

状态：Verified
自审核状态：Reviewed
类型：feature
创建日期：2027-01-02
最后更新日期：2027-01-02

## 用户确认记录

用户已授权自主推进开发。本切片把已有 Prompt Preset 元数据接入学习材料 AI service 的运行时边界，不新增用户界面、数据库迁移或新的外发内容。

## 需求与现状

`PromptPresetCatalog` 已登记学习材料生成和分析的内置 preset，但 `LearningMaterialGenerationService` 仍直接调用固定 Registry。请求无法携带并校验选定 preset ID，未知或任务不匹配的 ID 也没有在本地拒绝路径。

## 目标

- 为生成和分析请求增加可选 `promptPresetID`，默认保持现有内置 ID。
- 在 AI package 内通过统一 runtime resolver 校验 preset 存在、来源为内置且任务类型匹配。
- 通过校验后继续复用现有 Prompt Registry，保证默认 Prompt 文本、schema 和隐私边界不变。
- 未知或任务不匹配的 preset 在发起 HTTP 请求前失败。

## 不做什么

- 不新增用户自定义 Prompt 持久化、编辑器、导入导出或 UI 选择器。
- 不修改现有 Prompt 正文、版本、schema 或 Provider 请求体结构。
- 不把用户内容、Prompt 正文或凭证加入 metadata。

## 方案自审核记录

- 已确认 resolver 只负责非敏感 ID / task / source 校验，真实模板仍由既有 Registry 生成，避免出现第二份 Prompt 事实源。
- 已确认请求默认参数保持向后兼容，现有 App 调用无需改变行为。
- 已确认失败应发生在 `normalizedGenerationEndpoint` 和 HTTP client 之前，测试会断言请求数量为零。
- 该切片只影响 AI package，暂无 Data 或 UI 映射变化。

## TDD / 测试落点

先在 `LearningMaterialGenerationServiceTests` 增加失败用例，覆盖未知 preset 和分析任务使用生成 preset，断言服务错误和 HTTP 请求为空。再新增 runtime resolver 并把两个 service 请求接入。

聚焦命令：

`swift test --package-path Packages/LangoTraceAI --jobs 2 --no-parallel --filter 'LearningMaterialGenerationServiceTests|PromptPresetCatalogTests|PromptPresetRuntimeTests'`

## 验证与完成标准

- 默认请求继续通过现有测试。
- 未知 preset 和任务不匹配 preset 在 HTTP 前失败。
- 聚焦 AI 测试、SwiftLint、文档检查和 diff 检查通过。
- CI 通过后归档本方案。

## 剩余风险

真正的用户选择器、用户自定义 Prompt 和不同 Prompt 版本的 UI / Data 持久化仍需独立切片。当前 runtime resolver 只允许已经登记的内置 preset。


## 实施与验证记录

- 已在 PR #149 实现并合并，提交 `bf6dcf007897cb702f1d1002a6da0f6f77b4ed1a`，主干合并提交 `518fc7aa881d6229e4a27512b3b0345b4d23c100`。
- AI 聚焦测试通过 22 项，覆盖默认 Prompt、未知 preset、任务不匹配和 HTTP 零请求断言。
- Core 聚焦测试通过 20 项，覆盖失败分类和 AI request log bucket 映射。
- `swiftlint`、`scripts/check-docs.sh` 和 `git diff --check` 通过，SwiftLint 只有既有 warning。
- GitHub Actions run `53194856210` 的 Determine validation scope、Docs & Sanity 和 Build & Test 均通过。

## 结果

学习材料生成和分析 service 现在通过 `PromptPresetRuntime` 校验内置 preset ID 与任务类型，未知或不匹配的 preset 在 HTTP 请求前返回 `invalidPromptPreset`。用户自定义 preset、UI 选择器和持久化仍属于后续切片。
