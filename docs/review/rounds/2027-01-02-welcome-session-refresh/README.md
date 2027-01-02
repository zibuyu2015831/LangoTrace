# 欢迎页进入设置专项审查

- 审查类型：专项审查
- 日期：2027-01-02
- 启动时间：2027-01-02
- 完成时间：2027-01-02
- 代码快照：`a91816a026fe807b5d2e07c10d9efbf6a00eaa5f`
- 状态：Verified

## 首次启动与会话生命周期

UI-1 用户报告点击开始设置无响应。核对 WelcomeView、LangoTraceApp、AppBootstrapState、AppSessionState 和导航规范 002。点击能改变 phase，但根场景没有收到变化。当前会话通知现由启动状态同步转发，清空或替换时释放旧订阅。恢复失败仍在欢迎页重试，已有空间仍进入主页。未改持久化、权限或请求路径。

## 验证范围

AppBootstrapStateTests 和 AppSessionStateTests 合计 18 项通过。macOS 在本地集成提交 `eb9f967f` 点击开始设置进入引导页。未创建空间，已有空间与失败分支由单元测试覆盖。见[修复方案](../../../plans/done/2027-01-02-bug-welcome-session-refresh.md)。

## UI-2 首次启动尺寸复查

代码快照 `97a6e0af45bd7815808d34e8b363d66495ebb1ba`。按规范 003、010 核对 Mac 主窗口默认值与首次启动最小内容尺寸。两种实测窗口均完整显示引导主操作，Settings 和进入主界面后的缩放规则未变。详见[窗口修复及验证](../../../plans/done/2027-01-02-bug-mac-first-window.md)。
