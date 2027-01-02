# media-artifacts 实现地图

状态：Current Implementation Map

最后更新：2027-01-02

## 1. 对应规范

- `docs/spec/007-data-storage-migration-export-and-attachments.md`
- `docs/spec/008-permissions-local-privacy-and-diagnostics.md`
- `docs/plans/done/2026-05-25-feature-practice-shadowing-recording-completion.md`

## 2. 阶段零 API review 结论

2026-05-26 练习跟读录音任务实施前完成阶段零 review，结论如下：

- `media_artifacts` 是长期通用主表，不是 TTS 专属表。TTS、跟读录音、听写录音、OCR 中间文件、导出临时产物等都应共享 language space、owner、artifact type、derivation kind / key hash、相对路径、MIME、byte size、duration、content hash、file state、created / last accessed、invalidated / delete after、backup / sync / export policy 等通用字段。
- typed metadata 必须放在扩展表中。TTS 继续使用 `tts_audio_artifacts`；练习录音应新增 `practice_recording_artifacts` 或等价 typed extension metadata，不能写入 `tts_audio_artifacts`。
- 阶段零时的 public surface 偏 TTS：`MediaArtifactRepository`、`LocalMediaArtifactStoring` 和 `LocalMediaArtifactStore` 暴露 `ttsAudioArtifact` / `reserveTTSAudioArtifact` / `commitTTSAudioArtifact` 等方法。当时建议提升出通用 `MediaArtifactCommitInput`、`MediaArtifactCommitReservation`、`MediaArtifactLookupKey`、ready 标记、resolver 和 cleanup contract；TTS convenience wrapper 可以保留，但底层必须走通用 commit / lookup / resolver。
- 数据库 `derivation_kind` CHECK 必须允许 `ttsAudio` 和 `practiceRecording`。既有旧库可能仍停留在只允许 `ttsAudio` 的 schema，`v10_allow_practice_recording_media_derivation_kind` 负责重建 `media_artifacts` 表并保留既有 metadata。
- 通用 commit contract 的职责边界是：repository 只创建 / 查询 / 标记 metadata；file store 只管理 App 管理目录、staging、hash、原子 move 和删除；facade / service 负责编排验证、reservation、move、ready 标记、失败补偿和 cleanup。
- `file_state = pending` 的 metadata 不得被 lookup 当作 ready hit；文件 move 成功但 ready 标记失败时必须由 recovery / cleanup 处理，不得向 UI 暴露 ready 录音。
- completed practice recording 是用户练习证据，不是普通可重建缓存。被 `practice_sessions.completed_recording_id` 引用的 artifact 不得进入普通容量 LRU、TTS cache cleanup 或派生缓存清理候选。
- completed recording 文件缺失或 hash mismatch 时，不得把 completed session 改回未完成；repository / UI 应保留 completed session，并把 playback source 标为 unavailable / missing。
- practice recording 默认 local-only、excluded from system backup、excluded from default export。同步、默认导出或可恢复备份需要独立方案定义 manifest、加密、删除传播和恢复策略。

## 3. 当前实现

- Core 通用模型：`Packages/LangoTraceCore/Sources/LangoTraceCore/MediaArtifact.swift`
- Core TTS artifact key：`Packages/LangoTraceCore/Sources/LangoTraceCore/TTSAudioArtifact.swift`
- Core practice recording artifact key：`Packages/LangoTraceCore/Sources/LangoTraceCore/PracticeRecordingArtifact.swift`
- Core photo attachment model：`Packages/LangoTraceCore/Sources/LangoTraceCore/EntryPhotoAttachment.swift`
- Data metadata repository：`Packages/LangoTraceData/Sources/LangoTraceData/GRDBMediaArtifactRepository.swift`
- Data 中断的跟读录音恢复：`Packages/LangoTraceData/Sources/LangoTraceData/PracticeRecordingRecovery.swift`
- Data 录音预约校验与状态提交：`Packages/LangoTraceData/Sources/LangoTraceData/PracticeRecordingPublication.swift`
- Data file store：`Packages/LangoTraceData/Sources/LangoTraceData/LocalMediaArtifactFileStore.swift`
- Data 附件导出：`Packages/LangoTraceData/Sources/LangoTraceData/MediaArtifactAttachmentExporter.swift`
- Data 附件包暂存和排他发布见 `Packages/LangoTraceData/Sources/LangoTraceData/MediaArtifactAttachmentPackageStager.swift`。
- Data 附件包校验：`Packages/LangoTraceData/Sources/LangoTraceData/MediaArtifactAttachmentPackageValidator.swift`
- Data facade：`Packages/LangoTraceData/Sources/LangoTraceData/LocalMediaArtifactStore.swift`
- Data playback resolver：`Packages/LangoTraceData/Sources/LangoTraceData/LocalMediaArtifactPlaybackSourceResolver.swift`
- Data photo attachment repository：`Packages/LangoTraceData/Sources/LangoTraceData/GRDBEntryPhotoAttachmentRepository.swift`
- Data photo import pipeline：`Packages/LangoTraceData/Sources/LangoTraceData/PhotoImportPipeline.swift`
- UI photo display actions environment key：`Packages/LangoTraceUI/Sources/LangoTraceUI/PhotoDisplayActions.swift`
- DB schema：`Packages/LangoTraceData/Sources/LangoTraceData/AppDatabase.swift`
- Test coverage：`Packages/LangoTraceData/Tests/LangoTraceDataTests/AppDatabaseTests.swift`、`MediaCleanupBoundaryTests.swift`、`PracticeRecordingRecoveryTests.swift`、`RecordingCommitTests.swift`、`MediaArtifactRepositoryTests.swift`、`LocalMediaArtifactStoreTests.swift`、`LocalMediaArtifactFileStoreTests.swift`、`MediaArtifactPlaybackSourceResolverTests.swift`、`MediaArtifactPhotoMigrationTests.swift`、`PhotoAttachmentRepositoryTests.swift`、`PhotoImportPipelineTests.swift`；UI 照片写作保存闭环：`Packages/LangoTraceUI/Tests/LangoTraceUITests/PhotoWriting/PhotoWritingSaveFlowTests.swift`

