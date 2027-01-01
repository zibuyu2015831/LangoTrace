# 学习材料渲染读取诊断

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 用户确认记录

用户已授权自主推进项目评估和修复。本任务只补齐已有读取失败诊断，不改变渲染返回值、数据库 schema 或 UI 行为。

## 需求与现状

`GRDBLearningContentRepositoryBridge.rendering(for:)` 使用 `try?` 读取当前学习材料。数据库读取失败时页面得到 `nil`，但不会产生 `learningContentRepositoryReadFailed` 诊断事件。其他 bridge 读取路径已经记录同类事件，导致该路径缺少可观测性。

## 目标与范围

- 将 `rendering(for:)` 的读取错误接入现有 `emitReadFailed` seam。
- 保持读取失败仍返回 `nil`，避免改变调用方行为。
- 用聚焦测试验证 operation 名称和脱敏 error category。
- 不改无材料时的正常 `nil` 结果，不改 UI 文案，不改存储协议。

## 严格方案自审核记录

- 确认错误只发生在 repository throw 时，`currentMaterial` 返回 `nil` 仍是正常无材料状态。
- 确认复用现有诊断事件格式和 `DiagnosticErrorCategory` 脱敏 helper。
- 聚焦 Data package 测试即可，CI scope 会覆盖 Data 及其既有集成闭包。

## TDD / 测试落点

先在 `GRDBLearningContentRepositoryBridgeDiagnosticsTests` 增加 failing repository 调用 `rendering(for:)` 的测试，断言返回 `nil` 且事件 operation 为 `rendering`。再将 `try?` 改为 `do/catch` 并调用 `emitReadFailed`。

## 验证命令

`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter GRDBLearningContentRepositoryBridgeDiagnosticsTests`

同时运行 `swiftlint`、`scripts/check-docs.sh` 和 `git diff --check`。

## 完成标准

- 读取错误产生一个 `learningContentRepositoryReadFailed` 事件，operation 为 `rendering`。
- 读取错误仍返回 `nil`。
- 无材料的正常 `nil` 不产生错误事件。


## 实施与验证记录

- 已在 PR #148 实现并合并，提交 `57527febef89765b4b1e153da0c15d0ef9e0b5fb`，主干合并提交 `29ca12ac4516617cab193536657ef9c4b5b12c24`。
- `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter GRDBLearningContentRepositoryBridgeDiagnosticsTests` 通过，7 tests passed。
- `swiftlint`、`scripts/check-docs.sh` 和 `git diff --check` 通过。
- GitHub Actions run `53192269061` 的 Determine validation scope、Docs & Sanity 和 Build & Test 均通过。

## 结果

学习材料渲染读取异常现在会记录脱敏诊断事件，同时保持原有 `nil` 返回行为。无材料的正常空结果不产生失败事件。
