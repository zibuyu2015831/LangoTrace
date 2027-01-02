# 007：数据存储、迁移、导出与附件规范

状态：Accepted

适用阶段：MVP 本地记录闭环、SQLite / GRDB 引入、附件存储、导入导出和长期记忆实现。

## 1. 适用范围

本文档规定语迹 LangoTrace 的本地主数据、派生数据、附件、迁移、导出、删除和恢复边界。它不要求当前阶段立即实现数据库，但后续任何会写入真实用户数据的任务都必须先读取本文档。

## 2. 当前结论

语迹是本地优先的个人语言记忆系统。真实记录、AI 生成材料、练习结果和记忆沉淀都必须先有清晰的本地数据边界，再接入 AI、Speech、OCR、同步或 StoreKit。

当前代码已有 SQLite / GRDB 语言空间基础设施，用于持久化 `language_spaces`、本地 `app_state.current_language_space_id`、启动恢复和语言空间管理。Entry、LearningMaterial、句子分析、修改说明、memory candidate、practice candidate 和 learning material operation 摘要已经通过 `GRDBLearningContentRepository` 进入真实本地持久化路径；`InMemoryLearningContentRepository` 只作为测试替身和开发期 seed preview，不再是 App Shell 的真实 learning content 主路径。Reading domain 已落地 `reading_documents`、collection / tag membership、search index、import batch / item、lifecycle event、position、source anchor 和 AI operation summary 扩展表，当前纵向切片通过 `GRDBReadingLibraryRepository` 支持当前语言空间资料列表、搜索、粘贴导入、`.txt` / `.md` 文件导入、collection / tag 赋值、打开、软删除 / 恢复和 reading AI explanation 非敏感 operation summary 写入。媒体派生资产基础设施已经落地 `media_artifacts` / `tts_audio_artifacts` / `practice_recording_artifacts` metadata、`GRDBMediaArtifactRepository`、`LocalMediaArtifactFileStore`、`LocalMediaArtifactStore` facade、Speech TTS 文件校验 seam 和练习录音本地保存 seam；当前实现地图见 `docs/spec/media-artifacts/impl.md`。v40 新增 `prompt_preset_preferences`，按 `(space_id, task)` 保存非敏感 Prompt Preset ID 和更新时间，为内置生成风格选择提供语言空间隔离；当前不进入导出或同步，Prompt 正文、用户内容和凭证均不写入该表。后续附件、FTS、导出和同步仍应沿用 SQLite / GRDB 主存储路线；SwiftData 只能作为备选或局部原型方案。

持久化 `AppDatabase` 当前使用 GRDB `DatabasePool`，在 WAL 下为生产读取提供 bounded reader pool，所有 repository 通过 `any DatabaseWriter` seam 访问。`AppDatabase.inMemory()` 有意继续使用 `DatabaseQueue`，因为 SQLite 私有 `:memory:` 数据库不能在多个连接之间共享状态。migration、foreign key 和 writer pragma 通过同一 `DatabaseWriter` 边界执行，避免持久库和测试 fixture 形成两套行为。

## 3. 数据分层

- 主数据：Language Space、Entry、ReadingDocument、LearningMaterial / Rendering、PracticeSession、MemoryItem、PromptPreset、ProviderConfig、SyncConfig、PurchaseState。
- 附件数据：照片、音频、OCR 原始文件、手写图像、导入文件和导出包。
- 媒体派生资产：TTS 逐句音频、全文朗读音频、跟读录音、听写录音、OCR 中间文件和导出临时产物等由主数据、练习流程或 Provider 输出派生的本地媒体文件。
- 派生数据：FTS 索引、向量索引、缓存缩略图、AI 请求摘要、练习统计快照。
- 设备级偏好：界面语言偏好、窗口和面板状态、最近打开空间、调试开关。

主数据必须可迁移、可导出、可删除。附件必须有稳定归属和引用关系。派生数据必须可重建，默认不作为同步真源。

### 3.1 对象生命周期分层

后续设计、实现或评审任何“会被用户创建、导入、维护或依赖”的对象时，必须先判断该对象属于哪一类，再决定默认生命周期。禁止把所有对象粗暴套用同一 CRUD 模型，也禁止把用户主数据退化成只有创建或只读的半闭环。

#### 3.1.1 用户主数据

用户主数据是用户主动创建、导入、长期保留并期望继续维护的对象，例如 `LanguageSpace`、`Entry`、`ReadingDocument`、未来的 `MemoryItem`、附件主数据和用户自建词典条目。

默认要求：

- `Create`：必须定义创建或导入入口，以及失败 / 取消后的稳定状态。
- `Read`：必须定义列表、打开、查询、过滤、定位或恢复查看路径。
- `Update`：必须显式评估正文编辑、元数据编辑、状态更新或替代的受控修改路径；如果当前阶段暂不实现，任务方案必须记录原因和后续入口。
- `Delete`：必须定义删除语义，至少说明是软删除、硬删除还是受限删除，并定义恢复、确认、级联影响和导出 / 同步边界。

禁止事项：

- 不得把用户主数据只实现为“可创建但不可维护”的单向漏斗。
- 不得把临时导入缓存、视图状态或一次性 operation 伪装成用户主数据。

#### 3.1.2 派生数据

派生数据来自主数据、模型推理、索引或缓存重建，例如 `LearningMaterial` 分析结果、memory / practice candidate（学习材料候选 `memory_candidates` 与语伴聊天反哺候选 `companion_memory_candidates`，二者均为升级为记忆条目前的评审暂存）、FTS / 向量索引、TTS artifact 和各类可重建摘要。

默认生命周期不是通用 CRUD，而是：

- 生成 / 写入
- 查看 / 使用
- 失效 / 标记 stale
- 重建 / 重新生成
- 清理 / 淘汰

如果派生数据会被用户长期引用、人工修正或作为完成证据保留，任务方案必须进一步说明哪些字段接近主数据语义，哪些字段仍保持派生数据语义。

#### 3.1.3 配置对象

配置对象表达系统或空间级能力配置，例如 `AI Provider`、`TTS Provider`、同步配置、界面偏好和设备级设置。

默认生命周期是：

- 读取当前值
- 保存 / 创建配置
- 更新配置
- 删除、重置或停用配置
- 验证配置是否可用

配置对象不要求照搬内容型 CRUD 列表语义，但必须有清晰的保存、覆盖、清空和验证边界。

#### 3.1.4 运行期记录

运行期记录包括 operation summary、probe result、诊断日志、临时 preflight 失败记录和其他以审计或调试为主的对象。

默认生命周期是：

- 受控写入
- 脱敏保留
- 查询或摘要展示
- 清理、过期或轮转
- 导出排除或受控披露

运行期记录默认不是用户主数据，不应被设计成普通业务 CRUD 页面。

当前已落地的语言空间主数据采用：

