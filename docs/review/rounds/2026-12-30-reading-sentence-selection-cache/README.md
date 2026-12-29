# 阅读句子选择上下文专项审查

- 审查类型：专项审查
- 启动时间：2026-12-30
- 完成时间：2026-12-30
- 状态：Verified
- 代码快照：`9a10b8b`
- 触发原因：阅读 Markdown renderer 已经得到一个 block 的句子数组，但每个句子的选择上下文又重复调用 `segmentSentences`，长段落会形成重复扫描。

## 当前事实源

- `docs/plans/done/2026-12-30-refactor-reading-sentence-selection-cache.md`
- `docs/architecture/002-system-map.md`
- `Packages/LangoTraceCore/Sources/LangoTraceCore/ReadingTextSegmentation.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingMarkdownBlockRenderer.swift`

## 审查发现与处理

| ID | 级别 | 发现 | 处理 |
| --- | --- | --- | --- |
| READ-01 | P1 | 同一 block 的 N 个句子分别重新枚举整段文本，渲染开销随句子数重复增长 | 新增可选 `precomputedSentences`，renderer 传入同一批 segment，默认未传入时保留兼容路径 |
| READ-02 | P2 | 使用全局缓存会引入 document、content revision 和 structure version 失效风险 | 不引入持久缓存，复用范围限制在一次 block render 调用 |
| READ-03 | P2 | 复用句子数组可能改变前后句上下文 | Core 测试锁定第二句的 previous sentence 和末句的 next sentence 结果 |

## 验证记录

- TDD red：新测试在生产 API 尚未增加时因 `precomputedSentences` 参数不存在而编译失败。
- `swift test --package-path Packages/LangoTraceCore --disable-sandbox --filter ReadingTextSegmentationTests` 通过，8 tests。
- `swift test --package-path Packages/LangoTraceUI --disable-sandbox --filter Reading` 通过，106 tests / 21 suites。
- `swift test --package-path Packages/LangoTraceCore --disable-sandbox` 通过，283 tests / 46 suites。
- `swift test --package-path Packages/LangoTraceUI --disable-sandbox` 通过，643 tests / 101 suites。
- SwiftLint 通过，0 serious findings，仓库 warning 总数为 526。
- 文档检查和 macOS build 作为提交收口验证执行。
- 远程 `Build & Test` workflow run `52621668283` 已在 `2c1bf69` 上手动触发，macOS runner 排队约 15 分钟后被 GitHub 以 `cancelled` 结束，未获得 runner，也没有执行测试 job。上一轮容量失败记录保留在 `docs/review/rounds/2026-12-30-ci-runner-capacity/README.md`。

## 剩余风险

1. 句子分割本身仍是同步 CPU 工作，超长文档仍依赖既有 detached render 和 generation token 策略。
2. 其他调用方若不传预计算数组，会继续使用兼容分割路径。
3. 本轮没有引入性能基准测试或 Instruments 采样，收益由调用图和复用测试锁定，真实长文档曲线仍需后续设备验证。
