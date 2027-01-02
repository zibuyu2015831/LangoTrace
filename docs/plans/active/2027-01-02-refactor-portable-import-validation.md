# 文件导入校验的内存与取消

状态：In Progress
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
