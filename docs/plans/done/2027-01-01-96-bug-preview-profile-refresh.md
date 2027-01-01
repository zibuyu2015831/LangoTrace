# 保存服务配置后跨窗口刷新请求预览

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 自审核与范围

按用户持续推进授权执行。遵循 ADR-005、规范 004 至 006、008、009、AI 工作流和系统地图。AppEnvironment 启动时读取一次默认配置，另一个窗口保存后旧接收方仍可能展示。实际生成每次读取数据库。单纯保存后将返回值写入锁保护的缓存既不能通知界面，也会被迟到的启动读取覆盖。改为窗口共享可观察的展示状态，只保留无正文的预览投影。沿用当前请求工厂和启用的文本端点选择，不改持久化、Keychain、生成请求与授权。每次按当前记录计算长度。

## TDD 与验证

在 UI 包新增 RequestPreviewStoreTests。先验证旧接口缺失，再覆盖通知、两个窗口交错写入、启动慢读、失败后读取已提交配置和停用。AppEnvironmentBootstrapTests 用内存库、无凭证配置经真实设置操作切换模型和关闭端点。定向 swift test --package-path Packages/LangoTraceUI --jobs 2 --filter 'RequestPreview|PageClosureStateTests'，SwiftFormat、SwiftLint、scripts/check-docs.sh。因涉及 AppEnvironment 组装，按原规则由 CI 跑一次全验证，不在本机重建应用。

## 风险与取舍

保存前立即清除展示，全部写入结束后重读已提交状态。保存失败也重读，预览读取出错保留不可用，不覆盖保存自身的结果。仅用户保存时增加一次本地配置读取，无外发。读操作通过异步依赖离开主线程，使用代次丢弃迟到结果。此处不监听应用外直接改库，不保证预览与未来点击之间配置不可变。

## 对抗复核和验证

新测试先因缺少 store 失败。首轮 40 项通过后，另从真实 AIRequestPreviewActions 回调验证，复现了构造器缺少主线程标记和未加载时提前遍历正文的问题。修复后在上述过滤器上追加 CompanionConsentPreviewTests、AIProviderSettingsActionsTests、AIProviderConfigurationBoundaryTests，共 54 项通过。对比变更前相同文件，SwiftLint 仍为 19 项原有警告，无新增种类或数量。6 个 Swift 文件通过 SwiftFormat。App 语法检查通过，三端构建和真实装配测试交给 CI。见[专项审查](../../review/rounds/2027-01-01-preview-profile-refresh/README.md)。
