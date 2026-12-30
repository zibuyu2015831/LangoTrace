# 阅读解释缓存一致性专项审查

- 审查类型：专项审查
- 启动时间：2026-12-30
- 完成时间：2026-12-30
- 状态：Verified
- 代码快照：`d15137a`
- 触发原因：对抗式审查发现阅读解释缓存存在旧写入晚于删除、慢速回填清空 fresh explanation，以及 band 评估跨文档回写三个并发一致性问题。

## 当前事实源

- `docs/plans/done/2026-12-30-bug-reading-cache-order-and-band-staleness.md`
- `docs/architecture/002-system-map.md`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingDocumentStore.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingDocumentStore+Cache.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/Reading/ReadingDocumentStoreCacheConsistencyTests.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/Reading/DeriveBandSourceTests.swift`

## 审查发现与处理

| ID | 级别 | 发现 | 处理 |
| --- | --- | --- | --- |
| READ-CACHE-01 | P1 | `completeExplanation` 与 `regenerateExplanation` 原本创建独立 fire-and-forget task，旧 insert 可能晚于 delete 完成，重新生成后的旧缓存可能复活 | `ReadingDocumentStore` 增加串行 persistence chain，insert / delete 严格按调用顺序消费，单次派生缓存写失败不会阻塞后续操作 |
| READ-CACHE-02 | P1 | 慢速 `loadCacheForDocument` 完成后直接重置 `explanationCache`，可能清掉用户刚完成的新解释并造成重复 AI 请求 | cache load 改为 `formUnion` sentence IDs，保留当前文档内存 cache。文档切换仍由既有 replace 清空并通过 document / revision guard 丢弃旧回填 |
| READ-CACHE-03 | P1 | band source await 期间文档、空间或静态等级变化时，旧 band 结果仍可覆盖当前解释模式 | await 后验证 generation、documentID、spaceID、target language、proficiency code 和 manual override |
| READ-CACHE-04 | P2 | 多个 band evaluation 可在同一文档并发完成，当前 store 没有额外的 evaluation task deduplication | 本轮保留一次 document-open 触发约束，generation guard 保护上下文；若未来页面重复触发评估，应增加单任务复用或 cancellation seam |

## 验证记录

- TDD red：新增 cache ordering、slow cache load 和 stale band tests 后，旧实现分别出现顺序断言失败和 fresh cache 被清空。
- 聚焦测试：`swift test --package-path Packages/LangoTraceUI --filter ReadingCacheConsistencyTests --filter ReadingDocumentStoreExplanationCacheTests --filter DeriveBandSourceTests`，14 tests 通过。
- UI package：`swift test --package-path Packages/LangoTraceUI`，667 tests / 103 suites 通过。
- SwiftLint changed-path 检查通过，保留一个既有的长类型名称 warning。
- `git diff --check` 通过。
- 远程 CI run `52731074531` 在 Package 测试、三端构建、macOS AppTests、Python tooling 和 SwiftLint 均通过后，SwiftFormat 发现两处新规则问题。已由 `d15137a` 修正并重新触发 run `52732657535`，后续重跑因 GitHub macOS runner 容量限制取消。
- 后续代码快照 `8c157db` 的远程 CI run `52743658611` 已完整通过，覆盖所有 Package tests、三端构建、macOS AppTests、SwiftLint、SwiftFormat、docs 和 whitespace，包含本轮阅读实现且未改动其行为。

## 收口说明

针对 `d15137a` 的直接重跑曾受 GitHub macOS runner 容量限制取消。后续 `8c157db` 完整 CI 已通过，因此阅读实现的跨平台编译、AppTests、formatter 和文档门禁均有最终绿色证据。

## 剩余风险

1. repository 单次写入不可取消时，串行 chain 不能中止正在执行的写入，只能阻止后继操作并发进入。
2. cache persistence failure 仍是静默 best-effort，解释结果不受影响，但下一次打开可能缺少缓存命中。
3. Memory review 写入失败仍可能推进 UI，Learner Profile 写入失败仍缺少错误态，Companion credential / history 读取错误仍需后续收敛。本轮未扩大范围，见后续审查 findings。
4. 真实设备上的超长解释缓存和 band source latency 尚未用 Instruments 采样。
