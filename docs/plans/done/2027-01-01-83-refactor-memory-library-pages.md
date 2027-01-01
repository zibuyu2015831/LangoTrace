# 记忆库按键分页与搜索置顶

状态：Verified
自审核状态：Reviewed
类型：refactor
创建日期：2027-01-01
最后更新日期：2027-01-01

## 自审核

用户授权持续优化。按存储 workflow 核对 007 E7/E8、009、ADR-004/005、学习内容地图、架构备忘录、v34 和本地搜索规则。三端记忆列表经 App 一次性加载当前空间全部正文，搜索置顶只在全量结果中做。统计和复习分页无法减少这项开销。复用空间、删除时间、创建时间与 ID 复合索引，不加表或维护新快照。第一批仅增加 Core 契约和 Data 实现，保留原接口用于基准和现有调用。界面替换独立提交。

按创建时间、ID 倒序，不用偏移量。续页携带同一空间、筛选、置顶 ID 和数据库原始浮点排序键。第一批最多 50 张普通卡和一张同范围置顶卡，按请求可缩小，未命中不跨空间补取。全部与已掌握复用同一边界。首批和置顶同读事务。范围变更重读第一页，翻页期间新插入的更晚卡等待刷新。

## TDD 与风险

Data MemoryLibraryPageTests 先复现缺少分页协议，验证同时间、删除游标、新增、空间软删除、筛选、首屏以外命中与全量基准对照。LANGOTRACE_MEMORY_PAGE_BENCHMARK=1 swift test --package-path Packages/LangoTraceData --jobs 2 --filter MemoryLibraryPageTests，最终聚焦 MemoryLibraryPageTests|MemoryItemRepositoryTests、SwiftFormat、SwiftLint、scripts/check-docs.sh。全量交 CI。风险为同值主键排序、筛选稀疏、跨窗口变更与旧快照。无 schema 或导出变化。

## 验证与结果

初次测试缺少分页契约。落地后四项通过，再加两项对抗案例，置顶第一张时 50 张普通卡不多出续页，空间删除后旧续页失效。与仓库原有测试合计 23 项通过。SwiftFormat 与 scripts/check-docs.sh 通过。SwiftLint 只提示掌握的领域命名。见[专项审查](../../review/rounds/2027-01-01-memory-library-pages/README.md)。

本机内存 SQLite 合成数据 Debug 七轮交替中位数，一万张全部载入 144.449 毫秒，读取同序前 50 张 0.958 毫秒，首批读取约快 151 倍。十张全量 0.264 毫秒，分页 0.337 毫秒。这里比较不同工作量下的首屏数据成本，全部翻完没有同等收益。首屏还涉及统计、候选与 UI 渲染，本次只完成存储接口。
