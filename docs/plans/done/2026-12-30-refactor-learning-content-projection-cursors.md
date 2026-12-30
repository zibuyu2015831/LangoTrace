# 任务方案：学习内容 projection 改用窄列 cursor

状态：Verified
自审核状态：Reviewed
类型：refactor
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

用户已授权当前分支进行架构和性能综合优化、重构、分批提交、远程推送和对抗式验证。本方案只收敛学习内容 projection 的读取实现，不改变产品行为、数据模型或隐私边界。

## 需求与现状

`LearningContentProjectionReader.load(spaceID:)` 已在单个 SQLite read transaction 内读取 entries、current learning material、sentences、memory candidates、practice candidates 和 practice readiness。当前实现对六个查询使用 `Row.fetchAll`，其中 materials、sentences、memory、practice 和 readiness 的 Row 数组都是纯中间态。多个查询还使用 `SELECT *`，会把 `original_generated_text`、JSON 扩展字段、practice answer 等 projection 不消费的列一起解码，造成大语言空间和长学习材料的内存峰值。

只读审查确认该问题为 P1 低行为风险、高内存收益。现有 `LearningContentProjectionReaderTests` 已覆盖空间隔离、current material、stale row 排除和 1005 entries 规模。实现必须继续保持单 read transaction、现有 SQL 过滤条件、排序语义和 projection 输出。

## 目标

1. entries、sentences、materials、memory、practice 和 readiness 查询改用 `Row.fetchCursor`。
2. 每个查询只选择 projection 实际消费的列。
3. sentences 直接构建 `sentencesByMaterialID`，materials cursor 直接生成 `renderingsByEntryID`，消除中间 Row 数组。
4. 保持所有结果顺序、current/deleted 条件、空间隔离和 enum fallback 行为。
5. 用 SQL trace 测试锁定窄列查询，避免未来回退到 `SELECT *`。

## 非目标

- 不修改 `LearningContentProjection` 的公开字段和模型语义。
- 不改变数据库 schema、migration、索引或导出格式。
- 不实现分页或增量 projection。页面当前需要完整 active snapshot，本轮只消除中间 Row 峰值。
- 不改变学习材料、memory candidate 或 practice candidate 的显示顺序。

## 来源 finding 与 work item

- `2026-12-30-architecture-performance-review` → PERF-06 后续性能空间 → 本方案将学习内容 projection 的中间 Row 峰值收敛为独立实现。
- 当前代码审计 → PROJECTION-01 → 六组 `fetchAll` 和 `SELECT *` 造成无界中间态。

## 约束映射与验证路径

- `docs/spec/007-data-storage-migration-export-and-attachments.md` 要求 SQLite / GRDB 作为长期主存储，并保持本地优先数据边界。
- `docs/spec/004-swiftui-architecture.md` 要求共享 Store 通过 projection seam 读取，页面不直接持有数据库行。
- `docs/spec/009-testing-and-verification.md` 要求行为变更先写 Package 单元测试，重验证交由 CI。

## 涉及代码和文档

- `Packages/LangoTraceData/Sources/LangoTraceData/LearningContentProjection.swift`
- `Packages/LangoTraceData/Tests/LangoTraceDataTests/LearningContentProjectionReaderTests.swift`
- `docs/architecture/002-system-map.md`
- `docs/review/rounds/2026-12-30-learning-content-projection-cursors/README.md`

## 实施方案

1. 先添加 SQL trace 回归测试。测试在现有 `SELECT *` 实现下必须失败，明确列出 entries、materials、sentences、memory、practice 和 readiness 的 projection 查询列集合。
2. 将查询改为窄列 SQL 和 `Row.fetchCursor`。cursor 循环内立即映射成值模型或最终字典，避免保留纯中间 Row 数组。
3. 在每个 cursor 循环中检查 `Task.isCancelled`。若取消发生，抛出 `CancellationError`，保持 async reader 的取消边界。
4. 运行 Data 聚焦测试、Data 全量测试、SwiftLint、SwiftFormat 和 docs 检查。
5. 更新 system map、专项 review round 和本方案实施记录，完成后移动到 `docs/plans/done/`。

## 严格方案自审核记录

审核日期：2026-12-30
审核方式：只读子代理审查 + 主会话当前代码核验
审核轮次：完整双轮
未使用隔离审查的原因：已使用 `/root/projection_cursor_audit`，子代理未修改生产代码

第一轮发现与修订：

