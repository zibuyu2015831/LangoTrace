# 任务方案：阅读解释缓存写入顺序与能力分层过期保护

状态：Done
自审核状态：Reviewed
类型：bug
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

用户已授权当前分支进行架构与性能评估、重构、分批提交、远程推送和对抗式验证。本方案属于阅读页面的并发一致性与过期状态修复，直接进入实现。

## 需求或 bug 描述

阅读解释缓存写入目前由多个独立的 fire-and-forget `Task` 执行。重新生成时，旧结果的插入、删除和新结果插入没有顺序约束，旧插入可能在删除之后完成，从而让已删除的旧结果重新出现在 SQLite 中。缓存写入错误也没有稳定的串行边界。

阅读文档打开时，能力分层评估会挂起等待异步 band source。等待期间如果文档、语言空间或解释层级上下文变化，旧评估结果仍可能覆盖当前文档的解释模式。缓存回填也会在慢速读取结束后直接清空内存缓存，导致用户刚看到的新解释被回填任务抹掉。

## 复现方式

1. 让 `ReadingExplanationCacheRepository.insert` 在收到旧解释后暂停。
2. 在暂停期间执行 `regenerateExplanation()`，再完成新解释请求。
3. 释放旧插入，观察删除和新插入的执行顺序。旧实现允许旧插入晚于删除完成。
4. 启动 `evaluateBandForDocumentOpen()`，在 band source 暂停期间替换文档或切换语言空间，释放旧结果。旧实现会把旧文档的 band mode 写入新文档。

## 预期行为

- 缓存持久化操作按调用顺序串行执行，重新生成保证旧删除发生在新插入之前。
- 缓存持久化失败不会阻塞当前解释结果展示，也不会破坏后续排队操作。
- 异步 band 评估只允许回写仍属于同一文档、语言空间、目标语言、静态水平和 generation 的结果。

## 现状与根因

`ReadingDocumentStore.completeExplanation` 和 `regenerateExplanation` 分别创建独立 `Task`，没有共享 writer queue 或 last-write-wins 令牌。`evaluateBandForDocumentOpen` 只在 await 前检查 `userDidOverrideMode`，await 后缺少上下文和 generation guard。

置信度：98%

置信度依据：当前生产代码、已有缓存测试注释和只读运行期审查均直接显示这两处异步边界。

备选原因：GRDB 的 `onConflict: replace` 会让部分旧写入被覆盖，但无法保证删除和新插入的时间顺序，也不能解决旧 band 结果改写 UI 状态的问题。

## 目标与范围

1. 在 UI store 内建立轻量串行 cache write chain，保持现有 Repository 协议不变。
2. 让缓存写入失败继续保持 best-effort，后续写入仍按顺序执行。
3. 为 band 评估增加 generation 和上下文快照检查。
4. 让慢速缓存回填只合并当前文档缺失的派生状态，不覆盖刚完成的新解释。
5. 增加缓存操作顺序、缓存回填和 stale band regression tests。已完成。

## 非目标

- 不修改 reading explanation cache schema 或 SQLite 唯一性。
- 不改变解释请求、Prompt、Provider 或隐私边界。
- 不在本轮引入新的可见错误 UI。缓存是派生加速数据，解释结果仍可正常展示。
- 不把所有 ReadingDocumentStore 后台任务重写为统一调度器。其他任务继续沿用已有 token guard，本轮只修复已确认的两个边界。

## 来源与约束映射

- `docs/spec/004-swiftui-architecture.md`：UI 状态异步任务必须有明确生命周期和 stale result guard。
- `docs/spec/007-data-storage-migration-export-and-attachments.md`：解释缓存属于可重建派生数据，写入失败不能损坏主数据。
- `docs/review/health-ledger.md`：本轮运行期对抗审查发现阅读缓存写入竞态与 band stale result 风险。

## 严格方案自审核记录

审核日期：2026-12-30
审核方式：主会话自审核，基于 `/root/remaining_runtime_audit` 只读审查结果与当前代码核验
审核轮次：第一轮、第二轮

发现摘要：

- P1：独立 fire-and-forget cache tasks 允许旧 insert 晚于 regenerate delete，可能恢复已删除缓存并污染下一次读取。
- P1：band await 完成后没有 generation、文档、空间、目标语言和静态水平的上下文检查。
- P1：cache load 完成后无条件清空 explanationCache，慢速回填可能抹掉刚完成的新解释。
- P2：缓存写入错误仍不可见，但缓存属于可重建派生数据，保持 best-effort 可接受。

