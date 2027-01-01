# 三端从生活记录候选加入记忆

状态：Verified
自审核状态：Reviewed
类型：feature
创建日期：2027-01-01
最后更新日期：2027-01-01

## 自审核

用户授权独立分支持续开发。按平台入口 workflow 核对页面清单、产品记录学习路径、规范 002 至 004、006 至 010、ADR-004、参考指南与沉淀记忆备忘录。三端同用 LearningContentStore 真实候选。iPad 和 Mac 空态指向下方候选，实际只有 iPhone 能加入，旧摘要仍称复习不可用，向量索引占据用户操作区。保留统计和已沉淀列表，移除工作区内过时摘要和未来索引说明。复用本地、幂等、限当前空间的候选写入，不改变数据库、导出、路由、权限、同步或 AI 请求。

候选组件共享状态和交互，沿用三端标题与滚动容器。没有候选时无需读标记，有候选再查。不可在打开时写库，未取得标记前不能加入。每行显示独立错误，失败不丢候选，重复点击不并发。长文本、可访问名称包含词句、八语、窄窗口布局须检查。

## TDD 和风险

先让 MemoryReviewHostingTests 在三端验证候选读取与空间切换，移除 PremiumUIBehaviorTests 已过期的摘要源码断言。补充 TimelineDepositTests 错误归属和八语测试。swift test --package-path Packages/LangoTraceUI --jobs 2 --filter 'MemoryReviewHosting|TimelineDeposit|MemoryDepositActions|PremiumUIBehavior|PhoneIOSConvergence'，SwiftFormat、SwiftLint、scripts/check-docs.sh。用合成内容观察原生窗口布局。三端完整构建留给 CI。风险为超长内容、真机触控与 VoiceOver、跨窗口变更。更新 007、页面清单和回归手册。

## 结果

首次三端挂载测试在 iPad、Mac 失败，15 个键各缺六种语言。行级错误用例因缺少失败候选标识未通过编译。完成后以原过滤器加 MemoryLibraryState 验证 58 项通过。独立复核在首个空间使用空列表，第二个空间有候选，校验只读取第二个空间且不自动保存。原生 macOS 隐藏窗口使用合成内容，310 点德文和 540 点中文，检查长句、错误、六位统计和按钮。去除筛选器重复标题、突出可点击操作后复看。诊断图和一次性探针已清理。

SwiftFormat 通过，SwiftLint 仅余 Mac 工作区体积和旧测试行长提示。同文件的其他历史源码断言留待对应行为测试替换。本次限已有页面和已有本地操作，未涉及导航层级、记录生命周期或 Repository 调整。按日常影响检查更新 007、页面清单和回归手册，未单列专项审查。尚需设备、VoiceOver 和译文母语复核。
