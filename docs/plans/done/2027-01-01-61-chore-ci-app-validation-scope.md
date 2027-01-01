# 按 App 装配文件与测试目标缩小 PR 验证范围

状态：Verified
自审核状态：Reviewed
类型：chore
创建日期：2027-01-01
最后更新日期：2027-01-01

## 授权和依据

用户明确要求减少耗时的全量编译和测试。依据规范 009、CI 与分支 Runbook 和 project.yml。#85 验证运行 53109450635 包含父分支 AppEnvironment+Companion.swift，触发七包串行测试，约 7 分钟用于包测试。App 是包的使用方。核对后发现部分 UI 包历史测试会检查 App 文件，因此功能装配变化要保留 UI 包验证。macOS 的 LangoTraceAppTests 单独由 xcodebuild test 执行。

## 严格自审核、TDD 与验证

- CI-1 仅明确列举的现有功能装配 Swift 文件可缩小为 UI 测试、App 三端构建和 AppTests。仅 AppTests 目录顶层 Swift 测试改动触发 macOS App 构建和 AppTests。以路径集合取并，涉及其他包时保留完整受影响闭包。lint、格式、文档、空白及工具门禁不变。
- CI-2 启动入口、共享数据库装配、未登记 App 文件、工程、资源、权限、workflow 与脚本仍全量。手动和显式推送规则不变。AppTests 无包时验证任务仍须运行。改动 workflow 本身按现行规则在 PR 验证一次全量，禁止本机全量。
- 先写 Tests/Tooling/test_changed_validation_scope.py 的 AppTests、功能装配、混合路径、全量回退和事件测试。定向运行 python3 -m unittest discover -s Tests/Tooling -p 'test_changed_validation_scope.py'、test_verify_script_contract.py。解析 workflow 校验任务触发矩阵。专项文档核对规范、Runbook、回归说明。
- 风险为项目依赖或测试目录变化。未登记路径保守回退，新增装配边界必须同步范围测试。没有调整 GitHub 可见性、权限和受保护主干要求。

## 实施与专项复核

- 分类新测试先出现 3 个失败。修复后 20 项分类和 7 项验证脚本测试通过。仅顶层 *Tests.swift 匹配专属目标。检查新旧路径、混合包和反向输入顺序、未登记新装配、辅助文件和显式事件。正式工作流仍保留手动和带标记的全量验证。
- 使用 Ruby YAML 解析真实工作流，独立核对 AppTests、语伴装配、UI 包测试、文档、project.yml、workflow 六组输入，验证 macOS 作业、包缓存、iPhone 构建、受影响包和 AppTests 条件。未修改工具安装、权限、lint、全量执行命令或分支保护。
- 规范 009 和 CI Runbook 已同步。工作流改动由本 PR 全量 CI 覆盖，缩小范围的实际耗时需在后续符合路径条件的 PR 确认。未把预测时间写成实测提速。新增跨包依赖需要继续维护闭包。
