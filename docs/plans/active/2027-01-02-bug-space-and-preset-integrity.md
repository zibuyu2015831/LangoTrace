# 语言空间名称、搜索与生成偏好的存储完整性

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 范围与授权

基于 #176 `6501d669`，依照用户持续开发、分支、小 PR、本地聚焦测试和 TDD 授权。按存储 workflow、规范 007、008、009、ADR-004、005、语言空间同步备忘录和 #164 复核。当前选择仍是本机状态，偏好仍是按空间和任务存放的不透明 ID，目录和可执行性由 AI 层负责。无新请求、日志、权限、凭证、schema、同步、导出或隐私删除变化。

## 实现前自审核

- 风险是创建返回值、重读值与实际写入不一致，异常空间 ID 可能读取别的空间、重建不可见空间的索引、覆盖或清除有效选择。先用含 U+0000 的名称、生成 ID、预设和有效空间 ID 加后缀验证原实现。普通空格、组合字符、字面反斜线和数字零必须可用。
- 在 Core 的严格输入校验中拒绝异常名称和偏好标识。草稿保持容错。生成的空间 ID 和名称查重参数在 Data 绑定前检查。记录与候选列表对错误空间不返回前缀数据，搜索的查询、预热与重建共用空间检查。保存与清除生成偏好在事务内阻止已软删除空间的过期写入，保留已有软删除后配置可读及物理删除级联语义。
- 避免只在页面检查或截去无效后缀。避免回填未知原值。复用现有错误类型，核对无正文的错误、原始选择与数据库未被改变。验证触及的仓储，不扩大到所有数据表。合并前保留主干验证门禁。

## 本机验证

- Core 运行 `swift test --package-path Packages/LangoTraceCore --jobs 2 --no-parallel --filter 'PromptPresetPreferenceTests|languageSpaceInput|languageSpaceValidation|languageSpaceName|languageSpaceDraftNormalization|languageSpaceNormalization|onboardingDraftCreatesLanguageSpace|languageSpaceMapsToPreview|deletedLanguageSpacesDoNotMap'`。
- Data 运行 `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'SpaceStorageIntegrityTests|PromptPresetPreferenceRepositoryTests|LocalSearchTests|LocalSearchIncrementalTests|LocalSearchWindowTests|repositoryAllowsDuplicate|repositoryStoresCurrent|deletingCurrentLanguageSpace|deletingFinalLanguageSpace|repositoryRepairsMissingCurrent|repositoryRejectsDeleted|repositoryUsesInjectedEpoch|databaseLocationUsesApplication'`。
- 复核索引版本、软删除、有效偏好与隔离，对照规范、格式和交接。两次测试串行使用有限并发，不跑全量或 CI。

## 结果与对抗复核

代码快照 `3943fdeae80e2bbc9fa9fc8bcd0fa9de34b069b8`。原 Core 9 处断言失败，Data 三项测试 29 处断言失败。另在第一轮修复后直接向 SQLite 写入带隐藏后缀的合法预设前缀，读回用例仍失败。现在读前用 instr 检查实际存储值，报错后可用合法选择覆盖。保持原偏好在软删除时可读，拒绝已删除或不存在空间的偏好变更。没有向请求增加字段。

Core 12 项、Data 60 项通过，另跳过 3 项按需搜索基准。格式调整后复跑本地回归手册中的 10 项空间与偏好测试通过。SwiftFormat 9 个文件通过，SwiftLint 14 条警告，无错误。未改 App 装配，不重复构建三端。见[专项审查](../../review/rounds/2027-01-02-space-and-preset-integrity/README.md)。
