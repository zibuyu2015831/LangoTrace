# 文档审查：照片展示下采样与缩略图回退

审查类型：专项审查
日期：2026-12-30
代码快照：daf0b32
状态：Verified
当前事实源：`docs/plans/done/2026-12-30-refactor-photo-display-scaling.md`、`docs/architecture/002-system-map.md`、`docs/spec/007-data-storage-migration-export-and-attachments.md`
后续覆盖记录：none
可作为依据：Yes

## 1. 触发原因

前一轮已把照片读取放入 utility task，但列表卡片和详情仍通过无尺寸的 `Data` seam 读取完整候选文件。仓库查询也只使用 thumbnail 或 original 的单一路径，派生缩略图损坏时无法稳定回退。

## 2. 发现与处理

| 编号 | 严重度 | 发现 | 处理 |
| --- | --- | --- | --- |
| PHOTO-01 | P1 | Entry card 只需要小图，却可能读取和解码大原图 | `PhotoDisplayRequest` 传递 `maxPixelSize`，卡片使用 256px，详情使用 1600px，App 侧 ImageIO 从 URL 直接下采样为有上限的 JPEG Data |
| PHOTO-02 | P1 | thumbnail metadata 失效或文件缺失时没有 original fallback | Data 返回 ready、未失效的 thumbnail → original 候选列表，loader 逐项尝试并去重 |
| PHOTO-03 | P2 | 损坏候选可能阻塞后续候选 | `PhotoDisplayImageLoader` 对 URL 创建、缩略图生成和 JPEG 输出逐步失败，继续尝试下一个候选 |
| PHOTO-04 | P2 | 新 App loader 测试可能脱离 XcodeGen 工程 | `project.pbxproj` 纳入 loader 和 XCTest source，保持 package 与宿主测试边界一致 |
| PHOTO-05 | P2 | UI 任务取消后旧图片覆盖新 entry | 保留现有 `.task(id:)` 和 `Task.isCancelled` guard，尺寸请求只改变图片负载，不改变旧结果保护 |

## 3. 验证结果

已通过：

- `swift test --package-path Packages/LangoTraceData --disable-sandbox --filter PhotoAttachmentRepositoryTests`，7 tests。
- `swift test --package-path Packages/LangoTraceUI --disable-sandbox --filter PhotoDisplayActionsTests`，3 tests。
- `xcodebuild test -project LangoTrace.xcodeproj -scheme LangoTrace-macOS -destination 'platform=macOS' -only-testing:LangoTraceAppTests/PhotoDisplayImageLoaderTests CODE_SIGNING_ALLOWED=NO`，3 XCTest。
- `swift test --package-path Packages/LangoTraceUI --disable-sandbox`，643 tests / 101 suites。
- `swiftlint lint --config .swiftlint.yml`，0 个 serious violation，剩余 warning 是既有基线问题。
- `scripts/check-docs.sh` 和 `git diff --check`。

远程 `Build & Test` 运行 `52610230367` 已通过所有包测试、XcodeGen、iPhone / iPad / macOS 构建和宿主 AppTests，随后只在 SwiftLint serious 阶段失败。局部 lint 收口后重新触发的 `52613290736` 在等待约 15 分钟后因 macOS runner 容量限制未获取 runner 而结束，未把它写成通过。

## 4. 剩余风险

- UI seam 仍然以受上限约束的 JPEG `Data` 传递，尚未改成平台 Image source 或完整异步 image cache。
- thumbnail 缺失时 original fallback 仍需要一次本地 ImageIO 解码，真实设备上的 GPU、内存和滚动曲线需要 Instruments 或 CI 验收。
- 照片导出、同步和完整附件主数据仍是独立未实现能力，本轮没有扩大其隐私边界。
