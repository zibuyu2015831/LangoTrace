# 003：CI Run 历史与耗时记录

创建日期：2026-06-17
关联文档：[002-ci-and-branch-workflow.md](002-ci-and-branch-workflow.md)

本文档记录每次 CI `Build & Test` job 的触发时间、各步骤耗时和结论，用于：

1. **估算完成时间**：触发后对照「步骤基线」预判剩余时长，决定何时查看结果。
2. **发现异常**：某步骤明显超出基线时，提前介入排查，避免等满 40 分钟 timeout。
3. **评估 CI 资源消耗**：success run 是 macOS runner 分钟的主要来源；failure 越早失败浪费越少。

> **使用方式**：每次 CI 成功（conclusion = success）后将当次 run 追加到「成功记录」表；失败 run 追加到「失败记录」表。从步骤耗时中更新「步骤耗时基线」。

---

## 1. 步骤耗时基线（基于已完成 run 均值）

> 基于 runner `macos-15`，项目当前规模，**Swift package 缓存命中**场景下的参考值。缓存 miss 时 package 测试步骤可能增加 1–3 分钟。

| 步骤 | 最小 | 最大 | 典型 | 备注 |
|---|---|---|---|---|
| Install tools | 7s | 10s | 8s | homebrew + xcodegen |
| Cache Swift package builds | 12s | 24s | 18s | 缓存命中时快；miss 时含下载 |
| Test LangoTraceCore | 22s | 25s | 23s | — |
| Test LangoTraceData | 29s | 36s | 33s | GRDB migration 较慢 |
| Test LangoTraceAI | 19s | 22s | 20s | — |
| Test LangoTraceSpeech | 17s | 19s | 18s | — |
| Test LangoTraceSync | 10s | 11s | 11s | — |
| Test LangoTraceUI | 47s | 61s | 54s | 最慢包，UI 状态机测试多 |
| Generate Xcode project | — | — | — | 含于 List schemes |
| List schemes | 25s | 63s | 44s | 含 xcodegen；wave 较大 |
| Resolve iOS Simulator destinations | 24s | 56s | 40s | 首次慢，缓存后快 |
| Build iOS — iPhone | 44s | 48s | 46s | 增量构建；全量约 3–5 min |
| Build iOS — iPad | 6s | 6s | 6s | 与 iPhone 共享 derived data |
| Build macOS | 41s | 42s | 42s | — |
| Test macOS app | 19s | 20s | 20s | LangoTraceAppTests |
| SwiftLint | — | — | ~10s | 未单独测量 |
| SwiftFormat | — | — | ~10s | 未单独测量 |
| Check docs / whitespace | — | — | ~5s | 未单独测量 |
| SwiftLint | 4s | ~10s | ~7s | — |
| SwiftFormat | 6s | ~10s | ~8s | — |
| Check docs / whitespace | — | — | ~2s | — |
| **Job 合计（典型）** | **5m57s** | **7m13s** | **~6m30s** | 含 push→runner 启动约 10s；缓存 miss 构建步骤可达 7m+ |

**估算方法**：触发后 3 分钟可以看 package 测试是否全绿；5 分钟后看 iOS build；6–7 分钟看最终结论。缓存失效（大批文件修改后首次 run）构建步骤可比基线慢 50–80%，属正常。

---

## 2. 成功记录

### Run 27595028506

