# Mac 工作台导入导出

状态：Verified
类型：feature
自审核状态：Reviewed
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户确认记录

用户授权自主开发和设计选择。依赖导入校验 #49。遵循 002、003、004、006、007、008、009、010、ADR-004、005 和平台页面 workflow。更新页面清单、入口、系统地图和导出备忘录。

## 严格方案自审核记录

1. Mac 侧栏已有导入导出，空状态和设置入口却通向未实现页。保留工作台与 Inspector。按界面评审对照三种承载方式，双列在窄窗口拥挤，向导增加单次导出路径，选择垂直两项原生操作，预览紧贴导入按钮。中英文本可换行，键盘原生按钮和 VoiceOver 标签，避免颜色作为唯一状态。iPhone/iPad 维持能力说明。
2. 数据边界采用 2026-06-18 导出备忘录的文件面板部分。仅同一语言空间的记录和已沉淀记忆，沿用原主数据生命周期，同 ID 跳过，复习状态不在 v1 中。照片、录音、凭证和派生缓存不打包，不上传。仅授予用户选择文件的读写权限，不保存绝对路径。文件为明文，非全量备份。
3. 反查选择后文件被替换、切换空间、重复确认、取消回填、超大包和故障误报。预览与提交共享不可变字节，明确确认后写入，成功重读工作台数据。上限 32 MiB，导入限量读取，导出使用分块 sink 限制内存，原生面板负责用户文件写入。通过 App 环境注入操作，UI 不接触 GRDB。超出上限的分片和附件备份保留为独立任务。
4. 先在 LangoTraceUITests 增加路由、权限与状态测试，按 swift test --package-path Packages/LangoTraceUI --filter 'PortableTransfer|PageClosureStateTests' 定向验证。运行格式、本地化和文档检查。PR 负责 App 装配、三端构建和 AppTests。真机签名沙盒、文件选择和辅助技术仍需人工验收。

## 验证记录

路由和 entitlement 的 4 项断言先失败，新增双语资源缺失时 63 个断言失败。接线后 4 个 UI 套件 51 项定向测试通过。独立检查包含真实本地文件限量读取、目录拒绝、迟到预览、取消后无法提交、重复确认、保存面板完成前不报成功、超限阻断。SwiftUI ImageRenderer 在 446 pt 宽度渲染中英文操作区域，按钮和说明可见。临时渲染文件已清理。SwiftFormat、SwiftLint、plutil 和文档检查通过。App 组装增加内存库回环测试，随 PR 验证。

首轮 CI 在 ThreePlatformPresentationCopyTests 命中 mac.transfer.unavailable 的英文工程措辞。将提示改为说明本地数据打不开并建议重开空间，保持原有检查。定向重跑该套件与 PortableTransferTests 共 11 项通过。

## 合并与验证

[PR #50](https://github.com/zibuyu2015831/LangoTrace/pull/50) 已合并，[Build & Test](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53078508472) 通过。
