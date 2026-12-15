# MVP-04C：殖民者健康与死亡状态门

## 状态

已由 #110 集成、并随 #112 进入 main；本说明保留该切片的实现边界与历史验证记录。产品方向（首版包含健康并可因明确危险受伤）来自已批准的整体设计；100 点上限/初始值与 0 点死亡是可调整的原型技术默认，不代表最终平衡结论。后续主线存档 schema 已扩展至 10，健康账本随迁移继续保留。

## 实际变更

- `ColonyState` 增加稳定殖民者 ID 对应的健康账本与严格的 `apply_damage` 接口。无效、非正数、非有限或未知持有者的伤害会被拒绝；健康降至 0 后 `is_alive` 返回 false。
- ColonyState 子 schema 在本切片从 7 升至 8（主线后续已升至 10）。新字段为显式有序健康记录；v1–v7 迁移时由 controller 为当前殖民者创建满血记录，旧版本携带 health 字段会按防字段夹带规则拒绝。当前 schema 读档后，必须先与殖民者名单核对并确认每人都有健康记录；缺少记录视为存档不完整，不得由初始化逻辑补成满血。
- Controller 提供唯一 `apply_colonist_damage` 入口。死亡会停止殖民者、清除自动/手动工作预留；自动工作和进食分配跳过死者。死亡殖民者不可移动，食物与精力时钟也不再推进。
- 殖民者详情显示健康百分比，死亡活动显示本地化 `Dead`。
- 本切片不生成危险事件、不实现战斗/治疗/被动恢复；SDD-06 威胁和战斗后续接入 controller damage entry。

## 健康账本完整性门（PR #97 修订）

PR #97 提交 `35c132ed3e8c8742f59e0057db0b0b14c29a65c2` 增加当前 schema v8 健康账本完整性门：载入后按殖民者 roster 核对所有记录，缺行时拒绝采用存档；旧 schema 仍允许在迁移时初始化满血。测试新增“当前 schema 缺少一个殖民者健康行时阻止采用”和“完整 schema v8 roster 校验通过”两项覆盖。该完整性与迁移语义已保留在主线 `colony_state.gd` / `test_health_state.gd` 中。

## 历史验证记录（对应 PR #97 前一 HEAD `a271f1d17f9969e9cc798a8c95fccf2e0e6157d9`，不覆盖后续主线扩展）

Godot 4.7.2 stable 控制台版。

| 命令/场景 | 实际结果 |
|---|---|
| `--headless --path godot --script res://scripts/world/test_health_state.gd` | exit 0，15/15 |
| `--headless --path godot res://scenes/dev/health_loop_test.tscn` | exit 0，10/10；真实 controller damage → death → work/movement stop → save/load death persistence。 |
| `--headless --path godot res://scenes/dev/cargo_test.tscn` | exit 0，49/49 |
| `--headless --path godot res://scenes/dev/food_loop_test.tscn` | exit 0，88/88 |
| `--headless --path godot res://scenes/dev/storage_test.tscn` | exit 0，85/85 |
| `--headless --path godot res://scenes/dev/production_test.tscn` | exit 0，138/138 |
| `--headless --path godot res://scenes/dev/build_test.tscn` | exit 0，66/66 |
| `--headless --path godot --script res://scripts/world/test_save_roundtrip.gd` | exit 0，报告 `ok=true`（版本不匹配案例为预期拒绝） |
| `--headless --path godot res://scenes/dev/rest_loop_test.tscn` | exit 1，83 项中 2 项失败：初始化等待区块激活期间模拟时钟前进，初始精力断言读到约 99.9987；其余 81 项通过。 |

未运行 GUI 实机测试。测试进程退出时 Godot 仍打印既有 `Capture not registered: 'beehave'` 清理错误；专项断言结果如表，不将清理输出隐藏为全绿。

## 待后续接入

- 将腐化威胁实际伤害殖民者，并展示伤害来源/战斗反馈。
- 定义重伤阈值、倒地/救援、治疗与死亡对象的玩家处理方式；本切片只在 0 HP 判死。
- GUI 验证死亡卡片、死亡后的工作 claim 释放，以及存档重启后死亡者保持不动。
