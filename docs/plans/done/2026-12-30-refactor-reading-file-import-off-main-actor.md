# 任务方案：阅读文件导入移出主 actor

状态：Verified
自审核状态：Reviewed
类型：refactor
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

用户已授权当前分支进行深入架构和性能优化、重构、测试、分批提交、远程推送和对抗式验证。本方案处理阅读文件导入的交互阻塞，不改变文件权限、导入格式、数据模型或外发边界。

## 需求与现状

`ReadingLibraryStore` 是 `@MainActor` 类型。`importFile(url:)` 在主 actor 方法中直接执行 `Data(contentsOf:)` 和 `ReadingImportPreflight.decodeTextData`。调用方虽然使用 `Task`，任务继承主 actor，因此大文件读取和 UTF 解码仍会阻塞 SwiftUI 交互。当前 metadata preflight 已在读取 body 前执行，硬限制为 2 MB，本问题仍会在允许范围内造成可见卡顿。

只读 UI 审计 finding `P1-UI-IMPORT` 确认该路径是当前阅读体验中最高优先级的剩余主 actor I/O 问题。安全 scoped resource 必须覆盖 detached 任务的完整 await 生命周期，不能提前停止访问。

## 目标

1. 保持 metadata-before-read 和 security-scoped resource 短生命周期边界。
2. 将文件读取和文本解码放入 utility detached task，不在主 actor 执行阻塞 I/O 或大段字符串解码。
3. 在 detached 任务开始和结束检查取消，取消后不进入导入写入或 reload。
4. 保持 `.txt` / `.md` 支持、UTF-8/UTF-16 解码顺序、preflight 错误和原有 `ReadingInlineDocumentImportInput` 字段。
5. 用测试锁定 loader 在非主线程执行，并覆盖成功导入、metadata 拒绝不读 body 和取消后的状态边界。

## 非目标

- 不改变 reading schema、文件大小限制、外部路径持久化策略或导入数据格式。
- 不实现流式文本解析。当前 2 MB 上限下，detached bounded read 足以消除 UI 阻塞，流式导入另行评估。
- 不改变 repository 写入并发模型，也不处理阅读列表删除范围或缓存 stale-result 问题。

## 来源 finding 与 work item

- `2026-12-30` UI 异步审计 → `P1-UI-IMPORT` → 本方案将 `ReadingLibraryStore.importFile` 的读取与解码移入 utility detached loader。
- `2026-12-30-followup-performance-hardening` → 未关闭的主 actor 文件 I/O 风险 → 本方案提供独立 TDD 和文档收口。

## 约束映射与验证路径

- `docs/spec/007-data-storage-migration-export-and-attachments.md` 要求文件导入先做 metadata preflight，不持久化外部路径。
- `docs/spec/004-swiftui-architecture.md` 要求 SwiftUI Store 不在主 actor 执行可阻塞的文件或数据库工作。
- `docs/spec/009-testing-and-verification.md` 要求行为和并发边界先在 UI package 测试，再由 CI 做跨平台验证。

## 涉及代码和文档

- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingLibraryStore.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/Reading/ReadingLibraryStoreTests.swift`
- `docs/architecture/002-system-map.md`
- `docs/review/rounds/2026-12-30-reading-file-import-off-main-actor/README.md`

## 实施方案

1. 先添加 loader seam 测试。测试要求注入 loader 在非主线程执行，并保留成功导入字段断言。旧实现没有该 seam，测试先失败。
2. 为 `ReadingLibraryStore` 增加 `@Sendable` 文件导入 loader，默认实现由 `Task.detached(priority: .utility)` 执行文件读取和 `ReadingImportPreflight.decodeTextData`。
3. 使用 `withTaskCancellationHandler` 绑定 detached task。读取前后调用 `Task.checkCancellation()`，取消后不设置成功状态、不写入 repository。
4. 保留 security-scoped access 的 `defer`，令 detached loader 完成后才停止访问。
5. 运行 UI 聚焦测试、UI 全量测试、SwiftFormat、SwiftLint、docs 检查和远程完整 CI。

## 严格方案自审核记录

审核日期：2026-12-30
审核方式：`/root/ui_async_audit` 只读审计 + 主会话代码核验
审核轮次：完整双轮

第一轮问题与修订：

- P1：如果只把 `Data(contentsOf:)` 放入 detached task，UTF 解码仍会在主 actor 执行。修订为 loader 在 detached task 内同时读取和调用 `decodeTextData`。
- P1：security-scoped URL 不能在发起 detached task 后立即停止访问。修订为 `defer` 仍包住完整 `await loader` 生命周期。
- P2：detached task 默认不继承取消。修订为保存 task handle，并用 `withTaskCancellationHandler` 在外层取消时调用 `task.cancel()`，同时在 loader 前后检查取消。

第二轮测试和落地审查：

- TDD 测试落在 `ReadingLibraryStoreTests`，注入 loader 并检查非主线程执行和导入结果。
- metadata 拒绝用不应被调用的 loader 覆盖，锁定读取前 preflight。
- 取消测试只断言 store 不写入、不把状态伪装为成功，不依赖真实文件系统时序。
- 不新增权限、数据库 schema 或敏感内容日志。

是否允许进入实现：是。用户综合优化授权覆盖本方案。

## TDD / 测试落点

- `Packages/LangoTraceUI/Tests/LangoTraceUITests/Reading/ReadingLibraryStoreTests.swift`
- 先失败测试：`importsMarkdownFilesOffMainActor`，注入文件 loader 并要求它不在主线程执行。
- 回归测试：`importsMarkdownFile`、新增 metadata 拒绝不读取 body 用例。

聚焦验证：

```bash
swift test --package-path Packages/LangoTraceUI --disable-sandbox --filter ReadingLibraryStoreTests
```

完整验证：

```bash
swift test --package-path Packages/LangoTraceUI --disable-sandbox
swiftformat --lint . --exclude .build,build,DerivedData,LangoTrace.xcodeproj --cache ignore
swiftlint --no-cache
scripts/check-docs.sh
git diff --check
```

## 文档影响检查

完成后更新 system map 的阅读导入事实，并创建专项 review round。产品主参考、ADR、数据 schema 和权限规范不需要改变，只补充当前实现的异步边界。

## 完成标准

- `importFile` 的文件读取和文本解码不在主 actor 执行。
- metadata 拒绝在读取 body 前返回，security-scoped access 覆盖 detached loader 完整生命周期。
- 外层取消不会写入阅读文档，也不会把 `importState` 标记为成功。
- UI 聚焦和全量测试、远程 CI、lint、文档检查通过。
- 代码、system map、review round 和任务方案同步，方案移入 `docs/plans/done/`。

## 剩余风险

- detached loader 仍在 2 MB 硬上限内一次性产生 Data 和 String。更大文件或附件导入需要独立流式解析方案。
- 本轮不覆盖真实 document picker / macOS open panel 的人工权限时序，保留为模拟器/真机验证项。

## 实施记录

- 2026-12-30：新增 `importsMarkdownFilesOffMainActor`，旧实现因缺少 loader seam 先编译失败，完成 detached loader 后通过。
- 2026-12-30：`2a407b7` 将文件读取和文本解码移入 utility detached task，使用 cancellation handler 绑定 task 生命周期，保留 metadata-before-read 和 security-scoped `defer`。
- 2026-12-30：新增 unsupported format 不调用 loader、取消不写入 repository 的回归测试。
- 2026-12-30：UI 聚焦 `ReadingLibraryStoreTests` 14 tests 通过，UI package 全量 646 tests / 101 suites 通过。
- 2026-12-30：远程 CI `52648509772` 在 `2a407b7` 全部通过，包含所有 Package 测试、三端构建、macOS AppTests、SwiftLint、SwiftFormat、文档和空白检查。专项 review round 已创建，方案可归档。
