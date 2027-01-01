# 统一真实设置和预览数据的能力目录

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户授权和自审核

本轮持续开发授权包含架构和错误纠正。按规范 006、009、ADR-005、设置状态投影备忘录、现有投影读取架构核对。历史 dev 分支在 d81ed6d1 有同一问题的修复，但旧分支导入导出是只读占位，未接入当前异步投影。直接套用旧目录会丢失真实导入导出入口状态。现有 language preference 与 appearance 均为真实本机设置，应修复底层状态并统一元数据。用户界面当前值、是否具备凭证和网络健康仍由各自投影负责。不更改 Store、路由、词条、凭证、网络、授权、数据库或本地化格式。

## 复现、预期和风险

从 GRDB 桥和投影取界面语言，实际标为 mockOnly，预期 ready。根因是静态目录未跟上设备设置实现，且夹具另有一套相同键列表。置信度：99%。核对 SettingsRowValuePresentation、SettingsCapabilityDetailView、真实与内存路径的静态定义，排除具体空间缺少 Provider 的原因。必须保留真实导入可操作、同步未开放、内存夹具只读与未装配时空数组的差异。替代方案为只改一行状态，但重复目录仍可能漂移。

## 测试与影响

先在 Data 的 SettingsCapabilityTests 中验证真实桥、静态投影、内存夹具和九类设置元数据。采用内部穷举映射，避免新增公共入口和主线程 I/O。先运行 swift test --package-path Packages/LangoTraceData --jobs 2 --filter settingsCatalog，再定向覆盖已有能力与投影回归，核查 UI 资源中的键、SwiftFormat、SwiftLint 和文档。远程 Build & Test 按依赖关系验证。仅更新设置投影备忘录，不涉及 schema 或新设置入口。

## 实施与独立审查

测试先复现真实路径的两条失败断言，修复后 settingsCatalog、settingsCapabilities、defaultSettingsCapabilities、SettingsCapabilityProjectionTests、LearningContentProjectionReaderTests 合计 18 项通过、1 项无关性能基准默认跳过。真实 GRDB 桥与异步入口共用同一投影，夹具与未装配路径独立核对。按 kind 枚举顺序一次生成静态目录，用穷举 switch 要求新增能力明确声明状态。未增加公共 API。

核对 9 类 27 个详情键，均有英文和简体中文，22 个覆盖八种界面语言。语伴两项和外观三项仍有语言回退。键的映射与 LocalizedChrome 现有规则一致。SwiftFormat 通过，SwiftLint 为旧投影方法长度与空仓库方法行长两项提示。更新设置状态投影备忘录。静态目录未改数据库、权限、设置当前值读取、请求与导航，专项影响检查记录在此。