当前已经实现：

- `media_artifacts` / `tts_audio_artifacts` metadata。
- `practice_recording_artifacts` typed metadata，以及 `MediaArtifactDerivationKind.practiceRecording`。
- `v10_allow_practice_recording_media_derivation_kind` 旧库迁移，覆盖已有 v9 数据库中 `derivation_kind` CHECK 只允许 `ttsAudio` 时无法写入练习录音 artifact 的问题。
- `v17_add_photo_artifact_types` 迁移：扩展 `media_artifacts.artifact_type` CHECK 允许 `entryPhotoOriginal` / `entryPhotoThumbnail`；新建 `entry_photo_attachments` 表（`id`、`entry_id`、`language_space_id`、`original_artifact_id`、`thumbnail_artifact_id`、`status`、`width`、`height`、`exif_stripped`、`created_at`、`sort_order`）及对应索引。
- `v19_ensure_entry_photo_attachments` / `v20_backfill_entry_photo_attachments_from_media_artifacts` 旧库修复迁移：v19 修复已经记录旧 v17 但缺失 `entry_photo_attachments` 表的数据库；v20 对已有 ready `entryPhotoOriginal` media artifact metadata 但缺少 attachment row 的旧库状态生成 repair row。没有 `media_artifacts` metadata 的历史孤立文件不自动猜测绑定到 entry。
- pending / ready file state。
- TTS derivation key lookup、reservation、commit、ready 标记、precise invalidation、metadata deletion 和 cleanup selection。
- Practice recording derivation key lookup、reservation、commit、ready 标记和与 `practice_recordings` / `practice_sessions.completed_recording_id` 的 cleanup exclusion。
- 按 session id / recording id 解析 ready practice recording artifact metadata，用于用户录音回放前的 repository 级校验。
- App 管理的 `MediaArtifacts` 目录、staging 写入、相对路径校验、hash、move、删除和 staging cleanup。
- TTS 和跟读录音各用专用输入与查询，共享预约结果、文件管理、ready 标记和回放解析。录音引擎停止时读取 staging 文件的内容哈希与字节数。装配层从同一会话所有已存尝试的最大编号推算新编号，唯一索引阻止并发占用。
- 跟读预约先核对空间、会话、录音、尝试序号和目标句。仅创建本次预约的调用可移动文件。目标已存在时保留原文件并撤销新预约。相同内容的重复提交仅在已有录音可用时复用。未完成预约不算命中。
- 文件移动并核对大小后，按本次媒体 ID 在同一数据库写事务中核对归属并将媒体、录音同时标为 ready。任一更新未命中或出错则回滚。文件操作在事务外，失败时尝试撤销本次写入。异常退出或补偿失败仍可能遗留文件或预约。
- 列表、回放与完成均检查两侧状态和归属。回放解析仅检查文件存在和大小，不重算哈希，无法识别等长字节变化。文件缺失或长度异常时不返回播放源，保留已完成状态和原录音编号。
- `PhotoImportPipeline`：从用户选择的原始 `PHAsset` 出发，经过 EXIF GPS 元数据剥离、内容 hash 计算、缩略图生成、staging 写入、原子 move 和 `GRDBEntryPhotoAttachmentRepository` 元数据事务的完整写入流水线；metadata 事务失败时清理已经 move 到永久目录的 original / thumbnail 文件，避免产生无 metadata / attachment 的孤立照片文件；原始照片（`entryPhotoOriginal`）是用户主资产，`delete_after = NULL`，不进入 LRU 或派生缓存清理；缩略图（`entryPhotoThumbnail`）是可重建派生资产，可精确失效。照片字节不得发送给任何 AI Provider。
- `GRDBEntryPhotoAttachmentRepository.photoRelativePath(forEntryID:)`：通过 SQL JOIN `media_artifacts`，以 `COALESCE(thumbnail_artifact_id, original_artifact_id)` 为优先策略返回最佳可用照片的 `relative_file_path`，供 `PhotoDisplayActions` 加载显示用。
- 照片附件仓储的写入、读取、路径查找和缩略图更新均要求 entry 与有效 language space 一致。`PhotoImportPipeline` 在 staging 前及 metadata 写事务内复核同一归属，避免跨空间或已删除空间产生或暴露照片附件。
- `PhotoDisplayActions`：SwiftUI `@Environment` key（`\.photoDisplayActions`），封装 `loadPhotoData(entryID:) async -> Data?`；`AppEnvironment` 在启动时通过 `GRDBEntryPhotoAttachmentRepository` + `LocalMediaArtifactFileStore` 装配真实实现；App 根视图通过 `.environment(\.photoDisplayActions, ...)` 注入；UI 层不直接持有文件路径。
- TTS artifact reservation、ready lookup、清理和批量失效均要求 language space 处于有效状态。已删除空间的 TTS 缓存不再命中，也不会被新的 reservation、清理候选或批量失效操作触碰；练习录音的会话与空间验证保持不变。
- 全局 staging 清理通过 `pendingPracticeRecordingIDs()` 只保留恢复器实际能够重新核验的练习录音。除了有效 language space、未软删除会话和 pending / 未失效状态，还必须关联未删除的 entry 与 current learning material。无法恢复的预约不会继续保护无主 staging 文件。
- 照片主资产和派生资产均默认 `local-only`、`excluded from system backup`、`excluded by default from export`，不进入普通 LRU 清理，不进入同步。
- 附件包校验支持调用方提供可选总字节数上限，先检查 manifest 声明总量再读取附件内容，并拒绝 Int64 累加溢出。默认不限制总量。
- 附件包校验支持调用方提供可选单文件字节数上限，在读取附件内容前拒绝 manifest 声明的超限文件。默认不限制单文件大小。
- 附件包校验在 JSON 解码前限制 manifest 默认不超过 1 MiB，并以受控块读取，超过上限时拒绝。该限制不替代未来导入流程的单文件、总大小和磁盘空间预检。
- `MediaArtifactAttachmentPackageValidator` 提供恢复前的只读附件目录校验。它拒绝未知 manifest 版本、空间不匹配、重复 artifact、绝对路径、`..`、NUL、越界符号链接、非普通文件、字节数不一致和 SHA-256 不一致。校验过程不写数据库、不移动文件、不覆盖文件，并在每个文件之间检查取消。
- `MediaArtifactAttachmentExporter` 提供当前有效语言空间的附件导出基础能力。它只选择 ready 且未失效的 `entryPhotoOriginal`、`shadowingRecording` 和 `dictationRecording`，其中照片必须有 ready 的 `entry_photo_attachments` 引用，录音必须有 `practice_recording_artifacts` 引用。缩略图、TTS、pending、失效和其他派生资产均排除。文件以 artifact ID 和受控扩展名写入 `attachments/`，通过 `.partial` 文件、实际字节数复核和 SHA-256 生成 `attachments-manifest.json`。当前服务是可检查的目录导出基础，不包含 ZIP、加密、导入或恢复覆盖。
- 导出与暂存均要求目标父目录已经存在。两者在同级私有目录内写入，完成后用 `renamex_np` 和 `RENAME_EXCL` 排他发布。即使预检时目标尚不存在，发布也不会覆盖其他写入者。异常和取消时只尝试清理本次工作目录。
- `MediaArtifactAttachmentPackageStager` 要求预期空间 ID 与清单匹配。调用方指定源包外的私有暂存位置。清单与附件按目录描述符打开并检查文件类型。仅处理 `attachments/` 下清单列出的直接子文件。每次至多读取 1 MiB，达到声明大小后再探测一字节，边复制边核对 SHA-256。暂存清单重新编码已知字段并受同一清单上限约束。成功目录排除系统备份，由调用方负责删除。暂存无法证明内容来源、空间仍有效或媒体可解码。
- 附件导出器默认限制编码后的 manifest 不超过 1 MiB，调用方可以传入更小或更大的正整数上限。超限和非法上限都会在目标目录完成前失败，既有附件复制结果会随目录回滚。
- 附件导出在创建目标目录前读取父路径所在卷的可用容量，至少预留候选附件声明总量和 manifest 上限。容量读取器可注入测试，无法取得容量或容量不足时分别返回明确错误。
- manifest 写入采用逐块 JSON 编码和 `.partial` 文件，字符串字段仍交给 JSONEncoder 转义，每块检查取消和累计大小，完成后再移动为最终 manifest。返回值仍保留完整附件元数据数组。


