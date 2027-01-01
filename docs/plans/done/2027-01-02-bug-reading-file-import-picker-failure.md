# 阅读文件选择器失败状态

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 用户确认记录

用户已授权自主推进项目开发和修复。本任务是现有阅读导入流程的错误状态修复，不改变导入格式、权限边界或持久化协议。

## 需求与现状

阅读库已有 `importState == .failed` 的用户提示。系统文件选择器返回 `.failure` 时，`ReadingViews` 当前只处理 `.success`，失败结果直接返回，用户看不到失败原因或重试入口。文件选择器 session 还可能在切换语言空间后过期，因此失败回调不能污染新空间。

## 复现方式

打开阅读库，触发系统文件选择器并取消或让文件访问失败。当前页面保持无错误提示，`ReadingLibraryStore.importState` 仍为 `.idle`。

## 预期行为

当前文件选择器 session 返回真实错误时，阅读库进入 `.failed`，沿用已有失败提示。用户主动取消保持 `.idle`，不显示错误。过期 session 的结果应被忽略。成功导入路径保持原有行为。

## 根因分析与置信度

根因是 `ReadingViews.swift` 的 `.fileImporter` completion 只使用 `guard case let .success(urls) = result`，没有 failure 分支。置信度：100%。依据是当前源码和已有 `importState == .failed` 展示路径。

## 目标、范围和不做什么

- 为文件选择器结果增加带 session 校验的 store seam，并区分用户取消。
- 在 View completion 中处理 `.failure`，清理 picker session 并更新失败态。
- 先失败测试锁定当前 session、过期 session 和 source-boundary 行为。
- 不改 `ReadingImportPreparation`、数据库 schema、文件格式、错误文案或成功导入逻辑。

## 证据与约束映射

- `docs/spec/010-apple-platform-interaction-and-accessibility.md` 要求系统交互失败提供可理解的恢复路径。
- `docs/spec/004-swiftui-architecture.md` 要求状态和副作用由 presentation model / action seam 承载，View 不直接吞掉错误。
- `docs/plans/README.md` 要求行为修复采用 TDD 并运行聚焦 package 测试。

## 涉及文件

- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingLibraryStore.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingViews.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/Reading/ReadingFilePickerFailureTests.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/EntryCreationFailureSurfaceTests.swift`

## 严格方案自审核记录

- 已确认失败态已经存在，不新增 UI，只接通系统 picker failure 到现有状态。
- 已确认 session 校验是必要的，避免语言空间切换后旧 picker 回调污染新状态。
- 已确认不需要全量构建。聚焦 UI package 测试覆盖 store 行为和 source boundary，远程 scope 会包含 UI / App / iOS。
- 剩余风险是不同文件访问错误仍映射为同一 generic 文案，符合当前现有错误模型，后续可单独细化。

## TDD / 测试落点

先在 `ReadingFilePickerFailureTests` 新增当前 session 失败、用户取消和过期 session 忽略用例，确认生产代码尚无该 seam 时失败。再在 `EntryCreationFailureSurfaceTests` 锁定 `.failure` 分支和无 `try?` 吞错。聚焦命令为：

`swift test --package-path Packages/LangoTraceUI --jobs 2 --no-parallel --filter 'ReadingFilePickerFailureTests|EntryCreationFailureSurfaceTests'`

## 实施方案

1. 新增 `ReadingLibraryStore.handleFileImportFailure(for:error:)`，仅接受当前 `spaceGeneration`，将 `.userCancelled` 保持为 `.idle`。
2. 将 `.fileImporter` completion 改为显式 switch，failure 分支清除 session 并调用该 seam，success 分支保持原导入任务。
3. 运行聚焦测试、SwiftFormat、SwiftLint、文档检查和 diff 检查。
4. 创建独立 PR，按 changed-path scope 验证后合并。

## 验证命令

- `swift test --package-path Packages/LangoTraceUI --jobs 2 --no-parallel --filter 'ReadingFilePickerFailureTests|EntryCreationFailureSurfaceTests'`
- `swiftformat --lint Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingLibraryStore.swift Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingViews.swift Packages/LangoTraceUI/Tests/LangoTraceUITests/Reading/ReadingFilePickerFailureTests.swift Packages/LangoTraceUI/Tests/LangoTraceUITests/EntryCreationFailureSurfaceTests.swift`
- `swiftlint lint --path Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingLibraryStore.swift --path Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingViews.swift --path Packages/LangoTraceUI/Tests/LangoTraceUITests/Reading/ReadingFilePickerFailureTests.swift --path Packages/LangoTraceUI/Tests/LangoTraceUITests/EntryCreationFailureSurfaceTests.swift`
- `scripts/check-docs.sh`
- `git diff --check`

## 文档影响检查

只修复已有阅读导入状态接线，不改变产品或架构边界。完成后检查阅读相关实现地图和 review 索引是否需要事实更新。

## 完成标准

- 当前 session 的 picker failure 显示导入失败态，用户取消保持空闲态。
- 过期 session 不改变新空间状态。
- source-boundary 测试确认 failure 分支存在且没有 `try?` 吞掉导入错误。
- 聚焦测试和静态检查通过，PR 合并后主干干净。

## 剩余风险

不同文件访问错误共用通用错误文案，暂不区分具体系统原因。


## 实施与验证记录

- 已在 PR #143 实现并合并，提交 `74e03e9e3f8df0251ba32f214045a3c909381db4`。
- 聚焦测试通过：`swift test --package-path Packages/LangoTraceUI --jobs 2 --no-parallel --filter 'ReadingFilePickerFailureTests|EntryCreationFailureSurfaceTests'`，42 tests passed。
- `swiftlint`、`scripts/check-docs.sh` 和 `git diff --check` 通过。
- GitHub Actions run `53186588589` 的 Determine validation scope、Docs & Sanity 和 Build & Test 均通过。
- 本机未安装 `swiftformat`，格式检查由 CI 使用仓库固定工具完成。

## 结果

文件选择器失败现在会进入现有失败态，用户取消保持空闲态，过期 session 被忽略。阅读相关实现地图与架构边界未发生变化。
