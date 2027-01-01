# 阅读标题与正文的并发编辑和续读保护

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 范围和授权

用户委托主动优化、按功能独立 PR、持续开发和控制 CI。基线 0affb41d。按规范 004、006、007、008、009 和数据工作流检查编辑、续读、检索、缓存及错误反馈。延续阅读 UIKit 块渲染备忘录和本地优先 ADR-005。参考映射中的 Readest、LinguaCafe 区分阅读位置与文档管理。沿用本地既有正文版本和锚点，不引入新协议。备份备忘录将阅读正文和位置列为后续主数据，继续排除派生解释与搜索，当前换机包无阅读数据。

## 严格方案自审核记录

第一轮。当前每次保存递增正文和结构版本，删除句子与锚点再重建。只改标题也破坏精确位置并使解释缓存过期。仅依赖 UI 选择保护又无法阻止其他窗口的旧正文覆盖。保留编辑开始时快照，Core 输入强制由原文生成，Data 在写事务内核对标题、正文及双版本。任一过期均保留草稿，拒绝写入。独立更新的进度和收藏不参与冲突判定。无变更跳过写入，只改标题更新可见名称、索引与生命周期，正文实际变化才重建。无需迁移，无额外持久副本。

第二轮。Swift 的 Unicode 规范等价不能替代原文字节比较。设备间输入法变化、迟到的进度写入、取消和重开、相同 ID 的过期草稿、软删、空正文、旧格式与改名后搜索均需防护。冲突提示覆盖八语，继续沿用编辑器的原生样式。UI 保留原始快照到保存或退出。切换空间仍由既有 generation 守护，不显示底层数据库错误。确认冲突不自动重试，不把文件名和内容发给外部服务。

## 验证计划

先在 Core 的 ReadingLibraryModelTests 验证快照绑定，在 Data 的 ReadingProgressAndFavoriteTests 复现只改标题导致的续读丢失、旧草稿覆盖和重复写，在 UI 的 ReadingLibraryStoreTests 验证冲突草稿和同版本重用。仅顺序运行 swift test --package-path Packages/LangoTrace<模块> --jobs 2 --filter <对应测试>。改动确实跨 Core、Data、UI，合为一个依赖范围 CI，避免分别推送。同步专项审查、文档和格式检查。保留实机、多窗口与本地化人工校验风险。

## 执行与独立对照

- Core 先由缺少原始快照产生编译失败。改为只接受原始文档、标题和正文。所有仓内调用和测试随之更新。删除缺少旧值的构造路径，未保留盲写接口。
- Data 先复现 9 个失败断言，包括删除句子触发哨兵、并发改名和改正文被覆盖、未变化仍写入。另用已删除的语言空间复现一次旧编辑写入。最终在读取同一事务内的当前状态后按无变化、仅标题、正文变化分别处理。测试直接更新库中原文但不推进版本，确认不同字节形式的 Café 仍能触发冲突。生命周期插入失败时，主表、阅读索引和全文搜索恢复原状。
- UI 新增测试起初 12 个断言失败，涉及保存前的快照、提示和重置选区。改为绑定编辑开始时的原始文档，保留草稿并提示复制后重新打开。复用原文的渲染、未消耗的搜索定位和解释状态。翻译值检查使用已有八语测试。
- 为避免仓储和测试文件继续膨胀，分别提取 ReadingDocumentChange 和 ReadingEditorConsistencyTests。测试中覆盖退出重开、同 ID 新版本、过滤后的选择校验、错误返回文档与过期异步回填。两个分支组合基线为 d39ea6ca。短词 Af 和长词 After 均能找到改名文档，旧标题的短词和长词均消失。
- Swift Package 聚焦测试使用 --jobs 2。Core ReadingLibraryModelTests 3 项。Data ReadingProgressAndFavoriteTests、GRDBReadingLibraryRepositoryUpdateTests、ReadingStructureBuildTests、GRDBReadingLibraryRepositoryTests、ReadingExplanationCache、rebuildIndexesOnlyCurrentReadingStructure 共 58 项。UI ReadingLibraryStoreTests、ReadingDocumentStoreAITests、ReadingViewportTests、InterfaceLanguageReactivityTests、ReadingEditorConsistencyTests 共 68 项。最后额外跑了 8 项组合回归，有重叠。上述均通过。遵循分支规则，Core 公共输入变更的七个依赖包交给一次 PR 验证。

## 成本和剩余风险

Mac Debug、内存库。测试目标内临时引入 0affb41d 的保存实现，与新实现共享同一库。交替改名，预热后各取七次中位数。500 个双句段落从 121.579 ms 降至 0.319 ms，约快 381 倍。SQLite total_changes 增量从 4,004 降至 4。一个双句段落从 0.870 ms 降至 0.292 ms，变更行数从 12 降至 4。初版在 Swift 中逐字节比较后约 2 ms，改为 SQLite 在读事务快照中直接比较正文，减少重复解码。计时仅含 updateDocument，未包含输入构造、索引首次构建和列表刷新。临时对照代码已移除。

冲突时不自动合并文稿，离开编辑器需先复制要保留的修改。未做实机键盘、辅助功能和长文多窗口手工验收。见[专项审查](../../review/rounds/2027-01-02-reading-edit-consistency/README.md)。