### 跟读录音中断恢复

- `PracticeActionsAssembly` 在本进程首次装配练习时记录截止时间。重新进入已有句子后，`GRDBPracticeRepository` 查找属于本会话、早于截止时间且仍为 pending 的录音。启动不遍历文件库，不自动播放、请求麦克风或改变练习完成证据。
- `PracticeRecordingRecovery` 要求空间、记录、当前材料和会话有效，核实录音与媒体归属、尝试编号、目标句、格式、标准路径以及三处内容哈希。仅接受 App 约定的 UUID 和 M4A 文件，限制为单句录音上限。先检查正式目录，文件不存在时才检查 `staging/<recordingID>.m4a`。路径重定向或内容不符时不覆盖现存文件。
- 在事务外读取文件计算哈希，写事务内复核候选、文件标识、大小、修改时间，必要时移动文件，再提交两处 ready。若移动后数据库回滚，保留正式文件以便下次重试。缺失、损坏或无法确认归属时跳过该录音，其他可用录音仍可恢复。仅在恢复过程中重算哈希，普通播放的检查范围不变。

### 普通清理

- 仅匹配 TTS 音频缓存和照片缩略图，排除练习录音引用及一小时内的 pending 预约。无音频扩展只有在 TTS 缓存中才构成孤立证据。原图始终排除在默认与容量清理外。
- 容量清理先选出允许回收的失效和过期项，再按最后访问时间和 ID 从新到旧保留预算内的连续记录。排除失效项的请求不会把它们计入限额。缩略图删除后清空对应引用，照片仍可展示原图。
- 先验证全部媒体编号与筛选条件，限定空间、归属或类型时不扫描共用 staging。全局暂存清理保留仍有关联有效空间的 pending 录音且录音未失效的 M4A。文件删除在数据库事务外。详见[专项复核](../../review/rounds/2027-01-02-media-cleanup-boundaries/README.md)。

