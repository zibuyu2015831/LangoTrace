# 三端文件处理中的主动取消

状态：Implemented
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

## 独立对抗复查

控件与缺失翻译先出现 12 处失败。初版通过 26 项后，检查迟到的系统保存面板取消回调与任务启动前的连续点击。旧回调无条件清空新预览。原先只看 phase 也允许在任务保留后、执行前再次打开选择器。新增反例出现 5 处失败。现在保存面板只能取消待保存的文件，任务保留期间阻止第二次选择文件与修改模式，退出后旧任务不能释放替代任务的句柄。UI 复测 28 项通过。

模拟事务测试不足以证明实际 GRDB 回滚。补充 Data 的 LocalExportServiceTests.cancelDuringPreparedWrite，用临时数据库触发器在确认写入后、提交前取消，复核两类数据都未残留、旧确认失效、重新选择成功。测试不改变生产库或迁移。另检查已提交后取消及导入页面退出后的回调。

## 实现和验证

[PR #166](https://github.com/zibuyu2015831/LangoTrace/pull/166) 基于 #165，代码快照 `f884b05d3088f99097d90c2fa129c4702b3bcffb`。由 Store 在主线程保存任务，原生保存与选择仍由 View 管理。准备导出、读取和导入提供取消按钮与 Esc。请求取消后等待结果，若未提交则释放文件与待确认内容，回到默认模式。已提交保留成功提示并触发刷新。离开面板清理任务，晚到结果不重开原预览。确认成功后即使原面板已失效也保留刷新信号。

- 上述 UI 聚焦命令通过 28 项。另以 `swift test --package-path Packages/LangoTraceUI --skip-build --jobs 2 --no-parallel --filter ThreePlatformPresentationCopyTests` 通过 6 项。编译期间有现存 CompanionChatActions 的 SwiftUI 闭包更新警告。
- `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'LocalExportServiceTests.cancelDuringPreparedWrite|LocalExportServiceTests.cancelAfterPreparedCommit|LocalExportServiceTests.preparedCancellation|LocalExportServiceTests.preparedConflict|LocalExportServiceTests.competingPreparations|LocalExportServiceTests.immutablePreparation'` 通过 6 项。GRDB 内存库的临时触发器在记忆插入后取消，记录与记忆一并回滚，原计划不可重放，重试成功。另用 afterNextTransaction 的提交回调取消当前任务，确认任务虽被取消仍返回新增记录和记忆各一条，回读结果一致。
- 五个改动 Swift 文件通过 SwiftFormat 和 SwiftLint。本地组合 `a6d133269fae3d1487df373ad0693085fae2d950` 的文件交换源码和测试目录与 f884b05d 一致。核对两条新翻译覆盖八种语言，除这两项外合并后的目录与前一组合版本逐键相同。使用 iPhoneOS SDK 对两处面板源码做语法解析。未做设备编译、系统文件面板点击、VoiceOver、签名或新一轮完整 App 启动检查。

不改变存储、迁移、权限、AI 请求或同步边界。已更新 007、页面清单、回归手册及交接。单次读取、解码和编码延迟待真机评估，等待阶段没有撤销已提交事务的能力。

## 控件接线补查

复用已有 NSHostingView 测试的本地离屏窗口方式，使用合成空间与暂停的导出动作，尝试通过辅助功能树实际触发保存和取消，避免只依赖源码字符串。用例须不弹出系统面板、不依赖外部应用、无须系统辅助功能授权，失败路径也应释放挂起任务。

离屏窗口未暴露 SwiftUI 的辅助功能子节点，不能据此判断 VoiceOver。改为在测试窗口用 PrimitiveButtonStyle 触发上方的导出入口，等待动作开始，通过 NSWindow.performKeyEquivalent 投递 Esc。确认原生取消快捷键停止导出、两个入口恢复且没有保存弹窗。用例运行在本进程中，未发送全局按键。保留 VoiceOver 和真实文件交互的手测项。

新增测试快照 `87d57ee00d00af2da43d1add489d755fb0fe4a8a`。执行 `swift test --package-path Packages/LangoTraceUI --jobs 2 --no-parallel --filter 'TransferCancellationTests|PortableTransferTests|PreparedTransferTests|ReviewTransferControlsTests|TransferHostingTests|ThreePlatformPresentationCopyTests'` 通过 35 项，覆盖前述 28 项和 6 项文案测试。追加三次单独复用构建复测 TransferHostingTests 均通过。
