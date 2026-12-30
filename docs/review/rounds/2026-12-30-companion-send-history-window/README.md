# 语伴发送历史窗口专项审查

- 审查类型：专项审查
- 启动时间：2026-12-30
- 完成时间：2026-12-30
- 状态：Verified
- 代码快照：`6bca17a`
- 触发原因：语伴发送每回合全量读取 thread 消息，随后引擎只使用最近 20 条，长会话存在不必要的内存和 SQLite 读取成本。

## 当前事实源

- `docs/plans/done/2026-12-30-refactor-companion-send-history-window.md`
- `docs/architecture/002-system-map.md`
- `Packages/LangoTraceData/Sources/LangoTraceData/GRDBCompanionRepository.swift`
- `LangoTraceApp/AppEnvironment+Companion.swift`

## 审查发现与处理

| ID | 级别 | 发现 | 处理 |
| --- | --- | --- | --- |
| P1-COMPANION-HISTORY-MATERIALIZE | P1 | `companionSend` 每次将完整 history 物化到内存，普通回合只发送最近 20 条 | 新增 `messageCount` 和 `recentMessages(limit:)`。没有待折叠摘要时读取最近 20 条，摘要折叠时才读取完整历史 |
| P2-COMPANION-ORDER | P2 | 直接使用倒序 SQL 会改变 provider 上下文顺序 | repository 读取尾部窗口后反转为 sequence 升序，再交给 engine |

## 验证记录

- TDD red：Data 测试先引用不存在的 `messageCount` / `recentMessages` seam，编译失败。
- TDD green：`recentMessages` 返回最近三条且保持升序，`messageCount` 返回完整总数。
- `swift test --package-path Packages/LangoTraceData --disable-sandbox --filter GRDBCompanionRepositoryTests`，13 tests / 1 suite 通过。
- `swift test --package-path Packages/LangoTraceData --disable-sandbox`，310 tests / 34 suites 通过。
- SwiftFormat 0.64.8 对三个变更文件检查通过，SwiftLint 仅既有复杂度、文件长度和行长度 warning。
- 远程 CI `52658516098` 在 `6bca17a` 通过所有步骤。

## 剩余风险

1. 语伴历史展示和 extraction 仍需要完整历史，极长会话的 UI 分页需要独立方案。
2. production utterances 和 candidate review API 仍返回完整数组，后续可单独评估 cursor / limit seam。
3. 本轮假定消息 sequence 连续递增，沿用现有 rolling summary 的 count / sequence 约定。
