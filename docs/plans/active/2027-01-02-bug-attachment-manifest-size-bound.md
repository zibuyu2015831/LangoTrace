# 附件 manifest 大小上限

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

- Branch: `fix/attachment-manifest-size-bound`
- Base: `feat/attachment-export-validation`

## 目标与范围

为附件导出包校验增加 manifest 字节上限，避免恢复或导入前因为异常大的清单一次性分配过多内存。默认上限为 1 MiB，可由测试或受控调用方显式传入更小上限。超限应在 JSON 解码前失败。

本切片不改变附件内容上限、不读取数据库、不写入导出目录、不实现 ZIP、加密或导入恢复。

## 方案自审核

- TDD 先行：增加超限清单在解码前失败的测试，并保留正常清单通过测试。
- 使用文件属性先判断大小，再读取 manifest，避免通过 `Data(contentsOf:)` 先分配完整内容。
- 无法读取文件、空上限和非法清单都返回安全的校验错误，不暴露清单正文。
- 聚焦验证：`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactPackageValidatorTests'`。
- 额外验证：SwiftLint、iOS SDK 语法解析、`scripts/check-docs.sh` 和 `git diff --check`。
- 不运行 CI、全量验证或 App 构建，以节省 CI 额度。

## 实施与验证

已为 `MediaArtifactAttachmentPackageValidator` 增加默认 1 MiB manifest 上限。校验先读取文件属性，再以最多 64 KiB 的块读取，达到上限后只再读取一个字节确认是否超限，避免 manifest 增长时无界分配。读取过程支持取消，超限在 JSON 解码前返回 `manifestTooLarge`。

已完成聚焦验证：`swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'MediaArtifactPackageValidatorTests'`，6 项通过。SwiftLint 无错误，iOS SDK 语法解析和 `git diff --check` 已执行。`scripts/check-docs.sh` 将在文档收口后执行。未运行 CI、全量验证或 App 构建。

完成后更新规范 007、媒体实现地图、本地回归手册、专项审查和交接文档。

## 剩余风险

该上限只约束 manifest，不限制附件文件本身或附件数量。后续导入恢复仍需定义总大小、单文件大小、磁盘空间预检和取消清理。
