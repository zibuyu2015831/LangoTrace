# 阅读资料库搜索与回收站分页隔离

状态：Verified
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02

用户授权分支开发、调度重叠验证、定向测试和节约 CI。基线 3d179312。按规范 004、009、012 和阅读参考映射检查三端共享的阅读库。Readest、LinguaCafe 对应阅读场景，现有 UIKit 块渲染备忘录不涉及列表查询。页面仍沿用已有空态、重试和回收站交互，不增加页面、外部服务、权限、数据迁移和依赖。

## 严格方案自审核记录

第一轮。当前两个列表共用 listGeneration，搜索、筛选会使回收站首屏失效，取消回收站翻页，重新发布旧快照。回收站入口只在列表非空时显示。任一首屏失败会丢弃另一份成功结果。拆分两个列表的代次、首屏状态和翻页生命周期。完整刷新同时发起独立读取，搜索或筛选只更新活跃列表。错误优先显示，重试刷新两者。切换空间或新完整刷新使旧结果失效，不因一个分组未加载显示整库为空。

第二轮。保留相同 ID 的跨空间与来回切换防护，防止已取消的防抖任务晚启动、新刷新与翻页互相覆盖、单侧成功清空另一侧错误。异步替身不能用固定延迟决定谁先到。测试应显式挂起、确认请求和释放，且能在任务取消后模拟迟到返回。局部刷新不得重复读取回收站。三端仍由 ReadingLibraryFeedback 呈现失败。阅读进度、导入、编辑和正文渲染不改。

## TDD 与验证

在 UI 包 ReadingDeletedLibraryStoreTests 和 ReadingLibraryStoreTests 先复现搜索吞掉回收站首屏和续页、单边失败吞掉成功内容等。用门控替代 20 和 300 毫秒延迟，覆盖空间切换和旧查询。运行 swift test --package-path Packages/LangoTraceUI --jobs 2 --filter 'ReadingLibraryStoreTests|ReadingDeletedLibraryStoreTests|ReadingRecoveryTests|ReadingEditorConsistencyTests'、SwiftFormat、SwiftLint、文档检查。审查规范 012、回归手册并保留 UI 验收风险。不改数据库、权限或启动路径，日常定向审查即可。

## 部分成功的补充审查

独立回填后，一次软删或恢复若已提交，原列表刷新失败而目标列表成功，旧行可能同时出现在两边并保留失效操作。提交成功且空间会话一致后先删除原列表中该行，再完整刷新。提交失败保留原行，恢复错误归回收站，活跃列表筛选不能清除此错误。补充同一空间再次完整刷新、原空间迟到错误及重试检查。

## 实施与定向审查

- 旧实现的四个场景触发十个断言失败。首屏期间搜索清空回收站、搜索打断回收站续页、任一首屏失败丢失另一侧结果。按列表单独提交读取结果，错误状态优先于加载和空态，完整刷新会取消待执行的筛选。现有重试只重新读取。
- 测试替身用显式开始和释放信号代替两个 20 毫秒和两个 300 毫秒的延迟。旧续页任务即使收到取消也会等待显式释放，以便确认新页面出现后才收到旧结果。额外检查新请求先成功、原空间迟到失败、切走再切回同一空间。
- 单边刷新失败还复现三个断言，恢复错误被搜索清空、完成删除或恢复的行仍存在两处。提交后先清理原列表行。失败时保留行并按所属列表记错。
- 本机 UI 包 --jobs 2，聚焦 ReadingLibraryStoreTests、ReadingDeletedLibraryStoreTests、ReadingRecoveryTests、ReadingEditorConsistencyTests、ReadingLibraryProjectionTests、ReadingLibraryProgressPresentationTests、ReadingViewportTests，共 81 项通过。其中七项并发和部分失败场景用 --skip-build 重复五轮通过。SwiftFormat 0.64.8 通过，SwiftLint 无错误，原有两个长文件和一个长测试类型仍有长度警告。
- 核对三端入口和共用 ReadingLibraryFeedback。更新规范 012、回归手册。没有改变视图布局、公共接口、持久化、AI 发送或权限。未在真机上手动验收网络无关的超大资料库滚动、回收站展开和软键盘交互。
