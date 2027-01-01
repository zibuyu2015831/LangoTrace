# CI 缓存读写范围专项审查

- 审查类型：专项审查
- 日期：2027-01-01
- 启动时间：2027-01-01
- 完成时间：2027-01-01
- 代码快照：`20caff0dd1824e3bc82a5281c5103b7888423726`
- 状态：Verified

## 1. 触发原因

多条并行 PR 上传同键但作用域互不相通的 SwiftPM 构建目录。抽样 #116、#117 验证上传耗时，目标是保留检查并减少额外 I/O。

## 2. 审查范围

检查 `.github/workflows/ci.yml`、验证范围脚本、规范 009、CI Runbook 和测试目录。参考 [GitHub 缓存作用域](https://docs.github.com/en/actions/reference/workflows-and-actions/dependency-caching#restrictions-for-accessing-a-cache)。

## 3. 相关源码、脚本和配置

`verify` 作业拆分 `actions/cache/restore@v4` 和 `actions/cache/save@v4`。匹配键与路径不变。`Tests/Tooling/test_verify_script_contract.py` 增加约定检查。

## 4. 结论摘要

PR 和手动分支仍可读取可用的缓存，只有 main 或 dev 上通过验证的非 PR 运行可写回未精确命中的缓存。工作流触发策略、包集合和三端验证范围不变。

## 5. 问题清单

CI-1（P2）一次性合并引用缓存占用空间并延迟完成。#116、#117 分别耗时 52 和 15 秒上传。定位与对照见[方案 93](../../../plans/done/2027-01-01-93-chore-pr-cache-policy.md)。

## 6. 文档修改记录

已将还原、保存、漏命中和复核方法写入 CI Runbook。没有改变必须通过的检查或发布规则。

## 7. 用户澄清

用户明确要求减少耗时的全量验证并发推进。未调整可见性、手动触发额外构建或清理既有缓存。

## 8. 延后项和原因

非 PR 写回需要共享分支手动运行或已有显式 CI 触发。保留该验证项，避免为验证上传单独运行全量构建。

## 9. 验证命令与结果

本机 28 项 Python 工具测试通过，Ruby 解析 YAML 通过。另用本地真值表模拟 108 种输入组合。Verified 限于配置与工具验证，实际平台行为以 GitHub 运行记录为准。

## 10. 剩余风险

同一个 PR 多次重跑可能重复编译。缓存没有命中时所有检查照常执行。排队时间由远端 runner 的可用性决定。
