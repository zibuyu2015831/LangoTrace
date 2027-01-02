# 生成风格的失败恢复和语言覆盖

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

用户授权自主修复和分批 PR。基于 #156。依据规范 004、005、006、010，保持用户主动生成、语言空间隔离和原有请求内容。没有新增 Prompt、Provider、权限或表。

## 问题与自审核

选择值从 ready 状态推导，加载和写入失败都会让下一次生成退回默认风格。晚到的加载能覆盖较新的选择。未配置仓库仍展示可点击菜单。读失败误说保存失败。七个键仅有两种语言。

先用 PromptPresetSelectionTests 复现保存失败后丢失偏好、延迟加载覆盖新值和显式生成实际收到的 ID。ThreePlatformPresentationCopyTests 对所有支持语言检查选择器文案。保留最近确认值，写入串行并让先前加载失效，读写失败分开提示；隐藏无持久化能力的选择器。用现有 Menu 和本地化组件，无额外入口。独立复核取消、重试、当前选择与 VoiceOver，未覆盖多窗口同步推送和真机截断。

运行 `swift test --package-path Packages/LangoTraceUI --jobs 2 --no-parallel --filter 'PromptPresetSelectionTests|LearningContentStoreTests|ThreePlatformPresentationCopyTests'`，另做格式和文档检查。完整验证按合并到主干的 PR 范围执行。

## 验证记录

- 基线 `1fd37827` 有 3 处行为断言失败和 50 处多语言缺项。修复后上述 UI 聚焦测试共 38 项通过，包含取消后退出加载、失败后重试、清除、旧读晚到、未主动生成时零请求，以及主动生成实际收到的风格 ID。
- 选择器迁入现有 PromptPresetSelection.swift，避免共享视图文件超过 SwiftLint 长度上限。SwiftFormat 通过，SwiftLint 无错误，仍有样式警告。核对默认项勾选、无仓库隐藏、读写期间禁用及辅助功能值。三端实机显示、VoiceOver 朗读和多窗口切换仍需人工验收。
- 该分支基于 #156。合入主干前须验证实际合并基线的 Build & Test。当前未运行本机全量构建。
