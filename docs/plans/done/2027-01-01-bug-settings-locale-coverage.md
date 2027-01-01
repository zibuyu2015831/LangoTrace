# 补齐设置和语言空间管理的界面语言

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户授权与自审核

按持续开发授权、规范 006 和 010、语言空间 ADR-004、语伴 ADR-008、设置状态投影备忘录以及现有系统文件、语伴授权和语言切换边界核对。发现设置元数据仍有英文回退。将范围扩到同一设置目录的外观选项、入口状态与空间删除提示。只改 UI 资源与验证，不改学习内容、目标语、权限、空间选择或删除行为。

## 复现、预期与根因

切换到德语等界面，设置项和删除提示应跟随界面语言，实际 40 个 settings 键只覆盖中英文。外观的下一步还向用户展示注册表开发计划。根因是资源缺译及历史实现说明残留。置信度：99%。除了排查源文件，还要走真实 locale 查找，排除已存在翻译但语言映射失效。当前空间删除与最后一个空间删除的结果不同，不得合并文案。语伴默认关闭，提到记录时避免暗示在未授权时自动读取。

## TDD 与验证

在 UI 的 Settings/SettingsLocalizationTests 先对所有 settings 键的语言集合和非空值、实际 locale 投影建立回归。分别核对主列表、语言空间、外观与语伴说明。新增翻译按通用设置和空间管理分开提交。用 swift test --package-path Packages/LangoTraceUI --jobs 2 --filter SettingsLocalizationTests，再按相关设置测试过滤。检查 JSON 重键、差异范围、变体、SwiftFormat 和文档。PR 按范围验证，真机动态字体与母语者复审仍需单独安排。

## 实施与复核

测试从实际的界面语言清单逐个加载目录并经 locale 解析。先报告 240 个缺项，通用设置 22 键更新后剩 108 个。补全语言空间管理 18 键后，95 个设置键在八语下逐个匹配，共 760 个组合。中英文改动限于外观下一步、语伴摘要及详情、三条删除提示。核对 GRDBLanguageSpaceRepository 的软删除与选取逻辑、LanguageSpaceManagementView 的最后一个空间优先分支，文案准确说明当前版本无恢复入口。语伴自动选题仍需允许。

UI 过滤 SettingsLocalizationTests、SettingsRowValuePresentationTests、AppearanceSettingsTests、LanguageSpaceManagementTests、InterfaceLanguageSettingsPageTests、consentLanguages、settingsCapabilityChromeUsesUILocalizationKeys，48 项通过。另以 JSON 重键拒绝解析，确认原顺序、注释和非目标键未变，新增翻译无控制字符或占位符，三类删除提示、三种外观、五种 AI 状态和语伴开关在各语言下均互异。SwiftFormat 及 SwiftLint 通过。

范围仅为 settings 前缀。目录其余部分仍有 694 键只有中英文。没有行为、权限、存储或导航变更，文档影响记录在此。真机辅助字号、系统对话框布局与母语审校尚未验证。
