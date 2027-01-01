# CI targeted validation scope

状态：Verified
自审核状态：Reviewed
类型：refactor
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

用户明确要求在 Build & Test 较耗时的情况下尽量采用针对性测试，并授权持续开发、拆分 PR、直接优化架构和测试体系。本方案按该授权实施，无需再次确认。

## 需求与现状

当前 `.github/workflows/ci.yml` 只有文档变更和全量代码变更两档。任何 Swift package、App 或测试文件变更都会顺序运行 7 个 package 测试、三端构建和 AppTests。最近 Build & Test 约需 8 至 13 分钟，UI-only 或单包修复也会消耗完整 runner。

## 目标

根据 changed paths 计算最小安全验证集合：

- 纯文档变更只运行 Docs & Sanity。
- 单个 package 变更运行受影响 package 的依赖闭包测试。
- package 变更默认保留 macOS App build/test 以验证 App 装配。仅 UI、Core、Data、LearnerModel 或工程/App 变更才增加 iOS / iPad 构建。
- App、`project.yml`、Xcode 工程、脚本、Python tooling、workflow 或未知路径变更继续运行全量验证。
- `workflow_dispatch` 和 main push 的全量门禁保持不变。

## 依赖闭包

根据当前 Package.swift：

- Core 变更测试 Core、Data、AI、Speech、Sync、LearnerModel、UI。
- Data 变更测试 Data、LearnerModel、UI。
- LearnerModel 变更测试 LearnerModel、UI。
- UI 变更测试 UI。
- AI、Speech、Sync 变更测试各自 package。

包测试仍按既有顺序执行，避免引入并发资源争用。App 级变更运行完整三端构建和 AppTests。package-only 变更运行 macOS App build/test，UI/Core/Data/LearnerModel 或工程/App 变更运行三端 build。

## 非目标

- 不改变 Swift package 的生产代码或测试断言。
- 不删除 `scripts/verify.sh`，它继续作为全量本地 / 远端门禁。
- 不把全量 main 或手动 workflow 验证降级为局部验证。
- 不依赖 jq、Node 或第三方 CI action 解析 scope。

## 证据与决策依据

- `docs/spec/009-testing-and-verification.md` 规定本机轻量验证、远端重测试，并把 `.github/workflows/ci.yml` 作为远程验证入口。
- `docs/development/002-ci-and-branch-workflow.md` 现行 scope 只区分 docs-only 与 full validation，已无法满足用户的 targeted testing 要求。
- 当前 Package.swift 依赖图可验证上述闭包。

## 严格方案自审核记录

审核日期：2027-01-01  
审核方式：隔离性能审计 + 主会话核对 Package.swift、workflow 和验证规范  
审核轮次：双轮  
发现摘要：P1 是分类器若漏掉未知路径会跳过必要验证，已将未知路径、workflow、脚本、App 和工程文件归入 full validation。P1 是 package API 变化可能破坏 App 装配，已保留 package-only 的 macOS App build/test。P2 是 package 测试执行顺序仍较慢，暂不并行以避免 runner 资源争用。P2 是 iOS/iPad 构建对纯 AI/Speech/Sync package 的边际收益较低，先降为 macOS App build/test，main/manual 仍全量覆盖。  
写回修改：新增纯 Python scope 分类器和测试，workflow 使用 JSON 输出生成矩阵式 package steps，并保留 full-validation backstop。  
仍需用户确认的问题：无。  
是否允许进入实现：是。

## TDD / 测试落点

先新增 `Tests/Tooling/test_changed_validation_scope.py`，覆盖 docs-only、UI package、Data dependency closure、Core full package closure、App/unknown full validation、manual dispatch full validation 和 iOS build flag。测试通过 subprocess 调用 `scripts/changed_validation_scope.py --paths ...`，避免依赖当前 git 历史。

聚焦验证命令：

```sh
python3 -m unittest Tests/Tooling/test_changed_validation_scope.py
python3 -m unittest discover -s Tests/Tooling -p 'test_*.py'
```

文档和 workflow 验证：

```sh
scripts/check-docs.sh
git diff --check
ruby -e 'require "yaml"; YAML.load_file(".github/workflows/ci.yml"); puts "workflow YAML: ok"'
```

完整 Build & Test 由 PR 远端执行。由于本机磁盘和散热约束，不运行 `scripts/verify.sh`。

## 实施方案

1. 实现可独立调用的 changed-path scope classifier，输出 JSON。
2. 先让 Python 单测在当前不存在的 classifier 上失败，再实现分类规则。
3. 修改 CI scope job 输出 full/package/app-build flags，并让 verify job 使用动态 package matrix 或按 scope执行。
4. 更新测试和 CI runbook，说明新 scope 与保留的 full gate。
5. 运行脚本测试、文档检查和 YAML 校验，创建 PR 并等待远端验证。

## 文档影响检查

需要更新 `docs/development/002-ci-and-branch-workflow.md` 的 scope 说明，并在本方案记录验证结果。`docs/spec/009-testing-and-verification.md` 的全量门禁和设备策略不变，不需修改。

## 完成标准

- 分类器测试覆盖所有 scope 分支并先红后绿。
- PR 的 Docs & Sanity 和 Build & Test 通过。
- 单包 PR 生成 targeted package test，而不是默认 7 包全量测试。
- App / workflow / unknown path 仍生成 full validation。
- 方案归档到 `docs/plans/done/`。

## 剩余风险

CI scope 依赖路径规则，未来新增 package 或改变依赖图时需同步更新 classifier 和测试。后续 #42 明确仅带 `[ci]` 的 main / dev push 和手动触发保持全量。

## 合并验证

[PR #39](https://github.com/zibuyu2015831/LangoTrace/pull/39) 已合并，[Build & Test](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53063429891) 通过。
