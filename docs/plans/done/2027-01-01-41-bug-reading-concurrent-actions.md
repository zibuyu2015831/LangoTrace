# 阅读解释和朗读并行完成

状态：Verified
类型：bug
自审核状态：Reviewed
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

按本轮独立复核与分支修复授权。核对 004、005、008、009、012，分块选区备忘录与现有阅读解释、TTS 约束。保留既有显式解释、朗读、切换模式动作和缓存键。无需变更 Provider、网络、权限、数据库或密钥。

## 严格方案自审核记录

1. 两个按钮共享 generation。后发操作会让先发操作丢弃完成回调并停留在 loading。切换解释模式时旧请求也可能因 loading 守卫阻止新请求。分离朗读令牌，选区或文档变化使两个令牌同时失效。显式改变模式仅替换解释，命中旧缓存也必须使晚到响应失效。读缓存不能盖过新解释。
2. 使用测试动作模拟成功、失败、取消和晚到结果，验证音频与解释互不影响、同模式不重复、切换完成后旧请求不回写、清除仍令二者失效。定向运行 swift test --package-path Packages/LangoTraceUI --jobs 2 --filter 'ReadingExplanationModeSwitchTests|ReadingDocumentStoreTTSTests|ReadingDocumentStoreAITests|ReadingDocumentStoreExplanationCacheTests|DeriveBandSourceTests'，核对格式、文档、CI。禁止用真实用户内容或 Provider 验证。请求取消仅能阻止过期回写，不保证已送达的远端请求没有消耗。

## 验证结果

定向运行先有 6 项断言失败，区分两种启动顺序、切换模式和返回缓存。修复后 41 项通过。反查在同一主线程回合立即清空选区，旧实现仍进入两个模拟服务，新增 2 个失败断言。增加调用前取消检查，并补充音频失败与解释成功并存的场景。最终 5 套 43 项通过。将原模式测试的固定睡眠改为等待实际任务。格式、差异、文档检查通过，已有文件的参数数量和类型长度仍有告警。没有真实 AI 或语音请求。

## 合并与验证

[PR #71](https://github.com/zibuyu2015831/LangoTrace/pull/71) 已合并至 main（`d0f4c9e`），[Build & Test](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53093742374) 通过。
