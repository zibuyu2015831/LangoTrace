# 阅读导出按需读取正文

状态：In Progress
自审核状态：Reviewed
类型：refactor
创建日期：2027-01-02
最后更新日期：2027-01-02

## 授权与范围

用户恢复自主开发目标，要求分批 PR、本地聚焦测试并节约 CI。基于 #160 的 `58dc3d29`。核对规范 007、008、009、ADR-005、存储 workflow 和 E10 备忘录。沿用单快照、现有权限与字段白名单，不导出附件、凭证或派生数据。只改 Data 读取，不改 schema、同步、UI、导入限制、格式版本或校验算法。

## 自审核与测试

现有 readingDocumentExportSQL 对所有长正文投影后按 Swift 字符串序排序。分块写入时仍可能在返回第一行前把所有正文写入 SQLite 排序临时区，写出中断后浪费工作。先在 Data 的 PortableReadingCursorTests 用临时视图计数，证明第二遍输出遇首块失败时读取了后续文档。保持 checksum 所需的第一遍完整扫描，按同一快照内排序的轻量键逐项载入白名单字段，局部复用语句，核对 Unicode 顺序、行过滤、空间隔离、数组和分块输出一致、取消及失败传播。反例包括软删除、空正文、别的空间、未支持的格式。禁止依赖不保证顺序的连接、持久化系统排序规则、跨事务复用 rowid 或缓存正文。风险是很多小文档产生额外查询，须测量取舍。数组接口仍需持有最终数据，单篇超大正文仍会占用内存。

聚焦命令为 `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'PortableReadingCursorTests|LocalExportServiceReadingTests|LocalExportServiceTests|DeviceMigrationTests|ReviewProgressMigrationTests'`，另做语句计划、合成样本、格式、文档和 diff 检查。最终集成前的完整验证留给主干门禁。

## 复核与修订

第一轮探针在每篇 8 KiB 的 4 篇文档上复现投影 8 次。仅排序键再查正文可降到 5 次。但 2000 篇短文耗时从 31.02 ms 增至 68.00 ms。修订为按选中范围的列字节及行数决定路径，小集合保留顺序游标。用 4 篇 256 KiB 的反例验证大集合中断，改为检测不参与预算的日期列。短文路径单独验证投影与排序。只用字节数规划读取，不据此放行 JSON。支持 SQLite 早期版本回退，不新增迁移。
