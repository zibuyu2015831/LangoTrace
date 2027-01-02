# 合并前附件导出归属与文件核验

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

## 范围与自审核

在 #204 合并前复核 #187、#190、#193 至 #202。照片关系缺少有效记录与原图归属校验，录音关系未核对会话和就绪状态。直接复制时源路径可包含链接，同长度替换后还会按替换内容生成新摘要。按规范 007 和导出备忘录的附件边界，只允许当前空间有效归属，并将数据库声明的长度、摘要用于单次流式复制。保持现有清单格式、目标排他发布和失败清理。没有迁移、UI 或额外授权入口。

先在 Data 的 MediaArtifactAttachmentExporterTests 复现删除、失效、链接与等长替换，再复用暂存器已经使用的按目录打开与分块校验逻辑。正常照片和录音仍需通过导出、暂存、二次验证。验证命令为 `swift test --package-path Packages/LangoTraceData --filter 'MediaArtifactAttachmentExporterTests|MediaArtifactPackage'`、SwiftFormat、SwiftLint、`scripts/check-docs.sh` 与集成 PR Build & Test。数据库取样后仍可能出现并发变更，结果按取样时归属判定，字节不符时整体失败。无真实数据迁移，无法由此保证整库恢复。

## 验证结果

新增用例先复现删除和归属问题、链接文件及等长替换共 6 处失败断言。修复后另测仅删除会话且保留照片，Data 扩展聚焦运行报告 346 项，其中 333 项通过，13 个性能用例按需跳过。最终远端构建与测试以 [#204](https://github.com/zibuyu2015831/LangoTrace/pull/204) 最新检查为准。见[专项审查](../../review/rounds/2027-01-02-attachment-export-ownership/README.md)。
