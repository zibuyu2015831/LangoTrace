# Prompt Preset 输入链路接线

状态：Verified
自审核状态：Reviewed
类型：feature
创建日期：2027-01-02
最后更新日期：2027-01-02

## 用户确认记录

用户已授权自主推进开发。本切片延伸已合并的 Prompt Preset runtime resolver，让学习材料输入、请求预览、日志和 App action 共享同一个可选 preset ID。

## 需求与现状

runtime resolver 已能校验 service request 上的 preset ID，但 `LearningMaterialGenerationInput` 和 `LearningMaterialAnalysisInput` 没有携带该 ID。App action、请求预览和日志因此仍固定写入默认 Prompt ID，未来 UI 选择无法沿现有 seam 传递。

## 目标

- 为生成和分析输入增加可选 `promptPresetID`，默认保持 nil 以避免 Core 复制 AI Registry 常量。
- service request 在未显式传入 ID 时，从输入读取 ID，再回退到当前内置默认 ID。
- 请求预览、日志和 App-Shell 学习材料记录使用 request / input 的实际 preset ID。
- 保持当前调用方和默认行为向后兼容。

## 不做什么

- 不新增 UI 选择器、自定义 preset 持久化或新的 Prompt 文本。
- 不改变 Provider 请求格式、隐私内容类别或 preset resolver 的内置来源限制。
- 不在 Core 中复制 AI package 的 prompt ID 常量。

## 方案自审核记录

- Core 只保存可选字符串，不引入 AI package 依赖，避免模块方向反转。
- service request 负责默认回退，保证历史调用初始化方式仍然有效。
- 预览和日志必须使用同一 request ID，避免用户选择后披露与真实请求分叉。
- 先失败测试输入传播和 request fallback，再修改生产代码。

## TDD / 测试落点

- `Packages/LangoTraceCore/Tests/LangoTraceCoreTests/LearningMaterialGenerationTests.swift` 覆盖输入可携带 preset ID。
- `Packages/LangoTraceAI/Tests/LangoTraceAITests/LearningMaterialGenerationServiceTests.swift` 覆盖 request 从 input 继承 ID。
- `Packages/LangoTraceAI/Tests/LangoTraceAITests/AIRequestPreviewProjectionTests.swift` 覆盖 preview / log 使用 request ID。

聚焦命令：

`swift test --package-path Packages/LangoTraceCore --jobs 2 --no-parallel --filter LearningMaterialGenerationTests`

`swift test --package-path Packages/LangoTraceAI --jobs 2 --no-parallel --filter 'LearningMaterialGenerationServiceTests|AIRequestPreviewProjectionTests'`

## 完成标准

- 输入 preset ID 可安全传递到 service request。
- request preview 和 log row 使用实际 ID。
- 现有默认调用测试保持通过。
- SwiftLint、文档检查和 diff 检查通过。

## 剩余风险

UI 仍未暴露 preset 选择，当前所有现有入口继续使用默认 ID。用户自定义 preset 需要独立的数据模型和隐私审查。


## 实施与验证记录

- 已在 PR #152 实现并合并，提交 `b0679e71e17463ecac05d97236bf0d6e905c274c`，主干合并提交 `9f4354757e699147ef178834193bf2fdebe33c98`。
- Core 聚焦测试通过 10 项，覆盖输入携带可选 preset ID。
- AI 聚焦测试通过 30 项，覆盖输入继承、显式覆盖、预览和日志保持实际 preset ID。
- `scripts/check-docs.sh`、`git diff --check` 和目标文件 SwiftLint 通过，SwiftLint 仅有既有 warning。
- GitHub Actions run `53197918545` 的 Determine validation scope、Docs & Sanity 和 Build & Test 均通过，Build & Test 用时 10 分 54 秒。

## 结果

生成和分析输入现在可以携带可选 Prompt Preset ID。AI service 在未显式指定时从输入继承该 ID，预览、日志和 App action 记录也使用同一 ID。现有入口继续使用内置默认 preset，UI 选择器和自定义 preset 持久化仍属于后续切片。
