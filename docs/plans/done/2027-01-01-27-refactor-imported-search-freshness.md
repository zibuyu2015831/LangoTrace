# 补齐文件导入与本地搜索的联动回归

状态：Verified
类型：refactor
自审核状态：Reviewed
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

按用户要求独立对抗复查，采用 007 的 E7、E9、E10 和规范 009。不改生产代码、文件范围、网络或持久化。仅 Data 包测试。

## 严格方案自审核记录

1. 现有测试分别覆盖写入和 FTS 更新。若在同一包同时新增记录及记忆，记录的触发器可能掩盖记忆写入漏更新。先索引两个空空间，分两次导入，第二次只有记忆为新增行。预览不能写，旧 ID 不能导致多余重建，只有目标空间可查。
2. 先在一次性内存测试库停用记忆插入触发器，确认新增测试准确捕获陈旧结果，随后移除故障注入，复跑正常路径。只允许试验数据库，不触碰 App 或其他进程。运行 swift test --package-path Packages/LangoTraceData --filter 'LocalSearchTests|LocalExportServiceTests'，检查格式与文档，PR 核对只选 Data。

## 验证记录

故障注入使记忆组、命中 ID 和目标空间修订号三个断言失败。移除注入后两个套件实际通过 33 项，按默认设置跳过独立性能基准 1 项。格式调整后单独重跑新增回归通过，改动行无 SwiftLint 报警。

## 合并与验证

[PR #57](https://github.com/zibuyu2015831/LangoTrace/pull/57) 已合并，[Build & Test](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53082960205) 通过。
