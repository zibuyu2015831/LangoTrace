# 本地搜索错误状态与重试

状态：Implemented - Pending CI
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 目标

让本地搜索区分“无结果”和“数据库 / FTS 查询失败”，并为失败提供可见的重试入口。搜索仍保持本地优先、当前语言空间隔离和取消安全。

## 方案自审核

- 根因已核实：`GRDBLocalSearchRepository.search` 会抛出错误，但 App Shell 使用 `try?` 把错误降级为空结果。
- 选择 throwing action seam，避免新增第二套错误包装类型，并保留 repository 的诊断语义。
- 失败状态只在当前查询仍然有效时写回，取消和过期查询不会覆盖新结果。
- 重试复用当前查询路径，不触发索引重建。
- UI 继续允许修改失败查询，重试按钮提供显式恢复路径。

## TDD 落点

- `Packages/LangoTraceUI/Tests/LangoTraceUITests/Search/SearchPaletteStoreTests.swift`
- 先增加搜索失败、非零状态和重试行为用例，再实现状态机和 throwing seam。

## 修改范围

- `LocalSearchActions.search` 改为 `async throws`。
- `SearchPaletteStore` 增加 `searchFailed` 和 `retrySearch()`。
- `AppEnvironment` 不再吞掉本地搜索错误。
- `SearchPaletteView` 增加失败提示、重试按钮和关闭按钮无障碍标签。
- 增加中英文本地化 key。

## 验证

- 聚焦命令：`swift test --package-path Packages/LangoTraceUI --filter SearchPaletteStoreTests`
- JSON 检查：`python3 -m json.tool Packages/LangoTraceUI/Sources/LangoTraceUI/Resources/Localizable.xcstrings`
- CI 负责完整 Package、三端构建、AppTests、lint 和 format。

## 剩余风险

- 当前分支尚未完成远程 CI 验证。
- AppEnvironment 其他 capability 仍有历史 `try?` 降级路径，另拆独立错误状态治理任务。
