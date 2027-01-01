# 先执行低成本检查，准确计算 PR 的测试范围

状态：Verified
类型：refactor
自审核状态：Reviewed
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

按本轮用户授权实施定向测试与并发开发。分支独立于练习功能，不变更仓库可见性、分支保护或合并条件。

## 严格方案自审核记录

- 架构审查复核了独立性能审计、CI 与包依赖。#40 在长时间构建后才分别发现 lint、format 错误。将两个检查同置于编译前，任一失败仍显示另一项结果。仅改包内 Tests 时运行所属包，混合修改取并集。生产代码依赖闭包规则保留。
- 对抗审查发现两点遗漏。直接比较两端会混入分叉后的主干改动，重命名可能丢失源路径。使用合并基点、禁用重命名识别并按 NUL 分割。包中的 Markdown 可能是资源，需要按包处理。显式 [ci] push 与手动触发走全量，普通 push 保持跳过。无法识别路径时全量。
- 先在 Tests/Tooling 复现错误范围、检查顺序，再修改 Python 和 YAML。以仓库内临时 Git 历史验证主干分叉和移动，运行 python3 -m unittest discover -s Tests/Tooling、Ruby YAML 解析、scripts/check-docs.sh 和 git diff --check。远程 Build & Test 保留完整 workflow 检查。
- 专项文档检查同步规范 009、开发手册 002 的 push 条件、版本与阈值。剩余风险是包依赖表需随 Package.swift 维护，CI 等候 runner 的时长不可控。

## 验证结果

六项反例先失败。修复后工具测试 29 项通过，含临时 Git 历史与 GitHub 输出格式。提取 YAML 实际命令重放 #40，正确选择全部七个包与三端构建。文档、空白检查通过。

## 合并验证

[PR #42](https://github.com/zibuyu2015831/LangoTrace/pull/42) 已合并，[Build & Test](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53070141085) 通过。
