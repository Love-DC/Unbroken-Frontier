# MVP-05A 最终报告：本地存储与实体搬运（Issue #74）

## 1. 交付概况

| 项目 | 值 |
| --- | --- |
| Issue | #74（MVP-05A 本地存储与实体搬运） |
| 分支 | `feat/issue-74-mvp05a-local-storage` |
| 基线 | `origin/main` = `2480ff7c7a786023893544e2d97be3200519bb99` |
| 实际测试 HEAD | `cb5e49589b8dce80905df566e006243c0901fdc2`（首轮矩阵）；`d18ff39fd6230e4467dfd142ad58411d0b76796b`（复审修复，见 §7） |
| Godot | `4.7.2.stable.official.ed1daf0bf` |
| 结果 | storage 79/79 + GUI 两档各 24/24 + 跨进程 2/2 & 6/6 通过；复审修复后 storage 85/85；既有基线 2 项仍红（详见 §5） |

代码提交：

| 提交 | 内容 |
| --- | --- |
| `919c981` | 实现前接口差距映射文档 |
| `e6bd9ee` | 存储建筑、库存账本、物理搬运、HUD 容量与取出动作、测试驱动 |
| `e8de0b2` | 测试驱动退出前排空 chunk 任务（避免引擎退出挂死） |
| `7cb33f3` | 建筑登记表期望值补入 `wood_storage` |
| `cb5e495` | GUI 坐标往返断言去重命名（首轮矩阵测试 HEAD） |
| `d18ff39` | **复审修复**：v6 解码拒绝仓库未接受的物品 + 6 条新断言（复审修复测试 HEAD） |

## 2. 已实现

- **存储设施**：`BuildingTypes.TYPE_WOOD_STORAGE`，1×1、4 `wood.log`、6s、容量 80 单位、只接受 `wood.log`、完工后阻挡移动、交互格在南侧。所有数值集中在建筑类型表，没有散落的常量。
- **库存账本**：`ColonyState` schema 6，按建筑 ID 的整数账本。`add_storage` / `remove_storage` 带提交时闸门（未完工、非仓库、不接受的物品、0/负数、满仓、空仓全部拒绝）；容量按单位计算，超量部分不吞掉。
- **唯一归属**：账本只记录"在某个建筑里"的物品；任何移动都必须经过 `remove_cargo` / `add_cargo` 与搬运工作，没有平行库存、没有全局物品池、没有预留字段。
- **实体搬运入库**：完工仓库成为 `WorkSettings.JOB_HAULING` 的候选目标，复用现有 `WorkScheduler` claim、`colonist.gd` 的 `WORK_HAUL` 与既有寻路；殖民者必须真的站在交互格才提交。
- **实体取出**：右键仓库出现「取出 1 个木料」，走同一条 claim/寻路管线；取出的物品落地成堆，库存立即扣减。
- **容量可读**：HUD 站点区新增「本地仓储」段，显示 `类型 建筑 ID 已存/容量 剩余`。
- **存档与迁移**：v5 → v6 只给已有仓库补空账本，其他字段不动；v6 严格解码拒绝未知 owner、负数、重复 owner、v5 夹带 `storage`，并拒绝**全局有效但该仓库类型不接受**的物品（`storage_accepted_items(type_id)`，复审修复）。
- **保留蓝图材料搬运**：蓝图（包括仓库自己的施工账单）仍走原来的蓝图投递分支；只有**完工**仓库才会被存储分支接管。
- **占位表现**：仓库使用现有建筑占位块，没有新增美术资产。

## 3. 已测试

| 范围 | 结果 |
| --- | --- |
| 账本规则、容量、原子性、故障注入（3 类）、守恒 | `storage_full` 79/79 |
| 存档往返（同进程） | `storage_full` 内 `persist_*` 5 条 |
| 保存 → 退出 → 新进程读档 | `storage_prepare` 2/2 + `storage_verify` 6/6 |
| 区块卸载 / 重载 | `storage_full` 内 `chunk_*` 6 条 |
| 存档槽隔离 | `storage_full` 内 `alt_*` / `switch_*` / `slot_*` 4 条 |
| 真实 GUI：建造、入库、看容量、取出 | 1280×720 24/24、900×600 24/24 |
| 蓝图搬运回归 | `headless_haul` 31/31 |
| 其他相关回归 | cargo 49、build 66、building_research 201、persistence 178、food 88、rest 83、autonomous_work 75、player_hud 43、simulation_clock 27，全部 exit 0 |

