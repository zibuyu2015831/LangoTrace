# 2027-01-02 开发交接与手动检查入口

状态：Implemented
自审核状态：Reviewed
类型：docs
创建日期：2027-01-02
最后更新日期：2027-01-02

## 交接范围

本文件按时间区分最新核对结果与此前的检查记录。它用于用户手动检查，不替代各功能方案、spec、ADR 或 CI 合并纪律。

## 当前暂停点（2027-01-02）

- 当前分支：`perf/attachment-export-streaming-manifest`
- 当前 HEAD 以交接时执行 `git rev-parse HEAD` 为准。本轮附件包校验代码快照为 `6b2dc37a`，manifest 大小上限代码快照为 `55790c85`，附件包总大小上限代码快照为 `6411e5a7`，单文件大小上限代码快照为 `843bf595`，导出目标目录保护代码快照为 `b2b835aa`，导出 manifest 上限代码快照为 `777db9fe`，磁盘空间预检代码快照为 `642cd5cc`，manifest 分块编码代码快照为 `9132e3c7`，之后的提交只更新交接与审查记录。
- 工作树：干净，已推送到远端。
- 当前 PR：[ #201 Stream attachment export manifest](https://github.com/zibuyu2015831/LangoTrace/pull/201)，基于 #200，状态为 open、mergeable，尚无远端检查结果。
- 远端开放 PR：45 个。没有本轮手动触发 CI。
- 本轮本地验证：Data 聚焦测试 16 项通过，SwiftLint、iOS SDK 语法解析、`scripts/check-docs.sh` 和 `git diff --check` 通过。
- 本轮没有运行全量验证、App 构建或远端 `Build & Test`。这属于节省 CI 额度的有意选择，不代表三端构建已经复验。

## 恢复开发后的增量

保留下方已启动验证的 31 项组合，供手工检查。#183 的增量组合在另一个本地工作树 `worktrees/learning-scope`，分支 `verify/learning-scope`，仅本地。#184 的代码和聚焦测试在 `fix/memory-snapshot-boundaries`，#185 在 `fix/reading-library-space-scope`，#186 在 `fix/dictionary-lookup-space-scope`，#187 在 `fix/photo-attachment-space-scope`，#188 在 `fix/media-artifact-space-scope`，#189 在 `fix/reading-explanation-cache-space-scope`，#190 在 `fix/practice-session-space-scope`，#191 在 `fix/pending-recording-space-scope`，#192 在 `fix/pending-recording-recovery-scope`，#193 在 `feat/attachment-export-foundation`，#194 在 `feat/attachment-export-validation`，#195 在 `fix/attachment-manifest-size-bound`，#196 在 `fix/attachment-package-total-size-bound`，#197 在 `fix/attachment-package-file-size-bound`，#198 在 `fix/attachment-export-destination-atomicity`，#199 在 `fix/attachment-export-manifest-bound`，#200 在 `fix/attachment-export-disk-preflight`，#201 在当前主工作树 `perf/attachment-export-streaming-manifest`。远端开放 PR 共 45 个。组合工作树仍是 `worktrees/local-integration` 的 26 项版本。#183、#184、#185、#186、#187、#188、#189、#190、#191、#192、#193、#194、#195、#196、#197、#198、#199、#200 和 #201 采用本地单包聚焦验证。新增 PR 均以功能分支为基底，只做本机聚焦验证。

| PR | 代码快照 | 变更与验证 |
| --- | --- | --- |
| [#183](https://github.com/zibuyu2015831/LangoTrace/pull/183) → #182 | `9d2a21ac` | [学习列表和进度](2027-01-02-bug-learning-projection-scope.md)过滤失效空间、跨材料句子引用和异常标识。Data 101 项通过，1 项按需跳过。独立组合 `22ca8fd3` 已做静态检查，未重新启动 App。 |
| [#184](https://github.com/zibuyu2015831/LangoTrace/pull/184) → #183 | `ede5555f` | [记忆快照和复习边界](2027-01-02-bug-memory-snapshot-boundaries.md)过滤失效空间、异常分页标识、跨空间来源和过期卡片写回。Data 136 项通过，5 项按需跳过。未构建 App。 |
| [#185](https://github.com/zibuyu2015831/LangoTrace/pull/185) → #184 | `d85d72f0` | [阅读库空间边界](2027-01-02-bug-reading-library-space-scope.md)统一过滤失效空间、异常标识和跨空间正文。阅读聚焦 70 项通过。未构建 App。 |
| [#186](https://github.com/zibuyu2015831/LangoTrace/pull/186) → #185 | `a9476ce0` | [字典查询事件空间边界](2027-01-02-bug-dictionary-lookup-space-scope.md)拒绝缺失或已删除空间的事件写入，隐藏失效空间的分析读取。Data 聚焦 8 项通过，SwiftFormat、SwiftLint、iOS SDK 语法解析和 `check-docs` 通过。未构建 App。 |
| [#187](https://github.com/zibuyu2015831/LangoTrace/pull/187) → #186 | `346da099` | [照片附件空间边界](2027-01-02-bug-photo-attachment-space-scope.md)核对 entry、空间和原图归属，过滤失效读取，并阻止照片导入绕过仓储写入。Data 聚焦 16 项通过，SwiftFormat、SwiftLint、iOS SDK 语法解析和 `check-docs` 通过。未构建 App。 |
| [#188](https://github.com/zibuyu2015831/LangoTrace/pull/188) → #187 | `e4668855` | [媒体派生资产空间边界](2027-01-02-bug-media-artifact-space-scope.md)过滤失效空间的 TTS 缓存命中、reservation、ready 标记、清理候选、批量失效和按 ID maintenance。Data 聚焦 38 项通过，SwiftFormat、SwiftLint、iOS SDK 语法解析和 `check-docs` 通过。未构建 App。 |
| [#189](https://github.com/zibuyu2015831/LangoTrace/pull/189) → #188 | `2424566d` | [阅读解释缓存空间边界](2027-01-02-bug-reading-explanation-cache-space-scope.md)核对文档和有效空间，隐藏失效缓存并阻止绕过写入。Data 聚焦 37 项通过，SwiftFormat、SwiftLint、iOS SDK 语法解析和 `check-docs` 通过。未构建 App。 |
| [#190](https://github.com/zibuyu2015831/LangoTrace/pull/190) → #189 | `c00b1225` | [练习会话空间边界](2027-01-02-bug-practice-session-space-scope.md)核对会话、录音准备、听写和回译作答的有效空间，隐藏已删除空间投影并保留条目删除后的会话快照。Data 聚焦 33 项通过，SwiftLint、iOS SDK 语法解析和 `check-docs` 通过。未构建 App。 |
| [#191](https://github.com/zibuyu2015831/LangoTrace/pull/191) → #190 | `6fd4c20c` | [pending 录音清理空间边界](2027-01-02-bug-pending-recording-space-scope.md)只保留有效空间且会话未软删除的 pending 录音暂存保护，避免失效预约阻止孤立 staging 文件回收。Data 聚焦 34 项通过，SwiftLint、iOS SDK 语法解析和 `check-docs` 通过。未构建 App。 |
| [#196](https://github.com/zibuyu2015831/LangoTrace/pull/196) → #195 | `6411e5a7` | [附件包总大小上限](2027-01-02-bug-attachment-package-total-size-bound.md)支持调用方传入总字节数上限，使用溢出安全累加，在读取附件前拒绝超大包。Data 聚焦 10 项通过，SwiftLint、iOS SDK 语法解析、`check-docs` 和 `git diff --check` 通过。未构建 App，未触发 CI。 |
| [#197](https://github.com/zibuyu2015831/LangoTrace/pull/197) → #196 | `843bf595` | [附件包单文件大小上限](2027-01-02-bug-attachment-package-file-size-bound.md)支持调用方传入单文件字节数上限，在打开附件前拒绝 manifest 声明的超限文件。Data 聚焦 11 项通过，SwiftLint、iOS SDK 语法解析、`check-docs` 和 `git diff --check` 通过。未构建 App，未触发 CI。 |
| [#198](https://github.com/zibuyu2015831/LangoTrace/pull/198) → #197 | `b2b835aa` | [附件导出目标目录原子性](2027-01-02-bug-attachment-export-destination-atomicity.md)拒绝覆盖已有目标目录，并在失败时清理本轮创建的整个目录。Data 聚焦 12 项通过，SwiftLint、iOS SDK 语法解析、`check-docs` 和 `git diff --check` 通过。未构建 App，未触发 CI。 |
| [#199](https://github.com/zibuyu2015831/LangoTrace/pull/199) → #198 | `777db9fe` | [附件导出 manifest 大小上限](2027-01-02-bug-attachment-export-manifest-bound.md)默认限制编码后的 manifest 为 1 MiB，支持调整并拒绝非正配置，失败时清理目标目录。Data 聚焦 14 项通过，SwiftLint、iOS SDK 语法解析、`check-docs` 和 `git diff --check` 通过。未构建 App，未触发 CI。 |
| [#200](https://github.com/zibuyu2015831/LangoTrace/pull/200) → #199 | `642cd5cc` | [附件导出磁盘空间预检](2027-01-02-bug-attachment-export-disk-preflight.md)在复制前按附件总量和 manifest 上限检查目标卷容量，支持注入容量读取器，低空间或未知容量提前失败。Data 聚焦 16 项通过，SwiftLint、iOS SDK 语法解析、`check-docs` 和 `git diff --check` 通过。未构建 App，未触发 CI。 |
| [#201](https://github.com/zibuyu2015831/LangoTrace/pull/201) → #200 | `9132e3c7` | [附件导出 manifest 流式编码](2027-01-02-refactor-attachment-export-streaming-manifest.md)将 manifest 改为分块写入 `.partial` 文件，逐块检查取消和大小上限，成功后原子移动。Data 聚焦 16 项通过，SwiftLint、iOS SDK 语法解析、`check-docs` 和 `git diff --check` 通过。未构建 App，未触发 CI。 |
| [#195](https://github.com/zibuyu2015831/LangoTrace/pull/195) → #194 | `55790c85` | [附件 manifest 大小上限](2027-01-02-bug-attachment-manifest-size-bound.md)在 JSON 解码前按分块上限读取 manifest，默认限制为 1 MiB，支持取消，避免异常大清单无界分配。Data 聚焦 9 项通过，SwiftLint、iOS SDK 语法解析、`check-docs` 和 `git diff --check` 通过。未构建 App，未触发 CI。 |
| [#194](https://github.com/zibuyu2015831/LangoTrace/pull/194) → #193 | `6b2dc37a` | [附件导出包校验](2027-01-02-feature-attachment-export-validation.md)在恢复或导入前只读校验 manifest 版本、空间、路径、重复项、普通文件、字节数和 SHA-256，并拒绝不安全 artifact ID。Data 聚焦 8 项通过，SwiftLint、iOS SDK 语法解析、`check-docs` 和 `git diff --check` 通过。未构建 App，未触发 CI。 |
| [#193](https://github.com/zibuyu2015831/LangoTrace/pull/193) → #192 | `877f1d5f` | [附件导出基础](2027-01-02-feature-attachment-export-foundation.md)筛选当前有效空间的照片原图和练习录音，排除缩略图与 TTS，生成 SHA-256 manifest，并在失败时清理本次写入。Data 聚焦 9 项通过，SwiftLint、iOS SDK 语法解析、`check-docs` 和 `git diff --check` 通过。未构建 App，未触发 CI。 |
| [#192](https://github.com/zibuyu2015831/LangoTrace/pull/192) → #191 | `f005fa09` | [pending 录音恢复资格](2027-01-02-bug-pending-recording-recovery-scope.md)让暂存保护复用恢复器的 entry、current material、会话和空间校验，删除记录或旧材料后允许回收不可恢复预约。Data 聚焦 35 项通过，SwiftLint、iOS SDK 语法解析和 `check-docs` 通过。未构建 App。 |

增量手检时在另一个窗口删除正在查看的语言空间，刷新后检查列表、已加入标记、练习候选、练习会话及进度。旧材料对应的已保存卡片仍应可在有效空间查看。

## 交接时的手动检查入口（26 项组合，2027-01-02，新加坡时间）

交接时远端 main 为 `3fdd4547`。以下 26 个 PR 均未合并。**手工检查这 26 项功能请用仓库内的 `worktrees/local-integration`**，分支为仅本地的 `verify/local-integration`。当时主工作树 `perf/learning-analysis-child-indexes` 包含从 #159 起、经 #176 → #179 → #180 → #181 → #182 的阅读与数据分支链，不含生成风格链（#156、#161、#177、#178）和独立日志分支 #158。表内为审查用代码或分支快照，后续纯文档提交不改变验证范围。

| PR | 审查快照 | 工作内容和验证范围 |
| --- | --- | --- |
| [#156](https://github.com/zibuyu2015831/LangoTrace/pull/156) → main | `1fd37827` | 按语言空间选择自然表达或简单入门。修复重复注入参数后 [CI 通过](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53237374119) |
| [#161](https://github.com/zibuyu2015831/LangoTrace/pull/161) → #156 | `d7c1fc5e` | 保存失败保留上次选择、旧读取不能覆盖新选择、八种语言和辅助功能。UI 聚焦 38 项通过，堆叠分支未跑 CI |
| [#177](https://github.com/zibuyu2015831/LangoTrace/pull/177) → #161 | `37272c15` | 增加「日常口语」「正式书面」，四种内置风格统一目录、预览和请求。AI 43 项、UI 38 项、macOS App 2 项通过。 |
| [#178](https://github.com/zibuyu2015831/LangoTrace/pull/178) → #177 | `5ce4f767` | 拦截与取消沿用本次生成风格，拒绝写入未知 ID。UI 39 项、macOS App 3 项通过，与 #177 有重叠。 |
| [#158](https://github.com/zibuyu2015831/LangoTrace/pull/158) → main | `f1c845bc` | 生成、分析与语音会话公开日志脱敏。[CI 通过](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53236953525)。旧日志未回溯处理 |
| [#159](https://github.com/zibuyu2015831/LangoTrace/pull/159) → main | `b2a7aa8e` | 阅读资料、结构和续读位置换机迁移。聚焦通过 Core 8、Data 92（另跳过 3 个性能样本）、UI 21。[CI 通过](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53237026104) |
| [#160](https://github.com/zibuyu2015831/LangoTrace/pull/160) → #159 | `58dc3d29` | v41 索引、复用写入语句与取消回滚。含基准 39 项通过，另复核 32 项，套件有重叠。堆叠分支未跑 CI |
| [#162](https://github.com/zibuyu2015831/LangoTrace/pull/162) → #160 | `ee772650` | [阅读导出](2027-01-02-refactor-portable-reading-cursor.md)按需读取正文，逐块响应取消。 |
| [#163](https://github.com/zibuyu2015831/LangoTrace/pull/163) → #162 | `c361ca25` | [文件上限](2027-01-02-refactor-bounded-file-export.md)将 32 MiB 预算传到数据层，明显超限提前拒绝。 |
| [#164](https://github.com/zibuyu2015831/LangoTrace/pull/164) → #163 | `5528d150` | [文本与标识符](2027-01-02-bug-portable-text-integrity.md)拒绝内嵌空字符，防止截断与误删。Data 149 项通过，5 项跳过。 |
| [#165](https://github.com/zibuyu2015831/LangoTrace/pull/165) → #164 | `22581c29` | [导入校验](2027-01-02-refactor-portable-import-validation.md)逐项编码并支持排序取消。Core 9 项、Data 66 项通过，另跳过 6 个按需样本。 |
| [#166](https://github.com/zibuyu2015831/LangoTrace/pull/166) → #165 | `f884b05d` | [文件处理取消](2027-01-02-feature-transfer-cancellation.md)支持处理中取消、等待事务结果和重试。UI 35 项（含文案与窗口测试）和 Data 6 项通过。 |
| [#167](https://github.com/zibuyu2015831/LangoTrace/pull/167) → #166 | `268944b5` | [按段构建阅读结构](2027-01-02-refactor-stream-reading-blocks.md)，分段时可取消。Core 25、Data 17、UI 4 项通过，另跳过 3 个基准。 |
| [#168](https://github.com/zibuyu2015831/LangoTrace/pull/168) → #167 | `9ed7b207` | [计词与取消](2027-01-02-refactor-reading-word-count.md)，不再为每个词创建切片。Core 9 项、Data 16 项通过，另以三个样本独立测量计词。 |
| [#169](https://github.com/zibuyu2015831/LangoTrace/pull/169) → #168 | `0c81c073` | [分批读取](2027-01-02-feature-stream-package-input.md)支持提前拒绝和一次性确认。Data 65 项通过，5 项按需样本跳过，另测四种文件样本。 |
| [#170](https://github.com/zibuyu2015831/LangoTrace/pull/170) → #169 | `b59d6a97` | [三端文件选择器接入](2027-01-02-feature-stream-file-selection.md)按需读取，返回或失败后关闭文件。UI 37 项、macOS App 装配 4 项通过。 |
| [#171](https://github.com/zibuyu2015831/LangoTrace/pull/171) → #170 | `5b18d2fa` | [短记录准备](2027-01-02-refactor-import-short-records.md)减少空表查询，复用同宽语句。Data 74 项通过，6 项按需样本跳过，另有独立基准。 |
| [#172](https://github.com/zibuyu2015831/LangoTrace/pull/172) → #171 | `62b7df2d` | [练习文本完整性](2027-01-02-bug-practice-text-integrity.md)防止作答截断、进度和录音误关联。Data 33 项、UI 失败与重试 4 项通过。 |
| [#173](https://github.com/zibuyu2015831/LangoTrace/pull/173) → #172 | `f006832a` | [语伴文本与历史完整性](2027-01-02-bug-companion-text-integrity.md)防误删、部分写入和过期回复，核对候选来源。Data 65 项通过。 |
| [#174](https://github.com/zibuyu2015831/LangoTrace/pull/174) → #173 | `28d73e2f` | [跟读录音](2027-01-02-bug-recording-ready-transaction.md)同步提交两处就绪状态，处理重复提交、失败补偿和失效后重录。Data 55 项、macOS App 2 项通过。 |
| [#175](https://github.com/zibuyu2015831/LangoTrace/pull/175) → #174 | `82fcc43e` | [媒体清理保护](2027-01-02-bug-media-cleanup-boundaries.md)保留原图，修复缩略图回退、异常筛选和容量计算。Data 72 项通过，与 #174 部分重叠。 |
| [#176](https://github.com/zibuyu2015831/LangoTrace/pull/176) → #175 | `585dd8c6` | [中断录音恢复](2027-01-02-bug-recover-interrupted-recordings.md)在重新打开练习时恢复可验证的旧预约，保护暂存录音。Data 70 项、macOS App 3 项通过。 |
| [#179](https://github.com/zibuyu2015831/LangoTrace/pull/179) → #176 | `3943fdea` | [空间、搜索与偏好](2027-01-02-bug-space-and-preset-integrity.md)拒绝按异常前缀读写，阻止旧窗口改写已删除空间的偏好。Core 12 项、Data 60 项通过，跳过 3 个基准。 |
| [#180](https://github.com/zibuyu2015831/LangoTrace/pull/180) → #179 | `716ae619` | [学习材料迟到响应](2027-01-02-bug-learning-result-ownership.md)阻止已取消、重复、原文已变或目标失效的响应覆盖材料。Data 38 项、macOS App 5 项通过，部分与 #178 重叠。 |
| [#181](https://github.com/zibuyu2015831/LangoTrace/pull/181) → #180 | `bded9a0f` | [材料与候选完整性](2027-01-02-bug-learning-content-integrity.md)拒绝截断、重复编号与跨材料引用，重新分析保留原修改说明。AI 21 项、Data 76 项通过。 |
| [#182](https://github.com/zibuyu2015831/LangoTrace/pull/182) → #181 | `98db2189` | [重新分析索引](2027-01-02-refactor-learning-analysis-indexes.md)在 v42 消除候选清理与句子外键检查的整表扫描。Data 146 项通过，10 项按需样本跳过，另测基准 2 项。macOS App 6 项通过。各组有重叠。 |

- 审查顺序为 #156 → #161 → #177 → #178，#158 独立，#159 → #160 → #162 → #163 → #164 → #165 → #166 → #167 → #168 → #169 → #170 → #171 → #172 → #173 → #174 → #175 → #176 → #179 → #180 → #181 → #182。#156、#158、#159 对应的 Build & Test 已通过。其余二十三项以功能分支为基底，采用本地聚焦验证。保留人工检查，合并前复核各层目标、差异、提交历史及最终面向 main 的 Build & Test。
- `worktrees/prompt-preset-selector` 对应 #178，`worktrees/speech-log-sanitization` 对应 #158。原 App 日志分支已包含在 #158，诊断类别工作树和 main 同提交，无需另开 PR。

### 最新组合与验证范围

二十六项组合代码快照 `f04385ce4b773d47da55bec96b5419d1ec341be6`。手动检查请打开 `worktrees/local-integration/LangoTrace.xcodeproj`，Mac 选择 `LangoTrace-macOS`。XcodeGen 再生成无差异，组合分支未推送。相对 main 变更的 110 个 Swift 文件通过 SwiftFormat，SwiftLint 117 条警告，无错误。用 iOS SDK 对 #181 和 #182 生产文件做语法解析，未构建 iOS。两项均在本机验证，未新增 CI。

macOS arm64 Debug 使用独立标识并关闭签名。取消和失效响应、风格预览及拦截、操作摘要和文件交换装配共 6 项通过。系统仍有 `com.apple.linkd.autoShortcut` 连接日志。空库、模拟 v40 双空间升级至 v42、同库重启均出现可见窗口。两轮检查均保留当前空间、两个空间、测试记录、「简单入门」偏好、10 句、10 个记忆候选、6 个练习候选和 6 条仍有关联和快照的练习会话。v41、v42 迁移和对应索引存在，SQLite quick_check 正常，外键无异常。已清理临时构建、启动工具和隔离库。未使用真实用户库，未验证签名沙盒或实际交互。

完整仓储重新分析写入在 3,000 和 12,000 份材料的合成内存库中分别约快 29.5 倍和 112.4 倍。新增索引占用分别约 1.53 和 6.54 MiB。测量不含网络、模型推理或 UI，不能推断整款应用提速。详见[迁移专项复核](../../review/rounds/2027-01-02-learning-analysis-indexes/README.md)。

### #181 阶段记录

二十五项组合代码快照 `1238f85ab27ab40bfb33b791712270cd66a046e3`。另测含四种风格的 AI 25 项通过，与 #181 的 21 项重叠。108 个 Swift 文件格式通过，SwiftLint 115 条警告，无错误。未单独构建 App，随 #182 统一验证。详见[材料完整性专项复核](../../review/rounds/2027-01-02-learning-content-integrity/README.md)。

### #180 阶段记录

二十四项组合代码快照 `262b92d6cf29eccb93c051485f31299003e52404`。相对 main 改动的 105 个 Swift 文件通过 SwiftFormat，SwiftLint 有 115 条警告，无错误。XcodeGen 再生成无差异。用 iOS SDK 对 #179 和 #180 的生产代码做语法解析，未进行 iOS 构建。工程入口是组合工作树内的 `LangoTrace.xcodeproj`，Mac 选择 `LangoTrace-macOS`。未推送组合分支，未新增 CI。

macOS arm64 Debug 未签名构建，独立应用标识。一次新增异步测试漏处理抛错，修正后增量构建，取消前置检查、错误分类、请求预览、非法预设拦截和操作落库共 5 项通过。系统仍有 `com.apple.linkd.autoShortcut` 连接日志。隔离空库、模拟 v40 双空间升级、重启均检测到可见窗口。v41 迁移和索引存在，SQLite quick_check 正常，外键无异常。升级和重启均保留两个空间、当前空间、记录和「日常口语」偏好。已清理临时构建、启动工具与隔离库。使用了内存库、合成数据和受控事件顺序，未验证真实网络、用户历史库、签名沙盒和多窗口实际点击。详见[事务一致性专项复核](../../review/rounds/2027-01-02-learning-result-ownership/README.md)。

### #179 阶段记录

二十三项组合代码快照 `2aeeed914714cef48d9e942d49a2d8832ae96aad`。103 个变更 Swift 文件格式通过，SwiftLint 104 条警告，无错误。另重跑的 10 项与本阶段 Data 结果重叠。使用 SQL 直接构造带空字符的预设，验证读取失败和重选恢复。此阶段未单独构建 App，后续与 #180 一起构建。详见[空间和偏好专项复核](../../review/rounds/2027-01-02-space-and-preset-integrity/README.md)。

### #178 阶段记录

二十二项组合代码快照 `ba2ad0b96467c6b922d398f39449e51bea3feaeb`。相对 main 改动的 96 个 Swift 文件通过 SwiftFormat，SwiftLint 104 条警告，无错误。XcodeGen 再生成无差异。用 iOS SDK 解析 #178 生产代码，未构建 iOS。已移除本次临时构建、启动检查工具和测试库。手动运行请在组合工作树打开 `LangoTrace.xcodeproj` 并选择 `LangoTrace-macOS`。日常检查只在本机运行聚焦测试，本轮未新增 CI。

macOS arm64 Debug 使用独立应用标识、未签名。两项预览与非法风格测试和一项操作落库测试通过。测试包括超长拦截、取消、未选风格、分析、非法值和跨任务 ID。运行中换风格再取消的时序在 UI 包中验证。历史操作的风格不能反推。系统仍有 `com.apple.linkd.autoShortcut` 连接日志。隔离空库、模拟 v40 双空间升级、同库重启三次均出现 900 × 450 可见窗口。SQLite quick_check 正常，v41 索引与迁移标识存在，升级和重启均保留当前空间、两个空间、测试记录和「正式书面」偏好，外键检查无异常。没有用真实用户库，未测试签名沙盒、iOS 启动和真实模型。

### #177 阶段记录

二十一项组合代码快照 `968929fea560c8f08ae8556064b3bf0859f12a2a`。在 `1d6194166add9196f867a7890d277878dddb0dd5` 验证 macOS 请求预览、未登记风格拒绝、空库启动、模拟升级和重启，之后仅改测试和文档。92 个 Swift 文件格式通过，SwiftLint 103 条警告，无错误。AI 用模拟 HTTP 验证输出元数据和请求内容，另比对英文文档和实际渲染。UI 覆盖八种语言、选择、保存失败和预览。#178 另外覆盖早期拦截和取消。

### #176 阶段记录

二十项组合代码快照 `6c3e76762332d75995f1de8699bf3d89f8fc8866`。相对 main 改动的 86 个 Swift 文件通过 SwiftFormat，SwiftLint 有 100 条警告，无错误。用 iOS SDK 解析 #176 生产代码，未构建 iOS。录音恢复范围和异常场景见[专项审查](../../review/rounds/2027-01-02-recover-interrupted-recordings/README.md)。

macOS arm64 Debug 独立标识、未签名。录音停止、失败诊断、重开恢复三项 App 测试通过，使用模拟引擎和合成数据。系统仍有 `com.apple.linkd.autoShortcut` 连接日志。隔离空库、模拟 v40 双空间升级、重启均出现可见窗口。SQLite quick_check 正常，v41 迁移及索引存在，升级及重启均保留当前空间、两个空间、测试记录和生成偏好，无外键异常。已清理临时构建和库。本轮未触发 CI。

### #175 阶段记录

十九项组合代码快照 `f11bb315b308ebc291695ee3c34213009d0c61e4`。相对 main 改动的 83 个 Swift 文件通过 SwiftFormat，SwiftLint 98 条警告，无错误。#175 仅改数据层和测试，已用 iOS SDK 做生产文件语法解析，未重复构建 App。最近 macOS 启动证据覆盖前十八项。使用隔离 JPEG 和内存库验证清理，未对用户库运行清理，也未接入自动清理。详见[专项复核](../../review/rounds/2027-01-02-media-cleanup-boundaries/README.md)。

### #174 阶段记录

十八项组合代码快照 `8f3218a7d5b9614ac13ccc02e4fba80a5351f928`。相对 main 改动的 81 个 Swift 文件通过 SwiftFormat。SwiftLint 96 条警告，无错误。用 iOS SDK 对 #174 生产文件做语法解析。录音提交的失败注入、文件冲突、归属及剩余风险见[专项复核](../../review/rounds/2027-01-02-recording-ready-transaction/README.md)。

macOS arm64 Debug 独立标识、未签名。组合 `0f8dde804f894fbc15bde9caa154f8b3490c6227` 通过停止后刷新与重录、停止失败诊断两项 App 测试，之后仅调整测试换行。系统仍有 `com.apple.linkd.autoShortcut` 连接错误。空库、模拟 v40 双空间升级和同库重启均观察到可见窗口，SQLite quick_check 正常，v41 迁移及索引存在。升级及重启保留当前空间、两空间、测试记录和生成偏好，未见外键错误。已清理隔离库和构建目录。本轮未运行 CI，未用真实用户库、麦克风或 iOS 设备。

### #173 阶段记录

十七项组合代码快照 `d5b717a9c3d45bf95dcb056d7cb67574372cc9bf`。相对 main 改动的 73 个 Swift 文件通过 SwiftFormat，SwiftLint 84 条警告，无错误。用 iOS SDK 对 #171 至 #173 生产文件做了语法解析，未做 iOS 构建或真机点击。练习和语伴的存储检查范围见[专项复核](../../review/rounds/2027-01-02-practice-companion-integrity/README.md)。

macOS arm64 Debug 的独立标识、未签名构建成功。11 项应用测试通过，覆盖文件交换、练习装配、语伴历史与请求边界。运行测试时系统记录 `com.apple.linkd.autoShortcut` 连接错误，之前两个组合版本也有该日志，未阻止测试完成。按下方隔离库方法检查空库、模拟 v40 双空间升级和重启，三次均有可见窗口。SQLite quick_check、v41 索引和迁移标识正常，升级与重启均保留当前空间、两个语言空间、测试记录和生成偏好，外键检查无异常。已清理临时构建和测试库，未改用户库。签名环境、系统文件面板、真实历史库和 VoiceOver 待人工验收。

### #172 阶段记录

十六项组合代码快照 `87800c24915d8852f1b258c0eb73cdb557e35036`。#172 复核练习仓储和进度查询。UI 四项用现有测试构建和模拟保存失败动作复测，未做真机点击。本轮未重新构建 App，最近启动证据覆盖前十四项。历史上已被截断的内容无法还原。

### #171 阶段记录

十五项组合代码快照 `729ff9e2283c179c563736fe274d5f62fea66160`。#171 只改 Data，复核了冲突、写入回滚和文本边界。2 万条逆序短记录的分批文件准备从 150.53 降至 132.68 ms，峰值 59.3 MiB。相同优化下整包读取为 121.62 ms、72.5 MiB。分批读取仍有额外扫描成本。此次未重复构建 App，最近启动证据覆盖前十四项。

### #170 阶段记录

十四项组合代码快照 `f9d9db8d10acca5290129fabdd137a5dec597f28`。逐一确认 14 个分支的代码均已包含。macOS arm64 Debug 独立标识、未签名构建成功。只执行了四个文件交换装配用例，均通过。两种换机模式都在预览后删除测试文件，确认时仍能导入原始记录及相应复习状态。真实文件选择器和签名访问权限还需手工验收。

按下方隔离库方法，空库、模拟 v40 双空间升级和重启都出现可见窗口，SQLite quick_check、v41 索引和迁移记录正确。升级和重启后检查当前空间、空间数、测试记录、生成风格与外键均正常。清理本次临时应用和测试库，保留仓库内本地日志。相对 main 的 61 个 Swift 文件通过 SwiftFormat，SwiftLint 77 条警告，无错误。用 iOS SDK 解析新增两层的生产文件，未进行 iOS 构建、真机或 VoiceOver 验收。见[专项复核](../../review/rounds/2027-01-02-stream-file-selection/README.md)。

### #169 阶段记录

十三项组合代码快照 `1d13e5ef3fefe096e30b3a4408b906c12e1aef3e`。#169 只添加 Data 入口，尚未切换系统文件面板。约 30 MiB 正文的合成长文预览准备，进程峰值从 235.5 MiB 降到 114.4 MiB，时间约 70 ms。2 万短记录从 141 ms 增至 151 ms。未重复构建 App。

### #168 阶段记录

十二项组合代码快照 `f3601f73391d7b9ed0b78fcd1f43e9a240ff75c0`。已逐一确认上表 12 个分支的代码都在组合提交内。macOS arm64 Debug 单项装配测试 `AppEnvironmentBootstrapTests/testPortableTransferActionsShareCurrentDatabaseAndRespectConfirmedSpace` 通过。按下方隔离库方法用独立应用标识和未签名构建，空库、模拟 v40 双空间升级、同库重启均检测到前台进程的可见窗口。SQLite quick_check、v41 索引与迁移标识通过，升级和重启两次检查的外键无异常，空间数、当前空间、测试记录与简单入门偏好均保留。已清理临时应用和测试库。55 个改动 Swift 文件通过格式检查，SwiftLint 77 条警告，无错误。真实历史数据、签名、VoiceOver、原生文件面板与 iOS/iPadOS 启动仍未实测。

同样的 1 MiB 单段英文在 Debug 内存库完整导入约 6.25 ms，相比两轮前的 214.93 ms 约快 34 倍。独立优化编译的 4 MiB 英文计词从 147.11 ms 降到 0.442 ms，混合语言只从 103.47 ms 降到 92.79 ms。不能推断应用整体提升 100 倍。

### #166 与 #167 阶段记录

十一项组合代码快照 `1030d40fe6befae9bb29358f218f5686473344d0` 包含 #167。1 MiB 英文单段的 Debug 内存库导入从约 215 ms 降到 97–99 ms。当时单段计词仍是主要开销。新增代码以本地聚焦单测验证，当时首屏启动证据只覆盖前九项。

十项组合代码快照为 `a6d133269fae3d1487df373ad0693085fae2d950`。#166 增加了文件处理取消控件和八种语言反馈。本地核对了组合版本的文件交换目录、翻译和文档。用真实 GRDB 内存库测试了提交前取消时回滚、提交后取消仍返回成功。后续测试提交 `87d57ee0` 在 macOS 测试窗口触发导出、投递 Esc 并验证取消后入口恢复。iOS 侧只做语法解析。尚未在十项组合上重跑 App 启动、原生文件选择器和 VoiceOver。

### 前九项的组合启动与装配检查

本地集成代码快照 `f8ac9cd35f5bb023dfb73c194113448b43fd78eb` 覆盖 #156 至 #165 中上表列出的九项。XcodeGen 后以 macOS arm64 Debug、两个并发任务、独立 bundle ID、关闭签名与覆盖率执行 `LangoTraceAppTests/AppEnvironmentBootstrapTests/testPortableTransferActionsShareCurrentDatabaseAndRespectConfirmedSpace`，1 项通过。与 main 相比的 47 个 Swift 文件通过 SwiftFormat，SwiftLint 输出 74 条警告，无错误。未运行全量验证。

在仓库内隔离 HOME 与 CFFIXED_USER_HOME，用 NSWorkspace 前台启动，按进程 ID 检查屏幕上的普通窗口。首次探测脚本轮询过早结束，改用定时轮询并换全新隔离目录重做。空库、模拟 v40 双空间升级、同库重启均出现可见窗口。三次 SQLite quick_check 通过，v41 索引和迁移记录存在。模拟方法是在新库中移除 v41 唯一新增的索引及迁移记录，写入两空间、当前空间、测试记录和简单入门偏好。升级和再启动都保留这些值，外键检查无异常。已清理临时应用与隔离库。真实历史库、签名沙盒、iPhone 和 iPad 启动、点击及真实文件面板仍需人工检查。

### 性能复测

本机 Debug 内存库，约 30 MiB 正文的长文预览从 466.67 ms 降到 64.73–66.59 ms，进程峰值从 240.2 MiB 降到 113.2–146.1 MiB。逆序 2 万短记录约 123 ms，耗时持平，峰值从 88.9 MiB 降到 68.4–69.6 MiB。当时仍会整包解码，未验证整条用户路径提升 100 倍。

### 早期组合验证记录

恢复开发后，本地 `verify/local-integration` 的 `018987ceae9715cb3b3e2df72699172c2e7e6427` 同时包含 #156、#158、#159、#160 和 #161 的当时版本，未改 main。XcodeGen 后以 macOS arm64 Debug、独立 bundle ID 和关闭签名构建成功。在仓库内隔离 HOME 和 CFFIXED_USER_HOME，空库启动、模拟双空间 v40 库升级和同库再启动均按进程检测到屏幕上的普通窗口。三次 quick_check 通过，升级重启保留当前空间、测试记录和已选生成风格。模拟库从新建 v41 库移除唯一新增索引和对应迁移标识后填充测试数据。未验证真实历史库、签名沙盒、人工点击、iOS 启动或此后新增的[阅读导出优化](2027-01-02-refactor-portable-reading-cursor.md)。

### 导出性能与文件上限复验

[阅读导出 #162](https://github.com/zibuyu2015831/LangoTrace/pull/162) 基于 #160。[文件上限方案](2027-01-02-refactor-bounded-file-export.md) 基于 #162。组合工程 `8aeb588e38730c3fb1b95e228c6330154f11d651` 还包含这两组代码，macOS App 单项导出测试通过。空库启动、模拟双空间升级、重启和数据库检查复验通过。后台启动能检测到进程窗口，但窗口没有显示在当前屏幕上。用 NSWorkspace 前台启动同一测试应用和隔离库，外部进程查询确认启动完成、应用处于活动状态且 900 × 450 普通窗口在屏幕上。启动器自己持有的应用对象仍显示未完成，以独立进程查询和窗口列表交叉验证。未进行手工点击、真实文件面板或已签名沙盒验证。

### #164 阶段记录

[文件上限 #163](https://github.com/zibuyu2015831/LangoTrace/pull/163) 之后的 `fix/portable-text-integrity` 以 #163 为基础，增加[文本和标识符保护](2027-01-02-bug-portable-text-integrity.md)。本地 Data 验证通过，未重新构建 App。当时阅读系列审查顺序为 #159、#160、#162、#163、文本保护。上文工作树及 PR 数量只对应各自核对时间。手工验收时注意超限导出、文本含空字符、取消及失败重试。

### #160 早期启动和性能证据

- 在 #160 的索引提交 `463d9a92` 上，用隔离目录、临时应用 ID 和未签名 macOS Debug 构建验证空库启动、同库重启。两次均按进程检测到 900 × 450 窗口，v41 索引存在，SQLite quick_check 通过。未验证前台交互。此后还有写入语句复用与取消检查，后续组合与模拟升级见上文，真实历史库和签名环境仍需验收。
- 本机 Debug 内存 SQLite，目标 400 段、其他空间 30000 句。清理中位数 501.26 → 0.973 ms，约 515 倍。完整编辑 563.79 → 27.88 ms，约 20 倍。未证明整体提速 100 倍。详见[阅读性能方案](2027-01-02-refactor-reading-block-cascade.md)与[迁移验证](2027-01-02-feature-portable-reading-documents.md)。

## 剩余工作（按优先级）

1. 确认上表的检查结果和依赖，保留人工 review 后再合并。最终候选版本在 iPhone、iPad 和 Mac 验证首次启动、已有库升级、退出重启、切换语言空间。按[本地工作流](../../testing/local-workflow-regression.md)检查换机文件选择、重复导入、语言不符、取消、续读定位与多窗口刷新。
2. 在记录详情依次检查「自然表达」「简单入门」「日常口语」「正式书面」。切换空间、重启、保存失败后重试，核实偏好隔离、预览与请求一致、仅主动生成才发送请求。测试模型的实际语域与结构化输出，生成过程中更换风格再取消，确认原操作保留原风格。检查窄屏、键盘与 VoiceOver。使用测试凭证核对 Keychain 和故障日志脱敏。按[跟读排障手册](../../testing/practice-recording-troubleshooting.md)在真机验证授权、停止、回放、重录、音频中断和完成记录。在测试设备中断保存后重启，重开同一句确认有效预约可恢复且原完成证据未变。无预约文件不能自动认领。
3. 在 Mac 两个窗口打开同一记录，发起生成后在另一窗口修改原文。重新分析时再试修改学习文本、切换当前材料和取消。核对旧结果不会替换新文本的分析或候选，成功先提交时取消不会回退结果。相同输入、不同操作 ID 的并行响应仍可能按完成顺序生效。另验证软删除后旧窗口不能覆盖生成偏好。用受控模型响应验证编号或候选引用无效时的三端失败提示，连续重新分析后检查原修改说明和已有记忆。
4. 在真机持久化大库验证 v42 首次打开、磁盘峰值、低空间失败恢复、常规写入和重新分析。复测大文档和长列表，记录耗时、峰值内存、索引占用与升级成本。复测短记录分批读取与相同代码下整包读取的时间差，量化接近 32 MiB 的单项解码、旧编码转码和超长单段解析的取消延迟。继续排查其余表的空字符绑定风险，已截断的旧内容无法凭现存数据还原。
5. 后续功能仍有附件打包、大文件低内存导入和可恢复备份，真实同步适配器与对象存储，自定义向量检索，自定义 Prompt 编辑、执行与交换，通用音频附件、拍摄、语音识别、发音评分和 OCR。发布前另需 StoreKit 买断与恢复购买、隐私标签、TestFlight 和 App Store 验证。

---

以下保留首次暂停时的历史记录。分支、验证数量和待办以本文上半部分及对应 PR 最新状态为准。

## 首次暂停时的主干与工作树

- `main` 当前本地快照为 `3fdd4547`，没有直接修改或本地合并到 `main`。
- 当前主工作树分支为 `feat/portable-reading-documents`，工作树干净。功能基线提交为 `236a1fc6`，其后的提交只包含交接文档和验证记录。
- `worktrees/app-log-sanitization` 分支为 `fix/app-log-error-sanitization`，HEAD 为 `43072c08`，工作树干净。
- `worktrees/speech-log-sanitization` 分支为 `fix/speech-log-error-sanitization`，HEAD 为 `5d300a45`，工作树干净。
- `worktrees/prompt-preset-selector` 分支为 `feat/prompt-preset-selector`，HEAD 为 `89528ccc`，对应远端 PR #156。

## 首次暂停时完成的切片

### 便携阅读资料

- inline `pastedText`、`plainText` 和 `markdown` 阅读文档进入 Portable Transfer。
- 导出和导入保存正文、目标语言、内容 / 结构版本以及阅读进度。
- 导入在同一事务中重建结构块、句子和本地搜索索引。
- 保留稳定文档 ID，按现有策略跳过冲突。
- 拒绝 managed file、PDF、EPUB、HTML、跨目标语言文档和不合法阅读位置。
- 旧 package 缺少阅读文档字段时按空集合兼容读取。
- UI 预览现在显示记录、沉淀记忆和阅读资料三类数量，新增与跳过汇总包含阅读文档。

### 隐私日志

- App 生成和分析日志不再公开原始错误描述，只记录固定类别。
- Speech TTS 音频会话日志不再公开 `localizedDescription`，只记录 `sessionActivationFailed` 和安全的会话类别。

## 首次暂停时的验证

- Core 聚焦测试通过 7 项，覆盖阅读 snapshot、旧 package 解码和 checksum。
- Data 阅读导入导出聚焦测试通过 3 项。
- Data 现有导入冲突套件通过 46 项。
- UI `PortableTransferTests` 通过 14 项。
- UI `ThreePlatformPresentationCopyTests.transferCopy` 通过 1 项，包含八种界面语言和三类数量占位符检查。
- Speech 隐私与播放服务聚焦测试通过 8 项。
- App 日志隐私 focused App test 通过 1 项，使用 macOS `xcodebuild` 验证。
- `scripts/check-docs.sh` 和相关工作树的 `git diff --check` 已通过。
- 当前主工作树执行 `xcodebuild -project LangoTrace.xcodeproj -scheme LangoTrace-macOS -destination 'platform=macOS' -configuration Debug -derivedDataPath <仓库内临时目录> CODE_SIGNING_ALLOWED=NO build` 通过，产物校验完成并显示 `BUILD SUCCEEDED`。这确认工程可编译生成 macOS App，未发现中途无法启动的编译阻塞。
- 没有运行 `scripts/verify.sh`，也没有触发本轮新远端 CI。

## 首次暂停时的远端 PR 与 CI

- 当时唯一开放 PR 是 [#156 Prompt Preset 选择器](https://github.com/zibuyu2015831/LangoTrace/pull/156)。
- 该 PR 的 `Determine validation scope` 和 `Docs & Sanity` 已通过。
- `Build & Test` 曾两次因 GitHub macOS runner 未分配，等待约 15 分钟后取消。新分支尚未 push 或创建 PR，以避免重复消耗 CI 额度。

## 首次暂停时的手动检查建议

1. 检查 `feat/portable-reading-documents` 的 Core / Data / UI 改动，重点查看导入事务、checksum、冲突跳过和阅读进度恢复。
2. 检查 `PortableTransferView` 的三类数量本地化，确认记录、沉淀记忆和阅读资料在预览中都显示。
3. 检查 `fix/app-log-error-sanitization` 和 `fix/speech-log-error-sanitization` 的日志改动，确认没有改变业务错误映射或播放行为。
4. 检查 PR #156 的 Prompt Preset 选择器和当前 CI 阻塞状态。
5. 各 PR 必须核对最新提交的 `Build & Test` 通过后再合并，禁止本地直接合并 `main`。

## 首次暂停时的已知剩余工作

- 附件打包与可恢复备份仍未完成。
- 语音识别、OCR、发音评分、真实同步、StoreKit 和发布验证仍未完成。
- 本轮没有建立 100 倍性能提升的基准证据。
- 历史诊断或系统日志中的旧原始描述没有回溯清理。
