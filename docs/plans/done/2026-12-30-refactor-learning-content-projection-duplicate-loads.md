# 任务方案：学习内容 projection 重复读取收敛

状态：Verified
自审核状态：Reviewed
类型：refactor
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

用户已授权当前分支进行架构与性能评估、重构、分批提交、远程推送和对抗式验证。本方案处理三端主界面重复触发学习内容 projection 读取的问题。

## 现状与证据

`LearningContentStore` 在初始化时已经启动异步 `loadProjection`。Phone、iPad 和 macOS 主界面仍在 `.onAppear` 调用 `contentStore.ensureSeeded()`。生产 `GRDBLearningContentRepositoryBridge.ensureSeeded` 是 no-op，但 Store 随后无条件 `reload()`，因此每次页面重现都会取消并重启完整 projection 查询。`selectEntry` 在 projection 模式也会完整 reload，单次记录点击会重新读取 entries、rendering、practice、memory 和 readiness。

只读 UI 对抗式审计发现这两个路径会制造重复 SQLite read transaction 和 SwiftUI diff，且没有改变实际 seed 或 selection 数据的必要性。同步 repository fallback 仍需要保留 seed / repository selection 语义，不能用生产优化误伤测试和旧调用方。

## 目标

1. 三端主界面不再通过 `.onAppear` 触发 production projection reload。
2. `ensureSeeded()` 在 legacy synchronous repository 模式保持原有语义，projection 模式不再重复读取。
3. `selectEntry` 在 projection 模式只更新已加载的本地 selection，不发起完整 projection reload。
4. 用 TDD 锁定 projection loader 调用次数和 legacy fallback 行为。

## 非目标

- 不重做 `AppEnvironment.bootstrap()` 的同步数据库打开。
- 不改变 projection schema、repository SQL 或 selection 持久化协议。
- 不改变搜索 rebuild-on-open、Companion history 或 Memory 三次读取路径。
- 不移除旧 repository fallback，直到独立迁移完成。

## 方案自审核记录

审核日期：2026-12-30
审核方式：主会话调用图核验，结合 `ui_perf_adversarial` 只读审计

第一轮发现：

- P1：三端 `.onAppear` 在 production bridge no-op 后仍触发 Store reload，造成重复 projection 事务。
- P1：projection 模式点击记录会完整 reload，点击频繁时产生可避免的数据库和 diff 开销。
- P2：直接让 `ensureSeeded` 全局 no-op 会破坏 InMemory / legacy repository 的首次 seed 行为，因此只按 `loadProjection` seam 分支。

修订：保留同步 fallback 的 `ensureSeeded` 和 `selectEntry` reload 行为，只在 projection 模式跳过重复 reload。测试先覆盖 loader 次数，再改生产代码。

允许进入实现：是。

## TDD / 测试落点

先新增失败测试到 `Packages/LangoTraceUI/Tests/LangoTraceUITests/LearningContentStoreTests.swift`：

- projection `ensureSeeded` 不增加 loader 调用次数。
- projection `selectEntry` 不增加 loader 调用次数且 selection 更新到本地状态。
- legacy synchronous repository `ensureSeeded` 仍能创建 seed 内容。

聚焦命令：

```bash
swift test --package-path Packages/LangoTraceUI --filter LearningContentStoreTests
```

## 实施步骤

1. 在 UI 测试中加入可观察的 async projection loader counter，先确认旧实现失败。
2. 让 `ensureSeeded` 和 `selectEntry` 在 projection 模式跳过 `reload()`，同步 fallback 保持现有路径。
3. 删除 Phone / Pad / Mac 三端只用于重复触发 seed 的 `.onAppear` 调用。
4. 运行 UI 包聚焦测试、固定 SwiftFormat、SwiftLint changed-path 和 `git diff --check`。
5. 更新 UI 架构 spec、系统地图、专项 review 和 CI history，远程 CI 验证三端构建。

## 文档影响

完成后同步更新 `docs/spec/004-swiftui-architecture.md`、`docs/architecture/002-system-map.md`、`docs/review/INDEX.md`、专项 review round 和 `docs/development/003-ci-run-history.md`。不改变产品、隐私、同步或 ADR 边界。

## 剩余风险

- 真实设备上的首屏事务耗时和滚动帧率仍需 Instruments 或人工验证。
- projection action 仍由 `LearningContentStore` 负责写后 reload，创建、删除、编辑等 mutation 不在本轮移除刷新。
- `AppEnvironment.bootstrap()` 的同步数据库打开仍需独立方案。

## 实施记录

- TDD red：新增 projection loader counter 测试后，旧 `ensureSeeded` 和 `selectEntry` 均产生第二次 loader 调用。
- 代码提交：`7cb363c perf(ui): avoid duplicate learning projection loads`。
- 聚焦测试：`swift test --package-path Packages/LangoTraceUI --filter LearningContentStoreTests`，24 tests 通过。
- UI package 全量：659 tests / 102 suites 通过。
- 固定 SwiftFormat 0.64.8 lint 和 `git diff --check` 通过。
- GitHub Actions `52685539605` 全绿，覆盖全部 Package 测试、XcodeGen、iPhone / iPad / macOS 构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace。
