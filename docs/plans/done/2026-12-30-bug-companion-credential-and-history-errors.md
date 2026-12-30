# 任务方案：语伴凭证与历史读取错误传播

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

用户已授权当前分支进行架构与性能综合优化、重构、分批提交、远程推送和对抗式验证。本方案处理上一轮对抗式审查发现的语伴安全与数据一致性风险，直接进入实现。

## 需求或 bug 描述

语伴 App 编排在 Keychain 凭证解析失败时使用 `try?`，得到 `nil` secret 后仍创建 transport。历史、消息计数、滚动摘要和候选回读失败也被转换成空数组或默认值，可能导致请求缺少会话上下文，或把读取故障显示成正常空会话。

## 复现方式

1. 配置带 credential ID 的语伴 endpoint，删除或阻断对应 Keychain secret。
2. 触发 send 或 extraction，观察旧实现仍构造 `CompanionStreamingTransport`。
3. 让 `messages`、`recentMessages`、`messageCount`、`loadRollingSummary` 或候选回读抛错。
4. 观察旧实现继续使用空历史、默认 summary 或空候选列表。

## 预期行为

- 凭证解析失败立即返回 provider failure，不创建 outbound transport，也不发出 HTTP 请求。
- 语伴历史、计数、摘要和候选读取失败返回 honest failure，不降级为空上下文。
- loadThread 读取消息或 persona 失败时不展示缺失历史的“正常空会话”。
- persona read-modify-write 在读取失败时不使用默认 persona 覆盖用户已有配置。

## 现状与根因

- `AppEnvironment+Companion.swift` 的 credential resolution、history reads 和 candidate read-back 使用 `try?` / `?? []`。
- `CompanionStreamingTransport` 接受 optional secret，导致 credential failure 和无 credential endpoint 共用 `nil` 值。
- `CompanionChatActions.loadThread` 的 optional 返回无法区分真实空线程和读取失败，因此失败必须在 App 编排前阻止错误状态产生。

置信度：99%

置信度依据：运行期对抗式审查直接定位了所有相关 `try?`，`resolveLearningMaterialSecret` 明确会抛出 Keychain 错误，而 transport 的 `plaintextSecret` 是可选值。

备选原因：部分 provider 允许无 credential endpoint，因此不能简单要求 secret 非空。正确边界是区分“无 credential ID 的合法 nil”和“credential ID 存在但解析失败”。

## 目标与范围

1. 增加可测试的 companion secret resolution result，失败时在 transport 创建前返回 provider failure。
2. 让 send / extract / loadThread 的关键历史和候选读取失败直接返回 honest failure。
3. 保留无 credential ID endpoint 的合法路径。
4. 增加 AppTests 覆盖凭证失败分类和无 credential ID 的成功 nil 结果。

## 非目标

- 本轮不重写 `CompanionChatActions` 的全部错误协议，也不引入全局错误日志系统。
- 不处理长历史分页、Provider transport 立即取消或 Companion UI 视觉状态。
- 不改变 provider 请求格式和隐私 scrub 规则。

## 来源与约束映射

- `2026-12-30` 运行期对抗式审查 findings：Companion Keychain error swallowed、Companion database history read errors swallowed。
- `docs/spec/005-ai-provider-prompt-and-privacy.md`：Provider 凭证必须安全解析，失败不能继续发出敏感请求。
- `docs/spec/004-swiftui-architecture.md`：异步路径需要 honest failure，不能以默认空状态覆盖真实错误。
- `docs/decisions/005-local-first-and-user-owned-providers.md`：敏感凭证与用户内容边界必须明确。

## 涉及文件

- `LangoTraceApp/AppEnvironment+Companion.swift`
- `LangoTraceAppTests/AppEnvironmentBootstrapTests.swift`
- `docs/architecture/002-system-map.md`
- `docs/review/INDEX.md`
- `docs/review/health-ledger.md`
- `docs/development/003-ci-run-history.md`

## 实施方案