- `language_spaces`：稳定 `id` 主键、母语、目标语言、水平、展示名、规范化展示名、创建/更新/最近打开/软删除时间。
- `app_state`：本设备当前空间状态，例如 `current_language_space_id`。该状态用于启动恢复和本机最近上下文，不等同于未来默认跨设备同步对象。
- 数据库位置：App 私有容器的 `Application Support/LangoTrace/LangoTrace.sqlite`。
- 语言空间正式名称、空间标识符与生成偏好 ID 不允许 U+0000。创建、修改和查重不得用截断后的名称。列出记录和候选、搜索与索引维护不能用异常空间 ID 命中前缀空间。
- 生成偏好保存和清除在同一写事务确认空间仍活跃。软删除保留原偏好供恢复，物理删除按外键级联。读取时须在解码前检查库中预设 ID 的完整性，异常值不能按前缀执行。预设目录仍由 AI 层校验。
- 删除语义：首版为 soft delete，active 查询、当前空间候选和同名提示排除 deleted 空间；真实 Entry、附件、导出和隐私删除仍需后续任务定义级联行为。
- 学习内容：`entries` 采用 soft delete，并允许在详情页更新 Entry body；该更新只修改 `entries.body` / `updated_at`，不得自动修改或删除派生 `learning_materials`。`learning_materials` 支持 current material 唯一约束、生成时的 `source_entry_body_hash`、学习文本编辑后的 analysis stale 状态、重新分析替换 analysis 和候选内容；memory / practice candidates 的 active 查询必须受 Entry 与 current material 删除状态约束。
- Operation 摘要：`learning_material_operations` 采用单行 operation 摘要语义，同一 `operation_id` 只保留一行状态，记录 started / succeeded / failed / cancelled、Prompt id / version、Provider / model 非敏感元数据、长度分桶和失败分类，不记录原文、学习文本、Prompt 全文、请求体、响应体、API Key 或 Authorization header。
- Reading 主数据：`reading_documents` 必须按 `space_id` 隔离，记录 stable id、title、source kind / format、adapter id/version、body storage kind、inline body 或未来 managed file artifact id、body hash、content revision、structure version、target language code、import status、library status、soft delete / restore 时间和 last opened 时间。`reading_document_search_index` 是可重建索引；collection / tag、import batch / item、lifecycle event、position、source anchor 和 AI explanation operation summary 必须继续保持 space scope，不保存外部绝对路径、完整 AI 请求体、完整响应体或 API Key。 `reading_explanation_cache` 的插入、读取和清理还必须通过文档与有效 language space 的归属检查，失效空间只能保留不可见的可重建行。`reading_explanation_cache.result_json` 以明文 JSON 存储解析后的解释结果，属于本机可重建派生缓存：不进入导出、不同步、可随时从 AI Provider 重新生成而不丢失用户主数据；清理缓存不影响用户可见的学习状态。
- 本地 preflight 阻断也可以写入 failed operation 摘要，典型分类包括 `contentEmpty`、`contentTooLong` 和 `operationInProgress`；这些摘要不得暗示已经发送 Provider 请求。
- 媒体派生资产：`media_artifacts` 记录 language space、owner、artifact type、derivation kind / key hash、相对文件路径、MIME、byte size、duration、content hash、created / last accessed、invalidated / delete_after、`file_state` 和 backup / sync / export policy；`file_state = pending` 的 metadata 不得被 lookup 当作 ready cache hit，文件 move 与校验完成后才能转为 `ready`。`derivation_kind` CHECK 必须允许已落地的 `ttsAudio` 和 `practiceRecording`；旧库 schema 漂移不得要求用户清空容器，而应通过迁移修复。`tts_audio_artifacts` 记录 TTS 专属 sentence source、entry / learning material / temporary operation source、文本 hash、target language、provider profile、endpoint、voice profile、adapter、model、voice hash、format、speed / pitch / volume、instructions hash、provider parameters hash 和 configuration fingerprint。`practice_recording_artifacts` 记录练习录音 typed metadata，包括 session、recording、attempt、target text hash、target language、recording format、sample rate、channel count、duration 和 content hash。`GRDBMediaArtifactRepository` 只管 metadata；`LocalMediaArtifactFileStore` 只管 App 管理的 `MediaArtifacts` 文件目录、staging、原子 move、hash、删除和 staging 清理；`LocalMediaArtifactStore` facade 统一编排 metadata、文件和 Core 校验 / 录音提交 seam，metadata / 文件不一致时必须精确失效当前 artifact，不得按 owner 扩大失效同源其他缓存。

## 4. 强制规则

- 每条 Entry、Rendering、PracticeSession 和 MemoryItem 必须归属一个 Language Space。
- 练习会话的文本快照、听写和回译的作答与参考原文、实际保存的听写差异不能含 U+0000。异常作答不得生成记录、占用编号或更新进度。练习仓储及进度查询不能用含 U+0000 的会话、空间、材料或录音 ID 匹配前缀对象。回译仍不保存对错判断与收听计数。
- 缺少语言空间上下文时，任何真实写入路由都不得创建主数据。
- 新增主数据对象、导入入口、资料库页面或对象详情页时，任务方案必须显式判断该对象属于用户主数据、派生数据、配置对象还是运行期记录，并写明对应生命周期；若对象属于用户主数据，默认必须设计完整 CRUD，除非在方案中明确记录当前阶段暂缓的项、原因和后续入口。
- Language Space、Entry、Repository、迁移、导出、删除、恢复和启动恢复属于数据基础设施。一旦进入真实持久化实现，不得只实现单对象或单语言空间的临时版本作为可交付基础设施；可以在 UI 上暂时只开放创建第一个空间，但底层 schema、repository 协议、迁移测试和删除/导出边界必须按多语言空间、可扩展主数据模型建设。
- 早期开发阶段允许推翻临时代码，但不允许把临时 UserDefaults、内存列表或展示 ID 包装成长期数据基础设施。若为了验证交互临时使用轻量存储，必须在任务方案中标记为 prototype，并不得关闭对应真实基础设施任务。
- SQLite / GRDB schema 引入前，必须有任务方案说明表、主键、外键、迁移编号、回滚策略和测试方式。
- 迁移必须可重复验证；不得依赖用户手动清空容器作为正常升级路径。
- 附件不得散落在临时目录中成为事实主存储；必须通过附件 manifest 或数据库引用关联到主数据。
- 媒体派生资产不得散落在临时目录、SwiftUI 私有状态或不可索引文件名规则中成为事实主存储；必须通过 GRDB / SQLite metadata 或等价 repository 引用文件，并定义 owner、artifact type、derivation key、相对路径、byte size、duration、created / last accessed、失效、清理、backup policy、sync policy 和 export policy。
- 可重建但隐私敏感的媒体派生资产，例如 TTS 音频，默认不是用户主数据，也不是普通系统缓存；第一阶段应使用 App 管理目录，默认 local only、excluded from system backup、excluded by default from export，后续同步、备份或导出必须单独设计 manifest、加密、删除传播和恢复策略。
- 跟读录音的序号须避开同会话中仍占号的所有尝试。预约校验会话、空间、目标句和录音标识。文件移动不得覆盖现存文件。媒体与录音两处 ready 状态须按同一预约在同一数据库事务内提交，更新失败或归属已变化时回滚。文件操作另行补偿。仅一侧 ready、已失效或归属不符的录音不得用于回放或新完成操作。
- 跟读中断恢复仅在重新进入对应有效会话时检查本进程首次装配练习前的未完成预约。必须能核对原录音、归属、目标句、正式或约定暂存路径、大小和实际内容哈希。不得覆盖已有文件、自动完成练习或把无预约的文件当成用户录音。普通暂存清理须保护有未失效 pending 录音引用的暂存文件。
- 普通媒体清理仅选择可重建的 TTS 缓存和照片缩略图。原图不得按缺失音频扩展、失效、过期或容量不足清除，原图元数据也不得由通用接口删除。回收缩略图时解除对应附件的缩略图引用，保留原图。限定空间、归属或类型的请求不得清空无归属的暂存文件。含 U+0000 的媒体编号与作用域参数必须在执行前拒绝。
- 被练习完成态引用的用户录音不是可重建缓存，必须按练习证据处理。普通 LRU、TTS cache cleanup 或派生缓存清理不得静默删除 `practice_sessions.completed_recording_id` 引用的 recording artifact；文件缺失或 hash mismatch 时应保留 completed session，并把 playback source 标为 unavailable / missing。
- 媒体资产扩展必须采用通用主表加 typed metadata extension table 的形态。TTS typed metadata 属于 `tts_audio_artifacts`；练习录音不得复用 TTS key、TTS extension table 或 TTS 专属 commit method 承载用户录音。
- 删除主数据时必须定义附件、派生索引、AI 请求元数据和同步 tombstone 的处理方式。
- 导出必须区分用户可读包和可恢复备份包；两者不能混为一个含义。
- API Key、对象存储密钥和外部 Provider token 不得进入普通数据库导出包。
- FTS 和向量索引是可重建派生数据，默认不同步，导出时默认不作为必需数据。
- 同步引擎不能把本地数据库文件整体当作唯一同步对象；后续应以对象、版本和冲突解决为边界。
- `current_language_space_id` 属于本地 app state。后续同步任务不得默认把它作为语言空间主数据同步；如需跨设备最近空间，应单独设计 device state 或用户偏好边界。

## 5. 默认推荐

- 主键使用稳定 ID，不使用展示名、语言名或文件名作为业务主键。
- 数据库 schema 与 Swift model 之间保留 repository 层，不让 SwiftUI View 直接访问数据库。
- 附件按空间和对象归属组织，文件名使用稳定 ID 加扩展名，原始用户文件名作为元数据保存。
- 媒体派生资产按语言空间、owner 和 artifact type 归属组织，文件名使用 artifact id、content hash 或 derivation key hash；文件名和目录名不得包含原文、Entry 标题、用户输入短语、Provider secret 或完整 Keychain account。
- 导出包优先使用开放、可检查格式，例如 JSON manifest 加附件目录；是否压缩和加密由导出类型决定。
- 导入恢复必须先做 schema 和版本检查，再进入用户确认，不直接覆盖当前数据库。
- 真实 AI 输出保存为新对象或新版本，不覆盖用户原始 Entry。
- 练习结果和记忆提取应保留来源引用，用户可以回到原始 Entry 和 Rendering。
- 学习材料生成成功时，LearningMaterial、analysis、candidate 和 succeeded operation 摘要必须在同一数据库写事务内落库；started、failed 和 cancelled operation 记录不得长时间持有写事务等待网络请求。
- 生成或重新分析完成时，App 将发起请求使用的原文或学习文本传回材料仓储。写事务核对空间仍活跃、记录归属、操作种类与状态、当前材料及请求正文。正文按发起时的规则去除首尾空白后逐字节比较。已取消、重复、目标已变或文本不匹配的响应不得替换材料、句子或候选，亦不得将旧结果标为新鲜。已提交成功的结果不因迟到的取消而回退。请求快照不额外落库。
- 学习材料生成落库时必须基于同一事务中读取的 active Entry body 写入 `source_entry_body_hash`，用于后续判断 material 是否基于旧原文；该字段不得由 AI 响应提供。
- 用户编辑 Entry body 只更新原始 Entry，不自动发送 Provider 请求，不自动把 `analysis_status` 标为 stale。UI / Store 通过当前 Entry body hash 与 current material 的 `source_entry_body_hash` 比较展示“基于旧记录”，并由用户显式触发重新生成。
- 用户编辑 learning text 只能更新派生 LearningMaterial，不得修改原始 Entry 正文；重新分析只能替换当前 material 的 analysis 和候选内容，不得重新生成 learning text。
- 修改说明属于最初生成的材料版本。重新分析不删除、不重写修改说明，保留其 ID、顺序与时间。仓储写入前检查文本、内部 ID 和引用的完整性。记忆与练习候选关联的句子必须出自当前分析，不能仅依据拼接后的外键存在就认定归属。
- 普通导出未来可以包含 Entry、LearningMaterial、句子分析、修改说明和候选项；可恢复备份可以包含稳定 ID、soft delete、current version 和非敏感 Prompt / Provider 元数据；两者都不得包含 API Key、完整请求头、完整请求体、完整响应体、完整 system / user prompt 或诊断日志中的敏感字段。

