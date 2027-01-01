# 搜索浮层切换空间和关闭时结束旧任务

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 用户授权与证据

用户授权并行推进开发。本项从已验证主干独立分支。按规范 002、004、007、008 和 010 核对三端入口。查询变化会取消 searchTask，GRDB SerializedDatabase 也会按任务取消。问题在于 SearchPaletteView 的 StateObject 固定初始 spaceID，搜索浮层身份没有按空间分开。close 仅取消搜索，独立重试的准备任务可在关闭后完成，ready 状态也可能沿用到下一次展示，跳过索引新鲜度检查。

## 严格自审核与验证

- SEARCH-1 三端共享入口按空间 ID 绑定内部状态，不按界面语言重建。关闭时撤销搜索、等待中的索引准备和旧结果，下次打开重新验证。区分取消与真实失败，防止先前失败覆盖重开后的成功。
- TDD 在 SearchPaletteStoreTests 控制两个准备任务交错、复开和搜索取消，InterfaceLanguageReactivityTests 检查空间标识与界面语言相互独立。运行 swift test --package-path Packages/LangoTraceUI --jobs 2 --filter 'SearchPalette|InterfaceLanguageReactivity'。轻量检查文档、SwiftFormat、SwiftLint，平台编译走 PR CI。
- 不新增缓存、数据库表或外发请求。不打断其他共享连接。设备多窗口切换与键盘焦点仍需实测。

## 实施与独立检查

- 新测试先出现 8 个断言失败。将三端内部状态按空间绑定。准备任务与展示任务联动取消，close 同时清空准备状态与搜索。旧任务需要与当前持有的任务相同才能写入状态。
- SearchPalette 和 InterfaceLanguageReactivity 聚焦 21 项通过。独立追加展示期间主动取消父任务，复跑 22 项通过。核对已安装 GRDB 的 SerializedDatabase.execute 使用自身取消处理，未添加全局数据库中断。SwiftFormat 通过，SwiftLint 仅有既有行长警告。
- 同步系统地图与回归清单。无新数据格式、系统权限和导航目标，完成日常影响检查。设备键盘和多窗口验证尚未执行。
