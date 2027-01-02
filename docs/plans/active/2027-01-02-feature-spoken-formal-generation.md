# 日常口语与正式书面生成风格

状态：In Progress
自审核状态：Reviewed
类型：feature
创建日期：2027-01-02
最后更新日期：2027-01-02

## 目标与依据

按用户授权在 #161 `d7c1fc5e` 上独立推进。已核对产品主参考 §9、Prompt 工作流、规范 005、008、009、ADR-005、Prompt 目录、既有简单入门提示词、选择器与失败恢复方案。沿用详情页既有菜单、按空间保存的偏好、显式生成、现有权限与八种界面语言。复核发现 iPad 和 Mac 的预览缓存始终使用默认生成 ID，选择其他模式后与真实请求不一致。

## 方案自审核

1. 增加 `builtin.learning_material.generate_spoken.v1` 和 `builtin.learning_material.generate_formal.v1`，版本 1，任务 learningMaterialGeneration，沿用 learning_material.v1 与现有解析器。只变换语域，不凭空加入对话、收件人或新事实。保留原自然和简单的提示词字节。英文原文和中文审阅版登记在 Prompt 目录。
2. 按同一有序枚举组织渲染、目录和 App 菜单。无 ID 默认自然表达，未知或跨任务 ID 不能借用默认提示词发送。现有选择器交互不变。预览只在已有缓存投影副本上应用已登记 ID，不污染缓存。禁止曝光未知 ID、正文和凭证。
3. 仅发送当前记录正文、来源、母语与目标语代码、学习等级和长度桶。不附带历史、照片、音频、OCR 或个人记忆。不改变提交数据格式、重分析和已有结果，不增加自动生成或新网络权限。不引入自定义模板。
4. 先测试目录、渲染和模拟 HTTP 请求与结果元数据、跨任务拒绝、八种语言、选择后主动生成及预览。运行 AI 的 PromptPreset 与 LearningMaterialGenerationService 聚焦测试，UI 的 PromptPresetSelection、ThreePlatformPresentationCopy、PageClosureState、RequestPreviewStore 聚焦测试，macOS 装配仅选请求预览测试。用现有缓存单包本地测试，禁用全量与 CI。检查文档、格式与组合分支。真实模型语域质量、读屏和设备呈现仍需人工验收。
