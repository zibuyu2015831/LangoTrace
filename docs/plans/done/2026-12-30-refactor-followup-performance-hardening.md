# 任务方案：性能收敛后续硬化

状态：Done
自审核状态：Verified
类型：refactor
创建日期：2026-12-30
最后更新日期：2026-12-30

## 用户确认记录

用户已授权对当前分支进行全面架构和性能优化，并允许重构、补充测试、分批提交和推送远程。本方案承接同日架构性能审查，处理二次审计确认的低风险高收益路径。

## 现状与目标

二次审计确认以下问题仍直接影响页面流畅度和验证可信度：

- `LearningContentStore.rendering(for:)` 在三端视图 body 中重复同步读取 repository，造成主 actor 阻塞和重复数据库查询。
- `PhotoWritingView` 通过未托管的 `Task` 加载图片，快速换图时旧任务可能覆盖新状态，并且预览使用完整解码。
- Entry photo 显示任务缺少完成后的取消检查，App action 在调用方任务中同步读取完整文件。
- CI 没有执行 `LangoTraceLearnerModel` 测试，Python tooling 步骤的 `if` 条件引用了同一步才注入的 env，存在永远跳过的风险。
- `LocalMediaArtifactFileStore.fileInfo` 以完整 `Data` 读取媒体后计算 hash，造成不必要的峰值内存。

目标是保持现有行为与隐私边界，降低重复读取、旧任务覆盖、图片解码和媒体 hash 的资源峰值，并让 CI 真正覆盖所有当前 Swift Package 与宿主机工具测试。

## 范围

### 本轮实施

- 为 `LearningContentStore` 增加 per-entry rendering cache，在 reload、写入和删除后失效，并用测试计数器验证重复读取只命中一次。
- 将 `PhotoWritingView` 图片读取改为 SwiftUI `.task(id:)` 管理的可取消任务，增加 generation token、取消检查和 ImageIO thumbnail 下采样。
- 为 Entry photo 显示任务增加取消检查。App photo display action 转入 utility detached task，使用 mapped file 读取，避免同步 I/O 阻塞主 actor。
- 将媒体 artifact fileInfo 的 SHA-256 计算改为 FileHandle 分块读取。
- 将 LearnerModel package 加入 `scripts/verify.sh` 和 GitHub Actions。Python tooling unit tests 始终运行，真实 Provider probe 继续保持显式开发命令。
- 更新 testing、CI runbook、验证规范和性能 review 文档。

### 本轮不做

- 不在本轮迁移 `DatabaseQueue` 到 `DatabasePool`，因为涉及约 16 个 Data 类型和构造器边界，需要独立跨包方案。
- 不在本轮重写导出格式为 streaming writer，当前 API 返回 `Data`，需要独立文件导出和恢复协议方案。
- 不改变照片主数据 schema、Provider 外发边界或用户可见产品语义。

## TDD 与验证

先失败测试：

- `LearningContentStoreTests` 验证重复 rendering 读取只调用 repository 一次。
- `PhoneIOSConvergenceTests` 验证照片选择使用可取消 task、取消检查和 thumbnail 下采样。
- `test_verify_script_contract.py` 验证 LearnerModel package 和 Python tooling CI 步骤。

聚焦命令：

```bash
swift test --package-path Packages/LangoTraceUI --disable-sandbox --filter LearningContentStoreTests
swift test --package-path Packages/LangoTraceUI --disable-sandbox --filter PhoneIOSConvergenceTests
swift test --package-path Packages/LangoTraceData --disable-sandbox --filter LocalMediaArtifactFileStoreTests
python3 -m unittest Tests/Tooling/test_verify_script_contract.py
```

本机不运行 `scripts/verify.sh` 或三端构建。最终跨平台验证仍由 GitHub Actions 执行。

## 自审核记录

审核日期：2026-12-30

- P0：没有发现产品或隐私边界冲突。照片下采样只影响本地显示，不改变保存原始数据和显式 AI 请求的原始输入边界。
- P1：旧 photo task 覆盖新选择、rendering 重复查询和 CI 覆盖缺口均有具体代码证据，纳入本轮。
- P2：FileHandle 分块 hash 纳入本轮。DatabasePool、streaming export 保留独立方案，避免伪装成已完成。

允许进入实现：是。用户已授权本任务范围。

## 剩余风险

- LearnerContentStore 的完整 async / bulk projection 仍是后续架构工作，当前 cache 只是止血措施。
- 照片 action 仍返回 `Data`，原始附件缺少 thumbnail artifact 时仍可能读取较大文件，后续应增加带尺寸参数的 display seam。
- CI 分支 push 仍只监听 `main` / `dev`，feature branch 需要 PR 或手动 workflow_dispatch 才会执行完整门禁。

## 实施记录

- 2026-12-30：先更新并运行失败的 `LearningContentStoreTests`、`PhoneIOSConvergenceTests` 和 `test_verify_script_contract.py`，确认 rendering cache、照片任务和 CI 覆盖缺口均能被测试捕获。
- 2026-12-30：`e0b157d` 完成 rendering cache、照片任务取消与 ImageIO 下采样、Entry photo detached display action、媒体文件分块 hash。聚焦 UI / Data 测试通过。
- 2026-12-30：`ba5455d` 将 LearnerModel 加入 verify.sh 与 GitHub Actions，修正 Python tooling 步骤永远跳过的条件，并更新 CI / testing 文档。
- 2026-12-30：`528203f` 修正 macOS 下 downsampled CGImage 的 NSImage 尺寸，避免预览因零尺寸而不可见。
- 2026-12-30：`eea64b6` 让练习录音 stop 阶段复用分块 `fileInfo` 读取，避免把完整录音文件再载入内存。
- 2026-12-30：最终包测试通过。Core 280、Data 292、AI 254、Speech 25、Sync 6、LearnerModel 71、UI 631。Python tooling 14 tests 和 `scripts/check-docs.sh` 通过。随后对当前分支手动触发完整 CI 两次，运行 `52587859674` 和 `52590695017` 均在 macOS runner 队列中等待约 15 分钟后被取消，job 没有执行 step，因此未把三端构建写成通过。

## 完成标准

- rendering 重复查询在同一 store 生命周期内只访问 repository 一次，reload 后能够重新读取。
- 图片加载任务可取消，旧任务不能覆盖新选择，预览使用 ImageIO thumbnail 而不是完整图像解码。
- Entry photo I/O 不在调用页面的主 actor 中同步执行，完成后检查取消状态。
- media artifact fileInfo 以分块读取方式计算 hash。
- verify.sh、CI 和测试文档覆盖所有当前 Swift Package，包括 LearnerModel，Python tooling unit tests 始终执行。
- 提交分批推送到远程，并记录未完成的 DatabasePool、streaming export 和带尺寸 photo display seam 风险。
- 远程 macOS runner 队列恢复后应重新运行完整 CI，补齐跨平台构建和宿主 AppTests 证据。
