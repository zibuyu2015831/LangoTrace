# 修复阅读解释请求断言的时序依赖

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 触发与严格自审核

用户要求远端验证失败直接修复。#98 运行 53117124964 的 UI 包仅 DeriveBandSourceTests 第 89 和 91 行失败。测试固定等待 50 毫秒后读取请求，日志显示该测试耗时 1.6 秒，两个值均 nil。规范 009 要求行为层可重现验证，保留两条独立语义断言。只在此 PR 追加聚焦修复，不改阅读请求或能力模型。无协议变化。

- 先注入延迟大于 50 毫秒的录制动作，重现错误，再改为等待请求到达。保留测试超时，缺失请求必须明确失败。移除注入的人工延迟，定向运行 swift test --package-path Packages/LangoTraceUI --jobs 2 --filter DeriveBandSourceTests，SwiftFormat、SwiftLint 和 scripts/check-docs.sh。已失败的 PR 由新提交重新触发 CI。

## 实施与独立对抗检查

- 120 毫秒延迟重现 CI 的两条 nil 断言。相邻 ReadingDocumentStoreAITests 同类 30 毫秒判定也在受控延迟下出现三条失败。两处均明确要求任务存在、等待任务结束，再要求实际请求存在。保留全部字段断言，未增加固定等待或重试。
- 同样两处 120 毫秒延迟下五项通过。撤除临时延迟，聚焦 DeriveBandSourceTests 和 ReadingDocumentStoreAITests 的 19 项通过。SwiftFormat 和文档检查通过，SwiftLint 只有原有测试类型和行长告警。测试桩自行返回，不涉及网络。未变更生产功能。
