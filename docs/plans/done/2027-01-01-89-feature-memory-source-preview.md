# 从记忆卡片查看来源记录

状态：Verified
自审核状态：Reviewed
类型：feature
创建日期：2027-01-01
最后更新日期：2027-01-01

## 自审核

用户授权独立分支持续推进。产品主参考的复习路径要求回到生活上下文。核对平台入口 workflow、页面清单、规范 002、003、004、006 至 010、ADR-004/005、参考指南和材料历史备忘录。三端复用记忆列表。为保持分页、筛选、搜索置顶和所在平台导航位置，采用卡片显式打开的只读原文 sheet。展示当前本机记录文字和日期，不预加载附件、不调用 Provider、不新增权限或主数据。来源可能在卡片保存后编辑，显示当前版本。

状态仅持有空间和记录的标识，按 SQLite 字节匹配，不按标题或关联词猜测。仅在显式打开后从当前 LearningContentStore 的现有投影解析。无关联的语伴、已断开来源的导入卡不提供入口。已关联但本机投影无此记录时说明不可用。换空间或换 Store 清理预览，不能沿用旧正文。长正文允许滚动、选择，支持 Esc 和可访问关闭。

## TDD 与风险

先在 UI MemorySourceTests 验证缺来源、字节不同、跨空间、更新、删除和八语。swift test --package-path Packages/LangoTraceUI --jobs 2 --filter 'MemorySourceTests|MemoryReviewHosting|MemoryLibraryState|TimelineDepositTests'，SwiftFormat、SwiftLint、scripts/check-docs.sh。三端构建交 CI。复核窄窗、大字号和空态。更新页面清单与手册。风险为跨窗口投影刷新延迟和 VoiceOver 真机操作。

## 结果与审查

先因缺少请求类型失败，随后旧目录缺少新键的测试失败。新增三条八语文案。首轮 UI 23 项，独立增加规范等价空间标识并纳入 PhoneTabNavigationModel、SearchNavigation 后 35 项通过。隐藏 macOS 窗口以合成数据检查 350 × 360 点中文长正文、德文来源缺失和辅助字号环境。关闭控件在滚动区外。该验证不覆盖 iOS 字体缩放或 VoiceOver 实机。临时探针与诊断截图已移除。

SwiftFormat 通过，SwiftLint 仅有既有提示。预览在记忆页内呈现，不新增中央导航层级、不切换工作台、不读数据库。按日常影响检查更新 002、页面清单和回归手册，不单开导航结构专项审查。来源反映当前窗口的本机投影，跨窗口编辑需要投影刷新。
