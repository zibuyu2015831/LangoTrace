# 语伴 destructive mutation 失败传播与重试方案

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2026-12-31
最后更新日期：2027-01-01

## 用户确认记录

用户要求在 PR #8 合并后按功能点创建下一个独立 PR，并允许使用堆叠 PR。本方案选择当前交接方案 P1 剩余项中的语伴 destructive mutation 失败传播，范围限于 delete-from-message 和 clear-thread 两条用户可见写入路径，直接进入实现。

## 需求或 bug 描述

`CompanionChatActions.deleteFrom` 和 `clear` 目前是 `async -> Void`。App 编排通过 `try?` 吞掉数据库打开和 repository 写入错误，Store 无法区分操作成功与失败，随后无条件 reload。用户可能看到旧状态被刷新、删除操作看似完成，且没有可重试入口。

## 复现方式

1. 让 companion database writer 打开失败，或让 `deleteMessageAndSubsequent` / `clearThread` 抛出错误。
2. 在聊天页面执行删除消息或清空会话。
3. 观察当前实现无错误状态，Store 仍进入 reload 路径，用户无法重试失败操作。

## 预期行为

- destructive mutation 成功后才 reload，并清除旧的 mutation failure。
- database / repository 失败必须向 Store 返回可测试的 honest failure。
- 失败时保留当前 transcript、thread identity 和 pending mutation，不伪装成成功。
- 页面展示统一的错误状态并提供 Retry，重复点击不会并发提交同一 mutation。
- 取消或新生命周期操作不会让旧 mutation 结果覆盖最新状态。

## 现状与根因

- `CompanionChatActions` 的 delete / clear seam 不抛错。
- `makeCompanionChatActions` 对 database factory、repository 写入使用 `try?`，无法保留失败边界。
- `CompanionChatStore.deleteFrom` / `clear` 在 action 返回后无条件调用 `load()`，没有 pending mutation、failure 或 busy barrier。
- 现有 send / extraction 已有 honest failure 模型，但 destructive mutation 没有复用同等语义。

置信度：99%

置信度依据：当前代码直接显示 `try?` 和无返回值 closure，现有交接方案已将该问题列为 P1，且 MemoryReview / LearnerProfile 已有 throwing action + pending mutation + retry 先例。

备选原因：部分删除操作可能是幂等的，因此不能把“没有剩余消息”误报成数据库失败。Repository 成功返回即视为 mutation 成功，只有 database / repository 抛错才进入 failure。

## 目标、范围和非目标

### 目标

1. 为 delete-from-message 和 clear-thread 建立 `async throws` action seam。
2. 在 App 编排保留数据库或 repository 错误，不把失败降级为 Void 成功。
3. Store 增加 pending mutation、busy barrier、failure 状态和 retry。
4. View 显示失败文案与 Retry，失败时保留当前 transcript。
5. 用 UI package 单元测试锁定失败、重试、重复点击和成功 reload 行为。

### 非目标

- 本 PR 不处理 persona toggle、learner-profile toggle、deposit 或 enrichment action。
- 不处理长历史分页、provider context budget 或 streaming cancellation。
- 不改变 companion schema、隐私 scrub、Provider 请求格式或 mutation gate 的串行边界。
- 不把所有底层数据库错误文本直接展示给用户。

## 证据与决策依据

- `docs/plans/active/2026-12-30-refactor-architecture-performance-review-handoff.md` 的 P1 剩余项目 1。
- `docs/plans/done/2026-12-30-bug-companion-credential-and-history-errors.md` 的剩余风险明确记录 destructive action 仍为 Void seam。
- `docs/spec/004-swiftui-architecture.md` 要求异步写入 honest failure、状态保留和可重试路径。
- `docs/spec/005-ai-provider-prompt-and-privacy.md` 与 ADR-008 要求用户可见状态不能伪装为成功，且失败不得扩大敏感数据外发。
- `docs/plans/README.md` 与 `docs/plans/plan-review-protocol.md` 要求 TDD、方案自审核和文档影响检查。

## 涉及代码和文档

### 代码

- `Packages/LangoTraceCore/Sources/LangoTraceCore/CompanionMutationFailure.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/CompanionChatActions.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/CompanionChatStore.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/CompanionChatPresentation.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/CompanionChatView.swift`
- `LangoTraceApp/AppEnvironment+Companion.swift`

### 测试

- `Packages/LangoTraceUI/Tests/LangoTraceUITests/Companion/CompanionChatStoreTests.swift`
- 追加 destructive mutation failure、retry、busy barrier 和成功 reload 用例。

### 文档

- 本方案。
- 完成后更新 `docs/review/INDEX.md`、`docs/review/health-ledger.md`、`docs/architecture/002-system-map.md` 和对应 review round。

## 实施方案

