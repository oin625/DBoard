# 发布后核验记录残留：排查与修复

D024 的上线清单已全部完成，开发与发布历史也覆盖 C001/C002，但旧 execution 仍停在 developing，范围指纹没有覆盖后续变更。用户确认已上线后仍看到“需求已变更 · 需重新核验”。

## 已确认原因

- 专用 `--change-impact` 与人工联调状态在提交 `9f36d05`（2026-12-03 18:01:20 +0800）加入。前一版本只有阶段回写，无专用变更分类。D024 的 C001/C002 主要修复及 info 契约预发发布发生在此前，不能把这些旧轮次全部判定为违反后来的协议。
- 新版 `report` 仅在调用 `update_execution` 且带 stage/impact 时检查核验。只有 summary/details、交接摘要和发布勾选时，会保存进度并返回 success/local_saved，即使 change_review_pending 仍为 true。这允许新规则下多轮反馈继续保存而不补核验。
- 旧参数校验禁止 impact 与 stage 同时提交。已有实现也只能先按 implementation 回退 developing，清除人工阶段，再分别补开发与页面核验。本次 D024 的回写实际遇到 INVALID_ARGUMENT、随后恢复 testing-passed 又遇到 DEBUG_PAGE_NOT_READY，证明协议会制造阶段回退。
- D024 的旧执行记录没有包含后续变更；历史 63/64 有实际查询及用户确认提交响应、69 有报价恢复、70 有发布分支合并与定向回归、73/74 有线上网关回读。这些事实存在，不应重复开发或发布。

未取得当时完整 AI 工具调用轨迹。因此可以确认漏回写和允许遗漏的协议路径，不能确认每轮 AI 实际收到哪一版指南，或推断模型的内部判断。排查开始时，安装 CLI 与修改前仓库 Tools/dboard_ai.py 的 SHA-256 一致。

## 修改

1. context/show/report 返回 workflow_check：区分保存成功、上线事项全勾选、仍需 AI 处理的核验动作。
2. 普通新进度遇到残留核验返回 VERIFICATION_REQUIRED，原子拒绝写入。实际缺证据时可用 defer-verification 保存进度与原因；原因绑定当前范围和代码版本，不清除标记，下一轮继续展示。清单或仓库事实仍可独立保存，但返回剩余动作。
3. 已有实现允许 implementation + development-complete + expect-code 原子核验；保留当前范围由用户确认且无未解决问题的人工联调阶段。错代码、未核验页面、未解决联调问题不被跳过。
4. 界面在非空上线清单全勾选且核验残留时显示“上线事项已完成 · AI核验记录待补”，说明责任在 AI；不改用户勾选、不自动验收。
5. 更新随应用分发的反馈指南，要求检查 workflow_check，并明确既有实现和证据不足的两条路径。

## 验证

- 新回归先在修改前复现：发布普通进度成功绕过核验、返回缺少剩余动作、原子分类与阶段被拒绝。
- 62 项 CLI 回归通过，覆盖变更、普通反馈、摘要与 CR。
- 11 项 Swift DemandDebuggingTests 通过，验证 CLI 与面板阶段一致、人工联调保留、发布记录保留，以及错误或旧代码不能当成核验通过。
- 本机增量 Release 构建按 AGENTS.md 的 Tools/build_app.sh 执行；当前产物含新标签。

修改位于现有 DBoard 工作区，原有其他未提交修改保留；本次不涉及生产业务操作。经用户授权，已同步 Release 二进制、CLI 与配套指南到本机安装包，使用原证书签名并正常重启。CLI 和两份指南的 SHA-256 均与仓库一致，运行进程已确认；本机 dboard-ai show D024 返回 workflow_check.complete=true、release_complete=true，两个待核验标记均为 false。旧二进制与资源备份位于 .build/local-update-backup-verification-20261209。

用户已授权今后 D板修复验证通过后直接同步到本机并正常重启，无需再次询问；该偏好已保存到本仓库 AGENTS.md。
