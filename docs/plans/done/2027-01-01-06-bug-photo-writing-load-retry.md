# Photo writing photo-load retry

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

用户已授权持续开发、直接修复项目问题、采用 TDD 和拆分 PR。该局部修复无需再次确认。

## 需求或 bug 描述

照片选择器的 `loadTransferable` 失败后，页面会显示失败提示，但没有重试入口。用户只能重新打开选择器并尝试选择其他项目，无法直接重试当前仍然可用的 `PhotosPickerItem`。

## 现状、复现与预期

复现方式：在 `PhotoWritingView` 中选择图片，使 `PhotosPickerItem.loadTransferable` 抛错。

实际行为：`photoLoadState` 进入 `.failed`，页面只有静态文案。

预期行为：失败状态提供重试按钮，重新使用当前选择项加载。取消、成功和重新选择路径保持不变。

## 根因与置信度

根因是失败视图没有 action，且没有重新递增 `photoLoadGeneration` 的入口。置信度：98%，证据来自当前 `PhotoWritingView` 和已有失败状态测试。

## 目标、范围和非目标

目标是补充失败状态的重试能力和本地化文案，并用状态测试和源码边界测试锁定行为。

范围包括 `PhotoWritingPhotoLoadState` 的重试语义、`PhotoWritingView` 的重试 action 和中英文文案。

非目标包括改变图片压缩、Photos 权限、媒体 artifact schema、AI 图片处理和全量 UI 自动化。

## 约束映射与验证路径

- 遵循 `docs/README.md` 的 TDD 和本地 focused verification 约束。
- 失败状态继续保持用户可见，不自动发送照片给 Provider。

## 严格方案自审核记录

审核日期：2027-01-01  
审核方式：主会话自审核，核对现有 photo-load state、View 和测试  
审核轮次：双轮  
未使用隔离审查的原因：PR #36 已占用远端验证，本切片是同一功能的独立 UI 状态补强，范围小且无跨模块影响。  
发现摘要：P1 是失败状态缺少恢复动作。P2 是当前没有 View host 测试，因此用纯状态测试和源码边界测试覆盖 action 与 key。P3 是可在未来加入真实 Photos picker 手动验证。  
写回修改：增加 `canRetry` 语义、重试 generation action 和本地化 key。  
仍需用户确认的问题：无。  
是否允许进入实现：是。

## TDD / 测试落点

先在 `Packages/LangoTraceUI/Tests/LangoTraceUITests/PhotoWriting/PhotoWritingPhotoLoadStateTests.swift` 增加失败状态可重试测试，并在 `PlatformViewHardeningTests` 增加 `PhotoWritingView` 含重试 action 和 key 的源码边界测试。随后修改状态、View 和 `Localizable.xcstrings`。

聚焦验证命令：

```sh
swift test --package-path Packages/LangoTraceUI --filter PhotoWritingPhotoLoadStateTests
swift test --package-path Packages/LangoTraceUI --filter PlatformViewHardeningTests
```

完整验证由远端 Build & Test 执行，本机不运行 `scripts/verify.sh`。

## 实施方案

1. 添加失败状态重试测试并确认先失败。
2. 添加 `canRetry`、`retryPhotoLoad()` 和重试按钮。
3. 添加中英文重试文案。
4. 运行两个聚焦测试、文档检查和 diff 检查。
5. 创建独立 PR，等待远端 Build & Test。

## 文档影响检查

仅涉及 UI 失败恢复和本地化，不改变产品、架构、数据、Provider、权限、同步或发布边界。完成后归档本方案。

## 完成标准

- 失败状态测试先红后绿。
- UI 源码边界测试通过。
- focused tests、`scripts/check-docs.sh` 和 `git diff --check` 通过。
- PR Build & Test 通过并合并。
- 方案归档到 `docs/plans/done/`。

## 完成后的剩余风险

真实 Photos 框架的失败注入仍需在模拟器手动验证。重试仍依赖当前 `PhotosPickerItem` 尚未失效，失效时用户可重新选择图片。

## 实施记录

- `4ece262` 为照片选择器加载失败增加重试 action、本地化文案和 `canRetry` 状态语义。
- `PhotoWritingPhotoLoadStateTests` 2/2、`PlatformViewHardeningTests` 12/12 通过。
- PR #37 已合并，合并提交 `caf7ac9fbe531d282c2eea2d42aee871be42c3f6`，Build & Test、Docs & Sanity 均通过。
