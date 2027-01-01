# 阅读导入适配器标识与注册表一致性

状态：Verified
类型：bug
自审核状态：Reviewed
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

由阅读专项审查发现，依据本轮授权处理。规范 007、012 和 Core 注册表规定三类启用格式及其标识，UI 仍硬编码另一套 ID，Data 原样落库。相关分块阅读备忘录不涉及标识。修正新写入，保留已有导入记录原始来源，数据库和迁移不变。不扩展格式、权限和同步范围。

## 严格方案自审核记录

1. 先更新 ReadingLibraryStoreTests，核对粘贴、TXT 与 Markdown 真实动作交给仓库的 ID、版本、来源类型、文件扩展名和正文。混合大小写应解析到同一描述符。解码前必须仍做元数据预检，未来格式不能自动按纯文本导入。
2. 核对 GRDB 写入和旧来源的回读。swift test --package-path Packages/LangoTraceUI --jobs 2 --filter 'ReadingLibraryStoreTests|ReadingViewportTests' 覆盖端到端位置重开与 UI 参数，复核拒绝、取消、切换、格式和文档。Core 注册表未改动，复用既有测试契约。不跑全量本机测试。

## 独立审查扩展

Core 预检使用 split 的最后一个非空片段，可能把无扩展名的 txt 或 article.md. 识别为可读取。先在 ReadingImportPreflightTests 写失败用例，再以现有注册表结合真正文件扩展名和内联文本范围限制修正边界。Core 另运行 swift test --package-path Packages/LangoTraceCore --jobs 2 --filter 'ReadingImportRegistryTests|ReadingImportPreflightTests'。不修改注册表条目。

## 验证结果

粘贴、md、Md 和 TXT 交给存储的描述符标识四项断言初测失败。另发现 md、txt、.txt、article.md. 通过旧预检，产生八项失败断言。修复后 Core 8 项、UI 45 项通过。核对仅允许启用且适用于内联文本的描述符，PDF、损坏扩展名和空格变体均在读取正文前拒绝。GRDB 原样记录传入标识，详情按文档及空间回读，不依赖旧标识重新解析正文。格式、文档、差异检查通过，既有长文件与长行警告保留。

## 合并与验证

[PR #70](https://github.com/zibuyu2015831/LangoTrace/pull/70) 已合并至 main（`1812c8e`），[Build & Test](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53093099855) 通过。
