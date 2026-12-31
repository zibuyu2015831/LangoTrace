# 架构与性能综合优化阶段收口与手动检查方案

状态：Superseded - historical handoff
自审核状态：Reviewed
类型：refactor
创建日期：2026-12-30
最后更新日期：2027-01-01

## 用户确认记录

这份方案记录的是 2026-12-30 至 2026-12-31 的架构与性能阶段交接。该阶段已完成，后续实现已重新按独立任务方案和 PR 推进。本文件保留历史审查证据，不再作为当前开发授权或恢复指针。

## 当前代码快照

- 当前主干：`main`
- 当前主干代码快照：`3d9a564`
- 文档收口基线：`77eeadd`
- PR：[#7](https://github.com/zibuyu2015831/LangoTrace/pull/7)，已合并到 `main`
- 合并提交：`6eeb8df`
- 最终 PR 验证：Build & Test run `52781000246` success
- 当前磁盘余量：约 22 GiB。没有清理其他 worktree 或共享 DerivedData。

## 提交与 PR 状态

- `dd55758`：搜索 freshness、语伴操作一致性和提取隐私边界。
- `ddc8230`、`d65133f`、`d15137a`：阅读缓存串行写入、慢速回填合并、band stale guard 和格式收口。
- `8c157db`：Memory review 与 Learner Profile 写入失败状态、retry、busy barrier 和 context generation。
- `7ff51ad`：语伴凭证解析、历史读取 honest failure、mutation gate 初版和 AppTests。
- `dc04ab5`：拆分语伴发送编排，修复 SwiftLint complexity / parameter count 门禁。
- `77eeadd`：架构地图、review round、health ledger、CI history 和本交接方案收口。
- PR #7 已创建并合并。交接方案本身已包含在该 PR 中，`main` 当前已包含本阶段代码和文档收口内容。远程 feature 分支已在合并后删除。
- PR #9（语伴 destructive mutation 失败传播）已于 2026-12-31 合并。
- 当前后续切片以独立方案推进。`fix/local-search-error-state` 已创建 PR #10，属于新的本地搜索错误状态修复，不是本交接阶段的未合并残留。
- 后续功能将按可独立验收的功能点拆分 PR，并允许使用堆叠 PR。具体规则见 [CI 与分支协作 Runbook §3.2](../../development/002-ci-and-branch-workflow.md)。

## 已完成优化

### 数据库与读取性能

- 阅读文档列表使用窄列投影、批量标签 / 合集预取和匹配排序索引，降低全文物化与 2N+1 查询。
- 阅读回收站、阅读库和 learning content projection 增加 cursor / 分页边界，避免一次加载无界列表。
- 阅读缓存写入采用串行链，慢速 cache load 合并 fresh memory state，避免旧结果覆盖新结果。
- 阅读 band 异步结果增加 generation、文档、空间、目标语言和等级校验，阻止陈旧结果回写。
- 本地搜索完成 source-revision freshness gate、数据库侧分组上限、准备失败状态和 Retry。
- 数据库基础设施补齐 WAL、忙等待、检查点和 schema version 单一事实源，导出版本不再写死旧 migration 版本。

### 异步状态与交互一致性

- App bootstrap 使用 detached database open、preopened pool reuse、loading / failed / retry 状态，避免启动主线程同步打开数据库。
- learning content projection 的重复 reload 和 selection 查询已收敛。
- Memory review 与 Learner Profile 写入改为 `async throws` 语义，失败保留当前状态并支持 retry，增加 busy barrier 和 context generation。
- 阅读导入、长文档解析和列表操作增加取消安全与 stale-result 防护。

### 语伴安全与一致性

- send / extraction 增加 generation、cancellation token、原子 `appendTurn` 和提取批次 UUID，clear / delete 后晚到 UI 结果不再复活。
- extraction 和会话回复统一使用 outbound PII scrub，持久化原文保持不变。
- 带 credential ID 的 endpoint 必须成功解析 Keychain secret 才能创建 transport。无 credential ID 的合法匿名 endpoint 仍保留 `available(nil)` 路径。
- messages、recentMessages、messageCount、rolling summary、persona、entry body 和 candidate read-back 失败不再伪装为空历史或默认 persona。
- `CompanionMutationGate` 串行化同一 App action assembly 内的 clear、delete、候选、摘要和最终 turn 写入，门内再次检查取消状态。
- send 编排拆分为 state load、provider binding、summary fold 和 reply persistence，远程 SwiftLint 门禁已通过。

### 验证与文档

- Data、AI、UI、Core、Speech、Sync、LearnerModel package tests 已由远程 CI 运行。
- iPhone、iPad、macOS build、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace 均在 run `52763587469` 通过。
- 本机语伴 AppTests 10/10 通过，pinned SwiftFormat changed paths 0/2 drift，`scripts/check-docs.sh` 通过。
- 已更新 architecture system map、review index、health ledger、CI run history，并归档语伴凭证 / 历史专项 plan 与 review round。

## 对抗式审查后剩余项目

### P1，建议优先处理

1. `CompanionChatActions` 的 delete、clear、persona toggle、deposit 和部分 enrichment 仍是 Void 或 best-effort seam。底层写入失败无法向 UI 提供可重试状态。
2. 语伴页面仍可能全量加载长历史，extraction 仍使用完整窗口。需要历史分页、provider context budget、摘要边界和可取消网络请求方案。
3. 本地搜索 action 仍把底层 search error 转成空结果，UI 不能区分“无命中”和“数据库失败”。需要失败态、重试和查询准备状态协调。
4. Companion 的 memory / style / topic enrichment 读取失败仍可能降级为无注入，需要决定哪些派生上下文必须阻断请求，哪些可以作为明确的可选派生数据。

### P2，建议随后处理

1. memory statistics dashboard 读取失败仍会显示空统计。
2. 搜索底层查询取消、重复 query 缓存、FTS space index 和 search metadata 单一事实源仍未完成。
3. 真实设备 Keychain accessibility、三端人工交互、长列表和 Instruments 性能基线尚未运行。
4. 练习评分、听写、回译完成态、照片 / 音频附件、完整时间线、FTS 导出、同步引擎和 StoreKit 仍属于产品路线中的独立阶段。

## 手动检查建议

- 启动恢复、首次启动、语言空间切换、阅读库分页、回收站分页和搜索失败重试。
- 语伴 clear / delete 与正在等待 Provider 的 send 或 extraction 并发操作。
- 语伴带 credential ID 但 Keychain 缺失、无 credential ID、provider 未配置三种状态。
- Memory review、Learner Profile 写入失败后的 retry、快速重复点击和空间等级切换。
- iPhone、iPad、macOS 的窗口尺寸、键盘、侧栏、VoiceOver、空状态和错误状态。

## 历史收口说明

本阶段的手动检查建议已转为历史记录。后续任务必须创建独立 `docs/plans/active/` 方案，完成 TDD、自审核、专项审查和分批 CI。当前文件保持在 active 目录是为了保留交接上下文，状态字段明确表示它不再是当前执行计划。