## 6. 验证要求

实现真实存储后至少覆盖：

- Repository 单元测试：创建、读取、更新、删除和按语言空间查询。
- 迁移测试：从上一 schema 版本迁移到当前版本。
- 附件测试：写入、引用、删除和导出包含关系。
- 媒体派生资产测试：metadata / 文件原子提交、孤立文件清理、metadata 文件丢失恢复、失效规则、LRU 或容量清理、备份 / 同步 / 导出 policy 默认值、日志不含原文和密钥。
- 导出测试：确认导出包不含 API Key、完整请求头或未授权同步密钥。
- 启动恢复测试：冷启动后恢复最近语言空间和本地记录列表。
- 语言空间基础设施测试：同目标语言多空间、同名提示、missing/deleted current fallback、软删除、最近使用 fallback、Application Support 数据库位置、UTC epoch seconds 和可注入 clock。
- 学习内容基础设施测试：Entry 创建 / 查询、LearningMaterial 保存、学习文本编辑 stale、重新分析替换 analysis、current material 唯一约束、operation 单行摘要更新、删除 Entry 后 active 查询不再返回候选、v3 SQL helper 到当前 schema 迁移、空库迁移、重复 migrator、枚举 CHECK 和 foreign key enforcement。
- 统一收口：涉及数据库、附件或媒体派生资产写入的任务必须运行 `scripts/verify.sh`，除非环境缺少明确工具并记录剩余风险。

## 7. AI 开发提示

实现任何真实数据写入前先回答：

- 写入的是主数据、附件、媒体派生资产、派生数据还是设备级偏好？
- 所属 Language Space 如何确定？
- 数据是否需要迁移、导出、删除和同步？
- 是否包含照片、音频、日记、AI 输出、API Key 或外部服务凭据？
- 如果用户取消、失败或重复触发，数据是否会重复、丢失或悬挂？

## 8. 变更记录

- 2027-01-02 更新附件目录包处理。Data 层暂存要求明确预期空间，依清单复制照片原图和练习录音，核对实际字节数和 SHA-256。源目录、清单和包内附件路径不得使用符号链接。暂存目录排除系统备份。导出与暂存仅在写入完成后排他发布，失败只清理自建的私有工作目录。此规则取代下方直接清理目标目录的旧实现。暂存不恢复数据库关系。

- 2027-01-02：补充阅读解释缓存的有效空间边界。缓存仓储在写入时核对文档和有效 language space，在按锚点、句子和句子标记读取时过滤失效空间，删除和过期清理也不会触碰失效空间的缓存行。
- 2027-01-02：补充练习投影的有效空间边界。练习会话、录音序号、可用录音、听写和回译作答查询都会核对所属 language space 仍然有效。空间删除后隐藏练习投影并保留历史行，条目删除后继续保留会话快照语义。
- 2027-01-02：补充 pending 练习录音暂存清理的有效空间边界。全局暂存清理只保留仍属于有效 language space、所属练习会话未软删除且录音未失效的 pending 录音，已删除空间或已删除会话的预约不再阻止孤立 staging 文件回收。
- 2027-01-02：将 pending 练习录音暂存保护对齐中断恢复资格。已删除记录、非 current 学习材料和其他无法通过恢复器归属校验的预约不再阻止 staging 文件回收。


- 2027-01-02：补充媒体派生资产的有效空间边界。TTS artifact 的 reservation、lookup、清理和失效操作会核对 language space 仍然有效。已删除空间不再命中缓存、创建新 reservation、进入清理候选或被批量失效，练习录音继续沿用会话归属校验。


- 2027-01-02：附件 manifest 校验支持调用方传入可选总字节数上限。校验在读取附件前以溢出安全的 Int64 累加检查声明总量，超限或溢出立即停止。默认不设总上限，真实导入流程仍需结合磁盘空间和单文件策略。
- 2027-01-02：附件 manifest 校验支持调用方传入可选单文件字节数上限。校验在读取附件前拒绝声明大小超限的文件，默认不设单文件上限，实际字节数和哈希仍需继续校验。
- 2027-01-02：附件导出拒绝覆盖已有目标目录，并在本轮失败时清理新建的整个导出目录，避免留下半成品附件和 manifest。ZIP、加密和导入恢复仍未实现。
- 2027-01-02：阅读库摘要与筛选只展示同空间且未删除的标签和集合。解释缓存允许同一文档、锚点和模式更新，禁止冲突主键覆盖其他缓存。查词事件写入及软删除拒绝含空字符的标识和内容。
- 2027-01-02：附件目录导出复核有效记录、原图所有者、会话和录音的同空间归属。排除软删除记录、已删除会话及失效录音。源文件逐层拒绝符号链接，限长复制并核对数据库中的 SHA-256，发生变更则中止发布。
- 2027-01-02：附件导出器增加默认 1 MiB 的 manifest 编码大小上限，支持调用方调整，超限或非正配置会在目标目录完成前失败并清理本轮输出。当前仍未实现流式 manifest 编码。
- 2027-01-02：附件导出在复制前预检目标卷容量，以候选附件声明总量加 manifest 上限作为最低需求，容量不足或不可读取时提前失败。容量检查支持注入读取器用于测试，仍不替代检查后的失败清理。
- 2027-01-02：附件导出 manifest 改为分块写入 `.partial` 文件，逐块检查取消和 1 MiB 上限，成功后原子移动，避免一次性生成完整 manifest `Data`。
- 2027-01-02：为附件 manifest 校验增加默认 1 MiB 字节上限。校验在 JSON 解码前按受控块读取并支持取消，避免异常大或持续增长的 manifest 占用无界内存。附件内容大小和总包大小仍需在导入恢复方案中单独定义。
- 2027-01-02：新增附件目录包只读校验。`MediaArtifactAttachmentPackageValidator` 在恢复或导入前检查 manifest 版本、空间、重复项、路径边界、普通文件、字节数和 SHA-256，发现篡改、缺失或不匹配时停止且不写入。导出器同步拒绝不安全 artifact ID，避免由数据库值生成越界路径。
- 2027-01-02：落地附件导出基础切片。`MediaArtifactAttachmentExporter` 只从有效语言空间导出 ready 且未失效的照片原图、跟读录音和听写录音，以 artifact ID 和受控扩展名写入 `attachments/`，并生成包含 MIME、字节数和 SHA-256 的 JSON manifest。缩略图、TTS、凭证、日志和派生缓存继续排除。该切片不包含 ZIP、加密、导入或恢复覆盖，后续可恢复备份需另行定义版本、加密、删除传播和空间映射。
- 2027-01-02：补充照片附件有效空间边界。`GRDBEntryPhotoAttachmentRepository` 的插入、列表、显示路径和缩略图更新会在同一数据库连接核对 entry 与有效语言空间，拒绝跨空间、空字符和已删除空间访问。`PhotoImportPipeline` 在文件 staging 前和 metadata 写事务内双重核对 entry 归属，避免直接 SQL 写入绕过仓储边界。


