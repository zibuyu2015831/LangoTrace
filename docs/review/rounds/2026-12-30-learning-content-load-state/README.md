# 文档审查：学习内容首屏加载状态与错误边界

审查类型：专项审查
日期：2026-12-30
代码快照：daf0b32
状态：Verified
当前事实源：`docs/plans/done/2026-12-30-feature-learning-content-load-state.md`、`docs/architecture/002-system-map.md`、`docs/spec/004-swiftui-architecture.md`
后续覆盖记录：none
可作为依据：Yes

## 1. 触发原因

异步 `LearningContentProjectionReader` 已经把首屏读取移出主 actor，但空的 `entries` 同时代表加载中、读取失败和真实没有记录。该边界会让用户把本地读取延迟误认为没有内容，也缺少失败后的本地重试入口。

## 2. 发现与处理

| 编号 | 严重度 | 发现 | 处理 |
| --- | --- | --- | --- |
| LOAD-01 | P1 | 首屏无法区分 loading、failed 和 empty | `LearningContentStore.loadState` 暴露 `loading / ready / failed`，平台根视图共享 overlay，只在没有旧 snapshot 时覆盖空页面 |
| LOAD-02 | P1 | projection 失败没有可恢复操作 | Store 提供 `retryLoading()`，View 只接收 action，不解析数据库错误 |
| LOAD-03 | P1 | 后台刷新失败可能清空用户正在查看的内容 | 失败时保留旧 entries、rendering 和 practice 快照，有旧内容时保持 ready |
| LOAD-04 | P2 | 同步兼容路径可能闪烁 loading | 没有 projection loader 的 Store 直接进入 ready |
| LOAD-05 | P2 | 新状态文案可能随界面语言缺失 | loading、failed 和 retry 文案纳入八种 interface language 的 String Catalog 覆盖测试 |

## 3. 验证结果

已通过：

- `swift test --package-path Packages/LangoTraceUI --disable-sandbox --filter 'LearningContentStoreTests|LaunchRecoveryPresentationTests'`，28 tests / 2 suites。
- `swift test --package-path Packages/LangoTraceUI --disable-sandbox`，643 tests / 101 suites。
- `xcodebuild test -project LangoTrace.xcodeproj -scheme LangoTrace-macOS -destination 'platform=macOS' -only-testing:LangoTraceAppTests/PhotoDisplayImageLoaderTests CODE_SIGNING_ALLOWED=NO`，构建并通过 3 个宿主 App XCTest。
- `swiftlint lint --config .swiftlint.yml`，0 个 serious violation，剩余 warning 是既有基线问题。
- `scripts/check-docs.sh` 和 `git diff --check` 在收口前后分别通过。

远程 `Build & Test` 运行 `52610230367` 已通过所有包测试、XcodeGen、iPhone / iPad / macOS 构建和宿主 AppTests，随后只在 SwiftLint serious 阶段失败。局部 lint 收口后重新触发的 `52613290736` 在等待约 15 分钟后因 macOS runner 容量限制未获取 runner 而结束，未把它写成通过。

## 4. 剩余风险

- overlay 只描述学习内容 projection，不替代同步写入、Provider 请求或权限错误反馈。
- Store 的 transient selection 在跨 Store 重建时仍按当前 reader 语义恢复。
- 真实 iOS / iPadOS 动画和可访问性仍需要设备或 CI 验收。
