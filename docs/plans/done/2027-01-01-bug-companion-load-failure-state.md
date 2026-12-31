# 语伴线程读取失败状态

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

用户已授权持续开发、直接修复缺陷并通过独立 PR 推进。本方案沿用该授权。

## 需求或 bug 描述

语伴 `CompanionChatActions.loadThread` 当前返回可选值。App Shell 把数据库打开、线程读取、消息读取和 persona 读取的所有错误转换为 `nil`，Store 只能显示模糊的 unavailable 状态，无法保留本地读取失败语义。

## 现状与根因

- `loadThread` 是 `async -> CompanionLoadedThread?`，没有错误类型。
- `AppEnvironment+Companion.swift` 使用 `try?` 和 `catch { return nil }`。
- `CompanionChatStore.load()` 将 nil 映射到 `.unavailable`，没有独立失败状态。
- UI 没有显示线程读取失败的本地错误文案。

置信度：95%。依据是当前 action contract、App 装配代码和 Store load 实现均可直接核验。备选原因是 Provider 未配置，但线程加载本身不依赖 Provider，故不应混用 Provider 错误文案。

## 复现方式

构造一个 `loadThread` 抛出本地读取错误的 action，调用 `CompanionChatStore.load()`。当前 contract 无法表达该错误，生产 App 也会将错误变成 nil。

## 预期行为

线程读取失败应进入 unavailable 状态，同时保留稳定的 `CompanionLoadFailure`，页面显示本地会话读取失败文案。成功加载后清除该状态，既有 stale-load generation 保护继续有效。

## 目标、范围和不做什么

目标：

- 将线程读取 action 改为 `async throws`。
- App Shell 将数据库不可用和 repository 读取错误映射为 `CompanionLoadFailure`。
- Store 暴露 load failure 并保持 unavailable phase。
- UI 显示稳定本地化错误文案。
- 增加 Store throwing load 回归测试。

不做：

- 不改变线程 schema、消息排序、Provider 请求或删除 / 清空语义。
- 不把 Provider 未配置错误混入线程读取错误。
- 不新增自动重试机制，本轮保持页面重新加载入口。

## 证据与决策依据

- `CompanionChatActions.loadThread` 当前是 optional-return seam。
- `AppEnvironment+Companion.swift` 当前吞掉 database / repository 读取错误。
- `docs/architecture/002-system-map.md` 要求 companion 关键历史和候选读取失败返回 honest failure。
- 遵循本地数据读取失败不能伪装成缺失数据的既有错误传播策略。

## 约束映射与验证路径

- `docs/README.md` §1.4：先写失败测试，再修改生产代码。
- `docs/spec/009-testing-and-verification.md`：本地运行 UI Package 聚焦测试，完整构建交由 CI。
- `docs/architecture/002-system-map.md` §4.11 / §4.12：语伴存储读取失败进入 honest failure。

## 涉及的代码文件路径

- `Packages/LangoTraceCore/Sources/LangoTraceCore/CompanionLoadFailure.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/CompanionChatActions.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/CompanionChatStore.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/CompanionChatPresentation.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/CompanionChatView.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/Resources/Localizable.xcstrings`
- `LangoTraceApp/AppEnvironment+Companion.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/Companion/CompanionChatStoreTests.swift`

## 严格方案自审核记录

审核日期：2027-01-01
审核方式：主会话自审核，结合既有架构与 Companion 错误传播审查结果
审核轮次：双轮
未使用隔离审查的原因：本轮是既有 action 的错误类型收紧，改动集中于 Core / UI seam、App 装配和单一页面。

第一轮发现：

- P1：仅把 nil 改成错误而不在 Store / UI 保留状态，用户仍看不到失败原因。已加入独立 `loadFailure` 和本地化文案。
- P2：必须保留 stale-load generation，catch 后也要检查 generation。已纳入 load 流程。

第二轮发现：

- P1：先补 Store throwing load 测试，验证错误映射和 unavailable phase。
- P2：disabled fixture 和现有非 throwing fixture 可通过 Swift 的非 throwing-to-throwing 转换保持兼容，CI 负责全量调用点验证。

写回修改：增加错误类型、UI 状态、stale 保护和 TDD 落点。
仍需用户确认的问题：无。
是否允许进入实现：是。

## TDD / 测试落点

- Package：`Packages/LangoTraceUI`
- 文件：`Tests/LangoTraceUITests/Companion/CompanionChatStoreTests.swift`
- 先失败用例：`loadFailurePreservesUnavailableState`
- 聚焦验证：`swift test --package-path Packages/LangoTraceUI --filter CompanionChatStoreTests`
- 完整验证：PR GitHub Actions `Build & Test`

## 实施方案

1. 先增加 throwing load fixture 和失败测试。
2. 新增 `CompanionLoadFailure`，改 action contract 和 App 装配。
3. Store 捕获并暴露 load failure，保留 generation guard。
4. UI 增加失败文案和本地化 key。
5. 运行聚焦测试、文档检查，创建独立 PR。

## 实施记录

- 先添加 throwing `loadThread` 失败测试，旧 contract 阶段按预期无法编译。
- 新增 `CompanionLoadFailure`，App Shell 不再把 database / repository load 错误转换为 nil。
- `CompanionChatStore` 保留 generation guard，暴露 `loadFailure` 并保持 unavailable phase。
- UI 增加本地读取失败文案，补充 presentation mapping test。
- 聚焦测试：`swift test --package-path Packages/LangoTraceUI --filter CompanionChatStoreTests`，14/14 通过。
- 聚焦测试：`swift test --package-path Packages/LangoTraceUI --filter CompanionChatPresentationTests`，6/6 通过。
- 文档检查：`scripts/check-docs.sh`，通过。
- 差异检查：`git diff --check`，通过。

## 文档影响检查

本轮修正既有错误传播，不改变产品或隐私决策。完成后运行 `scripts/check-docs.sh`，CI 通过后归档方案。

## 完成标准

- 线程读取错误不再降级为 nil。
- Store / UI 显示稳定的本地读取失败状态。
- stale load、disabled fixture、既有成功路径保持通过。
- 聚焦测试、Docs & Sanity 和 Build & Test 通过。

## 最终验证

- GitHub Actions Build & Test：通过。
- Docs & Sanity：通过。
- 聚焦 `CompanionChatStoreTests` 14/14、`CompanionChatPresentationTests` 6/6 通过。

## 剩余风险

- Companion send state 内部仍有部分 best-effort enrichment fallback，属于后续独立切片，不扩大本轮范围。
- 页面没有显式 load retry 按钮，重新进入页面会再次读取。
