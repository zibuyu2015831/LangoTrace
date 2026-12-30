# 启动语言空间恢复移出主 actor 专项审查

- 审查类型：专项审查
- 启动时间：2026-12-30
- 完成时间：2026-12-30
- 状态：Verified
- 代码快照：`2148806`
- 触发原因：root `.task` 直接执行同步语言空间 repository 读取，恢复期间会阻塞 MainActor。

## 当前事实源

- `docs/plans/done/2026-12-30-refactor-launch-restore-off-main-actor.md`
- `docs/architecture/notes/2026-12-30-launch-bootstrap-main-actor-notes.md`
- `docs/architecture/002-system-map.md`
- `LangoTraceApp/AppEnvironment.swift`
- `LangoTraceApp/LangoTraceApp.swift`
- `LangoTraceAppTests/AppSessionStateTests.swift`

## 审查发现与处理

| ID | 级别 | 发现 | 处理 |
| --- | --- | --- | --- |
| P1-LAUNCH-RESTORE | P1 | `currentLanguageSpace` 和 active list 在 MainActor 同步读取 | 新增 `restoreLanguageSpaceAsync()`，repository 创建和恢复查询放入 utility detached task |
| P1-LAUNCH-CANCEL | P1 | 取消或同步编辑可能被旧恢复结果覆盖 | generation 检查、取消检查和同步 mutation invalidation 丢弃旧 snapshot |
| P2-LAUNCH-COMPAT | P2 | 删除同步 API 会扩大行为变更 | 保留同步 restore 和编辑动作 API，生产启动与 retry 改用 async API |

## 验证记录

- `AppSessionStateTests` 12 tests 通过，覆盖 off-main repository read、failure、cancel 和同步回归。
- 远程完整 CI：GitHub Actions `52672628936` 全绿，覆盖全部 Package 测试、XcodeGen、iPhone / iPad / macOS 构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace。

## 剩余风险

1. `AppEnvironment.bootstrap()` 首次数据库打开和 v1–v34 migration 仍在 App 初始化同步路径，完整异步 environment graph 是后续独立架构任务。
2. detached task 取消后底层数据库读取可能自然完成，generation 只保证结果不会提交到 UI。
