# 搜索面板跟随当前窗口的界面语言

状态：Verified
类型：bug
自审核状态：Reviewed
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

按用户对三端体验评估、独立复核、分支和聚焦测试的授权执行。遵循规范 002、003、004、006、009 和 010。沿用应用注入的界面语言，不改搜索空间、母语或目标语言，不新增数据流或权限。

## 严格方案自审核记录

1. 三端共享搜索面板在静态文案、输入提示和辅助标签读取全局语言，设置变化与窗口 Locale 更新次序不一致时可能残留旧语言。按既有 LocalizedText 及 locale 参数读取，保留用户输入和命中原文。避免通过重建 store 让查询或键盘焦点丢失。准备失败重试成功时应聚焦已恢复的输入框。
2. 先在 InterfaceLanguageReactivityTests 复现未订阅、读取旧全局语言的路径。用本机临时 SwiftUI 窄屏渲染核对中英文和长文案，不持久化图片，不用用户数据。独立检查失败重试、键盘和不同语言的静态提示，排除错误翻译用户内容及新增搜索请求。
3. 运行 swift test --package-path Packages/LangoTraceUI --jobs 3 --filter 'InterfaceLanguageReactivityTests|SearchPaletteStoreTests|SearchNavigationTests|ThreePlatformPresentationCopyTests'、格式、文档和差异检查。多设备原生键盘与 VoiceOver 由人工验收，三端构建交 PR。

## 验证记录

界面语言守卫先有 4 个失败断言。用 SwiftUI ImageRenderer 在 320 pt 宽度注入中、英、法三种 locale，修复前页脚始终为英文，修复后均显示对应说明。原生输入框不能由该工具渲染，未将键盘、占位文案和 VoiceOver 计为设备实测。临时探针和图片已移除。

独立反查索引准备取消。存储层中断但面板仍打开时原先没有重试提示。面板任务已取消时晚到错误又会误报失败。先补两个失败断言，随后将多个布尔量合并为互斥的准备状态，只有 ready 才启用并聚焦输入框。失败重试和首次打开共用这一条路径，不以 locale 重建 store。4 套 28 项定向测试通过，不计临时渲染。未改索引逻辑或存储，也不改三端路由。

## 合并与验证

[PR #58](https://github.com/zibuyu2015831/LangoTrace/pull/58) 已合并，[Build & Test](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53084067935) 通过。
