# 将复习队列接回 iPad 和 macOS 的记忆页

状态：Verified
自审核状态：Reviewed
类型：feature
创建日期：2027-01-01
最后更新日期：2027-01-01

## 范围与自审核

用户授权自主选择。按 workflow add-platform-screen 核对 002、003、004、006、007、009、010、产品多端章节、页面清单和参考指南 §3.4。方案 79 查明仅 iPhone 有复习入口。三端共用 MemoryWorkspace 和 App 注入的 MemoryReviewActions。无新数据类型、主路由和外发。保留原平台导航及视觉规范，选择共享统计条与分平台承载。独立侧栏路由会重复「记忆」，仅把入口置于检查器会在窄窗口隐藏，故沿用页面内入口。

新增轻量 SwiftUI 宿主测试，先在 macOS 隐藏窗口实际加载三个页面并注入记录统计调用的 actions，验证 iPhone 基线、iPad 和 Mac 缺口、刷新范围和切换空间。沿用现有统计状态与重试，展示时读取当前空间统计，不提前取题。复习结束只刷新列表和统计，避免关闭时快于写入。会话解决长卡片溢出、读屏关闭名称、Mac 键盘退出与窄宽度反馈。核对八语言字段。三端共享队列保留显式开始和空队列状态。

## TDD 和验证

UI MemoryReviewHostingTests、MemoryReviewSessionTests、TimelineDepositTests。先运行 swift test --package-path Packages/LangoTraceUI --jobs 2 --filter MemoryReviewHosting，再按红灯补齐。收口过滤 'MemoryReview|TimelineDeposit'，SwiftFormat、SwiftLint、scripts/check-docs.sh。三端构建交 CI。风险为隐藏宿主不能替代设备交互、长文本动态字体、窗口收缩及触控辅助。同步页面清单、007 和回归表。

## 宿主红灯修订

同一刷新次数下替换工作空间时，iPhone 未启动新统计读取。已沉淀列表、候选、记录过滤 ID 同用局部次数。统一绑定页面状态实例与刷新次数，覆盖新空间及同空间重建。批次完成提示原称全部到期项已复习，最多十张时不能保证，改为仅说明当前批次。多批连续复习另案。

## 验证结果

三端宿主红灯符合复现，iPhone 切换同次数空间未重读、iPad 与 Mac 首次未取统计。状态身份测试及八语言检查初次失败，修复后 24 项聚焦测试通过，最后单跑 MemoryReviewHosting 三个参数案例通过。对抗检查覆盖跨空间同修订、同空间重建、刷新后不自动取题和旧任务迟到。SwiftFormat 和 scripts/check-docs.sh 通过。SwiftLint 无错误，原视图长度、复杂度、尾随闭包和掌握用语仍有警告。见[专项审查](../../review/rounds/2027-01-01-review-all-platforms/README.md)。三端实际设备交互与人工语言审校仍需验证。
