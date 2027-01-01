# 阅读错误提示的窗口语言和可访问性

状态：Verified
类型：bug
自审核状态：Reviewed
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

依照本轮三端体验与分支 TDD 授权，基于 #67 拆出。核对规范 003、004、006、009、010 的状态文案和辅助说明要求，沿用环境 locale 与 LocalizedText。仅处理阅读加载、导入、编辑、标签和解释失败提示，不改学习语言、原始输入、AI、数据及权限。

## 严格方案自审核记录

1. 独立检查发现新重试组件依赖全局语言，其他失败提示也有同样问题。窗口语言变更后旧提示易滞留。编辑、标签和解释错误有 4 个键仅有中英内容。补齐六种语言，使用当前窗口 locale 生成重试提示与辅助文案。
2. InterfaceLanguageReactivityTests 检查响应式叶节点、八种语言实际解析与资源缺失。定向运行 swift test --package-path Packages/LangoTraceUI --jobs 2 --filter 'InterfaceLanguageReactivityTests|SearchNavigationTests|EntryCreationFailureSurfaceTests|PlatformViewHardeningTests'。另以本机 SwiftUI ImageRenderer 生成窄宽度合成错误状态复核折行，探针放仓库内并在验证后清除。CI 验证三端编译，未覆盖真机读屏和译文母语审校。

## 实施与独立复核

初次执行出现 33 个失败断言。临时 ImageRenderer 探针在 205 pt 正文宽度分别注入中、英、德三种 locale，修改前输出完全相同，均为英文。修复后分别呈现对应提示和按钮，德语自动换行，三者都未截断。四套定向测试共 27 项通过，另有 1 个临时渲染探针通过，已移除探针及图片。实际窗口切换、屏幕阅读器和译文质量仍需手动复核。SwiftFormat、差异及文档检查通过，已有长文件警告保留。

## 合并与验证

[PR #69](https://github.com/zibuyu2015831/LangoTrace/pull/69) 已合并至 main（`5350ff1`），[Build & Test](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53092514917) 通过。
