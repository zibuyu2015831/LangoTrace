# 从本地搜索定位阅读正文

状态：Verified
类型：feature
自审核状态：Reviewed
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

按整体推进及拆分授权，在 #61 的共享画布基础上实施。核对规范 002、004、005、007、009、010 和 012、参考映射 3.5 以及分块阅读备忘录。保持当前空间、本地检索、无自动 AI 与 TTS、无查询日志。段落定位复用阅读位置基础设施。

## 严格方案自审核记录

1. 目前搜索只打开文档，接入续读后可能跳到和命中无关的旧位置。索引一篇一行，未持有可靠段号。保留文档级排名与分组，不把每段写成一条结果。只在用户选择命中后对当前实际渲染的分块做一次不区分大小写的匹配，随解析离开主线程。逐段查找第一处正文命中，段内按字符比例估算。仅标题命中或查询已不匹配时正常续读。跨段短语无单段命中时同样降级。
2. 在原有打开代次内绑定文档 ID、空间、内容和结构版本，只有当前画布消费一次搜索位置。不能把命中当成已读，不能重播旧查询，不能让旧空间或失效的加载结果重新夺取焦点。查询文本不进入持久层、PhoneRoute 或日志。手机在同一阅读 Tab 内替换旧详情，保留其他 Tab。重开相同文档也需要独立的打开身份。
3. 先补 SearchNavigationTests、ReadingLibraryStoreTests 和 ReadingViewportTests。运行 swift test --package-path Packages/LangoTraceUI --jobs 3 --filter 'SearchNavigationTests|SearchPaletteStoreTests|ReadingLibraryStoreTests|ReadingViewportTests|PhoneTabNavigationModelTests'。格式、文档、差异及 PR 验证。反向检查标题、重复命中、组合字符、不同空间同 ID、切换及缺失内容。三端真机滚动仍需手动验证。

## 验证记录

缺失检索入口参数、一次性位置和打开代次先编译失败。Markdown 的原始段文本保留星号，测试改为用实际呈现段的字符偏移切片验证命中文字。独立反查发现短文在搜索跳转后仍可能自动标记完成，新增测试先失败。加入本次打开来源判断，保留普通短文完成行为。五套 62 项通过，包含旧代次、错误文档与空间、手机导航、查询关闭、重复命中、标题降级、组合表情和重排。SwiftFormat、SwiftLint、空白和文档检查无阻断。长段内按高度估算，聚焦不改变原生选区，不保证匹配词逐字居中。

## 合并与验证

[PR #62](https://github.com/zibuyu2015831/LangoTrace/pull/62) 已合并至 main（`36b9877`），[Build & Test](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53088075888) 通过。
