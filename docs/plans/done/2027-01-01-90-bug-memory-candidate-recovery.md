# 候选失效后刷新来源

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 自审核

用户授权连续开发，已按页面工作流核对规范 002 至 004、006 至 010、记录候选查询、App 装配、材料历史备忘录与 UI 投影刷新机制。App 的 depositCandidate 正常返回 false 只表示当前候选不可用，数据库错误走 throws。旧界面让两者都重试相同保存，失效来源不可能成功。三端共用记录候选组件，明确区分重新加载和保存。刷新采用 LearningContentStore 既有本地投影与代次淘汰。无额外 Provider 请求、数据库、权限、路由和同步变化。

只对失效候选阻止旧操作，其他行可保存。刷新单次启动，失败不删除当前候选，仍可重新加载，不重放保存。成功后重新检查已加入标记，保留卡片分页。切换空间不共享故障标记。常规错误保留原地写重试。

## TDD 与风险

先改 UI TimelineDepositTests 区分正常 false 与抛错，再覆盖加载失败、成功恢复、重复点击、其他候选写入和八语。swift test --package-path Packages/LangoTraceUI --jobs 2 --filter 'TimelineDepositTests|MemoryReviewHosting|MemoryDepositActions|LearningContentStoreTests'，SwiftFormat、SwiftLint、scripts/check-docs.sh。三端构建交 CI。风险为不同窗口间投影延迟和辅助输入反馈。

## 结果

先因缺少来源状态和恢复接口失败，第二轮行为通过但新键缺失，补齐三条八语文案后 UI 43 项通过。独立加测有一条失效时保存其他候选、刷新后仍然失效的行，以及恢复后重复点击旧按钮。常规错误与过期来源分开验证。检查了学习内容投影重新加载中的取消和代次保护。SwiftFormat 通过，SwiftLint 仅有现存文件体积、复杂度与行长提示。

本次复用 UI 既有读取与页面，数据和路由无改动。按日常文档影响检查更新本地回归手册。未做跨窗口真机点击。若来源一直无法重新加载，旧内容保持可见且该行只能重新读取。