- 2026-06-17：补充照片附件旧库修复和导入失败补偿事实。原因：运行态发现旧 v17 / v19 数据可能存在缺失 `entry_photo_attachments` 表或已有 `entryPhotoOriginal` media artifact metadata 但缺 attachment row 的漂移状态；新增 `v19_ensure_entry_photo_attachments` 和 `v20_backfill_entry_photo_attachments_from_media_artifacts` repair migration。`PhotoImportPipeline` 在 metadata 事务失败时必须清理已 move 到永久目录的 original / thumbnail 文件，避免继续产生无 metadata / attachment 的孤立照片文件；只有文件、没有 `media_artifacts` metadata 的历史孤立文件不得按文件名或时间猜测绑定回 entry。影响范围：AppDatabase migration、PhotoImportPipeline failure compensation、照片详情缺失态和后续故障排查。是否需要 ADR：否，属于既有 SQLite / GRDB、本地优先和照片主资产边界的实施修正。
- 2026-06-17：新增照片附件基础设施落地事实。原因：E2（feature-entry-photo-attachment-and-photo-writing）已完成 `entry_photo_attachments` 表（v17 migration）、`entryPhotoOriginal` / `entryPhotoThumbnail` artifact type 扩展、`GRDBEntryPhotoAttachmentRepository`、`PhotoImportPipeline`（EXIF GPS 剥离、缩略图、原子写入）和 `PhotoDisplayActions` 环境值。原始照片是用户主资产（`delete_after = NULL`，不进入 LRU），缩略图是可重建派生资产，两者均默认 local-only、excluded from backup、excluded from export；照片字节绝对不发送 AI Provider。实现地图已更新至 `docs/spec/media-artifacts/impl.md`。影响范围：media_artifacts schema、entry_photo_attachments schema、Data / Core / UI package、AppEnvironment 装配和后续删除 / 同步 / 导出边界。是否需要 ADR：否，沿用本地优先和用户自带 Provider；若未来引入照片同步或默认备份，再评估 ADR。
- 2026-06-03：新增对象生命周期分层规则。原因：阅读材料导入与三端阅读 UI 重构后，仓库需要明确”用户主数据默认必须具备完整生命周期”，同时避免把派生数据、配置对象和运行期记录粗暴套用同一 CRUD 模型。影响范围：ReadingDocument、后续 Memory / 附件 / PromptPreset / 设置对象设计、任务方案和 workflow 门禁。是否需要 ADR：否，属于数据和对象治理规范补强。
- 2026-05-26：新增 media-artifacts 实现地图并冻结练习录音前置 API review 结论。原因：跟读录音完成闭环需要把现有 TTS-oriented media artifact facade 提升为通用 commit / resolver / cleanup contract，并明确 completed practice recording retention。影响范围：Core、Data、Speech、Practice session schema、导出 / 备份 / 同步后续边界。是否需要 ADR：否，沿用本地优先和 SQLite / GRDB 主存储决策；若未来默认同步或备份用户录音，再评估 ADR。
- 2026-06-01：新增 Reading domain 存储事实。原因：阅读纵向切片新增 `v12_create_reading_domain_infrastructure` migration 和 `GRDBReadingLibraryRepository`，阅读资料成为按语言空间隔离的本地主数据。影响范围：ReadingDocument、资料库搜索、软删除 / 恢复、import batch、source anchor、AI operation summary、TTS source columns 和后续导出 / 同步边界。是否需要 ADR：否，沿用 SQLite / GRDB 和本地优先决策。
- 2026-05-26：同步练习录音回放故障修复后的 schema 边界。原因：旧库 `media_artifacts.derivation_kind` CHECK 只允许 `ttsAudio` 会阻止 `practiceRecording` artifact 落库，导致录音文件停留在 staging 且不可回放；数据规范需要明确旧库 schema 漂移必须通过迁移修复，不得要求用户清空容器。影响范围：AppDatabase migration、media artifact metadata、practice recording typed metadata、测试和故障排查 runbook。是否需要 ADR：否，属于既有 SQLite / GRDB 和本地优先决策的实施修正。
- 2026-05-23：更新 learning content GRDB 落地事实。原因：一键生成学习材料任务已将 Entry、LearningMaterial、analysis、candidate 和 operation 摘要接入真实 GRDB repository，并由 App Shell 装配为 iOS 主路径；数据规范需要从“纯内存 mock”更新为真实本地主数据边界。影响范围：LangoTraceData、LangoTraceAI、LangoTraceUI、AppEnvironment、导出/备份/删除/同步前置边界。是否需要 ADR：否，沿用 ADR-005 和 SQLite / GRDB 主存储决策。
- 2026-05-23：同步本地媒体派生资产基础设施落地事实。原因：`2026-05-23-feature-local-media-artifact-store-and-tts-audio-cache` 已实现 Core 契约、GRDB metadata、file store、facade、Speech 文件校验和聚焦测试，数据规范需要从“应建设”更新为“第一阶段已落地”。影响范围：Data、Speech、TTS direct playback 前置、导出 / 备份 / 同步后续边界和诊断日志。是否需要 ADR：否，沿用本地优先和用户自带 Provider；未来若默认同步或备份音频，再评估 ADR。
- 2026-05-23：补充媒体派生资产边界。原因：逐句 TTS 播放方案确认 TTS 音频不能按临时 UI 缓存落地，应作为本地优先、隐私敏感、可重建的媒体派生资产处理，并为后续全文朗读、跟读录音、听写录音、音频同步和导出预留一致基础设施。影响范围：Data、Speech、AI Provider、附件、导出、备份、同步前置设计和诊断日志。是否需要 ADR：否，沿用本地优先和用户自带 Provider；若未来引入官方托管音频或默认跨设备音频同步，再评估 ADR。
- 2026-05-20：补充基础设施完整建设原则。原因：语言空间持久化与启动恢复讨论确认，数据基础设施不能只实现单语言空间临时版本，否则会在多空间、删除、导出、同步和迁移阶段造成返工。影响范围：Language Space、Repository、SQLite / GRDB schema、启动恢复、导出、删除和测试。是否需要 ADR：否，属于既有本地优先与数据规范的实施约束。
- 2026-05-20：补充语言空间 SQLite / GRDB 已落地事实。原因：语言空间数据基础设施实现后，长期数据规范需要区分已完成的语言空间主数据与尚未持久化的 Entry / 附件 / 导出。影响范围：Language Space schema、Repository、Application Support 数据库位置、soft delete、current app state 和测试要求。是否需要 ADR：否，延续本地优先和语言空间 ADR。
- 2026-05-18：创建数据存储、迁移、导出与附件规范。原因：spec 深审确认正式数据层规范缺失，而当前内存 mock repository 不等于长期 SQLite / GRDB 边界。影响范围：Data package、Repository、附件、导入导出、同步前置设计和测试。是否需要 ADR：否，沿用本地优先和 SQLite / GRDB 候选决策。

## 变更记录补充：本地 FTS 全文搜索落地（E9，2026-06-18）

E9 落地本地 FTS5 全文搜索基础设施，作为**本地可重建派生数据**（沿用 §FTS/索引边界与核心决策 12）：

- migration `v25_create_local_search_index`：`search_index` 为 FTS5 `tokenize='trigram'` 虚表（`object_kind`/`object_id`/`space_id`/`reading_block_index` 为 UNINDEXED 元数据列，`title`/`body` 为索引列），trigram 对 CJK 与拉丁文本统一支持子串匹配；附 `search_index_meta` 单行版本表记录 `index_schema_version`。
- 维护策略（决策 12.1）：查询与准备先核对空间和索引版本，缺失或软删的空间拒绝访问。有效索引直接读取，来源变化在写事务复查后按对象刷新。版本失配、显式修复和大批变更按空间重建。当前流程见下文 v38。
- 查询：`GRDBLocalSearchRepository.search(query:spaceID:perGroupLimit:)` 分组（记录/阅读/记忆）、按 `space_id` 隔离、trigram MATCH（查询 ≥3 字符）/ `LIKE` 降级（<3 字符）、FTS rank 排序、每组截断；高亮区间用 Core `SearchHighlighting`（UTF-safe grapheme 偏移）。
- 边界：FTS 索引**不同步、导出非必需、可全量重建**；搜索全链路只依赖 GRDB，不接触任何 Provider/网络（约束 1/2）。记忆分组在 E7（`memory_items`）落地前以零态降级，E7 落地后由 rebuild 路径索引 active `memory_items`。
- tokenizer 可用性：部署目标 iOS 18 / macOS 15 的系统 SQLite 含 FTS5 + trigram；availability 已由 `LocalSearchTests` 在 CI macOS runner 上确认（创建 trigram 虚表 + MATCH 查询成功）。

## 变更记录补充：记忆沉淀进入本地搜索（E9，2026-12-30）

E7 的 `memory_items` 已成为当前语言空间的用户主数据，搜索重建不再把 memory group 当作零态：

- `GRDBLocalSearchRepository.rebuildSearchIndex` 逐 cursor 读取 active `memory_items`，以 text 作为标题，note 和示例文本作为可搜索正文，soft-deleted rows 不进入索引。
- entries、memory items 和 reading documents 的重建路径都在单一 write transaction 内工作，entries 与 blocks 不再通过 `Row.fetchAll` 同时 materialize 整个空间。
- Mac 选中 memory hit 后进入 Memory workspace，iPad 选中后返回 workspace，避免搜索结果显示后点击无反馈。

## 变更记录补充：记忆沉淀主数据落地（E7，2026-06-18）

E7 落地 `memory_items` 作为用户主数据（§3.1.1），归属语言空间（ADR-004），从分析候选显式沉淀：

