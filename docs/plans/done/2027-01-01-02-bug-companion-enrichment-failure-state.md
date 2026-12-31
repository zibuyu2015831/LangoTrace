# 语伴派生上下文读取失败状态修复

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

用户已授权持续推进开发、拆分独立 PR、采用 TDD，并要求 Build & Test 执行期间并发推进其他开发。本方案修复语伴本地派生上下文读取失败被伪装为空内容的问题，不改变产品或隐私决策，按既有授权直接实施。

## 需求与现状

语伴发送前读取 Memory facts、写作风格 / band 和记录主题候选时，`AppEnvironment+Companion.swift` 使用 `try?` 并将错误降级为空数组或 nil。数据库或派生查询失败时，Provider 仍会收到缺失上下文的请求，用户无法知道本地上下文读取失败。

## 复现方式

让语伴发送路径中任一已获用户同意的派生上下文查询返回数据库错误，然后发送一条消息。

实际行为是继续发送，失败读取被当作“没有可注入内容”。预期行为是停止本次发送并返回 honest `.other` 失败，保留用户输入，避免静默改变请求语义。

## 根因与证据

- `companionMemoryContext` 对 `memoryFacts` 使用 `(try? ...) ?? []`。
- `companionStyleDescriptor` 对 `styleImprint` 和 `band` 使用 `try?` 后返回 nil。
- `companionBroughtInRecords` 对 `recentTopicCandidates` 使用 `(try? ...) ?? []`。
- `companionSend` 当前直接消费 non-throwing `CompanionReplyEnrichment`。

置信度：高。上述代码路径位于当前主干，且 `CompanionReplyFailure.other` 已是现有的本地持久化 / 读取失败类别。备选原因是某些空结果本来就是合法数据，修复只将错误转为失败，空数组的成功读取仍保持为空。

## 目标与范围

- 让已启用的派生上下文读取保留 throwing 语义。
- `companionSend` 在 enrichment 失败时返回 `.failed(.other)`，不启动 Provider 请求，不写入消息。
- 保持 consent 关闭时不读取对应数据。
- 增加 source-boundary 测试，锁定错误不能被 `try?` 降级。

## 非目标

- 不改变用户显式同意、PII scrub、Provider 配置或消息持久化协议。
- 不改变数据库 schema、LearnerModel provider contract 或 UI 文案。
- 不处理发送状态中其他已有的 best-effort 路径，例如摘要折叠失败的可选优化。

## 严格方案自审核记录

审核日期：2027-01-01
审核方式：主会话自审核，结合 architecture / test audit 结果
审核轮次：双轮
发现摘要：

- P0：无。
- P1：如果只修改 helper 而不在 send 编排处捕获错误，可能造成 async 任务异常未映射。已明确在 `companionSend` 中捕获并返回 `.other`。
- P1：consent 关闭时不应因未读取数据库而失败。已保留条件短路。
- P2：App-level repository 失败 seam 难以在本机构造，使用现有 AppTests 的 source-boundary 模式覆盖关键契约，CI 负责完整编译和 AppTests。
- P3：未来可将派生上下文按可选 / 必需分类。本轮将已明确同意且会改变 outbound request 的上下文视为必需。

写回修改：补充了错误映射、consent 边界、TDD 落点和剩余风险。
是否允许进入实现：是，用户已在会话目标中授权持续实施。

## TDD / 测试落点

先在 `LangoTraceAppTests/PracticeRecordingConfigurationTests.swift` 增加 source-boundary 测试，断言 enrichment helper 使用 throwing contract，send 编排有 `.failed(.other)` 保护，且三处 helper 不再使用 `try?`。测试先在当前主干失败，再实施代码。

## 涉及文件

- `LangoTraceApp/AppEnvironment+Companion.swift`
- `LangoTraceAppTests/PracticeRecordingConfigurationTests.swift`

## 验证命令

- `xcodebuild test -project LangoTrace.xcodeproj -scheme LangoTrace-macOS -destination 'platform=macOS,arch=arm64' -only-testing:LangoTraceAppTests/PracticeRecordingConfigurationTests/testCompanionEnrichmentReadFailuresStayVisibleToSendPath -parallel-testing-enabled NO -jobs 2`
- `scripts/check-docs.sh`
- `git diff --check`
- 完整 Build & Test 交给 GitHub Actions，不在本机运行全量验证脚本。

## 实施记录

- `4271fe4` 让已启用的 Memory、style / band 和 topic enrichment 读取保留 throwing 语义，发送编排将读取失败映射为 `.failed(.other)`。
- 聚焦 macOS AppTest `testCompanionEnrichmentReadFailuresStayVisibleToSendPath` 通过。
- PR #31 已合并，合并提交 `0570096580252eccd50ae148d76b574702c62f54`，Build & Test、Docs & Sanity 均通过。

## 文档影响检查

本次只修正既有语伴错误传播，不改变 ADR、spec、隐私边界或数据模型。完成后运行 `scripts/check-docs.sh`，无需新增 ADR。

## 完成标准

- source-boundary 测试先红后绿。
- enrichment 查询失败时发送返回 `.other`，不发起 Provider 请求。
- consent 关闭时仍跳过对应查询。
- 聚焦 AppTests、文档检查和差异检查通过，CI Build & Test 通过后再合并。

## 剩余风险

本机不运行完整三端构建。source-boundary 测试验证契约，真实数据库故障注入仍依赖后续 App integration test 基础设施。