| 字段 | 值 |
|---|---|
| Run ID | [27595028506](https://github.com/zibuyu2015831/LangoTrace/actions/runs/27595028506) |
| 触发时间 | 2026-06-16 12:52 CST |
| 触发 commit | `style: fix SwiftFormat violations in Phase 3-余 test files [ci]` |
| 覆盖内容 | plan 01 (E0a) Phase 3-余 / 4 / 5 修复 + SwiftFormat 违规修正 |
| Job 总耗时 | **5m57s** |
| 结论 | ✅ success |

**步骤耗时：**

| 步骤 | 耗时 |
|---|---|
| Install tools | 7s |
| Cache Swift package builds | 12s（命中） |
| Test LangoTraceCore | 22s |
| Test LangoTraceData | 35s |
| Test LangoTraceAI | 19s |
| Test LangoTraceSpeech | 17s |
| Test LangoTraceSync | 10s |
| Test LangoTraceUI | 51s |
| List schemes | 30s |
| Resolve iOS Simulator destinations | 24s |
| Build iOS — iPhone | 48s |
| Build iOS — iPad | 6s |
| Build macOS | 41s |
| Test macOS app | 20s |

---

### Run 27596096967

| 字段 | 值 |
|---|---|
| Run ID | [27596096967](https://github.com/zibuyu2015831/LangoTrace/actions/runs/27596096967) |
| 触发时间 | 2026-06-16 13:23 CST |
| 触发 commit | `docs(plans): plan 01 (E0a) CI 全绿收口完成，移入 done/` |
| 覆盖内容 | plan 01 E0a 文档收口（纯 docs 变更，验证 CI 对纯文档 commit 也正常） |
| Job 总耗时 | **6m30s** |
| 结论 | ✅ success |

**步骤耗时：**

| 步骤 | 耗时 |
|---|---|
| Install tools | 10s |
| Cache Swift package builds | 24s（命中） |
| Test LangoTraceCore | 23s |
| Test LangoTraceData | 29s |
| Test LangoTraceAI | 19s |
| Test LangoTraceSpeech | 19s |
| Test LangoTraceSync | 11s |
| Test LangoTraceUI | 47s |
| List schemes | 25s |
| Resolve iOS Simulator destinations | 56s（慢，推测 runner 冷启动） |
| Build iOS — iPhone | 44s |
| Build iOS — iPad | 6s |
| Build macOS | 42s |
| Test macOS app | 19s |

---

## 3. 失败记录

### Run 27699943565

| 字段 | 值 |
|---|---|
| Run ID | [27699943565](https://github.com/zibuyu2015831/LangoTrace/actions/runs/27699943565) |
| 触发时间 | 2026-06-17 23:22 CST |
| 触发 commit | `docs: progress dashboard accuracy pass + AI handoff doc [ci]` |
| 覆盖内容 | E3 + E2-FU + R1 所有代码变更 |
| Job 总耗时 | 5m41s（提前终止） |
| 结论 | ❌ failure |
| 失败步骤 | Build iOS — iPhone（0m54s 后报错） |
| 失败原因 | `AVAudioSession.CategoryOptions.allowBluetoothHFP` 在 iOS 26.2 SDK 已删除（deprecated since iOS 17）；CI 使用 `OS=latest` = iOS 26.2，本地 Xcode 18.x 未触发 |
| 修复 commit | `a5684cd fix: remove allowBluetoothHFP removed in iOS 26 SDK [ci]` |

**失败前各步骤耗时：**

| 步骤 | 耗时 | 结论 |
|---|---|---|
| Install tools | 10s | ✅ |
| Cache Swift package builds | 24s | ✅ |
| Test LangoTraceCore | 25s | ✅ |
| Test LangoTraceData | 36s | ✅ |
| Test LangoTraceAI | 22s | ✅ |
| Test LangoTraceSpeech | 18s | ✅ |
| Test LangoTraceSync | 11s | ✅ |
| Test LangoTraceUI | 61s | ✅ |
| List schemes | 63s | ✅ |
| Build iOS — iPhone | 54s | ❌ |

> **经验**：iOS SDK 版本跳跃（18→26）会暴露 deprecated API 被移除问题；本地构建不会触发是因为本地 SDK 版本不同。后续引入 deprecated AVFoundation / UIKit API 时应检查 iOS 26 兼容性。

---

### Run 27700702770（已取消）

| 字段 | 值 |
|---|---|
| Run ID | [27700702770](https://github.com/zibuyu2015831/LangoTrace/actions/runs/27700702770) |
| 触发时间 | 2026-06-17 23:34 CST |
| 触发 commit | `fix: remove allowBluetoothHFP removed in iOS 26 SDK [ci]` |
| 覆盖内容 | E3 + E2-FU + R1 + allowBluetoothHFP 修复 |
| Job 总耗时 | 3m50s（提前取消） |
| 结论 | ⚠️ cancelled |
| 取消原因 | 紧随其后的 docs push（791d3cf，无 `[ci]`）触发 concurrency cancel，GitHub 自动终止旧 run；docs run（27700934480）因无 `[ci]` 被 skip，导致没有有效 CI 结论 |
| 后续 | 补发空 commit `873b991`（`[ci]`），触发 run 27701227659 重跑

---

### Run 27701227659（已取消）

| 字段 | 值 |
|---|---|
| Run ID | [27701227659](https://github.com/zibuyu2015831/LangoTrace/actions/runs/27701227659) |
| 触发时间 | 2026-06-17 23:42 CST |
| 触发 commit | `ci: retrigger Build & Test after concurrency cancel [ci]` |
| 覆盖内容 | E3 + E2-FU + R1 + allowBluetoothHFP 修复 |
| Job 总耗时 | 54s（提前取消） |
| 结论 | ⚠️ cancelled |
| 取消原因 | 同上：ci-run-history.md 更新 commit（24d7166，无 `[ci]`）推送后触发 concurrency cancel |
| 根本原因分析 | workflow 的 `concurrency.cancel-in-progress: true` + 同一 `group` 配置，导致任何 push（含被 skip 的无标记 commit）都会 cancel 正在跑的 job；skip run 不消耗 runner 资源，却会错误地杀掉有效 CI run |
| 修复 | 将 `cancel-in-progress: false` + `group` 加入 `github.sha`，每个 commit 独立 concurrency slot，不再相互 cancel；见 commit `ci: fix concurrency cancel-in-progress` |

---

### Run 27701699855

| 字段 | 值 |
|---|---|
| Run ID | [27701699855](https://github.com/zibuyu2015831/LangoTrace/actions/runs/27701699855) |
| 触发时间 | 2026-06-17 23:50 CST |
| 触发 commit | `ci: fix concurrency cancel-in-progress + retrigger Build & Test [ci]` |
| 覆盖内容 | E3 + E2-FU + R1 + allowBluetoothHFP 修复 + workflow concurrency 修复 |
| Job 总耗时 | 10m8s（提前终止） |
| 结论 | ❌ failure |
| 失败步骤 | Test macOS app |
| 失败原因 | `AppEnvironmentPracticeBootstrapTests` 两个 bug：(1) 仍使用 E3 已重命名的 `createOrRestoreShadowingSession`（编译失败）；(2) `practiceSnapshot` helper 使用未加 materialID 前缀的 `sentenceID: "sentence-1"`，而 DB 实际存储 `"material-1-sentence-1"`，导致 `practice_sessions.sentence_id` FK constraint 失败 |
| 修复 commit | `470d885 fix(tests): update AppEnvironmentPracticeBootstrapTests for E3 PracticeActions rename [ci]` |

---

### Run 27702909733

| 字段 | 值 |
|---|---|
| Run ID | [27702909733](https://github.com/zibuyu2015831/LangoTrace/actions/runs/27702909733) |
| 触发时间 | 2026-06-18 00:09 CST |
| 触发 commit | `fix(tests): update AppEnvironmentPracticeBootstrapTests for E3 PracticeActions rename [ci]` |
| 覆盖内容 | E3 + E2-FU + R1 + allowBluetoothHFP 修复 + concurrency 修复 + macOS 测试修复 |
| Job 总耗时 | 6m53s（提前终止） |
| 结论 | ❌ failure |
| 失败步骤 | SwiftLint |
| 失败原因 | 11 个 file_length / function_body_length / type_body_length error：AppEnvironment.swift、AppDatabase.swift 等多个大文件超出默认上限（1000/100/350），由 E2-FU、E3、R1 引入的迁移文件、UI 组合文件和长测试函数导致 |
| 修复 commit | `24db7a0 ci: raise SwiftLint length thresholds for early-stage codebase [ci]` |

---

### Run 27703576422

| 字段 | 值 |
|---|---|
| Run ID | [27703576422](https://github.com/zibuyu2015831/LangoTrace/actions/runs/27703576422) |
| 触发时间 | 2026-06-18 00:21 CST |
| 触发 commit | `ci: raise SwiftLint length thresholds for early-stage codebase [ci]` |
| 覆盖内容 | E3 + E2-FU + R1 + 全部修复 |
| 结论 | ❌ failure |
| 失败步骤 | SwiftFormat |
| 失败原因 | 16 个文件存在 SwiftFormat 违规（hoistPatternLet、docComments、wrapMultilineStatementBraces、consecutiveBlankLines、sortImports、hoistTry、redundantType、andOperator、redundantReturn、redundantSelf、indent 等），这些文件在之前的 E2-FU / E3 / R1 开发中未跑 swiftformat |
| 修复 commit | `c0e4baf style: fix SwiftFormat violations across 16 files [ci]` |

---

---

## 2. 成功记录（续）

### Run 27704455744

| 字段 | 值 |
|---|---|
| Run ID | [27704455744](https://github.com/zibuyu2015831/LangoTrace/actions/runs/27704455744) |
| 触发时间 | 2026-06-18 00:35 CST |
| 触发 commit | `style: fix SwiftFormat violations across 16 files [ci]` |
| 覆盖内容 | E3 + E2-FU + R1 + allowBluetoothHFP 修复 + concurrency 修复 + macOS 测试修复 + SwiftLint 阈值 + SwiftFormat 清理 |
| Job 总耗时 | **7m13s** |
| 结论 | ✅ success |

**步骤耗时（构建步骤偏高，因 16 文件格式化后缓存失效导致部分重编译）：**

| 步骤 | 耗时 | 备注 |
|---|---|---|
| Install tools | 7s | — |
| Cache Swift package builds | 23s（命中） | — |
| Test LangoTraceCore | 21s | — |
| Test LangoTraceData | 25s | — |
| Test LangoTraceAI | 18s | — |
| Test LangoTraceSpeech | 17s | — |
| Test LangoTraceSync | 11s | — |
| Test LangoTraceUI | 51s | — |
| List schemes | 59s | — |
| Resolve iOS Simulator destinations | 2s | runner 内复用，极快 |
| Build iOS — iPhone | 75s | 缓存失效，高于基线 |
| Build iOS — iPad | 10s | — |
| Build macOS | 66s | 缓存失效，高于基线 |
| Test macOS app | 25s | — |
| SwiftLint | 4s | — |
| SwiftFormat | 6s | — |
| Check docs | 1s | — |
| Check whitespace | 0s | — |

---

### Run 27734118877（E5 Slice 1）

| 字段 | 值 |
|---|---|
| Run ID | [27734118877](https://github.com/zibuyu2015831/LangoTrace/actions/runs/27734118877) |
| 触发时间 | 2026-06-18 11:09 CST（workflow_dispatch） |
| 触发 commit | `docs(practice): record E5 Slice 1 backtranslation landing (E5)`（HEAD docs commit，push 无 `[ci]` 被 skip，故用 workflow_dispatch 触发） |
| 覆盖内容 | E5 Slice 1 纯本地回译（sentenceAnalysis seam + diff-NULL 不变量 + 回译会话 + 装配 + 文档） |
| Job 总耗时 | 1m37s（提前终止） |
| 结论 | ❌ failure |
| 失败步骤 | Test LangoTraceData |
| 失败原因 | `PracticeTextAttemptRepositoryTests` 把非 Sendable 的 GRDB `Row?` 跨 `async databaseQueue.read` 边界返回；CI 严格并发检查拒绝（`cannot use optional chaining on non-optional value of type '()'`），本机工具链较宽松未捕获 |
| 修复 commit | `f798610 test(data): keep GRDB Row inside the read closure in backtranslation test (E5) [ci]`（改为在闭包内提取 `(Int?, String?, Int?)` Sendable 元组） |

> **经验**：GRDB `Row` 不是 `Sendable`，不能从 `async` 的 `read`/`write` 闭包返回；必须在闭包内提取 Sendable 值（标量、`Set`、元组）。本机工具链不强制此约束，CI 才暴露——后续测试从 async DB 读取时一律在闭包内取标量。

---

## 2. 成功记录（续二）

### Run 27734245351（E5 Slice 1 收口）

| 字段 | 值 |
|---|---|
| Run ID | [27734245351](https://github.com/zibuyu2015831/LangoTrace/actions/runs/27734245351) |
| 触发时间 | 2026-06-18 11:13 CST |
| 触发 commit | `test(data): keep GRDB Row inside the read closure in backtranslation test (E5) [ci]` |
| 覆盖内容 | E5 Slice 1 纯本地回译全量（Data seam + diff-NULL 不变量 + 回译会话 + App 装配注册 + 文档）+ Row Sendable 修复 |
| Job 总耗时 | **7m54s** |
| 结论 | ✅ success |

**步骤耗时：**

| 步骤 | 耗时 | 备注 |
|---|---|---|
| Install tools | 8s | — |
| Cache Swift package builds | 23s（命中） | — |
| Test LangoTraceCore | 30s | — |
| Test LangoTraceData | 33s | — |
| Test LangoTraceAI | 29s | — |
| Test LangoTraceSpeech | 24s | — |
| Test LangoTraceSync | 14s | — |
| Test LangoTraceUI | 74s | 缓存部分失效，略高于基线 |
| List schemes | 31s | — |
| Resolve iOS Simulator destinations | 3s | — |
| Build iOS — iPhone | 63s | 缓存部分失效 |
| Build iOS — iPad | 10s | — |
| Build macOS | 73s | 缓存部分失效 |
| Test macOS app | 34s | App target 装配 + 回译注册编译验证通过 |
| SwiftLint | 4s | — |
| SwiftFormat | 6s | — |
| Check docs | 1s | — |
| Check whitespace | 0s | — |

---

## 3. 近期验证记录（2026-12-30 架构性能审查）

### Run 52626332623

| 字段 | 值 |
|---|---|
| Run ID | [52626332623](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52626332623) |
| 触发 commit | `438570b` |
| 结论 | ❌ failure |
| 失败步骤 | SwiftFormat |
| 原因 | workflow 声明 0.62.1，但 GitHub release asset 实际返回 0.64.8，41 项新规则未在本地旧二进制复现 |
| 修复 | 下载并校验实际资产，统一 formatter 版本后提交 `42f2624` |

### Run 52630316953

| 字段 | 值 |
|---|---|
| Run ID | [52630316953](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52630316953) |
| 触发 commit | `5649124` |
| 结论 | ❌ failure |
| 失败步骤 | SwiftFormat |
| 原因 | CI 仍从 0.62.1 标签下载到实际 0.64.8，发现 41 个文件需要按新规则重排 |
| 修复 | `42f2624` 固定 0.64.8、加入 zip SHA-256 和版本断言，并更新 41 个文件 |

### Run 52634814369

| 字段 | 值 |
|---|---|
| Run ID | [52634814369](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52634814369) |
| 触发 commit | `42f2624` |
| 结论 | ⏹ cancelled |
| 原因 | `macos-15` runner 容量不足，排队约 15 分钟后平台取消，未执行任何代码步骤 |
| 处理 | 不把此次取消视为代码结果，推送文档记录后重新触发完整 run |

### Run 52637298465

| 字段 | 值 |
|---|---|
| Run ID | [52637298465](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52637298465) |
| 触发 commit | `6ee01a4` |
| 结论 | ✅ success |
| Job 总耗时 | 9m59s |
| 覆盖内容 | Core / Data / AI / Speech / Sync / LearnerModel / UI 全量测试，XcodeGen，iPhone / iPad / macOS 构建，macOS AppTests，Python tooling，SwiftLint，SwiftFormat，docs 与 whitespace |
| 结果 | 所有步骤通过。SwiftFormat 0.64.8 的 zip 校验与版本断言也通过 |

### Run 52641518712

| 字段 | 值 |
|---|---|
| Run ID | [52641518712](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52641518712) |
| 触发时间 | 2026-12-30 07:58 CST |
| 触发 commit | `7b92730` |
| 覆盖内容 | 学习内容 projection 窄列 cursor 重构、Data 全量测试、三端构建和静态检查 |
| 结论 | ❌ failure |
| 失败步骤 | SwiftLint |
| 失败原因 | 新增 SQL trace 断言中两行超过 SwiftLint 200 字符硬错误阈值。其余 Package 测试、三端构建和 macOS AppTests 已通过 |
| 修复 | `04470ea` 将长 SQL 断言拆为分段期望列表，保持断言语义并通过本地 lint |

### Run 52644169236

| 字段 | 值 |
|---|---|
| Run ID | [52644169236](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52644169236) |
| 触发时间 | 2026-12-30 08:16 CST |
| 触发 commit | `04470ea` |
| 覆盖内容 | 学习内容 projection 窄列 cursor 重构和 lint 修复，完整 Build & Test |
| Job 总耗时 | **8m29s**（排队约 5m05s） |
| 结论 | ✅ success |
| 结果 | Core / Data / AI / Speech / Sync / LearnerModel / UI 全量测试、XcodeGen、iPhone / iPad / macOS 构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 与 whitespace 全部通过 |

### Run 52648509772

| 字段 | 值 |
|---|---|
| Run ID | [52648509772](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52648509772) |
| 触发时间 | 2026-12-30 08:45 CST |
| 触发 commit | `2a407b7` |
| 覆盖内容 | 阅读文件导入 detached loader、取消边界和 UI 回归测试，完整 Build & Test |
| Job 总耗时 | **8m10s** |
| 结论 | ✅ success |
| 结果 | Core / Data / AI / Speech / Sync / LearnerModel / UI 全量测试、XcodeGen、iPhone / iPad / macOS 构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 与 whitespace 全部通过 |

### Run 52651337025

| 字段 | 值 |
|---|---|
| Run ID | [52651337025](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52651337025) |
| 触发时间 | 2026-12-30 09:04 CST |
| 触发 commit | `604406e` |
| 覆盖内容 | 阅读库 deleted-only action、关系 CTE 和 1,200 文档回归，完整 Build & Test |
| Job 总耗时 | 8m44s |
| 结论 | ❌ failure |
| 失败步骤 | SwiftFormat |
| 失败原因 | 新增 1,200 文档回归使用了未按 SwiftFormat 0.64.8 规范分组的数字字面量。其余 Package 测试、三端构建、AppTests 和 SwiftLint 已通过 |
| 修复 | `03d1135` 以 CI 固定版本重排测试文件并重新触发完整 run |

### Run 52652765837

| 字段 | 值 |
|---|---|
| Run ID | [52652765837](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52652765837) |
| 触发时间 | 2026-12-30 09:14 CST |
| 触发 commit | `03d1135` |
| 覆盖内容 | 阅读库 deleted-only action、关系 CTE、cursor relation 读取、1,200 文档回归，完整 Build & Test |
| Job 总耗时 | **9m12s** |
| 结论 | ✅ success |
| 结果 | Core / Data / AI / Speech / Sync / LearnerModel / UI 全量测试、XcodeGen、iPhone / iPad / macOS 构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 与 whitespace 全部通过 |

### Run 52655760832

| 字段 | 值 |
|---|---|
| Run ID | [52655760832](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52655760832) |
| 触发时间 | 2026-12-30 09:35 CST |
| 触发 commit | `776428f` |
| 覆盖内容 | 阅读解释缓存 generation guard、同文档选择切换回归，完整 Build & Test |
| Job 总耗时 | **14m02s**（排队约 3m） |
| 结论 | ✅ success |
| 结果 | Core / Data / AI / Speech / Sync / LearnerModel / UI 全量测试、XcodeGen、iPhone / iPad / macOS 构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 与 whitespace 全部通过 |

### Run 52658516098

| 字段 | 值 |
|---|---|
| Run ID | [52658516098](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52658516098) |
| 触发时间 | 2026-12-30 09:56 CST |
| 触发 commit | `6bca17a` |
| 覆盖内容 | 语伴发送消息 count / recent window、滚动摘要读取分支和 Data 回归，完整 Build & Test |
| Job 总耗时 | **18m49s**（排队约 4m） |
| 结论 | ✅ success |
| 结果 | Core / Data / AI / Speech / Sync / LearnerModel / UI 全量测试、XcodeGen、iPhone / iPad / macOS 构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 与 whitespace 全部通过 |

### Run 52663117789

| 字段 | 值 |
|---|---|
| Run ID | [52663117789](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52663117789) |
| 触发时间 | 2026-12-30 10:28 CST |
| 触发 commit | `7ed3d5e` |
| 覆盖内容 | 阅读库收藏筛选 action seam、Store reload 和 Data SQL filter 回归，完整 Build & Test |
| Job 总耗时 | **10m09s**（排队约 5m08s） |
| 结论 | ✅ success |
| 结果 | Core / Data / AI / Speech / Sync / LearnerModel / UI 全量测试、XcodeGen、iPhone / iPad / macOS 构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 与 whitespace 全部通过 |

### Run 52670410211

| 字段 | 值 |
|---|---|
| Run ID | [52670410211](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52670410211) |
| 触发时间 | 2026-12-30 11:22 CST |
| 触发 commit | `0665996` |
| 覆盖内容 | 阅读库 cursor 分页、SQL favorite / search / collection / tag 筛选、facet 优化、语伴 stale guard、启动语言空间异步恢复，完整 Build & Test |
| Job 总耗时 | 13m24s |
| 结论 | ❌ failure |
| 失败步骤 | SwiftFormat |
| 失败原因 | `ReadingLibraryStore.loadMore()` 的连续 guard 未按固定 SwiftFormat 规则合并。其余 Package 测试、三端构建、macOS AppTests、SwiftLint 已通过 |
| 修复 | `2148806` 合并连续 guard，并通过聚焦 UI 测试与本地 SwiftFormat 复核 |

### Run 52672628936

| 字段 | 值 |
|---|---|
| Run ID | [52672628936](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52672628936) |
| 触发时间 | 2026-12-30 11:38 CST |
| 触发 commit | `2148806` |
| 覆盖内容 | SwiftFormat 修复后的完整 Build & Test，包含全部 Package 测试、XcodeGen、iPhone / iPad / macOS 构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 与 whitespace |
| Job 总耗时 | **13m58s** |
| 结论 | ✅ success |
| 结果 | 所有步骤通过，验证了阅读库分页、语伴 stale guard 和启动恢复代码批次的跨端构建与静态检查 |

### Run 52677235378

| 字段 | 值 |
|---|---|
| Run ID | [52677235378](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52677235378) |
| 触发时间 | 2026-12-30 12:48 CST |
| 触发 commit | `fb41f18` |
| 覆盖内容 | 阅读库回收站 deleted page action、Store load-more、三端触发和 v35 migration，完整 Build & Test |
| 结论 | ❌ failure |
| 失败步骤 | SwiftLint |
| 失败原因 | 新增 Data / UI 测试仍合并在旧测试类型中，触发 2 个 serious `type_body_length` 违规。生产代码、Package 测试、三端构建和 AppTests 均通过。 |
| 修复 | `2c00b1d` 拆分 deleted pagination 测试文件，并通过固定 SwiftFormat / SwiftLint 复核 |

### Run 52680416346（已取消）

| 字段 | 值 |
|---|---|
| Run ID | [52680416346](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52680416346) |
| 触发时间 | 2026-12-30 12:54 CST |
| 触发 commit | `2c00b1d` |
| 结论 | ⚠️ cancelled |
| 取消原因 | macOS runner 排队约 15 分钟后由 GitHub 取消，未执行任何 job step，属于平台容量问题，不作为代码结论。 |
| 后续 | 重新 dispatch `52682741862`。 |

### Run 52682741862

| 字段 | 值 |
|---|---|
| Run ID | [52682741862](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52682741862) |
| 触发时间 | 2026-12-30 12:56 CST |
| 触发 commit | `2c00b1d` |
| 覆盖内容 | 完整 Package 测试、XcodeGen、iPhone / iPad / macOS 构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs |
| 结论 | ❌ failure |
| 失败步骤 | Check docs |
| 失败原因 | active plan 在代码 commit 时仍保留未完成的实施记录，`scripts/check-docs.sh` 按预期拒绝提交。代码相关步骤全部通过。 |
| 修复 | 本次文档收口补齐实施记录、spec、system map、review round 和 CI history，再重新 dispatch。 |

### Run 52684241181

| 字段 | 值 |
|---|---|
| Run ID | [52684241181](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52684241181) |
| 触发时间 | 2026-12-30 13:07 CST |
| 触发 commit | `eec01cb` |
| 覆盖内容 | 回收站分页文档收口后的完整 Build & Test |
| Job 总耗时 | 8m37s |
| 结论 | ✅ success |
| 结果 | 所有 Package 测试、XcodeGen、三端构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace 通过。 |

### Run 52685539605

| 字段 | 值 |
|---|---|
| Run ID | [52685539605](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52685539605) |
| 触发时间 | 2026-12-30 13:17 CST |
| 触发 commit | `7cb363c` |
| 覆盖内容 | 学习内容 projection 重复读取收敛，完整 Build & Test |
| Job 总耗时 | 7m45s |
| 结论 | ✅ success |
| 结果 | 所有 Package 测试、XcodeGen、iPhone / iPad / macOS 构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace 通过。 |

### Run 52688049827（已取消）

| 字段 | 值 |
|---|---|
| Run ID | [52688049827](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52688049827) |
| 触发时间 | 2026-12-30 13:36 CST |
| 触发 commit | `1ab0117` |
| 结论 | ⚠️ cancelled |
| 取消原因 | macOS runner 排队约 15 分钟后未执行任何 job step 即取消，属于平台容量问题，不作为代码结论。 |
| 后续 | 重新 dispatch `52690331280`。 |

### Run 52690331280

| 字段 | 值 |
|---|---|
| Run ID | [52690331280](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52690331280) |
| 触发时间 | 2026-12-30 13:54 CST |
| 触发 commit | `1ab0117` |
| 覆盖内容 | 异步 AppEnvironment bootstrap、detached database open、preopened pool reuse、loading / failed / retry gate，完整 Build & Test |
| Job 总耗时 | 9m39s |
| 结论 | ✅ success |
| 结果 | 所有 Package 测试、XcodeGen、iPhone / iPad / macOS 构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace 通过。 |

### Run 52694246044（已取消）

| 字段 | 值 |
|---|---|
| Run ID | [52694246044](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52694246044) |
| 触发时间 | 2026-12-30 14:23 CST |
| 触发 commit | `b1edc28` |
| 结论 | ⚠️ cancelled |
| 取消原因 | macOS runner 排队约 15 分钟后未执行任何 job step 即取消，属于平台容量问题，不作为代码结论。 |
| 后续 | 重新 dispatch `52696349315`。 |

### Run 52696349315（已取消）

| 字段 | 值 |
|---|---|
| Run ID | [52696349315](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52696349315) |
| 触发时间 | 2026-12-30 14:39 CST |
| 触发 commit | `b1edc28` |
| 结论 | ⚠️ cancelled |
| 取消原因 | macOS runner 再次排队约 15 分钟后未执行任何 job step 即取消，仍属于平台容量问题，不作为代码结论。 |
| 后续 | 再次 dispatch 同一 commit，若容量继续不足则以本机聚焦测试和既有成功 CI 作为可用证据，并保留平台阻塞。 |

### Run 52698521776

| 字段 | 值 |
|---|---|
| Run ID | [52698521776](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52698521776) |
| 触发时间 | 2026-12-30 14:54 CST |
| 触发 commit | `b1edc28` |
| 覆盖内容 | 启动取消与 retry 串行化代码、AppTests、三端构建和静态检查 |
| Job 总耗时 | 8m21s（排队约 10m） |
| 结论 | ❌ failure |
| 失败步骤 | SwiftFormat |
| 失败原因 | `AppEnvironment.swift` 两处 `self.startRequestID` 触发 pinned SwiftFormat `redundantSelf`。其余 package 测试、三端构建、macOS AppTests、SwiftLint 和 docs 尚未发现失败步骤。 |
| 修复 | 当前批次移除两处冗余 `self`，随后重新运行 CI。 |

### Run 52701556323

| 字段 | 值 |
|---|---|
| Run ID | [52701556323](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52701556323) |
| 触发时间 | 2026-12-30 15:16 CST |
| 触发 commit | `c2b5a5c` |
| 覆盖内容 | 启动取消与 retry 串行化、SwiftFormat 修复后的完整 Build & Test |
| Job 总耗时 | 9m39s（排队约 5m06s） |
| 结论 | ✅ success |
| 结果 | 所有 Package 测试、XcodeGen、iPhone / iPad / macOS 构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace 全部通过。 |

### Run 52711267743

| 字段 | 值 |
|---|---|
| Run ID | [52711267743](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52711267743) |
| 触发时间 | 2026-12-30 16:23 CST |
| 触发 commit | `24b4bc5` |
| 覆盖内容 | 本地搜索 v36 freshness gate、语伴 late-operation guard、原子 turn 写入和 extraction PII scrub，完整 Build & Test |
| Job 总耗时 | 2m08s（排队约 10m） |
| 结论 | ❌ failure |
| 失败步骤 | Test LangoTraceAI |
| 失败原因 | `CompanionExtractionEngineTests.extractionScrubsStructuredPIIBeforeTransport` 使用异步 actor capture，远程 runner 在断言前读取到空 capture，暴露了测试自身的时序竞态。Core / Data 已通过，AI 代码编译通过。 |
| 修复 | 将测试 capture 改为 `NSLock` 保护的同步 Sendable box，避免生产代码引入等待或改变隐私实现。修复后重新 dispatch 完整 Build & Test。 |

### Run 52713609914

| 字段 | 值 |
|---|---|
| Run ID | [52713609914](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52713609914) |
| 触发时间 | 2026-12-30 16:47 CST |
| 触发 commit | `e184dd9` |
| 覆盖内容 | 修复 AI extraction scrub 测试时序竞态后的完整 Build & Test |
| Job 总耗时 | 8m07s（排队约 10m） |
| 结论 | ❌ failure |
| 失败步骤 | SwiftLint |
| 失败原因 | `LangoTraceApp/AppEnvironment+Companion.swift` 的新增 cancellation 参数和守卫使 `companionSend` 超过 SwiftLint error 阈值，报告 cyclomatic complexity 22 和 function parameter count 9。其余 Package 测试、三端构建、macOS AppTests 和 Python tooling 已通过。 |
| 修复 | 将 Memory / Style / topic enrichment 拆成独立小函数，主 send 函数保留单一编排职责，降低复杂度；修复 commit `08ef9cf`。 |

### Run 52716946742（已取消）

| 字段 | 值 |
|---|---|
| Run ID | [52716946742](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52716946742) |
| 触发时间 | 2026-12-30 17:04 CST |
| 触发 commit | `08ef9cf` |
| 覆盖内容 | 语伴 send enrichment 拆分后的完整 Build & Test |
| 结论 | ⚠️ cancelled |
| 取消原因 | 在进入 package 测试前主动取消，原因是发现并修复了仍会触发 SwiftLint error 的参数数量问题，不作为代码结论。 |
| 后续 | 重新 dispatch `52717157106`。 |

### Run 52717157106

| 字段 | 值 |
|---|---|
| Run ID | [52717157106](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52717157106) |
| 触发时间 | 2026-12-30 17:07 CST |
| 触发 commit | `cef26f8` |
| 覆盖内容 | 语伴 send enrichment 拆分和 consent 参数收敛后的完整 Build & Test |
| Job 总耗时 | 6m34s（排队约 10m） |
| 结论 | ❌ failure |
| 失败步骤 | Build iOS — iPhone |
| 失败原因 | `companionReplyEnrichment` 重构误把 repository 返回的 `CompanionLanguageContext` 当作 `LanguageSpace`，导致 iOS 编译错误，另有 `LanguageLevel` raw value 类型不匹配。Package tests、iOS 前的步骤和 SwiftLint 尚未执行。 |
| 修复 | helper 参数改为 `CompanionLanguageContext`，保留 repository 的字符串 level，修复 commit `bee732a`。 |

### Run 52720315893

| 字段 | 值 |
|---|---|
| Run ID | [52720315893](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52720315893) |
| 触发时间 | 2026-12-30 17:22 CST |
| 触发 commit | `bee732a` |
| 覆盖内容 | 修复 CompanionLanguageContext 类型后的完整 Build & Test |
| Job 总耗时 | 8m13s（排队约 10m） |
| 结论 | ❌ failure |
| 失败步骤 | SwiftFormat |
| 失败原因 | `CompanionChatStore.extractCandidates` 和 `SearchPaletteStoreTests` 新增代码未符合 pinned SwiftFormat，分别缺少 trailing closure 形式和 scope 间空行。此前步骤已全部通过，包括 SwiftLint。 |
| 修复 | 修正两个格式点，提交 `dd55758`。 |

### Run 52722037622（已取消）

| 字段 | 值 |
|---|---|
| Run ID | [52722037622](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52722037622) |
| 触发时间 | 2026-12-30 17:33 CST |
| 触发 commit | `dd55758` |
| 覆盖内容 | SwiftFormat 修复后的完整 Build & Test |
| 结论 | ⚠️ cancelled |
| 取消原因 | macOS runner 排队约 15 分钟后由 GitHub 取消，未执行任何 job step，属于平台容量问题，不作为代码结论。 |
| 后续 | 重新 dispatch 同一 commit `52724635813`。 |

### Run 52724635813

| 字段 | 值 |
|---|---|
| Run ID | [52724635813](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52724635813) |
| 触发时间 | 2026-12-30 17:49 CST |
| 触发 commit | `dd55758` |
| 覆盖内容 | 同一 SwiftFormat 修复 commit 的完整 Build & Test 重试 |
| Job 总耗时 | 8m53s（排队约 5m07s） |
| 结论 | ✅ success |
| 结果 | 所有 Package tests、XcodeGen、iPhone / iPad / macOS 构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace 全部通过。 |

## 4. 维护约定

- 每次 CI `success` 后，将 run 数据追加到「成功记录」，并用新数据更新「步骤耗时基线」均值。
- 每次 CI `failure` 后，将 run 数据追加到「失败记录」，记录失败步骤、原因和修复 commit。
- 当前 run 正在进行时，在「失败记录」中以「进行中」占位，结论确定后补全。
- 本文档由 AI 在完成 CI 监控后自动追加；用户无需手动维护。

### Run 52731074531

| 字段 | 值 |
|---|---|
| Run ID | [52731074531](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52731074531) |
| 触发时间 | 2026-12-30 18:29 CST |
| 触发 commit | `ddc8230` |
| 覆盖内容 | 阅读解释缓存串行写入、慢速回填合并、band stale guard 和 UI regression tests |
| Job 总耗时 | 8m31s（排队约 0m） |
| 结论 | ❌ failure |
| 失败步骤 | SwiftFormat |
| 失败原因 | 新增 band 评估连续 guard 未按 pinned SwiftFormat 合并，缓存测试文件 scope 末尾多余空行。此前 Package 测试、三端构建、macOS AppTests、Python tooling 和 SwiftLint 已通过。 |
| 修复 | `d65133f` 合并 guard 并修正 trailing scope blank line。 |

### Run 52732657535（已取消）

| 字段 | 值 |
|---|---|
| Run ID | [52732657535](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52732657535) |
| 触发时间 | 2026-12-30 18:39 CST |
| 触发 commit | `d65133f` |
| 覆盖内容 | 阅读解释缓存 SwiftFormat 修复后的完整 Build & Test |
| 结论 | ⚠️ cancelled |
| 取消原因 | macOS runner 排队约 15 分钟后未执行任何 job step 即取消，属于平台容量问题，不作为代码结论。 |
| 后续 | 已 rerun 同一 run，等待下一次可用 runner。 |

### Run 52738271432（已取消）

| 字段 | 值 |
|---|---|
| Run ID | [52738271432](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52738271432) |
| 触发时间 | 2026-12-30 19:14 CST |
| 触发 commit | `d15137a` |
| 覆盖内容 | pinned SwiftFormat scope spacing 修复后的完整 Build & Test |
| 结论 | ⚠️ cancelled |
| 取消原因 | macOS runner 排队约 15 分钟后未执行任何 job step 即取消，属于平台容量问题，不作为代码结论。pinned SwiftFormat 0.64.8 本机全仓 lint 已通过。 |

### Run 52743658611

| 字段 | 值 |
|---|---|
| Run ID | [52743658611](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52743658611) |
| 触发时间 | 2026-12-30 19:48 CST |
| 触发 commit | `8c157db` |
| 覆盖内容 | Memory review / Learner Profile async throws、failure state、retry、busy barrier、profile context generation |
| Job 总耗时 | 11m52s（排队约 5m05s） |
| 结论 | ✅ success |
| 结果 | 所有 Package tests、XcodeGen、iPhone / iPad / macOS 构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace 全部通过。 |

### Run 52750227782

| 字段 | 值 |
|---|---|
| Run ID | [52750227782](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52750227782) |
| 触发时间 | 2026-12-30 20:29 CST |
| 触发 commit | `7ff51ad` |
| 覆盖内容 | 语伴凭证 / 历史读取错误传播、CompanionMutationGate、AppTests |
| Job 总耗时 | 8m29s（排队约 10m） |
| 结论 | ❌ failure |
| 失败步骤 | SwiftLint |
| 失败原因 | `AppEnvironment+Companion.swift` 新增 gate 与错误传播使 `companionSend` 超过 cyclomatic complexity 及 function parameter count error 门槛。三端构建、AppTests 和所有 Package tests 已通过。 |
| 修复 | 拆分 send state / Provider binding / summary fold / reply persistence，并以 `CompanionSendDependencies` 收敛参数，修复 commit `dc04ab5`。 |

### Run 52754542813（已取消）

| 字段 | 值 |
|---|---|
| Run ID | [52754542813](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52754542813) |
| 触发时间 | 2026-12-30 20:56 CST |
| 触发 commit | `dc04ab5` |
| 覆盖内容 | SwiftLint 修复后的语伴凭证 / 历史 / mutation gate 批次 |
| 结论 | ⚠️ cancelled |
| 取消原因 | macOS runner 排队约 15 分钟后未执行任何 job step 即取消，属于平台容量问题，不作为代码结论。 |
| 后续 | 已对同一 commit 重新 dispatch。 |

### Run 52757314819（已取消）

| 字段 | 值 |
|---|---|
| Run ID | [52757314819](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52757314819) |
| 触发时间 | 2026-12-30 21:13 CST |
| 触发 commit | `dc04ab5` |
| 覆盖内容 | 同一 SwiftLint 修复 commit 的完整 Build & Test 重试 |
| 结论 | ⚠️ cancelled |
| 取消原因 | macOS runner 排队约 15 分钟后未执行任何 job step 即取消，属于平台容量问题，不作为代码结论。 |
| 后续 | 继续重新 dispatch 同一 commit。 |

### Run 52760400395（已取消）

| 字段 | 值 |
|---|---|
| Run ID | [52760400395](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52760400395) |
| 触发时间 | 2026-12-30 21:31 CST |
| 触发 commit | `dc04ab5` |
| 覆盖内容 | 同一 SwiftLint 修复 commit 的完整 Build & Test 重试 |
| 结论 | ⚠️ cancelled |
| 取消原因 | macOS runner 排队约 15 分钟后未执行任何 job step 即取消，属于平台容量问题，不作为代码结论。 |
| 后续 | 继续重新 dispatch 同一 commit。 |

### Run 52763587469

| 字段 | 值 |
|---|---|
| Run ID | [52763587469](https://github.com/zibuyu2015831/LangoTrace/actions/runs/52763587469) |
| 触发时间 | 2026-12-30 21:50 CST |
| 触发 commit | `dc04ab5` |
| 覆盖内容 | 语伴凭证 / 历史 honest failure、per-environment mutation gate、send 编排拆分和 AppTests |
| Job 总耗时 | 9m56s（排队约 0m） |
| 结论 | ✅ success |
| 结果 | 所有 Package tests、XcodeGen、iPhone / iPad / macOS 构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace 全部通过。 |

### Run 53179243839

| 字段 | 值 |
|---|---|
| Run ID | [53179243839](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53179243839) |
| 触发时间 | 2027-01-02 02:17 CST |
| 触发 commit | `8506831` |
| 覆盖内容 | PR #140，Practice progress await 语义清理。受影响路径为 UI / App / iOS，未执行其他 Package 测试。首次调度因 macOS runner 排队约 15 分钟未执行而取消，随后同一 run 重试成功。 |
| Job 总耗时 | 7m10s（最终 attempt，不含首次排队取消） |
| 结论 | ✅ success |
| 结果 | Determine validation scope、Docs & Sanity、SwiftLint、SwiftFormat、UI 受影响路径测试、XcodeGen、iPhone / iPad / macOS 构建和 AppTests 全部通过。 |

### Run 53183128812

| 字段 | 值 |
|---|---|
| Run ID | [53183128812](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53183128812) |
| 触发时间 | 2027-01-02 02:48 CST |
| 触发 commit | `ba5f824` |
| 覆盖内容 | PR #141，Prompt Preset catalog foundation。受影响路径为 AI / macOS App，iOS 构建按变更范围跳过。 |
| Job 总耗时 | 3m36s |
| 结论 | ✅ success |
| 结果 | Determine validation scope、Docs & Sanity、SwiftLint、SwiftFormat、AI 受影响路径测试、XcodeGen、macOS 构建和 AppTests 全部通过。 |