- migration `v26_create_memory_item_infrastructure`：`memory_items`（space_id NOT NULL、entry_id ON DELETE SET NULL 使沉淀项在来源记录删除后仍存活、source_kind='candidate'、kind CHECK('wordPhrase','sentence')、difficulty、created_at、soft_deleted_at）+ E8 复习生命周期列（review_state CHECK('new','scheduled','mastered')、review_rung、review_due_at、last_reviewed_at、review_count、mastered_at），候选去重 partial unique index `(space_id, source_candidate_id)`。
- 记忆库分页接口按有效空间和全部或已掌握筛选读取。按创建时间和 ID 倒序，续页携带原始数据库时间和 ID，每页不超过 50 张。首次读取在同一事务内额外查询当前空间的指定搜索命中，后续页排除该项。查询条件改变需重读首批。分页不会固定长期数据库快照，晚于锚点的新卡下次刷新显示。
- 记录候选列表和单条加入记忆共用 `ActiveMemoryCandidateQuery`，要求当前有效空间、记录和未删除的当前材料相互匹配。写入事务重新检查来源。已软删除卡片仍占用来源键，不再提供该候选，不自动恢复。有效来源重复点击返回已有卡片。
- 学习列表与独立练习进度只读有效空间。记忆卡片列表、分页、到期队列、统计和复习提交也先在同一数据库连接核对空间，异常空间标识不能按前缀命中。复习写回比较完整卡片快照，语伴无记录来源仍允许显式沉淀。异步快照先在同一事务核对空间，异常标识、缺失和软删除均返回空内容及静态设置。同步记录列表保留异常标识报错。练习和记忆候选须与当前材料、记录、空间匹配。若有句子引用，句子须属于同一材料。加入标记和候选沉淀复用记忆候选条件，已保存的独立快照保留。
- 每次写入分析结果都给记忆候选分配新的批次标识。模型输出的位置序号仅在批内有效。同一材料重新分析后，旧操作不能写入新候选，新候选也不会继承原卡的已加入标记。原卡保持独立，即使相同文本再次出现也不会自动合并。
- 语伴批量沉淀只接收点击时展示的候选 ID。按有效语言空间在一次事务内读取来源并创建记忆快照。已有来源的记忆和复习进度保持不变。批量操作跳过已软删除的记忆。任一来源缺失、空间不符或插入失败均不可提交部分结果。消息来源被删后，合法的独立候选仍可加入。
- 主数据 vs 派生：沉淀项是**快照**（text/note/example 从候选拷贝），与 `memory_candidates`（派生、reanalysis 时 CASCADE 删除）解耦——候选重生成不影响已沉淀记忆。候选 5 kind→沉淀 2 kind 映射：word/phrase→wordPhrase、sentencePattern/grammarPoint/errorPattern→sentence。
- `MemoryItemRepository`（Core 协议）+ `GRDBMemoryItemRepository`：幂等 `depositCandidate`（同候选二次沉淀返回既有项）、`listMemoryItems`、`depositedCandidateIDs`/`depositedEntryIDs`、`softDelete`。
- UI：iPhone、iPad、macOS 记忆页展示已沉淀列表，共享生活记录候选行的「加入记忆」操作和「已加入」状态。只在有候选时读取当前空间的标记，保存失败在对应行内重试；`EntryTimelineFilter.settled` 由 `depositedEntryIDs` 真实判定（Phone/Pad 时间线与侧栏计数已接线）。
- 2027-01-01 更新。当前空间的 `MemoryWorkspace` 在本地导入和写入成功后刷新已沉淀筛选、列表、候选 ID 和统计，结束复习只刷新列表与统计。读取失败保留同空间上次成功结果并提供重试，首次读取失败不显示空列表结论，取消或晚到结果不回填。写入未提交时保留候选，单独展示保存失败。
- 同步/导出：沉淀记忆是主数据，同步（E11）/导出（E10）留对应方案；本切片不含同步/导出。E8 复习队列复用本表 review 列、不新增 migration。E9 已消费本表进入本地搜索重建，索引维护由 v36 的空间修订号与 v38 的对象映射共同负责。

## 变更记录补充：本地搜索索引新鲜度收敛（E9，2026-12-30）

本地搜索仍是可重建派生数据，但不再在每次打开搜索面板时无条件执行全量写事务：

- migration `v36_add_search_index_freshness` 新增 `search_index_space_state`，按 `space_id` 保存 `source_revision`、`indexed_source_revision`、`index_schema_version` 和 `updated_at`。SQLite triggers 覆盖 entries、learning_materials、memory_items、reading_documents 和 reading_structure_blocks 的可搜索内容变更，避免通过扫描长文本或长度指纹判断来源是否变化。
- `ensureSearchIndex(spaceID:)` 在 source revision 与已索引 revision、索引 schema 均一致时跳过 rebuild。v36 首次建立、来源变更或状态缺失时，在同一写事务内清理并 cursor 重建 FTS，成功后同步状态。查询发现版本不一致时在写事务中复查并按需重建，失败不展示旧命中。显式 `rebuildSearchIndex(spaceID:)` 对有效空间始终执行，作为 repair/backfill seam。
- rebuild 在 `removeAll` 后使用 insert-only writer，避免对同一空间的每一行重复执行 FTS DELETE。FTS 仍不同步、非导出必需，主数据表和 source revision 状态是事实源。
- SearchPaletteStore 只在 ensure 成功后标记 ready。准备失败保留可见错误和 Retry 操作，重复 prepare 在进行中时不会启动第二个写任务。

## 变更记录补充：记忆复习队列落地（E8，2026-06-18）

E8 在 E7 `memory_items`（v26）的 review 列上落地本地固定间隔复习，**不新增 migration**：

- Core 纯 `MemoryReviewScheduler`（注入 clock，间隔阶梯 [1,3,7,14,30] 天，状态机 `new→scheduled→(阶梯顶端)mastered`，`还要再看` 重置至第一级、`markMastered`/`resumeReview`）+ `MemoryReviewOutcome`（记得/还要再看）+ `MemoryStatistics`。
- `MemoryItemRepository` 扩展：`dueItems`（state IN new/scheduled 且 due<=now，new 视为立即可复习）、`recordReviewOutcome`（单事务读→scheduler→写回并自增 review_count）、`markMastered`/`resumeReview`、`memoryStatistics`（本周沉淀按 `created_at` 落在当地周一零点到统计时刻的闭区间，周界由 Swift Calendar 计算；待复习；已掌握）。
- 复习读取仅限有效空间。未指定到期时间的卡片在前，其余按到期时间递增，再按创建时间递增。沿用 v34 索引合并新卡和排期卡各自的无日期、已到期区间。先限制批量再读取正文。统计沿用相同范围，已删除空间返回空队列与零统计。
- 复习写入只接受所见卡片。反馈和标记掌握要求当前到期，恢复复习要求已掌握。单条条件更新核对空间有效、卡片身份、内容、调度时间与次数。已删除、过期或被其他窗口更新时抛出 `MemoryReviewError.changed`，不重放旧操作。可重试的普通保存失败保留原卡片。
- 三端已掌握卡片可主动恢复复习。按原调度器在操作后 24 小时到期，保留累计次数、上次复习时间。已提交的卡片在全部视图原位更新，在已掌握视图移除并保留续页。冲突重新读取，普通错误提供重试。
- UI：iPhone、iPad、macOS 记忆面顶部统计条（本周沉淀/待复习/已掌握）+「开始复习」入口；共享 `MemoryReviewSessionView` 小批量（默认 10）复习会话：目标文本先行→看释义→记得/还要再看→标记已掌握，中途退出安全（已提交反馈已落库，未复习项留队列）。结束仅指当前批次。只多读取一项判断是否提供「再复习一批」。用户点击后重新查询当前到期队列，次批从头计数，不自动追加。统计、列表、候选和筛选 ID 的读取按状态实例和刷新次数区分，切换空间或同空间重建后重新读取。
- 边界：全程本地、不发外部请求、不建向量/检索（守核心决策 12 + embedding 红线），低压力文案不暴露算法概念。复习数据是主数据；同步/导出留 E10/E11。

## 变更记录补充：本地导出/导入引擎落地（E10 Slice 1，2026-06-18）

E10 Slice 1 落地本地明文导出/导入引擎（无新 migration，导出只读、导入仅跳过已有 ID）：

