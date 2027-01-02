# 媒体清理的照片与作用域保护

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 依据和目标

从 #174 `634a438c` 独立推进。用户授权小分支、TDD、本地聚焦验证。按存储 workflow 和规范 007、008、009 核对媒体地图与 2026-05-23 媒体备忘录、2026-05-26 录音备忘录。原图是用户主资产，跟读录音是练习证据，清理范围应保守。修复前的通用清理查询把没有音频扩展表的行都视为孤立，容量分支也未区分照片。照片附件 ID 没有外键保护，文件先被删除后无法靠数据库回滚恢复。当前未发现 App 自动调用该清理接口。只用隔离库验证。

## 自审核与验证

- 先用 PhotoImportPipeline 导入测试 JPEG，分别跑默认、限额、定向原图清理及缩略图失效。断言原图文件、元数据、附件关联和展示路径保留，健康缩略图不按缺失音频扩展判孤立。保留可重建缩略图的容量回收和失效清理，清除失效关联。直接删除媒体元数据也不得误删原图。
- 对照 #172–174 的 U+0000 风险，测试带空字符的空间、归属、Provider、端点、指纹和媒体 ID 不触碰前缀对象或暂存目录。批量删除先检查全部 ID。保留正常 TTS 缓存回收和跟读提交失败补偿。
- 不改变 schema、同步或导出，不处理用户主动删除附件。仅允许具备已知清理规则的类型进入普通回收。真实文件与数据库不共用事务，异常退出仍需单独恢复设计。
- 本地验证 `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaCleanupBoundaryTests|PhotoImportPipelineTests|PhotoAttachmentRepositoryTests|MediaArtifactRepositoryTests|LocalMediaArtifactStoreTests|RecordingCommitTests'`。核对媒体地图、规范和交接，运行格式、文档和差异检查。合并主干前保留 Build & Test。

## 实施、对抗检查与验证

代码快照 `82fcc43e1c8e627aa58416db24af3358d2b082f5`。隔离目录下用导入管线生成原图、缩略图和附件，先复现默认和容量清理误删原图。限定类型与派生种类，保留已引用录音保护。只有 TTS 可按缺失音频扩展判为孤立。回收缩略图时清空对应引用。作用域检查先于查询，限定范围不扫全局暂存目录。

额外测试发现，限额清理可能忽略排除失效行的要求，Swift 字符串集合会合并 SQLite 区分的两个媒体编号。已按访问时间和 ID 确定顺序，从最新项倒扣预算，不再按 Swift 字符串去重。删除元数据每批 500 个 ID，所有批次仍在同一事务。1,002 条记录和末尾非法 ID 的用例验证失败不产生部分删除，重试可跨批完成。

聚焦命令在原过滤表达式追加 `|MediaArtifactPhotoMigrationTests`，7 组 72 项通过。未触发全量或 CI。详见[专项检查](../../review/rounds/2027-01-02-media-cleanup-boundaries/README.md)。异常中断时的文件恢复仍需独立设计。
