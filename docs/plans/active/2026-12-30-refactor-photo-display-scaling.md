# 任务方案：照片展示下采样与缩略图回退

状态：Done
自审核状态：Verified
类型：refactor
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

用户已授权当前分支进行架构和性能综合优化、重构、分批提交、远程推送和对抗式验证。本方案处理上一轮性能审查记录的照片展示剩余风险，不改变照片外发、EXIF 清理、local-only artifact 或导出策略。

## 需求与现状

`docs/review/rounds/2026-12-30-followup-performance-hardening` 的 HARDEN-02/HARDEN-03 已将照片读取移到 utility task，但当前 `PhotoDisplayActions.loadPhotoData(entryID)` 仍返回完整文件 Data。entry card 只显示 44×44，却可能读取并解码原图。`GRDBEntryPhotoAttachmentRepository.photoRelativePath` 使用 `COALESCE(thumbnail, original)`，thumbnail metadata 或文件损坏时没有回退到 original。

## 目标

- 把照片展示请求改为带 `maxPixelSize` 的 Sendable request。
- Data repository 返回按 thumbnail 优先、original 回退排列的候选相对路径，允许物理文件缺失时继续尝试原图。
- App 侧在 utility detached task 中以 ImageIO 从 URL 直接生成有上限的 JPEG Data，不把大原图完整读入主 actor。
- Entry card 请求 256px 级预览，详情页请求 1600px 级展示，取消和旧 entry 保护保持不变。
- 保持现有调用方可测试、无照片时返回 nil、损坏候选继续尝试下一个候选。

## 非目标

- 不迁移 DatabaseQueue 到 DatabasePool。
- 不改变照片导入 pipeline 的原图和 256px thumbnail 生成规则。
- 不把照片发送给 AI，不改变 photo-writing assist 的显式发送门槛。
- 不实现完整附件主数据、导出或同步。

## 证据与约束映射

- review finding `HARDEN-02/HARDEN-03`：照片预览已取消安全，但 Data display API 仍可能读取较大原图。
- `docs/spec/007-data-storage-migration-export-and-attachments.md`：媒体 artifact local-only、路径由 Data / App 管理，UI 不直接持有绝对路径。
- `docs/spec/008-permissions-local-privacy-and-diagnostics.md`：照片默认留在本地，AI 外发只经显式 photo-writing assist seam。
- `docs/spec/004-swiftui-architecture.md`：View 只消费 action seam，图片 I/O 不进入 SwiftUI body。

## 实施方案

1. 在 UI package 新增 `PhotoDisplayRequest(entryID:maxPixelSize:)`，将 `PhotoDisplayActions` loader 签名改为接收 request。
2. 在 Data repository 新增 `photoRelativePaths(forEntryID:)`，返回 thumbnail 和 original 的去重候选，并只投影 ready、未失效 artifact metadata。
3. 在 AppEnvironment 增加 `PhotoDisplayImageLoader`，使用 `CGImageSourceCreateThumbnailAtIndex` 从候选 URL 生成 JPEG Data。读取失败、无文件或无法解码时继续尝试后续候选。
4. EntryCard 请求 256px，EntryDetailView 请求 1600px。保留 `.task(id:)` 和 `Task.isCancelled` 检查。
5. 先写 Data / AppTests / UI source-boundary 失败测试，再实施生产代码。

## 严格方案自审核记录

审核日期：2026-12-30
审核方式：主会话自审核，结合上一轮 export/photo 子代理审查结论
审核轮次：第一轮和第二轮
发现摘要：

- P1：完整 Data 读取仍可能造成列表内存峰值。修订为基于 URL 的 ImageIO thumbnail 生成，并按页面请求尺寸区分。
- P1：thumbnail metadata 失效或文件丢失时 `COALESCE` 无法回退。修订为候选路径列表和逐候选文件尝试。
- P2：改变 action 签名会影响测试 seam。只改变 UI public seam 并更新所有仓库内调用，保留 disabled default。
- P2：图片解码不能运行在 SwiftUI body。修订为 App utility task，UI 只接收 Data。

TDD 落点：

- `Packages/LangoTraceData/Tests/LangoTraceDataTests/PhotoAttachmentRepositoryTests.swift`
  - thumbnail 优先并包含 original fallback candidates
  - invalidated thumbnail 被排除
- `LangoTraceAppTests/PhotoDisplayImageLoaderTests.swift`
  - 生成的 Data 不超过请求尺寸
  - 第一候选损坏时回退第二候选
  - 所有候选失败返回 nil
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/PhotoDisplayActionsTests.swift`
  - `PhotoDisplayRequest` 的边界归一化、action request 传递和 EntryCard / EntryDetailView 的尺寸约束

验证命令：

```bash
swift test --package-path Packages/LangoTraceData --disable-sandbox --filter PhotoAttachmentRepositoryTests
swift test --package-path Packages/LangoTraceUI --filter PhotoDisplayActionsTests
xcodebuild test -project LangoTrace.xcodeproj -scheme LangoTrace-macOS -destination 'platform=macOS' -only-testing:LangoTraceAppTests/PhotoDisplayImageLoaderTests CODE_SIGNING_ALLOWED=NO
scripts/check-docs.sh
git diff --check
```

完整三端验证遵循仓库 CI 策略。macOS host test 在本机只作为当前 App target 改动的聚焦证据。

## 实施与验证结果

- `swift test --package-path Packages/LangoTraceData --filter PhotoAttachmentRepositoryTests`：7 tests passed。
- `swift test --package-path Packages/LangoTraceUI --filter PhotoDisplayActionsTests`：3 tests passed。
- `xcodebuild test ... -only-testing:LangoTraceAppTests/PhotoDisplayImageLoaderTests`：3 XCTest passed。
- `scripts/check-docs.sh` 和 `git diff --check`：待文档提交完成后运行。

## 文档影响检查

- 完成后新增照片展示专项 review round，并更新 `docs/review/INDEX.md`。
- 更新 `docs/architecture/002-system-map.md` 的照片展示数据流和性能事实。
- 不更新 ADR 或产品主参考。隐私和 artifact policy 不变。

## 剩余风险

- UI 仍使用 Data 作为 image seam，单次请求仍会生成一份受上限约束的 JPEG Data。
- 原图 fallback 仍可能在 thumbnail 缺失时产生 1600px 数据，无法避免一次本地解码。
- 真实 iOS / iPadOS GPU 和内存曲线需要 CI 或 Instruments 进一步验证。
