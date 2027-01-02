# 三端文件处理中的主动取消

状态：In Progress
自审核状态：Reviewed
类型：feature
创建日期：2027-01-02
最后更新日期：2027-01-02

## 用户确认与范围

用户授权自主推进、分批 PR、本地聚焦测试与独立对抗检查。基线为 #165 的 `123032e8`。依据导航、UI、SwiftUI、语言、存储、验证和 Apple 交互规范，复核三端页面清单、平台页面 workflow、E10 文件交换备忘录与已有文件回归入口。沿用三端同一面板和原生文件选择器。无路由、数据库、凭证、权限、格式或网络调整。

## 自审核结论

- 现有面板在导出准备、文件读取与校验、写入时只显示进度。每次点击都能替换任务句柄，直接复用预览取消的 reset 会让用户先于事务结果重试，已提交结果也会丢失。在主线程由 Store 串行拥有一个面板任务，取消操作只发出请求并切换等待文案，禁用重复操作。退出页面仍立即清理并通过代际隔离晚到回调。
- 保留现有分块和数据库取消机制。GRDB 写事务成功返回即按真实新增量刷新，取消不能撤销已经提交的结果。导出与读取在回调返回后继续检查取消。主动取消完成清理明文和确认句柄，恢复默认模式，显示已取消并可重试。预览取消、系统文件弹窗、用户退出和真正出错分别按原有语义处理。
- 复用现有按钮、进度与原生 Esc 语义，窄屏和辅助字号必须能换行，增加八种界面语言的取消等待和结束文案。单次文件读、JSON 解码与单条编码仍可能延迟响应。事务确认后不以取消状态误报失败。

## TDD 与检查

在 LangoTraceUI 的 ImportExport/TransferCancellationTests 内先验证现有交互缺失和取消反馈缺失，再用注入的异步动作复现重复点击、取消后迟到的导出与预览、旧任务重入、提交前取消及已提交后的晚到取消。测试固定调度点，不依赖睡眠。以独立反例检查退出与重试的竞争及完成回调。运行 `swift test --package-path Packages/LangoTraceUI --jobs 2 --no-parallel --filter 'TransferCancellationTests|PortableTransferTests|PreparedTransferTests|ReviewTransferControlsTests'`，检查 SwiftFormat、SwiftLint、String Catalog 与文档。保留最终主干 Build & Test，当前堆叠 PR 不触发 CI。更新页面清单、手工回归、交接。本次沿用既有事务与数据边界，在此记录专项复核。
