# 语伴批量加入记忆绑定展示清单

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 授权与严格自审核

用户授权继续分支开发与定向测试。核对 #98 接口、候选统一备忘录、规范 004、007、009、ADR-008 和系统地图 §4.12。App 在点击后重查整个空间的清单，会混入用户没有看到的候选。写入和结果回读的晚到错误也可能覆盖重载后的状态。沿用已展示的全部候选和现有徽标，传递明确 ID，持久化只使用数据库来源。候选来源弱链、跨空间隔离、中性难度按 #98 实施。

- UI-1 先写 CompanionDepositStoreTests，覆盖不可见候选不能写、请求 ID、写入和回读分别在重载后返回、旧操作覆盖新错误和重复提交。旧回调不改写新状态，不回滚用户已确认的数据库写入。
- APP-1 先在 CompanionRequestBoundaryTests 验证两个窗口的候选变化和确认范围，再替换 App 循环。禁用空批，失败保留现有读回行为。新语义返回本次新建数，不把已有记忆或软删项算作新建。
- 验证 swift test --package-path Packages/LangoTraceUI --jobs 2 --filter Companion、Swift 前端解析、SwiftFormat、SwiftLint、scripts/check-docs.sh，App 集成交 CI。专项审查事务与系统地图。风险为大清单会携带较多 ID，未来如分页需要按展示范围单独确认。

## 补充自审核

系统地图与 MemoryWorkspace 显示写入后的刷新需要显式推进 revision。旧语伴只更新自己的徽标，同一窗口既有记忆列表和统计可能延续旧快照。补充 UI-2 行为测试，限定同空间有新增时使候选、列表和统计失效，未涉及 Entry，不刷新记录筛选。由三端共用根容器注入本窗口刷新行为，不使用全局广播。不改启动路由或入口身份。现有语言空间和启动恢复源码断言涉及其他路径，不新增和扩展这些断言，后续按功能迁移。

## 实施和独立验证

初始测试因请求仍是字符串失败。实现后用两个可控暂停点分别覆盖写入与读回过期。另加任务调度前替换候选清单的对抗用例，补上点击快照及二次核对。用同空间、异空间、零新增、失败和非零新增验证投影失效范围。写入成功即通知工作区，徽标读回失败不会撤销通知。App 侧增加两个窗口先后提取的集成验证。

整合 #96、#97 与阅读测试修复后，聚焦 Companion、TimelineDepositTests、SearchNavigationTests、DeriveBandSourceTests、ReadingDocumentStoreAITests、LanguageSpaceContentStoreBinding、LaunchRecoveryPresentation 共 131 项通过。SwiftFormat、解析和文档检查通过。仅保留 App 既有复杂度和长度提示。专项审查见 2027-01-01-companion-batch-deposit。
