# 文档审查：性能收敛后续硬化

审查类型：专项审查
日期：2026-12-30
代码快照：eea64b6f3ce8ff92247dd24c14d789b3e4bb05dc
状态：Verified
当前事实源：`docs/plans/done/2026-12-30-refactor-followup-performance-hardening.md`、`docs/architecture/002-system-map.md`、`docs/spec/009-testing-and-verification.md`
后续覆盖记录：none
可作为依据：Yes

## 1. 触发原因

首轮架构性能优化完成后，二次只读审计发现学习内容渲染、照片任务、媒体 hash 和 CI 覆盖仍有可直接修复的高影响问题。本轮继续同一目标，并触发 UI、媒体、验证脚本和 CI 文档影响检查。

## 2. 审查范围

- `Packages/LangoTraceUI/Sources/LangoTraceUI/LearningContentStore.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/PhotoWritingView.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/PhoneMainSupportingViews.swift`
- `LangoTraceApp/AppEnvironment.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/LocalMediaArtifactFileStore.swift`
- `.github/workflows/ci.yml`
- `scripts/verify.sh`
- `docs/spec/009-testing-and-verification.md`
- `docs/development/002-ci-and-branch-workflow.md`

## 3. 发现与处理

| 编号 | 严重度 | 发现 | 处理 |
| --- | --- | --- | --- |
| HARDEN-01 | P1 | 三端 rendering 查询在 body 重绘时重复进入 repository | 已加入 per-entry cache，reload 后失效，并以计数测试验证命中行为 |
| HARDEN-02 | P1 | PhotoWritingView 使用未托管 Task，旧图片可能覆盖新选择，预览完整解码 | 已改为 `.task(id:)`、generation token、取消检查和 ImageIO thumbnail |
| HARDEN-03 | P1 | Entry photo display action 在调用任务中同步读文件，旧任务完成后缺少取消检查 | 已转 utility detached task，使用 mapped file 读取，并在两处显示任务完成后检查取消 |
| HARDEN-04 | P2 | media artifact fileInfo 读取完整文件计算 hash | 已用 FileHandle 1 MiB 分块和 CryptoKit incremental SHA-256 |
| HARDEN-05 | P1 | CI 漏掉 LearnerModel，Python tooling 步骤条件引用未注入的同一步 env | 已加入 package 测试，Python unit tests 始终运行，真实 Provider probe 保持显式开发命令 |
| HARDEN-06 | P2 | 练习录音 stop 阶段再次把完整音频载入内存计算 hash | 已复用分块 `fileInfo`，复用同一 metadata seam |

## 4. 验证结果

已通过：

- `swift test --package-path Packages/LangoTraceCore --disable-sandbox`，280 tests。
- `swift test --package-path Packages/LangoTraceData --disable-sandbox`，292 tests。
- `swift test --package-path Packages/LangoTraceAI --disable-sandbox`，254 tests。
- `swift test --package-path Packages/LangoTraceSpeech --disable-sandbox`，25 tests。
- `swift test --package-path Packages/LangoTraceSync --disable-sandbox`，6 tests。
- `swift test --package-path Packages/LangoTraceLearnerModel --disable-sandbox`，71 tests。
- `swift test --package-path Packages/LangoTraceUI --disable-sandbox`，631 tests。
- `python3 -m unittest discover -s Tests/Tooling -p 'test_*.py'`，14 tests。
- `scripts/check-docs.sh` 和 `git diff --check`。
- 先失败后通过的 rendering cache、PhotoWriting 任务、CI contract 测试。

完整 `scripts/verify.sh` 和三端 Xcode 构建仍按仓库设备策略放 GitHub Actions。本机缺少 SwiftLint 和 SwiftFormat。已对当前分支手动触发两次完整 CI，运行 `52587859674`（代码快照 `775501e`）和 `52590695017`（代码快照 `e47b3a5`）都在 macOS runner 队列中等待约 15 分钟后被 GitHub 取消，job 没有执行任何 step，也没有失败日志。因此本轮没有把跨平台构建写成通过，远程 runner 可用性是当前剩余验证限制。

## 5. 分批提交与远程状态

- `e0b157d` `perf(ui): harden rendering and photo loading paths`
- `ba5455d` `chore(ci): close verification coverage gaps`
- `528203f` `fix(ui): preserve downsampled photo dimensions`
- `eea64b6` `perf(app): stream practice recording metadata`

四个提交已推送到 `origin/arch/performance-review`。

## 6. 剩余风险

- `LearningContentStore` 仍是同步 repository seam，cache 是止血措施，完整 async / bulk projection 需要独立方案。
- photo display action 仍返回 `Data`，缺少 thumbnail 时仍可能读较大原图，后续应增加带尺寸参数的 display API。
- `DatabasePool` 和 streaming export 仍未实现，需要跨包设计和恢复格式验证。
- GitHub Actions 的 macOS runner 当前无法在队列窗口内取得执行位。需要在 runner 恢复后重新运行完整 CI，才能补齐三端构建和宿主 AppTests 证据。
