# App 定向验证范围审查

- 审查类型：专项审查
- 日期：2027-01-01
- 启动时间：2027-01-01
- 完成时间：2027-01-01
- 代码快照：`3c548df23d39649c26f3aa461967acb8e9418098`
- 状态：Verified

## 1. 触发原因

App 测试文件变动曾触发七包验证和模拟器构建。变更验证路径后需要防止空包列表意外跳过 App 测试。

## 2. 审查范围

对照 project.yml、规范 009、CI 手册与 #91 分支验证结果。沿用既有强制检查和可见性。

## 3. 相关源码、脚本和配置

核对 scripts/changed_validation_scope.py、.github/workflows/ci.yml、Tests/Tooling、LangoTraceAppTests 及包内仍引用 App 源文件的历史测试。

## 4. 结论摘要

顶层 App 测试 Swift 文件仍构建并验证 macOS App。已列举的功能装配额外覆盖 UI 包和两个模拟器。混合变更合并依赖，未知路径和基础设施保持保守回退。

## 5. 问题清单

验证作业入口已显式包含 needs_app_build。范围判断覆盖无包的 App 测试。配置和脚本变化仍全量。未跳过 lint 或文档门禁。

## 6. 文档修改记录

[验证规范](../../../spec/009-testing-and-verification.md)、[CI 手册](../../../development/002-ci-and-branch-workflow.md)已随 #91 同步。

## 7. 用户澄清

用户指定优先针对性验证，无待确认问题。

## 8. 延后项和原因

端到端耗时受远端机器和缓存影响，待同类运行积累后再比较。

## 9. 验证命令与结果

分类 20 项、脚本契约 7 项、工作流条件 6 组已通过。[配置修改的完整运行](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53113126071)通过。当前 App 测试分支执行 python3 scripts/changed_validation_scope.py --paths 加本次修改路径，得到构建 App、无需 iOS、无需独立包测试。实际 macOS 测试需在合并前核验。

## 10. 剩余风险

测试目标、包依赖或装配入口变动需重新核查范围映射。历史源码子串测试按对应功能逐步迁移。
