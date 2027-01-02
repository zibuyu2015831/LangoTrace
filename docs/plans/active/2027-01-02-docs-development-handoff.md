# 2027-01-02 开发交接与手动检查入口

状态：Implemented
自审核状态：Reviewed
类型：docs
创建日期：2027-01-02
最后更新日期：2027-01-02

## 交接范围

本文件记录本轮自主开发暂停时的真实工作面。它用于用户手动检查，不替代各功能方案、spec、ADR 或 CI 合并纪律。

## 本次手动检查入口（2027-01-02，新加坡时间）

本次核对的主工作树快照为 `0fcfb55489a1c14d71a1db32b0460850fa787226`，分支 `perf/reading-block-cascade`，含 #159 和 #160。远端 main 快照 `3fdd4547`。以下五项均未合并。**当前主工作树不包含生成风格菜单或本轮日志修复**。不要在 main 或单一分支上按全部五项验收。

| PR | 审查快照 | 工作内容和验证范围 |
| --- | --- | --- |
| [#156](https://github.com/zibuyu2015831/LangoTrace/pull/156) → main | `1fd37827` | 按语言空间选择自然表达或简单入门。修复重复注入参数后 [CI 通过](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53237374119) |
| [#161](https://github.com/zibuyu2015831/LangoTrace/pull/161) → #156 | `d7c1fc5e` | 保存失败保留上次选择、旧读取不能覆盖新选择、八种语言和辅助功能。UI 聚焦 38 项通过，堆叠分支未跑 CI |
| [#158](https://github.com/zibuyu2015831/LangoTrace/pull/158) → main | `f1c845bc` | 生成、分析与语音会话公开日志脱敏。[CI 通过](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53236953525)。旧日志未回溯处理 |
| [#159](https://github.com/zibuyu2015831/LangoTrace/pull/159) → main | `b2a7aa8e` | 阅读资料、结构和续读位置换机迁移。聚焦通过 Core 8、Data 92（另跳过 3 个性能样本）、UI 21。[CI 通过](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53237026104) |
| [#160](https://github.com/zibuyu2015831/LangoTrace/pull/160) → #159 | `0fcfb554` | v41 索引、复用写入语句与取消回滚。含基准 39 项通过，另复核 32 项，套件有重叠。堆叠分支未跑 CI |

- `worktrees/prompt-preset-selector` 对应 #161，`worktrees/speech-log-sanitization` 对应 #158。原 App 日志分支已包含在 #158，诊断类别工作树和 main 同提交，无需另开 PR。
- 先审 #156 再审 #161，先审 #159 再审 #160，#158 可独立审。基础 PR 合并后复核上层 PR 的目标、差异与提交历史，再核对最终面向 main 的 Build & Test。未直接合并或推送 main。
- 用 git merge-tree 对 #158、#160、#161 三个快照两两预检，无文本冲突。合成的 #160 与 #161 本地化目录可解析并保留两边文案。下方补充五个 PR 的本地组合验证。

### 组合验证补充

恢复开发后，本地 `verify/local-integration` 的 `018987ceae9715cb3b3e2df72699172c2e7e6427` 同时包含表内五项，未改 main。XcodeGen 后以 macOS arm64 Debug、独立 bundle ID 和关闭签名构建成功。在仓库内隔离 HOME 和 CFFIXED_USER_HOME，空库启动、模拟双空间 v40 库升级和同库再启动均按进程检测到屏幕上的普通窗口。三次 quick_check 通过，升级重启保留当前空间、测试记录和已选生成风格。模拟库从新建 v41 库移除唯一新增索引和对应迁移标识后填充测试数据。未验证真实历史库、签名沙盒、人工点击、iOS 启动或此后新增的[阅读导出优化](2027-01-02-refactor-portable-reading-cursor.md)。

### 导出性能与文件上限复验

[阅读导出 #162](https://github.com/zibuyu2015831/LangoTrace/pull/162) 基于 #160。[文件上限方案](2027-01-02-refactor-bounded-file-export.md) 基于 #162。组合工程 `8aeb588e38730c3fb1b95e228c6330154f11d651` 还包含这两组代码，macOS App 单项导出测试通过。空库启动、模拟双空间升级、重启和数据库检查复验通过。后台启动能检测到进程窗口，但窗口没有显示在当前屏幕上。用 NSWorkspace 前台启动同一测试应用和隔离库，外部进程查询确认启动完成、应用处于活动状态且 900 × 450 普通窗口在屏幕上。启动器自己持有的应用对象仍显示未完成，以独立进程查询和窗口列表交叉验证。未进行手工点击、真实文件面板或已签名沙盒验证。

### 本地测试后续变更

[文件上限 #163](https://github.com/zibuyu2015831/LangoTrace/pull/163) 之后的 `fix/portable-text-integrity` 以 #163 为基础，增加[文本和标识符保护](2027-01-02-bug-portable-text-integrity.md)。本地 Data 验证通过，未重新构建 App。当前阅读系列审查顺序为 #159、#160、#162、#163、文本保护。上文工作树及 PR 数量只对应各自核对时间。手工验收时注意超限导出、文本含空字符、取消及失败重试。

### 启动和性能证据

- 在 #160 的索引提交 `463d9a92` 上，用隔离目录、临时应用 ID 和未签名 macOS Debug 构建验证空库启动、同库重启。两次均按进程检测到 900 × 450 窗口，v41 索引存在，SQLite quick_check 通过。未验证前台交互。此后还有写入语句复用与取消检查，最终组合版本、已有数据升级和签名环境仍需验收。
- 本机 Debug 内存 SQLite，目标 400 段、其他空间 30000 句。清理中位数 501.26 → 0.973 ms，约 515 倍。完整编辑 563.79 → 27.88 ms，约 20 倍。未证明整体提速 100 倍。详见[阅读性能方案](2027-01-02-refactor-reading-block-cascade.md)与[迁移验证](2027-01-02-feature-portable-reading-documents.md)。

### 剩余工作（按优先级）

1. 确认上表的检查结果和依赖，保留人工 review 后再合并。最终候选版本在 iPhone、iPad 和 Mac 验证首次启动、已有库升级、退出重启、切换语言空间。按[本地工作流](../../testing/local-workflow-regression.md)检查换机文件选择、重复导入、语言不符、取消、续读定位与多窗口刷新。
2. 选择生成风格后重启并切换空间，检查偏好隔离、失败重试、仅主动生成才发送请求。检查窄屏、键盘与 VoiceOver。使用测试凭证核对 Keychain 和故障日志脱敏。
3. 真机文件库复测大文档和长列表，记录耗时、峰值内存、索引占用与升级成本。接近 32 MiB 的导入和超长单段解析取消延迟仍需量化。
4. 后续功能仍有附件打包、流式导入和可恢复备份，真实同步适配器与对象存储，自定义向量检索，自定义 Prompt 编辑、执行与交换，通用音频附件、拍摄、语音识别、发音评分和 OCR。发布前另需 StoreKit 买断与恢复购买、隐私标签、TestFlight 和 App Store 验证。

---

以下保留首次暂停时的历史记录。分支、验证数量和待办以本文上半部分及对应 PR 最新状态为准。

## 首次暂停时的主干与工作树

- `main` 当前本地快照为 `3fdd4547`，没有直接修改或本地合并到 `main`。
- 当前主工作树分支为 `feat/portable-reading-documents`，工作树干净。功能基线提交为 `236a1fc6`，其后的提交只包含交接文档和验证记录。
- `worktrees/app-log-sanitization` 分支为 `fix/app-log-error-sanitization`，HEAD 为 `43072c08`，工作树干净。
- `worktrees/speech-log-sanitization` 分支为 `fix/speech-log-error-sanitization`，HEAD 为 `5d300a45`，工作树干净。
- `worktrees/prompt-preset-selector` 分支为 `feat/prompt-preset-selector`，HEAD 为 `89528ccc`，对应远端 PR #156。

## 首次暂停时完成的切片

### 便携阅读资料

- inline `pastedText`、`plainText` 和 `markdown` 阅读文档进入 Portable Transfer。
- 导出和导入保存正文、目标语言、内容 / 结构版本以及阅读进度。
- 导入在同一事务中重建结构块、句子和本地搜索索引。
- 保留稳定文档 ID，按现有策略跳过冲突。
- 拒绝 managed file、PDF、EPUB、HTML、跨目标语言文档和不合法阅读位置。
- 旧 package 缺少阅读文档字段时按空集合兼容读取。
- UI 预览现在显示记录、沉淀记忆和阅读资料三类数量，新增与跳过汇总包含阅读文档。

### 隐私日志

- App 生成和分析日志不再公开原始错误描述，只记录固定类别。
- Speech TTS 音频会话日志不再公开 `localizedDescription`，只记录 `sessionActivationFailed` 和安全的会话类别。

## 首次暂停时的验证

- Core 聚焦测试通过 7 项，覆盖阅读 snapshot、旧 package 解码和 checksum。
- Data 阅读导入导出聚焦测试通过 3 项。
- Data 现有导入冲突套件通过 46 项。
- UI `PortableTransferTests` 通过 14 项。
- UI `ThreePlatformPresentationCopyTests.transferCopy` 通过 1 项，包含八种界面语言和三类数量占位符检查。
- Speech 隐私与播放服务聚焦测试通过 8 项。
- App 日志隐私 focused App test 通过 1 项，使用 macOS `xcodebuild` 验证。
- `scripts/check-docs.sh` 和相关工作树的 `git diff --check` 已通过。
- 当前主工作树执行 `xcodebuild -project LangoTrace.xcodeproj -scheme LangoTrace-macOS -destination 'platform=macOS' -configuration Debug -derivedDataPath <仓库内临时目录> CODE_SIGNING_ALLOWED=NO build` 通过，产物校验完成并显示 `BUILD SUCCEEDED`。这确认工程可编译生成 macOS App，未发现中途无法启动的编译阻塞。
- 没有运行 `scripts/verify.sh`，也没有触发本轮新远端 CI。

## 首次暂停时的远端 PR 与 CI

- 当时唯一开放 PR 是 [#156 Prompt Preset 选择器](https://github.com/zibuyu2015831/LangoTrace/pull/156)。
- 该 PR 的 `Determine validation scope` 和 `Docs & Sanity` 已通过。
- `Build & Test` 曾两次因 GitHub macOS runner 未分配，等待约 15 分钟后取消。新分支尚未 push 或创建 PR，以避免重复消耗 CI 额度。

## 首次暂停时的手动检查建议

1. 检查 `feat/portable-reading-documents` 的 Core / Data / UI 改动，重点查看导入事务、checksum、冲突跳过和阅读进度恢复。
2. 检查 `PortableTransferView` 的三类数量本地化，确认记录、沉淀记忆和阅读资料在预览中都显示。
3. 检查 `fix/app-log-error-sanitization` 和 `fix/speech-log-error-sanitization` 的日志改动，确认没有改变业务错误映射或播放行为。
4. 检查 PR #156 的 Prompt Preset 选择器和当前 CI 阻塞状态。
5. 各 PR 必须核对最新提交的 `Build & Test` 通过后再合并，禁止本地直接合并 `main`。

## 首次暂停时的已知剩余工作

- 附件打包与可恢复备份仍未完成。
- 语音识别、OCR、发音评分、真实同步、StoreKit 和发布验证仍未完成。
- 本轮没有建立 100 倍性能提升的基准证据。
- 历史诊断或系统日志中的旧原始描述没有回溯清理。
