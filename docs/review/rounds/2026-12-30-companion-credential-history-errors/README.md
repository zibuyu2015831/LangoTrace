# 语伴凭证、历史读取与最终写入竞态专项审查

- 审查类型：专项审查
- 启动时间：2026-12-30
- 完成时间：2026-12-30
- 状态：Verified
- 代码快照：`dc04ab5`
- 触发原因：对抗式审查发现语伴 Keychain 解析失败仍可能以匿名请求继续发送，关键历史读取失败可能伪装为空上下文。复核上一轮 operation consistency 后，确认 UI generation 不能单独覆盖最终数据库写入前的竞态窗口。

## 当前事实源

- `docs/plans/active/2026-12-30-bug-companion-credential-and-history-errors.md`
- `docs/architecture/002-system-map.md`
- `LangoTraceApp/AppEnvironment+Companion.swift`
- `LangoTraceAppTests/AppEnvironmentBootstrapTests.swift`

## 审查发现与处理

| ID | 级别 | 发现 | 处理 |
| --- | --- | --- | --- |
| COMPANION-CREDENTIAL-01 | P1 | 带 credential ID 的 endpoint 使用 `try?` 解析 secret，失败后仍能把 `nil` secret 交给 transport | 增加 `CompanionSecretResolution`，区分合法无 credential ID 的 `.available(nil)` 与 Keychain 失败的 `.unavailable`。send / extract 在 transport 创建前阻止失败路径 |
| COMPANION-HISTORY-01 | P1 | messages、recentMessages、messageCount、rolling summary、persona、entry body 和 candidate read-back 失败时被降级为空或默认值 | 关键读取统一改为 `do/catch`，返回 `.other`、`.providerUnavailable` 或 load unavailable，不发送缺少上下文的请求 |
| COMPANION-RACE-01 | P0 | clear/delete 失效 UI operation 后，已经完成 Provider 请求的旧任务仍可能在最终 `appendTurn` 前抢先写入数据库 | 增加 per-environment `CompanionMutationGate`，网络请求不占用门。clear、delete、候选、摘要和最终 turn 写入串行化，并在门内再次检查 cancellation |
| COMPANION-LOAD-01 | P1 | `loadThread` 消息或 persona 读取失败时仍可返回空消息和默认 persona，页面会展示正常空会话 | loadThread 使用单一 `do/catch`，任一关键读取失败都返回 nil，由 Store 显示 unavailable |

## TDD 与验证记录

- 先在 `AppEnvironmentBootstrapTests` 添加凭证失败和合法 nil secret 用例，旧实现无法编译，确认测试先于生产 seam。
- 新增 `testCompanionMutationGateSerializesClearAndLateAppend`，验证最终 append 与 clear 的串行顺序。
- 本机聚焦命令：

  ```bash
  xcodebuild -project LangoTrace.xcodeproj -scheme LangoTrace-macOS \
    -destination 'platform=macOS,arch=arm64' \
    -only-testing:LangoTraceAppTests/AppEnvironmentBootstrapTests test \
    CODE_SIGNING_ALLOWED=NO
  ```

  10 tests passed，0 failures。
- pinned SwiftFormat 0.64.8：changed paths 0/2 drift。
- `git diff --check`：通过。
- 远程 `Build & Test`：首个代码快照 `7ff51ad` 的 run `52750227782` 在 SwiftLint 复杂度门禁失败。拆分发送编排后的 `dc04ab5` 的两次 run `52754542813`、`52757314819` 因 runner 容量排队取消，最终 run `52763587469` success。所有 Package tests、XcodeGen、iPhone / iPad / macOS 构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace 全部通过。

## 剩余风险

1. `CompanionChatActions` 的 delete、clear、persona toggle 和 deposit 仍是 Void / best-effort seam，底层写入错误不会向 UI 提供可重试状态，属于后续错误协议批次。
2. gate 只覆盖同一 `makeCompanionChatActions` 实例内的操作。绕过 App actions 直接操作 repository 的调用方不在本轮保护范围内。
3. 语伴页面仍会全量加载历史，提取仍使用完整窗口。长会话分页、上下文预算和 provider 取消需要独立性能方案。
4. 本机未运行真实设备 Keychain accessibility、Instruments 或三端人工交互回归。
