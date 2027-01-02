# 2027-01-02 开发交接与手动检查入口

状态：Implemented
自审核状态：Reviewed
类型：docs
创建日期：2027-01-02
最后更新日期：2027-01-02

## 交接范围

本文件记录本轮自主开发暂停时的真实工作面。它用于用户手动检查，不替代各功能方案、spec、ADR 或 CI 合并纪律。

## 恢复开发后的核对

2027-01-02 用户恢复开发目标，授权自主分批 PR。下文保留首次暂停时的证据。分支和检查状态随开发变化，实时结果见 GitHub PR。

- 阅读迁移基线更新到 `8b3de355`。复核修复了预览语言、异常 ID 与版本、事务计数、导出披露和格式检查问题。焦点测试及手工验收范围见[阅读迁移方案](2027-01-02-feature-portable-reading-documents.md)。
- [#156](https://github.com/zibuyu2015831/LangoTrace/pull/156) 在 `1a71fe5f` 修复格式后重新获得 macOS runner。此前取消的检查不代表此版本结论。
- App 与 Speech 的五处公开日志改动合并为一个小型隐私审查 [#158](https://github.com/zibuyu2015831/LangoTrace/pull/158)，共用一次 CI。保留原两个分支。诊断类别工作树在首次暂停时与 main 同提交，没有独立改动。
- 时间线及基础筛选已实现。手动检查优先核对[本地工作流](../../testing/local-workflow-regression.md)，尤其是阅读迁移、重启及多窗口。构建成功不代表实际运行验收。

## 首次暂停时的主干与工作树

- `main` 当前本地快照为 `3fdd4547`，没有直接修改或本地合并到 `main`。
- 当前主工作树分支为 `feat/portable-reading-documents`，工作树干净。功能基线提交为 `236a1fc6`，其后的提交只包含交接文档和验证记录。
- `worktrees/app-log-sanitization` 分支为 `fix/app-log-error-sanitization`，HEAD 为 `43072c08`，工作树干净。
- `worktrees/speech-log-sanitization` 分支为 `fix/speech-log-error-sanitization`，HEAD 为 `5d300a45`，工作树干净。
- `worktrees/prompt-preset-selector` 分支为 `feat/prompt-preset-selector`，HEAD 为 `89528ccc`，对应远端 PR #156。

## 已完成的本轮切片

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

## 已执行验证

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

## 用户手动检查建议

1. 检查 `feat/portable-reading-documents` 的 Core / Data / UI 改动，重点查看导入事务、checksum、冲突跳过和阅读进度恢复。
2. 检查 `PortableTransferView` 的三类数量本地化，确认记录、沉淀记忆和阅读资料在预览中都显示。
3. 检查 `fix/app-log-error-sanitization` 和 `fix/speech-log-error-sanitization` 的日志改动，确认没有改变业务错误映射或播放行为。
4. 检查 PR #156 的 Prompt Preset 选择器和当前 CI 阻塞状态。
5. 各 PR 必须核对最新提交的 `Build & Test` 通过后再合并，禁止本地直接合并 `main`。

## 已知剩余工作

- 附件打包与可恢复备份仍未完成。
- 语音识别、OCR、发音评分、真实同步、StoreKit 和发布验证仍未完成。
- 本轮没有建立 100 倍性能提升的基准证据。
- 历史诊断或系统日志中的旧原始描述没有回溯清理。
