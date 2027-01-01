# AI Provider 设置加载失败状态修复

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

用户已授权持续推进开发、TDD、独立 PR 和 CI 并发执行。本方案只改善 AI Provider 设置页读取失败的可见性，不改变 Provider、Keychain 或隐私边界，直接实施。

## 需求与现状

`AIProviderSettingsView.loadSavedConfiguration()` 使用 `try? await actions.loadDefaultProfile()`。当 SQLite / GRDB 配置读取失败时，页面继续显示默认草稿，没有提示用户当前配置没有成功加载。用户可能误编辑并覆盖本地配置，且无法区分“尚未配置”和“读取失败”。

## 复现方式

让 `loadDefaultProfile` 返回错误，打开 AI Provider 设置页。

实际行为是页面保持默认配置，无错误状态。预期行为是显示本地化加载失败提示，保留页面可用性，用户仍可手动配置并保存。

## 根因与证据

- `AIProviderSettingsView.swift` 的 `loadSavedConfiguration` 使用 `guard let profile = try? ... else { return }`。
- 现有保存和 probe 流程已经有失败状态，但加载失败没有对应 UI 状态。

置信度：高。修复不需要触碰数据层，现有 action contract 已经是 throwing。

## 目标与范围

- 增加加载失败状态并显示本地化提示。
- 成功加载或用户重新进入页面时清除该状态。
- 保留当前默认草稿和手动保存路径，不阻塞用户重新配置。
- 增加 source-boundary 和本地化 key 测试。

## 非目标

- 不改变 Keychain secret 读取策略。
- 不把 TTS voice profile 的可选读取失败升级为整页失败。
- 不修改保存、probe、Provider 请求或配置 schema。

## 严格方案自审核记录

审核日期：2027-01-01
审核方式：主会话自审核，结合当前 AI Provider 设置测试
审核轮次：双轮
发现摘要：

- P0：无。
- P1：加载失败后仍应允许用户手动配置和保存。方案只展示非阻塞提示，不禁用表单。
- P2：TTS voice profile 是可选派生配置，本轮保持原有 best-effort 行为，避免把独立音色缺失误报成主配置失败。
- P2：当前 package 没有稳定的 SwiftUI host，使用 source-boundary 和 localization tests 锁定契约。

写回修改：明确区分主 profile 失败和可选 voice profile 失败，并记录非阻塞交互。
是否允许进入实现：是，用户已授权持续实施。

## TDD / 测试落点

先在 `Packages/LangoTraceUI/Tests/LangoTraceUITests/AIProvider/AIProviderSettingsTests.swift` 增加测试，断言主 profile load 失败有 catch、失败 key 和可见提示。测试先在当前实现上失败，再改视图和资源。

## 涉及文件

- `Packages/LangoTraceUI/Sources/LangoTraceUI/AIProviderSettingsView.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/Resources/Localizable.xcstrings`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/AIProvider/AIProviderSettingsTests.swift`

## 验证命令

- `swift test --package-path Packages/LangoTraceUI --filter AIProviderSettingsTests`
- `scripts/check-docs.sh`
- `git diff --check`
- 完整 Build & Test 交给 GitHub Actions。

## 文档影响检查

本次只修正设置页加载失败反馈，不改变 Provider、Keychain、隐私或发布决策。完成后运行文档检查，无需新增 ADR 或 spec。

## 完成标准

- 失败测试先红后绿。
- 主配置读取失败显示本地化提示，页面仍可编辑和保存。
- CI Build & Test 通过后合并并归档本方案。

## 实施记录

- `53b1a8d` 增加主配置加载失败状态和本地化非阻塞提示，保留手动编辑与保存路径。
- `AIProviderSettingsTests` 35/35 通过，新增加载失败 source-boundary 与本地化检查。
- PR #34 已合并，合并提交 `db241f16cb93971726354d0980c5201481df3574`，Build & Test、Docs & Sanity 均通过。

## 剩余风险

未在本机进行真实 GRDB 损坏或 Keychain 设备故障注入。action seam 和 UI source-boundary 覆盖当前可自动化契约。
