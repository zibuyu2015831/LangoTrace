# 文件导入校验的内存与取消

状态：Implemented
自审核状态：Reviewed
类型：refactor
创建日期：2027-01-02
最后更新日期：2027-01-02

## 用户确认记录

用户恢复自主开发，允许分批 PR，优先本地聚焦验证，节省 CI。基线为 #164 的 `5528d150229ba159d943cffbf0425458c63eb0d5`。依据规范 007、008、009、ADR-005、存储 workflow、E10 备忘录和已归档的流式导出方案。

## 评估与自审核

预览和直接导入在解码后再次排序并编码整类对象。目前取消检查仅在整包校验两侧。评估目标为保留现有文件字节、三种模式、规范排序和先验证再写的事务约束，同时降低大文件峰值。用既有增量校验器按 ID 顺序逐行处理，已排序时避免复制，乱序时优先排序索引。保留不变的旧数组校验入口作兼容对照。每个类别、遍历和排序期间都应能响应取消。编码异常不得按空数据处理，取消不得变成损坏提示。不在文件中信任外部传入的排序、计数、校验或权限。无新表、迁移、Provider、网络、临时明文文件和权限。单对象编码与初次 JSON 解码仍会占用内存。未来完整流式导入须保留 E10 中已确认内容的一次性绑定。

## TDD 和独立验证

先在 Data 的 PortableImportValidationTests 建立合成输入并单独测量大文档、密集短记录的旧预览。对比排序、可取消遍历与无效编码的失败用例。保留空类别、三类混排、分解 Unicode ID、转义、日期、复习信息、校验失败和误报验证，重跑已有导入冲突与回滚测试。检查新旧同样本耗时、进程峰值 RSS 和是否需要优化短记录路径，禁止用绝对耗时作 CI 门禁。

使用 `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'PortableImportValidationTests|LocalExportServiceTests|LocalExportServiceReadingTests|PortableTextIntegrityTests'`，基准用独立进程和 opt-in 开关。检查格式、文档、diff。最终主干验证保留 PR 门禁，本轮不触发 CI。

## 第一轮反例与修订

在本机 Debug 中，长文预览进程峰值从 251904000 字节降至 118849536 字节，短记录从 93224960 字节降至 71778304 字节。但短记录耗时从 122.51 增至 161.80 ms。单独扫描 120 篇 256 KiB 合成正文的 UTF8View.contains(0) 用时约 404 ms。优化需保留 #164 的 NUL 检查、空指针和 Unicode 边界。改用定长内存搜索，补测零长度、任意偏移和组合字符。

现有 Core 增量校验器每项新建编码器，编码单元素数组再复制去掉方括号。对既有三种有固定对象结构的快照直接编码，复用只配置一次的编码器。不得修改旧版数组校验函数或手工实现加密算法。先用长短样本和导入取消失败测试确认问题，增加 Core 兼容边界测试，先验证与老数组逐字节校验等价，再改实现。单独用 Core 的 ImportExportTests 和 PortableReadingDocumentSnapshotTests 检查。若性能回归仍明显则进一步调整。

## 验证结论与复现

[PR #165](https://github.com/zibuyu2015831/LangoTrace/pull/165) 的代码快照为 `22581c295dc5d612c56302cfc7bc74261cefc0f2`。先复现排序和逐项处理不能及时停止、无效日期未抛错。修正后沿用旧数组实现作为对照，三类快照有无数据的八种组合、逆序 ID、Unicode、转义和复制增量写入器均兼容。无序输入排序索引，顺序检查及排序每 256 次检查取消，遍历按项检查。原有事务内冲突复核、回滚和三种文件模式通过。补测 UTF-8 范围内任意位置的空字符，边界外字节不参与查找。SwiftFormat 通过，SwiftLint 仅有原有长行和文件长度两条警告。

- `swift test --package-path Packages/LangoTraceCore --jobs 2 --no-parallel --filter 'ImportExportTests|PortableReadingDocumentSnapshotTests'` 通过 9 项。
- `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'PortableImportValidationTests|LocalExportServiceTests|LocalExportServiceReadingTests|PortableTextIntegrityTests|ExportByteLimitTests|PortableReadingCursorTests|CompanionBatchDepositTests.invalidSelection'` 通过 66 项，另 6 项性能样本默认跳过。清理测试写法后复跑 `PortableImportValidationTests|LocalExportServiceTests.benchmarkPreparedImport` 通过 5 项，另跳过 2 项，和前者重叠。
- 以 `LANGOTRACE_IMPORT_SAMPLE=long swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter PortableImportValidationTests.measurePreview` 单独启动进程，另一次把 long 改为 short。旧版使用同样合成输入和测量方法。macOS Debug 内存库，计时仅包含预览，每进程运行六次去首取中位数。峰值是 getrusage 进程最大驻留集，包含测试框架和输入生成。

| 样本 | 旧预览 | 新预览 | 旧峰值 | 新峰值 |
| --- | --- | --- | --- | --- |
| 120 篇 256 KiB 文档，文件 31479745 字节 | 466.67 ms | 64.73–66.59 ms | 240.2 MiB | 113.2–146.1 MiB |
| 20000 条逆序记录，文件 3320245 字节 | 122.51 ms | 122.50–122.97 ms | 88.9 MiB | 68.4–69.6 MiB |

旧样本各一进程。优化后长文四进程、短记录两进程。长文约快 7 倍，短记录耗时持平。结果不外推到设备文件系统或完整导入。初次 JSON 解码和单对象编码中途仍不可取消。详见[专项审查](../../review/rounds/2027-01-02-portable-import-validation/README.md)。
