# 语伴请求等待期间的配置变更保护

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 授权和严格自审核

用户已授权按分支持续开发。检查 ADR-005、008、AI 工作流、规范 005、008、009 及滚动摘要备忘录。语伴在文本请求和提取中分别读取默认配置，等待凭证后仅复查对话版本。生成摘要后再次发送时也可能沿用旧配置。记忆和话题授权已在最终回复前判断，需在读取附加资料前先判断一次。

- AI 层只保存本轮请求对应的非敏感端点参数和凭证引用。ID、URL、模型等按原始 UTF-8 比较，拒绝已停用、移除、跨配置或清理中的凭证，其他能力及验证元数据不影响文本请求。无密钥的本机配置仍可用。密钥仅由原有 Keychain 路径解析。
- App 层统一提取与发送的配置解析。等待凭证后、跨摘要异步边界后核对，变化时按现有不可用状态退出，保留草稿，不自动改发新 Provider。外发种类、预览、Prompt、诊断字段保持不变。不承诺取消已发送的内容。用户在两次独立操作间切换提供方时，历史内容披露仍需独立评估。
- 先写 AIProviderRequestTargetTests 覆盖同 ID 编辑、等价编码、清理态与元数据变化。App 测试用内存数据库在获取凭证时替换目的地址，不建立网络连接。对抗检查配置移除、取消和无凭证路径。聚焦 swift test --package-path Packages/LangoTraceAI --jobs 2 --filter 'AIProviderRequestTargetTests|AIProviderConfigurationServiceTests|Companion'、SwiftFormat、SwiftLint、App 解析和 scripts/check-docs.sh。AppTests 与平台验证交 CI。

## 实施和独立对抗检查

AI 测试首次因缺少请求目标类型失败。实现复用探测使用的输入映射。额外检查两个同用途端点、重复凭证、跨配置、清理态、规范等价但字节不同的模型名，拒绝继续。只修改显示名或验证时间保持有效。提取和对话共用凭证等待后的核验。摘要后再核对一次。回复前的附加资料读取与实际发送分别检查授权。清除 loadPersona 不可达的默认值，原有 GRDBCompanionRepositoryTests 已覆盖默认配置。

AI 聚焦 79 项通过，SwiftFormat、Swift 前端解析与复用缓存的语伴装配及新增 App 测试片段类型检查通过。SwiftLint 保留旧文件长度和复杂度提示。App 实际执行与三端编译交 CI。专项审查见 2027-01-01-companion-provider-freshness。
