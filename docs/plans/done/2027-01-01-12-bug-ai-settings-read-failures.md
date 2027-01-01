# 区分 AI 配置与请求日志的空数据和读取失败

状态：Verified
类型：bug
自审核状态：Reviewed
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

依用户授权继续修复，遵守 ADR-005、规范 005 和 008。只读取已存的非敏感快照，不读密钥或探测网络。

## 严格方案自审核记录

- 独立错误审计和主会话复核确认，配置读取异常被映射为未配置，日志加载中、存储缺失及异常都被显示为空。改为单独的状态，日志失败提供主动重试。三端使用同一个列表，保留最近 100 条的限制和现有内容边界。
- 对抗审查区分数据库异常、真实空库、缺失仓库、重试恢复和异步任务取消。禁止向界面呈现原始异常，取消或过期响应不覆盖新状态。未改变日志 schema 或外发权限。对配置读取失败仅展示状态，可在设置重新进入时刷新。
- TDD 先让 SettingsCapabilityProjectionTests 用内存库的表缺失复现误报，再让 RequestPreviewCardTests、SettingsRowValuePresentationTests 覆盖错误和恢复。分别运行 swift test --package-path Packages/LangoTraceData --filter SettingsCapabilityProjectionTests 和 UI 对应筛选。三端构建及 AppTests 经远程 Build & Test。剩余风险为真实设备读库故障和动态字体展示尚未手测。

## 验证记录

配置表缺失和早期请求延迟覆盖成功结果两项测试先失败。修复后 Data 5 项、UI 19 项通过。同步规范 005 的显示边界，保留原日志存储、导出和隐私策略。SwiftLint 无阻断错误，固定版本 SwiftFormat 和文档检查通过。

## 合并验证

[PR #44](https://github.com/zibuyu2015831/LangoTrace/pull/44) 已合并，[Build & Test](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53071973770) 通过。
