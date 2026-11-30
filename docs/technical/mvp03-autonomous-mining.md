# MVP-03：殖民者自主地表采矿工作循环

基线：`origin/main` @ `2e6a712`（MVP-02C-A 已合入，另有独立的 `power_grid.gd`，未接入玩法）。
分支：`feat/mvp-03-autonomous-mining`。状态：实现与验证完成，待审查，不合并。

## 1. 范围

本次只增加「殖民者按工作开关自主寻找并开采已发现的地表矿」这一可玩增量。没有触及地下电网、扫描器、深钻、建筑消耗或 AI 框架。

## 2. 实现

### 2.1 工作开关与存档

新增 `scripts/world/work_settings.gd`（`WorkSettings`，纯数据）：

- `enabled` 字典按殖民者场景索引记录开关；`serialize()` 输出 `{"version":1,"auto_mine":[…]}`。
- 缺省/空 payload 表示「全部关闭」，因此 MVP-03 之前的 v1/v2/v3 存档都能直接读入，且不会突然开始自动采矿。
- 非空 payload 严格校验：版本必须为 1、索引必须是 `[0,64)` 的整数（JSON 浮点 `1.0` 可接受）、不得重复；解码进临时字典后才赋值，`last_error` 写明具体规则。

`WorldSave.save_world()` 增加第 7 个可选参数 `work_settings`，**版本号保持 3**：旧调用点不传也照常产出合法 v3 存档。`save_world()` 的回读校验会重新解码该字段；`load_world()` 增加 `_validate_work_settings()`，损坏的 payload 导致整档失败。`_verify_written()` 同样检查写出的字段可解码。

### 2.2 自主循环

`Colonist` 增加 `auto_mining` 标记与 `command_auto_mine()`；后者直接调用原有 `command_mine()`，只额外标记来源，移动、到达、周期、`work_cycle_finished` 全部复用现有逻辑。`cancel_work()` / 手动采矿 / 研究命令都会清掉该标记。

`colony_exploration.gd` 增加：

- `set_auto_mine(index, bool)` / `toggle_auto_mine(index)` / `auto_mine_enabled(index)`；`M` 热键切换当前选中殖民者，HUD 显示 `mine:AUTO-MINE / SEEKING / OFF` 与操作提示。
- 每 10 帧扫描一次空闲且已开启开关的殖民者。玩家下达的移动/手动采矿/研究命令优先级更高，循环只在真正空闲时接管。
- 候选只来自 `ExplorationState.explored_keys()` 与 `get_remembered_ore()`；**不读取实时区块做目标发现**，所以未探索格上的矿、以及「已探索但记忆为空而实时区块有矿」的陈旧格都不会被选中。目标还需位于当前 active 区块，避免走向无法完成的死路。
- `_mining_claims`（格 key → 殖民者索引）保证一格只被一人认领；手动采矿也计入占用。玩家改命令、矿采空、失败、关开关、换槽/读档都会释放认领。
- 失败或目标失效时给该格 5 秒重试冷却，之后重新选目标；没有候选就原地空闲，不游走。

`_apply_mining_cycle()` 在「目标不可见 / 采矿失败」时写重试冷却再取消工作；采空后迷雾刷新会把记忆同步为 0。

### 2.3 玩家控制

在当前 dev 场景（以及复用该 controller 的所有场景）：

- 左键选中殖民者，`M` 切换该殖民者的自主采矿；
- HUD 逐人显示采矿状态，右键手动移动 / 手动采矿保持原样；
- 选中殖民者后按 `M` 与测试调用的 `set_auto_mine()` 是同一条代码路径。

## 3. 测试

新增 `scenes/dev/auto_mining_test.tscn` + `scripts/dev/auto_mining_driver.gd`，模式 `full / prepare / verify / broken-start`。测试只通过既有公开接口与明确标注的 test-only 钩子搭建场景；这些钩子不在输入路径上。

覆盖点：开关独立性、关闭时不移动、未知矿不被选中、陈旧记忆矿不被选中、自主发现并采矿、记忆刷新、采空后改选、无目标空闲、多人互斥、仅一个目标时第二人空闲、手动命令覆盖、存档往返、旧档缺省、坏档拒绝、跨进程恢复、坏档启动 fail-closed。

## 4. 已知限制

- 目标格必须位于当前 active 区块；相机没有跟随未选中的殖民者时，远离相机的已探索矿不会被选中（采矿本身也要求 active 区块）。
- 没有寻路：直线移动到邻格，遇到地形障碍仍可能停在原地，5 秒冷却后会换目标。
- 工作开关按场景索引保存；运行中改变殖民者数量/顺序会让旧开关落到别人身上（原型阶段固定两人）。
- 手动移动后，开关仍开启的殖民者到达后会重新接管自主采矿；需要暂停请先按 `M` 关闭。
