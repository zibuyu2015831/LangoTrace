# 002：CI 与分支协作 Runbook

状态：Accepted
创建日期：2026-06-13
最后审查日期：2026-06-13

本文档是 GitHub Actions CI 与分支协作的执行 runbook。它只规定操作顺序、触发策略和协作流程；验证体系的权威关系仍以 [009：测试与验证入口规范](../spec/009-testing-and-verification.md) 为准，本机工具链基线以 [开发环境记录](environment.md) 为准。两者冲突时以权威文档为准，并在任务方案中记录修正。

## 1. CI 是什么

- `.github/workflows/ci.yml` 在 GitHub 托管的 `macos-15` runner 上提供针对性 PR 验证和全量门禁。PR 会由 `scripts/changed_validation_scope.py` 按 changed paths 选择受影响 package 依赖闭包，并在需要时运行 macOS App build/test 或三端构建。带 `[ci]` 的 main / dev push 和手动 `workflow_dispatch` 继续运行 `scripts/verify.sh` 等价的全量门禁，包含 7 个 Swift Package 测试、`xcodegen generate`、iPhone / iPad / macOS 三端构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、`scripts/check-docs.sh` 和 `git diff --check`。
- 本地 `scripts/verify.sh` 仍是开发收尾的权威门禁；远程 CI 是合并前的二次确认，不替代本地验证。
- job 配了 `timeout-minutes: 40`，作为测试或构建挂起的硬兜底，避免 macOS runner 跑满默认 360 分钟浪费额度。若正常全流程（含三端构建）逼近该上限，应排查是否有挂起而非直接调大。
- runner 默认 Xcode 与本机（Xcode 26 / iOS 26.5）不一定同代。工程部署目标为 iOS 18.0 / macOS 15.0 / Swift 6.0，可在 Xcode 16.x runner 上编译；CI 的 iOS 模拟器目标以本地基线（iPhone 17 / iPad Pro 13-inch (M5)）为优先，runner 镜像缺失时自动回退到最新同类模拟器或 generic SDK 构建。调整本地基线设备时应同步检查 CI 解析逻辑。

### 1.1 测试场所与仓库可见性策略（重要）

本机开发设备是 **MacBook Air M4**（被动散热，长时间编译会发烫、可能超时），因此测试分工固定为：

- **重测试一律放 GitHub Actions**：全量验证（`scripts/verify.sh` 等价流程）、三端 `xcodebuild` 构建、跨多个 Swift Package 的测试、长时间运行的套件，都在 macOS runner 上跑，不在本机跑。
- **本机只做轻量动作**：单个改动包的 `swift test --package-path Packages/<X>`、`swiftformat .` / `swiftlint --no-cache` 自查、文档检查。不要在 MacBook Air 上跑全量 `verify.sh` 或三端构建。
- **仓库可见性与免费额度**：**public 仓库的 Actions 在标准 runner（含 macOS）上免费、分钟数无上限**；**private 仓库**免费额度 2000 分钟/月，且 **macOS 计费倍率 10×（约合 200 macOS 分钟/月）**。因此约定：仓库平时可保持 private，**需要跑 CI 前临时设为 public**，跑完可再设回 private。
  - 网页切换位置：`Settings → 页面底部 Danger Zone → Change repository visibility`。public→private、private→public 均可随时反复切换。
  - 命令行切换（AI 优先使用）：
    ```bash
    gh repo edit <owner>/<repo> --visibility public  --accept-visibility-change-consequences   # 跑 CI 前
    gh repo edit <owner>/<repo> --visibility private --accept-visibility-change-consequences   # 跑完后
    gh repo view <owner>/<repo> --json visibility -q .visibility                               # 确认
    ```
    需要 token 具备 `repo` scope 且对该仓库为 ADMIN（`gh auth status` 看 scope、`gh repo view --json viewerPermission` 看权限）。
