# 语伴清理竞态与提取隐私边界修复

状态：User Approved  
自审核状态：Reviewed  
类型：bug  
创建日期：2026-12-30  
最后更新日期：2026-12-30

## 用户确认记录

用户已授权对当前分支进行架构、性能、交互和隐私边界修复，并允许必要重构。该授权覆盖本方案的语伴操作一致性、显式提取脱敏和消息事务写入，不改变语伴默认关闭、扎根记录、本地优先或 Provider 抽象决策。

## 需求或 Bug 描述

对抗式审查发现两个高风险问题：

1. `CompanionChatStore.send()` 没有可取消操作标记。用户在 Provider 请求进行期间清空或删除会话时，旧请求返回后 App 仍可能追加 user / assistant 消息，导致用户明确删除的内容复活。
2. `CompanionExtractionEngine` 将持久化会话原文直接发送给 Provider，未复用 `PIIScrubber`。这违反 ADR-008 对手机号和身份证号在任何外发前确定性脱敏的要求。

另外，成功发送的 user 和 assistant 消息分两次 writer transaction 写入，第二次失败会留下孤立 user 消息，违背 action contract 的原子性描述。重复提取使用固定 candidate id 前缀，跨批次可能主键冲突并被静默吞掉。

## 复现方式

- 启动已有语伴会话并发送一条消息，在 `CompanionChatActions.send` 等待 Provider 返回期间执行清空或删除。旧实现中，返回成功后数据库仍会出现旧 turn。
- 在会话中保存包含手机号或身份证号的消息，显式点击提取。旧实现的 transport 捕获到原始号码。
- 模拟 assistant append 失败。旧实现可能已经提交 user message。

## 预期行为

- 清空或删除开始后，当前发送操作被标记取消。晚到结果不得更新 UI，也不得向已清理会话追加消息。
- 显式提取复用 `PIIScrubber`，Provider 只收到脱敏后的会话文本。数据库中的原文保留在本地。
- 一次成功发送的两条消息在同一个数据库写事务中提交，失败时不留下半个 turn。
- 不同提取批次使用不冲突的 candidate id。

## 根因分析与置信度

置信度：99%。

证据来自 `CompanionChatStore.swift`、`AppEnvironment+Companion.swift`、`GRDBCompanionRepository.swift`、`CompanionExtractionEngine.swift` 和 `ADR-008`。Store 只有 `isSending`，没有 operation generation 或 cancel token。App send 在 reply 成功后无条件进行两次 append。Extraction engine 直接把 `message.content` 映射到 `ConversationMessage`，没有 scrub seam。

备选原因：Provider 自身取消可能降低竞态出现概率，但它不能保证 clear/delete 和数据库写入之间的顺序，也不能替代外发前脱敏，因此不改变修复必要性。

## 目标、范围和非目标

目标：

- 为 UI 操作增加线程安全的 cancellation token 和 generation guard。
- 让 clear/delete 使旧 send/extract 结果失效，旧结果不能更新 Store。
- App send 在读取、Provider 返回和持久化前检查 token。
- Data 增加 `appendTurn` 单事务写入 user + assistant。
- Extraction engine 增加可注入 scrub seam，App 使用 `PIIScrubber.scrub`。
- 每次提取生成唯一批次 id 前缀。
- 新增 Data、AI、UI 回归测试。

非目标：

- 本轮不实现语伴历史分页、滚动摘要重试策略或提取分页。这些是后续性能任务。
- 本轮不清理历史数据库中的原文。原文是本地用户主数据，scrub 只作用于外发。
- 本轮不改变 consent 文案或增加新的隐私授权门。

## 约束映射与验证路径

- ADR-008：语伴外发必须目标语、扎根记录，并对结构化 PII 做确定性 scrubbing。
- `docs/spec/005-ai-provider-prompt-and-privacy.md`：用户显式触发的 Provider 请求仍需经过请求边界和脱敏路径。
- `docs/spec/007-data-storage-migration-export-and-attachments.md`：主数据写入保持事务边界，派生候选仍按本地 repository 管理。
- `docs/spec/009-testing-and-verification.md`：本机运行 Core / AI / Data / UI 聚焦测试，跨模块由 CI 完成。
- `docs/review/README.md`：隐私和 Data repository 变化需专项 review。

## 实施方案

1. Core / UI 保持现有 `CompanionChatActions.send` 兼容初始化，增加可选 `sendWithCancellation` seam。Store 为每次 send 创建线程安全 token 和 generation。clear/delete/reconnect 先使 token 失效，晚到 outcome 只丢弃，不更新当前消息。
2. Data 在 `GRDBCompanionRepository` 增加 `appendTurn`，在同一 writer transaction 内分配连续 sequence 并插入两条消息。App send 使用该方法，并在 append 前后检查 token。
3. AI `CompanionExtractionEngine` 增加 `scrub` 注入函数，构造 outbound conversation 时对每条消息应用 scrub。App extraction 使用 `PIIScrubber.scrub`。
4. App extraction 为每次成功运行生成 UUID batch prefix，并不再静默把固定 id 冲突包装成成功。
5. 增加回归测试，覆盖 send→clear→late success、send→delete→late success、appendTurn 原子性、extraction PII scrubbing 和重复批次 id 唯一性。

