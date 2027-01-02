# 字典查询事件的有效空间边界

- 审查类型：专项审查
- 日期：2027-01-02
- 代码快照：`a9476ce09ad94e027cac675c199eb40b316dc3a1`
- 状态：Verified

## 1. 触发原因

字典查询事件仓储依赖外键阻止缺失空间写入，却没有阻止已软删除空间写入，也没有在读取时检查空间生命周期。这样会把失效空间的事件继续提供给分析账本。

## 2. 审查范围

`GRDBDictionaryLookupEventRepository.record`、`events`、既有软删除语义以及分析账本仓储的输入边界。

## 3. 结论摘要

写入和读取均在同一数据库连接内调用 `hasActiveLanguageSpace`。缺失或已删除空间的写入统一抛出 `LanguageSpaceError.notFound`，读取返回空集合。有效空间的窗口读取、策略字段和分析账本高水位行为保持不变。

## 4. 对抗检查

先添加缺失空间和已删除空间用例，原实现出现外键错误、错误写入和失效空间可读等失败。补充同事务活动空间校验后，相关套件 8 项全部通过。

## 5. 验证

`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'AnalysisLedgerMigrationAndRepositoryTests'` 通过。未运行 CI、全量验证或 App 构建。SwiftFormat、SwiftLint 和 iOS SDK 语法解析在提交前执行。

## 6. 剩余风险

本切片不改变字典查询 UI、事件分析调度或事件保留策略。真机空间删除与后台分析并发时序仍需按应用回归清单人工确认。