- Core `ImportExport`：`PortableEntrySnapshot`/`PortableMemorySnapshot`/`PortableReadingDocumentSnapshot`/`ExportManifest`/`PortableExportPackage` + 确定性 SHA-256 payload checksum（按 id 排序，与行序无关）+ `formatVersion` 兼容门。
- Data `GRDBLocalExportService`：`exportPackage(spaceID:)`/`exportPackageData` 导出 entries、deposited memory_items 和 inline TXT / Markdown reading documents（用户主数据）；`preview`/`importPackage` verify-before-write（先校验受支持版本、校验和及内容，再同 ID 跳过合并）。明文开放格式，**无加密**——secrets 是排除而非保护（核心决策 9）；manifest `schemaVersion` 自动读取 `AppDatabase.currentSchemaVersion`（仅作版本记录），格式兼容性仍由 formatVersion 决定。
- 排除保证（有测试断言导出 JSON 不含 keychain/secret/api_key）：凭证/Keychain 列、provider/TTS 配置、ai_request_logs 与 operation 摘要、search_index/向量/cache/tts artifacts 派生、app_state 设备本地。
- **已落地的性能基础**：`GRDBLocalExportService.writeExportPackage` 在一个 `DatabaseReader.read` 快照内完成 checksum/count cursor pass 和 bounded JSON byte sink pass，保持 v1 checksum、manifest 和旧 Data API 兼容。阅读文档按 Swift 字符串序导出。大集合仅对标识符和行号排序，按需取正文，行号不能离开当前快照。导出在交付各块前后检查取消。
- 文件准备入口按需获取至多 64 KiB，按累计字节数执行上限，到达上限后再检查是否有额外字节。UTF-8 按顶层成员和完整对象分批解码，允许任意字段顺序，拒绝重复的顶层业务字段。缺失或为空值的阅读文档按空数组处理。UTF-16/32 在原始输入限额内整包转码，拒绝残缺码元。已有 Data 入口仍整包解码。确认只消费已校验模型，不能重读原文件。
- 导入预览、准备与直接导入共用增量校验。解码完成后按记录、记忆、非空阅读文档的顺序逐项编码，沿用各类别内的 Swift ID 排序。已排序输入直接遍历，乱序输入仅排序索引。排序与逐项编码之间检查取消，取消原样传播，编码失败拒绝整包。解码、单对象编码与确认前持有的快照仍需内存，文件上限不变。
- 接收文件字节的接口均检查所选格式、载荷校验和、清单计数、记录与记忆的空间归属、同类唯一 ID 和值域。空间、记录、记忆和阅读文档主键拒绝纯空白或含 NUL 的值。记录标题、场景、正文，卡片词句、备注、例句和来源 ID，以及阅读标题、正文和目标语言均不能含 U+0000。GRDB 绑定这些字符串可能只保留前缀，因此文件必须整包拒绝，不能替换字符或部分写入。相应本地新增、编辑、沉淀操作应在写入前检查。删除记录、卡片、阅读资料或语言空间、批量沉淀语伴候选时，在查找目标前检查标识符，避免误操作同名前缀对象。同类 ID 仍要求 Swift 字符串唯一，空间归属和来源引用还须按 SQLite 的 UTF-8 字节精确匹配。App 确认导入须绑定预览时的目标空间，写事务内复核空间有效，取消或中途失败回滚。导出仅保留本空间未删除来源，导入仅关联包内且目标空间有效的记录。来源已删除、包内缺失或 ID 被其他空间占用时，沉淀记忆独立保留。JSON 含私人正文，文件需妥善保管。
- 文件面板在准备导出、读取校验和确认写入期间可请求取消。等待结束前不允许重复操作。取消成功后释放待确认内容和导出文件，恢复默认同空间模式。导入在提交前取消须回滚整个事务，若已提交则保留实际结果并刷新。系统保存阶段沿用原生面板的取消行为。
- iPhone 设置、iPad 和 macOS 工作台共用原生文件面板。双向 32 MiB 上限约束文件大小。App 将上限传入分块导出和导入。选取单个普通文件后检查大小，文件读取和数据层分别核对累计字节数，防止检查后文件增长。支持 octet_length 的 UTF-8 数据库在同一快照内用已选内容必写文本的字节下界提前排除明显超限的文件。转义、清单和可选字段的开销仍由编码后的实际字节检查覆盖。写入端和面板均检查上限，失败时丢弃已输出的前缀。此限制不等同于峰值内存上限。确认前在只读快照内按类别统计新增和跳过数量，已软删除和被其他空间占用的 ID 均计为跳过，不展示冲突记录详情。无新增时不保留待确认文件且不执行写入。有新增时由面板持有一次性确认操作，绑定已校验的新增内容、已占用 ID、目标数据库、空间、模式和预估。跳过的正文与进度无需保留。确认不再接收文件或目标参数，不重新解码。等待期间不持有事务或全局缓存。确认开始即取走操作，失败后必须重新预览。App 的一次性确认在写事务中按表复核全部跳过的 ID 仍然存在，只对预计新增项尝试插入。旧冲突消失或有新的 ID 冲突时均回滚并要求重新预览，即使总数没变。此检查固定新增与跳过的 ID 集合，不锁定原有正文和来源状态。直接传字节的底层导入接口没有绑定预览，仅按传入的预计汇总量检查。空间不匹配拒绝导入，退出或取消清除内存状态。v1、v2 不包含附件、学习材料和复习卡进度。用这两种格式新导入的记忆按新项目进入复习。
- **deferred**（见 `docs/architecture/notes/2026-06-18-export-backup-deferred-slices.md`）：附件文件打包、加密/口令备份包（依赖不存在的 KDF/安全存储）、其余主数据表（learning materials/practice）导出和超出当前内存预算的大文件导入。阅读文档当前已纳入内联 TXT / Markdown 主数据和阅读位置，managed file 与组织关系仍保留在后续切片。

### 换机文件 v2（2027-01-01）

- 默认同空间模式继续读写 v1。仅显式选择换机模式才可生成或合并 v2，两个模式不可相互回退。v2 含个人记录、已沉淀记忆和符合范围的内联阅读文档，额外包含来源母语与目标语代码。文件没有密码，用户应自行保管且仅导入可信来源。
- 在来源快照内取语言对。校验值为 JSON 字符串数组 `["LangoTrace-v2", spaceID, native, target, v1PayloadChecksum]` 的 UTF-8 SHA-256 小写十六进制值，使用 Foundation JSONEncoder 默认转义。该校验只用于发现意外损坏，不能认证来源。语言代码必须受支持且不同。
- 预览和确认均显式指定目标空间。v2 要求预览统计，写入事务内重新验证空间活跃、母语和目标语方向完全匹配、计数不变。只有空间 ID 被重映射。记录与记忆 ID 保持稳定，已有 ID 一律跳过，来源仅允许关联包内且在目标空间有效的记录。设备间重复搬移不会覆盖本地修改。
- 不自动创建空间，不更改当前空间，不导入另一空间的复习记录。换机文件不具备完整恢复、合并修订、附件打包或持续同步能力。

### 携带记忆卡复习进度的换机文件 v3（2027-01-01）

- iPhone、iPad 和 Mac 在打开换机后提供「携带复习进度」，两端都要显式开启。成功后关闭进度选项，保存提示保留本次文件的真实范围。取消或退出恢复默认，失败后可保留选择重试。
- 在 v2 基础上单独选择。v1、v2 不选择复习列，不带 `review`，继续按新卡导入。仅 v3 允许且要求每张可见卡有 `review`。三个模式严格匹配，不能隐式升级、降级或忽略进度。即使没有卡片，校验数组的首项也使用 `LangoTrace-v3`。载荷校验与流式输出都包含同一快照的进度字段。
- 携带当前状态 `state`、间隔阶梯 `rung`、下次复习时间 `dueAt`、最近复习时间 `lastReviewedAt`、答题次数 `count` 和掌握时间 `masteredAt`。日期使用 Unix 秒，可空日期省略，保留原时刻。仅接受公元 1 至 9999 年，次数为非负 32 位有符号整数，阶梯为当前调度器的有效下标，正阶梯必须有多于阶梯下标的答题次数。
- 新卡为零阶、零次、无日期。复习中必须有到期与最近复习时间，不能有掌握时间。已掌握卡无到期时间，掌握时间与最近复习时间相同，阶梯为零或最后一阶。手动掌握和恢复允许零次答题。仅新增卡恢复进度，不覆盖本机同 ID 卡或复活已删除卡，不重建逐次作答历史。
- 沿用换机语言对检查、显式确认、按 ID 复核冲突和原子回滚。源进度异常在第一轮扫描报错，不输出残缺包。文件仍为明文，时间和状态属于个人学习数据。完整备份还需处理附件、其他主数据和系统级画像。

### 阅读文档便携传输（2027-01-02）

- `PortableReadingDocumentSnapshot` 将当前空间内 `inline` 的 `pastedText`、`plainText` 和 `markdown` 阅读文档正文、目标语言、内容 / 结构版本与阅读位置纳入现有 JSON package。导出仍只读取 active 文档，并在 manifest 中声明文档数量。非空时，按 ID 排序的文档数组加入载荷校验和。读取时独立核对清单数量。
- 导入沿用预览、同 ID 跳过、写事务内复核和原子回滚。新文档保留稳定 ID，导入后在同一事务重建结构块、句子和本地阅读搜索索引，再恢复进度锚点。managed file、PDF、EPUB、HTML、收藏夹、标签、合集、selection anchor、附件、TTS / AI 缓存和凭证继续排除。
- 阅读 ID 不得为空白或含 NUL。内容和结构版本为正且小于 Int.max。支持只有百分比的旧进度，完整锚点需要百分比、非负段落与偏移，锚点版本须为正且不超过文档对应版本。编辑前的锚点允许按旧版位置回退规则处理。目标空间预览在按 ID 跳过前逐份核对目标语，确认时在写事务再次验证新增文档。
- 旧 package 缺少 `readingDocuments` 或 `readingDocumentCount` 时按空集合与零计数读取，保持既有 v1 / v2 / v3 文件兼容。该切片不改变导出文件大小上限，也不把搜索索引当作可迁移数据。