GUI 实测 viewport 与 `--resolution` 一致（1280×720 / 900×600，screen 1920×1080）；截图 6 张 × 2 档，见 `runs/head-cb5e49589b8d/gui_*/shots/`。

## 4. 未测试 / 明确不做

- 生产设施、配方、`wood.plank`、production 工作类别：Issue #74 明确排除。
- 多物品类型、堆叠上限、容量升级：当前只有 `wood.log` 与固定 80 单位。
- 仓库拆除时的物品掉落：当前直接拒绝拆除有库存的仓库（不销毁物品），"拆除经济"未设计。
- 存储 UI 详情面板：只在站点文本区显示容量，没有独立的仓库窗口。
- 性能/大规模仓库压测：未做，不在本切片。

## 5. 遗留问题

1. **既有基线红（非本分支引入）**
   - `headless_ground_items`：48/51，3 条 chunk 兼容性断言失败。
   - `headless_placement_legality`：17/25，本地化错误文案与断言期望不一致（Issue #52 基线）。
   - 已在未改动的 `main`（`2480ff7`）上复现同样结果，对照日志见 `baseline-main/`。
2. **既有 HUD 重叠**：900×600 下殖民者条与左上「建造 / 殖民者・工作」按钮重叠；main 上同样存在（与 PR #71 验收截图一致），本切片未改动。
3. **import 期既有解析错误**：`power_grid.gd` 三个 `BuildingTypes` 静态方法缺失；该脚本不属于本切片，main 同样存在。
4. **一次瞬时引擎崩溃**：首次整轮运行时 `headless_autonomous_work` 在 `world created` 后段错误（exit 139，无断言执行）；单跑与后续整轮均 75/75 通过，原始记录保留在 `runs/head-cb5e49589b8d/attempts/`。
5. **测试驱动退出**：曾因 chunk 生成任务未排空导致引擎退出挂死，已在驱动内等待 60 帧修复（仅测试驱动，非生产逻辑）。

## 6. 边界与合规

- 未合并 PR、未修改 `main`、未关闭 Issue。
- 未改写既有系统：建筑、`ColonyState`、`ChunkData`、cargo、`WorkScheduler`、`NavigationService` 均复用；新增的是一个建筑类型、一个子账本、一个工作消费分支和一个 HUD 行。
- 所有 Godot 进程使用独立 APPDATA，日常存档未被读写。

## 7. 复审修复（PR #75 审查意见）

| 项目 | 值 |
| --- | --- |
| 审查意见 | [#issuecomment-7534549712](https://github.com/Love-DC/Unbroken-Frontier/pull/75#issuecomment-7534549712) |
| 修复提交 | `d18ff39fd6230e4467dfd142ad58411d0b76796b` |
| 改动范围 | `godot/scripts/world/colony_state.gd`（+7 行）、`godot/scripts/dev/storage_driver.gd`（+29 行，测试） |
| 实际测试 HEAD | `d18ff39fd6230e4467dfd142ad58411d0b76796b` |
| 结果 | `storage_full` 85/85、`storage_prepare` 2/2、`storage_verify` 6/6、`persistence` 178/178、`cargo` 49/49、`haul` 31/31、`build` 66/66，全部 exit 0 |
| 证据 | `runs/head-d18ff39fd623/`（含 `negative_control_without_fix/`） |

问题：v6 解码只校验物品 ID 全局有效，`ore.iron` / `food.berry` 可进入 `wood_storage`；运行时的 `can_accept_storage()` 与 `can_remove_storage()` 都按接受集合拒绝，于是这种库存永远无法通过正常玩法取回。

修复：每条 item row 在写入解码局部变量前校验 `BuildingTypesScript.storage_accepted_items(type_id).has(item_id)`，否则 `_reject("storage[...] does not accept item '...'")`。未改动编码、迁移、容量与计数规则，未重构解码流程。

测试：新增 6 条断言（合法 `wood.log` 正向控制、`ore.iron` 与 `food.berry` 两条负向、以及「失败解码不污染已有实例」的三条：先解合法载荷 → 快照 → 解夹带载荷被拒 → `serialize()` 逐字符相同且库存仍为 3）。

反向对照：只撤掉那 7 行、保留新测试，同一条 `storage_full` 得到 81/85、4 条 `[FAIL]`、exit 1；恢复修复后 85/85、exit 0。产物在 `negative_control_without_fix/`。

GUI 未重跑：改动只影响解码拒绝路径，GUI 走新建世界与实时账本 API，同一 `deserialize()` 已被 `storage_full` 覆盖；首轮 GUI 矩阵不受影响。
