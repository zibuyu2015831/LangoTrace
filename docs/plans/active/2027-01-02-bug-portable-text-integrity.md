# 记录、记忆和阅读资料的文本完整性

状态：In Progress
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 依据与范围

用户恢复自主开发和本地聚焦测试。当前 #163 基线 `c361ca25`。按规范 007、008、009、ADR-005、E10 和存储 workflow 核对。GRDB 当前 String 参数通过负长度的 sqlite3_bind_text 绑定，读回使用 C 字符串，嵌入 U+0000 时可能成功写入截断的文本。已有主键保护，但明文可交换字段也会影响全文索引、阅读结构、复习和备份正确性。

## 自审核结论

在 Data 的 PortableTextIntegrityTests 中先构造带正确校验值的包，针对记录标题/正文/场景、记忆词句/备注/双语例句、阅读标题/正文断言预览与直接合并均拒绝，混合包不能写入部分数据。另测本机新增、编辑、记忆沉淀和阅读导入，核对失败后仍能看到原始内容及有效 Unicode 往返。确认复现后在写入数据库前使用共用文本校验。拒绝并让调用者修正，不能静默删字符或替换，也不扩大到其他控制符。保留既有悬空来源处理。无新 schema、导出格式、权限、日志、请求或新错误文案。检查 SwiftLint、格式、文档和 diff。

命令为 `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'PortableTextIntegrityTests|LocalExportServiceTests|LocalExportServiceReadingTests|GRDBReadingLibraryRepositoryTests|GRDBLearningContentRepositoryTests|GRDBMemoryItemRepositoryTests'`。暂不恢复此前已经截断的数据。该数据层保护不覆盖其他业务表或所有字符串读取，也不改变 UI 对未知存储错误的呈现。全量验证留待合并门禁。

## 对抗复核扩展

语伴批量沉淀先使用候选 ID 查库，事后再检查写入值已经太晚。测试用 c1 后带 NUL 和后缀的 ID 与另一个有效候选组成选择，实际错误写入两项。需在查询之前对空间及每个候选拒绝截断。沿相同原因检查记录、记忆、阅读和语言空间的删除入口，确认无效后缀不能影响相同前缀的真实对象。对已有 notFound / unavailable 语义沿用现有错误。使用现有包内测试，增加 CompanionBatchDepositTests、MemoryItemRepositoryTests 及对应顶层方法筛选。此项不调整有效空间的回退规则。
