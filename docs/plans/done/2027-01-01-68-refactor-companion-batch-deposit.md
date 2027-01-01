# 按当前展示范围原子沉淀语伴候选

状态：Verified
自审核状态：Reviewed
类型：refactor
创建日期：2027-01-01
最后更新日期：2027-01-01

## 依据和严格自审核

用户要求自主推进、性能优化和 TDD。核对规范 007、009、ADR-004/008、系统地图 §4.12 及 2026-06-26 语伴候选统一备忘录。该备忘录曾把候选目的地描述成系统级 learner_memory_facts，与已落地的空间级 memory_items 相冲突。照搬会扩大记忆作用域。保留候选表分离、来源弱链与未来统一评审面的讨论，补充当前事实，绝不写入系统级记忆或影响水平估计。

当前 App 重新读取整个空间的候选并逐项事务写入，另一窗口追加的不可见项目也会进入记忆，后续失败会留下已提交前缀。分两批交付。此批为 Data 事务和测试，后续由 UI 和 App 传递展示 ID。GRDBCompanionRepository 负责按空间重读来源，GRDBMemoryItemRepository 只负责共享 E7 快照插入逻辑，不引入对候选表的反向依赖。

- DATA-1 在 Data 的 Memory 目录新增候选批量沉淀行为测试，覆盖幂等、空间、未知 ID、重复、异窗口追加、跨块失败回滚、取消、来源删除、软删和快照一致性。已软删记忆不得被批量恢复。旧索引包含软删行，需跳过，禁止忽略其他写入约束。
- DATA-2 单事务内分块读取，复用已有五种映射与中性难度。避免输入超过 SQLite 参数限制。按需对比旧循环和批量的合成样本，记录写入和重复提交，不用绝对耗时断言。
- 聚焦 swift test --package-path Packages/LangoTraceData --jobs 2 --filter 'CompanionBatchDeposit|MemoryItemRepository|CompanionReflux'、SwiftFormat、SwiftLint、scripts/check-docs.sh。无 schema 修改、网络或权限变化。大批次占用单写者，验证按块取消和回滚。

## 实施与独立对抗检查

- 初始编译失败确认缺少受限批量接口。事务内每块至多 400 个 ID，只使用参数绑定。按指定 ID 读取当前空间的候选和沉淀标识，缺失、重复或跨空间均拒绝。复用 MemoryDepositInput 映射和同一预编译插入语句。返回新增数，跳过已存在和已软删来源，既有进度不变。
- 两窗口同时写入 420 条仅新增一批。取消测试、空弱链、跨空间及触发器拒绝第 1001 条均通过，失败后整批重试成功。31 项通过。SwiftFormat 通过，SwiftLint 保留原有复习 API 和行长提示。文档修正候选目的地，等待后续操作入口接入。
- LANGOTRACE_DEPOSIT_BENCHMARK=1 启用内存库对比。500 条、五组新库、Debug、本机中位数。原 App 调用顺序与新批量写入分别为 73.28 和 13.61 毫秒。重复执行为 54.93 和 1.96 毫秒。包含旧路径全空间重读，不含 UI 刷新和磁盘同步。
