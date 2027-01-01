# 阅读续读、选区、导入与并行操作审查

- 审查类型：专项审查
- 日期：2027-01-01
- 启动时间：2027-01-01
- 完成时间：2027-01-01
- 代码快照：`d0f4c9e2a23bb59a5e06eb01fcd3064d9a3ff761`
- 状态：Verified

## 1. 触发原因

[上轮审查](../2027-01-01-practice-transfer-search/README.md)记录搜索只打开文档。随后接入三端阅读进度、正文定位和失败重试。测试说明仍要求按整句点击和朗读，并指向已拆开的测试套件，可能漏测片段位置和并发异常。

## 2. 审查范围

#60 至 #71。核对三端入口、Core 选区和导入、Data 位置写入与 UI 状态。各行测试可能重叠，不相加计算独立用例总数。

## 3. 相关源码、脚本和配置

- Core 的 `ReadingImportPreflight`、`ReadingImportFormatRegistry`、`ReadingTextSegmenter` 与 `ReadingDocumentContext`。
- Data 的 `GRDBReadingLibraryRepository`，UI 的 `ReadingLibraryStore`、`ReadingProgressScroll`、`ReadingDocumentStore` 与原生选区转换。
- `PhoneMainView`、`PadMainView`、`MacMainView` 和 `Localizable.xcstrings`。沿用现有 CI 分类，无 schema、权限或同步变化。

## 4. 结论摘要

普通打开恢复段落位置，正文命中优先一次，搜索本身不覆盖书签。导入、打开和编辑的迟到结果不应改变新空间或新文档。阅读和选择仍为本地操作。解释和语音可分别触发，错误可独立恢复。

## 5. 问题清单

| ID | 独立反例 | 修复和证据 |
| --- | --- | --- |
| DATA-1 | 只有百分比、编辑后迟到写、软删和重新阅读 | [#60](../../../plans/done/2027-01-01-29-bug-reading-position-storage.md) 位置按空间、文档及两种版本校验，首次完成时间保留。38 项通过。 |
| UI-1 | 首屏短文、恢复文末、底部回弹和快速切后台 | [#61](../../../plans/done/2027-01-01-30-feature-reading-resume.md) 按正文块恢复，合并写入。57 项通过，含内存数据库重开。 |
| UI-2 | 重复打开、标题命中与纯搜索跳转 | [#62](../../../plans/done/2027-01-01-31-feature-reading-search-anchor.md) 正文首个匹配仅定位一次，跳转不改变书签。62 项通过。 |
| PERF-1 | 长文逐句扫描全文、空段和非法下标 | [#63](../../../plans/done/2027-01-01-32-refactor-reading-context-once.md) 一次渲染共用一个上下文，保留空块位置。 |
| CORE-1 | 表情和分解重音后选中第二个同名单词 | [#64](../../../plans/done/2027-01-01-33-bug-reading-unicode-selection.md) 对齐 UTF-16 与 Swift Character，忽略过期高亮。Core 26 项、UI 17 项通过，跳过 1 项基准。 |
| UI-3 | 删除正在打开的文档、保存完成时已切换文档或编辑会话 | [#65](../../../plans/done/2027-01-01-34-bug-reading-document-races.md) 按来源校验，保护新草稿。46 项通过。 |
| UI-4 | 解码中切走又切回原空间、重复粘贴 | [#66](../../../plans/done/2027-01-01-35-bug-reading-import-space.md) 读取前绑定空间，晚到回调不覆盖新会话。38 项通过。 |
| UI-5 | 读取缺失、异常和同 ID 上一次错误晚到 | [#67](../../../plans/done/2027-01-01-36-bug-reading-load-recovery.md) 区分失败和空结果，按文档重试。48 项通过。 |
| PERF-2 | 行出现时反复筛选、最后一个可见收藏消失 | [#68](../../../plans/done/2027-01-01-37-refactor-reading-library-projection.md) 筛选结果按需复用，必要时继续分页。40 项通过，含性能样本。 |
| UI-6 | 不同窗口语言都显示英文重试提示 | [#69](../../../plans/done/2027-01-01-38-bug-reading-recovery-locales.md) 按环境语言解析。27 项通过，另用临时探针验证中、英、德窄布局。 |
| DATA-2 | 来源标识未用注册值、无扩展名被当成文本 | [#70](../../../plans/done/2027-01-01-40-bug-reading-import-registry.md) 新导入记录使用启用的描述符，原始记录不改写。Core 8 项、UI 45 项通过。 |
| UI-7 | 朗读和解释同时触发、切换模式、任务启动前取消 | [#71](../../../plans/done/2027-01-01-41-bug-reading-concurrent-actions.md) 两类操作独立结束，已取消且尚未开始的任务跳过调用。43 项通过。 |

## 6. 文档修改记录

修正[入口](../../../README.md)、[系统地图](../../../architecture/002-system-map.md)、[导航](../../../spec/002-navigation-and-routing.md)、[阅读规范](../../../spec/012-reading-learning-domain.md)、[测试目录](../../../testing/README.md)与[回归清单](../../../testing/local-workflow-regression.md)。保留历史记录，当前行为以入口和规范为准。

## 7. 用户澄清

按本轮授权自主选择方案，使用本地定向测试和分支 CI。无待澄清事项。

## 8. 延后项和原因

仍需独立验收真实文件提供者、设备滚动与后台调度、多窗口操作、读屏与大字号、母语审校和真实 Provider。未用用户数据调试或向服务发送真实正文。

## 9. 验证命令与结果

- 逐个核对合并状态、三个 PR 检查和 `git merge-base --is-ancestor`。各方案保留独立测试命令与云端运行链接。#63 的初次运行因规范冲突修复而被替换，以更新后的成功运行作为证据。
- 本机 Debug 合成长文，768 段的解析与展示模型构建中位数由 397.344 ms 降至 111.577 ms，复测 111.016 ms。32 段首测由 5.032 ms 变为 5.934 ms，复测 4.546 ms。
- 2,000 条摘要，未筛选时重复判断末行 100 次由 167.977 ms 降至 0.157 ms，复测 0.131 ms。首次构建、SQL、布局和绘制不在该测量内。
- `scripts/check-docs.sh`、`git diff --check origin/main`、相对路径与锚点检查。核对验收文档 42 个过滤项与源码声明，检查 8 个阅读提示键在 8 种界面语言中的 64 个非空值。

## 10. 剩余风险

段内偏移按可见高度估算，强制退出可能早于最后一次提交。手选片段的上下文以当前块为输入。取消操作无法撤回已送达的远端请求。局部性能比值不能推算整个应用或真实滚动速度。
