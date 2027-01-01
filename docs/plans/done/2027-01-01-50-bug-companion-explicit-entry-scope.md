# 限定语伴记录授权的有效范围

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录和范围

用户授权连续开发、优化及分支交付。父分支为 #79。遵循 ADR-005、ADR-008、spec/005、008、workflows/add-ai-provider。沿用已有记录带入、脱敏及主动选题授权，无新请求类别、提示词、权限、备份和数据库结构。

## 复现、证据与决策

打开记录 A 的语伴后退出，不发送，再从普通入口打开并发送第一条消息。AppEnvironment+Companion.loadCompanionSendState 在历史为空时直接读 thread.sourceEntryID。预期只响应当前入口，实际可能重用旧记录。已有会话也会忽略新选择的 B。GRDBCompanionRepository.entryBody 仅按 ID 查找，languageContext 未排除软删空间。置信度 99%，依据是持久化弱引用和读取条件，独立授权的主动话题也可能选到 A，回归需区分两条路径。

## 严格自审核、约束映射与验证路径

- PRIV-1 将授权放在 CompanionChatStore 的单次入口，通过 CompanionChatActions 传到 App。仅首次成功发送消耗授权，失败保留给同一次重试，成功清空或删除后撤销。页面身份包含语言空间与路由。持久化来源只标记创建时的来源。禁止共享可变授权缓存，避免多窗口串用。
- PRIV-2 Data 对有效空间、显式记录及当前会话同时校验。拒绝跨空间、已软删或缺失的显式记录，阻止回退到随机话题。无效请求在凭证和传输前中止。App 测试使用内存库与合成文本，无外发。
- TDD 先让 GRDBCompanionRepositoryTests 复现跨空间创建和软删空间读取，再让 CompanionChatStoreTests 的同域测试验证授权消费、清空和重试。运行 swift test --package-path Packages/LangoTraceData --jobs 2 --filter GRDBCompanionRepositoryTests 及另一次 UI 包的 --filter Companion。App 装配、受影响包和平台编译走远端 Build & Test。
- 完成标准为上述不变量通过、核对 Provider 边界并完成 docs/review 专项审查，包含 #79。剩余风险为外发后不可追溯撤回，真机和多窗口布局需人工验证。

## 实施记录

- Data 红灯覆盖跨空间和软删，共 6 处断言失败。拆出 GRDBCompanionRepository+Context，创建及复用时在写事务内校验。聚焦 GRDBCompanionRepositoryTests、CompanionTopicCandidateRepositoryTests、CompanionRefluxMigrationAndRepositoryTests 共 31 项通过。
- UI 先用 CompanionEntryScopeTests 暴露发送参数缺失。用单个发送闭包代替两条装配路径，保留取消回调。Companion 61 项通过。SwiftFormat 检查 9 个文件通过，SwiftLint 无错误。
- 独立反查历史非空、普通入口、并行页面、旧来源软删和摘要等待时编辑。App 在回复前按原空间重新取正文并逐字节比对。AppEnvironmentBootstrapTests 使用内存库，App 语法检查通过，编译和执行交给 PR CI。检查引擎继续对带入正文脱敏。外发请求无法事后撤回，设备多窗口仍需人工验收。
