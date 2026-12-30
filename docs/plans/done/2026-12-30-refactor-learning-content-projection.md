# 任务方案：学习内容批量投影与异步读取

状态：Completed
自审核状态：Reviewed
类型：refactor
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

用户已明确授权对当前分支进行全面架构和性能评估、重构、测试、分批提交和远程推送。本方案属于该授权范围，目标是继续消除学习内容首屏和页面 body 中的同步主 actor 数据库读取。方案不改变产品语义、Provider 外发边界、数据删除语义或核心 ADR。

## 证据与审查来源

- `2026-12-30-followup-performance-hardening` review round 后续审计仍发现 `LearningContentStore` 同步读取和 rendering N+1。
- `GRDBLearningContentRepositoryBridge.selectedEntry(for:)` 会在 `reload()` 已读取 entries 后再次读取 entries。
- 当前 `rendering(for:)` 首次访问每个 entry 都调用 `currentMaterial`，material 解析还会分别读取句子、修改说明、memory candidate 和 practice candidate。
- `docs/spec/004-swiftui-architecture.md` 要求 Store 作为状态和异步 action seam，View 不直接持有数据库读取路径。
- `docs/spec/007-data-storage-migration-export-and-attachments.md` 要求 repository 边界、语言空间隔离和可重建派生数据保持清晰。

## 目标

- 新增 `Sendable` 的 `LearningContentProjection`，在一个数据库 read transaction 内批量加载当前语言空间的 active entries、current material rendering、memory items、practice items、practice readiness 和 settings capabilities。
- 让生产 App 通过异步 projection loader 加载页面初始状态，避免 `LearningContentStore.reload()` 在主 actor 上同步执行多次数据库查询。
- 保留现有 `LearningContentRepository` 作为写入和兼容 seam，测试和无 projection loader 的调用继续使用同步 fallback。
- 以 generation token、取消检查和 latest-wins 规则阻止旧空间或旧 reload 结果覆盖当前状态。
- 让三端页面从 projection cache 读取 rendering 和 practice items，消除首屏 N+1 读取。

## 非目标与后续入口

- 本轮不把 16 个 Data 类型的 `DatabaseQueue` 全部迁移为 `DatabasePool`。该迁移另建跨 package active plan，并先做并发 fixture 和 migration spike。
- 本轮不改变导出格式、照片 API、数据库 schema 或 migration head。
- 本轮不把生成、编辑、删除等写操作强行改成异步 API。写入仍由现有 repository seam 负责，写入完成后触发异步 projection refresh。
- `practiceSession(for:)` 仍保留 repository fallback，因为当前页面主要消费 practice items，session 不是首屏 projection 的必要字段。

## 实施方案

1. 在 Data package 新增 projection model 和 `GRDBLearningContentProjectionReader`。
2. 通过单个 `DatabaseQueue.read` async closure 批量读取 active entries、current materials、sentences、memory items、practice items 和 readiness，按 material / entry 分组后构造 UI projection。
3. 将 settings capability 的静态投影集中到 Data projection 常量，避免 bridge 和 reader 维护两份列表。
4. 在 AppEnvironment 创建 `@Sendable` projection loader，并沿 RootView / PlatformMainView 注入 LearningContentStore。
5. 在 Store 中加入 optional loader。生产路径使用异步加载，测试和未配置 loader 的路径保留同步 fallback。
6. 让 Store 在 projection 应用前保留旧 snapshot，应用后一次性更新 entries、selected entry、memory、practice readiness、practice item cache 和 rendering cache。
7. 为空间切换、连续 reload、取消、失败和旧结果覆盖增加 UI 测试。

## 严格方案自审核记录

审核日期：2026-12-30
审核方式：子代理隔离审查 + 主会话复核
审核轮次：第一轮和第二轮

### P1 发现

- 直接在 Store 中 `Task.detached` 捕获现有 repository 会违反其非 Sendable 约束，也可能与 bridge 的可变 selected state 产生竞态。修订为独立 `Sendable` projection reader，Store 只接收值类型结果。
- 直接改造所有 Data repository 为 `DatabasePool` 会把两个跨 package 架构变化混在一起。修订为继续使用当前 `DatabaseQueue` 的 `DatabaseReader` 能力，DatabasePool 另建计划。

