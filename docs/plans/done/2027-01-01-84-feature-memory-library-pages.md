# 三端记忆库渐进读取与已掌握筛选

状态：Verified
自审核状态：Reviewed
类型：feature
创建日期：2027-01-01
最后更新日期：2027-01-01

## 自审核

用户授权自主推进。按平台入口和存储 workflow 核对 E7、E8、规范 002 至 004、006 至 010、ADR-004、页面清单、参考指南 §3.4、系统地图和方案 83。三端复用 DepositedMemoryList。保留各端导航与现有卡片，接入按需读取、全部或已掌握筛选和本空间搜索置顶。与全页滚动容器共用滚动区，避免新建第二个列表容器。已掌握筛选仅影响已沉淀卡片，不改变候选和统计。新搜索优先切回全部，关闭焦点恢复数据库顺序。

首批读取失败保留同范围旧值，续页失败可原地重试，切换范围清空旧内容，取消或迟到均不能写回。审查已发现旧的搜索导航测试混有源码字符串断言，保留与本任务无关的历史平台和阅读断言为后续迁移项，当前记忆测试只按行为验证。无迁移、远端请求或权限变化。

## TDD 与风险

先改 UI MemoryLibraryStateTests、MemoryDepositActionsTests、SearchNavigationTests 和 TimelineDepositTests。swift test --package-path Packages/LangoTraceUI --jobs 2 --filter 'MemoryLibraryState|MemoryReviewHosting|MemoryDepositActions|TimelineDeposit|SearchNavigation|CompanionDeposit'，App 组装跨包构建交 CI。SwiftFormat、SwiftLint、scripts/check-docs.sh。风险包括跨窗口插入/删除、加载更多中切换筛选、处理同 ID、键盘与读屏。更新系统地图、三端页面清单和验收表，做专项审查。

## 验证结果

先因缺少分页读取接口失败，接入后仅翻译检查未过。对抗测试发现 Swift 字符串规范等价的两种编码导致不同 SQLite 主键误合并。改为按字节去重、定位和校验，增加异空间请求拒绝，补齐六项八语言。UI 上述 37 项测试通过。Swift 6 对提取的 App 记忆操作装配做类型检查，SwiftFormat、scripts/check-docs.sh 通过，SwiftLint 无错误，原 AppEnvironment 长度与复杂度等存量警告未消除。见[专项审查](../../review/rounds/2027-01-01-memory-library-ui/README.md)。