- **AI 协作约定（可见性切换）**：当某次改动需要 CI 验证（重测试 / 三端构建 / 合并前）时：
  - 若 AI 当前 `gh` 凭证具备 `repo` scope + 仓库 ADMIN 权限，**AI 可直接用上面的 `gh repo edit` 命令切换可见性**，无需用户手动到网页操作——但必须**先报告"将把仓库临时设为 public 跑 CI、跑完设回 private"并取得用户许可**，再执行；跑完主动设回 private 并报告结果。目的是减少用户手动操作。
  - 若 AI 无该能力（scope 不足或非 ADMIN），退回原方式：提醒用户手动把仓库临时设为 public，跑完设回 private。
  - 无论哪种方式，可见性变更属对外可见性调整，**默认每次先取得用户许可**，不在未告知的情况下静默切换。

## 2. 触发策略

采用「push 显式选择 + PR 强制」：

| 事件 | 是否运行 | 说明 |
| --- | --- | --- |
| push 到 `main` / `dev` | 仅当 commit message 含 `[ci]` | 避免每次推送都占用 macOS runner；由开发者本次决定是否触发 |
| PR 到 `main` / `dev` | 总是运行 | 支撑分支保护，把 `Build & Test` 设为合并前必过检查 |
| 手动 `workflow_dispatch` | 总是运行 | Actions 页 *Run workflow*，或 `gh workflow run ci.yml --ref <branch>` |

实现要点（见 `.github/workflows/ci.yml`）：

```yaml
on:
  push:
    branches: [main, dev]
  pull_request:
    branches: [main, dev]
  workflow_dispatch:

jobs:
  verify:
    if: >-
      github.event_name != 'push' ||
      contains(github.event.head_commit.message, '[ci]')
```

触发示例：

```bash
git commit -m "fix: 修复某问题 [ci]"   # push 后触发 CI
git commit -m "wip: 阶段性提交"          # push 后不触发
gh workflow run ci.yml --ref dev         # 手动触发
```

> 注意：`contains(head_commit.message, '[ci]')` 匹配**整条 commit message，含正文**（与 GitHub 原生 `[skip ci]` 行为一致），不是只看标题。讨论 CI 机制、在正文里写下 `[ci]` 字样的提交会被**意外触发**。若提交确实需要在正文提及该标记又不想触发，改写为 `[ ci ]`、`ci 标记` 等不含连续 `[ci]` 的措辞。

## 3. 分支协作流程

功能性开发不直接 push 到 `dev`，而是走独立分支 + PR：

1. 从 `dev` 切出功能分支：`git switch -c feature/<topic>`（bug 用 `fix/<topic>`，重构用 `refactor/<topic>`）。
2. 在功能分支开发、按 [009 规范](../spec/009-testing-and-verification.md) 本地验证；过程提交无需带 `[ci]`。
3. 开 PR 合并到 `dev`：PR 事件**总是触发 CI**，绿勾后再合并。
4. 阶段稳定后开 PR 从 `dev` 合并到 `main`：同样总是触发 CI；`main` 配了分支保护时必须 CI 通过才能合并。
5. 直接 push 到 `dev`（如文档微调、紧急修复）时，按需在 commit message 加 `[ci]` 决定是否跑远程验证。

### 3.2 按功能点拆分 PR 与堆叠 PR

后续开发按可独立验收的功能点拆分 PR。一个 PR 应对应一个清晰的行为变化、缺陷修复或架构切片，并包含该切片所需的测试、文档和验证记录。与当前功能无关的改动不应顺手塞入同一个 PR。

PR CI 从合并基点计算变更范围，移动文件同时计入原路径和新路径。Ubuntu 的范围判定任务检查 PR 实际差异中的空白错误并执行 Python 工具测试，失败时不启动 macOS 构建。只修改 `docs/`、根目录 Markdown、`Tests/README.md` 或 `Tests/Tooling/` 顶层可被 unittest 发现的 `test_*.py` 时只运行该任务和 `Docs & Sanity`。只改已知包的 `Tests/` 时仅测试所属包，跳过 App 构建。包内生产代码或资源变更运行受影响 package 的依赖闭包测试，并按规则补充 macOS App build/test 或三端构建。未登记 App 文件、工程、脚本、workflow 或未知路径变更继续运行完整的 macOS `Build & Test`。同一 PR 推送新提交时，旧的运行会自动取消，避免重复消耗 runner。新增 package 或改变依赖图时，必须同步更新 `scripts/changed_validation_scope.py` 和 `Tests/Tooling/test_changed_validation_scope.py`。