- P1：遗漏列会改变 `StoredEnumDecoding` 或模型输出。修订为逐列核对 helper 消费字段，并保留 fallback 和所有现有 JOIN 条件。
- P1：material、sentence 和 practice 的顺序变化会影响 UI。修订为保留 `material_id ASC, position ASC`、`entry_id ASC, created_at DESC` 和现有 material 排序。
- P2：完整 projection 仍需要保留最终值模型数组，cursor 只能消除中间态。明确本轮收益和边界，不宣称实现分页。

第二轮测试、安全和落地审查：

- TDD 红测落在 `LearningContentProjectionReaderTests`，通过 GRDB `Database.trace` 验证 projection SQL 不再使用 `SELECT *`，旧实现必须失败。
- trace 只记录 SQL 形状，不记录绑定参数，避免测试日志包含用户文本。
- 取消检查只抛出标准 `CancellationError`，不写数据库、不改变持久化状态。
- 验证命令包含 Data 聚焦、Data 全量、SwiftFormat、SwiftLint、docs 检查，跨平台构建由 GitHub Actions 负责。

是否允许进入实现：是。用户的综合优化授权覆盖本方案。

## TDD / 测试落点

- `Packages/LangoTraceData/Tests/LangoTraceDataTests/LearningContentProjectionReaderTests.swift`
- 先失败测试：`projectionUsesNarrowColumnQueries`。它建立最小数据库并捕获 projection 期间的 SQL，要求六类查询都列出明确字段且不出现 `SELECT *`。
- 保留并运行现有 `projectionLoadsActiveSnapshot`、`projectionIsSpaceIsolated`、`projectionDoesNotUseMaterialBindList` 和 `projectionReadFailureEmitsDiagnosticEvent`。

聚焦验证：

```bash
swift test --package-path Packages/LangoTraceData --disable-sandbox --filter LearningContentProjectionReaderTests
```

完整验证：

```bash
swift test --package-path Packages/LangoTraceData --disable-sandbox
swiftformat --lint . --exclude .build,build,DerivedData,LangoTrace.xcodeproj --cache ignore
swiftlint --no-cache
scripts/check-docs.sh
git diff --check
```

## 文档影响检查

完成后更新 `docs/architecture/002-system-map.md` 的学习内容 projection 读取事实，并创建 `docs/review/rounds/2026-12-30-learning-content-projection-cursors/README.md`。不修改产品主参考、ADR 或数据 schema 规范。

## 完成标准

- 六类 projection 查询使用窄列 cursor，源代码不再对这些读取使用 `SELECT *` 或 `Row.fetchAll`。
- SQL trace 回归测试在旧实现下失败，在新实现下通过。
- 所有现有 projection 语义和排序回归测试通过。
- Data 全量测试、lint、docs 检查通过。
- 代码与 review / architecture 文档同步，任务方案移入 done。

## 剩余风险

- `833fdfe` 已将六组 projection 读取改为窄列 cursor，句子、memory、practice 和 readiness 在 cursor 内直接构建最终值，materials 不再保留中间 Row 数组。
- TDD 红测 `projectionUsesNarrowColumnQueries` 先在旧 `SELECT *` 实现下失败，生产改动后通过。
- `swift test --package-path Packages/LangoTraceData --disable-sandbox --filter LearningContentProjectionReaderTests` 通过，5 tests。
- 聚焦 projection 测试重复运行 5 轮，5/5 通过，未出现失败或错误输出。
- `swift test --package-path Packages/LangoTraceData --disable-sandbox` 通过，307 tests / 34 suites。

## 实施记录

- 2026-12-30：新增 SQL trace 窄列契约测试，确认旧实现会因 `SELECT *` 失败。
- 2026-12-30：`833fdfe` 完成 entries、sentences、materials、memory、practice、readiness 的窄列 cursor 读取，添加循环内取消检查，保持单 read transaction、过滤条件和排序。
- 2026-12-30：`04470ea` 将 SQL trace 断言拆分为可 lint 的分段期望列表，避免硬性行长错误，不改变测试语义。
- 2026-12-30：Data 聚焦和全量测试通过。远程 CI `52644169236` 全部通过，包含所有 Package 测试、三端构建、macOS AppTests、SwiftLint、SwiftFormat、文档和空白检查。

## 当前剩余风险

- 最终 projection 仍需保留页面所需的值模型数组，超大空间仍可能占用较多内存。
- JSON grammar notes 仍在 cursor 循环内同步解码，未来可评估分块或后台 projection。
- 本轮没有引入 Instruments 或真实设备性能曲线，收益由 SQL trace、调用图和回归测试证明。