## 严格方案自审核记录

审核日期：2026-12-30  
审核方式：只读对抗式审查代理 + 主会话复核  
审核轮次：第一轮和第二轮覆盖  
发现摘要：

- P0：clear/delete 与 late send 竞态会复活用户已清理消息。已加入 token、generation、append 前检查和单事务写入。
- P0：extraction 绕过 ADR-008 的 PII scrub。已加入 engine scrub seam 和 App wiring。
- P1：原子 turn 缺失。已加入 `appendTurn`。
- P1：固定 candidate id 造成重复提取或跨空间冲突。已加入 UUID batch prefix。
- P2：长历史全量加载、提取全量窗口和 UI 操作状态机仍待独立性能方案，不塞入本轮修复。

写回修改：将 P0 隐私和清理竞态设为本轮阻塞项，明确测试函数和剩余性能范围。

仍需用户确认的问题：无，用户授权已覆盖该修复。

是否允许进入实现：是。

## TDD / 测试落点

先失败测试：

- `Packages/LangoTraceData/Tests/LangoTraceDataTests/GRDBCompanionRepositoryTests.swift`
  - `appendTurnPersistsBothMessagesInOneTransaction`
- `Packages/LangoTraceAI/Tests/LangoTraceAITests/Companion/CompanionExtractionEngineTests.swift`
  - `extractionScrubsStructuredPIIBeforeTransport`
  - `parseUsesDistinctBatchPrefixes`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/Companion/CompanionChatStoreTests.swift`
  - `lateSendResultIsIgnoredAfterClear`
  - `lateSendResultIsIgnoredAfterDelete`

聚焦命令：

```bash
swift test --package-path Packages/LangoTraceAI --filter CompanionExtractionEngineTests
swift test --package-path Packages/LangoTraceData --filter GRDBCompanionRepositoryTests
swift test --package-path Packages/LangoTraceUI --filter CompanionChatStoreTests
```

完整验证交给 GitHub Actions `Build & Test`。

## 文档影响检查

需要更新：

- `docs/architecture/002-system-map.md` 语伴操作一致性与 extraction scrub 事实。
- `docs/spec/005-ai-provider-prompt-and-privacy.md` extraction 复用 scrub seam 的实现事实。
- `docs/review/INDEX.md`。
- 新增 `docs/review/rounds/2026-12-30-companion-operation-consistency/README.md`。
- `docs/development/003-ci-run-history.md`。

不需要改变 ADR-008 的核心决策，只需记录代码已补齐现有边界。

## 完成标准

- late send 在 clear/delete 后不再写入或更新 Store。
- extraction transport 测试确认手机号和身份证只以 placeholder 外发。
- appendTurn 以单事务完成，失败不会保留单独 user message。
- candidate id 在不同批次唯一。
- 聚焦测试、CI、文档检查和 review round 均通过，plan 归档到 done。

## 剩余风险

- Provider transport 自身仍由 URLSession 流处理，底层请求是否立即取消取决于 transport 实现。token 保证结果不会继续写入本地。
- 现有旧调用者使用兼容的非 cancellable send seam 时，只能依靠 Store generation 丢弃 UI 结果，生产 App 使用 cancellable seam。
- 语伴长历史内存峰值和提取窗口上限仍需后续独立方案。

## 实施记录

- 2026-12-30：完成 `CompanionChatStore` generation + cancellation token、兼容的 cancellable action seam、clear/delete/reload/reconnect 失效保护和 extraction/send 互斥门。
- 2026-12-30：完成 `GRDBCompanionRepository.appendTurn` 单事务写入、App send token 检查、extraction UUID candidate 前缀和失败传播。
- 2026-12-30：完成 `CompanionExtractionEngine(scrub:)` 与 App `PIIScrubber.scrub` 接线，新增 extraction transport PII 回归。
- 2026-12-30：聚焦验证通过。
  - `swift test --package-path Packages/LangoTraceAI --filter CompanionExtractionEngineTests`，9 tests passed。
  - `swift test --package-path Packages/LangoTraceData --filter GRDBCompanionRepositoryTests`，14 tests passed。
  - `swift test --package-path Packages/LangoTraceUI --filter CompanionChatStoreTests`，9 tests passed。
- 2026-12-30：跨模块构建、三端构建、AppTests、SwiftLint、SwiftFormat 和 docs 检查已纳入远程 CI 收口。
- 2026-12-30：远程 CI `52711267743` 暴露 extraction scrub 回归测试使用异步 actor capture 的时序竞态，生产实现已编译，Core / Data 已通过。`e184dd9` 将 capture 改为同步 `NSLock` box，本机聚焦 9 tests 通过，已重新触发 `52713609914`。
- 2026-12-30：远程 CI `52724635813` 在代码快照 `dd55758` 上完整通过。Package tests、XcodeGen、三端构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace 全部通过。

当前状态：Verified，已归档到 `docs/plans/done/`。