## 4. 已知偏差

- public facade 仍保留 TTS convenience wrapper，并新增 practice recording wrapper；底层 commit / lookup 已按通用 `MediaArtifactRepository` / `LocalMediaArtifactStoring` contract 扩展，但尚未抽出完全类型擦除的 generic public API。
- cleanup 已排除 completed practice recording，但仍缺少面向用户的存储管理 UI 和显式删除 recording / session 的完整文件删除补偿流程。
- 未预约的孤立文件、旧格式或内容无法确认的录音无法自动恢复。本机时钟发生变化时可能需要下次重启再进入练习。
- completed recording missing / unavailable 已在单句练习页通过回放失败状态暴露；仍需要后续存储管理 UI 定义用户主动删除、重新录制后是否清理旧录音、以及删除 session 时的文件补偿策略。

## 5. 复查方法

练习录音无法回放、staging 文件未晋升为 ready artifact、或旧库 schema 约束疑似漂移时，优先按 `docs/testing/practice-recording-troubleshooting.md` 排查。

照片不显示、图片数据返回 nil 或 `photoRelativePath` 返回 nil 时，检查 `entry_photo_attachments` 是否有对应行、`media_artifacts` 的 `file_state` 是否为 ready，以及 `LocalMediaArtifactFileStore` 是否能找到对应相对路径文件。若只有 `MediaArtifacts/entryPhotoOriginal` 文件、但没有 `media_artifacts` metadata，不能安全自动恢复到具体 entry；应显示缺失态并避免后续导入继续产生孤立文件。

```bash
swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'PracticeRecordingRecoveryTests|RecordingCommitTests|MediaArtifactRepositoryTests|GRDBPracticeRepositoryTests|LocalMediaArtifactStoreTests|LocalMediaArtifactFileStoreTests|MediaArtifactPlaybackSourceResolverTests'
swift test --package-path Packages/LangoTraceUI --jobs 2 --filter 'PracticeSessionViewModelTests|PhotoWritingSaveFlowTests'
rg "MediaArtifact|LocalMediaArtifactStore|ttsAudioArtifact|commitTTSAudioArtifact|derivation_kind|practiceRecording|entryPhotoOriginal|entryPhotoThumbnail|PhotoImportPipeline|PhotoDisplayActions|photoRelativePath" Packages/LangoTraceCore Packages/LangoTraceData Packages/LangoTraceUI docs/spec docs/plans
git diff --check
```