写回修改：

- 范围收窄到 cache write ordering、cache load merge 和 band stale guard，不改 Repository schema。
- 明确串行链只保证调用顺序，不宣称底层 repository 可取消。
- TDD 覆盖旧插入、删除、新插入的执行顺序、慢速 cache load 不覆盖 fresh result，以及文档替换期间的旧 band 结果丢弃。
- 聚焦验证限定为 LangoTraceUI package 测试，完整验证交给远程 CI。

仍需用户确认的问题：无。当前用户授权覆盖该架构与性能修复。

是否允许进入实现：是。

## TDD / 测试落点

先在 `Packages/LangoTraceUI/Tests/LangoTraceUITests/Reading/ReadingDocumentStoreExplanationCacheTests.swift` 增加 `cacheWritesRemainOrderedAcrossRegenerate` 和 `slowCacheLoadDoesNotEraseFreshExplanation`。测试使用 actor repository gate 记录 `insert(old) -> delete(old) -> insert(new)`，旧实现应出现删除先于旧插入或新插入先于删除。

在 `Packages/LangoTraceUI/Tests/LangoTraceUITests/Reading/DeriveBandSourceTests.swift` 增加 `staleBandResultIsDiscardedAfterDocumentReplacement`。测试让 band source 挂起，替换文档后释放旧 band 结果，断言新文档 mode 保持 seed mode。

聚焦验证：

```sh
swift test --package-path Packages/LangoTraceUI --filter ReadingDocumentStoreExplanationCacheTests
swift test --package-path Packages/LangoTraceUI --filter DeriveBandSourceTests
```

完整验证：远程 GitHub Actions `Build & Test`。

## 实施方案

1. 在 `ReadingDocumentStore` 增加串行 cache write chain，统一排队 insert / delete，任务失败后继续消费后继操作。已完成。
2. 将 `completeExplanation` 和 `regenerateExplanation` 接入该 chain。已完成。
3. 让 `loadCacheForDocument` 合并 explained sentence IDs，并保留当前内存 explanation cache。已完成。
4. 在 `evaluateBandForDocumentOpen` 捕获 generation、documentID、spaceID、target language 和 static proficiency，await 后全部核验。已完成。
4. 运行先失败测试、聚焦测试、SwiftFormat、SwiftLint 和远程 CI。
5. 更新架构系统地图、review health ledger、专项 review round，归档方案并推送。

## 文档影响检查

代码改变了 UI store 的异步一致性和派生缓存写入顺序，需要更新 `docs/architecture/002-system-map.md` 的 Reading UI async boundaries，并在 `docs/review/INDEX.md` 新增专项 round。无需更新产品、ADR 或 schema spec。

## 实施记录

- 代码提交：`ddc8230`。
- SwiftFormat 修复提交：`d65133f`、`d15137a`。
- 文档和 review 收口提交：`94678f8`、`5f1d2c2`。
- 本机聚焦测试：14 tests 通过。
- 本机 LangoTraceUI 全量测试：667 tests / 103 suites 通过。
- 本机 pinned SwiftFormat 0.64.8 全仓 lint：0 files require formatting。
- 远程 `52731074531` 的 Package 测试、三端构建、macOS AppTests、Python tooling 和 SwiftLint 已通过，后续只在 SwiftFormat 发现两处格式问题。修复后 `52732657535` 和 `52738271432` 均因 macOS runner 容量排队约 15 分钟后取消，未执行新步骤。

## 完成标准

- cache write ordering test 通过，旧 insert、delete、新 insert 严格按调用顺序执行。
- stale band test 通过，旧文档结果不能覆盖新文档 mode。
- LangoTraceUI 聚焦测试通过，SwiftFormat / SwiftLint 和远程 CI 通过。
- 方案移至 `docs/plans/done/`，review round 为 Verified，工作区干净且远程分支同步。完整远程重跑受平台 runner 容量限制，已保留取消记录。

## 剩余风险

- Repository 本身不可取消时，store 只能保证顺序，不能强制中止正在执行的单次写入。
- 缓存持久化失败仍是静默 best-effort，解释结果不受影响，但下一次打开可能缺少缓存命中。
- band source 自身若返回错误，现有行为仍保留静态 seed mode。
