# 文档审查：架构与性能综合优化

审查类型：专项审查
日期：2026-12-30
代码快照：42f262462deba8fd744ea5790ec45ce82fcf7cc1
状态：Verified
当前事实源：`docs/plans/done/2026-12-30-refactor-architecture-performance-review.md`、`docs/architecture/002-system-map.md`、`docs/spec/007-data-storage-migration-export-and-attachments.md`
后续覆盖记录：none
可作为依据：Yes

## 1. 触发原因

用户要求对当前分支进行架构和性能综合评估、优化、分批推送和对抗式验证。本轮涉及数据库迁移、搜索派生索引、阅读 UI 状态同步和验证策略，命中文档审查机制中的数据层、包边界、验证脚本和架构快照触发条件。

## 2. 审查范围

- `Packages/LangoTraceData/Sources/LangoTraceData/AppDatabase.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/AppDatabasePerformanceMigration.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/GRDBReadingLibraryRepository.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/GRDBLocalSearchRepository.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/GRDBLocalExportService.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingLibraryStore.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingDocumentStore.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingViews.swift`
- `docs/architecture/002-system-map.md`
- `docs/spec/007-data-storage-migration-export-and-attachments.md`

## 3. 发现与处理

| 编号 | 严重度 | 发现 | 处理 |
| --- | --- | --- | --- |
| PERF-01 | P1 | 阅读列表使用宽列投影，并对每篇文档重复读取标签和合集 | 已改为元数据窄投影和批量预取，保留原有展示结果 |
| PERF-02 | P1 | FTS 搜索先加载无界命中再在 Swift 截断，面板重复全量重建 | 已把分组上限下推 SQL，并让同一面板 store 只准备一次 |
| PERF-03 | P1 | 搜索重建可能读取历史阅读结构版本 | 已用当前版本 join 修复，并新增旧版本文本不得命中的回归测试 |
| PERF-04 | P1 | 导出 manifest schemaVersion 与迁移头漂移 | 已由 `AppDatabase.currentSchemaVersion` 单一事实源提供 |
| PERF-05 | P1 | 长文档 Markdown parse/render 位于主 actor，同空间语言配置变化可能残留旧上下文 | 已移入 detached task，并加入上下文刷新、取消和 generation guard |
| PERF-06 | P2 | `DatabaseQueue`、学习内容 projection、媒体解码和流式导出仍有后续性能空间 | 已记录为独立后续方案，未把未完成能力写成当前实现 |

## 4. 验证结果

已通过：

- `swift test --package-path Packages/LangoTraceCore --disable-sandbox`，280 tests。
- `swift test --package-path Packages/LangoTraceData --disable-sandbox`，292 tests。
- `swift test --package-path Packages/LangoTraceLearnerModel --disable-sandbox`，71 tests。
- `swift test --package-path Packages/LangoTraceUI --disable-sandbox`，629 tests。
- `git diff --check`。
- 对抗式阅读结构版本回归测试，确认历史 block 不会重新进入搜索索引。

本机没有运行 `scripts/verify.sh` 或三端 `xcodebuild`。仓库规范要求这类重验证放 GitHub Actions，本机磁盘剩余约 24 GiB，已在本地单元测试结束后清理各 Package 的 `.build`。远程 CI run `52634814369` 曾因 runner 容量排队取消，随后 run `52637298465` 在 `6ee01a4` 上成功完成全部 Package、三端构建、macOS AppTests、SwiftLint、SwiftFormat、docs 和 whitespace 门禁。

## 5. 分批提交与远程状态

- `8b7892c` `perf(data): optimize local reads and search paths`
- `c645a86` `perf(ui): move reading work off main actor`
- `dcfcfde` `fix(data): exclude stale reading structures from search`

三个提交均已推送到 `origin/arch/performance-review`。

本轮后续收口提交：

- `349d379` `perf(search): index memory and stream rebuild`
- `438570b` `docs: record local search memory review`
- `5649124` `style: align SwiftFormat with CI`
- `42f2624` `chore(ci): pin SwiftFormat release asset`

后续提交均已推送到 `origin/arch/performance-review`。SwiftFormat 0.62.1 的 GitHub release asset 实际返回 0.64.8，已改为 0.64.8、加入 zip SHA-256 校验和版本断言，并以同版本格式化 41 个文件。

## 6. 剩余风险

- `DatabaseQueue` 仍限制并发读写，需要独立 `DatabasePool` 方案和跨包 API 验证。
- 学习内容列表仍有 projection / 预聚合空间，照片显示仍可能触发高分辨率解码。
- 本机使用与 CI 相同的 SwiftFormat 0.64.8 完成 lint，结果为 0/584 文件需要格式化。SwiftLint 通过且无 serious finding，本机当前仓库 warning 总数为 530。远程 CI run `52637298465` 已完成完整跨平台构建和 macOS AppTests，仍未覆盖真实设备上的人工交互验收。
