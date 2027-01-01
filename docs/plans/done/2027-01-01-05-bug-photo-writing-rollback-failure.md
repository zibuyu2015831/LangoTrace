# Photo writing rollback failure state

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

用户已授权对当前项目持续开发、直接修复架构和功能问题，并要求采用 TDD、拆分 PR、在远端 Build & Test 运行时并行推进。因此本方案无需再次等待确认。

## 需求或 bug 描述

照片记录保存会先创建 learning entry，再导入照片。照片导入失败时会尝试删除刚创建的 entry。当前回滚删除也失败时使用 `try?` 静默吞掉删除错误，调用方只能看到普通的照片导入失败，无法区分回滚失败，且孤立 entry 风险没有显式状态。

## 现状、复现与预期

复现方式：让 `importPhoto` 抛错，再让 `deleteEntry` 抛错，调用 `PhotoWritingSaveCoordinator.save`。

实际行为：抛出 `PhotoWritingSaveError.photoImportFailed`，回滚错误被丢弃。

预期行为：保存失败仍然阻止导航，并以可区分的错误类型明确表示回滚失败，保留底层 entry ID 供诊断和后续恢复路径使用。

## 根因与置信度

根因是 `PhotoWritingSaveCoordinator.save` 在导入失败分支中对 `deleteEntry` 使用 `try?`。置信度：99%。证据来自当前生产代码和已有照片保存测试。

备选原因是 repository 自身可能已经在事务中回滚 entry。当前 coordinator 通过独立的 `createEntry` 和 `importPhoto` 闭包编排，不能假定跨调用事务，因此仍需处理回滚失败。

## 目标、范围和非目标

目标是让照片保存失败的回滚结果成为稳定、可测试的领域错误，并保持现有成功路径和导入失败路径兼容。

范围包括：

- 为回滚失败增加 `PhotoWritingSaveError.rollbackFailed(entryID:)`。
- 导入失败且回滚成功时继续抛出 `photoImportFailed`。
- 导入失败且回滚失败时抛出带 entry ID 的回滚错误。
- 补充聚焦单元测试。

非目标包括数据库事务重构、自动修复孤立 entry、UI 复杂错误诊断页面和全量验证脚本。

## 证据与决策依据

- `Packages/LangoTraceUI/Sources/LangoTraceUI/PhotoWritingSaveCoordinator.swift` 在导入失败分支使用 `try? deleteEntry`。
- `PhotoWritingView` 已保留保存失败状态，现有通用文案可以继续覆盖新错误，不扩大 UI 变更。
- 该修复只改变失败分类，不发送照片、不改变数据 schema，也不触碰 Provider 或同步边界。

## 约束映射与验证路径

- 遵循 `docs/README.md` 的 TDD、本地优先和 focused verification 约束。
- 单元测试放在 `Packages/LangoTraceUI/Tests`，不运行本机重型 `scripts/verify.sh`。

## 严格方案自审核记录

审核日期：2027-01-01  
审核方式：主会话自审核，结合当前代码、已有测试和文档入口核验  
审核轮次：双轮  
未使用隔离审查的原因：本轮是局部、无 schema、无 Provider 的错误分类修复，现有并行审查槽位已完成此前搜索、测试和 UI 审计。  
发现摘要：P1 是回滚失败被静默吞掉，可能留下孤立记录。P2 是 UI 暂不区分该错误，但当前通用保存失败提示仍准确，避免扩大范围。P3 是未来可增加诊断事件，暂不纳入。  
写回修改：增加带 entry ID 的错误类型和明确回归测试，保持导入失败兼容。  
仍需用户确认的问题：无，用户已在本会话授权持续实施。  
是否允许进入实现：是。

## TDD / 测试落点

先在 `Packages/LangoTraceUI/Tests/LangoTraceUITests/PhotoWriting/PhotoWritingSaveFlowTests.swift` 新增 `photoWritingSaveSurfacesRollbackFailure`。测试让导入和删除都失败，预期抛出 `PhotoWritingSaveError.rollbackFailed(entryID:)`。随后修改 coordinator 通过 `do/catch` 保留回滚失败。

聚焦验证命令：

```sh
swift test --package-path Packages/LangoTraceUI --filter PhotoWritingSaveFlowTests
```

完整验证由 GitHub Actions 的 Build & Test 执行，本机不运行 `scripts/verify.sh`。

## 实施方案

1. 新增先失败的回滚错误测试。
2. 增加领域错误 case，并在 coordinator 中区分回滚成功和失败。
3. 运行照片保存测试、文档检查和 diff 检查。
4. 创建 PR，等待远端 Build & Test。
5. CI 通过后合并 PR，再单独归档本方案。

## 文档影响检查

本变更不改变产品、架构、数据 schema、Provider、权限、同步或发布边界。仅需完成 active plan 到 done 的归档，并运行 `scripts/check-docs.sh`。

## 完成标准

- 回滚失败测试先红后绿。
- 现有照片导入失败和成功测试通过。
- focused package test、文档检查和 diff 检查通过。
- PR 的 Build & Test 通过并合并。
- 方案归档到 `docs/plans/done/`。

## 完成后的剩余风险

该错误仍由通用保存失败文案展示，用户不会看到 entry ID。entry ID 只用于错误对象和测试，后续如需诊断面板可另立方案。

## 实施记录

- `c7f9c2f` 在照片导入失败时区分回滚成功和回滚失败，并通过 `rollbackFailed(entryID:)` 保留已创建记录 ID。
- `PhotoWritingSaveFlowTests` 12/12 通过，新增回滚失败回归测试。
- PR #36 已合并，合并提交 `a56707b1c6519293db77e40c811bc2483bae6794`，Build & Test、Docs & Sanity 均通过。
