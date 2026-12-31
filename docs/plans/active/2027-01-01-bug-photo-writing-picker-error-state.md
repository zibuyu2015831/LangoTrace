# 照片写作选择器失败状态

状态：Implemented - Pending focused test
类型：bug
创建日期：2027-01-01
最后更新日期：2027-01-01

## 目标

照片选择器读取失败时向用户显示明确状态，保留重新选择照片的恢复路径，不再静默返回空白编辑页。

## 方案自审核

- 失败发生在 `PhotosPickerItem.loadTransferable`，属于本地媒体读取失败，不应伪装成用户未选择照片。
- 使用轻量 `PhotoWritingPhotoLoadState`，不把底层错误文本直接展示给用户。
- 取消和新选择仍通过现有 generation task 机制处理，取消不会显示错误。
- 不新增 AI 外发、数据库 migration 或媒体存储路径。

## TDD 与验证

- 新增 `PhotoWritingPhotoLoadStateTests`，覆盖失败状态与其他加载状态的区分。
- 运行 `swift test --package-path Packages/LangoTraceUI --filter PhotoWritingPhotoLoadStateTests`。
- 运行 `scripts/check-docs.sh` 和本地化 JSON 解析检查。

## 剩余风险

- PhotosPicker 的真实系统失败只能在设备 / 模拟器人工验证，单元测试覆盖状态模型和编译路径。
