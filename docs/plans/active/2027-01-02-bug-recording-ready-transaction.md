# 跟读录音提交与可回放状态

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 确认和证据

用户授权独立分支、TDD、对抗检查和本地聚焦测试。基于 #173 `b7d198ca`，按存储 workflow 对照规范 007、008、009、媒体实现地图、练习录音备忘录、录音排障手册和 #172。跟读录音是本地练习证据。改动前文件层移动录音后再次按 key 预约，数据库分两个事务标记媒体和录音 ready。中途失败可能暴露仅有一侧 ready 的记录，重复预约也可能偏离刚刚写入的文件。

## 自审核和 TDD

- 用实际 GRDB 内存库测试，保留完整来源会话。预约后模拟第二条状态更新失败或没有匹配行、会话撤销、重复完成和键不一致。先看到失败，再把同一个 artifact 的两处 ready 状态在同一写事务中发布。拒绝空字符、错配的会话、空间、录音、序号或目标句快照。未完成的预约不能当作缓存命中。不得因用户重复操作覆盖已成功的录音。
- 保留原 TTS 接口、文件和数据库的职责。文件移动发生在事务外，原子性只覆盖数据库状态。失败时核对清理边界，不能删除另一操作的成功文件。回滚后允许重试，旧版不完整记录不伪造为可播放。无新表、权限、导出、同步、AI 请求或日志字段。
- 聚焦验证 `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'RecordingCommitTests|MediaArtifactRepositoryTests|GRDBPracticeRepositoryTests|LocalMediaArtifactStoreTests'`。另用隔离文件目录对抗检查，按影响复核录音装配、排障和媒体文档。不触发 CI 或全量构建。合并主干前仍须 Build & Test。

## 追加自审核

复查录音装配发现，过滤不可播放项后，界面的可播放数不能用于推算下次序号。数据库对同一会话的所有尝试保留唯一序号，包括失效和未完成的尝试。补充本地 macOS 停止录音测试，使用旧会话在第一段录音失效后再次录制。先观察唯一约束失败，再改为从持久化尝试中获取新序号，保留唯一约束防并发覆盖。复测停止失败诊断。

## 实施与验证

代码快照 `28d73e2fda2b45369d689e0b56c9014e0792fee9`。改为按同一预约 ID 提交，媒体和录音在同一写事务标记，失败回滚。只允许本次新预约移动文件，旧预约仅在已经就绪且内容相同的情况下复用。原会话完成证据独立保留。

- 红测复现第二条 UPDATE 中断或不匹配时仅媒体 ready、错误归属、抢占 pending、误删正式文件和长度不符。App 先复现同一会话重录命中序号唯一约束。
- Data 聚焦命令加入 `LocalMediaArtifactFileStoreTests`、`MediaArtifactPlaybackSourceResolverTests`，六组 55 项通过。组合版本 macOS 仅测录音停止后刷新与重录、停止失败诊断两项，均通过。其后仅测试调用换行。组合版本启动证据见[交接](2027-01-02-docs-development-handoff.md)。
- [专项审查](../../review/rounds/2027-01-02-recording-ready-transaction/README.md)覆盖归属、文件补偿、录音完成证据和文档偏差。未改变 schema、同步、权限或日志字段。保留真机验收，未跑 CI。
