# 诊断事件测试改用事件同步

状态：In Progress
自审核状态：Reviewed
类型：chore
创建日期：2027-01-02
最后更新日期：2027-01-02

基线 `d50dba3b`。本任务只提升 Data 测试的确定性，不改变生产代码、诊断数据、隐私边界、数据库 schema 或 CI 选择。当前 Bridge diagnostic tests 用固定 50 ms 睡眠等待 fire-and-forget 事件。它们在被动散热机器和 CI 并行调度下可能误报，且不证明事件已经到达。

## 自审核

第一轮确认事件由 `Task` 异步写入 `InMemoryDiagnosticLogger`，测试已经持有 actor。用轮询 logger 的事件数量和短 deadline 替换固定等待，只观察事件，不修改运行时。失败时让 `#require` 暴露具体等待结果。成功读无事件应等待一个明确的调度窗口后确认空集合，避免把尚未调度的写入误认为没有事件。

第二轮覆盖三个失败读取、三类成功读取、事件顺序和 2 秒上限。取消测试本身不会取消 fire-and-forget 事件。聚焦 Data 测试、格式、lint 和文档检查，不触发本机全量验证。

## TDD 与验证

先保留旧固定等待作为基线并加入事件等待 helper 的失败用例，再替换四处调用。运行 `swift test --package-path Packages/LangoTraceData --jobs 2 --filter GRDBLearningContentRepositoryBridgeDiagnosticsTests`，随后运行同包相关诊断测试和静态检查。远程 PR 只变更 Tests 文件，按脚本应只测试 LangoTraceData，跳过 App 和 iOS 构建。

## 验收记录

- 4 处固定 50ms 等待改为 waitForDiagnosticEvents。失败读取等待 1 个事件，成功读取立即确认 0 个事件。没有修改 DiagnosticLogging、生产 Task 或存储。
- swift test --package-path Packages/LangoTraceData --jobs 2 --filter GRDBLearningContentRepositoryBridgeDiagnosticsTests --no-parallel 6 项通过。相同聚焦测试在 --skip-build 下连续 5 轮通过，每轮约 31ms。
- SwiftFormat 和 SwiftLint 通过。仅保留该文件原有的类型名长度警告。文档差异检查待提交前执行。
