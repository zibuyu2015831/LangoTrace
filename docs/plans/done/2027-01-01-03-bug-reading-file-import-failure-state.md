# 阅读库文件导入失败状态修复

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

用户已授权持续推进开发、分批创建 PR、TDD 和聚焦测试。本方案修复阅读库文件导入的错误状态，不改变数据模型或产品决策，直接按既有授权实施。

## 需求与现状

`ReadingLibraryStore.importFile` 只在 repository 写入阶段捕获错误。文件元数据读取、正文解码和取消路径在方法外层没有统一状态收口。视图使用 `Task { try? await store.importFile(url:) }`，因此前置失败会被静默丢弃，`importState` 可能保持 `.idle`，用户没有失败提示。

## 复现方式

1. 打开阅读库文件导入。
2. 选择一个可识别为 Markdown / 文本但正文读取器返回错误的文件。
3. 等待导入结束。

实际行为是任务吞掉错误，页面不展示导入失败状态。预期行为是 `importState == .failed`，保留当前页面并展示已有本地化失败提示。用户取消的导入应回到 `.idle`，不显示错误。

## 根因与证据

- `ReadingViews.swift` 的 file importer 使用 `try? await store.importFile(url:)`。
- `ReadingLibraryStore.importFile` 仅对 `actions.importPastedText` 包裹 `do/catch`。
- `url.resourceValues` 和 `loadFileImport` 抛错时不会更新 `importState`。

置信度：高。当前代码和已有导入失败 UI 明确支持统一 `importState`，缺口只在方法外层状态收口。

## 目标与范围

- 所有非取消文件导入错误都设置 `importState = .failed` 并继续抛出给调用方。
- 取消导入设置 `importState = .idle`，保持取消语义。
- 增加正文 loader 失败测试。

## 非目标

- 不改变文件格式、大小限制、文件安全范围或导入 repository contract。
- 不改变视图的 `try?` 调用方式，本轮通过 store 状态保证用户可见错误。
- 不新增全量 UI 点击测试。

## 严格方案自审核记录

审核日期：2027-01-01
审核方式：主会话自审核，基于当前代码和现有阅读库测试
审核轮次：双轮
发现摘要：

- P0：无。
- P1：若把取消也设为失败，会误导用户。已明确区分 `CancellationError`，取消回到 idle。
- P1：仅修改视图无法覆盖元数据读取和 loader 失败。已把状态收口放在 store 方法边界。
- P2：真实 Photos / Files provider 的系统 UI 不在当前单元测试范围。使用注入的 fileImportLoader 覆盖错误契约。

写回修改：补充了失败阶段、取消状态和注入测试落点。
是否允许进入实现：是，用户已授权持续实施。

## TDD / 测试落点

先在 `Packages/LangoTraceUI/Tests/LangoTraceUITests/Reading/ReadingLibraryStoreTests.swift` 增加 loader 抛错测试，断言错误继续传播、repository 没有写入、`importState == .failed`。再实现 `performImportFile` + 外层错误收口。

## 涉及文件

- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingLibraryStore.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/Reading/ReadingLibraryStoreTests.swift`

## 验证命令

- `swift test --package-path Packages/LangoTraceUI --filter ReadingLibraryStoreTests`
- `scripts/check-docs.sh`
- `git diff --check`
- 完整 Build & Test 交给 GitHub Actions。

## 文档影响检查

本次修复现有阅读库错误状态，不改变产品、架构、数据或发布决策。完成后运行文档检查，无需新增 ADR 或 spec。

## 完成标准

- 失败测试先红后绿。
- Loader、文件元数据和 repository 导入错误都进入 `.failed`。
- 取消进入 `.idle`。
- 聚焦测试、文档检查和 CI Build & Test 通过后合并，并归档本方案。

## 实施记录

- `afb5dda` 统一文件导入错误收口，非取消错误进入 `.failed`，取消回到 `.idle`。
- `ReadingLibraryStoreTests` 21/21 通过，新增正文 loader 失败回归测试。
- PR #33 已合并，合并提交 `890372bbe7e8823484b9e6d7e2df4efa6778f71e`，Build & Test、Docs & Sanity 均通过。

## 剩余风险

本机不运行全量三端构建。系统文件选择器的权限拒绝由 store 的错误收口覆盖，但真实设备视觉布局仍需后续人工验证。
