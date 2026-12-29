# 任务方案：学习内容首屏加载状态与错误边界

状态：User Approved
自审核状态：Reviewed
类型：feature
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

用户已明确授权当前分支进行全面架构、性能和交互优化。本方案承接 `2026-12-30-learning-content-projection` 及其 hardening review，修复异步 projection 首屏无法区分 loading、empty 和 failed 的交互缺口。

## 需求与现状

`LearningContentStore` 已通过异步 projection loader 批量加载学习内容，但当前 `entries` 初始为空，Phone / iPad / macOS 页面会立即呈现空数据态。加载失败时也没有可测试的 UI 状态和重试入口。该行为违反 `docs/spec/004-swiftui-architecture.md` 的错误与加载状态边界，容易让用户把数据库加载延迟误认为“没有记录”。

## 目标

- 在 Store 暴露可测试的 `loading / ready / failed` 状态。
- 异步 projection 初始加载和刷新期间保留旧 snapshot。只有空 snapshot 时才在平台根视图展示 loading 或 failed overlay。
- failed 状态提供本地重试 action，避免把底层错误字符串直接暴露给 View。
- 无 projection loader 的同步兼容测试路径立即进入 ready。
- 不改变三端内部页面路由、数据语义或空记录文案。

## 非目标

- 不改变 DatabasePool、导出、照片缩略图或 projection SQL。
- 不引入全局错误总线，不把 SQLite 错误字符串传到 SwiftUI。
- 不在有旧 snapshot 时遮挡用户，后台刷新失败只保留旧内容并记录状态。

## 证据与约束映射

- `docs/spec/004-swiftui-architecture.md` §4.7 要求异步能力保留 loading、success、failed、cancelled 状态边界。
- `docs/review/rounds/2026-12-30-learning-content-projection-hardening/README.md` 记录首屏 loading / empty 尚未细分。
- `Packages/LangoTraceUI/Sources/LangoTraceUI/LearningContentStore.swift` 是三端共享 feature store，不应由各 View 复制读取状态。

## 实施方案

1. 在 UI package 新增 `LearningContentLoadState` 值类型，Store 初始化为 loading（projection loader）或 ready（同步 fallback）。
2. `reload()` 在空 snapshot 时标记 loading，成功 projection 标记 ready，失败标记 failed。旧 entries 非空时失败不清空旧内容。
3. 添加 `retryLoading()` action，复用 Store 自身 reload seam。
4. 在 `LangoTraceRootView` 的平台根视图外增加共享 load overlay，仅当 entries 为空且状态为 loading / failed 时出现。
5. 复用本地化资源新增 loading、failed、retry keys，并增加源码本地化覆盖测试。

## 严格方案自审核记录

审核日期：2026-12-30
审核方式：主会话自审核，结合上一轮 projection hardening 隔离审查结论
审核轮次：第一轮和第二轮
发现摘要：

- P1：只修改各平台空态会造成三端状态分叉。修订为 Store 状态 + RootView 共享 overlay。
- P1：后台刷新失败不应覆盖已有内容。修订为仅在空 snapshot 展示 failed overlay，保留旧数据。
- P2：View 不应解析数据库错误。修订为 failed 不携带底层错误文本，只提供 retry action 和诊断日志既有边界。
- P2：同步 fallback 不应闪烁 loading。修订为初始化时直接 ready。

写回修改：已将 TDD、状态转换、平台覆盖和剩余风险写入本方案。
仍需用户确认的问题：无，用户的综合优化授权覆盖本方案。
是否允许进入实现：是。

## TDD / 测试落点

- `Packages/LangoTraceUI/Tests/LangoTraceUITests/LearningContentStoreTests.swift`
  - 首次 async load 为 loading，成功后为 ready。
  - 空 snapshot load 失败为 failed，retry 会重新进入 loading。
  - 有旧 snapshot 时刷新失败仍保留 ready/旧 entries。
  - 无 projection loader 的 Store 直接为 ready。
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/PlatformViewHardeningTests.swift` 或同目录现有源码组织测试
  - RootView 包含共享 load state overlay seam。
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/LocalizationTests.swift`
  - 新增 key 的 English / zh-Hans 非空资源。

## 验证命令

```bash
swift test --package-path Packages/LangoTraceUI --disable-sandbox --filter LearningContentStoreTests
swift test --package-path Packages/LangoTraceUI --disable-sandbox
scripts/check-docs.sh
git diff --check
xcodebuild -scheme LangoTrace-macOS -destination 'platform=macOS,arch=arm64' build
```

## 文档影响检查

更新 `docs/architecture/002-system-map.md` 的学习内容状态边界，新增完成后的专项 review round，并将本方案移入 `docs/plans/done/`。不更新 ADR。

## 完成标准

- 空 snapshot 能区分 loading、failed 和真正 empty。
- failed 状态可重试，旧 snapshot 不因后台失败消失。
- Store、RootView 和本地化测试通过。
- UI package 全量测试、macOS build、文档检查和 diff check 通过。

## 剩余风险

首屏 overlay 只表达 projection load 状态，不覆盖同步写操作的独立错误反馈。跨 Store 重建的 transient selection 仍按当前 reader 语义恢复。
