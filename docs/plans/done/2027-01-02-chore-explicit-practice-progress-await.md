# 消除练习进度刷新无效 try/await 警告

状态：Completed
类型：chore
创建日期：2027-01-02
最后更新日期：2027-01-02

## 目标

为 `LearningContentStore.refreshPracticeProgress()` 的异步条件表达式补充明确结果类型，消除 Swift 编译器对无效 `try` / `await` 的警告，同时保持刷新、取消和失败状态行为不变。

## TDD 与验证

这是纯编译诊断收口，不改变业务行为。现有 `PracticeListRefreshTests` 已覆盖注入 action、默认 repository、刷新失败和状态保留行为，本任务复用这些回归用例，不增加重复测试。

聚焦验证命令：

```sh
swift test --package-path Packages/LangoTraceUI --jobs 2 --no-parallel --filter 'PracticeListRefreshTests'
```

补充检查：SwiftFormat、SwiftLint 和 `scripts/check-docs.sh`。

## 自审核

- 变更范围仅限 UI package 的一个异步分支表达式。
- 不改变 public API、状态机、取消边界或存储行为。
- 不触发跨模块重构。按 CI scope 运行 LangoTraceUI 及必要的 App / iOS 构建。
- 剩余风险是本机未运行完整三端构建，交给 PR 的受保护 Build & Test 检查。