### P2 发现

- 如果异步加载期间清空旧数组，空间切换和刷新会产生明显闪烁。修订为保留旧 snapshot，只有 latest-wins 成功结果才原子应用。
- rendering 只缓存仍不足以消除 practice item 的 body 查询。修订 projection 同时批量提供 practice items。

### TDD 落点

- `Packages/LangoTraceData/Tests/LangoTraceDataTests/LearningContentProjectionReaderTests.swift`
  - active / deleted / non-current 过滤
  - sentence position 顺序和 rendering 字段
  - memory、practice、readiness space 隔离
  - 单 projection 读取契约
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/LearningContentStoreTests.swift`
  - delayed load latest-wins
  - cancellation 不发布旧结果
  - loader failure 保留旧 snapshot
  - projection cache 命中 rendering 和 practice items

### 验证命令

```bash
swift test --package-path Packages/LangoTraceData --disable-sandbox --filter LearningContentProjectionReaderTests
swift test --package-path Packages/LangoTraceUI --disable-sandbox --filter LearningContentStoreTests
swift test --package-path Packages/LangoTraceData --disable-sandbox
swift test --package-path Packages/LangoTraceUI --disable-sandbox
scripts/check-docs.sh
git diff --check
```

完整三端构建继续放 GitHub Actions。当前 runner 队列曾导致两次完整运行在未执行 step 前取消，不能把该证据写成通过。

## 文档影响检查

- 更新 `docs/architecture/002-system-map.md` 的学习内容读取路径和性能收敛章节。
- 更新本方案并新增完成后的专项 review round，因为本任务改变 Data repository read boundary 和 App 启动注入结构。
- 不更新 ADR。当前方案延续本地优先、SwiftUI Store seam 和 SQLite / GRDB 决策。
- 不修改 `docs/spec/007` 的数据语义，只补充实现地图中的 projection reader 事实。

## 剩余风险

- projection reader 仍使用 DatabaseQueue 作为 DatabaseReader，尚未获得真正的并发读吞吐。
- SQLite 读取无法被任意取消，取消只保证结果不会应用到 Store。
- 详情页的 practice session 和少数写后即时读取仍可能使用同步 repository fallback。
- 需要在 macOS CI 可用后补一次宿主 AppTests 和三端 build。

## 完成标准

- 生产 Store 初始加载不再同步调用 entries、memory、readiness、rendering 或 practice item repository 查询。
- 同一 reload 只执行一个 projection read transaction。
- 同一语言空间的 rendering 和 practice items 在 body 重绘中只读取内存 cache。
- 旧空间、旧 reload、取消和失败结果不会覆盖当前 snapshot。
- Data / UI 聚焦测试和完整 package 测试通过，文档检查通过，分批提交并推送远程。

## 实施记录

- 已新增 `LearningContentProjection` 和 `LearningContentProjectionReader`，在单个 `DatabaseQueue.read` transaction 内批量组装学习内容首屏快照。
- 已将生产 AppEnvironment / RootView / PlatformMainView / Store 链路接入异步 projection loader，保留无 loader 的同步兼容 fallback。
- 已加入 latest-wins、取消检查、失败保留旧快照、rendering / practice cache 和 settings capability 单一事实源。
- 已通过 `swift test --package-path Packages/LangoTraceData --disable-sandbox`，294 tests。
- 已通过 `swift test --package-path Packages/LangoTraceUI --disable-sandbox`，634 tests。
- 已通过 `xcodebuild -scheme LangoTrace-macOS -destination 'platform=macOS,arch=arm64' build`。
- 已通过 `scripts/check-docs.sh` 和 `git diff --check`。
- 代码提交 `693603614e2cbd92051f4c7ae3e40429331b2bae` 已推送到 `origin/arch/performance-review`。

## 结果与后续

生产学习内容 reload 已不再在主 actor 上顺序执行 entries、memory、readiness、rendering 和 practice item 的多次同步读取。同一 reload 由 projection reader 完成一次批量只读 transaction。`practiceSession(for:)` 和少数写后即时读取仍保留同步 repository seam，DatabasePool 并发化、媒体 display thumbnail API 和流式导出继续由独立方案承接。
