# 拦截与取消操作使用本次生成风格

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 范围和自审核

从 #177 `2fd0c23e` 开始。依据用户授权、Prompt 工作流、规范 005、008、009、ADR-005 与生成风格方案。GRDB 操作行按 operation_id 首次写入时固定 prompt_id。若生成在入口受阻，或取消早于 started 写入，现有动作只提供 kind，App 会使用默认 ID。后续设置变化也不能作为正在运行的请求依据。

在 UI 生成入口取一次显式覆盖值或已确认风格。用区分生成和重新分析的枚举传给两种回调，取消读取正在运行的操作快照。App 验证生成 ID，仅接受已登记项或缺省自然表达。重分析固定原 ID。日志和持久化不接收未经校验的值。无新 Prompt、权限、schema、外发数据、UI 布局或 Provider 请求。

先在 UI 测试验证超长拦截与运行中取消携带原风格，另用本地 macOS App 测试检查 GRDB 操作记录、未知值不落库和分析隔离。运行 `swift test --package-path Packages/LangoTraceUI --jobs 2 --no-parallel --filter 'LearningContentStoreCancellationTests|LearningContentStoreOperationOwnershipTests|LearningContentStoreTests|PromptPresetSelectionTests'`。仅本机聚焦验证，不触发 CI。旧记录的真实风格无法反推。

## 实施与专项复核

代码快照 `5ce4f767bc67d9c0070c9bc1b9d440cab1e0ade9`。生成输入、被拦截的操作及运行中的操作使用同一份选择。App 的生成入口、拦截和取消共用已登记 ID 校验。检查了 GRDB 的首次插入与同 ID 更新行为，没有修改冲突策略或旧记录。重新分析不接受生成风格。无新增权限、外发字段、凭证访问或数据库迁移，专项检查记在本方案。

- 初始测试在缺少操作预设类型时编译失败。按上面的过滤条件运行本地 UI 测试，4 组 39 项通过。覆盖超长输入阻断、第二次请求被拦截、挂起后切换风格再取消、过期结果丢弃和保存失败。
- 合并各分支后，原启动测试类达到 473 行，超过 SwiftLint 450 行错误阈值。将新增的操作测试单独放在 `PromptPresetOperationTests`，保留原有预览和拒绝未知预设的测试入口，不下调规则。
- XcodeGen 重新生成测试目标，同时带入此前项目文件缺少的 LocalSearchIntegrationTests 与 CompanionRequestBoundaryTests 引用。与日志分支组合后再生成没有差异。使用 macOS arm64 Debug 聚焦 `PromptPresetOperationTests/testEarlyExitsUseTheConfirmedPromptAndRejectUnknownMetadata` 和 #177 两项预览及未知预设测试，共 3 项通过。实际在内存 GRDB 验证超长失败、取消、缺省、分析四条操作，拒绝写入任意文本及错用的分析 ID。
- 本地组合快照 `ba2ad0b96467c6b922d398f39449e51bea3feaeb`。96 个变更 Swift 文件格式检查通过，SwiftLint 104 条警告，无错误。新增生产文件变动通过 iOS SDK 语法解析。macOS 隔离空库、模拟双空间 v40 升级、再启动各检测到可见窗口。v41 索引、外键、测试记录及正式书面偏好通过核对。未用真实凭证、iOS 构建、签名沙盒或历史用户库。未触发远端 CI。
