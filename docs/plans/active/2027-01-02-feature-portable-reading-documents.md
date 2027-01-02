# 阅读资料纳入本地可移植导出

状态：Implemented
自审核状态：Reviewed
类型：feature
创建日期：2027-01-02
最后更新日期：2027-01-02

## 目标

把当前语言空间中的内联 TXT / Markdown 阅读资料主数据和阅读进度纳入已有 Portable Transfer。用户导出后可在另一设备或同一空间恢复阅读文档与续读位置。

## 范围

- 新增 `PortableReadingDocumentSnapshot`，保存文档 ID、标题、正文、来源格式、目标语言、内容版本、结构版本和阅读位置。
- 扩展 JSON package、manifest、校验和、预览计数、冲突跳过和事务导入。
- 只处理 `inline` body 的 `pastedText`、`plainText`、`markdown` 文档。
- 保持文档 ID，按现有 same-space / device migration 冲突策略跳过已存在 ID。
- 导入后重建阅读结构和本地搜索派生索引，恢复阅读位置。

## 不做什么

- 不导出 managed file、PDF、EPUB、HTML、照片、音频、TTS cache、AI cache、诊断日志、凭证、收藏夹、标签、合集或 selection anchor。
- 不改变现有 Portable Transfer UI 的模式和确认流程。
- 不做附件打包、加密备份、同步或跨语言空间导入。

## TDD / 方案自审核

先在 Core/Data 写失败测试，覆盖 snapshot Codable、旧 package 向后读取、reading checksum、same-space export/import、迁移冲突跳过、阅读位置恢复和 managed-file 拒绝。生产代码再扩展 package 和 GRDB service。所有新增读取均限制在选定语言空间。

聚焦验证：

`swift test --package-path Packages/LangoTraceCore --jobs 2 --no-parallel --filter PortableReadingDocumentSnapshotTests`

`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'LocalExportServiceReadingTests|LocalExportServiceTests'`

## 实施记录

- Core 已新增 `PortableReadingDocumentSnapshot`、manifest / package 兼容字段、reading checksum 和导入结果计数。
- Data 已将 active inline TXT / Markdown 文档接入非流式与流式导出、预览、冲突跳过和事务导入。导入保留稳定 ID，在同一事务重建结构、句子与阅读搜索索引，并恢复阅读位置。
- UI 导入预览和本地化计数已显示记录、沉淀记忆和阅读资料三类数量，新增与跳过汇总也计入阅读文档。
- 已通过 `PortableReadingDocumentSnapshotTests`、`ImportExportTests`、`LocalExportServiceReadingTests` 和现有 `LocalExportServiceTests`。本地只执行聚焦包测试，未运行耗时的全量验证脚本。

## 自审核结论补充

- 关键失败面已覆盖空正文、非法来源格式、非法进度、managed file 排除、旧 package 默认空集合、校验和、同 ID 冲突和导入后续读位置恢复。
- 迁移模式复用既有校验和与空间语言对边界，未新增跨空间隐式导入路径。
- UI 文件面板沿用现有计数面板，没有新增独立确认流程。附件和组织关系仍按范围延期。

## 验证与 CI 状态

- 本地已通过 Core 7 项聚焦测试、Data 阅读导入导出 3 项聚焦测试、Data 现有导入冲突套件 46 项测试，以及 UI `PortableTransferTests` 14 项和 `ThreePlatformPresentationCopyTests.transferCopy` 1 项测试。
- `scripts/check-docs.sh` 已通过。
- 初次交接时尚未提交远端 CI。恢复开发后 PR #156 已获 runner 分配，本方案独立提交 PR，以该 PR 最新检查为准。

## 数据与隐私边界

正文是用户私有主数据，只有用户显式点击导出时进入本地 JSON 文件。凭证、AI 请求、派生搜索索引、媒体资产和附件不进入导出。导入前继续显示计数与冲突估算，确认后在单个数据库事务中写入。

## 文档影响

更新 `docs/spec/007-data-storage-migration-export-and-attachments.md`、`docs/technical-framework-roadmap.md`、`docs/README.md` 和 `docs/architecture/002-system-map.md` 的当前导出事实。新增 Prompt 或 ADR 不需要。

## 剩余风险

当前切片不携带原始文件附件和用户组织关系。未来扩展附件时必须新增 manifest 字段、大小上限、原子文件写入和恢复失败策略。

## 2027-01-02 复核与修订

用户已授权自主开发、分批 PR、独立检查和聚焦测试。复核起点为 338c2916。遵循规范 007、009 和导出备忘录的一致快照、稳定 ID、显式语言对迁移及附件延期边界。无 schema、协议版本或权限变更。

- 已确认问题。阅读 ID 未拒绝 NUL。版本号可达到 Int.max，下一次正文编辑会溢出。语言检查晚于冲突过滤，错误文件能进入预览。导入统计依赖最后一次派生写入的 changesCount。仓库文件超出 lint 上限。导出前说明遗漏明文阅读正文和进度。
- 先在 PortableReadingDocumentSnapshotTests 与 LocalExportServiceReadingTests 复现标识符、版本及语言问题。保留旧百分比和编辑前锚点，拒绝不完整锚点。将导入写入方法隔离到包内，按文档主行插入结果统计，使用预览与写事务共享的目标检查。用换机、冲突变化、派生数据和强制失败回滚做独立反例检查。
- 在 ThreePlatformPresentationCopyTests.transferCopy 先覆盖八种语言下普通导出与含复习进度两套说明。同步规范和本地回归清单。剩余风险含真机文件选择、实际文字换行及大文件内存。
- 分别用 swift test --package-path Packages/LangoTraceCore、LangoTraceData、LangoTraceUI 的对应包路径加 --jobs 2 --no-parallel --filter 和上述套件执行。检查 SwiftLint、CI 固定版本 SwiftFormat、scripts/check-docs.sh 和 git diff --check。完整验证走已有 PR 工作流，本机不跑 scripts/verify.sh。

### 复核结果

- Core 先复现 7 项断言失败。修复后 `PortableReadingDocumentSnapshotTests|ImportExportTests` 通过 8 项。Data 先复现新增和同 ID 两种错语种预览均未拒绝，以及极端版本在编辑后无法重新导入。
- `LocalExportServiceReadingTests|LocalExportServiceTests|GRDBReadingLibraryRepositoryTests|ReadingProgressAndFavoriteTests` 发现 95 项，实际通过 92 项，按默认配置跳过 3 项性能样本。两种换机模式验证段落、句子和搜索派生行。并发确认只有一次成功。注入索引失败时记录、记忆、文档和结构一起回滚。
- `ThreePlatformPresentationCopyTests.transferCopy|PortableTransferTests|ReviewTransferControlsTests` 通过 21 项。原文案漏报阅读正文和进度，先复现 32 项断言失败。八种语言的两套导出说明、两套跳过提示、设置和 Mac 摘要已复查。只含阅读资料的预览可以确认，统计新增和跳过。
- 阅读页进入时会执行 reload。真机文件面板、窄屏文字换行和同时打开多个窗口的实际体验尚待验收，见[回归清单](../../testing/local-workflow-regression.md)。已同步规范 007、008 和平台清单。
