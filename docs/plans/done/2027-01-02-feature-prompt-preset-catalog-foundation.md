# Prompt Preset 内置目录基础

状态：User Approved
自审核状态：Reviewed
类型：feature
创建日期：2027-01-02
最后更新日期：2027-01-02

## 用户确认记录

用户已授权对项目进行自主整体推进，不要求逐项确认方案。本切片只登记现有已实现 Prompt 的稳定元数据，不改变请求路径或隐私边界。

## 需求与现状

项目已有多个固定 Prompt Registry，但没有统一的 Prompt Preset 元数据目录。现有请求通过各自 service 直接引用 registry，后续 UI 选择器、请求预览和导入导出无法从一个稳定入口枚举能力、版本和隐私范围。

## 目标与范围

- 在 LangoTraceAI 建立统一的内置 Prompt Preset 描述模型和目录。
- 覆盖当前已经存在的学习材料、阅读解释、照片写作、语伴和回译点评 Prompt。
- 为每个目录项记录稳定 ID、版本、schema version、任务类型、请求预览要求、是否附带附件和长期记忆。
- 提供按 ID 查找和按任务筛选的纯函数 API。

不在本切片实现用户自定义 Prompt 持久化、Prompt 编辑器、Provider 请求改造、UI 选择器、同步或导入导出。现有 service 继续使用原有 registry，避免改变实际 Prompt 文本和请求行为。

## 证据与约束映射

- `docs/spec/005-ai-provider-prompt-and-privacy.md` §4.2 要求 Prompt Preset 具备 ID、任务类型、版本、来源和隐私能力边界。
- `docs/workflows/add-prompt.md` 要求 registry 元数据可测试、敏感变量不进入 metadata。本切片只写非敏感静态元数据。
- `docs/decisions/005-local-first-and-user-owned-providers.md` 要求外发能力继续经过既有 Provider 和显式请求路径。

## 实施方案

1. 新增 `PromptPresetDescriptor`、任务枚举和来源枚举。
2. 新增 `PromptPresetCatalog`，以现有 registry 常量作为 ID、版本和 schema 事实源。
3. 添加 AI Package 单元测试，覆盖唯一 ID、查找、任务筛选、版本映射和隐私标记。
4. 更新 `docs/prompts/README.md` 登记目录入口。

## 严格方案自审核记录

审核日期：2027-01-02
审核方式：主会话自审核
审核轮次：双轮
未使用隔离审查的原因：当前可用审查代理均已完成前一轮主干审计，新增切片范围很小且只读现有 registry。

第一轮发现：

- P1：若目录复制 Prompt 文本或自行维护 ID，会形成第二事实源。已修订为引用现有 registry 的静态常量。
- P2：若把用户内容或自由文本写入 descriptor，会违反日志与隐私边界。已修订为只保存静态非敏感 metadata。

第二轮发现：

- P1：目录项必须和实际 registry 保持测试约束。测试将逐项核对 ID、版本和 schema。
- P2：新 API 暂不接 UI，不能宣称 Prompt Preset 已完整可选。计划明确记录为基础目录，不改变现有功能。

是否允许进入实现：是。用户已在当前会话授权自主推进，切片不改变核心产品或隐私决策。

## TDD / 测试落点

先失败用例位于 `Packages/LangoTraceAI/Tests/LangoTraceAITests/PromptPresetCatalogTests.swift`，覆盖目录完整性、ID 查找、任务筛选和隐私标记。生产代码位于 `Packages/LangoTraceAI/Sources/LangoTraceAI/PromptPresetCatalog.swift`。

聚焦验证：

```sh
swift test --package-path Packages/LangoTraceAI --jobs 2 --no-parallel --filter PromptPresetCatalogTests
```

补充验证：SwiftFormat、SwiftLint、`scripts/check-docs.sh`、`git diff --check`。

## 文档影响检查

新增目录入口和当前已登记 Prompt 列表，不改变产品主参考、ADR 或请求隐私规范。若后续接入 UI 选择器、用户自定义存储或导入导出，应另建 active plan 并重新进行方案审核。

## 完成标准

- 目录元数据只来自现有 Prompt Registry。
- AI Package 聚焦测试通过。
- Prompt 文档入口和 plan-vs-shipped 对账完成。
- 不产生新的网络请求、数据库迁移或敏感数据路径。
