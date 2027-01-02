# 拦截与取消操作使用本次生成风格

状态：In Progress
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 范围和自审核

从 #177 `2fd0c23e` 开始。依据用户授权、Prompt 工作流、规范 005、008、009、ADR-005 与生成风格方案。GRDB 操作行按 operation_id 首次写入时固定 prompt_id。若生成在入口受阻，或取消早于 started 写入，现有动作只提供 kind，App 会使用默认 ID。后续设置变化也不能作为正在运行的请求依据。

在 UI 生成入口取一次显式覆盖值或已确认风格。用区分生成和重新分析的枚举传给两种回调，取消读取正在运行的操作快照。App 验证生成 ID，仅接受已登记项或缺省自然表达。重分析固定原 ID。日志和持久化不接收未经校验的值。无新 Prompt、权限、schema、外发数据、UI 布局或 Provider 请求。

先在 UI 测试验证超长拦截与运行中取消携带原风格，另用本地 macOS App 测试检查 GRDB 操作记录、未知值不落库和分析隔离。运行 `swift test --package-path Packages/LangoTraceUI --jobs 2 --no-parallel --filter 'LearningContentStoreCancellationTests|LearningContentStoreOperationOwnershipTests|LearningContentStoreTests|PromptPresetSelectionTests'`。仅本机聚焦验证，不触发 CI。旧记录的真实风格无法反推。
