# 三端换机入口与确认

状态：Verified
类型：feature
自审核状态：Reviewed
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

依据本轮用户明确授权自主决策、分批开发和独立复核，按规范 007、009 与 E10 备忘录执行。只在本机做聚焦验证，完整平台构建交由 PR CI。

## 严格方案自审核记录

按 003、006、008、010 在现有文件页提供默认关闭的换机选项。语言空间切换沿用三端的独立页面生命周期。使用本机 huashu-design 的任务优先原则，将选择、语言方向、文件范围置于操作前，确认时重复目标空间，长文案纵向适配。用户须在新旧两端分别显式选择换机，v1 与 v2 不自动切换。退出页面重置，预览、写入和系统文件面板期间不允许重新指定模式。三端复用既有文件权限与 32 MiB 限额。
先在 PortableTransferTests 和 ThreePlatformPresentationCopyTests 验证默认模式、空间绑定、重复切换、语言不符、取消、导出和八语资源。swift test --package-path Packages/LangoTraceUI --jobs 2 --filter 'PortableTransferTests|ThreePlatformPresentationCopyTests'。审查晚到回调、错误映射、退出时文件生命周期和 app 组装。规范 008、系统地图、入口和测试说明同步。


## 验证与独立对抗检查

基于 2e12957acdbeb8218ba3003bcdcf7eda0657d3c6 的数据层验证和本轮 UI / App 装配修复。PortableTransferTests 与 ThreePlatformPresentationCopyTests 共 20 项通过。应用测试首轮因 AppEnvironmentBootstrapTests 使用旧 actions 签名而失败，补齐 PortableTransferTarget 与预览估算后，新增两个独立内存库的换机路径测试。小范围 swiftc typecheck 初次发现 PortableTransferTarget 缺少 public init，已修正。SwiftFormat、SwiftLint（存量告警）和文档检查通过。CI 负责三端构建与 AppTests。剩余风险是真机文件面板、动态字体和语言切换尚未人工验收。
