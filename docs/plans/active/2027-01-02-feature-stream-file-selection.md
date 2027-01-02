# 在文件选择器接入分批导入

状态：Implemented
自审核状态：Reviewed
类型：feature
创建日期：2027-01-02
最后更新日期：2027-01-02

## 确认依据和自审核

按用户授权自主实施、堆叠 PR、TDD、节约 CI 并本地聚焦验证。基于 #169 `74d50f63`，复核规范 007、008、009、E10、取消和分批读取方案。文件选择器原来先读完整 Data，无法利用新入口的提前停止和内存优势。UI 管理 URL、作用域与句柄，App 只将限额和读回调交给 Data。确认时只能持有已验证快照。保留三种模式、32 MiB 输入上限、原导出和文案，无新增权限或磁盘暂存。只替换共享文件读取路径，平台选取方式不变。

## 风险与验证

先在 UI Tests 验证任意小块、提前退出、失败及取消释放句柄、错误不可合并、目录或多文件、上限。文件大小元数据不能代替累计检查。保留等待事务、取消和过期预览的回归。在 AppEnvironmentBootstrapTests 验证本地实际文件、三种模式、替换或删除源文件、读取错误与损坏不混淆。独立复核权限、取消与资源清理。使用 `swift test --package-path Packages/LangoTraceUI --jobs 2 --no-parallel --filter 'TransferFileInputTests|TransferCancellationTests|PortableTransferTests|PreparedTransferTests|ReviewTransferControlsTests|TransferHostingTests|ThreePlatformPresentationCopyTests'`，组合工作树本机 macOS 单目标仅跑便携文件装配测试，隔离库启动与升级检查。格式、文档、专项审查一并收口。不跑全量、不触发 CI，合入主干前仍需 Build & Test。

## 实施与对抗检查

代码快照 `b59d6a972d6ce71f3d6fd018bffd99a0261acae0`。先添加按需读取与失效检查，旧实现缺少 Read 与 withSelection，编译失败。面板接入后 UI 37 项通过，覆盖任意小块、文件增长、取消、失效回调、作用域结束后不可再读和 Esc。独立核对关闭顺序，先锁定并禁用读取，再关闭文件和归还已取得的授权。读取错误和超限从 App 透传，内容损坏由解码器映射。确认与加锁读取均不缓存原始 URL。

本地组合代码 `f9d9db8d10acca5290129fabdd137a5dec597f28`。在组合树执行 XcodeGen 后使用 macOS arm64 Debug、两项并发、独立 bundle ID、禁用签名与覆盖率，`xcodebuild test` 仅选中 `LangoTraceAppTests/AppEnvironmentBootstrapTests` 下四个以 `testPortableTransfer` 开头的方法，全部通过。三种模式测试从实际文件读入，v2/v3 在删除源文件后确认仍得到预览内容。独立库启动与模拟升级和重启检查通过。iOS 仅做语法检查。详见[专项复核](../../review/rounds/2027-01-02-stream-file-selection/README.md)及[交接](2027-01-02-docs-development-handoff.md)。
