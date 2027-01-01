# 文档健康趋势记录

状态：Accepted
创建日期：2026-05-25
最后更新日期：2027-01-01

本文档是 `docs/review/` 下的轻量趋势记录，吸收 VMark `house-cleaning/ledger.md` 的 append-only 思路。它不替代 review round、active plan、ADR、spec 或 architecture 文档。

## 1. 记录规则

- 只记录可机械采集、方向明确、能指导行动的少量指标。
- 不记录 raw LOC、总提交数、文档总数等难以直接指导行动的 vanity metrics。
- 每条记录必须包含日期、commit、trigger、metrics、verdict 和 notes。
- 同一问题连续三次出现且没有改善时，必须转为 active plan、review round 或显式接受风险。
- 转为 active plan 或 review round 时，应分配稳定 trigger id 或引用后续 finding id，并记录 trigger -> work item / review round 的对照。
- 每条发现都必须有 verdict，例如已修、转为 active plan、明确接受、延后原因或由某个 review round 承接。
- 语义问题仍进入 `docs/plans/active/` 或 `docs/review/rounds/`；本 ledger 只保存趋势和处置结论。
- 本 ledger 不是第二套 issue tracker；只保存趋势、触发条件和处置结果，不维护完整任务状态。

## 2. Ledger

| 日期 | Commit | Trigger | Metrics | Verdict | Notes |
| --- | --- | --- | --- | --- | --- |
| 2027-01-01 | `d0ae53b` | 记忆卡片跨层流程 | 同时间戳 53 张翻页后重复 0 张，过期提交计入复习 0 次。回归手册中显式指定包路径的 41 个过滤项均可匹配所在包的测试声明 | Verified | [阶段审查](rounds/2027-01-01-memory-workflow-milestone/README.md)保留对照样本与真机验证边界。 |
| 2027-01-01 | `d0f4c9e` | 阅读位置、导入、选区与并行操作 | 已拆分的测试套件误引 1 处，修正后抽查 42 个过滤项均有对应源码。阅读提示 8 键 × 8 语言都有值 | Verified | [专项审查](rounds/2027-01-01-reading-resume-and-context/README.md)核对主干合并证据、性能边界和三端验收。 |
| 2027-01-01 | `a6b1ed0` | 练习、文件交换、搜索与工具预检 | 记忆索引故障注入触发 3 项断言，恢复后通过。单改 Data 测试触发 0 次应用构建 | Verified | [专项审查](rounds/2027-01-01-practice-transfer-search/README.md)记录性能分布、设备验收与测试跳过项。 |
| 2027-01-01 | `668d058` | 练习、AI 与验证范围 | 8 组基准进度相等，旧材料等 8 次错误判定归零，仅改 Data 测试触发 0 次应用构建 | Verified | [专项审查](rounds/2027-01-01-practice-and-validation/README.md)记录运行条件、适用范围和设备验证缺口。 |
| 2026-12-30 | `8c157db` | Memory review / Learner Profile 写入失败状态对抗式修复 | 聚焦测试：15；UI package：673 tests / 103 suites；run `52743658611` success，含三端构建、AppTests、SwiftLint、SwiftFormat、docs 和 whitespace | Verified | `async throws` actions、pending mutation、busy barrier、failure/retry 和 profile context generation 已实现。Companion credential / history 仍是后续 P1。 |
| 2026-12-30 | `dc04ab5` | Companion credential / history error propagation 与最终写入竞态对抗式修复 | AppTests：10；远程 run `52763587469` success，含三端构建、AppTests、SwiftLint、SwiftFormat、docs 和 whitespace；中间 3 次 runner 容量取消 | Verified | `CompanionSecretResolution`、关键历史 honest failure、per-environment `CompanionMutationGate` 和 send 编排拆分已落地。Companion Void 写操作、长历史分页、搜索失败态与真实设备验证仍延后。 |
| 2026-12-30 | `d15137a` | 阅读解释缓存与 band 异步状态对抗式复查 | 本机聚焦测试：14；UI package：667 tests / 103 suites；run `52731074531` 代码步骤通过至 SwiftLint，SwiftFormat 暴露两处新规则；直接重跑曾因 runner 容量取消，后续 run `52743658611` 在 `8c157db` 上完整通过 | Verified | cache persistence chain、cache load merge、band stale guard 已提交，并由后续完整 CI 复验。Companion credential / history error handling 仍是后续 P1。 |
| 2026-12-30 | `dd55758` | 架构性能对抗式复查：搜索 freshness 与语伴操作 / 隐私边界 | 本机聚焦测试：Data search 14、UI search 9、AI companion 9、Data companion 14、UI companion 9；远程 run `52724635813`：success；docs / whitespace：通过 | 两轮专项审查 Verified，active plans 已归档 | 搜索 v36 source revision gate、语伴 generation token / atomic turn / extraction scrub 已提交。长历史、提取分页和底层 transport 立即取消仍列为后续风险。 |
| 2026-06-15 | `7f5e7cb` | 全量代码审查修复系列（15 个 Draft plan + chore 方案）Mac 验证门关闭 | active plans（非 idea）: 15；chore 方案状态：Done → 移入 done/；Mac 验证清单：Closed；SwiftLint error 级超限：0；SwiftFormat 漂移：0；CI 状态：全绿 | 验证门已关闭，15 个 Draft plan 可按顺序实施；idea 孵化区 3 份构想（01/02/03）后续按推荐顺序转 active plan | 代码快照 `7f5e7cb`；验证期追加 5 类修复（AVAudioSession API、continuation 竞态、@MainActor 隔离、SwiftLint 体量超限、swiftformat 漂移）；详情见 `docs/testing/2026-06-11-mac-verification-checklist.md §6` |
| 2026-05-25 | `36f45a074cb6b2f2abb33e0110853b9714060d0b` | 参考 VMark dev-docs 优化 docs 体系 baseline | active plans: 1；active plans older than 7 days: 0；Deferred / Superseded / Invalidated review rows: 0；placeholder scan hits: 0；tracked `.DS_Store`: 0 | 已建立 baseline | 本记录只作为趋势起点；本次实施由 `docs/plans/done/2026-05-25-docs-vmark-docs-system-optimization.md` 完成收口。 |
