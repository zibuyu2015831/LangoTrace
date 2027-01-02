# 本地记录、搜索与文件交换验收

以[当前实现状态](../README.md#2-当前实现状态)、[导航规范](../spec/002-navigation-and-routing.md)和[存储规范](../spec/007-data-storage-migration-export-and-attachments.md)为准。下表是待执行用例，自动化通过不能填作设备实测。

## 按改动选择测试

本机一次选择一行。日常测试保留默认关闭的性能样本。需要复测性能时单独打开对应环境变量，并核实输出中实际通过、失败与跳过数量。

| 改动 | 选择的聚焦命令 |
| --- | --- |
| 生成和重新分析的迟到响应 | `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'lateLearning|savingGeneratedMaterial|replacingAnalysis|operationSummaries'`。覆盖取消顺序、重复回包、跨记录和窗口、当前材料被替换、空间被删除。 |
| 学习材料内容和引用 | `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter LearningStorageIntegrityTests`。核对修改说明、候选归属、无效文本的回滚和前缀读取。 |
| 阅读库空间边界 | `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'ReadingLibrarySpaceBoundaryTests\|GRDBReadingLibraryRepositoryTests\|GRDBReadingDeletedLibraryRepositoryTests\|ReadingProgressAndFavoriteTests'`。检查软删除空间、异常标识、正文读取、列表分页、导入批次和生命周期写入。 |
| 记忆卡片和复习边界 | `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MemorySnapshotBoundaryTests\|MemoryItemRepositoryTests\|MemoryLibraryPageTests\|ReviewQueueIndexTests\|CompanionBatchDepositTests'`。检查删除空间、异常标识、分页游标、到期读取、统计、复习写回和语伴空来源。 |
| 学习列表与进度隔离 | `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter LearningContentProjectionReaderTests`。检查空间失效、恢复、损坏行、跨材料句子及已保存快照。 |
| 重新分析的索引与迁移 | `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter LearningAnalysisIndexTests`。覆盖新库、v41 升级、缺表、回滚重试、外键和执行步数。单独测量时在命令前加 `LANGOTRACE_ANALYSIS_BENCHMARK=1`。分别记录 3,000 与 12,000 份材料的内存库升级时间、占用增量与仓储写入中位数。 |
| 生成与分析响应解析 | `swift test --package-path Packages/LangoTraceAI --jobs 2 --no-parallel --filter learningMaterialGenerationService`。模拟请求检查空字符、重复编号、缺失目标、合法空引用与字面转义。 |
| 空间、索引与生成偏好隔离 | `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'SpaceStorageIntegrityTests|PromptPresetPreferenceRepositoryTests'`。核对异常后缀、空字符、软删除后的过期写入、偏好重选恢复。 |
| 附件导出和恢复前校验 | `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactPackageValidatorTests\|MediaArtifactAttachmentExporterTests\|MediaArtifactPackageStagerTests'`。检查当前空间筛选、照片原图和练习录音包含关系、缩略图 / TTS 排除、manifest 分块写入与解码、附件 SHA-256、缺失文件失败、失败回滚、已有目标拒绝、manifest 编码大小上限、磁盘容量不足、篡改文件、重复项、路径穿越、空间不匹配、超大 manifest、单文件大小上限和声明总大小上限。检查导出 → 暂存 → 再校验、同名目录竞争、符号链接、取消回收、排除备份与未列出文件。尚未覆盖 ZIP、加密、数据库恢复或三端授权。 |
| 文件读写、目标空间、回滚和本地检索 | `swift test --package-path Packages/LangoTraceData --jobs 3 --filter 'LocalExportServiceTests|LocalExportServiceReadingTests|ExportByteLimitTests|PortableReadingCursorTests|LocalSearchTests'` |
| 文本与标识符完整性 | `swift test --package-path Packages/LangoTraceData --jobs 2 --filter 'PortableTextIntegrityTests|CompanionBatchDepositTests.invalidSelection'`。粘贴或导入含 U+0000 的内容应失败并保留旧值。正常换行、组合字符、表情和字面反斜线加零应保留。 |
| 导入占用查询与绑定 | `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter ImportPartitionTests`。检查空表、其他空间和软删除、批次重绑、冲突变化与判空。按需设置 `LANGOTRACE_SHORT_PHASES=1` 并改用 `PortableImportValidationTests.measureShortPhases` 测量分批准备。 |
| 分批读取和确认 | `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter PortablePackageReaderTests`。测量时改用 `PortableImportValidationTests.measurePreparation`，分别设置 `LANGOTRACE_INPUT_SAMPLE` 为 `old-long`、`new-long`、`old-short`、`new-short`，独立进程比较从打开合成文件到生成确认操作的时间和整个进程峰值 RSS。 |
| 导入排序、校验和取消 | `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter PortableImportValidationTests`。单独测量时给命令设置 `LANGOTRACE_IMPORT_SAMPLE=long` 或 `LANGOTRACE_IMPORT_SAMPLE=short`，过滤为 `PortableImportValidationTests.measurePreview`。分开启动进程，分别记录预览耗时与整个测试进程的峰值 RSS。 |
| 事务取消 | `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'LocalExportServiceTests.cancelDuringPreparedWrite|LocalExportServiceTests.cancelAfterPreparedCommit|LocalExportServiceTests.preparedCancellation'` |
| 预览和确认耗时 | 设置 `LANGOTRACE_PREPARED_BENCHMARK=1` 后运行 `swift test --package-path Packages/LangoTraceData --jobs 2 --filter benchmarkPreparedImport`，比较同一合成换机文件在两条路径中的分段和总耗时。 |
| 本地搜索窗口 | `swift test --package-path Packages/LangoTraceData --jobs 2 --filter LocalSearch`。加 `LANGOTRACE_SEARCH_BENCHMARK=1` 可复测 6000 行合成索引中短词命中三组、仅一组、无命中及长词排名，另有 2 万行单组中文常见词及无命中对照。 |
| 重新分析和练习记录 | `swift test --package-path Packages/LangoTraceData --jobs 3 --filter 'GRDBPracticeRepositoryTests|PracticeTextAttemptRepositoryTests|GRDBPracticeReadinessTests|EntryPracticeStatusTests'`；UI 进度读取与重试使用 `swift test --package-path Packages/LangoTraceUI --jobs 2 --filter 'PracticeListRefreshTests|LearningContentStoreTests'` |
| 文件选择、确认和多语言提示 | `swift test --package-path Packages/LangoTraceUI --jobs 2 --no-parallel --filter 'TransferFileInputTests|PreparedTransferTests|ReviewTransferControlsTests|PortableTransferTests|TransferCancellationTests|TransferHostingTests|ThreePlatformPresentationCopyTests'` |
| 请求预览 | `swift test --package-path Packages/LangoTraceUI --jobs 2 --filter 'RequestPreviewCardTests|RequestPreviewStoreTests|CompanionConsentPreviewTests'` |
| 设置页样例试听 | 界面反馈用 `swift test --package-path Packages/LangoTraceUI --jobs 2 --filter SpeechPreviewFeedbackTests`。播放取消单独用 `swift test --package-path Packages/LangoTraceSpeech --jobs 2 --filter cancelledPreviewRead`。 |
| 语伴会话和文本边界 | `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter CompanionDeletionTests`。用合成 ID 验证截断、跨会话候选来源、等价编码的末条替换、误删和失败回滚。 |
| 语伴历史 | 分页查询用 `swift test --package-path Packages/LangoTraceData --jobs 2 --filter GRDBCompanionRepositoryTests`，加 `LANGOTRACE_CHAT_BENCHMARK=1` 可复测万条历史的首屏与增量摘要查询。另用 `--filter CompanionRollingSummaryRepositoryTests` 检查删除后重建。界面状态用 `swift test --package-path Packages/LangoTraceUI --jobs 2 --filter CompanionHistoryTests`。 |
| 记忆与筛选 | `swift test --package-path Packages/LangoTraceUI --jobs 2 --filter 'TimelineDepositTests|EntryTimeline|MemoryReviewSessionTests|MemoryReviewHosting|MemoryLibraryState'` |
| 记忆流程跨层回归 | `swift test --package-path Packages/LangoTraceUI --jobs 2 --filter MemoryWorkflowTests`。内存库验证候选更新、来源删除、分页去重、过期提交和恢复复习。使用真实仓储和两个复习模型，系统窗口与辅助功能仍需手动检查。见[阶段审查](../review/rounds/2027-01-01-memory-workflow-milestone/README.md)。 |
| 记录候选来源与标记 | `swift test --package-path Packages/LangoTraceData --jobs 2 --filter 'MemoryItemRepository|candidateIdentityAcrossReanalysis|CompanionBatchDepositTests'` |
| 查询与导航 | `swift test --package-path Packages/LangoTraceUI --jobs 3 --filter 'SearchPaletteStoreTests|SearchNavigationTests|PhoneTabNavigationModelTests|InterfaceLanguageReactivityTests'` |
| 阅读位置投影 | `swift test --package-path Packages/LangoTraceData --jobs 3 --filter 'ReadingProgressAndFavoriteTests|GRDBReadingLibraryRepositoryTests'` |
| 阅读画布和保存 | `swift test --package-path Packages/LangoTraceUI --jobs 3 --filter 'ReadingViewportTests|ReadingLibraryStoreTests|ReadingEditorConsistencyTests|PlatformViewHardeningTests|ReadingLibraryProgressPresentationTests'` |
| 阅读文件预检和适配器 | `swift test --package-path Packages/LangoTraceCore --jobs 2 --filter 'ReadingImportPreflightTests|ReadingImportRegistryTests'` |
| 阅读导入、保存、重试与筛选 | `swift test --package-path Packages/LangoTraceUI --jobs 2 --filter 'ReadingLibraryStoreTests|ReadingLibraryProjectionTests|ReadingRecoveryTests|EntryCreationFailureSurfaceTests'` |
| 阅读选区、朗读和并行解释 | 按[学习面板检查表](README.md#阅读-compact-学习面板验证清单)选择对应包 |
| 阅读词数与取消 | `swift test --package-path Packages/LangoTraceCore --jobs 2 --no-parallel --filter ReadingWordCountTests`。按需分别设置 `LANGOTRACE_WORD_SAMPLE=en`、`zh`、`mixed`，单进程测一个样本。见[计词基准及完整入库对照](../plans/active/2027-01-02-refactor-reading-word-count.md)。 |
| 阅读分段、Unicode 范围和导入 | 先按改动选 `ReadingBlockStreamTests、ReadingMarkdownRenderingTests` 所在 Core 或 `ReadingStructureBuildTests` 所在 Data 单包。按需设置 `LANGOTRACE_READING_BLOCK_SAMPLE=1` 分别测量解析和完整导入，见[分段基准](../plans/active/2027-01-02-refactor-stream-reading-blocks.md)。 |
| 阅读正文编辑和级联删除 | `LANGOTRACE_CASCADE_BENCHMARK=1 swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter ReadingBlockCascadeTests`。分开比较旧结构清理和包含重建的完整编辑。计时用内存库，不代表设备磁盘延迟。 |
| 仅复测长文展示模型 | `LANGOTRACE_READING_BENCHMARK=1 swift test --package-path Packages/LangoTraceUI --jobs 2 --filter benchmarkReadingRender` |
| 仅复测列表末行判断 | `LANGOTRACE_READING_BENCHMARK=1 swift test --package-path Packages/LangoTraceUI --jobs 2 --filter benchmarkReadingRowCheck` |
| 仅复测批量导入 | `LANGOTRACE_IMPORT_BENCHMARK=1 swift test --package-path Packages/LangoTraceData --jobs 3 --filter benchmarkImport` |
| 仅复测日期分组 | `LANGOTRACE_TIMELINE_BENCHMARK=1 swift test --package-path Packages/LangoTraceUI --jobs 3 --filter benchmarkGrouping` |

涉及生产代码时核对该 PR 的 CI 分类和实际执行步骤。文件权限、App 组装与设备编译要查看平台构建步骤。仅修改包测试时，CI 只测试对应的包，不应推断为当次运行已完成三端构建。

## 准备

使用隔离测试库，准备两个不同 ID 的语言空间 A、B。只使用合成内容，在 A 创建一条含独有检索词的记录，准备一条已沉淀记忆和一份阅读文档。在 B 用不同检索词。加入跨日记录与包含相同目标句的练习样本。文件测试只使用可丢弃的本地文件。不要将个人记录、图片、录音、账号或凭证写入测试证据。

## 三端验收

| 场景 | 操作和预期结果 |
| --- | --- |
| 打开文件页 | iPhone 进入设置 → 导入导出。iPad 使用左栏或设置。Mac 使用侧栏、今日页或工作台设置。核对当前空间、明文提醒和文件范围。独立 Mac 设置窗口给出工作台入口提示。 |
| 导出和取消 | 先取消保存，再存储副本。仅系统面板确认成功后展示已保存。默认 JSON 可读，含记录、已沉淀记忆、内联阅读正文及阅读进度。确认保存前能看到明文范围提示。文件不含照片、音频、生成材料、复习进度、请求日志和凭证。验收结束移除合成文件。 |
| 处理中取消 | 使用较大的测试文件，在准备导出、读取校验、确认写入时分别点击取消，Mac 另试 Esc。等待结果时不能开启第二项操作。取消成功后应清除文件和预览，恢复同空间模式，能重新选择。若已经提交，核对成功数量和列表刷新。切换空间后旧回调不能覆盖新预览。窄屏和大字号检查按钮与状态文案，使用 VoiceOver 核对取消操作可达。 |
| 分批读取 | 选取接近 32 MiB 的合成 UTF-8 文件，分别检查正常、重复业务字段、损坏末尾和超限。取消或失败后应能重选和删除测试文件。预览后删除原文件仍可确认预览内容。用非 UTF-8 历史样本补测兼容性。 |
| 预览与确认 | 在 A 选择 A 的文件。分别核对记录、记忆与阅读资料总数及预计新增、跳过数量。取消后数据保持不变。空包或全部重复时无确认按钮，能直接重选文件。再次预览后替换磁盘上的测试副本，确认时只导入预览内容。两窗口预览同一批新增数据，先在一处确认，在另一处确认应提示重新预览。重复导入跳过同 ID，保留原有内容和复习进度。 |
| 换机 | 在旧设备的 A 开启换机迁移，导出专用文件。在隔离的第二个库中新建相同母语和目标语的空间，开启换机迁移，选文件并核对空间、语言方向、预计新增和跳过数。确认后核对记忆关联和阅读位置，重复选择应无新增。退出重开恢复默认模式。 |
| 携带复习进度 | 在 A 准备新卡、已掌握卡、已恢复和待复习卡。在两端均打开换机迁移和携带复习进度。检查明文说明、文件名、预览与保存反馈。新增卡片保留进度与到期时间，相同 ID 不覆盖。成功后进度选项应关闭。取消选择、取消保存或退出后应回到默认模式。窄屏长译文与辅助字号下均应能滚动到确认按钮。 |
| 换机拒绝 | 母语不同、目标语不同和语言方向颠倒均拒绝。同空间、普通换机和携带进度换机三种模式互选文件均应提示切换，不能自动切换。切换空间或语言后原预览不能写入。确认前若目标语言改变，事务必须失败。 |
| 错误与隔离 | 默认模式下在 B 选择 A 的文件，禁止合并。同名空间也不能替代原 ID。分别选择损坏、版本不支持、超过 32 MiB 的输入。提示应可恢复，返回重选后不保留前次待确认内容。不得将文件正文写入诊断日志。 |
| 阅读资料迁移 | 用只含阅读资料的空间，分别检查粘贴文本、TXT 和 Markdown。保存阅读位置，在另一个隔离库按相同语言对迁移，重新打开阅读库，核对标题、段落、续读位置和搜索。再改本地正文并重导，确认同 ID 跳过且本地编辑保留。已删除资料、托管文件、标签和收藏不随文件迁移。普通导出与携带复习进度的换机文件都应说明包含阅读正文及进度。 |
| 事务失败 | 在自动化的内存库中模拟写入中途失败，核实记录、记忆、阅读资料及派生索引均回滚。另在预览后插入一条将要导入的记录，确认时应回滚并提示重新预览。在测试库中将同一类别的冲突从一个 ID 换到另一个，汇总数不变也应拒绝，重新预览后才能导入。若空间被删除，提示空间不可用。避免在真实用户库中制造失败。恢复、跨设备迁移和附件打包不在 v1 验收范围内。 |
| 时间线 | 核对全部、照片写作、待练习、已入记忆。iPad 数量和可见记录一致。导入只新增记忆时，无需切换空间即可在筛选中看到关联记录。日历跨夏令时边界时以当地午夜分组。 |
| 三端记忆页 | 从 iPhone 记忆 Tab、iPad 侧栏记忆、Mac 侧栏记忆进入，核对当前空间的统计。打开页面不取题，开始后核对空队列和十张一批的完成文案。恰好十张时只显示完成，十一张时可主动再复习一批，双击不重入，另一窗口已处理的卡片不再出现。验证超长例句可滚动、辅助字号下反馈按钮可访问、Mac 可用 Esc 退出。正在写入时等待完成，关闭后刷新列表和统计。切换空间后再次核对数字。 |
| 来源原文 | 从第二批卡片和搜索置顶项查看来源。核对当前记录标题、时间和长正文，关闭后保留批次和筛选。切换空间后不得继续显示旧内容。无来源不展示按钮，缺失时说明不可用。Mac 可按 Esc 关闭。自动化使用 UI 包过滤器 `MemorySourceTests`。 |
| 记忆库翻页 | 在超过 50 张的空间查看全部和已掌握。下一批失败应保留当前卡片并能原地重试。加载期间切换筛选，旧响应不能混入。由搜索打开首批以外的卡片，核对置顶且后续页不重复。退出再进入应恢复按创建时间排序。 |
| 恢复复习 | 在第二页已掌握卡片点击 24 小时后再复习。核对只保存一次，全部列表原位显示到期时间，已掌握筛选中卡片移除、继续加载可用。已掌握数下降，既有复习次数和上次时间保留。失败可重试，冲突重新加载。 |
| 复习写入 | 连点记得、还要再看或已掌握，只计当前卡片一次。普通保存失败可重试原选择。测试夹具变更当前卡片后提交，核对无完成计数，重新加载只读队列。读取失败与保存失败提示应当不同。 |
| 记忆与重试 | 三端均从生活记录的候选行连续点击加入记忆，核对仅提交一次、状态更新为已加入。读取失败时保留旧快照并可重试。普通保存失败在对应行原地重试。另一窗口重新分析后在旧行尝试保存，应提供刷新候选操作。读取失败可重试，成功后重新核对标记，不能重放旧保存。切换界面语言后复核操作名称、长句换行和 VoiceOver 读出的目标表达。复习结束更新列表和统计。 |
| 搜索 | iPhone 点时间线筛选条旁的放大镜，iPad 点工具栏，Mac 依次从工具栏、菜单和今日页打开。试短词、长词和中文，确保 A 查不到 B 的结果。加入含「猫%」「A_」的记录。输入「猫%」不能命中只有「猫」的文本，「a_」应命中「A_」且不匹配「Ab」。更改查询后立即回车，不能打开上一轮命中。索引准备中关闭浮层，新增记录后重新打开，确认可搜到新记录。保持窗口切换语言空间，旧输入、选择和错误均不可见。 |
| 场景标签 | 在记录详情添加标签、复用和清空，在三端时间线筛选并切换空间。验证状态筛选可叠加，练习和全文搜索不受影响。另一窗口改正文后保存标签应保留新正文，改标签后旧窗口保存应报告冲突。 |
| 搜索索引升级 | 从 v38 升级应保留有效映射，无需重建。另从已有索引的 v37 库升级，在每个空间首次查询并检查结果。编辑单条内容、删除与恢复记忆、切换文档版本后重新查询，旧词应消失，新词应出现。显式重建后核对命中集合。 |
| 搜索跨窗口更新 | 保持搜索窗口打开，在另一个窗口新增、改写、删除记录。重新输入关键词应只能命中当前版本。软删空间后，旧窗口的新查询不得返回已删空间的内容。模拟索引重建失败，重试前不可回退展示旧结果。 |
| 窗口语言与重试 | 保持搜索面板打开，从 Mac 设置切换界面语言。范围提示、操作、分组与辅助标签应随窗口更新，输入及命中原文不变。模拟索引准备失败后重试，成功时应可直接继续输入。 |
| 跳转 | 记录命中进入详情，阅读命中打开对应文档，记忆命中临时置顶。退出记忆列表恢复原顺序。先记住后半篇的位置，再搜索前半篇的独有正文，跳到首个命中段附近。重复搜索同一文档的不同片段，确保位置更新。未手动滚动就返回后，普通打开应仍可续读。只有标题匹配或正文已不匹配时按普通续读处理。 |
| 阅读文件与粘贴 | 导入 .txt、.Md 和粘贴内容，核对格式与原文。用自动化预检 PDF 和无扩展名文件，应在读取正文前拒绝。粘贴失败保留当前草稿，再次提交只成功一次。解码期间切换 A → B → A，旧文件不能进入新的会话。 |
| 阅读分页与编辑 | 在超过一页的收藏中逐一取消首屏收藏，核对最后一行移除后能继续分页。标签或合集名称大小写变化时结果保持一致。保存 A 文档后迅速切换到 B，晚到结果不能替换 B。删除正在加载的目标后它不能重新出现。 |
| 阅读失败与重试 | 用模拟动作分别制造列表与文档读取失败。列表保留上次可用行。空库不误报首次加载成功。文档打开失败有重试入口。重试成功后提示消失，切换空间后不显示旧提示。重试不能重复导入、删除或发送学习请求。 |
| 阅读库与回收站 | 延迟回收站首屏或续页，同时切换搜索词、收藏或合集。活跃列表及时刷新，回收站新页不丢失、不重复请求。任一列表失败时另一边仍可浏览，成功搜索不应清除回收站失败。完整重试只读列表。删除或恢复成功后模拟原列表刷新失败，不能同时看到两处同名同 ID 的操作。切换空间再切回，早先请求的失败不能覆盖当前成功。 |
| 阅读改名与并发 | 只改标题后用短词和长词核对新旧标题，原文精确位置和句子保留。两个窗口编辑同一篇，先保存一处，再提交旧草稿，检查提示、草稿可复制且先前结果未丢失。 |
| 阅读位置 | 手机详情、iPad 和 Mac 宽窄窗口分别打开多段长文。滚动后立刻离开或切后台，回到列表检查进度，重开应在原段附近。改变字体和宽度后，段内可有偏差。重开期间先手动滚动不应跳回。编辑正文后按百分比近似恢复。 |
| 已读完 | 核对首屏能完整展示的短文、最后一段超过一屏的长文、底部回弹。长文仅恢复到文末附近不能自动标为已读完。读完后向上重读应保留完成状态并记住新位置。核对解释面板、选区滚动和折叠侧栏，未主动点击时无 AI 和 TTS 请求。 |
| 练习进度失败恢复 | 让练习进度读取失败，卡片保留上次成功数量并显示重试。重试成功后更新计数，取消或切换空间的旧任务不能改写新空间。 |
| 语伴历史 | 使用 102 条合成消息，打开时显示最近一轮。连续向前加载两页，检查顺序、衔接位置和最后一页按钮消失。读取失败保留当前内容，重试仅查询本地。慢读取时清空，旧消息不能重现。 |
| 语伴授权管理 | 在设置 → 语伴中分别关闭画像和自动选题，总开关关闭时也能修改。核对互不影响，重开 App 仍保持选择。恢复询问时不得直接允许或发出请求。另一个窗口打开的旧预览在关闭又恢复询问后仍无效。下次满足条件的会话中核对预览，检查大字号、窄窗口、键盘、指针与读屏动作名称。 |
| 请求预览与语伴确认 | 在 iPad 和 Mac 切换窗口语言。检查生成预览不带本地草稿标识，未就绪时不承诺离线，模拟草稿保留原始标题。在另一窗口修改模型、停用文本服务或模拟保存失败。保存中不得显示旧模型，结束后应匹配已保存配置或提示不可用。语伴确认的接收方和模型应保持不变，取消后切换语言不应恢复授权。 |
| 设置页语音样例 | 用本地桩返回合成样例。模拟播放失败，生成状态保持可用，点击扬声器只重试播放。移除样例再点，应提示关闭后重新测试，不自动请求。读取中退出或切换测试，旧结果不得覆盖新状态。检查窄屏、辅助字号滚动及读屏反馈。 |
| 语伴首次授权 | 无 Provider 或加载失败时不可写入首次授权。重试加载只读本地配置与会话。配置可用后重新进入，先核对记忆和写作风格，下一次进入才核对话题记录。核对普通对话上下文与可选内容分组、当前提供方和模型、五条上限与估算等级、跨空间和提供方的授权范围。大字号应能滚动至排除项和两种选择。关闭会话画像后不询问。两窗口同时展示时旧窗口不能覆盖已落地的决定。 |
| 语伴显式记录 | 关闭主动选题。通过记录 A 打开后未发送即退出，再从普通入口发送，不得附加 A。已有会话从 B 进入，失败重试仍使用 B，成功后下一轮不附加 B。另开窗口用不同记录，检查来源独立。删除 B 后禁止继续附加。仅用合成数据与本地桩。 |
| 语伴本地表达 | 清空已有提取结果的对话，关闭并重新进入。打开「查看已提取的表达」，检查来源已删除、加入状态及空结果。查看无需发送消息。快速关闭重开只显示新结果，写后读回失败仅提示在列表中重新核对。 |
| 语伴批量记忆 | 一个窗口提取候选后在另一窗口再提取。第一窗口点全部加入，只加入第一次看到的候选。检查记忆列表、统计与徽标。重复加入不重复创建，模拟中途失败后检查没有新增前缀。 |
| 语伴分段提取 | 使用 75 条合成消息。工具栏提取末 50 条，加载更早消息后从第 5 条的菜单提取，桩仅接收前 5 条。等待凭证时清空应停止发送。等待结果时清空应拒绝写入。已有候选时本轮零结果仍显示零新增和全部候选。 |
| 语伴输入与请求交错 | 发送时改写草稿或删除后重输相同内容，旧请求完成后新输入保留。新建回复或提取后让上一轮迟到，流式气泡与忙碌标记保持新操作的状态。空会话不能提取。 |
| 语伴跨窗口写入 | 合成会话中延迟一个窗口的摘要或回复。另一窗口清空并追加同样数量的新消息，恢复旧请求，旧摘要和两条旧消息都不能写回。两个窗口同时从空会话发起请求，只能有一个成功写入，另一个保留输入。 |
| 语伴发送前会话变化 | 在一个窗口编辑草稿，另一窗口新增消息或修改画像开关。回到前一窗口发送，检查没有外发，保留草稿并刷新。再次发送由用户主动触发，不沿用已撤销的来源记录。 |
| 语伴按消息删除 | 长按、右键或使用读屏操作选择某条消息。取消后内容不变，确认后保留此前消息与记忆。检查从旧分页删除时覆盖全部后续消息。让另一窗口在确认前追加一轮，应提示未删除，刷新后重新选择。 |
| 语伴清空重试 | 模拟清空失败，点击错误下的清空操作需再次确认。失败后分别切换画像、切换纠错、沉淀、重新加载或发送新消息，均不能从新提示触发旧清空。旧确认不得应用到新失败。 |
| 语伴设置写入 | 延迟画像或纠错保存，检查无法重复切换或发送，草稿保留。重载后再次切换，旧保存先返回不能解锁新操作、改动开关或覆盖新错误。 |
| 语伴重复加载失败恢复 | 快速触发两次语伴加载，让旧加载在沉淀候选读取阶段延迟失败。最新加载的 `mutationFailure` 必须保留，旧失败不能覆盖当前错误状态。 |
| 练习文本与标识符 | 通过合成输入验证空字符不能截断作答、推进练习或命中其他会话的录音。失败后保持原有作答编号和完成状态。回译不记录差异和收听计数。见[仓储复核](../plans/active/2027-01-02-bug-practice-text-integrity.md)。 |
| 练习历史 | 在同一句完成跟读、听写和回译，卡片按句去重。重新分析后相同位置且目标文本一致的句子应能找回匹配历史。修改目标句、软删记录或切换空间后不可误用。录音回放依赖设备上的可用文件。 |
| 练习空间边界 | 在练习会话和文本作答存在时删除所属语言空间，刷新后会话、录音回放、听写与回译入口都应隐藏或拒绝写入。条目删除仍保留已保存会话快照。见[练习会话空间边界方案](../plans/active/2027-01-02-bug-practice-session-space-scope.md)。 |
| 暂存录音清理 | 创建 pending 跟读录音后删除所属语言空间，执行全局媒体清理，已删除空间的 staging 文件不应继续被保留。有效空间的 pending 录音仍需保留。见[暂存录音空间边界方案](../plans/active/2027-01-02-bug-pending-recording-space-scope.md)。 |
| 交互与可访问性 | iPhone 窄屏、iPad 分屏与 Mac 窄窗口分别验证长文案、动态字体、按钮可达性和 VoiceOver。Mac 验证方向键跨组选择、滚动跟随、回车和 Esc。抽查八种界面语言的隐私提示和两个计数。 |

记录设备型号、系统版本、界面语言、验证的 commit、通过与未通过场景和复现步骤。记录本地文件提供者或其他提供者的差异。系统面板的语言由系统决定。故障定位沿用[日志采集流程](README.md#运行时日志采集)。

| 字典查询事件空间边界 | `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'AnalysisLedgerMigrationAndRepositoryTests'`。覆盖缺失或已删除空间的拒绝写入和空读取。 |

| 照片附件空间边界 | `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'PhotoAttachmentRepositoryTests|PhotoImportPipelineTests'`。覆盖跨空间、已删除空间、空字符 ID、路径读取、缩略图更新和导入前 staging 拒绝。 |

| 媒体派生资产空间边界 | `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactRepositoryTests|MediaCleanupBoundaryTests|LocalMediaArtifactStoreTests'`。覆盖已删除空间的 TTS reservation、缓存命中、清理候选和批量失效。 |

| 阅读解释缓存空间边界 | `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'ReadingExplanationCacheRepositoryTests|ReadingLibrarySpaceBoundaryTests|GRDBReadingLibraryRepositoryTests'`。覆盖已删除空间的缓存写入拒绝、锚点/句子读取隐藏和过期清理短路。 |
