# 2026-12-30 启动取消与重试串行化专项审查

状态：Verified
审查日期：2026-12-30
代码快照：`c2b5a5c`
关联方案：`docs/plans/done/2026-12-30-bug-bootstrap-cancellation-serialization.md`

## 审查范围

- `AppBootstrapState` 的取消、retry、重复 retry 和 stale generation。
- detached database opener 的生命周期与 SQLite open / migration 并发边界。
- preopened database graph 的自定义 database URL 传递。
- App bootstrap 单元测试与文档事实源。

## 发现与处理

| Finding | 级别 | 处理 |
| --- | --- | --- |
| 取消外层 task 不会自动停止 detached opener，立即 retry 可能重叠打开 SQLite | P1 | 保存并取消 opener task，retry 先等待旧 bootstrap task 结束，旧 generation 不能发布结果 |
| 重复 retry 可能在 MainActor await 重入后创建多个 successor | P1 | 增加 start request ID，只有最新请求可以清理旧引用和启动 successor |
| preopened graph 丢失自定义数据库 URL，settings usage 可能回退默认路径 | P2 | `AppEnvironment.bootstrap(preopenedDatabase:databaseURL:)` 保留并传递 URL |
| 旧 fallback 的 deleted library action 仍是有限兼容路径 | P2 | 生产 AppEnvironment 使用真实 deleted cursor，fallback 作为历史注入契约保留，后续可独立收敛 |

## TDD 与验证

- 先失败测试：旧实现中 `testCancelThenRetrySerializesDatabaseOpeners` 观察到两个 opener 同时进入 gate，`startedBeforeRelease` 和 `maximumActiveCount` 均为 2。
- 通过测试：同一测试覆盖取消后 retry、重复 retry、旧任务释放和最终 ready 状态。
- `AppEnvironmentBootstrapTests` 新增自定义 database URL usage projection 回归。
- 聚焦命令：

  ```sh
  xcodebuild -project LangoTrace.xcodeproj -scheme LangoTrace-macOS \
    -destination 'platform=macOS' \
    -only-testing:LangoTraceAppTests/AppBootstrapStateTests \
    -only-testing:LangoTraceAppTests/AppEnvironmentBootstrapTests \
    test CODE_SIGNING_ALLOWED=NO
  ```

- 结果：11 tests 通过。
- `scripts/check-docs.sh` 和 `git diff --check` 通过。
- GitHub Actions `52694246044`、`52696349315` 在 macOS runner 队列约 15 分钟后取消，均未执行任何 job step。`52698521776` 发现两处 SwiftFormat `redundantSelf`，由 `c2b5a5c` 修复。`52701556323` 对 `c2b5a5c` 全绿，覆盖全部 Package 测试、XcodeGen、三端构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace。

## 文档影响

已更新 `docs/architecture/002-system-map.md`、`docs/architecture/notes/2026-12-30-launch-bootstrap-main-actor-notes.md`、`docs/spec/004-swiftui-architecture.md`、`docs/review/INDEX.md`、`docs/development/003-ci-run-history.md` 和任务方案。

## 剩余风险

- 底层 SQLite 打开或 migration 若忽略取消，UI 可以先回到 idle，但 retry 会等待旧操作完成。
- 完整 action graph 仍在 MainActor，真实设备冷启动和 graph assembly 仍需要 Instruments 观测。
