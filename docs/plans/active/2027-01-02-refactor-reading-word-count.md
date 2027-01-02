# 阅读词数统计的空间成本与取消

状态：Implemented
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

## 结果和独立复验

[PR #168](https://github.com/zibuyu2015831/LangoTrace/pull/168) 的代码快照为 `9ed7b2071b863fa3ed39173d9929504c7a0b77ad`。在旧版前后各加一次检查仍无法在长词、中日韩连续文本和混合段中途停止，出现 6 处失败。现有写入路径均在计词前检查取消，ASCII 批量计数每 32 KiB 检查一次，其余路径每 16384 个标量或 Character 检查一次。单个超长组合字符内部仍可能延迟。分词过程不再创建词数组。首版使用 isMultiple 判断间隔使中日韩样本由约 55 增至 99 ms，改用递减计数和直接标量循环后复测约 49 ms。

纯 ASCII 以 8 字节为一组，显式处理小端顺序、前组最后一个字节和剩余尾段。仅在每字节最高位都为零时批量处理，因而加常量时不会跨字节进位。遇到非 ASCII 时按原规则从头遍历，不能截断 Unicode 字素。用完整字节对序列、各字节位置、非 ASCII 尾段、组合符号以及空白边界独立核对。另以固定种子构造 5000 个纯 ASCII 或混合输入，针对 en 和 ko 各自将旧版与新版可取消入口用 swiftc -O 对比，共 10000 项一致。临时对照程序未提交。

- Core 上述命令通过 9 项，默认跳过计时项。另用 `LANGOTRACE_WORD_SAMPLE=en swift test --package-path Packages/LangoTraceCore --jobs 2 --no-parallel --filter ReadingWordCountTests.measure`，分别改为 zh、mixed，单独启动进程。每种样本约 4 MiB，四次去首取中位数。峰值为整个测试进程的 getrusage 最大驻留集。swiftc -O 为独立程序、同输入六次去首取中位数，仅衡量计词函数。
- `LANGOTRACE_READING_BLOCK_SAMPLE=1 swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'ReadingStructureBuildTests|LocalExportServiceReadingTests|ReadingProgressAndFavoriteTests.progressAfterEdit|ReadingProgressAndFavoriteTests.summaryIncludesWordCountFromBody'` 通过 16 项，含直接入库、编辑、文件往返、取消回滚与完整导入样本。五个 Swift 文件通过 SwiftFormat，SwiftLint 报告 10 条长度、参数或换行警告，无错误。

| 样本 | Debug 旧 → 新 | 进程峰值旧 → 新 | 独立优化编译旧 → 新 |
| --- | --- | --- | --- |
| 英文 524288 词 | 389.87 → 6.20 ms | 85.8 → 42.6 MiB | 147.11 → 0.442 ms |
| 中日韩 1183006 个非空白标量 | 54.60 → 48.80 ms | 42.6 → 42.7 MiB | 47.19 → 45.12 ms |
| 混合 566795 词 | 265.68 → 97.37 ms | 84.2 → 42.7 MiB | 103.47 → 92.79 ms |

独立优化编译的合成英文计词约快 333 倍。1 MiB 单段英文 Debug 完整内存库导入从 #167 的 96.68–98.55 ms 降到 6.25 ms。与两轮之前的 214.93 ms 相比约 34 倍。结果不外推到所有语言、设备、文件或整个应用。统计值仍按原规则产生，无历史修订或迁移变化。计词仅解决导入的一步，完整解码、单次哈希、系统切句及索引开销仍在。
