# 媒体清理的照片与作用域保护

状态：In Progress
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 依据和目标

从 #174 `634a438c` 独立推进。用户授权小分支、TDD、本地聚焦验证。按存储 workflow 和规范 007、008、009 核对媒体地图与 2026-05-23 媒体备忘录、2026-05-26 录音备忘录。原图是用户主资产，跟读录音是练习证据，清理范围应保守。当前通用清理查询把没有音频扩展表的行都视为孤立，容量分支也未区分照片。照片附件 ID 没有外键保护，文件先被删除后无法靠数据库回滚恢复。当前未发现 App 自动调用该清理接口。只用隔离库验证。

## 自审核与验证

- 先用 PhotoImportPipeline 导入测试 JPEG，分别跑默认、限额、定向原图清理及缩略图失效。断言原图文件、元数据、附件关联和展示路径保留，健康缩略图不按缺失音频扩展判孤立。保留可重建缩略图的容量回收和失效清理，清除失效关联。直接删除媒体元数据也不得误删原图。
- 对照 #172–174 的 U+0000 风险，测试带空字符的空间、归属、Provider、端点、指纹和媒体 ID 不触碰前缀对象或暂存目录。批量删除先检查全部 ID。保留正常 TTS 缓存回收和跟读提交失败补偿。
- 不改变 schema、同步或导出，不处理用户主动删除附件。仅允许具备已知清理规则的类型进入普通回收。真实文件与数据库不共用事务，异常退出仍需单独恢复设计。
- 本地验证 `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaCleanupBoundaryTests|PhotoImportPipelineTests|PhotoAttachmentRepositoryTests|MediaArtifactRepositoryTests|LocalMediaArtifactStoreTests|RecordingCommitTests'`。核对媒体地图、规范和交接，运行格式、文档和差异检查。合并主干前保留 Build & Test。
