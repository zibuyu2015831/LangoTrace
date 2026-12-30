# 语伴操作一致性与提取隐私专项审查

- 审查类型：专项审查
- 启动时间：2026-12-30
- 完成时间：2026-12-30
- 状态：Verified
- 代码快照：`dd55758c5019a27e588b014b3d0f021159188269`
- 触发原因：clear/delete 与 late send 之间存在复活消息的竞态，显式 extraction 直接把持久化会话原文交给 Provider，且 user / assistant turn 不是原子写入。

## 当前事实源

- `docs/plans/active/2026-12-30-bug-companion-operation-consistency-and-extraction-privacy.md`
- `docs/architecture/002-system-map.md`
- `docs/spec/005-ai-provider-prompt-and-privacy.md`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/CompanionChatStore.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/GRDBCompanionRepository+Turn.swift`
- `Packages/LangoTraceAI/Sources/LangoTraceAI/CompanionExtractionEngine.swift`
- `LangoTraceApp/AppEnvironment+Companion.swift`

## 审查发现与处理

| ID | 级别 | 发现 | 处理 |
| --- | --- | --- | --- |
| COMPANION-CONSISTENCY-01 | P0 | 清空或删除期间，已经发出的 send 可能晚到并把消息写回已清理 thread。 | Store 为 send / extraction 维护 generation 和线程安全 cancellation token。clear、delete、reload、reconnect 先失效旧操作，App 在 Provider 返回与本地写入前复查 token。 |
| COMPANION-PRIVACY-01 | P0 | extraction 绕过现有 ADR-008 PII scrub，把手机号和身份证原文发送给 Provider。 | `CompanionExtractionEngine` 增加 scrub seam，生产 App 注入 `PIIScrubber.scrub`，并以 transport capture regression 锁定外发占位符。 |
| COMPANION-CONSISTENCY-02 | P1 | user 和 assistant 两条消息分开写入，第二条失败会留下半个 turn。 | `GRDBCompanionRepository.appendTurn` 在一个 writer transaction 内分配 sequence 并提交两条消息。 |
| COMPANION-DATA-01 | P1 | 固定 candidate id 使重复 extraction 可能冲突，写入错误又可能被包装成成功。 | 每批使用 UUID 前缀，append 失败向上返回明确失败状态。 |
| COMPANION-PERF-01 | P2 | 长历史和 extraction 窗口仍可能产生较高内存峰值，未在本轮扩大范围。 | 记录为独立后续性能方案，当前修复先保证一致性、取消语义和隐私边界。 |

## 验证记录

- TDD red：先加入 late send、原子 turn、scrub transport 和 candidate uniqueness 回归用例，再实现修复。
- AI 聚焦：`swift test --package-path Packages/LangoTraceAI --filter CompanionExtractionEngineTests`，9 tests passed。
- Data 聚焦：`swift test --package-path Packages/LangoTraceData --filter GRDBCompanionRepositoryTests`，14 tests passed。
- UI 聚焦：`swift test --package-path Packages/LangoTraceUI --filter CompanionChatStoreTests`，9 tests passed。
- 远程完整 CI：GitHub Actions `52724635813` 在 `dd55758` 上成功，覆盖 Package tests、XcodeGen、三端构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace。
- 文档检查：`scripts/check-docs.sh` 与 `git diff --check` 通过。

## 剩余风险

1. URLSession transport 是否立即停止仍取决于底层实现，token 保证晚到结果不再写入当前本地状态。
2. 兼容的旧 non-cancellable seam 只能依靠 Store generation 丢弃结果，生产 App 已使用 cancellable seam。
3. 长历史加载、extraction 分页、候选批量写入和流式 partial 的线性开销仍需要独立方案。

