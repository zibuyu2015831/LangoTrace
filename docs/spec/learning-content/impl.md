# learning-content 实现地图

状态：Current Implementation Map

最后更新：2027-01-02

## 1. 对应规范

- `docs/spec/ui-design/mvp-ui-flow-and-design-system.md`
- `docs/spec/007-data-storage-migration-export-and-attachments.md`
- `docs/spec/005-ai-provider-prompt-and-privacy.md`

## 2. 当前实现

- 内存学习内容模型和 repository：`Packages/LangoTraceData/Sources/LangoTraceData/LearningContent.swift`
- GRDB 学习内容 repository：`Packages/LangoTraceData/Sources/LangoTraceData/GRDBLearningContentRepository.swift`
- Bridge 诊断事件与 protocol 抽象：`Packages/LangoTraceData/Sources/LangoTraceData/GRDBLearningContentRepositoryBridge.swift`
- 统一枚举解码辅助：`Packages/LangoTraceData/Sources/LangoTraceData/StoredEnumDecoding.swift`
- Data 边界协议：`Packages/LangoTraceData/Sources/LangoTraceData/DataBoundary.swift`
- 学习材料生成 Core 契约：`Packages/LangoTraceCore/Sources/LangoTraceCore/LearningMaterialGenerationModels.swift`
- 学习材料 AI service 与 Prompt Registry：`Packages/LangoTraceAI/Sources/LangoTraceAI/LearningMaterialGenerationService.swift`、`Packages/LangoTraceAI/Sources/LangoTraceAI/LearningMaterialPromptRegistry.swift`
- iPhone 记录创建和详情：`Packages/LangoTraceUI/Sources/LangoTraceUI/PhoneMainView.swift`
- iPad 记录详情承载：`Packages/LangoTraceUI/Sources/LangoTraceUI/PadMainSections.swift`
- macOS 记录详情承载：`Packages/LangoTraceUI/Sources/LangoTraceUI/MacWorkspaceContentView.swift`
- Entry editor、detail 和 supporting views：`Packages/LangoTraceUI/Sources/LangoTraceUI/PhoneMainSupportingViews.swift`
- 照片写作入口与流程：`Packages/LangoTraceUI/Sources/LangoTraceUI/PhotoWritingView.swift`
- 照片写作 action contract：`Packages/LangoTraceUI/Sources/LangoTraceUI/PhotoWritingActions.swift`
- 照片写作草稿状态与引导 chip：`Packages/LangoTraceUI/Sources/LangoTraceUI/PhotoWritingDraftState.swift`
- 照片展示 environment key：`Packages/LangoTraceUI/Sources/LangoTraceUI/PhotoDisplayActions.swift`
- 照片导入流水线：`Packages/LangoTraceData/Sources/LangoTraceData/PhotoImportPipeline.swift`
- 照片附件 repository：`Packages/LangoTraceData/Sources/LangoTraceData/GRDBEntryPhotoAttachmentRepository.swift`
- App Shell 装配：`LangoTraceApp/AppEnvironment.swift`

当前已经实现：

- `InMemoryLearningContentRepository` 仍可作为测试替身和开发期 seed preview。
- `GRDBLearningContentRepository` 已提供真实 Entry、LearningMaterial、句子分析、修改说明、memory candidate、practice candidate 和 learning material operation 摘要的本地持久化路径。
- `GRDBLearningContentRepositoryBridge` 内部协议 `GRDBLearningContentRepositoryProtocol` 支持测试替身注入；读路径失败通过 `DiagnosticLogging` 发射结构化诊断事件（`learningContentRepositoryReadFailed`），不再静默吞错。
- `StoredEnumDecoding.decode()` 统一处理 GRDB 存储枚举解码，未知 rawValue 时发射 `storedEnumDecodeFallback` 诊断事件并回退到默认值；8 个 GRDB 仓库共 44 处已替换。
- 三端详情用 `EntrySceneControl` 和 `EntrySceneEditor` 调用 `LearningContentStore.updateEntryScene`。GRDB 写事务对照原始场景字节，仅写入当前有效记录的 scene 和 updated_at。新输入去首尾空白，限单行 64 个字符，空值清空。导入场景仍按原文读写。场景不参与生成、全文索引和材料过期判定。场景单独写入不会推进 v38 的搜索修订号。
- `EntrySceneFilter` 只筛时间线。可选项按本空间记录顺序去重，编辑器显示前八个，空值单独筛选。已筛选数组在记录或筛选变化时失效。新建记录时解除会隐藏它的场景条件。
- `LearningEntry.updatedAt` 已加入模型（默认 `createdAt`），对应 DB 列 `entries.updated_at`（v4 migration 起已存在）。
- v16 migration 补充 `reading_explanation_cache.space_id → language_spaces` FK 约束和 `reading_import_operations.status` CHECK 约束。
- App Shell 已将真实 learning content repository 装配为 `GRDBLearningContentRepositoryBridge`，不再把用户创建的真实 Entry 和生成结果落入内存 repository。
- iPhone 可通过记录创建 sheet 保存到 GRDB repository，并进入详情。
- `LearningContentRepository` 已提供 Entry body 更新能力；iPhone / iPad / macOS 复用的 `EntryDetailView` 可以从详情页编辑母语原文。保存原文只更新本地 `entries.body` / `updated_at`，不自动触发 AI Provider 请求。
- iPhone / iPad / macOS 记录详情在无学习材料时显示一个核心动作 `生成学习材料`；点击后经 `LearningMaterialGenerationActions` 进入 App Shell 编排，读取默认文本 Provider、解析 Keychain secret、调用 `LearningMaterialGenerationService`，再保存到 GRDB。
- `learning_materials.source_entry_body_hash` 记录当前 material 生成时对应的 Entry body hash；Store 通过当前 Entry body hash 与 rendering/material hash 比较推导 `sourceEntryIsStale`。原文编辑后已有学习材料显示“基于旧记录”，用户显式点击重新生成后才会发送当前原文给 Provider。
- 学习文本可编辑；编辑后 analysis 进入 stale 状态；用户可点击 `重新分析`，仅重建当前学习文本的句子和两类候选。修改说明随最初生成的材料写入，重新分析保留原行。原始 Entry 和学习文本保持不变。
- v42 用两类候选的 material_id 索引清理旧分析。删除旧句子时按三个非空 sentence_id 索引核对外键。保留会话的目标文本快照，解除被删句子引用。
- `LearningContentProjectionReader` 先校验有效空间再解码。记忆卡片分页、到期队列、统计与复习写回共享同一有效空间边界，异常空间标识直接返回空或冲突。同步和异步练习候选共用 `ActivePracticeCandidateQuery`，记忆候选和加入操作共用 `ActiveMemoryCandidateQuery`。两者均排除指向其他材料句子的候选。练习就绪与单独刷新进度也按有效空间过滤。
- 记录详情中的母语原文和目标语言学习文本使用 `EntryDetailTextCard` 顶部工具区；动态标题来自当前语言空间显示名，不硬编码具体语种，正文全宽展示，不再使用右上角悬浮按钮挤压文本列。
- 长文本在 UI / Store 层按 `LearningMaterialLengthEstimator` 阻断，避免直接发送给 Provider。
- iPad `workspaceOverview` / route detail 和 macOS Today / Entries detail 均复用共享 `EntryDetailView` helper，注入与 iPhone 一致的生成、取消、learning text 保存、重新分析、原文更新和练习入口。iPad / macOS 仍需后续人工验收大屏布局、AI Provider 披露和创建入口保存失败恢复。

