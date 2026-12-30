# 任务方案：阻止阅读解释缓存旧选择回写

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

用户已授权当前分支进行架构和性能审查、重构、分批提交、远程推送与对抗式测试。本方案处理阅读解释缓存的状态一致性，不改变解释内容、Provider 隐私边界或缓存 schema。

## 需求与现状

对抗式 UI 审查发现，`ReadingDocumentStore.showOverlappingExplainedSentenceResult()` 启动异步 `lookupBySentenceID` 后，只有文档 ID 和 content revision 校验。用户在同一文档内切换到另一个句子时，`selectSelection` 会使旧任务失效，但缓存回填没有检查 Store generation，旧句子的结果仍可能覆盖新选择。

问题等级为 P1-READING-CACHE-STALE-SELECTION，影响解释结果、缓存来源标记和下一次操作的语义一致性。

## 目标

1. 在缓存回填完成前绑定当前 Store generation、document ID 和 space ID。
2. 选择切换、文档切换、语言上下文变化后丢弃旧缓存结果。
3. 用 actor gate 测试锁定同一文档内的选择切换时序。

## 非目标

- 不改变缓存表、TTL、prune 或 repository 协议。
- 不取消新的选择请求，不改变 AI 解释请求的已有 generation 语义。
- 不改变缓存命中和重新生成的产品交互。

## 来源 finding 与 work item

- `2026-12-30` UI async audit → `P1-READING-CACHE-STALE-SELECTION` → 缓存异步回填增加 generation guard。

## 约束映射与验证路径

- `docs/spec/004-swiftui-architecture.md` 要求异步 Store 任务通过 generation token 丢弃过期结果。
- `docs/spec/009-testing-and-verification.md` 要求 UI 状态机行为落在 `Packages/LangoTraceUI/Tests`。

## 涉及代码和文档

- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingDocumentStore+Cache.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/Reading/ReadingDocumentStoreExplanationCacheTests.swift`
- `docs/architecture/002-system-map.md`
- `docs/review/rounds/2026-12-30-reading-cache-stale-selection/README.md`

## 实施方案

1. 先加入 gated `lookupBySentenceID` 测试，让同一文档切换句子后旧结果可复现。
2. 回填任务捕获启动时 generation、document ID 和 space ID，await 后通过 `isCurrent` 校验再修改 `explanationResult`、`explanationSource` 和 `explanationCache`。
3. 运行 UI 聚焦与全量测试、SwiftFormat、SwiftLint、文档检查和远程完整 CI。

## 严格方案自审核记录

审核日期：2026-12-30
审核方式：UI async audit 只读 finding + 主会话时序测试核验
审核轮次：双轮

第一轮问题与修订：

- P1：只校验 document ID 无法保护同一文档内的句子切换。修订为复用 Store generation。
- P2：测试若没有受控 await 时序，可能只验证偶然调度。修订为 actor gate，先确认 lookup 已挂起，再切换选择并释放旧结果。

第二轮落地检查：

- `selectSelection` 已有 `invalidateInFlightWork()`，旧缓存任务可直接依赖当前 generation。
- 生产回填只在 guard 通过后写入结果和缓存，不新增副作用。
- 无 schema、网络、权限、Keychain 或隐私边界变化。

是否允许进入实现：是。用户综合优化授权覆盖本方案。

## TDD / 测试落点

- UI：`ReadingDocumentStoreExplanationCacheTests.selectionSwitchMidCacheLookupDiscardsStaleResult`。
- TDD red：旧实现先通过编译但在受控旧 lookup 释放后错误写入旧结果。
- TDD green：新增 generation guard 后该测试与现有缓存测试通过。

聚焦验证：

```bash
swift test --package-path Packages/LangoTraceUI --disable-sandbox --filter ReadingDocumentStoreExplanationCacheTests
```

完整验证：

```bash
swift test --package-path Packages/LangoTraceUI --disable-sandbox
swiftformat --lint . --exclude .build,build,DerivedData,LangoTrace.xcodeproj --cache ignore
swiftlint --no-cache
scripts/check-docs.sh
git diff --check
```

## 文档影响检查

更新 system map 的阅读异步缓存事实，并创建专项 review round。产品主参考、ADR、数据 schema 和隐私规范不需要改变。

## 完成标准

- 同一文档内切换选择时，旧缓存回填不会修改当前结果或缓存。
- UI 聚焦和全量测试、远程 CI、格式化、lint 和文档检查通过。
- 代码、system map、review round 和任务方案同步，方案移入 `docs/plans/done/`。

## 剩余风险

- 缓存查询仍可能在用户快速连续操作时产生多个被取消的 repository read，后续可独立评估任务去重。
- 本轮只覆盖解释缓存，不改变 TTS 或 AI 请求已有的 generation guard。


## 实施记录

- 新增 actor gate 的同文档选择切换回归，先复现旧 lookup 在释放后写回第一句结果的错误。
- `showOverlappingExplainedSentenceResult` 捕获 generation、document ID 和 space ID，并在 await 后通过 `isCurrent` 再写状态。
- 本地验证：缓存聚焦 8 tests / 1 suite，UI 全量 647 tests / 101 suites，SwiftFormat 0 个变更文件需要格式化，SwiftLint 仅既有 warning。
- 远程 CI：`52655760832` 在 `776428f` 完整通过。

## 实施后复核

- 选择切换仍沿用既有 `invalidateInFlightWork()`，没有引入第二套取消状态。
- 旧 lookup 的 repository 读取可能继续完成，但结果不会触碰当前 Store。
- 本轮未改变缓存 schema、网络请求、权限或隐私边界。