## 变更记录补充：学习者模型 Memory 层落地（LM02 Slice 1，2026-06-25）

LM02 Slice 1 落地 Learner Model 的 **Memory 层**——用户**显式记住**的生活事实 / 目标，系统级横切语言空间（ADR-006 §3）：

- migration `v27_create_learner_memory_facts`：**仓库首张系统级表**，刻意**无 `space_id`/无 space FK**（事实全局共享，切换空间可见、删空间不级联删，ADR-006 §7.1）；`source_entry_id TEXT REFERENCES entries(id) ON DELETE SET NULL`（弱引用，事实比来源记录长寿，沿用 `memory_items.entry_id` 先例）；`kind`/`visibility`/`source`/三策略列均带 CHECK 约束；`soft_deleted_at REAL`。索引 `idx_learner_memory_facts_active_created(soft_deleted_at, created_at)`。
- **准原始持久化策略（ADR-006 §8，与 TTS 派生资产相反）**：策略列复用 Core `MediaArtifact*Policy` 词汇但取 `sync_policy=localOnly` / `backup_policy=includedInSystemBackup` / `export_policy=includedInRecoverableBackup`（**真实枚举字面值**，不存在 `included`）。
- **删除语义（二段式）**：单条删 = `soft_deleted_at` 置位（可查看已删除 / 撤销）；系统级「重置 App 对我的了解」= `resetAll()` **物理 DELETE**（使「重置」名实相符，并消除最浓缩 PII 软删明文残留）。v2 自动抽取的 tombstone 暂不建（v1 无抽取）。
- **写 seam**：`AppDatabase` 新增 `public var writer: DatabaseWriter`（LM01 §20 预告），`GRDBLearnerMemoryRepository` 经此拥有系统级读写。Ability 覆盖仍 compute-on-read 不持久（E7/LM01 不受影响）。
- **静态安全**：v1 复用整库 `FileProtection.completeUntilFirstUserAuthentication`（iOS）；**字段级加密 / SQLCipher 未决**（ADR-006 §5.2），记入 `docs/architecture/notes/2026-06-25-learner-memory-persistence-and-security-notes.md`。
- **E10 硬接缝**：可恢复备份**必须**纳入 `learner_memory_facts`（`export_policy=includedInRecoverableBackup`），否则删库 = 永久失忆；实际打包随 E10 后续切片（当前 Slice 2 deferred），接缝由上述 architecture note 托管。

## 变更记录补充：学习者模型 Style 表面印记（LM02 Slice 2，2026-06-25）

LM02 Slice 2 落地 Learner Model 的 **Style 层 v1 表面写作印记**（seam-only，不展示）：

- **compute-on-read 真派生、不持久、不进备份**：`GRDBLearnerStyleProvider` 从 `entries.body` 机械重算（`NaturalLanguage` 检测语种 + 机械分词指标 + 按母语分组），**无新表 / 无 writer / 无 migration**，与 LM01 Ability 同型；`entries` 本身已纳主数据备份，重算即得。
- **ADR-006 §8 持久化分类分层细化**：§8 把整个 Style 层列「准原始 → 纳入备份」**未分 v1/v2**；本切片 reconcile——**v1 表面印记 = 真派生不持久**；§8「准原始 → 持久 + 备份」实质仅适用 **v2 自陈 / AI 认知风格**（不可从行为廉价重算）。事实源 `docs/architecture/notes/2026-06-25-style-surface-imprint-recompute-notes.md`。
- **红线（ADR-006 §4）**：只读 `entries.body`，绝不读 `learning_materials` / `learning_text` / `input_kind` / `memory_candidates`（AI 生成物）。语言判定靠 `NLLanguageRecognizer`，`entries.source` 非语言键。
- 与 LM01 Ability（compute-on-read 不持久）、S1 Memory（准原始 → `includedInRecoverableBackup`）、S3 盲点（compute-on-read 不持久）并列，构成 Learner Model 三层持久化分叉的完整图景：**能从已备份源数据廉价重算者不持久；不可廉价重算者（Memory 显式记住 / v2 认知风格）才准原始 + 备份**。

## 变更记录补充：查词行为捕获 + 分析账本（LM02 Slice 4a，2026-06-25）

LM02 Slice 4a 落地 S4b band 重估的**信号 + 增量重算地基**（硬前置 S1 v27 + writer seam）：

- migration `v28_create_dictionary_lookup_events`：查词 / 索取解释**行为事件**（`language_space_id` FK ON DELETE CASCADE、`looked_up_term`、`source_content_id`、`source_content_origin TEXT CHECK('userAuthored','aiGenerated') DEFAULT 'userAuthored'`、`occurred_at`、`soft_deleted_at`）。**显式持久化策略列**：`sync_policy=localOnly` / `backup_policy=excludedFromSystemBackup` / `export_policy=excludedByDefault`——**「不可重算用户行为信号」新类别**（非照搬 practice_text_attempts 伪先例：后者无策略列、归档导出方案列其为主数据；spec §112 的 local-only 讲的是 TTS / 媒体派生资产）。索引 `(language_space_id, soft_deleted_at, occurred_at)` 支撑窗口查询。
- migration `v29_create_analysis_ledger`：ADR-006 §9 分析账本 + 高水位 cursor 首次建对——键 `UNIQUE(source_type, source_id, analyzer, analyzer_version)` + `cursor_position`（增量窗口聚合、非 per-item 旗标）；升 `analyzer_version` = 新行 cursor 0 = 全量重跑；cursor 单调推进（stale advance 忽略）。账本以 `(source_type, source_id)` 引用源，不在源表加列（查词事件 `source_type='dictionaryLookup'`）。
- **持久化分层**：查词事件 = 不可重算用户行为信号（local-only 不备份不导出，设备迁移后丢失——S4b band 须能从剩余信号优雅降级重估）；账本 / cursor = 派生状态（可从事件重算）。**开放产品问题**：查词事件是否应像 practice 主数据可导出，v1 默认否。
- **红线（ADR-006 §4）**：repository / 埋点写入字段仅用户行为（term + 时间 + 内容引用），绝不记 AI 判定难度 / AI 点评内容。FileProtection 接缝登记进 `docs/architecture/notes/2026-06-25-learner-memory-persistence-and-security-notes.md`。
- **source_content_origin 前向接缝**：v1 阅读文档恒用户导入（`reading_documents.source_kind` 仅 pastedText/fileImport），故 v1 恒 `userAuthored`；`aiGenerated` 分支待未来「学习材料可作阅读源」基础设施落地再填 + S4b 启用二阶闭环过滤。

## 变更记录补充：语伴会话存储（LM03 Slice 1，2026-06-25）

LM03-S1 落地语伴单线程文本对话的 GRDB 存储（硬前置 S1 writer seam）：

- migration `v30_create_companion_infrastructure`，三表均 per-space、显式策略列：
  - `conversation_companions`（`space_id` PK/FK ON DELETE CASCADE、人设三枚举 `tone`/`formality`/`correction` 带 CHECK）。
  - `companion_threads`（`space_id` FK CASCADE、`source_entry_id` FK **ON DELETE SET NULL**=方案 A 弱链、`created_at`）。
  - `companion_messages`（`thread_id` FK CASCADE、`UNIQUE(thread_id, sequence)` 线性序、`role` CHECK('user','assistant')、`content`、`detected_language`、`target_language_code`、**语音前向接缝** `input_modality` CHECK('text','voice') DEFAULT 'text' + `audio_artifact_id`（v1 恒 null，FK 待语音切片））。
- **持久化策略第三类（区别于 S4a 行为信号）**：companion 三表 = **可恢复用户主数据**，显式 `sync_policy=localOnly` / `backup_policy=includedInSystemBackup` / `export_policy=includedByDefault`——与 entries / learning content 同备份+导出口径，仅不同步（对话历史的价值在跨会话持续存在；ADR-008 §4「可导出」）。这是 spec 三分法的明确补充：① 可重建派生（向量索引，不备份不导出）；② 不可重算行为信号（`dictionary_lookup_events`，excluded）；③ **可恢复用户主数据（companion，included）**。
- **隐私边界**：S1 零系统自动注入（不读 Memory facts / 不 FTS）；外发仅用户消息 + 显式带入单条 Entry，经 Provider 抽象 + E6 投影。Memory 注入 + PII scrubbing = LM03-S2b。
- 语音接缝事实源：`docs/architecture/notes/2026-06-25-companion-voice-input-and-engine-boundary-notes.md`。

## 变更记录补充：语伴聊天反哺候选（LM03 Slice 2a，2026-06-26）

LM03-S2a 落地语伴聊天反哺的派生候选存储与产出证据前向接缝：

