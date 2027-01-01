# 限制语伴流式气泡的待展示全文数量

状态：Verified
自审核状态：Reviewed
类型：refactor
创建日期：2027-01-01
最后更新日期：2027-01-01

## 依据与严格自审核

用户要求性能优化及可复现验证。核对系统地图 §4.15、规范 004、005、009、ADR-008 和 CompanionConversationEngine。引擎传入每次增长后的完整文本，当前 UI 用无界 AsyncStream 排队。主线程忙时保留全部历史前缀，并在最终回复已就绪后继续重绘。传输层事件是增量，不能丢弃。只有界面气泡可合并尚未渲染的完整前缀。完整消息仍由 App 的成功结果决定。

- PERF-1 在 CompanionStreamingStoreTests 先模拟一次主线程无法消费期间的 2048 个累积回调，测量实际发布次数与累计 UTF-8 字节数。断言在途一份和队列一份的上限、最终可见快照与持久回复。不同步率时旧的每次回调均须展示断言改为可控的分步输入，保留渐进式显示回归。
- PERF-2 精确区分累计显示输入、缓冲峰值与真实延迟。独立复核失败、取消、旧会话、Unicode 和最终文本不一致。测试不引入绝对耗时门槛。
- 本机 swift test --package-path Packages/LangoTraceUI --jobs 2 --filter Companion，SwiftFormat、SwiftLint、scripts/check-docs.sh。无数据修改或 Provider 路径修改。风险是视觉节奏和真实内存需要设备测量。

## 验证与独立检查

主线程被一次连续操作占用，输入 2048 份每次增加一个三字节汉字的完整文本。旧实现在更新次数和累计字节断言均失败，实际发布 2048 次、累计 6294528 字节。改用单个待展示快照后，LANGOTRACE_STREAM_BENCHMARK=1 聚焦 85 项通过。--skip-build 复跑 CompanionStreamingStoreTests 与 CompanionOperationOwnershipTests 五轮，各 10 项通过，均仅发布两次，累计 6147 至 6327 字节。消费中的第一份可能在回调中途取出，测试仅约束合计不超过两份全文。此样本更新次数缩小 1024 倍，不代表墙钟耗时、内存或 App 整体加速。

第二项检查在第一次显示后再释放第二次输入，验证可见的渐进回复。最终成功文本故意与最后气泡不同，确保持久化展示取成功结果。SwiftFormat 和 SwiftLint 无告警。只改 Store 的展示队列，未改变 Provider、传输层、数据库或隐私协议。
