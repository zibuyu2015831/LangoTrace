# 语伴历史消息分页加载

状态：Verified
自审核状态：Reviewed
类型：feature
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

用户已授权持续推进项目开发、直接优化架构并以堆叠 PR 分批交付。本切片属于既有语伴性能缺口的独立实现。

## 需求与现状

语伴首次加载通过 `GRDBCompanionRepository.messages(threadID:)` 物化完整会话历史。会话变长后，数据库读取、消息 presentation 映射和 SwiftUI diff 都随历史长度增长，首屏只需要最新消息即可满足继续对话。

## 目标和范围

- 首次加载只读取最近一页消息。
- 用户显式点击后按 sequence 游标加载更早消息，保持消息顺序和完整历史可达。
- 失败保留当前已显示消息并提供重试。
- 三端复用同一个 Store 和动作 seam。
- 不改变 Provider 上下文读取，发送路径仍按摘要策略读取历史。

不在本切片实现精确像素级滚动位置锚定、虚拟化之外的 UI 重构、网络分页或数据库 schema 迁移。

## 证据与决策依据

- `docs/plans/active/2026-12-30-refactor-architecture-performance-review-handoff.md` 将语伴完整历史加载列为 P1。
- `docs/architecture/002-system-map.md` 已记录发送路径使用 recent window，但 `loadThread` 仍保留完整历史语义。
- `GRDBCompanionRepository` 已有 `recentMessages(threadID:limit:)`，适合扩展为 sequence 游标读取。

## 方案自审核

- TDD 落点：先在 `CompanionHistoryTests` 增加首屏保留最新一页、加载更早消息成功合并、失败保留当前消息并可重试三个行为测试。
- 最小实现：扩展 `CompanionLoadedThread` 的分页元数据和 `CompanionChatActions` 的可选 older-page seam。生产 App 通过 Data repository 的 `messagePage` 查询实现。
- 并发安全：Store 使用 load generation 丢弃空间切换或重复加载后的旧页。older page 失败不清空当前 transcript。
- 验证命令：`swift test --package-path Packages/LangoTraceUI --filter CompanionHistoryTests`，`swift test --package-path Packages/LangoTraceData --filter GRDBCompanionRepositoryTests`，再由 PR CI 运行受影响包和三端构建。
- 文档影响：更新 system map 和本地回归手册，完成后将本方案移到 `docs/plans/done/`。
- 剩余风险：真实长会话的滚动位置保持和 VoiceOver 连续阅读仍需设备人工验收。

## 实施记录

- 基线为 44a8fc996f6a28a07f910da22f0775cdf6f9bfc8。按 ADR-008 和 spec/004、006、010 复查，保留本地优先与现有请求边界，无迁移、无新权限，不变更 ADR。
- 先写 Store 测试，确认缺少分页契约。复查初稿时发现先计数再读取有快照偏差，改用 Core 的 CompanionMessagePage 和 Data 的单条 SQL。新查询测试在接口缺失时失败。修复 AppEnvironment+Companion.swift 参数顺序，增加 AppEnvironmentBootstrapTests 实际装配测试交 CI。
- 对抗检查先复现跨会话、游标不前进和缺失翻译，再在 CompanionChatStore 核对会话与序号，覆盖连续点击和清空后迟到的消息。CompanionChatView 使用原生底部锚点，新增控件覆盖八语。
- GRDBCompanionRepositoryTests 16 项通过。内存库一万条合成短消息、Debug 构建、七轮中位数，完整查询 79.038 ms，首屏查询 0.588 ms。此结果只反映查询及映射。UI 的 Companion 与 ThreePlatformPresentationCopyTests 合计 65 项通过。三端位置保持、辅助功能及真实设备耗时仍需实测。
