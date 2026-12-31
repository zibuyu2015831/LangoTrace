# 阅读库元数据保存失败状态修复

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

用户已授权持续推进项目开发、拆分独立 PR、先测试后实现，并要求 Build & Test 运行期间并发推进其他开发。本方案属于低风险 UI 状态修复，不改变产品或架构决策，直接按既有授权实施。

## 需求与现状

阅读库文档行中的分组和标签编辑器通过 `try? await` 调用 `ReadingLibraryStore` 的 throwing 方法。保存失败被静默吞掉，编辑草稿仍会被清除，用户会看到类似成功的状态，却无法重试或确认元数据是否写入。

## 复现方式

1. 在阅读库文档行打开分组或标签编辑器。
2. 让底层 `assignCollection` 或 `tagDocument` repository action 返回错误。
3. 点击保存。

实际行为是错误被吞掉，草稿清除，页面没有失败提示。预期行为是保留草稿、展示本地化失败提示，并允许再次保存。

## 根因与证据

- `ReadingViewComponents.swift` 的 `documentListItem` 使用 `try? await store.assignCollection(...)` 和 `try? await store.tagDocument(...)`。
- `ReadingLibraryMetadataEditors.saveCollection()` 与 `saveTag()` 无论闭包成功或失败都会清除 draft。
- `ReadingLibraryStore` 的两个方法已经正确声明为 `async throws`，所以修复点在 UI action seam 与状态处理，而非数据层。

置信度：高。证据来自当前主干代码和现有成功路径测试。备选原因是 repository 本身可能没有返回错误，但该风险由 `ReadingLibraryActions` throwing contract 和已有 store 失败传播能力覆盖。

## 目标与范围

- 保留 throwing action contract，移除调用方的静默 `try?`。
- 仅在保存成功后清除对应草稿。
- 保存失败时保留用户输入并展示可重试的本地化错误提示。
- 补充 source-boundary 测试和文档库 store 的错误传播测试。

## 非目标

- 不修改 GRDB schema、repository 错误类型或阅读库整体加载状态。
- 不新增全量 UI 自动点击测试，不引入重型 UI 测试框架。
- 不改变导入失败、文档编辑失败或搜索失败路径。

## 约束映射与验证路径

- 遵守本地优先和共享 UI action seam 约束。
- 测试放在 `Packages/LangoTraceUI/Tests`，生产修改放在 `Packages/LangoTraceUI/Sources`。
- 本机只运行聚焦 Package 测试和文档检查。完整 Build & Test 交给 GitHub Actions。

## 严格方案自审核记录

审核日期：2027-01-01
审核方式：主会话自审核，结合现有 UI / 测试审查结果
审核轮次：双轮
发现摘要：

- P0：无。
- P1：如果继续使用 non-throwing closure，失败仍会被吞掉。已将 closure contract 改为 `async throws`，并要求保存逻辑仅在成功后清除 draft。
- P2：SwiftUI 真实点击测试成本高且当前 package 没有稳定的跨平台视图宿主。以 source-boundary 断言和 store 错误传播测试覆盖可自动化契约，保留真实设备手动验证为剩余风险。
- P3：错误提示可进一步增加针对单个字段的更细粒度文案。本轮使用共享本地化错误 key，保持实现简单。

写回修改：补充了失败复现、TDD 落点、验证命令和剩余风险，并明确不修改数据层。
是否允许进入实现：是，用户已在会话目标中授权持续实施。

## 涉及文件

- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingViewComponents.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/Resources/Localizable.xcstrings`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/PlatformViewHardeningTests.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/Reading/ReadingLibraryStoreTests.swift`

## TDD / 测试落点

先增加会在当前实现上失败的测试：

1. 阅读库元数据编辑器必须使用 throwing action、捕获失败并保留草稿。
2. 文档库 store 的 collection/tag action 错误必须继续向调用方传播。
3. 错误提示本地化 key 必须存在并能解析。

然后实施最小生产代码变更。聚焦验证使用 `swift test --package-path Packages/LangoTraceUI --filter ...`。

## 实施记录

- `1901cd9` 实现 throwing metadata action、失败保留 draft 和本地化错误提示。
- `188a441` 修正 throwing action closure 缩进，满足 SwiftFormat。
- 聚焦 `ReadingLibraryStoreTests` 20/20 通过，元数据 source-boundary 测试通过。
- PR #30 已合并，合并提交 `f1318212b3a061819645105995cb4cf3a7dd380a`，Build & Test、Docs & Sanity 均通过。

## 完成标准

- 失败测试先红后绿。
- collection/tag 保存成功后 draft 清除，失败时 draft 保留并展示错误提示。
- `git diff --check`、`scripts/check-docs.sh` 通过。
- GitHub Actions Build & Test 通过后创建独立 docs archive PR，归档本方案。

## 文档影响检查

本次只改变现有阅读库 UI 的错误状态，不改变产品、架构、数据或发布决策。完成后运行 `scripts/check-docs.sh`，无需新增 ADR 或 spec。

## 剩余风险

未在本机运行三端 UI 人工点击验证。CI 会覆盖编译、测试、lint 和格式检查，真实设备上的键盘、焦点和错误提示布局仍需后续手动回归。
