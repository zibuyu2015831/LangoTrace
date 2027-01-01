# 取消 PR 的一次性 SwiftPM 构建缓存上传

状态：Verified
自审核状态：Reviewed
类型：chore
创建日期：2027-01-01
最后更新日期：2027-01-01

## 自审核

用户要求并行开发并尽量缩小验证成本。按规范 009、测试入口和 CI Runbook 复核。2027-01-01 20:31 新加坡时间 GitHub Actions API 可见 14 份缓存合计 12020189168 字节，全部最后访问时间等于创建时间。#116 与 #117 的上传分别用了 52 秒和 15 秒。按 [GitHub 缓存范围](https://docs.github.com/en/actions/reference/workflows-and-actions/dependency-caching#restrictions-for-accessing-a-cache)，其他 PR 无法取用该 PR 合并引用的缓存。

保留现有还原范围、路径、键和测试选择。仅成功的共享分支完整验证允许在没有精确命中时保存。PR 不再自动写入。现有缓存不删除。代价是同一 PR 重新运行可能需要重新编译。缓存命中不能替代任何检查，不为预热额外触发全量构建。

## 测试与风险

先在 Tests/Tooling/test_verify_script_contract.py 添加失败检查，再修改工作流。这里只调整 CI，无 Swift 行为变化。使用 python3 -B -m unittest Tests.Tooling.test_verify_script_contract Tests.Tooling.test_changed_validation_scope，另以 Ruby YAML 核对条件和顺序，复核跳过、失败、精确命中及缺失输出的行为。scripts/check-docs.sh 和 git diff --check。CI 文件变更按既有规则触发远端完整检查。核对 PR 没有上传，非 PR 路径保留手动验证项。

## 结果

测试先发现只有一个合并读写的缓存步骤。改为分开读写，保留原路径、键和范围。在工作流约定与范围判定的 28 项测试通过后，用 Ruby 解析实际 YAML，并对成功与失败、PR 与推送及手动运行、三个分支、空键与有效键、无命中与前缀及精确命中共 108 种输入进行独立逻辑核对。该核对不执行 GitHub 的表达式引擎。缓存写回使用还原时计算的主键，避免 SwiftPM 运行后锁文件变化导致键漂移。

详见[专项审查](../../review/rounds/2027-01-01-ci-pr-cache-uploads/README.md)。验证不覆盖线上共享分支写回。PR 自身需要通过 GitHub 的全部检查，运行后确认保存步骤被跳过。
