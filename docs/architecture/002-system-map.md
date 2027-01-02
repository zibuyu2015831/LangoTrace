# LangoTrace 系统地图

状态：Accepted
最后核对：2027-01-02
代码快照：`585dd8c61862d3e15c4b4c4a6661cf81a4398380`

本文档是当前工程结构的快速地图，吸收 VMark `dev-docs/architecture.md` 的短路径系统视图，但不替代 ADR、spec、任务方案或代码。本文档只描述当前代码和已明确标记的未来能力；如果代码继续演进，必须更新 `最后核对` 和 `代码快照`。

## 1. 系统形态

LangoTrace 当前是 SwiftUI Multiplatform App，使用 XcodeGen 生成 Xcode 工程，面向 iPhone、iPad 和 macOS 三端。

当前工程由一个 App target 和多个本地 Swift Package 组成：

- `LangoTraceApp/`：App 入口、环境装配、启动状态和跨 package action 组装。
- `Packages/LangoTraceCore/`：领域模型、协议、状态枚举、故障分类和与平台无关的业务契约。
- `Packages/LangoTraceData/`：SQLite / GRDB、Repository、migration、本地媒体派生资产和设置能力数据。
- `Packages/LangoTraceAI/`：AI Provider 配置服务、Keychain credential store、Provider probe、学习材料生成和 TTS 生成适配。
- `Packages/LangoTraceSpeech/`：TTS 音频校验、preview playback、系统播放边界和前台练习录音 service。
- `Packages/LangoTraceSync/` 提供同步引擎、适配器协议、冲突处理和停用服务。
- `Packages/LangoTraceLearnerModel/` 负责学习画像、记忆事实、语言能力评估和盲点投影。
- `Packages/LangoTraceUI/`：共享 SwiftUI 页面、三端布局、状态 store、设置页、AI Provider UI 和 TTS 播放 action seam。
- `LangoTraceAppTests/`、`Packages/*/Tests/`、`Tests/Tooling/`：App 装配、package 单元测试和宿主机工具测试。

