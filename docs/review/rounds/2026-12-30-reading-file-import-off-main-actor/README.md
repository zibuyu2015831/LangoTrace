# 阅读文件导入主 actor 阻塞专项审查

- 审查类型：专项审查
- 启动时间：2026-12-30
- 完成时间：2026-12-30
- 状态：Verified
- 代码快照：`2a407b7`
- 触发原因：`ReadingLibraryStore.importFile` 在 `@MainActor` 中同步读取文件并解码文本，允许范围内的大文件会阻塞 SwiftUI 交互。

## 当前事实源

- `docs/plans/done/2026-12-30-refactor-reading-file-import-off-main-actor.md`
- `docs/architecture/002-system-map.md`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingLibraryStore.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/Reading/ReadingLibraryStoreTests.swift`

## 审查发现与处理

| ID | 级别 | 发现 | 处理 |
| --- | --- | --- | --- |
| P1-UI-IMPORT | P1 | `Data(contentsOf:)` 和 UTF 解码继承 Store 主 actor，文件导入会阻塞交互 | 新增 `ReadingFileImportLoader`，由 utility detached task 执行读取和解码，并绑定 cancellation handler |
| P1-UI-IMPORT-SCOPE | P1 | security-scoped URL 若提前停止访问，detached loader 可能读失败 | `startAccessingSecurityScopedResource` 的 `defer` 覆盖完整 loader await 生命周期 |
| P2-UI-IMPORT-CANCEL | P2 | 取消任务可能在读取完成后继续进入 repository | loader 前后和写入前检查 `Task.checkCancellation()`，取消测试确认不产生 import input |

## 验证记录

- TDD red：新增测试引用 loader seam，旧实现因缺少 `fileImportLoader` 参数先编译失败。
- TDD green：`importsMarkdownFilesOffMainActor`、unsupported format preflight 和 cancellation tests 通过。
- `swift test --package-path Packages/LangoTraceUI --disable-sandbox --filter ReadingLibraryStoreTests` 通过，14 tests。
- `swift test --package-path Packages/LangoTraceUI --disable-sandbox` 通过，646 tests / 101 suites。
- 远程 CI `52648509772` 在 `2a407b7` 通过，所有 Package 测试、iPhone/iPad/macOS 构建、macOS AppTests、SwiftLint、SwiftFormat、文档和空白检查均通过。

## 剩余风险

1. loader 仍在 2 MB 硬上限内一次性产生 Data 和 String，更大附件需要独立流式解析方案。
2. 本轮未覆盖真实 document picker / macOS open panel 的人工权限时序，保留为模拟器或真机验证项。