| App 相关变更 | Swift Package 测试 | 目标构建与集成测试 |
| --- | --- | --- |
| 仅 `LangoTraceAppTests/` 顶层 `*Tests.swift` | 跳过 | 生成工程，构建 macOS 并运行 LangoTraceAppTests |
| `APP_FEATURE_ASSEMBLIES` 已登记的装配文件 | UI 包，保留跨层回归 | iPhone、iPad、macOS 构建及 LangoTraceAppTests |
| App 启动入口、共享基础设施、其他 App 文件、项目与 CI 配置 | 七个包 | 三端构建及 LangoTraceAppTests |

普通 AI、Speech、Sync 生产文件验证对应包、macOS 构建和 AppTests。任一本地包的 Package.swift，或 IOS_BUILD_FILES 中的 KeychainAIProviderCredentialStore.swift、TTSAudioPlaybackService.swift 还会构建 iPhone 与 iPad。包集合仍按依赖闭包选取。新增平台条件编译或 SDK 依赖时核查该清单，改名时同时核查原路径。工具测试扫描现有单行 Apple 平台条件与 SwiftPM 字面量本地包引用，无法识别的写法需要人工评估并维护规则。

混合改动取各路径所需验证范围的并集。测试文件改名或移动时同时检查原路径与目标路径。仅 AppTests 时即使包列表为空仍要启动 macOS 作业，跳过 Swift Package 构建缓存。可运行 `python3 scripts/changed_validation_scope.py --base origin/main --head HEAD` 检查实际分类。

