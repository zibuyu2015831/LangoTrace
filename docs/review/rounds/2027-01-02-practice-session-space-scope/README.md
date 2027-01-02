# 练习会话的有效空间边界

- 审查类型：专项审查
- 日期：2027-01-02
- 代码快照：`c00b1225f5224724db9cd27b4fc2d429bb17af9b`
- 状态：Verified

## 1. 触发原因

`GRDBPracticeRepository` 的会话、录音准备和文本作答查询只检查会话软删除。所属语言空间删除后，旧练习投影仍可读取、播放或继续写入。

## 2. 审查范围

会话读取、下一次录音编号、可用录音和完成前置检查、听写与回译作答写入、最新作答读取。条目删除后保留会话快照的既有行为继续保留。

## 3. 结论摘要

相关查询统一 JOIN `language_spaces` 并要求 `deleted_at IS NULL`。已删除空间的会话和作答不可见，录音不可作为就绪回放或完成依据，也不能继续生成文本作答。底层历史行未被删除。

## 4. 对抗检查

先加入已删除空间的会话、录音和文本作答用例。原实现仍能返回会话与录音、接受新作答。修复后新增用例与练习仓储相关回归共 33 项全部通过。

## 5. 验证

`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'GRDBPracticeRepositoryTests|PracticeTextAttemptRepositoryTests|RecordingCommitTests'` 通过。SwiftLint 对本次生产和测试文件无错误，现存警告均为既有行长、类型长度或参数数量问题。生产文件通过 iOS SDK 语法解析。`scripts/check-docs.sh` 通过。未运行 CI、全量验证或 App 构建。

## 6. 剩余风险

空间删除后的练习窗口刷新、取消和恢复时序仍需人工回归。历史练习数据的导出与同步策略仍属于独立工作。
