# 同空间导入与主动沉淀后刷新记录筛选

状态：Verified
类型：bug
自审核状态：Reviewed
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

用户授权自主推进。依赖移动端文件接入及时间线投影。遵守 002、004、007（E7、E10）和 009，沿用 MemoryDepositActions 与当前空间的 LearningContentStore，不更改主数据、数据库或权限。

## 严格方案自审核记录

1. iPad 时间线只按语言空间 ID 启动查询。导入可在相同空间为既有记录增加记忆，记录数量不变。iPhone 沉淀操作亦可改变筛选。不能靠记录数量或切换页面检测。由已提交操作通知当前空间重读 ID，避免每次渲染或选择记录查询数据库。
2. 独立反查已取消、晚返回、已失效、重新读取异常。每个空间独立拥有状态。异步结果需检查代次和取消，同空间重读失败保留上次成功快照并展示错误。不触发网络请求。
3. 先在 PortableTransferTests 校验提交回调和 TimelineDepositTests 复现相同空间的失效、旧结果和取消。执行 swift test --package-path Packages/LangoTraceUI --filter 'TimelineDeposit|MemoryDepositActions|PortableTransferTests|EntryTimeline|LearningContentStoreTests'。追加结构、静态、文档和平台验证。系统文件弹窗与设备导航仍需手工验收。

## 读写失败语义补充

手机和平板筛选、三端记忆列表目前均把读取失败描述为写入失败。移除这层误导，增加独立的读取与重试提示。失败保留同空间旧快照，取消与过期结果不覆盖。通过通用的当前空间只读状态复用同一代次机制，候选写入失败仍用原提示。先补充八种语言和取消未抛错的测试。

复核 AppEnvironment 将候选不存在映射为 false。iPhone 原按钮只处理抛出错误，false 静默结束，重复点击也可引发并行写。将候选写入迁至按语言空间持有的工作区，在写请求期间忽略重复操作。只在写入成功时使相关读取失效。增加缺失候选、重复点击与复习后刷新范围测试。

## 验证记录

同空间失效和工作区状态原先缺失，读取错误提示在 8 个语言环境均先失败。修复后，独立构造不可取消的迟到结果、过期异常、不同空间相同候选 ID、已取消写请求、候选丢失、重复提交、空数据及读取失败重试。9 套定向测试实际通过 99 项，默认跳过独立性能基准 1 项，完成 SwiftFormat、SwiftLint 和文档检查。系统面板、辅助技术和设备侧交互由手动验收覆盖。

## 合并与验证

[PR #54](https://github.com/zibuyu2015831/LangoTrace/pull/54) 已合并，[Build & Test](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53081056694) 通过。
