# 点击开始设置后刷新欢迎页

状态：In Progress
自审核状态：Reviewed

## 用户确认记录
2027-01-02 用户提供 macOS 欢迎页截图，明确要求「该问题需要单独修复并提交PR」。范围仅限独立修复与开 PR，不合并主线。

## 事实、目标与边界
origin/main 3fdd4547 与集成版都由 LangoTraceApp 观察 AppBootstrapState。WelcomeView 调用 completeWelcome，phase 属于嵌套的 AppSessionState。仅发布 session 引用无法传递其内部变化。macOS 日志未提供点击证据，需红灯验证。按 spec/002 §4.1 及 spec/004，在 App 层转发当前会话变更，替换或取消会话时解除订阅。保留恢复中、失败保护和既有空间路由，不改存储、UI 布局、权限或网络。

## TDD 与验收
App 类型归属 LangoTraceAppTests/AppBootstrapStateTests.swift。内存库恢复后点按对应动作，先证实 phase 已变且父状态未通知，再验证修复及取消后旧会话隔离。运行 xcodebuild test -scheme LangoTrace-macOS -destination 'platform=macOS,arch=arm64' -only-testing:LangoTraceAppTests/AppBootstrapStateTests -only-testing:LangoTraceAppTests/AppSessionStateTests。检查 git diff --check，首次启动专项核对系统地图和路由，完整验证由 PR CI 承担。手动验收为空库进入引导，有空间进入主页，不创建额外空间。回滚可撤销独立提交。

## 严格方案自审核记录
2027-01-02 隔离审查。第一轮架构 P2，publish 在异步恢复前设置会话，cancel 与失败清空。分散订阅可能残留旧通知。改为在 session.didSet 替换唯一订阅，弱引用父对象，主线程同步转发。无架构阻塞项。
第二轮测试 P2，过早订阅会把启动通知误判为点击成功。改为在 start 完成后订阅，检查通知次数和路由，取消后另测旧会话。AppSessionStateTests 已覆盖失败和已有空间。恢复中点击仍受保护，需人工验收。无阻塞项，无需澄清，按用户明确修复及 PR 授权进入实现。
