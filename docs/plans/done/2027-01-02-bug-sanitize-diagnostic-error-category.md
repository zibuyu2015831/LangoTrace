# 诊断错误分类去除原始描述

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 用户确认记录

用户已授权自主推进隐私和可靠性修复。本任务只调整诊断事件的错误分类编码，不改变业务错误传播、数据库 schema 或用户可见文案。

## 需求与现状

`LearningContentProjectionReader` 和 `GRDBLearningContentRepositoryBridge` 在诊断事件中写入 `String(describing: error)`。底层 GRDB、解码器或自定义错误的描述可能包含文件路径、SQL 参数、Provider 响应片段或用户内容。诊断库属于本地持久化数据，不能保存这些原始描述。

## 复现方式

注入带有敏感 sentinel 的自定义错误，触发 projection 或 bridge 读取失败。当前 `error_category` 会包含 sentinel。

## 预期行为

诊断事件只记录稳定的错误类型名称，不包含错误实例描述。原错误仍按现有路径抛出或返回，诊断事件名称、操作名、级别和时间保持不变。

## 根因分析与置信度

根因是两个 Data 读取错误路径直接把错误实例描述写入 `DiagnosticAttribute.errorCategory`。置信度：100%。依据是当前源码的两个 `String(describing: error)` 调用和现有 diagnostic event 测试注入 seam。

## 目标、范围和不做什么

- 新增 Data 内部的诊断错误分类 sanitizer，只返回错误类型名称。
- 两个读取路径统一使用 sanitizer。
- 用 TDD 覆盖自定义敏感错误，确认 raw description 不会进入分类。
- 不回溯清理历史 diagnostic rows，不改变 Core 诊断属性协议，不处理 App 日志路径中的其他 OSLog 调用。

## 证据与约束映射

- `docs/spec/008-permissions-local-privacy-and-diagnostics.md` 要求诊断日志使用非敏感摘要，禁止写入原文和密钥。
- `docs/spec/005-ai-provider-prompt-and-privacy.md` 要求外部请求和诊断元数据遵守最小披露原则。
- `docs/plans/README.md` 要求行为修复先写失败测试，再做最小实现。

## 涉及文件

- `Packages/LangoTraceData/Sources/LangoTraceData/DiagnosticErrorCategory.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/LearningContentProjection.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/GRDBLearningContentRepositoryBridge.swift`
- `Packages/LangoTraceData/Tests/LangoTraceDataTests/DiagnosticErrorCategoryTests.swift`
- `Packages/LangoTraceData/Tests/LangoTraceDataTests/LearningContentProjectionReaderTests.swift`
- `Packages/LangoTraceData/Tests/LangoTraceDataTests/GRDBLearningContentRepositoryBridgeDiagnosticsTests.swift`

## 严格方案自审核记录

- 已确认只改动诊断字段，不会吞掉或改写原始错误。
- 已确认类型名是允许的低敏摘要，且不会把 `localizedDescription`、SQL 或路径写入持久化事件。
- 已确认无需 migration、导出格式或 App UI 变化。
- 已确认聚焦 Data package 测试足够，避免本机全量验证和额外 CI 额度。

## TDD / 测试落点

先新增 `DiagnosticErrorCategoryTests`，使用实现不存在的 `DiagnosticErrorCategory.sanitized` 触发编译失败。实现后增加 projection / bridge 诊断事件断言，确认 event 的 `error_category` 不含 sentinel。聚焦命令为：

- `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter DiagnosticErrorCategoryTests`
- `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter LearningContentProjectionReaderTests`
- `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter GRDBLearningContentRepositoryBridgeDiagnosticsTests`

## 实施方案

1. 先提交失败测试 fixture。
2. 新增 sanitizer 并替换两个生产调用点。
3. 在现有诊断测试中检查类型摘要和 sentinel 不泄漏。
4. 运行聚焦测试、SwiftLint、文档检查和差异检查。
5. 创建独立 Data PR，按 changed-path scope 验证后合并。

## 文档影响检查

本任务强化既有隐私规则，不改变权威边界。完成后检查 Data 实现地图和 review 索引是否需要补充当前事实。

## 完成标准

- 两个生产路径不再持久化原始错误描述。
- sanitizer 测试通过，projection 和 bridge 诊断测试通过。
- 原始错误传播行为保持不变。
- 聚焦验证和静态检查通过。

## 剩余风险

历史诊断事件中的原始 `error_category` 不会被自动迁移清理。后续如需清理历史敏感摘要，应另开数据治理任务评估保留和迁移策略。


## 实施与验证记录

- 已在 PR #145 实现并合并，提交 `e609b2203a20443d43b8b846296033d1c1b7587b`，主干合并提交 `71c11f8279ae29b0f92c61b67a77601f0bb2a8bb`。
- Data package 聚焦测试通过：`DiagnosticErrorCategoryTests`、`GRDBLearningContentRepositoryBridgeDiagnosticsTests`、`LearningContentProjectionReaderTests`。
- `swiftlint`、`scripts/check-docs.sh` 和 `git diff --check` 通过。
- GitHub Actions run `53188118592` 的 Determine validation scope、Docs & Sanity 和 Build & Test 均通过。
- 历史诊断记录未做回溯改写，仍保留原有内容，后续如需清理应单独设计迁移或保留策略。

## 结果

新的 learning-content 诊断事件只保存具体错误类型名，不再保存错误实例描述。
