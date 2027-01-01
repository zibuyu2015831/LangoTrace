# 清理重复的换机 UI 任务方案

状态：Verified
类型：docs
自审核状态：Reviewed
创建日期：2027-01-01
最后更新日期：2027-01-01

## 变更

换机 UI 任务方案已经归档到 docs/plans/done/2027-01-01-45-feature-device-transfer-ui.md。此前归档脚本误把已移动文件重新写回 docs/plans/active/，形成同名双份。删除 active 副本，保留 done 版本及其验证记录。

## 验证

纯文档清理。运行 scripts/check-docs.sh、git diff --check，不运行 Swift 包测试或全量构建。