1. 先在 AppTests 中添加 secret resolution 的失败和合法 nil 用例，确认旧实现缺少 seam。
2. 引入内部 `CompanionSecretResolution` result，捕获 credential resolution error 为 `.unavailable`。
3. send / extract 在创建 transport 前 guard resolution success。
4. 将关键 history / summary / candidate read-back 改为 `do/catch`，失败返回现有 honest failure 分类。
5. loadThread 使用一个读取事务式 do/catch，不再用空消息或默认 persona 代替读取失败。
6. 对抗式复核发现 UI generation 不能覆盖数据库最终写入前的竞态窗口，因此在同一 App action assembly 内增加 `CompanionMutationGate`，串行化 clear、delete、候选写入、摘要写入和最终 turn 写入，并在门内复查取消状态。

## 严格方案自审核记录

审核日期：2026-12-30
审核方式：上一轮运行期对抗式审查复核 + App 编排与 transport 边界检查。

- 将范围限制在凭证安全边界和会话上下文完整性，不扩大到 Companion UI API 重设计。
- 保留无 credential ID 的合法 provider 路径，避免把 optional secret 错误地改成强制凭证。
- TDD 落点先覆盖 resolution result，再改 production path。
- 对历史失败使用现有 `.other` / `.providerUnavailable` 分类，不把底层数据库错误或 secret 内容暴露给用户。
- 远程 Build & Test 仍是 App target 的最终验证门，本机只运行轻量 package / AppTests 可用检查。
- 实现期间复核了上一轮语伴 operation consistency 结论。UI cancellation token 只能阻止晚到 UI 提交，不能单独保证 clear/delete 与 `appendTurn` 的数据库顺序，因此补充 per-environment mutation gate，保持网络请求不占用门，避免破坏响应性。

是否允许进入实现：是，用户已在当前会话授权该范围。

## TDD / 测试落点

先失败测试：

- `LangoTraceAppTests/AppEnvironmentBootstrapTests.swift`
  - `testCompanionCredentialResolutionFailureDoesNotProduceSecret`
  - `testCompanionWithoutCredentialResolvesAsValidNilSecret`

聚焦验证：

```bash
xcodebuild test -project LangoTrace.xcodeproj -scheme LangoTrace-macOS \
  -destination 'platform=macOS,arch=arm64' \
  -only-testing:LangoTraceAppTests/AppEnvironmentBootstrapTests
```

完整验证交给 GitHub Actions `Build & Test`。

## 文档影响检查

需要更新：

- `docs/architecture/002-system-map.md` 的 Companion transport / context failure boundary。
- `docs/review/INDEX.md`、`docs/review/health-ledger.md`。
- 新增 `docs/review/rounds/2026-12-30-companion-credential-history-errors/README.md`。
- `docs/development/003-ci-run-history.md`。

## 完成标准

- credential ID 存在但 secret 解析失败时，不创建 transport，不产生 outbound request。
- 无 credential ID endpoint 仍可得到合法 nil secret。
- send / extract / loadThread 关键数据库读取失败均返回 honest failure，不伪装为空历史。
- clear/delete 与晚到 send / extraction 的最终数据库写入在同一 action assembly gate 中串行化，门内取消检查阻止已失效操作写入。
- 聚焦 AppTests、远程 Build & Test、文档检查和对抗式审查记录完成。

## 剩余风险

- Companion 的删除、clear、persona 写入和 deposit action 仍使用 Void seam，后续可继续升级为 throwing actions。
- gate 只覆盖同一 `makeCompanionChatActions` 实例内的写入。绕过 App actions 直接操作 repository 的调用方不在本轮保护范围内。
- 长历史的分页和 provider context 上限仍需独立性能方案。
- 真实设备 Keychain accessibility 行为仍需人工验证。

## 实施记录

- 2026-12-30：先写入 secret resolution 失败与合法 nil secret 的 AppTests，旧实现按预期无法编译，随后加入 `CompanionSecretResolution` 并阻止凭证失败时创建 transport。
- 2026-12-30：`loadThread`、send、extract 的关键 history / summary / candidate 读取改为 honest failure，移除空历史和默认 persona 降级。
- 2026-12-30：对抗式复核发现 clear/delete 与最终写入仍有数据库竞态窗口，新增 `CompanionMutationGate` 并覆盖 clear、delete、候选、摘要和 turn 写入。新增 gate 顺序回归测试。
- 2026-12-30：本机 `AppEnvironmentBootstrapTests` 聚焦运行通过，10 tests / 0 failures；pinned SwiftFormat 对两处改动 0/2 漂移。
