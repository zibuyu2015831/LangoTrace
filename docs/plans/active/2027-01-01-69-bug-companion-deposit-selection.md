# 语伴批量加入记忆绑定展示清单

状态：In Progress
自审核状态：Reviewed
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 授权与严格自审核

用户授权继续分支开发与定向测试。核对 #98 接口、候选统一备忘录、规范 004、007、009、ADR-008 和系统地图 §4.12。App 在点击后重查整个空间的清单，会混入用户没有看到的候选。写入和结果回读的晚到错误也可能覆盖重载后的状态。沿用已展示的全部候选和现有徽标，传递明确 ID，持久化只使用数据库来源。候选来源弱链、跨空间隔离、中性难度按 #98 实施。

- UI-1 先写 CompanionDepositStoreTests，覆盖不可见候选不能写、请求 ID、写入和回读分别在重载后返回、旧操作覆盖新错误和重复提交。旧回调不改写新状态，不回滚用户已确认的数据库写入。
- APP-1 先在 CompanionRequestBoundaryTests 验证两个窗口的候选变化和确认范围，再替换 App 循环。禁用空批，失败保留现有读回行为。新语义返回本次新建数，不把已有记忆或软删项算作新建。
- 验证 swift test --package-path Packages/LangoTraceUI --jobs 2 --filter Companion、Swift 前端解析、SwiftFormat、SwiftLint、scripts/check-docs.sh，App 集成交 CI。专项审查事务与系统地图。风险为大清单会携带较多 ID，未来如分页需要按展示范围单独确认。
