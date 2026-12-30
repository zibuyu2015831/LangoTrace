# Language Companion 加载 stale guard 专项审查

- 审查类型：专项审查
- 启动时间：2026-12-30
- 完成时间：2026-12-30
- 状态：Verified
- 代码快照：`2148806`
- 触发原因：Companion 页面重复 load、clear 或 delete 后，旧异步 thread / deposited IDs 结果可能覆盖最新状态。

## 当前事实源

- `docs/plans/done/2026-12-30-refactor-companion-load-stale-guard.md`
- `docs/architecture/002-system-map.md`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/CompanionChatStore.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/Companion/CompanionChatStoreTests.swift`

## 审查发现与处理

| ID | 级别 | 发现 | 处理 |
| --- | --- | --- | --- |
| P1-COMPANION-THREAD-STALE | P1 | 较早 `loadThread` 返回后可以覆盖较新的 thread / messages | Store 为每次 load 递增 generation，并在 thread 返回后核对 |
| P1-COMPANION-DEPOSIT-STALE | P1 | 较早 deposited IDs 查询可以覆盖新加载状态 | 第二个异步边界同样核对 generation，旧集合被丢弃 |
| P2-COMPANION-CANCEL | P2 | action closure 没有统一可取消协议 | 保留底层自然完成，只丢弃过期结果，避免扩大 action contract |

## 验证记录

- TDD red：确定性 gate 测试在旧实现中复现旧 thread 和旧 deposited IDs 覆盖。
- UI 聚焦：`CompanionChatStoreTests` 7 tests 通过。
- UI package 全量：652 tests / 101 suites 通过。
- 远程完整 CI：GitHub Actions `52672628936` 全绿，覆盖全部 Package 测试、XcodeGen、iPhone / iPad / macOS 构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace。

## 剩余风险

1. 旧 action 底层读取仍会完成并消耗少量 IO，generation guard 不主动取消不可取消 repository action。
2. `send()` 与 destructive clear/delete 的并发仍有独立状态边界，当前 UI 依赖现有操作禁用和后续专项审查。
