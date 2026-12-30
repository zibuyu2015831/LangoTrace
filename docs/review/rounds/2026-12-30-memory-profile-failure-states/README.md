# Memory 与 Learner Profile 写入失败状态专项审查

- 审查类型：专项审查
- 启动时间：2026-12-30
- 完成时间：2026-12-30
- 状态：Verified
- 代码快照：`8c157db`
- 触发原因：运行期对抗式审查发现 Memory review 与 Learner Profile 在 repository 写入失败后仍推进 UI，且 Learner Profile context 只在初始化时固定。

## 当前事实源

- `docs/plans/done/2026-12-30-bug-memory-and-profile-write-failure-states.md`
- `docs/architecture/002-system-map.md`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/MemoryReviewActions.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/LearnerProfileStore.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/LearnerProfileView.swift`
- `LangoTraceApp/AppEnvironment+Memory.swift`
- `LangoTraceApp/AppEnvironment+LearnerProfile.swift`

## 审查发现与处理

| ID | 级别 | 发现 | 处理 |
| --- | --- | --- | --- |
| MEMORY-PROFILE-01 | P1 | 复习 outcome / mastered 写入失败被吞掉，卡片仍推进 | actions 改为 `async throws`，Store 保留当前卡片和 pending mutation，失败显示重试，成功后才 advance |
| MEMORY-PROFILE-02 | P1 | profile add / delete / reset 写入失败被吞掉，draft 或 presentation 被伪装成成功 | actions 改为 `async throws`，Store 增加 failure / busy / pending mutation，失败保留上下文并支持重试 |
| MEMORY-PROFILE-03 | P1 | 同一语言空间的目标语言或等级变化后 profile 继续使用旧 context | Store 增加 `updateContext` 与 load generation，view 以 space / target language / level 作为 task identity |
| MEMORY-PROFILE-04 | P2 | 快速重复点击可能产生重复写入或乱序推进 | 两个 Store 增加 mutation busy barrier，第二个 mutation 在首个完成前直接忽略 |

## 验证记录

- TDD red：新失败测试在旧的非 throwing action seam 上编译失败，证明测试落点先于生产实现。
- 聚焦测试：`swift test --package-path Packages/LangoTraceUI --filter MemoryReviewSessionTests --filter LearnerProfileStoreTests`，15 tests 通过。
- UI package：`swift test --package-path Packages/LangoTraceUI`，673 tests / 103 suites 通过。
- changed-path SwiftLint 通过，保留既有 inclusive-language、multiple-closures 和 line-length warning。
- pinned SwiftFormat 0.64.8 全仓检查通过。
- 远程 CI run `52743658611`：所有 Package tests、XcodeGen、iPhone / iPad / macOS 构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace 全部通过。

## 剩余风险

1. Companion credential / history 读取错误仍需独立批次处理，当前计划明确不扩大范围。
2. Memory statistics 仍在 dashboard 派生读取失败时降级为空统计，复习主写入路径不会降级。
3. 本轮未运行真实设备 UI 或 Instruments，仍需后续人工验证长列表和多窗口场景。
