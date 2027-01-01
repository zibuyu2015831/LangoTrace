# 搜索浮层从源码断言转向行为验证

状态：Verified
自审核状态：Reviewed
类型：chore
创建日期：2027-01-01
最后更新日期：2027-01-01

## 授权、证据与自审核

用户要求完整的定向 TDD。规范 009 禁止新增读取源码子串的测试。#87 沿用了 InterfaceLanguageReactivityTests 对 SearchPaletteView 的旧源码断言，无法实际证明切换语言保留查询或切换空间创建新会话。直接替换搜索相关项，保留其他历史检查的独立迁移范围。按规范 004、006、010 核对。无产品、请求或持久化行为变更。

- TEST-1 优先尝试不显示窗口的 macOS SwiftUI 宿主和模拟本地索引，真实驱动环境语言切换、空间切换及状态准备。验证错误实现可被捕捉。无法运行的设备行为按规范记录到手测清单和本方案，避免加静态子串依赖。
- 单包 swift test --package-path Packages/LangoTraceUI --jobs 2 --filter 'SearchPalette|InterfaceLanguageReactivity'。不接入真实数据库或网络，CI 按受影响包验证。风险是无窗口宿主的生命周期与前台设备有差异，禁止在 CI 依赖可见屏幕、固定延迟、鼠标和键盘模拟。

## 实施与独立检查

- macOS 测试通过 NSHostingView 和未展示的 NSWindow 加载真实搜索组件。记录本地索引准备调用。只换界面语言时保持原会话，切换语言空间后必须准备第二个空间。控件文案和范围说明另按语言核对。移除针对 SearchPaletteView 的全部源码子串断言。
- 变异检查临时去掉按空间绑定，测试按预期失败，仅收到 en，未收到 ja。恢复后聚焦 23 项通过，使用 --skip-build 独立复跑宿主测试三次通过。未改变生产文件。SwiftFormat 和 SwiftLint 检查通过。
- 该测试不模拟键盘输入，也不验证实际焦点与读屏。保留回归清单。InterfaceLanguageReactivityTests 中其他未触及的历史源码检查仍需按对应页面逐项迁移。
