# 让纯工具测试与测试索引避开 Swift 全量构建

状态：Verified
类型：refactor
自审核状态：Reviewed
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

用户要求减少全量验证、并行工作和修复 CI 问题。依据规范 009、CI runbook 和当前 workflow，不改仓库可见性、分支保护与真实服务请求规则。

## 严格方案自审核记录

1. 仅改 Tests/README.md 或 Tests/Tooling 顶层 Python 测试也触发所有 Swift 包和三端构建，Python 步骤依赖 macOS 安装工具后才执行。将无凭证的 Python 单元测试提前至 Ubuntu 范围判定任务，PR、手动与显式 [ci] push 均执行，失败阻断后续重构建。仅上述索引和现有发现规则中的 Python 测试可以省去 Swift 构建。
2. 当前 Docs & Sanity 在干净检出上执行 git diff --check，无法检查 PR 提交。改为在已有完整历史的 scope 中按合并基点检查。反查 rename、未知路径、包内 Markdown、工作流变更和空 diff。保留脚本自身、App、工程与未知路径的保守全量回退。本次 workflow 改动由远程按原策略验证一次。
3. 先补 Tests/Tooling 两组 unittest 的路径、混合变更与步骤顺序断言。定向运行 python3 -m unittest Tests/Tooling/test_changed_validation_scope.py Tests/Tooling/test_verify_script_contract.py，验证 YAML、真实 Git 变更集和文档。同步规范表、Tests/README.md 与协作入口。部署凭据、真实网络 probe 与发布配置均不在范围内。

## 验证记录

先出现 5 个失败断言。修订后两组 23 项聚焦测试与 Ubuntu 同命令的 32 项离线工具测试通过。独立检查用仓库内临时 Git 仓库提交带尾部空格的文件，旧命令在干净检出返回成功，新命令正确报告 README.md 第 1 行。嵌套文件、非法模块名和未知路径仍走全量。临时仓库自动清理。YAML、文档和差异检查通过。

## 合并与验证

[PR #56](https://github.com/zibuyu2015831/LangoTrace/pull/56) 已合并，[Build & Test](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53082528435) 通过。
