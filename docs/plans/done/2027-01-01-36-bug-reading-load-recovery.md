# 阅读库与正文加载失败后的恢复

状态：Verified
类型：bug
自审核状态：Reviewed
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

依据本轮持续授权及已用的 huashu-design 评估原则，沿用现有原生按钮、错误色、动态字号和状态区。核对 002、003、004、006、009、010、012 与搜索路由测试。沿用分块阅读机制。没有新增页面、外发或持久化字段。

## 严格方案自审核记录

1. 当前列表失败可能被空库掩盖，正文失败会留在转圈或没有提示。失败状态只记录当前文档 ID，取消、过期、已删除和空间切换不能显示旧错误。不存搜索词和异常原文。列表刷新保留上次快照，手动刷新不重放删除或导入。
2. 统一重试控件。手机搜索打开失败时仅在用户仍在原标签且失败与请求对应时转到阅读库。成功导航保持原有逻辑。详情页不重复发起请求。多语言提示必须涵盖现有八种语言。对同 ID 连续请求用打开代次区分，避免捕获上一次的失败。
3. 在 ReadingLibraryStoreTests、SearchNavigationTests 和入口测试先写失败断言，覆盖缺失、加载错误、重试成功、旧请求晚到、已删除、切换空间和八语言键。定向运行 swift test --package-path Packages/LangoTraceUI --jobs 2 --filter 'ReadingLibraryStoreTests|SearchNavigationTests|EntryCreationFailureSurfaceTests'，检查本地化、格式、文档和 PR。真机、大字号和读屏仍须人工验证。

## 实施与独立复核

初测缺少正文失败状态。实现后 47 项通过。重试只读当前目标，不携带原始搜索词。错误回调仅在当前请求失败时调用。手机端打开失败回到阅读库，保留其他标签的导航路径。复核同 ID 迟到失败、删除、换空间、重试恢复和 3 个键的八语言覆盖。发现原测试文件超过 SwiftLint 长度上限，拆分 ReadingRecoveryTests，新增列表恢复用例，四套合计 48 项通过。范围内的格式和文档检查通过，原有长文件等告警保留。无自动重试和额外网络请求。

## 合并与验证

[PR #67](https://github.com/zibuyu2015831/LangoTrace/pull/67) 已合并至 main（`99f2390`），[Build & Test](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53091502076) 通过。
