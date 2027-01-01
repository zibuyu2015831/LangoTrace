# Prompt Preset 语言空间偏好持久化

状态：Verified
自审核状态：Reviewed
类型：feature
创建日期：2027-01-02
最后更新日期：2027-01-02

## 用户确认记录

用户已授权自主推进开发。本切片为 Prompt Preset 选择器提供长期数据边界，先落地语言空间级内置 preset 偏好持久化，不把选择写入全局 UserDefaults 或临时 SwiftUI 状态。

## 需求与现状

内置 Prompt Preset runtime 已接入生成和分析请求，但当前入口仍使用默认 preset。后续选择器需要按语言空间保存生成风格，切换空间时不能泄漏另一空间的偏好。

## 目标

- 在 Core 建立不依赖 AI package 的 Prompt Preset 偏好模型和 repository contract。
- 在 Data 增加语言空间隔离的 GRDB 表、v40 migration 和 repository。
- 支持读取、创建、覆盖和清除 generation task 的 preset ID。
- 通过外键保证物理清除语言空间时级联清理偏好，并在软删除期间保留可恢复配置。
- 只保存非敏感 preset ID 与更新时间，不保存 Prompt 正文、用户内容或 Provider 凭证。

## 不做什么

- 不新增 UI 选择器、内置 preset 文案或自定义 Prompt 编辑器。
- 不把偏好加入导出、同步或 Keychain。
- 不让 Core 依赖 LangoTraceAI，也不复制 AI Prompt Registry 的 Prompt 文本或版本常量。
- 不改变现有生成 / 分析默认行为。

## 方案自审核记录

- 使用 typed task + opaque preset ID，Core 负责空间边界，AI package 负责 ID 合法性和运行时 resolver。
- 表以 `(space_id, task)` 为主键，允许未来扩展其他 task，同时保证同一空间同一 task 只有一个当前偏好。
- 外键使用 `ON DELETE CASCADE`。当前语言空间删除语义是 soft delete，因此保留配置供未来恢复，物理清除时不留下孤立记录。
- repository 使用单事务 upsert，读取和写入走 DatabaseWriter seam，不直接暴露 GRDB 给 UI。
- 先写失败的 migration / repository 测试，再实现 Core contract、migration 和 repository。

## TDD / 测试落点

- `Packages/LangoTraceCore/Tests/LangoTraceCoreTests/PromptPresetPreferenceTests.swift`
  - 验证生成 task、输入校验和等价模型。
- `Packages/LangoTraceData/Tests/LangoTraceDataTests/PromptPresetPreferenceRepositoryTests.swift`
  - 验证 v40 表、按空间隔离、upsert、clear 和空间删除级联。
- `Packages/LangoTraceData/Tests/LangoTraceDataTests/AppDatabaseTests.swift`
  - 验证当前 schema 版本和表约束。

聚焦命令：

`swift test --package-path Packages/LangoTraceCore --jobs 2 --no-parallel --filter PromptPresetPreferenceTests`

`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter PromptPresetPreferenceRepositoryTests`

## 文档与审查影响

数据库 schema、迁移和 repository 变化命中数据存储专项审查。实现后更新 `docs/spec/007-data-storage-migration-export-and-attachments.md` 的当前事实，并在 plan 中记录导出 / 同步暂不纳入的边界。完整 `scripts/verify.sh` 交由 CI，开发机只跑 Core / Data 聚焦测试、文档检查和 lint。

## 剩余风险

UI 尚未读取或写入该偏好，当前入口仍使用内置默认 preset。自定义 preset 的存储、Prompt 正文安全边界、导入导出和同步需要独立方案。


## 实施与验证记录

- 实现 PR：[ #155 ](https://github.com/zibuyu2015831/LangoTrace/pull/155)。
- 分支提交：`cfdd84cf4d6a9321f084f0a5d64bdd46e0339710`。
- main 合并提交：`9a80274f`。
- CI Build & Test：run `53201614488`，通过。
- Core focused test：2 tests passed。
- Data focused tests：6 tests passed，包含软删除保留偏好与物理删除级联。
- AppDatabase tests：2 tests passed。
- `scripts/check-docs.sh`、`git diff --check` 和 targeted SwiftLint 通过。

UI 选择器和内置 preset 文案由后续 PR #156 承接，本方案不再保留未完成实现状态。
