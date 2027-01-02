# 练习会话和文本作答的存储完整性

状态：In Progress
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 授权与自审核

用户要求持续开发、TDD、独立复核和本地聚焦测试。基于 #171 `cb13bb67`，对照存储 workflow、规范 007、008、009、ADR-005、练习录音与作答备忘录、#164 和当前装配。作答属于本地练习证据。当前记录、记忆和阅读对 GRDB 文本绑定已有防截断检查，练习仓储仍直接绑定输入、会话标识和材料快照，需验证是否会保存前缀或关联到错误对象。

## 测试与实施边界

- 先用 Data 的 PracticeTextAttemptRepositoryTests 和 GRDBPracticeRepositoryTests 在真实 GRDB 内存库写含 U+0000 的合成作答、引用和快照。核对失败后原文、编号和进度，覆盖完整会话、录音、空间与材料 ID，确保不能凭前缀读取、恢复或完成别的对象。回译仍应丢弃差异和收听字段，只校验实际入库值。正常组合字符、跨行、表情和字面反斜线零逐字节保持。
- 复用 StorageText，写入前拒绝有问题的正文和内部生成 ID，错误不带输入。外部无效 ID 保留不存在、不可用或空结果语义。核对回译与听写提交失败能重试。存储契约不变，无 schema 或权限变化，无新增日志、同步、导出、AI 请求，不能恢复此前已截断的内容。媒体文件提交和语伴另行复核。
- 本机 `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'PracticeTextAttemptRepositoryTests|GRDBPracticeRepositoryTests|GRDBPracticeReadinessTests'`，必要时补充聚焦覆盖。用 SwiftFormat、SwiftLint、文档检查和专项复核收口。不运行全量，最终合并前仍须通过 Build & Test。
