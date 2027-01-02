# 阅读词数统计的空间成本与取消

状态：In Progress
自审核状态：Reviewed
类型：refactor
创建日期：2027-01-02
最后更新日期：2027-01-02

## 范围与授权

用户授权分批自主优化、本地聚焦验证与独立复核。基线为 #167 `8284f4901f7c612cdeffe90b648c39b89ca24751`。依据规范 007、012、009 和阅读结构方案。1 MiB 英文单段在优化结构后完整写入约 97–99 ms，其中计词约 91–99 ms。现有 split 按词临时分配，单段处理中缺乏取消检查。直接导入、编辑、换机写入都用相同的 Core 函数。

## 自审核

计词是已有派生值，保留语言前两字符、区分大小写的规则。zh、ja、ko 逐 Unicode 标量统计非空白，其他语言逐 Character 以 isWhitespace 为分隔，分解重音、表情、空白后组合标记、零宽字符、CRLF 及 Unicode 换行不能改义。无 schema 或格式变化，旧值无需迁移。保留无抛错 API，写事务使用可取消入口。优先用无数组的一遍计数。只在证明完全等价、收益明确后对 ASCII 做批量优化，不对非 ASCII 假设空白边界。任何缓冲访问限制在原 UTF-8 范围，尾段按实际长度处理，注意跨段单词。取消应原样抛出并保留原有内容与修订。

## TDD 与专项复核

Core ReadingWordCountTests 以旧逻辑为独立对照，覆盖 ASCII 全部字节对、边界和确定性多语样本，使用可重复的检查点中断长串。先测旧版耗时、进程峰值与取消失败。Data 验证直接导入、更新及文件导入的写库值与事务恢复。使用 `swift test --package-path Packages/LangoTraceCore --jobs 2 --no-parallel --filter ReadingWordCountTests` 和 Data 的 `ReadingStructureBuildTests|LocalExportServiceReadingTests`。完整导入复用 #167 同样本。检查格式、文档与分支集成，合并门禁保留 Build & Test，当前无须新 CI。
