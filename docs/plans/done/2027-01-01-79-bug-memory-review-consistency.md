# 复习只确认当前卡片的有效写入

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 依据与自审核

用户授权持续推进。核对 ADR-004、005、规范 004、006 至 010、系统地图 E8、learning-content 实现地图、存储 workflow 和架构备忘录。参考指南 §3.4 的间隔重复和卡片状态由既有调度器负责。无新表、索引、导出、同步或算法变更。仓库原先按 ID 读取最新进度覆盖，反馈未找到时返回 nil 被 App 忽略，标记掌握影响零行也可被计数。UI 异步动作执行时才取当前项，可能把旧点击套用到下一张；读取失败仍显示保存失败。

- 同一事务验证所见卡片、空间有效性、未删除及复习条件，已变化则抛出冲突。去掉仅凭 ID 更新复习的路径，继续使用原调度器。三端共享操作传递当时所见卡片。普通写失败可原样重试。冲突清除待写操作，重新读取队列，不能重放、提前完成或对下一张代答。
- 测试先行。Data MemoryItemRepositoryTests 验证两窗口、重复、删除、掌握和恢复。UI MemoryReviewSessionTests 验证冲突重载、旧动作、普通失败与重复点击。每阶段只跑对应包指定过滤，swift test --package-path Packages/LangoTraceData --jobs 2 --filter MemoryItemRepositoryTests，UI --filter 'MemoryReviewSession|MemoryDepositActions'。SwiftFormat、SwiftLint、scripts/check-docs.sh。跨包全量与三端构建交 CI。
- 风险为日期 SQLite 精度、会话切换、跨空间写、过期重试、多窗口及大字反馈。更新规范 007、地图和回归手册，专项审查记录所见范围。后续跨设备冲突仍由同步阶段定义，本轮仅处理本机事务。

## 验证结果

两组接口红灯后分别落地，补充冲突与重读提示的八语言失败用例。最终 Data 和 UI 聚焦测试各 17 项通过。对抗检查覆盖两任务同一时间戳同时作答只提交一次、已掌握后的旧恢复操作、重载期间迟到结果和错误空间。去掉用睡眠模拟写入并发的做法，改用事件协调。Swift 6 单文件类型检查 AppEnvironment+Memory.swift、SwiftFormat 及 scripts/check-docs.sh 通过。SwiftLint 仅有既有掌握领域词的 inclusive_language 警告。见[专项审查](../../review/rounds/2027-01-01-memory-review-consistency/README.md)。三端入口现状已按实际调用修正规范，iPad、Mac 入口另案处理。
