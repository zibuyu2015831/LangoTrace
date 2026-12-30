# 任务方案：语伴发送历史窗口化

状态：Verified
自审核状态：Reviewed
类型：refactor
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

用户已授权当前分支进行架构和性能优化、分批提交、远程推送和对抗式测试。本方案只收敛语伴发送路径的本地读取范围，不改变会话展示、消息持久化、Provider 请求内容边界或滚动摘要语义。

## 需求与现状

数据审计发现 `companionSend` 每次发送都调用 `GRDBCompanionRepository.messages(threadID:)`，先把整段历史的 Row 和 `CompanionMessage` 全量物化到内存。`CompanionConversationEngine` 最终只发送最近 20 条消息，长对话在没有触发滚动摘要时仍承受不必要的读取和内存峰值。

## 目标

1. 新增消息计数和有序最近窗口读取 seam。
2. 发送路径在不需要滚动摘要时只读取最近 20 条消息。
3. 只有滚动摘要需要折叠历史时才读取完整历史，保持摘要水位和回复上下文语义。
4. 保持 `loadThread`、extract 和删除 / 清空路径的现有完整历史行为。

## 非目标

- 不改变 UI 会话历史展示，不做分页。
- 不改变 Provider 的最近 20 条外发窗口和 PII scrub。
- 不改变滚动摘要阈值、水位模型或消息 schema。

## 来源 finding 与 work item

- `2026-12-30` companion data audit → `P1-COMPANION-HISTORY-MATERIALIZE` → send path uses recent message window unless summary folding requires full history.

## 约束映射与验证路径

- `docs/spec/004-swiftui-architecture.md` 要求 App 通过 action seam 编排，Data repository 保持查询边界。
- `docs/spec/007-data-storage-migration-export-and-attachments.md` 要求本地数据按 thread / language space 隔离，查询不改变持久化语义。
- `docs/spec/009-testing-and-verification.md` 要求 Data / App 行为先有 Package 测试，跨端完整验证交由 CI。

## 涉及代码和文档

- `Packages/LangoTraceData/Sources/LangoTraceData/GRDBCompanionRepository.swift`
- `Packages/LangoTraceData/Tests/LangoTraceDataTests/GRDBCompanionRepositoryTests.swift`
- `LangoTraceApp/AppEnvironment+Companion.swift`
- `docs/architecture/002-system-map.md`
- `docs/review/rounds/2026-12-30-companion-send-history-window/README.md`

## 实施方案

1. 先增加 Data 测试，验证 `recentMessages(limit:)` 返回按 sequence 升序的末尾窗口，`messageCount` 不受窗口限制。
2. Repository 增加窄列 `COUNT(*)` 和倒序 limit cursor / 数组反转读取。
3. `companionSend` 先读取 count 和 rolling summary。没有待折叠摘要时只读取 20 条最近消息，触发摘要时保留完整历史读取以生成折叠输入。
4. 运行 Data/UI 聚焦和全量测试、SwiftFormat、SwiftLint、docs 检查和远程完整 CI。

## 严格方案自审核记录

审核日期：2026-12-30
审核方式：companion data audit 只读 finding + App send path 代码核验
审核轮次：双轮

第一轮问题与修订：

- P1：直接截断完整 history 会破坏滚动摘要折叠。修订为先用 count + watermark 判定，只有需要摘要时才读取完整历史。
- P1：最近窗口若使用倒序 SQL 会改变 engine 的上下文顺序。修订为 SQL 取末尾窗口后在 repository 内反转为 sequence 升序。
- P2：改变公共 `messages` 语义会影响 loadThread / extract。修订为新增方法，保留现有全量 API。

第二轮落地检查：

- seed entry 判定只需要 `history.isEmpty`，窗口化后仍由 message count 对应的最近数组表达空 / 非空。
- 回复外发仍由 engine 的 20 条窗口和 scrub 负责，Data 层只减少内存读取。
- 无 migration、网络、权限、Keychain 或敏感日志变化。

是否允许进入实现：是。用户综合优化授权覆盖本方案。

## TDD / 测试落点

- Data：`GRDBCompanionRepositoryTests` 新增 message count / recent window 测试。
- TDD red：先引用缺少的 `messageCount` / `recentMessages` seam，旧实现编译失败。

聚焦验证：

```bash
swift test --package-path Packages/LangoTraceData --disable-sandbox --filter GRDBCompanionRepositoryTests
```

完整验证：

```bash
swift test --package-path Packages/LangoTraceData --disable-sandbox
swift test --package-path Packages/LangoTraceUI --disable-sandbox
swiftformat --lint . --exclude .build,build,DerivedData,LangoTrace.xcodeproj --cache ignore
swiftlint --no-cache
scripts/check-docs.sh
git diff --check
```

## 文档影响检查

更新 system map 的语伴发送读取事实，并创建专项 review round。产品、ADR、Provider 隐私和数据 schema 文档不需要改变。

## 完成标准

- 无摘要折叠需求的发送回合只读取最近 20 条消息。
- 需要摘要时仍完整读取折叠输入，回复内容和摘要水位行为保持不变。
- Data/UI 测试、远程 CI、格式化、lint 和文档检查通过，方案移入 `docs/plans/done/`。

## 剩余风险

- 语伴会话展示和 extraction 仍需要完整历史，极长会话的 UI 分页需要独立方案。
- 生产 utterances 和 candidate review API 仍返回完整数组，后续可单独评估 cursor / limit seam。


## 实施记录

- 新增 `GRDBCompanionRepository.messageCount` 和 `recentMessages(limit:)`，最近窗口通过倒序 SQL 取尾部后恢复 sequence 升序。
- `companionSend` 先用 count / rolling summary 水位判断是否需要折叠。普通回合只读取最近 20 条，摘要回合继续读取完整历史以保持折叠语义。
- TDD red 先因新 seam 缺失而编译失败，green 后通过。
- 本地验证：Data companion 聚焦 13 tests / 1 suite，Data 全量 310 tests / 34 suites，SwiftFormat 0 个变更文件需要格式化，SwiftLint 仅既有 warning。
- 远程 CI：`52658516098` 在 `6bca17a` 完整通过。

## 实施后复核

- `loadThread` 和 extraction 仍使用全量 `messages`，保持会话展示和提取行为。
- Provider 外发最近 20 条和 PII scrub 仍由 AI engine 控制，Data 层只减少普通回合的本地读取。
- 本轮未引入 migration、网络、权限、Keychain 或敏感日志变化。
