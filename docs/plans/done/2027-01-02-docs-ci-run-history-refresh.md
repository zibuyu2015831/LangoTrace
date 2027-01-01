# 补充 CI Run 历史记录

状态：User Approved
自审核状态：Reviewed
类型：docs
创建日期：2027-01-02
最后更新日期：2027-01-02

## 用户确认记录

用户已授权自主推进项目开发和文档治理。本任务属于低风险文档事实补录，不改变 CI 工作流、验证范围或代码行为。

## 需求与现状

PR #140 和 PR #141 已完成受保护合并，但 `docs/development/003-ci-run-history.md` 尚未记录对应的 GitHub Actions 运行结果。缺少这两条记录会使 CI 耗时基线和额度评估滞后于当前工作流。

## 目标、范围和不做什么

目标是补录两次成功的 Build & Test 运行，记录验证范围、耗时、结论和一次排队取消后重跑的事实。范围只包含 `docs/development/003-ci-run-history.md` 和本任务方案。不修改 workflow，不重新触发 CI，不运行全量本机构建。

## 证据与决策依据

- Run `53179243839` 对应 PR #140，最终成功，Build & Test 只验证受影响的 UI / App / iOS 路径。首次调度因 macOS runner 排队未执行而取消，随后同一 run 重试成功。
- Run `53183128812` 对应 PR #141，最终成功，Build & Test 验证 AI / macOS App 路径，iOS 构建按变更范围跳过。
- `scripts/check-docs.sh` 是本地足够的文档一致性检查，不需要消耗 macOS CI 额度。

## 约束映射与验证路径

- `docs/development/002-ci-and-branch-workflow.md` 约束 CI 作为合并门禁。
- `docs/plans/README.md` 要求文档治理任务保留方案、验证命令和完成记录。
- 按本机测试约束，只运行文档检查和差异检查。

## 涉及文件

- `docs/development/003-ci-run-history.md`
- `docs/plans/done/2027-01-02-docs-ci-run-history-refresh.md`

## 实施方案

1. 从 GitHub Actions 读取两个已完成 run 的 head SHA、job 时间和验证范围。
2. 在成功记录末尾追加两条记录，保持现有表格格式，并明确首次排队取消不代表代码失败。
3. 运行文档检查和 `git diff --check`。
4. 将方案移入 `docs/plans/done/`，记录验证结果。

## 严格方案自审核记录

- 已确认本任务只补录可核验事实，不改变历史决策或 CI 逻辑。
- 已确认不需要新增单元测试。文档检查覆盖本任务的可自动化风险，剩余风险是远程 Actions 页面字段未来变化，不影响当前记录。
- 已确认不触发 Build & Test，符合节省 CI 额度的要求。

## TDD / 测试落点

本任务是纯文档事实补录，不新增单元测试。验证落点为 `scripts/check-docs.sh` 和 `git diff --check`。

## 验证命令

- `scripts/check-docs.sh`
- `git diff --check`

## 文档影响检查

只更新 CI 历史记录，不涉及产品、架构、spec、ADR、权限、数据或发布边界。无需专项文档审查。

## 完成标准

- 两个成功 run 均有记录。
- 验证范围和取消重试事实准确。
- 文档检查和差异检查通过。

## 剩余风险

CI 历史文档的旧记录可能存在历史基线重复或字段粒度不一致，本任务不重写历史记录，避免损失原始证据。
