# 任务方案：复用阅读句子分割结果

状态：User Approved
自审核状态：Reviewed
类型：refactor
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

用户已授权当前分支进行架构和性能综合优化、重构、分批提交、远程推送和对抗式验证。本方案收敛阅读渲染中重复句子分割，不改变选择上下文的内容和 source anchor 语义。

## 需求与现状

`ReadingMarkdownBlockRenderer.sentencePresentations` 已经为一个 block 生成完整的 `ReadingSentenceSegment` 数组，但随后每个句子调用 `ReadingTextSegmenter.makeSentenceSelectionContext` 时又对同一段落调用 `segmentSentences`。长段落和多句内容会重复执行 NSString sentence enumeration，形成 O(句子数 × 段落长度) 的渲染开销。

## 目标

- 允许 `makeSentenceSelectionContext` 接收调用方已经生成的句子数组。
- 渲染路径复用同一数组，避免每个句子重复分割。
- 保持未提供预计算数组时的兼容行为。
- 通过测试锁定前后句推导仍来自同一段落句子序列。

## 非目标

- 不改变句子分割规则、字符偏移、上下文模式或 source anchor hash。
- 不修改阅读数据库、AI 请求、选择 UI 或文档格式。
- 不引入全局缓存，避免跨文档和 content revision 的失效问题。

## 严格方案自审核记录

审核日期：2026-12-30
审核方式：主会话自审核，结合既有阅读渲染实现和性能遗留记录

发现与修订：

- P1：长期缓存可能跨文档或 content revision 复用错误句子。修订为只在同一次 render 调用中传递局部数组，不新增持久缓存。
- P2：直接移除旧参数会破坏已有测试和外部调用。修订为新增可选 `precomputedSentences` 参数，缺省时继续走原有分割路径。
- P2：选择上下文可能因数组来源不同改变前后句。修订为测试使用 renderer 同源的句子数组并锁定前后句结果。

是否允许进入实现：是。用户的综合优化授权覆盖本方案。

## TDD / 测试落点

先新增 Core `ReadingTextSegmentationTests` 失败用例，要求传入预计算句子数组后正确生成前后句上下文。生产代码随后新增可选参数并由 UI renderer 传入。

## 验证命令

```bash
swift test --package-path Packages/LangoTraceCore --disable-sandbox --filter ReadingTextSegmentationTests
swift test --package-path Packages/LangoTraceUI --disable-sandbox --filter Reading
swift test --package-path Packages/LangoTraceCore --disable-sandbox
swift test --package-path Packages/LangoTraceUI --disable-sandbox
scripts/check-docs.sh
git diff --check
```

## 文档影响检查

完成后更新 `docs/architecture/002-system-map.md` 的阅读渲染事实，新增专项 review round，并将本方案移入 `docs/plans/done/`。

## 完成标准

- Renderer 对同一 block 只调用一次 `segmentSentences`。
- 预计算句子数组路径和兼容路径测试通过。
- Core、UI 聚焦和全量测试通过，文档检查通过。

## 剩余风险

- 句子分割本身仍是同步 CPU 工作，超长文档的 detached render 调度策略保持现状。
- 其他非 renderer 调用方若不传预计算数组，仍会使用兼容分割路径。
