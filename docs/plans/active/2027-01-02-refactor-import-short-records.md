# 短记录文件的导入预览

状态：In Progress
自审核状态：Reviewed
类型：refactor
创建日期：2027-01-02
最后更新日期：2027-01-02

## 授权和依据

用户授权分支开发、分批提交、自主选择、TDD、逐项对抗检查，要求相关测试放在本机。#170 `00f2b21c` 的分批准备已降低文件峰值，但合成的 2 万逆序短记录从约 141 ms 增至 151 ms。已对照规范 007、008、009、系统地图、ADR-005、存储 workflow、E10 备忘录、分批读取与面板方案。沿用原始文件限额、权限、预览绑定和写事务。

## 自审核和实施约束

- 先本地测量分批解码、规范校验、文本判空、ID 冲突查询和完整准备。分别比较全新库与已有内容。只调整有证据的热点，保留对照数据，不将数据库局部收益外推到全部场景。
- 候选优化为空表和重复 SQL 准备、集合扩容和非空文本判断。空表必须是当前读快照下整个表都没有行，不能按空间、未删除记录或数量推断。预览完成后出现冲突仍须拒绝整次写入。维持每次绑定至多 400 个 ID，保留 Swift 去重与 SQLite 精确标识符语义。字符检查以 Foundation 原行为为准，不裁剪实际内容。不得变更校验字节、放宽 NUL 检查、添加索引或缓存用户数据。
- 先在 Data 测试测量并增加可失败的 SQL 数量和边界用例，覆盖空库、部分冲突、软删除、跨空间占用、Unicode、超长空白及预览后新增。再改生产代码，分别复核错误、取消、回滚、乱序校验和三版本准备。只记录合成样本统计。
- 本机运行 `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'PortablePackageReaderTests|PortableImportValidationTests|LocalExportServiceTests|LocalExportServiceReadingTests|PortableTextIntegrityTests'`，按需单独测量，检查 SwiftFormat、SwiftLint、文档和集成树。无 schema、权限或公开 API 变化，专项文档影响在本方案记录。合并前由主干流程完成 Build & Test。
