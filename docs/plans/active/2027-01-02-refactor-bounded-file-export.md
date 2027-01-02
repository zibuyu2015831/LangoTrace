# 文件导出尽早拒绝超过上限的内容

状态：Implemented
自审核状态：Reviewed
类型：refactor
创建日期：2027-01-02
最后更新日期：2027-01-02

## 授权和范围

用户授权自主分批开发、本地验证和节约 CI。基线 #162 的 `ee772650`。遵循规范 007、008、009、E10 备忘录和 ADR-005。当前面板在流式输出回调才检查 32 MiB，无法避免先为超限大库排序、生成全量校验和并缓存前缀。保留文件限制、既有错误文案、快照、用户主动导出及三种模式的授权范围。无新增权限、数据库写入、对象、日志、网络、附件或格式变化。

## 实现前自审核

- UI 将已有文件预算传给 App，App 传到 Data 并将专用错误映射回 tooLarge。UI 本身继续检查，不能信任自定义导出实现。通用流 API 默认无上限，保留原有调用能力。调用者须丢弃失败的部分输出。
- 只在同一数据库快照、UTF-8 文本且 SQLite 提供 octet_length 时用选中记录、卡片、内联阅读的必写文本字节做保守下界。不能把 UTF-16 字节、已删除项、跨空间内容、不可见的来源 ID、排除的元数据、未授权的复习信息计入。复用查询谓词，避免范围漂移。不能以估算代替编码后的实际字节检查。保留严格 JSON 预算，支持等于上限，通过减法检查溢出。无法估算时只做实际检查。
- Data 的 ExportByteLimitTests 用小预算、分块回调、特殊字符、跨空间/删除及多种模式验证拒绝前零交付、精确边界、重试、未设置预算的兼容性。UI PortableTransferTests 检查传值和备用拦截，AppEnvironmentBootstrapTests 检查真实装配。先让行为测试失败再完成算法。对抗检查极端整数和只在转义后超限。关注额外扫描和单篇大正文编码峰值。
- 分别用 swift test --package-path Packages/LangoTraceData 或 Packages/LangoTraceUI --jobs 2 --no-parallel --filter 聚焦上述套件及导出回归。复用本地组合工程执行单个 macOS App 测试。格式、文档、diff 检查。完整验证依赖最终合并门禁，不主动跑全量或触发 CI。

## 复验记录

生产代码快照 `6a9c82cc52f8faccb23ed138125706283fea788b`。初始 Data 测试出现 16 处行为断言失败，UI 未下传小预算。修复后：

- Data 使用 `LANGOTRACE_BUDGET_BENCHMARK=1` 和 filter `ExportByteLimitTests|LocalExportServiceTests|LocalExportServiceReadingTests|PortableReadingCursorTests`，逐项核对 56 项通过，另外 4 个非目标基准跳过。复测 ExportByteLimitTests 单独 5 项通过。覆盖 Int.min、零、Int.max 块大小、三种模式的精确上限和差一字节、超限后重试、其他空间、删除和 PDF 排除。未配置上限的服务仍能输出大文件。
- UI 使用 `PortableTransferTests|ReviewTransferControlsTests`，20 项通过。组合分支 `8aeb588e38730c3fb1b95e228c6330154f11d651` 用 Xcode 的 macOS Debug 单测 `LangoTraceAppTests/AppEnvironmentBootstrapTests/testPortableTransferActionsShareCurrentDatabaseAndRespectConfirmedSpace`，1 项通过。确认小预算映射为 tooLarge、没有输出、可按默认预算重试和按目标空间预览。未点击系统保存面板。
- 本机 Debug 内存库 144 篇各 256 KiB，总正文 36 MiB。校验 32 MiB 门槛，回调只累计字节并在越界前抛错，两组各 6 次去首取中位数。仅回调限额 139.61 ms，新路径 0.157 ms。复测 137.42 ms 和 0.148 ms。回调收到 32 MiB 和 0 字节。测试只衡量明显超限时的快速拒绝。正常导出会多两条合计查询，尚未测量文件库的峰值内存。
- 规范 007、回归清单及交接记录同步。无需调整 ADR、数据迁移、隐私授权或文件格式。首次计算下界不支持的环境仍执行精确字节限制。校验值与原版一致。
