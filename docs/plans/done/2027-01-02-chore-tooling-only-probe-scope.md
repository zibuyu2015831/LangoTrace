# CI 工具脚本最小验证范围

状态：Verified
自审核状态：Reviewed
类型：chore
创建日期：2027-01-02
最后更新日期：2027-01-02

## 用户确认记录

用户要求节省 CI 额度，并允许在 Build & Test 等待期间并行推进。本任务把已有完整 Python 单测覆盖的宿主机 API probe 脚本归入 Ubuntu tooling-only scope，不改变 Swift、App、工作流或 release gate 的验证边界。

## 需求与现状

`scripts/probe_openai_compatible_api.py` 是宿主机诊断脚本，已有 `Tests/Tooling/test_probe_openai_compatible_api.py` 覆盖其离线行为。当前 `changed_validation_scope.py` 把它视为未知路径，任何只修改该脚本的 PR 都会启动 macOS Build & Test。

## 目标、范围和不做什么

- 让 `scripts/probe_openai_compatible_api.py` 只运行 Ubuntu `Determine validation scope` 中已有的 Python tooling tests 和 Docs & Sanity。
- 保持 `changed_validation_scope.py`、`verify.sh`、`check-docs.sh`、workflow、XcodeGen、Swift 生成脚本和未知路径的 full validation。
- 不改变 Python 测试命令，不移动测试文件，不修改 macOS runner job 的其他条件。

## 证据与决策依据

- `Tests/Tooling/test_probe_openai_compatible_api.py` 是离线单元测试，不需要 Apple SDK、SwiftPM 或模拟器。
- 当前 CI 已在 macOS job 之前运行全部 `Tests/Tooling`，tooling-only PR 可以完全在 Ubuntu 完成安全验证。
- 生成 Swift 脚本没有对应自动化测试，本任务不降级它们。

## 约束映射与验证路径

- `docs/spec/009-testing-and-verification.md` 要求本机和 CI 根据变更范围选择最小安全验证。
- `docs/development/002-ci-and-branch-workflow.md` 保留 main / release 的完整验证门禁。
- `tests/README.md` 记录 Python tooling tests 的入口和 CI 位置。

## 涉及文件

- `scripts/changed_validation_scope.py`
- `Tests/Tooling/test_changed_validation_scope.py`
- `tests/README.md`
- `docs/plans/done/2027-01-02-chore-tooling-only-probe-scope.md`

## 严格方案自审核记录

- 已确认只对一个已有完整离线测试覆盖的脚本降级。
- 已确认未知路径和高风险 CI / 验证脚本仍返回 full validation。
- 已确认先修改 classifier 单测形成失败用例，再改分类器。
- 已确认只运行 Python tooling tests 和 docs 检查，不启动本机 Swift 构建。

## TDD / 测试落点

先在 `Tests/Tooling/test_changed_validation_scope.py` 增加 probe 脚本返回 tooling-only scope 的失败用例。实现后运行：

`python3 -m unittest Tests/Tooling/test_changed_validation_scope.py Tests/Tooling/test_probe_openai_compatible_api.py`

## 实施方案

1. 新增 `TOOLING_ONLY_PATHS` allowlist，并在 classifier 中跳过这些路径。
2. 更新 classifier 测试，保留未知脚本和高风险脚本 full validation 断言。
3. 更新测试入口文档，说明 probe 脚本的 scope 边界。
4. 运行 Python 单测、文档检查和差异检查，推送分支，等当前 macOS PR 收口后创建 PR，classifier 自身变更会按高风险规则触发一次完整验证。

## 验证命令

- `python3 -m unittest Tests/Tooling/test_changed_validation_scope.py Tests/Tooling/test_probe_openai_compatible_api.py`
- `scripts/check-docs.sh`
- `git diff --check`

## 文档影响检查

只改变 CI scope classifier 的当前事实和测试入口说明，不改变产品、架构、数据或隐私边界。无需专项 review round。

## 完成标准

- probe 脚本修改返回空 package、无 App build、无 iOS build、非 full scope。
- 高风险脚本和未知路径保持 full validation。
- Python 单测和 docs 检查通过。

## 剩余风险

probe 脚本新增依赖或平台相关行为时，仍需要另开任务提升 scope。当前 allowlist 只接受这一条已覆盖脚本。


## 实施与验证记录

- 已在当前分支实现，待 PR 验证后合并。
- `python3 -m unittest Tests/Tooling/test_changed_validation_scope.py Tests/Tooling/test_probe_openai_compatible_api.py` 通过，共 35 tests。
- `scripts/check-docs.sh` 和 `git diff --check` 通过。
- 由于本次修改包含 `scripts/changed_validation_scope.py`，其自身按高风险规则触发一次完整 CI。合并后仅修改 `scripts/probe_openai_compatible_api.py` 将保持 tooling-only scope。

## 结果

宿主机 OpenAI-compatible API probe 已登记为 Ubuntu tooling-only 路径，未知脚本、验证脚本、工作流和 Swift 生成脚本继续使用完整验证。
