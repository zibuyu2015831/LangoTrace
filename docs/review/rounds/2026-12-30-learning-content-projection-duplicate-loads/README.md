# 学习内容 Projection 重复读取专项审查

- 审查类型：专项审查
- 启动时间：2026-12-30
- 完成时间：2026-12-30
- 状态：Verified
- 代码快照：`7cb363c`
- 触发原因：三端主界面在 Store 初始化 projection loader 后仍通过 `.onAppear` 调用 `ensureSeeded`，并且点击记录会触发完整 projection reload。

## 当前事实源

- `docs/plans/done/2026-12-30-refactor-learning-content-projection-duplicate-loads.md`
- `docs/spec/004-swiftui-architecture.md`
- `docs/architecture/002-system-map.md`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/LearningContentStore.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/PhoneMainView.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/PadMainView.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/MacMainView.swift`

## 审查发现与处理

| ID | 级别 | 发现 | 处理 |
| --- | --- | --- | --- |
| P1-LEARNING-PROJECTION-ONAPPEAR | P1 | production bridge 的 `ensureSeeded` 虽然 no-op，Store 仍无条件 reload | 三端移除只用于重复触发 seed 的 `.onAppear`，projection `ensureSeeded` 保持 no-op |
| P1-LEARNING-PROJECTION-SELECTION | P1 | 每次记录点击都会重新读取完整 entries、rendering、practice、memory 和 readiness projection | projection 模式只更新已加载 snapshot 的本地 `selectedEntry`，legacy repository 模式保持原刷新路径 |
| P2-LEARNING-FALLBACK | P2 | 统一把 seed 入口改为 no-op 会破坏 InMemory / 同步 fallback | 按 `loadProjection == nil` 分支，保留同步 fallback 的 seed 和 selection 行为 |

## 验证记录

- TDD red：projection loader counter 测试先于生产修改运行，旧实现的两个测试都因调用次数为 2 失败。
- TDD green：`swift test --package-path Packages/LangoTraceUI --filter LearningContentStoreTests`，24 tests 通过。
- UI package 全量：659 tests / 102 suites 通过。
- 固定 SwiftFormat 0.64.8 lint 和 `git diff --check` 通过。
- GitHub Actions `52685539605` 全绿，覆盖 Package 测试、三端构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace。

## 剩余风险

1. 真实设备首屏事务耗时、页面重现耗时和滚动帧率仍需 Instruments 或人工验证。
2. 创建、删除、编辑和显式 retry 仍按写后 reload 契约运行，本轮只移除无变化的 seed / selection reload。
3. `AppEnvironment.bootstrap()` 的同步数据库打开和 migration 仍是独立高影响问题，详见 `docs/architecture/notes/2026-12-30-launch-bootstrap-main-actor-notes.md`。
