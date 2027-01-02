# 重新进入跟读时恢复中断的本地录音

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 依据与范围

基于 #175 `2cead5c5`。用户授权独立分支和本地聚焦 TDD。按存储 workflow 对照 007、008、009、媒体地图、系统地图、录音排障和 2026-05-23、2026-05-26 媒体与练习备忘录。保留用户训练证据。录音停止并完成预约后，若进程在文件移动前后退出，录音可能永久不可播放。#174 的提交补偿只覆盖正常返回的错误，#175 禁止缓存清理删除仍被引用的录音。

## 方案与自审核

- App 在本进程第一次装配练习动作时固定时间边界。仅在当前有效空间与句子恢复已有会话时查询本会话更早的 pending 录音，使用现有索引。未配置文件服务的仓储保持原有行为。新建会话、只读列表、回放、完成或启动不全库扫描。
- 按 App 写入约定只接受唯一 UUID 标识的 M4A 预约。校验空间、会话、录音、尝试序号、目标句、文件类型、相对路径、字节数和三处一致的 SHA-256。检查正式文件，缺失时只认可同一录音编号的 staging 文件。拒绝链接、空文件、超过录音上限、同长内容变化、其他路径及已失效记录。不覆盖或删除既有文件，不凭孤立文件推断归属。
- 文件读取与分块哈希在数据库事务外。提交前在写事务重新核对预约和文件身份，只在必要时执行一次同目录树移动，再按 #174 同一事务标记 ready。意外失败留下可重试的正式文件。并发重入不重复创建，既有完成证据不变。恢复失败不阻止本次练习，取消应传播。不触发录音、权限、上传、同步、导出、自动播放或完成，不新增敏感日志或迁移。
- 先用内存数据库及仓库内隔离目录覆盖移动前后、历史单侧就绪、同长损坏、失效、并发、当前进程预约、失败后重试与完成记录，再补持久化重开和 App 实际装配用例。运行 `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'PracticeRecordingRecoveryTests|RecordingCommitTests|GRDBPracticeRepositoryTests|LocalMediaArtifactStoreTests|MediaArtifactRepositoryTests'`。macOS 仅运行录音装配测试，不触发 CI 或全量验证。复查规范、系统地图、媒体实现地图、录音排障及交接。
- 风险包括本机时钟变更、只剩文件没有可核对元数据、用户数据被外部修改。保守保留原状态，不猜测或清空。App 管理目录内的暂存文件清理必须考虑仍有预约的录音。合并主干前保留 Build & Test。

## 实施与验证

代码快照 `585dd8c61862d3e15c4b4c4a6661cf81a4398380`。重开会话时用 `PracticeRecordingRecovery` 处理旧预约，数据库读写与文件哈希分离。Core 的 `MediaArtifactRepository` 增加待提交录音 ID 查询，仓库中唯一实现为 GRDB。全局暂存清理保留仍待提交的录音。

- Data 红测先复现 5 项失败，App 重开练习测试先复现三个断言失败。加入磁盘重开、并发、撤销及路径对抗测试后，原过滤表达式追加 `|MediaCleanupBoundaryTests|LocalMediaArtifactFileStoreTests`，7 组共 70 项通过。
- 组合版本 macOS 仅测试 `AppEnvironmentPracticeBootstrapTests` 中的 `testReopeningPracticeRestoresInterruptedRecording`、`testPracticeActionsAssemblyRefreshesSessionAfterRecordingStop` 和 `testPracticeActionsAssemblyRecordsFailureDiagnosticsWhenRecordingStopFails`。三项通过。使用模拟录音文件，没有测试音频解码。
- [专项审查](../../review/rounds/2027-01-02-recover-interrupted-recordings/README.md)记录失败边界，启动检查详见[交接](2027-01-02-docs-development-handoff.md)。未改变权限、同步、导出或 schema。
