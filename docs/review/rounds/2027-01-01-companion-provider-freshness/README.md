# 语伴等待期间的请求目标核验

- 审查类型：专项审查
- 日期：2027-01-01
- 启动时间：2027-01-01
- 完成时间：2027-01-01
- 代码快照：`d3d25c76f674f8ac1269386d0d51f84796822ee6`
- 状态：Verified

## 1. 触发原因

提取和回复分别解析提供方，读取凭证和生成摘要期间原配置可能被替换。

## 2. 审查范围

默认端点、Keychain 引用、等待期间设置变化、授权复查及取消。

## 3. 相关源码、脚本和配置

AIProviderRequestTarget、AIProviderConfigurationService、AppEnvironment+Companion、AppEnvironmentBootstrapTests。

## 4. 结论摘要

核验使用非敏感信息，原凭证解析和请求传输边界保持不变。配置不再匹配时不改投另一端点。

## 5. 问题清单

模型名及路由字节变化、清理中的凭证、配置歧义和无配置都必须停止。显示名称和验证时间不影响目标。

## 6. 文档修改记录

规范 005、系统地图 §4.11 与滚动摘要备忘录。

## 7. 用户澄清

用户授权自主推进，无需确认。

## 8. 延后项和原因

不同轮次切换提供方的跨会话历史披露需要产品和数据设计，已写入备忘录。

## 9. 验证命令与结果

AIProviderRequestTargetTests、AIProviderConfigurationServiceTests、Companion 聚焦 79 项通过。装配类型检查通过。AppTests 的实际运行交 CI。

## 10. 剩余风险

配置快照校验不能撤回已发送的内容，也不能使数据库读取与启动网络传输成为原子操作。
