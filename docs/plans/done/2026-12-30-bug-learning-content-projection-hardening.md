# 任务方案：学习内容投影对抗式硬化

状态：Completed
自审核状态：Reviewed
类型：bugfix
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

本方案属于用户授权的架构与性能综合优化范围，是 `2026-12-30-refactor-learning-content-projection` 完成后对抗式审查发现问题的立即硬化，不改变产品主流程或隐私边界。

## 发现与目标

对 projection reader / Store 做 adversarial review 后发现：

1. projection 模式下 `selectEntry` 跳过 bridge selection state，同一 Store 的 refresh 可能丢失用户选择。
2. `practiceSession(for:)` 仍可能绕过 projection cache，回到主 actor 同步 repository read。
3. 句子查询动态生成 `IN` 参数，材料数量超过 SQLite bind 上限会使整次 projection 失败。
4. projection read 失败没有统一 diagnostic event，缺少数据层故障证据。
5. create / delete 后如果 follow-up projection 失败，已写入的 mutation 可能不立即反映到 UI。

目标是修正这些边界，同时通过测试锁定 selection、cache、bind-limit 方案和失败诊断。

## 非目标

- 不迁移 DatabaseQueue 到 DatabasePool。
- 不引入照片缩略图 API 或流式导出 API。
- 不改变数据库 schema、migration head 或学习内容字段语义。
- 不把底层 SQLite read 强行中断。取消仍通过“不应用旧结果”保证 UI 一致性。

## TDD 落点

- `Packages/LangoTraceData/Tests/LangoTraceDataTests/LearningContentProjectionReaderTests.swift`
  - 句子查询使用 join 后可处理超过 bind 参数上限的材料集合。
  - projection 读取失败记录 `learning_content.repository_read_failed` 诊断事件。
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/LearningContentStoreTests.swift`
  - projection 模式显式 selection 保持在 Store 内并穿过 refresh，兼容同步路径继续写回 repository selection seam。
  - projection 模式的 practice session 从 rendering cache 构造，不触发同步 practice session read。
  - create / delete 后的本地快照在 follow-up projection 失败时保持一致。

## 自审核记录

- P1 选择语义：projection 模式保留 Store 内的 transient selection，不在显式选择时触发同步 repository read。无 projection loader 的兼容测试路径继续写 repository selection。projection reader 仍把首次选择视为当前空间最新 entry，跨 Store 重建的 transient 选择恢复继续由后续选择状态方案承接。
- P1 绑定参数：以当前语言空间 / current material 的 join 查询句子，彻底移除动态 `IN` 列表。
- P2 故障诊断：reader 捕获非取消错误并记录非敏感 operation / category，再将错误交给 Store 保留旧快照。
- P2 写后一致性：create / delete 先更新 Store 本地快照，再触发异步 refresh，避免数据库已变更而页面仍展示旧记录。
- 验证：Data / UI focused tests、完整 Data / UI package tests、macOS build、check-docs 和 diff check。

## 剩余风险

projection 仍以 DatabaseQueue 为底层读写器，初始加载期间页面没有专门的可见 loading phase。后续如需要更强的首屏反馈，可独立增加 Store load state 和三端空态区分。

## 实施记录

- `selectEntry` 现在在 projection 模式保留 Store 内的 transient selection，并拒绝不属于当前 projection 的 stale entry。无 projection loader 的兼容路径继续使用 repository selection seam。
- `practiceSession` 在 projection 生产路径从 rendering cache 构造，避免重复同步 material read。
- material sentence 查询改为按 space/current material join，不再使用动态 `IN` bind list。memory、practice、readiness 同时校验 candidate、entry、material 的空间和 entry 关联。
- projection reader 读取失败会记录非敏感 `learning_content.repository_read_failed` diagnostic event，并继续把错误交给 Store 保留旧快照。
- create / delete 先更新 Store 本地快照，再触发异步 refresh，follow-up projection 失败不会把页面留在已删除或未显示的旧状态。
- Data 新增 bind-limit、cross-space / cross-entry isolation 和 failure diagnostic tests。UI 新增 selection、practice cache 和 mutation fallback tests。
- 已通过 `swift test --package-path Packages/LangoTraceData --disable-sandbox`，296 tests / 34 suites。
- 已通过 `swift test --package-path Packages/LangoTraceUI --disable-sandbox`，636 tests / 100 suites。
- 已通过 `xcodebuild -scheme LangoTrace-macOS -destination 'platform=macOS,arch=arm64' build`。
- 代码提交 `6b068c4f9b9dd87e1dca3c33b29a6c6326364b89` 和 selection 收口提交 `14372e5dcfb28c498026ada59436e50b0955a46b` 已推送到 `origin/arch/performance-review`，专项审查文档随后单独提交。
