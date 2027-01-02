# 语伴历史、候选和会话上下文完整性

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 授权与自审核

基于 #172 `e7a544c7`，沿用用户授权的分支、TDD、独立检查与本机验证。按 ADR-005、008，规范 005、007、008、009，存储 workflow、语伴滚动摘要和候选归属备忘录复核。#164 与 #172 已复现含 U+0000 的文本绑定被截断。语伴将记录作为上下文，同一问题可能影响记录选取、消息读写、摘要更新、删除和清空。当前消息写入 SQL 在单条和双条路径重复，需共用一次检查与写入逻辑。

## 方案与独立检查

- 在 Data 以真实内存库测试 U+0000 后缀的空间、记录、会话和消息 ID，不允许前缀命中。覆盖授权切换、用户输入与回复完整落库、摘要、候选、删除锚点与尾部。保持单次对话事务和摘要失效。可选弱关联非空时应属于同一会话，候选批次失败不得留下部分记录。
- 复核 SQLite 主键按字节比较与 Swift 规范等价的差异。预览时的历史修订必须与真实会话、空间及尾消息逐字节一致，等价拼写不能放过并发替换。验证正常文字、组合字符、空候选、无摘要与删除后弱关联。
- 使用各入口的未找到、不可用、删除冲突或不含内容的存储错误。不改变用户授权、触发 Provider 的时机、请求载荷、默认值、权限、导出、同步、schema 和跨空间画像策略。既有截断内容不回填。只在本地复核仓储，未调用外部服务。
- 本机 `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter Companion`，验证格式、文档与本地集成。专项核对数据、删除与上下文边界后再提交。合并到主干仍需 Build & Test。

## 实施与独立检查

代码快照 `f006832a792f48099297e6efbd42e99c419482ce`。原仓储新增五个测试产生 39 处失败。可复现含空字符的消息 ID 删除有效后缀、异常会话 ID 读取上下文、双消息保存前缀、过期摘要和回复被写回、候选绑定其他会话消息。单条和成对消息已共用入库检查。读取、写入与删除阻止按前缀命中，凭旧修订写入要求会话、空间、末条消息的 UTF-8 字节和画像开关均一致。

对抗检查使用相同显示文字、不同字节的末条 ID 替换原消息，旧修订必须失效。故意使回复无效，检查同一事务内用户消息回滚。第二个候选失败时不能留下第一个。额外验证未传修订时的写入、个人偏好不被覆盖、已有会话不使用多余的 ID 生成器及空会话第一次写入。Data 65 项通过，6 个变更 Swift 文件的格式与静态检查均通过。已核对原有系统级记忆和会话摘要边界，不改变清空后保留候选的规则。见[专项复核](../../review/rounds/2027-01-02-practice-companion-integrity/README.md)。

在本地组合代码 `d5b717a9c3d45bf95dcb056d7cb67574372cc9bf` 复核 macOS 装配。XcodeGen 生成后在独立 DerivedData 使用 Debug、arm64、两项并发、独立标识与禁用签名，`xcodebuild test` 按方法选择 AppEnvironmentBootstrapTests 的四个 testPortableTransfer 方法、testCompanionTranscriptOpensOnTheLatestPage、testCompanionSeedComesOnlyFromTheExplicitRoute、AppEnvironmentPracticeBootstrapTests 的 testBootstrapDoesNotFallBackToDisabledPracticeActions，另选 CompanionRequestBoundaryTests。共 11 项通过。窗口与隔离库升级复验见[交接](2027-01-02-docs-development-handoff.md)。未运行全量或启动 CI。
