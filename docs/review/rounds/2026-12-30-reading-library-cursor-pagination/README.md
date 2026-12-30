# 阅读库游标分页与 SQL 筛选专项审查

- 审查类型：专项审查
- 启动时间：2026-12-30
- 完成时间：2026-12-30
- 状态：Verified
- 代码快照：`2148806`
- 触发原因：阅读库 active summary 和 relation 数组此前按整个语言空间物化，favorite、collection、tag 过滤在主 actor 内存执行，长列表存在内存、diff 和重复查询峰值。

## 当前事实源

- `docs/plans/done/2026-12-30-refactor-reading-library-cursor-pagination.md`
- `docs/spec/012-reading-learning-domain.md`
- `docs/architecture/002-system-map.md`
- `Packages/LangoTraceCore/Sources/LangoTraceCore/ReadingLibrary.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/GRDBReadingLibraryRepository.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/ReadingLibraryStore.swift`

## 审查发现与处理

| ID | 级别 | 发现 | 处理 |
| --- | --- | --- | --- |
| P1-READING-PAGE | P1 | active library 一次性读取整个空间，列表和关系数组随总量增长 | Core 增加 bounded keyset page contract，Data 用 `limit + 1` 判断 next cursor，UI Store 只保留已加载页 |
| P1-READING-FILTER-SQL | P1 | favorite、collection、tag 在 UI 内存过滤，筛选后仍读取全量 summary | favorite、search、collection、tag 通过 repository SQL / `EXISTS` 下推 |
| P1-READING-CURSOR-NULL | P1 | `last_opened_at` 可为 NULL，简单比较会漏掉 never-opened 文档 | cursor 明确区分非 NULL 与 NULL 分支，并使用 updated/title/id tie-break |
| P2-READING-FACETS | P2 | 只返回当前页 facet 会导致筛选菜单随分页变化 | 首屏独立读取完整 facet，后续页跳过重复 DISTINCT scan 并复用 Store facet |
| P2-READING-STALE | P2 | 触底加载、筛选和空间切换可能互相覆盖 | generation、取消、space ID、cursor reset 和文档 ID 去重共同保护 append |

## 验证记录

- TDD red：Core page 类型和 Data/UI page seam 在旧实现中不存在，先行测试无法编译。
- Core：`swift test --package-path Packages/LangoTraceCore --disable-sandbox`，285 tests 通过。
- Data：`swift test --package-path Packages/LangoTraceData --disable-sandbox --filter GRDBReadingLibraryRepositoryTests`，25 tests / 2 suites 通过。
- UI：`swift test --package-path Packages/LangoTraceUI --disable-sandbox --filter ReadingLibraryStoreTests`，18 tests / 1 suite 通过。UI package 全量 652 tests / 101 suites 通过。
- App：`xcodebuild test -project LangoTrace.xcodeproj -scheme LangoTrace-macOS -destination 'platform=macOS' -only-testing:LangoTraceAppTests/AppSessionStateTests`，12 tests 通过。
- 仓库固定 SwiftFormat 0.64.8 lint 和 `git diff --check` 通过。
- 远程完整 CI：GitHub Actions `52672628936` 全绿，覆盖全部 Package 测试、XcodeGen、iPhone / iPad / macOS 构建、macOS AppTests、Python tooling、SwiftLint、SwiftFormat、docs 和 whitespace。

## 剩余风险

1. SwiftUI 真实设备上的长列表内存曲线和滚动帧率仍需 Instruments 或人工长列表验证。
2. 回收站仍为完整 deleted-only 数组，规模增长时需要独立 cursor 方案。
3. `ReadingLibraryActions` 保留旧 list seam 作为兼容 fallback，生产 AppEnvironment 已使用 page seam。
