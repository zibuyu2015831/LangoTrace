# 任务方案：架构与性能综合优化

状态：Done
自审核状态：Verified
类型：refactor
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

用户已明确授权对当前分支和 worktree 进行深入、全面的架构与性能评估和优化，允许重构既有实现、分批提交并推送远程，并要求完成后进行对抗式检查和测试。用户随后补充允许在必要时使用子代理，也允许更新开发文档、AGENTS.md 和 CLAUDE.md。该授权覆盖本方案中的实现、测试和文档同步范围。

## 需求与现状

当前分支 `arch/performance-review` 工作树在审查开始时干净，HEAD 为 `67c9b6b`。工程已经具备多包 SwiftUI、GRDB 本地存储、阅读库、学习内容、练习、TTS、语伴和学习者模型能力，但存在以下已由当前代码和基线测试证明的问题：

- `swift test --package-path Packages/LangoTraceData` 在当前 Swift 6 工具链下因测试跨 `await` 返回非 Sendable 的 `GRDB.Row` 而无法编译。
- `GRDBReadingLibraryRepository.listDocuments` 使用 `SELECT d.*` 并对每篇文档额外执行标签和合集查询，造成全文载入和 2N+1 查询。
- 阅读列表排序缺少匹配的组合索引。
- 搜索面板每次打开都会全量重建索引，搜索查询先加载全部命中行再在 Swift 中截断。
- `GRDBLocalExportService.schemaVersion` 仍写死为 `v26`，数据库迁移已经到 v34。
- `AppDatabase` 只设置外键，未设置适合本地应用的 WAL、忙等待和有界 WAL 检查点参数。
- `LearningContentStore`、阅读列表和三端视图存在重复查询、主线程解析和状态上下文陈旧风险。审查发现还包括同一语言空间改名、目标语言或等级更新后阅读 store 没有同步，以及长文档 Markdown 解析在主 actor 执行。

## 目标

1. 先恢复所有受影响 Package 的可编译和可验证状态。
2. 降低本地数据库读取的查询次数、内存峰值和排序成本，保持数据一致性和本地优先隐私边界。
3. 避免搜索和阅读页面在重复出现、快速输入或长文档场景下阻塞交互。
4. 修复导出 schema 版本事实漂移，并同步架构和规范文档到当前代码快照。
5. 为后续 `DatabasePool`、学习内容 projection 和媒体缩略图优化留下清晰的边界和证据，不把未完成的未来能力写成已完成。

## 范围

### 本轮实施

- Data 包 Swift 6 Sendable 测试修复。
- AppDatabase 数据库运行参数、schema 版本单一事实源和性能相关组合索引 migration。
- 阅读文档列表的窄列投影、标签/合集批量预取和列表排序索引。
- 本地搜索查询的数据库侧分组上限、索引重建的重复工作削减和测试覆盖。
- 阅读库 reload 的重复查询和删除列表刷新优化。
- 阅读长文档 parse/render 的取消安全后台任务，以及同一语言空间配置变化后的阅读上下文同步。
- 受上述变化影响的 architecture、spec、testing 和 review 文档。

### 本轮不做

- 不在本轮把所有仓储从 `DatabaseQueue` 迁移到 `DatabasePool`。该变更会触及多个 Package 和构造器边界，先保留为后续独立方案并记录性能依据。
- 不在本轮实现完整的学习内容 projection、媒体缩略图服务或流式导出。这些属于独立的跨 Package 重构，先在剩余风险中记录具体入口。
- 不改变产品北极星、隐私边界、同步策略、Provider 凭证存储或用户可见语言等级语义。

## 证据与决策依据

- 当前代码：`Packages/LangoTraceData/Sources/LangoTraceData/AppDatabase.swift`、`GRDBReadingLibraryRepository.swift`、`GRDBLocalSearchRepository.swift`、`GRDBLocalExportService.swift`、`Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingLibraryStore.swift`、`ReadingDocumentStore.swift`、`LearningContentStore.swift`。
- 基线命令：`swift test --package-path Packages/LangoTraceCore` 通过 280 个测试；`swift test --package-path Packages/LangoTraceData` 在 `DiagnosticEventRepositoryTests.swift:39` 编译失败。
- 子代理只读审查：数据库审查指出 DatabaseQueue 串行读写、阅读列表 2N+1、搜索全量重建和 schema 版本漂移；UI 审查指出主 actor 解析、重复列表查询和语言空间上下文陈旧。
- 约束文档：`docs/spec/007-data-storage-migration-export-and-attachments.md`、`docs/spec/009-testing-and-verification.md`、`docs/spec/004-swiftui-architecture.md`、`docs/architecture/002-system-map.md`、`docs/plans/plan-review-protocol.md`。
- 本仓库处于早期阶段，允许重构早期实现，但数据迁移和行为变化必须留有 active plan、测试和文档记录。

## 严格方案自审核记录

审核日期：2026-12-30
审核方式：两条只读子代理审查 + 主会话当前 HEAD 逐条核验
审核轮次：完整双轮
未使用隔离审查的原因：已使用只读子代理，子代理未修改生产代码

### 第一轮架构审查

- P0：未发现会阻塞本轮低风险优化的产品或隐私冲突。
- P1：阅读列表存在全文 `SELECT d.*`、2N+1 查询和排序索引缺口。已纳入本轮。
- P1：搜索每次打开全量重建并在 Swift 侧截断。已纳入本轮。
- P1：导出 schema 版本落后于迁移头。已纳入本轮。
- P1：阅读 store 的语言空间上下文可能陈旧，长文档 parse/render 运行在主 actor。已纳入本轮。
- P2：`DatabasePool`、学习内容 projection、媒体缩略图和流式导出属于更大范围，明确留作后续方案。

