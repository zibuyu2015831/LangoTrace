# iPhone 和 iPad 接入本地 JSON 文件

状态：Verified
类型：feature
自审核状态：Reviewed
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

按用户自主推进授权，从 Mac 文件面板 #50 分支继续，沿用 002、003、004、006、007、008、009、010 和平台页面 workflow。保留导出备忘录中的主数据、附件和凭证边界。

## 严格方案自审核记录

1. iPhone 复用已有设置详情导航与 PhonePage，iPad 复用侧栏和工作台主区，右栏只显示操作说明。Mac 保持原生文件面板和工作台入口，独立设置窗口仅给出工作台指引。三端共享同一文件、内存限制、确认和状态实现，避免两个新数据写入通道。
2. 反查紧凑宽度、文字放大、键盘、取消、账户空间切换和写入失败。按钮提供原生触控高度且能换行。原空间持有内容刷新回调，切换空间重建页面。只允许系统选取文件，保持本地、同空间、无覆盖规则，用户主数据其他 CRUD 生命周期不变。内存演示仓库无文件能力，生产投影与之区分。
3. 先在 PortableTransferTests 和 LearningContentProjectionReaderTests 增加跨端路由、真实状态反例。仅运行 swift test --package-path Packages/LangoTraceUI --filter 'PortableTransferTests|PageClosureStateTests|InterfaceLanguageSettingsPageTests' 与 Data 单一投影断言。核对页面清单、入口、权限与本地化，PR 验证双 iOS 设备编译和应用装配。真机 iCloud 文件提供者、超大字体和系统对话框需手测。

## 验证记录

移动路由、生产能力投影先失败。独立复查发现取消任务在开始执行前仍会访问文件或调用导出，新增回归用例观察到访问，再将取消检查前移。Data 单一投影测试和 UI 6 套 81 项通过，覆盖空间管理、页面入口、预览、取消和界面语言。SwiftLint 和 SwiftFormat 无阻断错误。三端共用同一实现，状态机与视图移除 Mac 前缀。

## 合并与验证

[PR #52](https://github.com/zibuyu2015831/LangoTrace/pull/52) 已合并，[Build & Test](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53079733270) 通过。