运行 Swift Package 测试时，先尝试还原共享构建缓存。PR 只读缓存，因为 [GitHub 将 PR 创建的缓存限制在该合并引用](https://docs.github.com/en/actions/reference/workflows-and-actions/dependency-caching#restrictions-for-accessing-a-cache)。只有在 `main` 或 `dev` 上成功完成非 PR 验证、还原步骤生成有效键且没有精确命中时，才执行 `Save shared Swift package builds`。同一 PR 重跑时可能重新编译。缓存缺失不影响测试范围。核查耗时时，分别查看排队、包测试、构建和保存步骤，PR 的保存步骤应被跳过。

等待检查时可以从最新集成分支继续独立任务。先提交当前分支并保存 PR 号与提交 SHA，再切分支，避免本机并发构建争用同一 SwiftPM 缓存。使用 `gh pr checks <PR号> --watch --fail-fast` 在后台跟踪。检查失败时读取对应 run 的失败步骤，在原分支用最小测试复现，修复并推送后重新核对最新提交。排队与测试失败分开处理。

有依赖关系的功能点可拆成堆叠 PR。

1. 先从目标基线切出父分支并创建父 PR，例如 `feature/reading-query` → `dev`。
2. 后续切片从父分支继续切出子分支，并把子 PR 的 base 指向父分支，例如 `feature/reading-query-pagination` → `feature/reading-query`。
3. 当前 workflow 只监听以 `main` 或 `dev` 为目标的 PR。以父分支为目标时不会触发这套 CI。需要并行验证时，可让子 PR 直接指向集成分支，附上子提交的独立 diff。此时 CI 会覆盖父子两部分。子 PR 描述必须写明依赖的父 PR、独立验证范围和预期合并顺序。父 PR 合并后核对目标分支、差异和检查对应的提交。若父提交被压缩或重写，先在新基线上重放子提交并重新验证。
4. 堆叠只表达提交依赖，不改变每个 PR 的功能边界。每个 PR 都必须能够单独审查，并在其目标 base 上通过适用的测试和 `Build & Test` 检查。
5. 纯文档修正可以单独开 docs PR。与功能行为直接对应的文档应和对应功能 PR 一起提交，避免主干事实源落后于代码。

### 3.1 合并到 `main` 的标准流程（强制走 PR，禁止本地直接合并）

> 项目里 `main` 即发布主干（用户口中的 master）。**原则上不允许直接 `git merge` 分支到 `main` 再 `git push origin main`**；`main` 的任何变更必须经 PR 且 `Build & Test` 跑绿后合并。

当你准备把 `dev`（或功能分支）合并到 `main` 时，按以下顺序：

1. 确认改动已 push 到 `dev`/功能分支，本地轻量验证已过。
2. **临时把仓库设为 public**（经用户许可后）：AI 优先用 `gh repo edit <owner>/<repo> --visibility public --accept-visibility-change-consequences`（具备 `repo` scope + ADMIN 时，见 §1.1）；否则提示用户网页 `Settings → Danger Zone → Change repository visibility → Make public`。理由：Free 私有仓库 ruleset 不生效（§4.1），且 public 时 macOS CI 免费。
3. 开 PR：`gh pr create --base main --head dev --title "…" --body "…"`（或网页）。PR 事件**总是触发 CI**。
4. **用 `gh` 跟踪 CI 状态直到 `Build & Test` 通过**，不要凭感觉合并：
   ```bash
   gh pr checks <PR号> --watch              # 跟踪该 PR 的检查
   gh run list --branch dev --limit 3       # 或查最近 run
   gh run watch <run-id> --exit-status
   ```
5. CI 绿后再合并 PR：`gh pr merge <PR号> --merge`（或网页 Merge）。保护生效时，检查未过无法合并。
6. 仅当本轮经用户授权临时公开了仓库，并且授权包括恢复时，才在全部依赖的 CI 完成后恢复原有可见性。原本公开的仓库保持不变。

**本地钩子（每个克隆安装一次，repo 级，不影响全局）**：

```bash
git config core.hooksPath scripts/git-hooks   # 写入本仓库 .git/config，不带 --global
chmod +x scripts/git-hooks/*
```

当前内置两个钩子（详见 [scripts/git-hooks/README.md](../../scripts/git-hooks/README.md)）：
- `pre-commit`：扫描暂存文件中的 API Key 模式，阻止真实密钥进入 git 历史。
- `pre-push`：拦截向 `main` 的直接推送（即使仓库 private、GitHub ruleset 不生效时也拦）。

紧急绕过（不推荐）：`git commit --no-verify` / `git push --no-verify`。

**AI 协作约定（必须遵守）**：当用户表达要把分支合并到 `main`，或出现"本地直接 merge / push `main`"的意图时，AI 应主动：① 提醒不要本地直接合并；② 取得许可后直接用 `gh repo edit … --visibility public` 把仓库临时设为 public（无该能力时提醒用户手动切，见 §1.1）；③ 开 PR 并用 `gh` 核对 `Build & Test` 已通过；④ 走 PR 合并；⑤ 合并后用 `gh repo edit … --visibility private` 设回 private 并报告。

## 4. main 分支保护配置（GitHub 网页端）

推荐用新版 **Rulesets**：`Settings → Rules → Rulesets → New branch ruleset`。

1. **Ruleset Name** 填 `main-protection`；**Enforcement status** 选 **Active**；**Bypass list 留空**（对仓库 admin / 本人也强制，避免自己绕过）。
2. **Target branches → Add target → Include by pattern**，填 `main`。
3. 勾选 **Require a pull request before merging**；单人开发把 **Required approvals 设为 0**（否则无人能批准你自己的 PR，会卡住无法合并）。
4. 勾选 **Require status checks to pass** → **Add checks** → 搜索并选中 **`Build & Test`**（即 workflow `jobs.verify.name`）。
   - 该 check 名只有在 CI **至少成功跑过一次**后才会出现在候选列表里；现已满足。
5. 建议一并勾 **Block force pushes**、**Restrict deletions**。
6. **Create**。

（旧版入口 `Settings → Branches → Add branch protection rule` 等价，搜索框选 `Build & Test` 即可。）

### 4.1 强制范围与「只能走 PR / 会不会被本地 merge 绕过」

- **「Require a pull request before merging」= 禁止直接 push 到 `main`**。规则强制时，本地 `git merge` 后 `git push origin main` 会被拒绝；必须开 PR、`Build & Test` 跑绿、（Bypass list 为空时）连本人也不能绕过，才能在网页合并。PR 事件**总是触发 CI**（不受 `[ci]` 门控），所以合并前一定跑过测试。
- **只保护了 `main`**：`dev` 不设保护，可自由 push / 合并（dev 是集成分支）；测试门禁落在 `dev → main` 的 PR 上。直接 push 到 `dev` 时仍按 §2 用 `[ci]` 决定是否跑远程验证。
- **Free 计划 + 私有仓库：ruleset 不强制**（新建 ruleset 页面顶部黄色横幅会提示，私有仓库需 GitHub Team 才强制）。即**仅当仓库为 public 时保护才真正生效**；私有期间规则休眠，此时**可以**直接 push `main`、绕过测试。
- **结论与约定**：本保护与「平时 private、跑 CI / 合并前才临时 public」（见 §1.1）契合——**只在 public 窗口期合并 `main`**，那时保护生效、本地 merge 无法绕过；私有期间不要直接推 `main`（靠纪律，或保持只在 public 时动 `main`）。若想私有期间也硬强制，需升级 GitHub Team（当前阶段不必）。

## 5. gh 作为开发要求

本项目把 GitHub CLI（`gh`）列为必备开发工具，用于自动获取 CI 失败日志、触发 workflow 和管理 PR。

- macOS 安装：`brew install gh`。
- Linux（Ubuntu）安装：使用 GitHub 官方 apt 源（`cli.github.com/packages`）。
- 认证（交互式，需本人凭证）：`gh auth login`，选 GitHub.com → HTTPS 或 SSH → 浏览器或 token 登录。
- 验证：`gh auth status` 显示已登录目标仓库。

## 6. 获取 CI 失败日志并修复

CI 变红时按以下顺序拿日志，定位后修代码、补测试、本地验证、再推送：

```bash
gh run list --limit 5                 # 列出最近运行，拿到 run id 和状态
gh run view <run-id> --log-failed     # 只看失败 step 的日志（最常用）
gh run view <run-id> --log            # 完整日志
gh run view <run-id> --web            # 在浏览器打开该 run
```

网页端备用入口：仓库 **Actions** → 点失败 run → 展开红叉 step → 右上角齿轮 *Download log archive*。

排查提示：

- Python tooling 步骤在 PR、手动运行和显式 [ci] push 中执行，因为它只使用 fake response 的本地单元测试，不需要 `OPENAI_COMPATIBLE_API_KEY`。真实 Provider 连通性探针仍需显式在开发机运行，不进入 CI。
- 模拟器 `destination` 解析失败时，优先检查 `Resolve iOS Simulator destinations` 步骤日志中的 `Resolved iPhone/iPad destination`。
- SwiftLint 通过 brew 安装，SwiftFormat 按 workflow 固定版本与校验值。两项均在 Swift 编译前运行，检查失败时一并查看两项输出。
- 某步骤长时间无进展疑似挂起时，并行 `swift test` 的块缓冲会让日志难以定位卡点。临时把该步骤改为 `script -q /dev/null swift test … --no-parallel`（macOS 无 `stdbuf` / `timeout`，用 `script` 伪终端强制实时行输出 + 串行），重跑后日志最后一条 `started` 即挂起用例；定位修复后回滚该诊断改动。可配一个轮询脚本在预算内 `gh run cancel` 以省额度。

## 7. secret 配置（可选）

真实 Provider 探针需要时，可以在本机配置对应环境变量。CI 不需要 Provider secret。

- `OPENAI_COMPATIBLE_API_KEY` 不再是 CI 测试门槛，也不应为了通过单元测试上传凭证。

## 8. 变更记录

- 2026-06-17：新增 `scripts/git-hooks/pre-commit` 钩子，扫描暂存文件中的 API Key 模式；将 §3.1 钩子说明从单钩子描述改为两个钩子的统一说明块，并同步更新 scripts/git-hooks/README.md。原因：OpenRouter 和 MIMO API Key 因写入 `.env.example` 后直接 push 造成真实泄漏，需要在本地 commit 阶段增加自动拦截防线。影响范围：`scripts/git-hooks/`、`docs/spec/008 §3.1`、`docs/workflows/add-ai-provider.md §7`、`docs/development/environment.md`。是否需要 ADR：否。
- 2026-06-13：新增仓库内置 `scripts/git-hooks/pre-push` 钩子（repo 级 `core.hooksPath` 安装，仅本仓库），在本地拦截向 `main` 的直接推送，作为 Free 私有仓库 ruleset 失效期的硬兜底；并把"main 只走 PR"提升进 `docs/README.md` §4 第 18 条核心决策。原因：用户要求让该纪律不只靠 AI 记忆、必要时能被强制发现。影响范围：`scripts/git-hooks/`、§3.1、`docs/README.md` §4。是否需要 ADR：否。
- 2026-06-13：新增 §3.1 合并到 `main` 的标准流程（禁止本地直接合并、临时 public、`gh` 核对 `Build & Test`、走 PR），并写入 AI 协作约定。原因：用户要求规范"不允许直接 merge 到 main、合并时提醒切 public 并用 gh 检查状态、经 PR 合并"。影响范围：§3.1、`docs/README.md` §1.4 第 9 条。是否需要 ADR：否。
- 2026-06-13：扩写 §4，改用 Rulesets 步骤，并新增 §4.1 强制范围说明：「Require PR」禁止直接 push `main`、PR 总跑 CI；Free 私有仓库 ruleset 不强制、仅 public 时生效；约定只在 public 窗口期合并 `main`。原因：用户询问能否只走 PR、本地 merge 是否会绕过测试。影响范围：§4、§4.1。是否需要 ADR：否。
- 2026-06-13：新增 §1.1 测试场所与仓库可见性策略。原因：本机为 MacBook Air（被动散热），明确重测试放 CI、本机只做轻量动作；并固定「仓库平时 private、跑 CI 前临时设 public（免费 macOS）、AI 触发前提醒切 public」的协作约定。影响范围：§1.1、`docs/spec/009`、`docs/development/environment.md`、`docs/README.md` §1.4。是否需要 ADR：否。
- 2026-06-13：`actions/checkout` 升到 v5，并在 workflow 顶层加 `FORCE_JAVASCRIPT_ACTIONS_TO_NODE24: "true"`。原因：GitHub 将于 2026-06-16 强制 JS action 切到 Node 24，`checkout@v4` / `cache@v4` 在 Node 20 上持续告警；提前 opt-in 消除告警并在 Node 24 上预先验证。影响范围：`.github/workflows/ci.yml`。是否需要 ADR：否。
- 2026-06-13：补充 job `timeout-minutes: 40` 兜底，以及挂起步骤用 `script` 伪终端 + `--no-parallel` 串行定位的排查技巧。原因：首次跑通 UI 测试编译后，一个 continuation 竞态在并行模式下挂起 25 分钟才被人工取消，暴露出缺少超时兜底与卡点定位手段。影响范围：`.github/workflows/ci.yml`、§1、§6 排查提示。是否需要 ADR：否。
- 2026-06-13：补充 `[ci]` 触发匹配整条 commit message（含正文）的注意事项。原因：一次没有在标题写 `[ci]`、但正文讨论了 CI 机制并写下 `[ci]` 字样的修复提交被意外触发了远程 CI。影响范围：§2 触发策略；提醒后续提交避免在正文出现非预期的 `[ci]`。是否需要 ADR：否。
- 2026-06-13：创建 CI 与分支协作 runbook。原因：`.github/workflows/ci.yml` 已进入仓库并调整为 `[ci]` 提交标记 + PR 强制触发，需要一份执行手册沉淀触发策略、分支协作流程、main 分支保护配置和基于 `gh` 的失败日志获取流程；同时把 `gh` 明确为开发要求。影响范围：`.github/workflows/ci.yml`、`docs/spec/009-testing-and-verification.md`、`docs/development/environment.md` 和后续合并前验证流程。是否需要 ADR：否，沿用 009 的本地优先验证关系。