1. 先新增失败测试，覆盖 delete / clear 失败保留 transcript、retry 成功后 reload、重复点击被 busy barrier 忽略和成功路径清除 failure。
2. 在 Core 增加不暴露底层错误细节的 `CompanionMutationFailure`，至少包含 `.unavailable` 和 `.other`，并提供 UI 文案映射。
3. 将 `deleteFrom`、`clear` action 改成 `async throws -> Void`，App 层只在 database / repository 写入失败时抛出 `CompanionMutationFailure.other` 或 `.unavailable`。
4. Store 增加 `mutationFailure`、`isMutating` 和 pending mutation。成功才清空 pending 并 reload，失败保留当前视图状态并支持 retry。
5. View 在 transcript 中展示统一失败状态和 Retry，不泄露 SQLite / Keychain / 文件系统错误文本。
6. 运行聚焦 UI package 测试、SwiftFormat / SwiftLint 自查和 docs 检查。完整 Build & Test 交给 PR CI。
7. 对抗式复核重点检查 stale reload、clear/delete 与 send 的 mutation gate 顺序、失败后重复点击、disabled actions 兼容性和三端共享 UI 文案。

## 严格方案自审核记录

审核日期：2026-12-31
审核方式：主会话自审核，基于当前代码、交接方案、MemoryReview/LearnerProfile throwing mutation 先例和 PR #8 合并后主干状态。
审核轮次：第一轮 + 第二轮
未使用隔离审查的原因：本切片范围已由用户明确指定为下一个 feature-point PR，当前代码路径和测试落点较窄，主会话已完成双轮审查并保留独立 PR CI 作为第二道验证。

发现摘要：

- P0：无。
- P1：原 Void seam 吞掉写入失败，必须在本切片修复。已纳入 throwing actions 和 pending retry。
- P2：底层错误分类目前较粗。采用稳定的 `.unavailable` / `.other` UI-safe 分类，原始错误不外泄，细分诊断留给后续诊断事件任务。
- P3：可将 persona / deposit 等其他 Void seam 放入后续独立 PR，避免本 PR 扩大范围。

写回修改：

- 明确本 PR 只覆盖 delete / clear 两条 destructive mutation。
- 增加先失败测试、retry、busy barrier、成功 reload 和 stale 状态检查。
- 明确不改变 schema、Provider、隐私 scrub 和 mutation gate。
- 明确本 PR 的完整构建交给 CI，日常本机只运行轻量 package 验证。

仍需用户确认的问题：无。用户已授权在 PR #8 合并后按功能点继续创建独立 PR。
是否允许进入实现：是。

## TDD / 测试落点

先失败测试：

- `CompanionChatStoreTests.deleteFailurePreservesTranscriptAndOffersRetry`
- `CompanionChatStoreTests.clearFailurePreservesTranscriptAndOffersRetry`
- `CompanionChatStoreTests.retryMutationSucceedsAndReloads`
- `CompanionChatStoreTests.repeatedMutationWhileBusyIsIgnored`

聚焦验证：

```bash
swift test --package-path Packages/LangoTraceUI
```

本机附加检查：

```bash
scripts/check-docs.sh
git diff --check
```

完整验证：由 PR 的 GitHub Actions `Build & Test` 执行。该 PR 包含 Swift 和测试变更，因此会进入完整 macOS 验证。

## 文档影响检查

- 更新 architecture system map 的 companion mutation failure boundary。
- 新增 review round，记录本切片的 finding、测试和 CI 证据。
- 更新 review index 和 health ledger。
- 完成方案后移入 `docs/plans/done/`，并在实施记录中写入 commit、PR 和验证结果。
- 不更新 ADR 或产品主参考，本切片不改变产品决策或隐私边界。

## 完成标准

- delete / clear action 失败时抛出稳定的 UI-safe failure。
- Store 失败时保留 transcript、pending mutation 和 thread context，展示 Retry。
- Retry 成功后只 reload 一次，清理 failure 和 pending mutation。
- busy barrier 阻止重复 mutation，不影响 send cancellation gate。
- 聚焦测试、文档检查、PR CI 和对抗式审查全部通过。

## 最终验证

- 实现提交：`3d9a564`。
- GitHub PR：#9，Build & Test、Docs & Sanity 和 Determine validation scope 均通过。
- 聚焦测试：`CompanionChatStoreTests` 覆盖失败、重试、busy barrier 和成功 reload。
- 后续独立错误传播切片已分别交付 PR #14、#15、#17 和 #27，本方案范围不再扩张。

## 剩余风险

- persona toggle、learner-profile toggle、deposit 和 enrichment 仍待独立 feature-point PR。
- failure category 仍是粗粒度，后续诊断事件可补充非敏感失败 bucket。
- 真实设备上 destructive action 的 VoiceOver / confirmation dialog 仍需手动检查。

## 实施记录

- 2026-12-31：从 `origin/main` 切出 `feature/companion-operation-failure-propagation`，作为 PR #8 后的下一个功能切片。
- 2026-12-31：先加入四个 destructive mutation 测试，旧 Void seam 按预期无法编译，完成 TDD 红灯证据。
- 2026-12-31：实现 `CompanionMutationFailure`、throwing delete / clear seam、pending mutation、busy barrier、retry 和本地错误文案。聚焦 `CompanionChatStoreTests` 13 tests / 0 failures，完整 `swift test --package-path Packages/LangoTraceUI` 678 tests / 0 failures。
