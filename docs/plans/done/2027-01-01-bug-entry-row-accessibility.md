# 时间线材料状态和辅助功能

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 自审核与授权

按持续开发授权和规范 003、004、006、010 核对。三端维持现有界面和操作。现有 iPad 与 Mac 行用原始格式字符串作读屏状态，未代入句子数。可见标签与读屏会分别算一次正文摘要。iPhone 只报标题，空场景仍显示分隔符。置信度：99%。根因是两条独立的状态与文案路径，部分键缺译是另一个问题。核对历史 dev 的场景设计后，本批只清理显示和读屏，不定义新标签、不翻译自定义场景、不改变数据或筛选条件。

## 方案、边界和验证

按环境 locale 生成一次行信息。材料、来源、目标语和可选场景共用同一份可见与读屏文字。标题缺失时提供本地化回退。读屏范围不增加正文、照片、翻译或凭证。iPhone 保留打开详情动作，iPad 与 Mac 保留选中状态，不改手势、焦点、配色与动态字号。注意单句、零句、特殊字符、空场景和过期材料。UI 包 Timeline/EntryRowPresentationTests 先断言新鲜材料的数字可供读屏，缺键与原先缺少共享模型应失败。swift test --package-path Packages/LangoTraceUI --jobs 2 --filter EntryRowPresentationTests，随后过滤材料、读屏、多端回归，执行 SwiftFormat、SwiftLint、资源检查、文档检查与远端按范围 CI。真实 VoiceOver 仍需单独验收。

## 复核与结果

先复现缺少展示模型的编译失败，再确认单句键缺失导致八语计数失败。三端共用 EntryRowPresentation，视图每次求值只取一次材料状态。标题、场景含格式符时作为普通参数，空白标题使用回退，空白场景和目标语不拼接分隔符。iPhone 保留打开动作，iPad 与 Mac 继续读出选中状态。未修改材料过期判定或增加缓存。

过滤 EntryRowPresentationTests、EntryMaterialStatusPillTests、PrivacyStatusLocalizationTests、EntryTimelineFilterTests、PhoneIOSConvergenceTests、ThreePlatformPresentationCopyTests，UI 共 50 项通过。对抗覆盖 0、1、22 句、旧材料、无材料、空白、不同目标语和标题含 %@。独立检查 11 个资源键的 88 组占位符，核对两处按钮的状态计算与读屏引用。与设置翻译分支做 Git 合并预演，无文本冲突且设置 95 键仍完整。SwiftFormat 通过，SwiftLint 为 PhoneMainSupportingViews 文件长度既有提示。此项不更改设计规范、数据库、主导航或权限，验收影响记录在此。

设备验收仍需打开 VoiceOver，检查三端同一条记录的状态与图标同步，确认手势与键盘焦点未变。切换界面语言、调大字号并在横竖屏核对长标题。

## 窄宽复核与修订

合成记录的 macOS 宿主在 280 点宽复现 iPhone 卡片英文和俄文状态被挤为三行，标题与场景空间不足。置信度：95%，受 iOS 字体指标影响需真机补验。保留宽度充足时原布局，空间不足时自动把状态排至下一行，不使用固定语言判断、不缩小字体或截断。先用宿主复现并在 Timeline 测试核对自适应结构，复测八语后收口。

窄屏回归先复现缺少布局回退。加入 ViewThatFits 后复跑之前的过滤器，51 个持久用例和 1 个临时渲染用例全部通过。再次检查同一 280 点宽度，八语均可读，原英文和俄文三行状态改为标题下方单行，韩文与简体中文短内容仍可并排。临时测试及截图已清理。桌面宿主采用 macOS 字体，不能替代真机。

## CI 失败专项复核

[运行 53152695549](https://github.com/zibuyu2015831/LangoTrace/actions/runs/53152695549) 的 UI 包仅 LearningContentStoreSentenceAudioCoordinatorTests.didReset 失败。先独立检查播放完成、观察者注册和测试双路径。测试检查订阅是否持续有效，等待条件却要求一秒内观察主线程更新，且 0.4 秒音频另有 0.5 秒定时兜底，可能在真实回调未到时通过。先在测试中禁用时长兜底并单独延迟完成事件，确认旧断言失败。若能证明状态在事件后正确到达，改测实际发布结果并保留超时上限。禁止仅提高轮询时间掩盖丢失事件。只改测试时不需要变更音频产品边界。

去除时长兜底后，给真实完成事件临时注入 1.25 秒延迟，原断言在 1.003 秒出现同一失败。改为在发送完成前订阅 Published 状态，缓冲首个非播放状态，核对事件和存储值，保留 Swift Testing 超时保护。相同延迟下 1.327 秒通过。另核对失败事件不能误判成空闲。生产代码未变。延迟实验说明原用例对调度敏感，无法从 CI 日志反推运行器具体调度顺序。

撤掉人为延迟，过滤 LearningContentStoreSentenceAudioCoordinatorTests、LearningContentStoreSentenceSequenceTests 与 EntryRowPresentationTests，9 项通过。复用产物独立重跑两项完成事件测试 10 轮，20 次均通过。SwiftFormat 通过，测试套件原类型名称有长度提示。