各功能的实际可用范围见[当前实现状态](../README.md#2-当前实现状态)。以下按装配位置区分运行路径与测试实现。

## 2. App 和 Package 入口点

| 边界 | 当前入口 | 作用 |
| --- | --- | --- |
| Xcode 工程 | `project.yml` | 定义 iOS、macOS、App tests、package 依赖、本地化清单和 schemes。 |
| App 入口 | `LangoTraceApp/LangoTraceApp.swift` | 启动 SwiftUI App，注入 `AppEnvironment` 和 session state。 |
| 环境装配 | `LangoTraceApp/AppEnvironment.swift` | 装配 database、repositories、AI credential store、Provider actions、learning material actions、TTS playback coordinator、practice recording actions、Speech / Sync disabled service。 |
| TTS 装配 | `LangoTraceApp/SentenceAudioPlaybackAssembly.swift` | 组装 TTS 配置、生成、artifact cache、playback source resolver 和 player。 |
| 练习录音装配 | `LangoTraceApp/PracticeActionsAssembly.swift` | 组装 practice repository、recording service、App practice recording engine 和 local media artifact store，向 UI 暴露 `PracticeActions`。 |
| Core | `Packages/LangoTraceCore/Sources/LangoTraceCore/` | 定义跨包共享模型、协议和失败分类。 |
| Data | `Packages/LangoTraceData/Sources/LangoTraceData/AppDatabase.swift` | 统一 SQLite / GRDB 打开、migration 注册和测试数据库初始化。持久化库使用 `DatabasePool`，内存 fixture 使用 `DatabaseQueue`。 |
| AI | `Packages/LangoTraceAI/Sources/LangoTraceAI/AIProviderConfigurationService.swift` | 保存 Provider profile、endpoint、Keychain reference、probe 和 TTS 设置。 |
| Speech | `Packages/LangoTraceSpeech/Sources/LangoTraceSpeech/` | TTS audio validation、preview playback 和系统音频播放实现边界。 |
| Sync | `Packages/LangoTraceSync/Sources/LangoTraceSync/SyncEngine.swift`、`SyncBoundary.swift` | 引擎通过协议读写，App 装配停用服务。 |
| LearnerModel | `Packages/LangoTraceLearnerModel/Sources/LangoTraceLearnerModel/` | 组合本地画像、阅读和语伴上下文。 |
| UI | `Packages/LangoTraceUI/Sources/LangoTraceUI/LangoTraceRootView.swift` | Welcome / Onboarding / Main 路由和三端主界面入口。 |
| 验证 | `scripts/verify.sh` | 当前完整工程验证入口。 |

## 3. 关键运行时对象

- `AppEnvironment`：App 层依赖装配中心；负责把 Data、AI、Speech、Sync 的实现组合为 UI 可调用 action，不把 SQLite、Keychain 或网络细节直接暴露给 SwiftUI 页面。
- `AppSessionState`：启动和语言空间 session 状态；负责恢复当前语言空间、新增、切换、重命名、删除 fallback，并维护 `welcome` / `onboarding` / `main` 路由。
- `LaunchRoute`：无语言空间时回到 onboarding，有语言空间时进入 main。
- `AppDatabase`：SQLite / GRDB 数据库边界；统一 migration 和 repository 访问。持久化文件由 `DatabasePool` 提供 writer + bounded reader pool，内存数据库保留 `DatabaseQueue` 以维持 `:memory:` 共享语义。写入型 Data repository 依赖 `any DatabaseWriter`，只读 projection 依赖 `any DatabaseReader`，不绑定具体连接实现。
- `GRDBLanguageSpaceRepository`、`GRDBLearningContentRepository`、`GRDBAIProviderConfigurationRepository`、`GRDBMediaArtifactRepository`、`GRDBTTSProviderSettingsRepository`：当前主要本地持久化 repository。
- `AIProviderConfigurationService`：Provider 配置保存、credential reference、probe 和 TTS 设置服务。
- `KeychainAIProviderCredentialStore`：API Key 等敏感配置存储边界；数据库只保存 Keychain reference 和非敏感元数据。
- `LearningMaterialGenerationService`：用户显式触发的学习材料生成 / 重新分析服务。
- `SentenceAudioPlaybackCoordinator`：逐句 TTS 生成、artifact cache、播放和取消的协调器。
- `LearningContentStore`：UI 层学习内容状态和生成 / 重新分析 / 逐句音频 action 编排。
- `LearningContentProjectionReader`：Data 层按语言空间在一个 SQLite read transaction 内批量读取 active entries、current material rendering、memory、practice 和 readiness，向 UI 提供可跨异步边界传递的 `LearningContentProjection`。
- `GRDBPracticeRepository`：跟读、听写和回译的会话、句子快照、录音、文本作答、完成态和问题标记。
- `PracticeRecordingService`：练习录音生命周期 actor，负责 start / stop、权限错误映射、录音时长和文件大小边界，不负责业务完成态。
- `AppPracticeRecordingEngine`：App target 内的 AVFoundation 录音实现，处理 iOS / macOS 麦克风权限、audio session / capture authorization、staging 文件和录音结果。
- `PracticeActions` / `PracticeSessionViewModel`：UI 与 App 组装层之间的练习 action seam；SwiftUI 不直接持有 recorder、GRDB queue、绝对文件路径或 AVFoundation concrete。

## 4. 关键数据流

### 4.1 App 启动和语言空间恢复

1. SwiftUI App 先创建 `AppBootstrapState`，WindowGroup 和 macOS Settings 只显示轻量 loading / failed gate，不创建半初始化 environment 或 session。
2. `AppBootstrapState` 在 utility detached task 中打开默认数据库位置并执行 AppDatabase 注册的迁移，只把已打开的 `AppDatabase` 返回给 MainActor。
3. MainActor 使用 preopened database 组装完整 `AppEnvironment`，所有 repository / action 复用同一个 `DatabasePool`，随后原子发布 environment 和 `AppSessionState`。`AppBootstrapState` 转发当前会话的变化，让根场景随路由和恢复状态刷新。清空或替换会话时解除旧订阅。
4. `AppSessionState.restoreLanguageSpaceAsync()` 在 ready graph 上继续以 utility detached task 读取当前语言空间和 active list，成功后提交 snapshot。
5. `LaunchRoute.route(hasLanguageSpace:)` 决定进入 onboarding 或 main。数据库打开、migration 或恢复失败时，bootstrap / recovery 状态提供 retry，旧 generation 不能覆盖新尝试。数据库 opener task 会被保存、取消并串行等待，重复 retry 通过 request ID 合并，避免同一 SQLite 出现重叠 open / migration。

当前边界：production App 的首次数据库打开和 migration 已移出 App 初始化主线程路径。完整 action graph 组装仍在 MainActor，旧 `AppEnvironment.bootstrap(databaseURL:)` 保留为同步测试 / 兼容入口。底层打开无法取消时，retry 会等待旧操作结束；后续可继续做 graph assembly 分段和启动耗时观测。

关键文件：

- `LangoTraceApp/AppEnvironment.swift`
- `Packages/LangoTraceCore/Sources/LangoTraceCore/LaunchRoute.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/GRDBLanguageSpaceRepository.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/AppDatabase.swift`

测试入口：

- `Packages/LangoTraceCore/Tests/LangoTraceCoreTests/LaunchFlowTests.swift`
- `Packages/LangoTraceData/Tests/LangoTraceDataTests/LanguageSpaceRepositoryTests.swift`
- `LangoTraceAppTests/AppEnvironmentBootstrapTests.swift`

### 4.2 语言空间新增、切换、重命名、删除 fallback

1. Onboarding 或管理页通过 UI action 调用 `AppSessionState`。
2. `AppSessionState` 调用 `LanguageSpaceRepository` 创建、选择、更新或软删除语言空间。
3. 删除当前语言空间后，repository 返回 fallback current space。
4. session 刷新 active list；若没有 fallback，路由回 onboarding。

关键文件：

- `LangoTraceApp/AppEnvironment.swift`
- `Packages/LangoTraceCore/Sources/LangoTraceCore/LanguageSpace.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/LanguageSpaceManagementView.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/LanguageSpaceSwitcherSheet.swift`

测试入口：

- `Packages/LangoTraceCore/Tests/LangoTraceCoreTests/LanguageSpaceTests.swift`
- `Packages/LangoTraceData/Tests/LangoTraceDataTests/LanguageSpaceRepositoryTests.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/LanguageSpaceManagementTests.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/LanguageSpaceSwitcherTests.swift`

### 4.3 Entry 写入和 LearningMaterial 生成 / 重新分析

1. 三端 UI 通过共享 entry editor / detail action 写入文本记录。
2. `GRDBLearningContentRepository` 持久化 Entry、LearningMaterial、句子分析、修改说明、practice candidate、memory candidate 和 operation summary。
3. AppEnvironment 将 `LearningContentProjectionReader` 注入 `LearningContentStore`。Store 的生产 reload 通过一个异步 projection read transaction 批量获取页面快照，按 generation token 采用 latest-wins 应用结果，并在等待期间保留旧快照。
4. rendering 和 practice items 在 Store 的 projection cache 中按 entry 读取，页面 body 重绘不会重新触发逐条 repository 查询。
5. 用户显式点击生成或重新分析后，`LearningContentStore` 调用 `LearningMaterialGenerationActions`。
6. App 层读取已保存 Provider 配置和 Keychain secret，构造固定 Prompt Registry 请求。
7. 成功结果写回 repository；失败或取消写入稳定 operation 状态，随后触发新的 projection refresh。

关键文件：

- `LangoTraceApp/AppEnvironment.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/GRDBLearningContentRepository.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/LearningContentProjection.swift`
- `Packages/LangoTraceAI/Sources/LangoTraceAI/LearningMaterialGenerationService.swift`
- `Packages/LangoTraceAI/Sources/LangoTraceAI/LearningMaterialPromptRegistry.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/LearningContentStore.swift`

测试入口：

- `Packages/LangoTraceData/Tests/LangoTraceDataTests/GRDBLearningContentRepositoryTests.swift`
- `Packages/LangoTraceData/Tests/LangoTraceDataTests/LearningContentProjectionReaderTests.swift`
- `Packages/LangoTraceAI/Tests/LangoTraceAITests/LearningMaterialGenerationServiceTests.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/LearningContentStoreTests.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/LearningContentStoreCancellationTests.swift`

### 4.4 AI Provider 配置、Keychain secret 和固定 probe

1. 用户在 AI Provider 设置页输入 profile、endpoint、model 和 secret。
2. UI draft 通过 `AIProviderSettingsActions` 调用 App 层 service。
3. 非敏感配置写入 SQLite / GRDB；API Key 写入 Keychain；数据库只保存 credential metadata / reference。
4. 用户显式触发 probe 时，服务发送固定低敏请求，例如文本回复、JSON 输出、语言支持、图片理解和 TTS probe。
5. probe 结果写入 validation event 和 UI 结果状态。
6. 配置和请求日志的数据库读取错误由设置页显式展示。请求历史支持重试，旧请求不能覆盖更新的结果。日志保留不含正文的请求元数据，见[隐私规范](../spec/005-ai-provider-prompt-and-privacy.md)。
7. App 启动与默认配置保存共用 `AIRequestPreviewStore`。iPad、Mac 从中读取无正文的材料预览。保存时先移除旧接收方，待并发保存全部结束后重读数据库的启用文本端点，忽略过期读取。失败时不从草稿推断接收方。实际生成仍单独读取当前配置。

关键文件：

- `Packages/LangoTraceUI/Sources/LangoTraceUI/AIProviderSettingsView.swift`
- `Packages/LangoTraceAI/Sources/LangoTraceAI/AIProviderConfigurationService.swift`
- `Packages/LangoTraceAI/Sources/LangoTraceAI/KeychainAIProviderCredentialStore.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/GRDBAIProviderConfigurationRepository.swift`

测试入口：

- `Packages/LangoTraceAI/Tests/LangoTraceAITests/AIProviderConfigurationServiceTests.swift`
- `Packages/LangoTraceAI/Tests/LangoTraceAITests/AIProviderConfigurationProbeServiceTests.swift`
- `Packages/LangoTraceAI/Tests/LangoTraceAITests/KeychainAIProviderCredentialStoreTests.swift`
- `Packages/LangoTraceData/Tests/LangoTraceDataTests/AIProviderConfigurationRepositoryTests.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/AIProvider/AIProviderSettingsTests.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/AIProvider/AIProviderSettingsProbeTests.swift`

### 4.5 TTS 生成、local artifact cache 和播放 coordinator

1. 用户点击单句 `听`。
2. UI 通过 `SentenceAudioPlaybackActions` 调用 `SentenceAudioPlaybackCoordinator`。
3. coordinator 读取默认可播放 TTS 配置和 Keychain secret。
4. 如命中有效本地 TTS artifact，直接解析 playback source 并播放。
5. 如 cache miss 或 artifact 损坏，调用 TTS 生成服务，校验音频，写入 local media artifact，再播放。
6. 取消会停止当前播放 / 生成链路并更新 UI 状态。

关键文件：

- `LangoTraceApp/SentenceAudioPlaybackAssembly.swift`
- `Packages/LangoTraceCore/Sources/LangoTraceCore/SentenceAudioPlaybackCoordinator.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/LocalMediaArtifactStore.swift`
- `Packages/LangoTraceAI/Sources/LangoTraceAI/SentenceTTSGenerationService.swift`
- `Packages/LangoTraceSpeech/Sources/LangoTraceSpeech/TTSAudioPlaybackService.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/SentenceAudioPlaybackActions.swift`

测试入口：

- `Packages/LangoTraceCore/Tests/LangoTraceCoreTests/SentenceAudioPlaybackCoordinatorTests.swift`
- `Packages/LangoTraceAI/Tests/LangoTraceAITests/SentenceTTSGenerationServiceTests.swift`
- `Packages/LangoTraceData/Tests/LangoTraceDataTests/LocalMediaArtifactStoreTests.swift`
- `Packages/LangoTraceData/Tests/LangoTraceDataTests/MediaArtifactPlaybackSourceResolverTests.swift`
- `Packages/LangoTraceSpeech/Tests/LangoTraceSpeechTests/TTSAudioPlaybackServiceTests.swift`
- `LangoTraceAppTests/SentenceAudioPlaybackAssemblyTests.swift`

### 4.6 跟读、听写和回译

1. 用户从练习 Tab 记录卡片或记录详情逐句 `练` 进入句子列表 / 单句练习页。
2. UI 创建 `PracticeSessionRouteSeed`，携带 entry、learning material、sentence identity、sentence index、target text hash、target language code 和句子快照。
3. `PracticeSessionViewModel` 通过 `PracticeActions` 调用 App 层，`GRDBPracticeRepository` 创建或恢复 shadowing session，并保存 `PracticeSentenceSnapshot`。
4. 单句页的听示范按钮复用 `LearningContentStore` 的 `SentenceAudioPlaybackActions` 和 `SentenceAudioPlaybackCoordinator`，以 route seed 构造单句 TTS 请求，不复制 TTS 生成 / artifact cache 路径。
5. 用户显式点击开始录音后，ViewModel 先停止当前示范播放，并在本地 playback flag 活跃时拒绝开始录音；`PracticeRecordingService` 调用 `AppPracticeRecordingEngine` 请求麦克风权限并写入 staging 文件。
6. 停止录音后，`PracticeActionsAssembly` 读取当前会话已存尝试的最大编号，避免复用失效或未提交完成的序号。`LocalMediaArtifactStore` 预约后移动文件，核对大小，再按本次媒体 ID 标记就绪。`PracticeRecordingPublication` 在媒体更新的同一事务中核对归属、更新录音并检查受影响行数。文件在事务外，失败时尝试补偿。
   - 若上次保存中断，App 在再次进入已有会话时通过 `PracticeRecordingRecovery` 核对早于本进程首次装配练习时间的未完成预约。仅在有效归属、路径、长度和文件哈希吻合时恢复。全局暂存清理会先查询待提交录音 ID。详见[中断恢复复核](../review/rounds/2027-01-02-recover-interrupted-recordings/README.md)。
7. `GRDBPracticeRepository` 对列表、回放和完成采用同一组可用条件，要求媒体与录音均就绪、未失效且归属一致。`LocalMediaArtifactPlaybackSourceResolver` 在回放前检查文件存在和字节数，不重新计算哈希。详见[录音提交复核](../review/rounds/2027-01-02-recording-ready-transaction/README.md)。
8. 用户点击完成时，repository 在事务中校验 ready recording，并把 `practice_sessions.completed_recording_id` 固定到该次录音，后续重录不会自动漂移完成证据。

关键文件：

- `LangoTraceApp/PracticeActionsAssembly.swift`
- `LangoTraceApp/AppPracticeRecordingEngine.swift`
- `Packages/LangoTraceCore/Sources/LangoTraceCore/PracticeSession.swift`
- `Packages/LangoTraceCore/Sources/LangoTraceCore/PracticeRecordingArtifact.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/GRDBPracticeRepository.swift`
- `Packages/LangoTraceData/Sources/LangoTraceData/GRDBMediaArtifactRepository.swift`
- `Packages/LangoTraceSpeech/Sources/LangoTraceSpeech/PracticeRecordingService.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/PracticeRouting.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/PracticeSessionViewModel.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/LearningContentStore.swift`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/SentenceAudioPlaybackActions.swift`

测试入口：

- `Packages/LangoTraceCore/Tests/LangoTraceCoreTests/PracticeSessionReducerTests.swift`
- `Packages/LangoTraceCore/Tests/LangoTraceCoreTests/PracticeAudioCoordinationTests.swift`
- `Packages/LangoTraceData/Tests/LangoTraceDataTests/GRDBPracticeRepositoryTests.swift`
- `Packages/LangoTraceData/Tests/LangoTraceDataTests/MediaArtifactRepositoryTests.swift`
- `Packages/LangoTraceCore/Tests/LangoTraceCoreTests/SentenceAudioPlaybackCoordinatorTests.swift`
- `Packages/LangoTraceSpeech/Tests/LangoTraceSpeechTests/PracticeRecordingServiceTests.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/PracticeRouteSeedTests.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/PracticeSessionViewModelTests.swift`
- `Packages/LangoTraceUI/Tests/LangoTraceUITests/LearningContentStoreSentenceAudioCoordinatorTests.swift`
- `LangoTraceAppTests/PracticeRecordingConfigurationTests.swift`
- `LangoTraceAppTests/AppEnvironmentPracticeBootstrapTests.swift`

#### 听写、回译与练习状态

- 句子列表按练习方式进入单句页。`GRDBPracticeRepository` 保存文本作答，听写记录本地差异，回译仅展示参考。用户另行请求回译点评时必须先确认语言空间、目标语和水平仍可用，失败时保留本地答案。
- iPhone 练习列表返回时只刷新进度，读取失败保留上次快照并显示可重试错误。`PracticeProgressLoadState` 由 `LearningContentStore` 持有，`PracticeView` 不把失败显示为零进度。`PracticeProgressQuery` 统一按当前材料和句子匹配。记录卡片、时间线筛选、句子续练分别使用跨方式去重计数、跟读完成录音引用、当前方式的句子集合。三者的口径见[练习学习域规范 §7](../spec/013-practice-learning-domain.md)。
- 重新分析替换句子后，续练优先使用精确关联。旧句子引用被清空时，按当前语言空间、记录、材料、练习方式、句子位置和目标文本匹配，在写事务内重新关联。保留原录音和作答。文本改变或会话已删除时不复用。

#### 时间线、记忆和本地搜索

- `groupEntriesByDay` 接收按时间倒序的记录，每组计算一次本地午夜，用 `ArraySlice` 保留原顺序。筛选需保持降序，不能按固定 24 小时推算本地日界线。
- `LearningContentStore` 为当前空间持有 `MemoryWorkspace`。加入记忆成功或确认导入后使相关读取失效，复习后更新列表与统计。各读取独立保留上次成功快照并允许重试，丢弃已取消或已过期的回调。仅比较记录总数会错过只新增记忆的导入。
- 三端的 `MemoryCandidateList` 使用 `depositedEntryCandidateIDs` 刷新来自生活记录的已加入标记。查询仅取 ID，先查候选是否已有保存快照，再验证关联记录和当前材料。若空间内没有有效卡片，或没有任何来源候选 ID，则跳过候选遍历。不会把语伴来源和已替换的分析标为当前候选。查询被取消或失败时保留原有读取恢复机制。
- 三端共享的 `DepositedMemoryList` 通过 `MemoryLibraryState` 读取当前空间全部或已掌握的卡片。每批最多 50 张普通卡，搜索可另带一张临时置顶卡。点击加载更多时按原游标继续，续页失败可原地重试。导入、复习或沉淀后从首批重读。切换范围或搜索时立即淘汰旧响应，按 UTF-8 字节去重和标识卡片。
- 三端共用 `SearchPaletteView` 和 `SearchPaletteStore`，本地索引准备成功后启用输入。浮层按语言空间创建会话，关闭时取消准备和查询，下次打开重新检查索引新鲜度。只更改界面语言会保留搜索内容。查询变化立即清空旧选择。仅当前空间内类型匹配、具有目标 ID 的命中可导航。记录命中打开详情，阅读命中优先定位到正文首次匹配的段落，记忆命中在列表中临时置顶。搜索词和命中都不发给 Provider。参见[导航规范](../spec/002-navigation-and-routing.md#本地搜索结果导航)。

#### 阅读导入、续读与选区学习

1. `ReadingLibraryStore` 在导入前固定空间和目标语言。`ReadingImportPreparation` 使用 Core 注册表检查适配器，在后台检查文件元数据、解码并释放临时文件访问权。只有仍属于当前空间会话的准备结果可进入写入动作。已送达存储层的写入保留原目标。
2. `GRDBReadingLibraryRepository` 用游标读取摘要，打开时再加载正文与阅读位置。未筛选的列表复用摘要数组。有筛选时，文档或条件变化使当前筛选结果失效。取消最后一个可见收藏后如有游标则继续取页。
3. `ReadingLibraryStore.openDocument` 在主线程之外解析正文并建立展示模型，分句共用本次渲染的 `ReadingDocumentContext`。只有最新请求能更新选中文档或显示打开失败。保存和删除也按文档与会话校验。编辑开始时保留原始快照，ReadingDocumentChange 在写事务中比对原文和版本。冲突时保留草稿。仅改名不重建句子或推进正文版本，原选区、解释及续读锚点继续有效。
4. `ReadingProgressScroll` 通过 `ReadingViewportLayout` 记录首个可见正文块，按块高度估算字符偏移。搜索落点只消耗一次，单纯搜索跳转不写入进度。普通续读优先使用内容和结构版本均匹配的位置，否则按百分比恢复。滚动写入约每秒合并一次，离开或切后台时提交余量。强制终止可能丢失末次位置。
5. 原生控件按块选取文本。手选片段用 Swift Character，分句用 UTF-16。选择本身不会发送请求。`ReadingDocumentStore` 独立处理解释和朗读，切换选区会同时使两者失效。点击播放片段只朗读选中内容。详见[阅读规范](../spec/012-reading-learning-domain.md)和[验收清单](../testing/local-workflow-regression.md)。

### 4.7 同步、导出、权限和 StoreKit

- `SyncEngine` 通过 `SyncAdapter` 和本地存储协议处理修订与删除，由 `SyncConflictResolver` 处理冲突。`FakeSyncAdapter` 用于测试。App 和设置页均装配 `DisabledSyncService`，尚无真实远端同步。
- `GRDBLocalExportService` 支持记录、沉淀记忆和 inline TXT / Markdown 阅读文档的明文 JSON 包、校验后导入和分块导出。阅读文档会携带正文、结构版本和阅读位置，导入后在同一事务重建结构、句子和本地搜索索引。即使排除凭证，正文仍属于私人数据。三端通过 `PortableTransferActions` 接入原生文件面板，`PortableTransferStore` 管理预览、确认和取消。只授权用户所选文件，输入与输出均限制 32 MiB。选择文件后，`PortableTransferFile.withSelection` 只在预览准备期间持有文件句柄与安全作用域。`PortablePackageReader` 按需读取 UTF-8，每批在完整对象间结束。UTF-16/32 先整包转码。成功、失败或取消均在退出准备时关闭文件。校验后由 `ImportSelection` 在同一个只读快照内分开核对记录、记忆和阅读文档的冲突 ID，每批最多绑定 400 个。某类超过一批时先探测全表是否为空，只有全表为空才能省略该表的逐批查询。其他空间或已删除的行也算占用。同宽查询仅在这次检查内复用预编译语句。零条目或全重复时释放文件数据。有新增时 `PreparedLocalImport` 绑定待新增内容、跳过的 ID、目标和预计结果，`PortableTransferPlan` 向 UI 提供统计和一次性确认操作。放弃预览时释放内容，确认不再读取文件或重复解析。默认只合并同空间 v1 文件。普通换机模式单独读写 v2，附母语和目标语，明确确认目标后保留对象 ID 并映射空间 ID。写事务内复核目标空间、换机语言对和原冲突 ID 是否仍在，仅插入预计新增项并核实写入数，成功后刷新内容投影。在两端都开启换机和携带复习进度时，v3 格式由 `PortableMemoryRows` 选择当前复习进度，`PortableReviewProgress` 校验调度状态，仅新卡恢复。附件包与可恢复备份尚未完成。
- 跟读接入麦克风授权。照片通过系统选择器导入，不要求完整相册访问。相机、语音识别与 OCR 仍待接入。
- StoreKit 购买和恢复、发布材料和隐私标签仍待完成。

### 4.8 照片写作 AI 看图辅助写作（首个照片 → AI 请求边界）

这是当前实现中第一个把**照片内容**纳入 AI 请求边界的数据流，且是该边界的唯一入口：

1. 用户在照片写作页选好照片后，显式点击「让 AI 看图帮我写」并经发送前确认（核心决策 #10；选取 / 滚动 / 写正文 / 保存 / 进入详情都不触发）。
2. `PhotoWritingAssistViewModel` 先调用 `PhotoWritingActions.sanitizeImage`（App Shell 接 `LangoTraceData` 的 `AIImageSanitizer`）把原始 PhotosPicker 字节降采样到 max edge 1024 + 再次剥离 EXIF/GPS，产出 `SanitizedAIImage`；View 不得把原始字节直接交给请求层（脱敏单一入口）。
3. App Shell `PhotoWritingActionsAssembly` 解析默认 text endpoint + Keychain secret，构造 `PhotoWritingAssistService`（`LangoTraceAI`）请求：经 `structuredImagePromptBody`（图片 + json_schema，仅 OpenAI 兼容 Chat / Responses；门控顺序 `supportsImageInput → imageInputEnabled → AIProviderImageSupport allowlist`）发送，按 `mode` 解析两份严格 schema。
4. 请求经 `ai_request_logs`（capability=`photoWritingAssist`）写非敏感日志；照片、备注、产出正文不入日志、不持久化。
5. 请求预览投影（`AIRequestPreviewProjection.photoWritingAssist`）是唯一在 `includedContent` 含 `photoAttachments` 的能力；`alwaysExcludedContent` 不变，其余所有能力仍排除照片（Core 回归测试锁定）。

安全边界要点：照片默认仅本地（保存路径不上传 / 不同步）；唯一外发是上述显式动作的脱敏图片。`photo_writing_assist_operations` 专用摘要表 v1 延后。

### 4.9 多轮对话 + 文本流式传输 seam（独立基础设施，LM03 消费）

语伴的 `CompanionChatStore` 经 App 装配调用下列传输路径。界面流式状态见 §4.15。

1. 调用方构造 `AIChatStreamingServiceRequest`（endpoint + secret + 可选 system + 有序 `[ConversationMessage]`）。
2. `AIChatStreamingService`（`LangoTraceAI`）经 adapter 的 `streamingChatBody`（chat/completions `messages` + `stream:true`；responses `input` + `stream`；**anthropic 顶层 `system` + 必填 `max_tokens` + `content_block_delta` 流式、无 `[DONE]` 由字节 EOF 终止，LM03-S4b 落地**；mimo 流式未验证暂 `unsupportedProvider`；gemini 仍 `unsupportedProvider`）构造请求。鉴权经可动态派发的协议要求 `providerRequestHeaders`（OpenAI Bearer / anthropic `x-api-key`+`anthropic-version` / mimo `api-key`，修复 mimo 旧 override 潜伏鉴权 bug）。
3. 经 `AIProviderStreamingHTTPClient.streamBytes` → `AsyncThrowingStream<UInt8, Error>` 增量读；`ServerSentEventParser` 字节级解析（仅按 `0x0A` 切分，跨 chunk 半行 + 多字节安全），`OpenAIStreamDeltaExtractor` / `AnthropicStreamDeltaExtractor` 提取 delta。
4. 服务以 `AsyncThrowingStream<AIChatStreamEvent>`（全仓首个 throwing 异步流）逐 token yield；流终止于 `[DONE]` 或映射后的错误。
5. **投影就绪不写日志**：`request.projectionMetadata()` 携带 preset / model / lengthBucket / messageCount（无正文 / persona / 密钥）；对话级 `ai_request_logs` 写入由 LM03 在请求终止后经 App-Shell recorder 接线（E6 依赖方向）。

关键文件：

- `Packages/LangoTraceCore/Sources/LangoTraceCore/ConversationMessage.swift`
- `Packages/LangoTraceAI/Sources/LangoTraceAI/AIChatStreamingService.swift`
- `Packages/LangoTraceAI/Sources/LangoTraceAI/ServerSentEventParser.swift`
- `Packages/LangoTraceAI/Sources/LangoTraceAI/AIProviderHTTPClient.swift`（`AIProviderStreamingHTTPClient`）

测试入口：

- `Packages/LangoTraceAI/Tests/LangoTraceAITests/AIChatStreamingServiceTests.swift`
- `Packages/LangoTraceAI/Tests/LangoTraceAITests/ServerSentEventParserTests.swift`
- `Packages/LangoTraceCore/Tests/LangoTraceCoreTests/ConversationMessageTests.swift`

架构备忘录：`docs/architecture/notes/2026-06-25-chat-streaming-provider-seam-notes.md`

### 4.10 学习者模型（Ability 覆盖 + Memory 层 + 学习画像总览页）

系统级、横切语言空间的 Learner Model 子系统（ADR-006），独立包 `LangoTraceLearnerModel`：

1. **Ability 知识覆盖（LM01）**：`GRDBLearnerContextProvider` 经 `AppDatabase.reader` 以 compute-on-read 从 active 沉淀 `memory_items`（JOIN `language_spaces.target_language_code`）聚合 `AbilityCoverage`，**不持久不备份、无 migration**，删除经 active-only 读天然级联（ADR-006 §8/§7）；红线：不读 `memory_candidates`、无 band/level/difficulty。
2. **Memory 层（LM02-S1）**：用户**显式记住**的生活事实 / 目标写入**系统级表 `learner_memory_facts`（v27，无 space FK）**经 `AppDatabase.writer` → `GRDBLearnerMemoryRepository`；准原始策略 `localOnly`/`includedInSystemBackup`/`includedInRecoverableBackup`（ADR-006 §8）。单条删=软删可撤销；系统级「重置 App 对我的了解」=物理 DELETE（不触 `memory_items`/学习记录）。
3. **学习画像总览页（LM02-S1）**：`LearnerProfileSnapshotBuilder` compute-on-read 聚合 Ability 覆盖 + Memory 事实（Learner-owned）+ per-space 复习统计（借用 `memory_items`，系统级重置不改它）；三端 `LearnerProfileView`（独立设置导航项 / iPad·macOS 侧栏 peer，非 SettingsCapability）经 `LearnerProfileActions` 取数与治理；action 以 `async throws` 传播数据库失败，Store 保留 draft / pending mutation、串行 mutation、失败态与重试；语言空间的目标语言或静态水平变化会刷新 profile context；温和水平**不展示降级**（ADR-006 §10）。
4. **Memory 复习（E8）**。会话通过 `MemoryReviewActions` 读取到期批次，按所见卡片提交。GRDB 在一次条件更新中核对有效空间、卡片内容和调度状态，写入成功才计数。普通失败保留卡片和待重试的选择。冲突清除过期队列，提示重读。迟到的加载和对上一张卡的操作不能推进新卡。统计读取失败保留上次成功值并显示重试入口。
5. **盲点（LM02-S3）**：`GRDBLearnerBlindSpotProvider` compute-on-read 读 `practice_text_attempts`（dictation diff）JOIN `language_spaces`，按 `target_language_code` 重跑 `PracticeDictationDiff.compare()` 频次聚合为 `BlindSpot`（{missing,changed,extra}），喂入 snapshot 的盲点分区；**红线只读用户产出 + 机械 diff，绝不读 AI 判定 / learning_text**；规模上限 `LIMIT 200`；总览页诚实标注「来自听写练习」、不下判决。无新表 / 无 writer。
6. **写作风格（LM02-S2、LM03-S4a）**。GRDBLearnerStyleProvider 仅使用未删除空间的有效记录正文。按母语主标签筛选后，在本机识别语言，排除目标语和低置信内容。保留各地区分组及首见顺序，计算句长、词汇丰富度与正式度。语伴在已有双层授权下使用首个匹配组，至少三条样本才读取内部等级。发给提供方的风格片段只含正式度、表达复杂度类别和等级上限，不包含原文或原始指标。见 [规范 005](../spec/005-ai-provider-prompt-and-privacy.md)。
7. **查词捕获 + 分析账本（LM02-S4a，S4b 地基）**：阅读视图 AI 解释 seam（`ReadingDocumentStore.explainSelection` 触发 `lookupCaptureAction`）经 `AppEnvironment.readingLookupCaptureAction` → `GRDBDictionaryLookupEventRepository` 落库**查词行为事件**（v28 `dictionary_lookup_events`，**显式 local-only / 排除备份导出**，`source_content_origin` v1 恒 userAuthored 前向接缝）；`GRDBAnalysisLedgerRepository`（v29 `analysis_ledger`）是 ADR-006 §9 首张分析账本——`(source_type,source_id,analyzer,analyzer_version)` 键 + 高水位 cursor 增量窗口聚合、升版重跑、单调推进。**红线只记用户行为，不记 AI 内容**。建在 S1 v27 writer seam 之上。
8. **内部等级评估（LM02-S4b）**。GRDBLearnerBandProvider 使用当前目标语下有效的用户原文查词和听写错误。最低档无需读取信号。查词达到阈值即停止，否则仅比较最近至多 200 条有效听写，达到剩余阈值后停止重算。完整盲点报告保持原统计和证据。阅读解释通过 BandHysteresis 在连续三次打开文档越阈并满足五次停留后才切档，用户选择优先。语伴使用同一只读估计作为风格复杂度上限，不推进阅读状态。两者均不覆盖用户设置的 LanguageLevel，不从 AI 生成内容或难度判断推导等级。

关键文件：

- `Packages/LangoTraceLearnerModel/Sources/LangoTraceLearnerModel/`（`MemoryFact` / `GRDBLearnerMemoryRepository` / `LearnerProfileSnapshot` / `GRDBLearnerContextProvider` / `LearnerContextProvider`）
- `Packages/LangoTraceData/Sources/LangoTraceData/AppDatabaseLearnerMemoryMigration.swift`（v27）+ `AppDatabase.writer`
- `Packages/LangoTraceUI/Sources/LangoTraceUI/LearnerProfileView.swift` / `LearnerProfilePresentation.swift` / `LearnerProfileStore.swift` / `LearnerProfileActions.swift`

测试入口：`GRDBLearnerMemoryRepositoryTests` / `LearnerProfileSnapshotTests` / `LearnerContextProviderMemoryFactsTests` / `BlindSpotModelTests` / `GRDBLearnerBlindSpotProviderTests` / `StyleImprintModelTests` / `GRDBLearnerStyleProviderTests` / `GRDBLearnerBandProviderTests`（LearnerModel）、`AppDatabaseLearnerMemoryMigrationTests` / `AnalysisLedgerMigrationAndRepositoryTests`（Data）、`AnalysisSignalsTests` / `BandHysteresisTests`（Core）、`LearnerProfilePresentationTests` / `LearnerProfileStoreTests` / `BlindSpotPresentationTests` / `ReadingLookupCaptureTests` / `DeriveBandSourceTests` / `BandPresentationTests`（UI）。

硬接缝：E10 可恢复备份必须纳入 `learner_memory_facts`（否则删库=永久失忆），事实源 `docs/architecture/notes/2026-06-25-learner-memory-persistence-and-security-notes.md`。

### 4.11 语伴 MVP 单线程文本对话（LM03-S1）

- 语伴对话和提取共用 `resolveCompanionProvider`。凭证查询前用 `AIProviderRequestTarget` 固定非敏感配置，查询后重新核对。若需要折叠历史，在摘要阶段结束后再核对。读取生活事实、风格及话题前和回复发出前都复查授权。配置变化不会自动改投其他提供方。

- **入口**：设置开关（默认 OFF，`UserDefaultsCompanionFeatureStore`，per-device）→ 启用后三端入口出现：练习 Tab 二级（iPhone/macOS `CompanionEntryCard`）+ 记录详情「围绕这条记录对话」（三端 `CompanionEntryDetailButton`，方案 A 种子）。关闭即门控隐藏 + 不装配。
- **数据流**：`CompanionChatView` → `CompanionChatStore`（@MainActor）→ `CompanionChatActions`（App 注入）→ `GRDBCompanionRepository`（v30 `conversation_companions`/`companion_threads`/`companion_messages`，per-space、local-only、可导出、不同步）+ `CompanionConversationEngine`（`LangoTraceAI`）。引擎装配 system（`CompanionPromptRegistry` 固定模板 + 三枚举受控片段 + 难度基线读 `LanguageSpace.level`）+ 历史（上下文截断保最近、不动持久）+ 方案 A 当前入口显式选择的单条 Entry，经 `CompanionStreamingTransport`→`AIChatStreamingService`（缓冲非流式 S1）。endpoint 有 credential ID 时必须先通过 `CompanionSecretResolution`，Keychain 失败不创建 transport。成功通过 `GRDBCompanionRepository.appendTurn` 在同一事务持久 user+assistant，失败保输入不伪装。
- **记录来源**：每个页面用空间和路由标识自己的 Store。每次发送用 `CompanionSendContext` 传入当前空间、会话、待带入记录与取消检查。数据库内会话的 `sourceEntryID` 只描述创建来源。创建或复用会话时校验来源，发送时重新按有效空间取正文，在摘要处理后核对内容。授权在成功写入一轮、成功清空或删除消息后失效。主动找话题有独立授权。
- **隐私边界**：S1 **零系统自动注入**（不读 Memory 生活事实 / 不 FTS）→ 仅用户打字 + 显式带入单条记录的主动外发（决策 #10 trivially 满足）；外发经 Provider 抽象 + `projectionMetadata()`（E6）；人设纯枚举防注入（AI-17）；始终目标语（typed directive 契约）。显式 extraction 复用 `CompanionExtractionEngine(scrub: PIIScrubber.scrub)`，历史会话中的手机号和身份证在送出前统一脱敏，持久化原文不被改写。
- **故障恢复**：Provider 未配置 / 不可用 / 拒绝 → honest 失败态（`CompanionReplyFailure`）+ 可重试 + 不丢输入。
- **操作一致性**：`CompanionChatStore` 为 send / extraction 维护 generation 和 cancellation token。clear、delete、reload 或 environment reconnect 会先使旧操作失效，晚到 reply / extraction 不再更新当前 UI。App 在 Provider 返回和本地写入前复查 token。`CompanionMutationGate` 在同一 App action assembly 内串行化 clear、delete、候选、摘要和最终 turn 写入，门内再次检查 token，避免清理后的会话被旧请求复活。
- **跨窗口一致性**：发起请求时用窗口可见的末条 ID 和会话画像开关匹配本地历史，未匹配则停止、刷新并保留草稿。空历史也要严格匹配。摘要和回复共用同一份会话版本，包含会话、有效空间、末条消息 ID 和画像开关。发送前复查来源和会话，回复还校验本次使用的全局授权。摘要与回复写入在各自事务内检查版本。另一窗口清空、尾删、追加或修改画像开关导致版本变化时拒绝旧结果。此判断依赖消息仅追加和尾删，未来如允许原地编辑需扩展版本标记。
- **删除确认**：三端消息菜单可删除该条及之后的所有消息，工具栏清空整段。操作和重试均需确认。确认绑定当前会话、操作代次、最后一条已加载消息和失败标识。设置、沉淀、发送、加载或重接会撤销旧重试。App 在互斥区内调用限定删除。Data 在同一写事务复核有效空间、末条 ID 与删除起点的线程归属，删除消息并按水位作废摘要。冲突时不删除，刷新后由用户重新选择。写入失败保留会话。成功刷新时清除旧的提取结果展示，数据库保留候选及已沉淀记忆。
- **读取失败边界**：`loadThread`、send、extract 的关键消息、计数、摘要、persona 和候选读取失败都返回 honest failure 或 unavailable，不以空历史、默认 persona 或空候选列表伪装成功。真实空线程和读取故障保持可区分的控制流。
- **测试入口**：`CompanionPersonaTests`/`CompanionDeletionSemanticsTests`/`CompanionFeatureStoreTests`（Core）、`GRDBCompanionRepositoryTests`（Data）、`CompanionConversationEngineTests`/`CompanionPromptRegistryTests`（AI）、`CompanionChatStoreTests`/`CompanionChatPresentationTests`（UI）、`AppEnvironmentBootstrapTests`（App secret resolution 与 mutation gate）。
- **未实现接缝**：逐句 TTS 朗读（暂缓，加性后续）；语音输入（远期，schema `input_modality`/`audio_artifact_id` 已预留，见 `docs/architecture/notes/2026-06-25-companion-voice-input-and-engine-boundary-notes.md`）；认知风格 Style v2（AI 校准、opt-in，后置）。**LM03 语伴系列主体全部落地**：对话记忆/滚动摘要 = S3b-1、对话小结 deposit = S3b-2；方案B 主动找话题 = S2b-2（§4.14）；Memory 注入 + PII scrubbing = S2b-1（§4.13）；文本流式 UX + 温和复述 = S3a（§4.15）；Anthropic 多轮+流式适配 = S4b（§4.9）；**Style 受控片段注入 + i+1 下投影 = LM03-S4a 已落地**——`CompanionStyleProjection`（LearnerModel 纯函数）把 surface Style 印记 + **只读** band 量化为 `CompanionStyleDescriptor`（Core，正式度镜像 + 复杂度 ceiling=band.estimatedLevel 封顶），经 `CompanionPromptRegistry` 渲染 `<<<STYLE>>>` 块 + `.styleGroundedPersona` directive；同 `uses_learner_profile` 门装配（Memory+Style 一闸），Style 块零原始内容→无需 scrub、无新 migration/capability/外发类目，band 红线只读。

### 4.12 语伴聊天反哺（LM03-S2a 入站半环 + S3b-2 deposit 闭环）

- **入口**：工具栏按显示的数量提取最后至多 50 条已加载消息。消息菜单允许以所选消息为止提取至多 50 条已加载消息。由用户显式触发。
- **交付物 A 数据流（聊天 → 候选）**：`CompanionChatStore.extractCandidates()` → `CompanionChatActions.extract`（App 注入 `companionExtract`）→ `extractionWindow` 校验空间、会话与整段消息 ID 后读取连续窗口 → `CompanionExtractionEngine`（`LangoTraceAI`，复用 S1 `CompanionStreamingTransport`→`AIChatStreamingService`，固定提取 Prompt `CompanionExtractionPromptRegistry`，结构化 JSON，复用 `PIIScrubber.scrub`）→ `GRDBCompanionRepository.appendCompanionCandidates`（**v31 `companion_memory_candidates` 独立表**，锚定最新用户消息弱引用 `message_id`，删 thread CASCADE / 删消息 SET NULL）→ 读回 `companionCandidateSnapshot(spaceID:)` 全量列表和有效记忆徽标（含来源已删除状态）。每个提取批次使用 UUID 前缀，避免固定 candidate id 冲突。关键历史和候选读写失败返回 honest failure，不伪装成空提取。候选 = 可复算派生（无策略列），界面分别显示本次新增计数和当前空间候选列表。
- **交付物 B 接缝（用户目标语发言 → Ability 产出证据）**：`GRDBCompanionRepository.productionUtterances(spaceID:after:)` 最薄前向读接缝（`role='user'` 且行内 `detected_language == target_language_code`，oldest-first，cursor 窗口），供未来 band 产出消费片读取；**不改 band derive()、不登记 ledger 常量**（plan §D3）。红线守卫 `CompanionRefluxBandGuardTests`：band 源无 `companion` 引用 + 插入聊天数据后 band 不变。
- **隐私边界**：提取 = 用户显式触发重发已存对话，与「重新分析」同构，**不进系统自动注入门**（决策 #10）；capability `companionExtraction` 投影仅含 `companionConversation` 类目，**无新外发类目**，取得凭证后检查取消令牌和会话版本，写入事务内再次校验。已删除、乱序或不连续的选区不得自动替换为新消息。
- **本地查看**。打开语伴只加载对话，工具栏「查看已提取的表达」通过 `CompanionChatActions.loadCandidates` 读取同一快照，不发送或提取。清空对话后仍可查看，已删除空间不能访问。空列表、读取失败和本次提取零新增分别呈现。写后由 `depositedCompanionCandidateIDs` 仅读取本空间语伴来源的有效徽标。
- **语伴批量沉淀**：点击「全部加入记忆库」时固定该窗口展示的候选 ID。任务启动前再次核对空间和顺序。App 将 ID 交给 `GRDBCompanionRepository.depositCandidates`，在同一事务按块核对来源和已有记忆，复用 `MemoryDepositInput` 的五种类型映射和 E7 快照插入。无 entry，难度 medium，初始复习状态 new。缺失或越界则整批回滚。重复加入不重置进度，不恢复软删项，不添加其他窗口新提取的候选。写后回读徽标，不接收旧会话回调。三端共用的 PlatformMainView 只在新增后刷新当前窗口同空间的记忆列表、候选和统计。全程本地，无需访问系统级生活事实或语言水平估计。
- **测试入口**：`CompanionMemoryCandidateTests`（Core）、`CompanionRefluxMigrationAndRepositoryTests`（Data）、`CompanionRefluxBandGuardTests`（LearnerModel 红线）、`CompanionExtractionEngineTests`/`CompanionExtractionPromptRegistryTests`（AI）、`CompanionExtractionStoreTests`/`CompanionCandidatePresentationTests`（UI）；**S3b-2 deposit：`MemoryDepositTests`（Core，companion init + kind 映射 + 既有回归）、`MemoryItemRepositoryTests`（Data，companion deposit entry_id NULL + 幂等 + analysis 回归）、`CompanionDepositStoreTests`（UI，批量标记 / 幂等 / load 预置）**。
- **后续接缝（备忘录）**：band 消费产出正向信号 + 两候选表统一评审面，见 `docs/architecture/notes/2026-06-26-companion-reflux-production-signal-and-candidate-unification-notes.md`。S3b-2 残余：`source_kind 'candidate'` 不区分来源表（UUID 无碰撞，未来扩展来源须纳 source_kind 入幂等键 = migration）。

### 4.13 语伴 Memory 注入 + 两层隐私（LM03-S2b-1，最高隐私门核心）

- **定位**：决策 #10 **首个系统自动注入外发**实例——把用户系统级生活事实（`learner_memory_facts`）经受控选择 + PII 脱敏后注入语伴 system prompt，使语伴「记得」用户生活背景。与 S1「用户打字发送」、S2a「用户点提取重发已存对话」严格不同类。
- **两层隐私控制**：① **全局三态 consent**（`CompanionMemoryConsent` notDecided/enabled/disabled，`UserDefaults`，非敏感）——授权 UX = **首次开启的一次性预览披露 + 全局关**（spec/008 §2 / ADR-008 §6，**非每次弹窗 / 非发送前拦截**，日常零摩擦）；`notDecided` 期间不注入；② **per-conversation 开关**（v32 `companion_threads.uses_learner_profile` DEFAULT 1）。
- **注入门权威判定**：落 App 端 `companionSend` async——`CompanionInjectionGate.shouldInject(consent:threadUsesProfile:)`（纯函数四态可测）；consent 最后一刻读 `UserDefaults`、toggle 读自同一 thread 行；UI store `canInjectMemory` 仅呈现、非外发授权 source of truth。
- **数据流**：consent+toggle 门开 → `GRDBLearnerContextProvider.companionMemoryFacts()`（一次快照，按 v37 部分索引每类最多读 5 条，最多 20 条）→ `CompanionMemorySelection.select`（时近性 + 种类配额 top-5、不读 salience、仅 .global、LearnerModel 纯函数）→ `.text` → `CompanionConversationEngine`（新 `scrub` seam = `PIIScrubber.scrub`）对**注入片段 + 历史回放 + 用户输入**统一 outbound 脱敏 → `CompanionPromptRegistry.systemPrompt(memoryContext:)` delimiter `<<<MEMORY>>>` 包裹（引用非指令，`.memoryGroundedContext` directive 结构可测）。**持久化存原文，仅 outbound 脱敏**。
- **诚实披露**：新 capability `.companionConversation` + 新 included descriptor `.curatedLearnerMemory`；`.longTermMemory` **保持全局 always-excluded 恒真**（原始全量长期记忆库不外发）；一次性预览（`CompanionMemoryPreviewModel`，**不复用绑 entry 的 `RequestPreviewCardModel`**）同时展示「发：curated 子集」与「不发：完整记忆库 / 照片 / 录音」。
- **band 红线隔离**：注入只读 `learner_memory_facts`，**不碰 band derive() / 不读 AI 难度 / learning_text**；守卫 `CompanionMemoryInjectionBandGuardTests`（选择层源无 band 机器 + 注入路径后 band 不变）。
- **PII scrubbing v1**：手机号（`1[3-9]\d{9}`）+ 身份证号（18 位末位 X/数字），确定性正则、中性母语占位、outbound-only、不入日志。剩余风险：国际号 / 邮箱 / 地址 / 误杀练习数字（「宁少杀勿多杀」）。
- **测试入口**：`PIIScrubberTests`/`CompanionMemoryConsentStoreTests`/`CompanionInjectionGateTests`/`CompanionThreadProfileToggleTests`（Core）、`CompanionMemorySelectionTests`/`CompanionMemoryInjectionBandGuardTests`（LearnerModel）、`CompanionPromptRegistryTests`/`CompanionConversationProjectionTests`/`CompanionConversationEngineTests`（AI）、`CompanionMemoryToggleMigrationTests`（Data）、`CompanionMemoryInjectionUITests`/`CompanionMemoryPreviewModelTests`（UI）。
- **范围外（S2b-2 / v2）**：方案B 主动找话题（强依赖本片隐私闸）；salience / FTS 相关性召回；companionOnly 事实注入；对话级注入日志；邮箱 / 地址 PII。

### 4.14 语伴方案B 主动找话题（LM03-S2b-2，系统自动注入记录）

- **定位**：用户无方案A 显式带入记录时，语伴**授权后自动从用户记录里挑一条开启话题**（决策 #10 第二个系统自动注入实例）。**仅 send 回合内**触发——不破 S1「冷启动 load 零外发」铁律（`CompanionChatStore.load()` 从不 send）。
- **两层隐私**：① 全局一次性话题授权 `CompanionTopicSourcingConsent`（三态 `UserDefaults`，mirror S2b-1，首次预览披露、非每次弹窗、`notDecided`/`disabled` 不找话题）；② **复用 v32 `uses_learner_profile`**（语义自本片统一为「使用我的内容＝画像＋记录」，关一处同关 Memory 注入与找话题）。注入门 `CompanionInjectionGate.shouldSourceTopic` 纯函数四态可测。
- **数据流（send 回合内）**：`companionSend` 无方案A种子 + `shouldSourceTopic` 门开（consent 最后一刻读 + 同 thread 行 toggle）→ `GRDBCompanionRepository.recentTopicCandidates(spaceID:limit:1)`（**纯 `entries.body`、排软删、仅当前 space**；**不用 FTS**——FTS 须 rebuild 易陈旧 + body 折叠 AI `learning_text`）→ `CompanionTopicSelection.select`（recency top-1，LearnerModel 纯函数）→ `.body` → `CompanionConversationEngine`（scrub seam）脱敏 → `CompanionPromptRegistry.systemPrompt(broughtInRecords:)` `<<<RECORD>>>` 引用非指令 + `.topicGroundedInBroughtRecord` directive。
- **诚实披露**：新 included descriptor `.broughtInRecords`（**A/B 共用**：方案A 用户显式带入 + 方案B 自动找）；`companionConversation(..., hasBroughtInRecords:)` 注入时披露；一次性预览 `CompanionMemoryPreviewModel` 复用展示「发：你的 1 条记录 / 不发：完整记录库 / 照片 / 录音」。
- **连带修复（S2b-1/方案A 既有漏洞）**：S2b-1 的 engine scrub seam **遗漏 `seedEntryBody`**（方案A 记录正文未脱敏外发）+ 方案A 记录在 preview 零披露。本片把 `seedEntryBody` 纳入 scrub + `.broughtInRecords` A/B 共用披露，一并修复。
- **band 红线**：只读 `entries.body`，**不取 FTS snippet（含 AI 文本）/ 不碰 derive()**；守卫 `CompanionTopicSelectionBandGuardTests`（源 grep + 数据源行为断言）。
- **测试入口**：`CompanionTopicSourcingConsentStoreTests`/`CompanionInjectionGateTopicTests`/`CompanionTopicCandidate`（Core）、`CompanionTopicSelectionTests`/`CompanionTopicSelectionBandGuardTests`（LearnerModel）、`CompanionPromptRegistryTests`/`CompanionConversationProjectionTests`/`CompanionConversationEngineTests`（AI）、`CompanionTopicCandidateRepositoryTests`（Data）、`CompanionTopicSourcingUITests`（UI，含冷启动零外发回归）。
- **v1 残余 / 范围外**：单条记录 PII 集中（仅手机号/身份证脱敏，缓解 = top-1 + 一次性预览 + 可关）；同会话可能重复引用最近记录（不追踪已用种子）；recency ≠ 相关（FTS 精排 / 子范围授权 / 独立 `uses_record_topics` 列留后续 + architecture note）。无新 migration（复用 v32 + 只读 entries + UserDefaults consent）。

### 4.15 语伴文本流式 UX + 温和复述（LM03-S3a，纯显示 + persona 暴露）

- **定位**：把 S1「缓冲整段再显示」非流式 UX 升级为**逐字流式显示**，并暴露既有温和复述纠错档。**流式只改显示，不改外发**——请求体 / 内容类目 / 隐私闸 / PII scrub 与 S1·S2b 完全一致；**无新 migration、无新 AI capability、无新外发类目**；不碰 band 红线。
- **流式数据流**：传输层每个增量都由 `CompanionConversationEngine.reply` 拼入全文。引擎通过 `onPartial` 提交逐渐增长的完整回复。仅在 Store 的界面队列使用 `AsyncStream.bufferingNewest(1)`，单一 MainActor 消费者忙碌时保留最新的待展示全文。消费中的一份仍可先展示。不能把此策略用于增量传输队列。完成、取消或失败清空临时气泡。
- **持久化不变量**：`inFlightReply` 纯 UI 派生态，**从不进持久路径**；仅成功 outcome 的**完整缓冲文本**持久（engine `.reply(text:)` 返回全文，App 持久之）；失败 / 取消任何路径无条件清空 `inFlightReply` + 保 draft 不伪装（ADR-008 §7）。
- **温和复述（persona 暴露）**：v1 暴露既有 `CompanionCorrection.warmRecast` 二元 opt-in（默认 `.ifNeeded` 关），directive `correctionPolicy(.warmRecast)` + 受控片段文本早已映射。`CompanionLoadedThread` 加 `correction`（struct 默认值，不破坏构造）；App `loadThread` 带出 `loadPersona(spaceID).correction`；store `gentleRecastEnabled` 派生 + `setGentleRecast`；toggle 经 App **read-modify-write**——persona 为 per-space（`conversation_companions`），`savePersona` 全字段 upsert，故 `loadPersona`→仅改 correction→save，保 tone/formality。
- **故障恢复**：先 yield 部分 delta 后抛错 → `onPartial` 已回调但最终 `.failure`，store 据此清空 in-flight、不持久部分回复（honest failure）。
- **测试入口**：`CompanionConversationEngineTests`（流式 onPartial 累积 / 空流不回调 / 部分后失败，AI）、`CompanionPromptRegistryTests`（warmRecast fragment 文本，AI）、`CompanionStreamingStoreTests`（partials 累积 + 失败清空 + recast 派生与路由，UI）、`GRDBCompanionRepositoryTests`（read-modify-write 保 tone，Data）。
- **范围外**：对话记忆 / 滚动摘要（LM03-S3b-1，见 §4.16）；对话小结（LM03-S3b-2）；常驻建议 chip / 长按翻译·解析·提示（长按能力未建）；persona tone/formality 编辑器 / `.none` 档；Anthropic 多 Provider 流式适配（LM03-S4）。

### 4.16 语伴对话记忆 / 滚动摘要（LM03-S3b-1，上下文窗口压缩 + 失效重建一致性）

- **定位**：会话超窗时把**老化出 recent-verbatim 窗**的较早轮次压缩为滚动摘要（`<<<CONVERSATION MEMORY>>>` 引用块）注入语伴 system prompt，长对话保持「记得你上次说的」（idea-03 §3.2/§5.2/§3.11）。**只压缩本会话自身消息、不注入外部数据**——区别于 S2b-1 Memory 注入（注入外部系统级事实 = 最高门）。
- **隐私归类（语伴整体 opt-in 内，无新 consent 门）**：摘要系统自动触发，但被摘要内容 = provider 在本会话早轮已收到的对话（同会话同 provider、内容已见过），无新外发类目/无外部数据 → 归语伴整体 opt-in，**不新增 consent 门**；诚实披露经新 capability `.companionSummarization`（preview-only、不写 `ai_request_logs`，includedContent = `[.companionConversation]`，外部数据全 excluded）；被摘要轮 + 现有摘要经 `scrub`（PIIScrubber）outbound 脱敏。
- **触发判定（引擎纯函数，可单测）**：`CompanionConversationEngine.shouldSummarize(messageCount:watermark:threshold≈24:recentVerbatimWindow≈12)`——超阈值且存在老化出窗未折叠轮次 → true。判定不埋 App（自审 P0-3）。
- **数据流（send 回合内，App `companionSend`）**：`shouldSummarize` true → 取老化出窗且 `sequence > 水位` 的待折叠轮 → `engine.summarize(messagesToFold:existingSummary:)`（非流式缓冲、`CompanionSummarizationPromptRegistry` `builtin.companion.summary.v1`、scrub 覆盖被折叠轮 + 现有摘要）→ 成功则 `repository.updateRollingSummary(text:coversThroughSequence:新水位)`（失败 = honest failure，不更新、不阻塞回复）→ `reply` 只发 `sequence > 水位` 的未摘要近端轮 + `conversationMemory: 摘要文本`（无重叠双发）。reply 仍走 S3a `onPartial` 流式（摘要不流式、在 reply 前完成）。
- **持久化（v33）**：`companion_threads` 加 3 列 `rolling_summary`/`summary_covers_through_sequence`/`summary_updated_at`（派生 cache 列，水位模型，无 fingerprint）；`CompanionRollingSummary`（Core 值类型）；local-only 不同步、随 thread 行 backup/export lane（可重建、恢复安全）。
- **失效重建一致性（idea-03 §3.2，本片最高风险）**：`deleteMessageAndSubsequent`/`clearThread` 在**既有同一 `writer.write` 事务内**——删除点 `sequence ≤ 水位`（或 clear）→ 同事务清空摘要 + 水位（SQLite 原子、无中途态）；删除点 > 水位 → 保留；水位 null → no-op。重建惰性：失效后下次 send 再超窗重摘。
- **band 红线隔离**：摘要只读 `companion_messages.content`，**不碰 band derive() / 不读 AI 难度 / learning_text**；守卫 `CompanionRollingSummaryBandGuardTests`（摘要专属源级 grep 无禁词 + 插入对话 + 摘要后 band 不变）。
- **测试入口**：`CompanionRollingSummaryRepositoryTests`（v33 + 一致性六态，Data）、`CompanionConversationEngineTests`（shouldSummarize 四态 / summarize 缓冲·失败·scrub / conversationMemory 注入，AI）、`CompanionSummarizationTests`（prompt directive + 披露，AI）、`CompanionRollingSummaryBandGuardTests`（红线，LearnerModel）。
- **范围外**：对话小结（S3b-2）；成本软提示 UI（§6.8 defer）；摘要经 `LearnerContextProvider` 统一取用（§3.11 v2 generalize，本片 companion-owned + repo 方法封装预留迁移点 + architecture note）；fingerprint 增量免重算（v2）；per-conversation 摘要开关（defer，「关语伴」已是整体 opt-out）。

## 4.17 架构与性能收敛（2026-12-30）

本轮审查在不改变本地优先和 Provider 隐私边界的前提下，完成以下低风险收敛：

- `AppDatabase.currentSchemaVersion` 统一作为导出 manifest 的 schema 事实源，版本由最新迁移及其测试约束。持久数据库启用 WAL、5 秒 busy timeout、外键、`synchronous=NORMAL`、有界 WAL checkpoint 和 journal size，内存数据库保持独立配置。
- 新增 guarded hot-read indexes，覆盖阅读文档列表、练习文本尝试、AI 日志、诊断事件、memory 列表 / due、当前 learning material、阅读 source anchor、生命周期、AI operation 和语伴消息。
- v41 为阅读句子的 block_id 建立外键索引。替换正文删除段落时，级联检查按段落定位，不逐段扫描其他资料的句子。
- v42 在两类候选表上按材料定位待删行，并对两类候选和练习会话的非空句子引用建立索引。SQLite 删除旧句子时可直接定位三处外键关联。
- 阅读文档列表改用元数据窄投影，标签和合集改为按文档集合批量预取。全文正文不会在列表查询中载入。
- FTS 先按 `object_kind`、rank 和 rowid 在 SQL 内选出每组前 `perGroupLimit` 个行号，再取标题、正文和定位信息。短词按规范 007 在字面量扫描和转义 LIKE 之间选择，通过 v39 的 idx_short_search_order 按空间和类型分别取映射窗口。连续满窗口顺序读 FTS，窗口从 1,024 个行号逐次加倍至 8,192。遇到空洞或不足一窗时，先缩至初始大小在相同下界重试，稀疏和尾段用行号回表。核对行身份并按剩余配额截断。当前组满额即停，无命中仍可能扫描当前空间的全部对象。索引重建时通过 cursor 读取 entries、active deposited memory 和当前 active 文档结构，并排除历史 `structure_version`。v36 通过 `search_index_space_state` 和 SQLite source-revision triggers 让搜索面板在打开和每次有效查询时检查有效空间与索引版本。v38 通过对象映射与部分索引追踪待刷新对象，修订号变化后由 `SearchIndexRefresh` 在写事务中复查，按对象刷新或按空间重建。重建与增量共用投影，保留显式修复入口。查询不复用过期索引，同一 store 的重复 prepare 不启动重复写任务，准备失败显示 Retry。导入仅新增记忆时，下一次打开搜索也会按当前空间修订号更新。重复导入跳过已有 ID，不触发无效更新。
- 阅读页面 reload 同时发起 active / deleted-only 查询，删除列表通过 `ReadingLibraryActions.listDeletedDocuments` 直接走 `library_status = 'softDeleted'`，不会重新读取并过滤 active 文档；搜索输入和 `.favoritesOnly` 收藏筛选只刷新 active 列表，收藏条件通过 action seam 下推到 repository SQL，减少收藏视图的 summary、关系预取和 SwiftUI diff 工作。阅读库标签和合集 relation 预取复用同一筛选条件的 `visible_documents` CTE，不再拼接文档 ID `IN` 参数，避免 SQLite bind-limit，并以 cursor 映射关系行。长文档 Markdown parse / render 转移到 detached user-initiated task，并通过 generation token 丢弃过期结果。Markdown renderer 对每个 block 只分割一次句子，选择上下文复用同一批 `ReadingSentenceSegment`，避免按句子重复扫描段落。
- 阅读 active library 使用 `ReadingLibraryPageRequest` 的 bounded keyset cursor，排序固定为 `last_opened_at DESC, updated_at DESC, title ASC, id ASC`，favorite、search、collection 和 tag 条件均在 Data SQL 下推。首屏独立查询 collection/tag facets，后续页复用 Store 中的 facet，避免每次触底重复 DISTINCT scan。`ReadingLibraryStore` 以 page cursor、generation、取消和文档 ID 去重保护 append，iPhone、iPad、macOS 都在最后可见行触发下一页。回收站使用独立 `ReadingDeletedLibraryPageRequest` / `ReadingDeletedLibraryPageCursor`，按 `deleted_at DESC, updated_at DESC, title ASC, id ASC` 进行 NULL-safe keyset 分页。Store 维护 deleted cursor、load-more、取消、generation stale guard 和去重，恢复或空间切换会重置分页。v35 增加对应排序索引，旧 `listDeletedDocuments` 仅保留兼容 fallback。
- 阅读文件导入先执行 metadata preflight，再由 utility detached loader 完成文件读取和 UTF 文本解码。security-scoped access 覆盖 loader 的完整 await 生命周期，取消检查阻止旧任务进入 repository 写入。
- 阅读解释缓存的异步 sentence lookup 捕获 Store generation、document ID 和 space ID，选择切换或语言空间变化后只丢弃过期回填，不覆盖当前解释结果或 cache map。解释 cache load 只合并当前文档缺失的 sentence IDs，fresh explanation 不会被慢回填清空；insert / regenerate delete 通过 store 内串行 persistence chain 保持调用顺序。band 评估 await 回写前同时验证 generation、document、space、目标语言和静态水平，旧文档结果不会改写当前解释模式。
- 语伴仓储的单条消息与完整对话轮次共用 `insertMessage`，后者的两条消息在同一事务内写入。历史修订按原始字节核对会话、空间及末条消息 ID，并核对画像开关。候选表达写入时核实来源消息所属会话。异常文本和 ID 的处理见[专项审查](../review/rounds/2027-01-02-practice-companion-integrity/README.md)。
- 语伴发送路径使用 `GRDBCompanionRepository.replyHistory`，在同一个读事务中取得消息计数、摘要和原文。没有待折叠摘要时读取最近 20 条。需要更新摘要时只取序号严格大于摘要水位的消息，保留末尾 12 条，折叠其余内容。首次生成或摘要失效后才需重新读取全部未覆盖历史。界面首屏和更早消息均调用 `messagePage`，使用 `(thread_id, sequence)` 索引倒序取最多 51 行，按正序展示至多 50 条。额外一行决定能否继续翻页。翻页以首条消息的 sequence 为排他上界，失败可原地重试。清空和重载使旧分页失效。提取表达按用户选择的至多 50 条连续消息单独读取。
- 会话画像和柔性纠错开关只在会话就绪且没有进行中的本地修改时可用。保存期间阻止重复写入、新发送和新提取。写入成功后才更新开关，失败保留原值。重新加载或重连后，旧操作的成功、错误及解锁均不得影响新会话。已提交的持久化写入由后续读取反映。
- `CompanionChatStore.load()` 按加载代次丢弃旧对话及旧写入回调。打开对话不读取记忆徽标。显式查看表达时使用独立请求 ID，关闭、重载或重连后丢弃迟到的成功和失败。打开表达列表也会使旧删除确认失效。
- 同一语言空间的母语、目标语言或水平更新会刷新阅读文档上下文、清理解释缓存和选择状态；同步 key 包含这些字段，避免依赖切换空间 ID 才更新。
- 学习内容生产路径通过 `LearningContentProjectionReader` 在一个 SQLite read transaction 内批量读取 active entries、current material rendering、句子、memory、practice 和 readiness。六组查询使用窄列 `Row.fetchCursor`，句子、memory、practice 和 readiness 在 cursor 内直接组装最终值，避免保存纯中间 `Row` 数组。`LearningContentStore` 以 generation token、取消检查和 latest-wins 规则应用异步结果，失败时保留上一份快照。rendering 和 practice items 由 projection cache 提供，兼容测试路径仍保留同步 repository fallback。 三端主界面不再在 `.onAppear` 重复调用 `ensureSeeded`，避免页面重现时取消并重启完整 read transaction。
- PhotoWriting 使用 generation token 管理 PhotosPicker task，预览通过 ImageIO thumbnail 下采样。Entry photo display 通过 `PhotoDisplayRequest` 传递页面像素上限，在 utility detached task 中按 thumbnail → original 候选顺序用 ImageIO 从 URL 下采样，并在 UI task 中丢弃取消或过期结果。媒体 artifact hash 和练习录音 stop metadata 都以 1 MiB 分块读取。
- 学习内容首屏通过 `LearningContentStore.loadState` 区分 `loading`、`ready` 和 `failed`。`LangoTraceRootView` 仅在没有旧 snapshot 时显示共享 loading / failed overlay，失败提供 Store retry action，后台刷新失败继续保留旧内容。
- `scripts/verify.sh` 和 CI 当前覆盖 Core、Data、AI、Speech、Sync、LearnerModel、UI 以及 Python tooling unit tests。真实 Provider probe 仍是显式开发动作。

`GRDBLocalExportService.writeExportPackage` 在单个 `DatabaseReader.read` 快照内执行 checksum / count cursor pass 和 JSON cursor pass，通过 bounded byte sink 写出，保留旧 `exportPackageData`、导入 API 与 v1 checksum 语义。流式导出按 ID 校验时使用 GRDB 的 `swiftCompare`，使 Unicode 组合字符的排序与 v1 整包实现一致。导入按类型在同一写事务内复用预编译语句，跳过已有 ID，阅读文档在事务内重建结构和搜索索引，写入失败则整体回滚。附件目录导出已有清单分块写入、大小上限和磁盘预检。Data 层可以按指定空间逐块校验并暂存附件。两条路径都先写私有同级目录，成功后排他重命名。暂存不写数据库，未接入 App。附件关系恢复、ZIP、加密备份、学习材料和练习主数据的完整导入导出仍未实现。`DatabasePool` 持久化读写并发基础设施和照片展示下采样 / 缩略图回退已分别完成并通过专项测试。学习内容仍有少数 practice session 和写后即时读取使用同步兼容 seam，后续可在独立方案中继续收敛。

## 5. 模块依赖方向

当前依赖方向：

```text
App Shell -> UI -> Core
App Shell -> Data / AI / Speech / Sync / LearnerModel
UI -> Core / Data / LearnerModel
Data -> Core
AI -> Core
Speech -> Core
Sync -> Core
LearnerModel -> Core / Data
```

当前 App target 通过 `project.yml` 依赖所有本地 package；package 之间仍应保持 Core 向下无依赖、具体实现由 App 组装。UI 自 LM02-S1 起依赖 LearnerModel（消费学习画像总览页类型；LearnerModel 不反向依赖 UI，无环）。

## 6. 禁止反向依赖

- Core 不依赖 SwiftUI、GRDB、Keychain、URLSession Provider 实现、AVFoundation 或 Sync Adapter。
- UI 不直接访问 SQLite、Keychain、对象存储、真实网络 Provider、文件系统 artifact path 或同步密钥。
- Data 不引入 SwiftUI 页面状态，也不保存 API Key 明文、密文、hash、尾号、请求体或响应体。
- AI 不把真实用户生活记录、照片、音频或 Prompt Preset 内容用于配置 probe。
- Speech 不决定 Provider 配置存储和 Keychain 读取策略。
- Sync 未实现前不得把主数据、派生数据和 cache 的同步边界写成已落地。
- Workflow、review、plan、reference research 不得覆盖 ADR、spec 或 architecture 的权威关系。

## 7. 已知故障与恢复路径索引

本节是异常路径和测试覆盖视图，不替代 bug plan、spec 或 review round。发现真实缺陷时，仍应在 `docs/plans/active/` 创建对应任务。

| 能力 / 边界 | Failure mode | Recovery path | User-visible result | Diagnostics / log | Test status | Test file or verification | Current owner document |
| --- | --- | --- | --- | --- | --- | --- | --- |
| App 启动和语言空间恢复 | 数据库或 repository 读取失败 | `AppSessionState` 清空当前空间，记录 `recoveryState`，欢迎页保留重试入口 | 用户重试恢复后继续 | App session recovery state；运行期问题可用 `scripts/capture-runtime-log` | Partial | `LaunchFlowTests.swift`、`LanguageSpaceRepositoryTests.swift`、`AppEnvironmentBootstrapTests.swift` | 本文档；`docs/spec/002-navigation-and-routing.md` |
| 语言空间删除 fallback | 删除当前空间后无 fallback | repository 返回空 fallback，session 刷新列表并回 onboarding | 不停留在悬空当前空间 | repository error / session recovery state | Yes | `LanguageSpaceRepositoryTests.swift`、`LanguageSpaceManagementTests.swift` | 本文档；`docs/spec/navigation/impl.md` |
| GRDB migration / repository 写入 | migration 失败、写入失败、唯一约束或软删除冲突 | repository 抛出稳定错误；UI / App 层按当前 action 显示失败或保持旧状态 | 保存失败，不伪装成功 | Data repository error；必要时 runtime log | Partial | `AppDatabaseTests.swift`、`LanguageSpaceRepositoryTests.swift`、`GRDBLearningContentRepositoryTests.swift`、`AIProviderConfigurationRepositoryTests.swift` | `docs/spec/007-data-storage-migration-export-and-attachments.md` |
| AI Provider 配置缺失 | 未配置 profile / endpoint / model / secret | 配置 service 返回 input invalid 或 missing credential；probe / 生成不继续发送真实请求 | 设置页显示未配置或输入无效 | validation event / diagnostic event，不含 secret | Yes | `AIProviderConfigurationServiceTests.swift`、`AIProviderSettingsTests.swift` | `docs/spec/005-ai-provider-prompt-and-privacy.md` |
| Keychain 读取失败 | secret 缺失、拒绝、不可用或 decode 失败 | 映射为稳定 credential error；数据库不回填明文；生成 / probe 失败收口 | 用户看到凭证相关失败，需要重新保存或检查系统 Keychain | diagnostic event 只记录阶段和分类 | Partial | `KeychainAIProviderCredentialStoreTests.swift`、`AIProviderCredentialReferenceTests.swift` | `docs/spec/008-permissions-local-privacy-and-diagnostics.md` |
| Provider probe 失败或取消 | 网络失败、401、模型不存在、超时、用户取消 | probe result 记录 capability status；取消不当作 validation failure | 设置页显示对应失败或取消状态 | validation event；固定低敏请求 | Yes | `AIProviderConfigurationProbeServiceTests.swift`、`AIProviderSettingsProbeTests.swift`、`Tests/Tooling/test_probe_openai_compatible_api.py` | `docs/prompts/ai-provider/provider-configuration-probe.md` |
| 学习材料生成 / 重新分析失败 | Provider 错误、结构化输出非法、secret 缺失、取消 | 写入 operation failure / cancelled summary；取消保持终态，不覆盖为成功 | 记录详情显示失败、取消或可重试状态 | operation summary；diagnostic event 分类 | Partial | `LearningMaterialGenerationServiceTests.swift`、`GRDBLearningContentRepositoryTests.swift`、`LearningContentStoreCancellationTests.swift` | `docs/spec/learning-content/impl.md` |
| TTS 生成失败 | Provider HTTP 失败、空音频、格式无效、配置不支持 | 映射为稳定 TTS failure；不写入 ready artifact | 单句播放显示失败或可重试 | TTS failure category；不记录请求体 / 响应体 | Yes | `SentenceTTSGenerationServiceTests.swift`、`TTSAdapterRequestTests.swift`、`TTSAudioValidationTests.swift` | `docs/spec/011-tts-provider-configuration-and-playback.md` |
| Artifact cache miss / corrupt | 本地文件缺失、格式不符、metadata 与文件不一致 | 重新生成或标记 artifact unavailable；损坏文件不当作命中 | 单句播放重试生成或显示失败 | media artifact state；cleanup result | Yes | `LocalMediaArtifactStoreTests.swift`、`MediaArtifactPlaybackSourceResolverTests.swift`、`TTSAudioFileValidatorTests.swift` | `docs/spec/007-data-storage-migration-export-and-attachments.md` |
| 播放取消和重试 | 用户取消、播放器失败、playback source 不可用 | coordinator 取消当前任务；后续点击可重新开始 | 单句状态回到取消 / 失败 / 可重试 | playback failure category | Yes | `SentenceAudioPlaybackCoordinatorTests.swift`、`TTSAudioPlaybackServiceTests.swift`、`LearningContentStoreSentenceAudioCoordinatorTests.swift` | `docs/spec/011-tts-provider-configuration-and-playback.md` |
| 普通媒体清理 | 原图误判为孤立、容量过小、筛选值截断 | 仅允许 TTS 缓存与缩略图参与，回收缩略图时清空对应引用，拒绝异常编号 | 展示可回退至原图 | 清理计数 | Yes | `PhotoImportPipelineTests.swift`、`MediaCleanupBoundaryTests.swift` | [专项复核](../review/rounds/2027-01-02-media-cleanup-boundaries/README.md) |
| 媒体派生资产 staging / atomic move / cleanup | staging 写入失败、move 失败、cleanup 部分失败 | 不提交 ready metadata；cleanup result 记录失败文件数 | 用户不看到伪成功 artifact | cleanup result；file state | Yes | `LocalMediaArtifactFileStoreTests.swift`、`LocalMediaArtifactStoreTests.swift`、`MediaArtifactRepositoryTests.swift` | `docs/spec/007-data-storage-migration-export-and-attachments.md` |
| 阅读库与文档 | 读取失败、文档已不可用、旧操作晚到 | 保留已加载列表。仅当前文档可显示打开失败。手动重试读取，不重放变更 | 原页可重试。切换空间清理旧提示 | 不记录原始异常、正文或查询词 | Partial | `ReadingRecoveryTests`、`ReadingLibraryStoreTests` | [阅读规范](../spec/012-reading-learning-domain.md) |
| 阅读位置与学习 | 版本失配、进度写入失败、解释与朗读重叠 | 版本失配按百分比恢复。失败时不发布新进度。解释和音频各自完成 | 重新打开使用已保存位置。过期响应不取代当前选择 | 位置仅本机保留 | Partial | `ReadingViewportTests`、`ReadingExplanationModeSwitchTests` | [阅读验收](../testing/local-workflow-regression.md) |
| 练习 session 创建 / 恢复 | current material 变化、sentence soft reference 丢失或重复进入同一句 | repository 按 language space / material / sentence / exercise type 创建或恢复，并依赖 session snapshot 回读历史内容 | 用户仍能看到练习时的句子快照；悬空 current sentence 不作为 active 入口 | 不记录完整句子或 Entry 正文 | Yes | `GRDBPracticeRepositoryTests.swift`、`PracticeRouteSeedTests.swift` | `docs/plans/done/2026-05-25-feature-practice-shadowing-recording-completion.md` |
| 麦克风权限拒绝或不可用 | 用户拒绝、受限、设备不可用或 sandbox entitlement 缺失 | 录音 service 返回稳定 failure，不创建 ready recording，不标记完成 | 单句页显示可恢复失败；其他学习功能可继续使用 | permission status / failure category，不记录音频 | Partial | `PracticeRecordingServiceTests.swift`、`PracticeRecordingConfigurationTests.swift`；真实设备需人工验收 | `docs/spec/008-permissions-local-privacy-and-diagnostics.md` |
| 练习录音提交失败 | recording stop 失败、文件缺失、文件过大、字节数不符、metadata ready 标记失败 | 清理 staging 或保持 pending 待 recovery；不把失败 attempt 暴露为 ready；完成操作只接受 ready recording | 用户可重新录音，不显示完成成功 | duration / byte size bucket 和 failure category；无绝对路径 | Partial | `RecordingCommitTests.swift`、`LocalMediaArtifactStoreTests.swift`、`AppEnvironmentPracticeBootstrapTests.swift` | `docs/spec/media-artifacts/impl.md` |
| 完成态录音缺失或被清理误选 | completed recording 文件缺失、大小异常或普通 cleanup 候选误包含 | session 保持 completed；playback source 标为 unavailable；completed recording 不进入普通 TTS / capacity cleanup | 用户看到完成记录存在但录音不可播放或需重新录制 | artifact state / failure category；不记录路径 | Partial | `MediaArtifactRepositoryTests.swift`、`GRDBPracticeRepositoryTests.swift`、`PracticeSessionViewModelTests.swift`；真实设备回放需人工验收 | `docs/spec/007-data-storage-migration-export-and-attachments.md` |
| 学习画像总览 / Memory 治理（LM02-S1） | DB 不可用、空 Memory、删除/重置 | snapshot loader 返回 nil → 页面 `unavailable` 态；空 Memory 返回空列表 + 「继续记录以解锁画像」空态；单条删=软删可撤销，系统级重置=物理 DELETE 且不触 `memory_items`；写入经串行 `DatabaseQueue` | 用户看到画像不可用 / 空态 / 重置确认流；不展示水平降级 | 纯本地零外发；不记录事实正文 | Yes | `GRDBLearnerMemoryRepositoryTests`、`LearnerProfileSnapshotTests`、`LearnerProfileStoreTests`、`AppDatabaseLearnerMemoryMigrationTests` | `docs/decisions/006-system-level-three-layer-learner-model.md`；`docs/spec/007-...md` |
| 多轮 / 流式聊天传输 | 流中途网络失败、取消、超时、4xx 配额、非 2xx、响应超体积上限、不支持的 Provider kind | `AIChatStreamingService` 将错误映射到既有分类后令 `AsyncThrowingStream` 安全终止；已 yield 的 delta 已交付（流式本义，非泄漏）；超 `maximumResponseBytes` 以 `responseTooLarge` 终止 | 语伴会话处理流式回复与中断，见 §4.15 | 不记录消息正文 / persona / 密钥；对话级 log 写入归 LM03 | Yes | `AIChatStreamingServiceTests.swift`、`ServerSentEventParserTests.swift`；真实 URLSession 流式行为经 CI Build & Test | `docs/architecture/notes/2026-06-25-chat-streaming-provider-seam-notes.md`；`docs/spec/005-ai-provider-prompt-and-privacy.md` |
| 同步 | 远端适配器未接入 | App 保持 disabled | 不承诺跨端同步 | 无真实同步日志 | Partial | `SyncBoundaryTests.swift`、`SyncEngineTests.swift` | `docs/technical-framework-roadmap.md` |
| 未来权限 | 相机、语音识别、OCR 未接入 | 保持未实现说明 | 不误报已授权 | 无真实权限日志 | No | 真机验证待接入 | `docs/spec/008-permissions-local-privacy-and-diagnostics.md` |
| 本地导出与导入 | 包损坏、模式或语言不符、预览数量变化 | 写前验证文件，写事务内复核目标与增量 | 数量变化回滚后重选，不承诺完整恢复 | 不记录包正文 | Partial | `LocalExportServiceTests.swift` | `docs/spec/007-data-storage-migration-export-and-attachments.md` |
| 未来 StoreKit | 买断制购买 / 恢复购买未实现 | 保持未实现，发布前另建 StoreKit plan | 不显示已购买或可恢复购买 | 无 StoreKit 日志 | No | 当前无 StoreKit 测试 | `docs/release/README.md` |

## 8. 验证入口

本机按变更范围运行文档检查。工程验证按[CI 协作手册](../development/002-ci-and-branch-workflow.md)交给 PR。

```bash
scripts/check-docs.sh
rg "TO[D]O|TB[D]|待补[充]|稍后完[善]|以后再[写]|待[定]" docs --glob '!plans/examples/*' --glob '!spec/examples/*'
git diff --check
```

针对单包选择测试，优先追加 `--filter` 指定受影响的测试套件。

```bash
swift test --package-path Packages/LangoTraceCore
swift test --package-path Packages/LangoTraceData
swift test --package-path Packages/LangoTraceAI
swift test --package-path Packages/LangoTraceSpeech
swift test --package-path Packages/LangoTraceSync
swift test --package-path Packages/LangoTraceLearnerModel
swift test --package-path Packages/LangoTraceUI
python3 -m unittest Tests/Tooling/test_probe_openai_compatible_api.py
```