- `LearningContentProjectionReader` 和同步桥从 `ActiveMemoryCandidateQuery` 读取有效候选。显式加入时，`GRDBMemoryItemRepository` 在写事务复查同一条件。重复分析使用新的批次标识，旧卡片的复习历史独立保留。

## 3. 实现边界与已知偏差

- `LanguageSpaceRepository` 的当前空间、增删改查和切换契约见 `LangoTraceData/DataBoundary.swift`。
- Settings capability 仍通过 learning content repository 过渡提供；长期应拆为独立 provider，避免内容 repository 承担设置能力来源职责。
- `GRDBLearningContentRepositoryBridge` 是旧同步 UI 协议到真实 GRDB repository 的过渡层；它已经不再返回 `unsaved-*` 内存 Entry，持久化失败会向上抛出。Bridge 读路径现在通过诊断事件报告失败而非静默吞错。后续 iPad / macOS 接入和更完整错误恢复时，应继续演进为 async facade。
- `LearningContentRepository` 协议已标注文档注释说明主线程使用意图，完整 `@MainActor` 隔离推迟到 E0b。
- `StoredEnumDecoding` 集中管理所有 GRDB 存储枚举的解码与回退诊断，消除了散落在各仓库的 `rawValue ?? fallback` 模式。
- 取消时 Store 丢弃迟到的响应。App 在开始保存之前检查任务是否已取消。已提交的取消阻止生成和重新分析写回。若成功写入先提交，随后收到的取消不能改写成功记录。不能保证底层 HTTP 请求立即停止。
- 生成和重新分析调用 `GRDBLearningContentRepository` 的组合写入 API，传入发起请求时的文本。`LearningResultCommit` 在同一写事务检查活跃空间、操作归属、当前材料及文本快照，再写入材料、候选及成功摘要。失效响应沿用保存失败提示，取消单独归类。详情重新读取时以数据库为准。
- Store 层 `contentEmpty` / `contentTooLong` / `operationInProgress` preflight 阻断会通过 App Shell action 写入本地 failed operation summary，不发送 Provider。
- App Shell 创建 GRDB bridge 失败时使用显式 unavailable repository，不再 fallback 到 `InMemoryLearningContentRepository(seedEntries: [])`。
- 当前真实学习材料请求支持 OpenAI Responses / OpenAI-compatible Chat；Anthropic / Gemini 学习材料请求体尚未接入，会按 unsupported provider / model 边界处理。
- `PracticeProgressQuery.readiness` 按当前材料、当前句和已完成跟读会话计算待练习状态。播放失败不会撤销已完成记录。`EntryTimelineFilter.settled` 使用已沉淀卡片对应的记录 ID。
- 照片写作通过 `PhotoWritingSaveCoordinator` 协调记录和附件保存。导入处理与缩略图生成在本机执行。仅在用户另行触发看图写作且 Provider 支持并已启用图片输入时才可发图，见[请求规范](../005-ai-provider-prompt-and-privacy.md)。
- 已有逐句 TTS、跟读录音和回放、听写与回译、FTS 本地搜索、记录与记忆的有限 JSON 导入导出。语音评分、OCR、可恢复备份、向量索引和跨设备同步仍待实现。各入口见[系统地图](../../architecture/002-system-map.md)。

## 4. 复查方法

按变更涉及的包选择对应测试。候选读写可在本机运行以下命令。

```bash
swift test --package-path Packages/LangoTraceData --jobs 2 --filter 'MemoryItemRepository|GRDBLearningContentRepository|LearningContentProjectionReader'
```

跨包与三端构建走 [CI 工作流](../../development/002-ci-and-branch-workflow.md)。

- 阅读库入口先核对有效语言空间。空间软删除或异常标识时，列表、正文、分页、导入批次与生命周期写入返回空或 notFound，不重建阅读结构和搜索索引。
