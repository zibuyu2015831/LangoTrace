# 生成和分析取消测试的调度稳定性

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 触发与自审

用户要求遇到 CI 问题主动修复并节省额度。[#135 首次实际运行](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53166288876/job/164643883442) 在 UI 测试 LearningContentStoreCancellationTests.swift 第 39 行未观察到取消，测试历时 2.512 秒。测试替身在 500 毫秒后自行返回，生产路径先同步调用 running.task.cancel()，再清理状态并记录操作。仅修测试，遵循规范 009 和 CI 协作规则。当前失败需要在该 PR 修复并由下游 #136 继承。

第一轮。扩大时间窗口不能消除调度竞态。使用任务取消可唤醒的异步流，开始与显式释放各自一次性完成。验证真正的 Task.isCancelled、操作 ID 及最终状态。第二轮。生产取消若回归，必须能放行并断言失败，不能由替身模拟取消，也不能无限等候。增加无取消释放的独立反例，临时控制主任务延后 650 ms 复现旧实现问题，再移除人为延迟。保留原生成、分析断言。只运行 UI 包 --filter LearningContentStoreCancellationTests、格式、文档及同一 PR 的依赖范围验证。无生产、架构或持久化变化，不触发独立专项审查。

## 验证结果

插入 650 ms 延迟后，旧生成及分析两项共 6 个断言失败。改为等待取消或显式释放后，带延迟 3 项均通过。去掉人为延迟，聚焦 LearningContentStoreCancellationTests 与 LearningContentStoreTests 共 27 项通过。负例单独释放替身，不取消任务，得到 released，observedCancellation 为 false。生产入口若提前结束也会唤醒启动等待者。新门控无轮询，无固定睡眠，实例独立。SwiftFormat 与 SwiftLint 本文件通过。作为失败修复单独提交并由下游继承，避免额外创建一次验证。
