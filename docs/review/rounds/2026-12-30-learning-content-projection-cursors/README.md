# 学习内容 projection cursor 读取专项审查

- 审查类型：专项审查
- 启动时间：2026-12-30
- 完成时间：2026-12-30
- 状态：Verified
- 代码快照：`04470ea`
- 触发原因：`LearningContentProjectionReader` 在单个 read transaction 内对六组查询使用 `Row.fetchAll` 和 `SELECT *`，中间 Row 数组同时驻留并解码未消费字段。

## 当前事实源

- `docs/plans/done/2026-12-30-refactor-learning-content-projection-cursors.md`
- `docs/architecture/002-system-map.md`
- `Packages/LangoTraceData/Sources/LangoTraceData/LearningContentProjection.swift`
- `Packages/LangoTraceData/Tests/LangoTraceDataTests/LearningContentProjectionReaderTests.swift`

## 审查发现与处理

| ID | 级别 | 发现 | 处理 |
| --- | --- | --- | --- |
| PROJECTION-01 | P1 | entries、materials、sentences、memory、practice 和 readiness 都使用 `fetchAll`，多个纯中间 Row 数组同时驻留 | 改为六组窄列 cursor，循环内直接映射最终值或字典 |
| PROJECTION-02 | P1 | `SELECT *` 解码 `original_generated_text`、practice answer 和其他 projection 不消费字段 | 每个查询显式列出实际消费字段，并用 SQL trace 回归测试锁定 |
| PROJECTION-03 | P2 | cursor 仍在一个同步 read closure 内执行 JSON grammar notes 解码 | 每个循环加入取消检查，保留单事务一致性。分块 JSON 解码留作后续方案 |

## 验证记录

- TDD red：`projectionUsesNarrowColumnQueries` 在旧实现下捕获 `SELECT *` 并失败。
- TDD green：同一测试在窄列 cursor 实现下通过。
- `swift test --package-path Packages/LangoTraceData --disable-sandbox --filter LearningContentProjectionReaderTests` 通过，5 tests。
- 聚焦 projection 测试重复运行 5 轮，5/5 通过，未出现失败或错误输出。
- `swift test --package-path Packages/LangoTraceData --disable-sandbox` 通过，307 tests / 34 suites。
- 远程 CI `52644169236` 在 `04470ea` 通过，所有 Package 测试、iPhone/iPad/macOS 构建、macOS AppTests、SwiftLint、SwiftFormat、文档和空白检查均通过。

## 剩余风险

1. 最终页面模型数组仍需完整保留，超大语言空间仍可能占用较多内存。
2. 没有引入 projection 分页或增量更新，页面仍按 active space 读取完整 snapshot。
3. 尚未用 Instruments 采样真实设备的内存曲线。