- migration `v31_create_companion_reflux_infrastructure`，新表 `companion_memory_candidates`（**独立表，不改 `memory_candidates`**——后者 `entry_id`/`material_id` NOT NULL FK 物理排斥聊天来源行；改可空需 12 步整表重建，触碰学习内容主路径，故隔离，plan §D1）：
  - 列 `id` PK、`space_id` FK CASCADE、`thread_id` FK `companion_threads` CASCADE、`message_id` FK `companion_messages` **ON DELETE SET NULL**（弱链：删来源消息→候选存活、`message_id` 置 NULL）、`kind`（复用学习材料候选 5 值 CHECK）、`text`、`explanation_native`、`example_target`、`example_native`、`status`（CHECK 'candidate'）、`created_at`/`updated_at`。
  - **派生数据分类（plan §D4）**：与 `memory_candidates` 一致，**无 sync/backup/export 策略列**——评审暂存、可复算（删 thread CASCADE / 重算 = 显式重新提取），local-only。用户显式加入复习时创建当前空间的 `memory_items` 快照。系统级 `learner_memory_facts` 只用于用户明确记住的生活事实。现有明文文件不含生活事实、语伴对话或候选，完整可恢复备份仍待实现。
- **产出证据前向读接缝（交付物 B）**：`GRDBCompanionRepository.productionUtterances(spaceID:after:)` 只读既有 v30 列（`role='user'` 且行内 `detected_language == target_language_code`），**无新表、无迁移、无 ledger 常量、不改 band**；band 消费 = 后续演进片（备忘录 `docs/architecture/notes/2026-06-26-companion-reflux-production-signal-and-candidate-unification-notes.md`）。
- **隐私边界**：提取 = 用户显式触发重发已存对话（同「重新分析」），非系统自动注入；capability `companionExtraction` 仅含 `companionConversation` 类目，无新外发类目，请求预览显式披露。Memory 注入 = LM03-S2b。

## 变更记录补充：语伴 Memory 注入 per-conversation 开关（LM03 Slice 2b-1，2026-06-26）

LM03-S2b-1 落地语伴 Memory 注入两层隐私控制的第二层（per-conversation 开关）；第一层（全局三态 consent）持久化在 `UserDefaults`（`CompanionMemoryConsent`，非敏感、与 `CompanionFeaturePreferenceStore` 同层），不进 DB。

- migration `v32_create_companion_memory_toggle`：`ALTER TABLE companion_threads ADD COLUMN uses_learner_profile INTEGER NOT NULL DEFAULT 1`。每条既有 thread 默认「跟随全局 consent」（与 `CompanionThread.usesLearnerProfile` 的 `true` 默认一致）；为 0 时该会话无论全局 consent 如何都不注入 Memory。
- **非派生、随会话主数据**：该列是 per-conversation 偏好，骑乘 `companion_threads` 既有 sync/backup/export 策略列（local-only、可恢复），不单列策略列。
- **注入外发边界（决策 #10 首个系统自动注入实例）**：Memory 注入 = 系统自动外发，受**首次开启的一次性预览 + 全局关 + per-conversation 开关**三道控制（spec/008 §2）；注入前对**注入片段 + 历史回放 + 用户输入**统一 PII scrubbing（手机号 / 身份证号，outbound-only，**存原文、发脱敏**，不写 DB / 日志）。`learner_memory_facts` 仍 local-only 主数据、不新增任何同步 / 备份外发。

## 2027-01-02 语伴会话完整性

- 语伴仓储按 SQLite 主键原始 UTF-8 字节核对会话修订的会话、空间与末条消息 ID，并核对画像开关。规范等价但编码不同的尾消息替换会使旧操作失效。含 U+0000 的标识符不能借前缀读取历史或话题、修改设置、追加消息、删除后续内容或清空会话。
- 单条消息与用户和语伴的成对消息共用入库检查。含 U+0000 的消息、语言字段、摘要或候选文本必须拒绝，成对消息和成批候选各自整体回滚。候选的非空来源消息必须属于同一会话。后续删除时仍由原有弱引用规则置空。

## 2027-01-01 语伴生活事实读取

`v37_add_companion_memory_index` 为未软删除且可见性为 global 的生活事实建立部分索引 `idx_companion_memory_recency(kind, created_at DESC, id DESC)`。索引不含正文，随单条删除和全局重置自动维护。语伴仅在通过授权后按类别各读至多五条，再轮选合计至多五条。同时间 ID 使用 SQLite 的 UTF-8 字节序决胜。画像总览保留原读取范围。此次迁移只改变索引和导出清单中的数据库版本信息。

## 本地搜索对象级刷新（v38，2027-01-01）

- `v38_add_search_index_objects` 复用 v36 的空间版本表，替换五类来源触发器。新增 `search_index_objects` 按空间、类型、对象 ID 保存 FTS 行号与待处理次数。仅本机派生数据，不导出、不同步，行号不得作为业务 ID。既有空间的索引版本置零，首次访问按空间重建。无完整映射时仅推进空间修订号。
- 记录合并未删除的当前学习材料。记忆排除软删。阅读文档仅聚合相同空间、相同当前结构的块。空间或父键变化同时标记新旧对象。仅时间戳变化不触发索引更新。
- 在同一写事务中核对修订差与待处理次数，按对象分批投影，删除不可见内容并尽量保留已有 FTS 行号。变更密集、映射引用不符、版本无效或显式修复时按空间重新投影。失败或取消回滚，不回退到过期内容。直接使用原始维护接口时失效关联空间。显式重建后同分结果顺序可能改变。
- 新查询检查当前快照，不订阅源变更。映射不替代原始数据。详见[专项审查](../review/rounds/2027-01-01-incremental-search/README.md)。

## 短词检索顺序（v39，2027-01-02）

`v39_add_short_search_order` 在 v38 映射中只为已分配行号的对象建立空间、类型、FTS 行号顺序的部分索引。迁移在 GRDB 事务内完成，无新增正文或主数据，不使已验证的 v38 投影过期。升级失败由数据库打开路径报告，排除故障后重试。派生索引不进入同步或文件交换。导出 manifest 跟随数据库版本，文件格式版本不变。

少于三个字符时，每组按行号递增独立限制命中数。UTF-8 库里不含 ASCII 字母的短词使用 SQLite instr 比较完整字节串。包含 ASCII 字母或数据库使用其他编码时，使用已转义的 LIKE，保留默认 ASCII 大小写折叠。两种查询均分开搜索标题、正文，百分号、下划线和反斜线按字面处理。任意长度的查询含 NUL 均返回空结果，防止 SQLite 提前结束模式或截断全文语法。读取同一新鲜快照内的映射并核对 FTS 行身份。错配行不返回，怀疑损坏时显式重建。缺少某组不要求继续搜索已满的组。无命中仍可能遍历当前空间全部投影。长词继续用 FTS 排名。

## 阅读编辑的版本和冲突（2027-01-02）

编辑请求以开始编辑时的文档为基准。写事务内确认有效空间、可编辑文档、来源格式、正文和结构版本、原始标题和正文字节。比对不包含独立变化的收藏或进度。冲突拒绝覆盖，草稿保留在当前编辑器，用户可先复制再重新打开。快照仅随编辑请求在内存中使用，不能进入诊断或外部请求。

相同内容不写库。只改标题更新展示、索引、编辑时间和生命周期，保留原文与结构版本、位置、句子和解释关联。只有改变正文字节才重建正文结构、递增两个版本。原位置沿用旧版本，失配时按百分比恢复。无需新迁移。当前换机文件仍不包含阅读库。

## 阅读段落删除与句子索引（v41，2027-01-02）

`v41_index_reading_sentence_block` 为 `reading_sentences(block_id)` 增加单列索引。修改正文时，资料库在同一事务删除旧锚点、句子与段落，再生成新结构。SQLite 校验段落的级联外键时按 block_id 查找关联句子。依赖 document_id 的唯一索引仍负责文档内顺序。索引只存关联键，跟随行变更自动更新，不进文件交换或同步。

在完整 v40 库上由 GRDB 在独立迁移事务内建索引。历史媒体测试库若从未建阅读域，三个相关表都不存在时跳过。已建阅读域但缺句子表、同名索引冲突或磁盘空间不足导致的建索引失败通过打开数据库路径报告。保留原库，排除故障再重试。

## 学习材料的候选与句子外键索引（v42，2027-01-02）

`v42_index_learning_analysis_children` 在一个迁移事务中为 `memory_candidates` 和 `practice_candidates` 分别建立 `material_id` 索引。重新分析时按材料删除候选，再删除旧句子。两张候选表和 `practice_sessions` 各有一个限定 `sentence_id IS NOT NULL` 的句子索引，用于定位需要解除引用的行。练习会话保留目标文本快照。已有修改说明、已沉淀卡片和其他材料不参与这次替换。

索引只保存关联键。导出清单标记本地库版本 v42，文件交换格式不变，不携带索引。历史媒体测试库缺少全部学习材料表时跳过此步骤。存在学习材料相关表时，材料、句子、两类候选和练习会话五张表必须齐全。缺表、同名索引冲突或创建失败均中止迁移，保留原库。排除原因后重开重试。
