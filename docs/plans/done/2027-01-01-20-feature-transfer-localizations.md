# 文件操作的八种界面语言

状态：Verified
类型：feature
自审核状态：Reviewed
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

按用户授权独立推进。遵循 006、010 与 009。延续三端 JSON 操作，保持设备界面语言与学习内容语言独立，文件格式和空间边界不变。

## 严格方案自审核记录

1. 设置标题有八种语言条目但六项仍显示英文。文件操作、确认、隐私提示、侧栏与面板只有中英文，英文回退可能掩盖缺译。按 InterfaceLanguagePreference.supportedLanguageCodes 检查原始资源。检查设置与导航标题一致，禁止错误的格式参数，保留两个整数的含义和顺序。
2. 回查长文案换行、双计数、明文敏感内容、空间限制和无覆盖语义。此前 CI 发现的工程措辞检查需覆盖新前缀。保留现有键名与系统选择器行为。无需改写持久化、导航或平台结构。
3. 先增加 ThreePlatformPresentationCopyTests 观察缺译，后补齐翻译。定向运行 swift test --package-path Packages/LangoTraceUI --filter 'ThreePlatformPresentationCopyTests|PortableTransferTests|InterfaceLanguageSettingsPageTests'，检查 SwiftFormat、SwiftLint、文档。PR 验证编译。母语审校、辅助技术及真机窄屏验收仍独立进行。

## 验证记录

红灯为 32 个键缺译、6 个标题英语回退。补齐 198 个语言值后，三个套件共 19 项通过。独立比较修改前后资源树，键集合和顺序一致，只有预期的 33 个键变化，中文、英文保持原值。格式、静态检查与链接检查通过。

## 合并与验证

[PR #52](https://github.com/zibuyu2015831/LangoTrace/pull/52) 已合并，[Build & Test](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53079733270) 通过。
