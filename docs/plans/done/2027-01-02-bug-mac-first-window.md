# Mac 首次启动窗口尺寸

状态：Verified
自审核状态：Reviewed

2027-01-02 用户反馈 900 × 450 的引导窗口遮住水平选项，明确要求在 #203 一并修复。目标是首次启动、恢复旧小窗口和进入引导时能看到语言、水平和主操作。遵循 spec/003、010，保留滚动、缩放和系统位置恢复。

主窗口目前只有 contentSize，启动门最小 320 × 240，低于引导宽版高度 620。计划 Mac 主窗口默认 1200 × 760，首次流程下限 1100 × 720（欢迎两列约 1076），进入主界面交回 MacMainView 管理。不动设置窗口、iOS、路由和存储。根据实测调整间距。

集成版重启实点、git diff --check、scripts/check-docs.sh，完整验证交 PR CI。可回退本次尺寸提交。

## 严格方案自审核记录
2027-01-02 隔离审查第一轮 P2，effectivePhase 在 main 且缺空间时回退引导，仅在 main 且有当前空间才移交尺寸。只约束主 WindowGroup，覆盖 gate，不影响 Settings。无阻塞项。测试改用 UI 包已有 WelcomeHomeLayoutTests 的源码边界模式和 swift test --package-path Packages/LangoTraceUI --filter WelcomeHomeLayoutTests，覆盖主场景与引导间距。
第二轮测试 P2，620 只是布局阈值，原有 64 点底部留白及行内按钮仍可能超出首屏。补充恢复旧窗口实测，缩减 Mac 表单留白。大字号和受限显示器仍需滚动。无待确认项，按用户明确要求进入实现。

## 验证
代码快照 `97a6e0af45bd7815808d34e8b363d66495ebb1ba`。旧版窗口实测 900 × 450，新测试修复前四项断言失败。修复后 WelcomeHomeLayoutTests、OnboardingLevelSelectorTests、PageClosureStateTests 共 41 项通过。集成版独立沙盒新开 1200 × 760，点击开始设置后拖至最小外框 1100 × 752，中文默认字号下语言、A1 至 B1、创建按钮和说明均完整可见。未重置用户窗口或模拟系统恢复旧尺寸。未改三端路由、数据或权限。
