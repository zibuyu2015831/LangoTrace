# 练习会话和文本作答的存储完整性

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 授权与自审核

用户要求持续开发、TDD、独立复核和本地聚焦测试。基于 #171 `cb13bb67`，对照存储 workflow、规范 007、008、009、ADR-005、练习录音与作答备忘录、#164 和当前装配。作答属于本地练习证据。当前记录、记忆和阅读对 GRDB 文本绑定已有防截断检查，练习仓储仍直接绑定输入、会话标识和材料快照，需验证是否会保存前缀或关联到错误对象。

## 测试与实施边界

- 先用 Data 的 PracticeTextAttemptRepositoryTests 和 GRDBPracticeRepositoryTests 在真实 GRDB 内存库写含 U+0000 的合成作答、引用和快照。核对失败后原文、编号和进度，覆盖完整会话、录音、空间与材料 ID，确保不能凭前缀读取、恢复或完成别的对象。回译仍应丢弃差异和收听字段，只校验实际入库值。正常组合字符、跨行、表情和字面反斜线零逐字节保持。
- 复用 StorageText，写入前拒绝有问题的正文和内部生成 ID，错误不带输入。外部无效 ID 保留不存在、不可用或空结果语义。核对回译与听写提交失败能重试。存储契约不变，无 schema 或权限变化，无新增日志、同步、导出、AI 请求，不能恢复此前已截断的内容。媒体文件提交和语伴另行复核。
- 本机 `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'PracticeTextAttemptRepositoryTests|GRDBPracticeRepositoryTests|GRDBPracticeReadinessTests|EntryPracticeStatusTests'`，必要时补充聚焦覆盖。用 SwiftFormat、SwiftLint、文档检查和专项复核收口。不运行全量，最终合并前仍须通过 Build & Test。

## 实施与专项复核

代码快照 `62b7df2de663ccf00cafbdfc9ebda0bf4073e01e`。原仓储四组回归出现 39 处失败，额外生成 ID 测试有 4 处失败。复现了作答只保存前缀、错误推进进度、异常会话命中有效录音并完成等情况。新增共用文本检查，实际入库的会话快照、作答、参照、听写差异和生成 ID 拒绝 U+0000。读写入口按各自的缺失语义处理无效 ID。回译仍先丢弃评分与收听信息。

独立对抗检查在有效会话已存在时提交变造的句子 ID 或原文，不能借助恢复路径绕过检查。核实合法的重试编号连续、Unicode 与换行逐字节保持、异常输入不会覆盖上一份作答、未改变录音完成标记。Data 33 项通过。UI 源码未变，用现有 UI 测试构建和模拟保存失败动作，过滤 `persistenceFailureKeepsRevealedState|persistenceFailureKeepsComparedState|retryReturnsToListeningAndHidesReference|retryReturnsToAnsweringAndHidesReference` 复核 4 项通过。没有把这四项当作新仓储的 UI 集成测试。

同步补充规范 007、测试手册和交接。SwiftFormat 通过，SwiftLint 仅变更前已有的 8 条警告，无错误。未改写历史库，不恢复已截断内容。检查范围为练习仓储与进度查询，不包含底层媒体文件提交和语伴内容。无新增日志、权限或网络路径。
