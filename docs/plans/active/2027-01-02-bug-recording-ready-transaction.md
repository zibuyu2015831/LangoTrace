# 跟读录音提交与可回放状态

状态：In Progress
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 确认和证据

用户授权独立分支、TDD、对抗检查和本地聚焦测试。基于 #173 `b7d198ca`，按存储 workflow 对照规范 007、008、009、媒体实现地图、练习录音备忘录、录音排障手册和 #172。跟读录音是本地练习证据。现有文件层移动录音后再次按 key 预约，数据库分两个事务标记媒体和录音 ready。中途失败可能暴露仅有一侧 ready 的记录，重复预约也可能偏离刚刚写入的文件。

## 自审核和 TDD

- 用实际 GRDB 内存库测试，保留完整来源会话。预约后模拟第二条状态更新失败或没有匹配行、会话撤销、重复完成和键不一致。先看到失败，再把同一个 artifact 的两处 ready 状态在同一写事务中发布。拒绝空字符、错配的会话、空间、录音、序号或目标句快照。未完成的预约不能当作缓存命中。不得因用户重复操作覆盖已成功的录音。
- 保留原 TTS 接口、文件和数据库的职责。文件移动发生在事务外，原子性只覆盖数据库状态。失败时核对清理边界，不能删除另一操作的成功文件。回滚后允许重试，旧版不完整记录不伪造为可播放。无新表、权限、导出、同步、AI 请求或日志字段。
- 聚焦验证 `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'RecordingCommitTests|MediaArtifactRepositoryTests|GRDBPracticeRepositoryTests|LocalMediaArtifactStoreTests'`。另用隔离文件目录对抗检查，按影响复核录音装配、排障和媒体文档。不触发 CI 或全量构建。合并主干前仍须 Build & Test。