### 第二轮测试、安全和落地审查

- Sendable 回归测试落在 `Packages/LangoTraceData/Tests/LangoTraceDataTests/DiagnosticEventRepositoryTests.swift`，先失败用例是当前跨 await 返回 `Row` 的编译错误，修复后保留等价断言。
- 阅读列表新增批量预取、窄列投影、排序和搜索回归测试，验证结果内容与旧行为一致。
- 搜索新增数据库侧上限测试，验证每个 group 不超过 `perGroupLimit` 且不会加载无界结果。
- 数据库配置和 schema 版本新增 migration / manifest 测试。迁移必须幂等，不能改写用户正文或敏感凭证。
- 后台 parse/render 使用 generation token 和取消测试，旧文档结果不能覆盖新文档状态。
- 文档影响包括 architecture system map、spec/007 导出版本说明、testing 入口和 review round 记录。

是否允许进入实现：是。用户已在本任务中明确授权实现和文档更新。

## TDD / 测试落点

### Phase 1 数据基础

- `DiagnosticEventRepositoryTests.swift` 将非 Sendable `Row` 映射成 Sendable 标量后再断言。
- `AppDatabaseTests.swift` 新增 schema 版本和数据库运行参数回归。
- `LocalExportServiceTests.swift` 断言 manifest schemaVersion 与 AppDatabase 单一事实源一致。
- `GRDBReadingLibraryRepositoryTests.swift` 新增大列表标签/合集批量读取结果一致性测试和窄列不影响摘要字段测试。

### Phase 2 搜索与阅读体验

- `LocalSearchTests.swift` 新增每个结果组上限和大命中集合截断测试。
- `ReadingLibraryStoreTests.swift` 新增 active/deleted 刷新策略和重复 reload 取消测试。
- `ReadingDocumentStoreTests.swift` 或现有阅读 store 测试新增上下文更新、长文档 stale-result 和取消测试。

聚焦命令：

```bash
swift test --package-path Packages/LangoTraceCore
swift test --package-path Packages/LangoTraceData
swift test --package-path Packages/LangoTraceLearnerModel
swift test --package-path Packages/LangoTraceUI
```

完整验证：按仓库约束由 GitHub Actions 执行 `scripts/verify.sh` 和多端构建。由于本机磁盘当前仅约 24 GiB 可用，本机不主动运行全量脚本。

## 实施记录

- 2026-12-30：完成基线、静态审计和只读架构/UI 子代理审查，确认 Data 包基线编译失败和多项 P1 性能问题。
- 2026-12-30：`8b7892c` 完成 Data 基础优化。修复 Swift 6 测试 Sendable 编译错误，加入 v34 性能 migration、数据库运行参数、窄投影、批量标签 / 合集预取、数据库侧搜索分组上限、搜索重建去重和导出 schema 单一事实源。Data 通过 291 个测试后又新增搜索回归测试。
- 2026-12-30：`c645a86` 完成 UI 读取路径优化。阅读 reload 并发读取 active / deleted，搜索刷新只读 active，长文档 parse/render 移出主 actor，阅读上下文支持同空间元数据变化，新增上下文刷新测试。UI 全套通过 629 个测试。
- 2026-12-30：`dcfcfde` 修复阅读搜索重建错误纳入历史 structure version 的风险，改为 SQL 连接当前版本并新增对抗式回归测试。最终 Core 280、Data 292、LearnerModel 71、UI 629 个测试通过，全部提交已推送 `origin/arch/performance-review`。
- 2026-12-30：完成 architecture system map、spec/007、README、技术路线和专项 review round 文档同步。完整 `scripts/verify.sh` 与三端构建按仓库约束留给 GitHub Actions。
- 2026-12-30：后续审查完成 DatabasePool 运行时、学习内容 projection、照片展示、bounded export、阅读句子分段复用和本地 memory FTS cursor 重建优化，分别以独立提交推送。系统地图快照更新为 `42f2624`。
- 2026-12-30：发现 workflow 声明的 SwiftFormat 0.62.1 release asset 实际返回 0.64.8。`42f2624` 固定为 0.64.8，加入 zip SHA-256 与版本断言，统一格式化 41 个文件，并修正受格式化影响的源码契约测试。run `52626332623` 与 `52630316953` 的格式门失败已定位并修复。run `52634814369` 因 macOS runner 容量排队约 15 分钟后取消，随后 run `52637298465` 在 `6ee01a4` 上完整通过。

## 完成标准

- Data、Core、LearnerModel、UI 聚焦测试通过，Data 不再有当前 Swift 6 Sendable 编译错误。
- 阅读列表和搜索的新增回归测试通过，避免全文列表投影、2N+1 标签/合集查询和无界搜索结果加载。
- 导出 manifest schemaVersion 自动跟随数据库迁移头。
- 架构和 spec 文档记录当前实现与剩余风险，system map 快照更新为最终 HEAD。
- 每个逻辑阶段形成独立 commit 并推送当前分支到远程，完成对抗式检查后再收口。

## 剩余风险

- `DatabaseQueue` 仍然串行化所有读写，高并发场景的进一步优化需要独立 `DatabasePool` 方案和跨包验证。
- 学习内容 projection 和媒体缩略图仍可能造成三端列表的 N+1 读取和图片解码峰值，后续应以性能 fixture 和 Instruments 再验证。
- 本机不运行全量多模拟器验证，最终跨平台构建结果依赖 GitHub Actions。
- 本机使用 SwiftFormat 0.64.8 通过全仓 lint，0/584 文件需要格式化。SwiftLint 通过且无 serious finding，本机当前仓库 warning 基线为 530。远程 run `52637298465` 已通过格式和三端构建门禁，真实设备人工交互验收仍属于后续发布验证。
