# 记忆候选来源与本周统计边界

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 自审核

用户授权持续开发。按数据 workflow 复核 007、008、009、ADR-004/005、学习内容实现地图、历史保留备忘录和三条 SQL。异步投影检查归属但不检查空间仍有效，同步桥少了归属条件。点击后写事务只看候选 ID 与空间字段，窗口间删除或换版后仍可创建快照。三个入口改用同一有效来源条件，按候选、当前材料、记录、有效空间的确切关系核对，保持仅正文编辑和分析状态的现有规则。沿用已有候选状态索引，不清理任何记录。仅在来源有效时重复保存仍幂等，来源已失效不能返回成功。软删除卡片的来源仍受唯一索引保护，跳过已删来源，避免触发约束错误或隐式复活，原卡的历史独立于来源。语伴有独立候选表和写入路径，不受影响。保留历史的周期不在本次调整范围，当前替换分析会删除该材料下旧候选，纠正备忘录中的事实。

另查出本周统计只有下界，可能算入换机导入的未来时间。限制为当地周一起至本次读取时刻，保留原到期、已掌握语义。无 schema、隐私、导入格式或同步变更。

## TDD 与风险

先在 Data MemoryItemRepositoryTests 构造删除、换版、关系错配、周一与未来时间，确认读写和统计失败。swift test --package-path Packages/LangoTraceData --jobs 2 --filter 'MemoryItemRepository|LearningContentProjectionReader|GRDBLearningContentRepository'，SwiftFormat、SwiftLint、scripts/check-docs.sh。更重验证交给 CI。风险为历史候选显示范围、重试与时区，需专项审查。

## 对抗复查补充

AI 生成器按位置给出 memory-0 等候选标识，同一材料重复分析时 materialID 不变。即使删除旧行，按二者拼接仍可能重用旧标识，造成旧按钮保存新表达或新表达被标为已加入。先添加实际生成、保存、替换、再保存的连续回归，复用同一位置并修改例句。改为每次分析写入使用独立批次标识，保留批内候选唯一约束。旧快照不改写。重复分析生成的相同文本允许作为不同候选，由用户决定是否保存。

## 结果

先复现七种归属失效、未来时间、软删除的唯一键错误、失效来源返回旧卡、重新分析重用位置标识。复核一次 SQL 轨迹测试因表别名变化失败，恢复原列名后继续保留窄列断言。用落库前后两次读取比较历史卡片，排除时间戳转换舍入差。最终在 America/Los_Angeles 时区运行 Data 过滤器 MemoryItemRepository、LearningContentProjectionReader、GRDBLearningContentRepository、weekBoundary、candidateIdentityAcrossReanalysis、secondGenerationForSameEntry，60 项通过。SwiftFormat 通过，SwiftLint 仅余既有提示。

### 查询计划与成本

本机 Debug、GRDB 内存库，使用一条记录和一个当前材料，每版本一个候选。原查询来自主干 e37b6fe 的 LearningContentProjection.swift，保留原三个绑定值。用 Row.fetchAll 读完同一组返回列，先热身一次再取七次中位数，每次核对只返回一个候选。原计划反复走材料历史索引。改为按记录定位唯一当前版本，测试用 EXPLAIN QUERY PLAN 检查读取和写前复核均使用该索引且无临时排序。若将来改名必须同步修改查询。

| 历史版本数 | 原查询 ms | 新查询 ms |
| --- | ---: | ---: |
| 0 | 0.072 | 0.120 |
| 10 | 0.087 | 0.128 |
| 1000 | 122.082 | 0.263 |

重度历史样本提速约 464 倍，常规小样本增加约 0.04 到 0.05 毫秒。没有测量整页渲染或端到端速度。诊断探针已移除。详见[专项审查](../../review/rounds/2027-01-01-memory-candidate-scope/README.md)。
