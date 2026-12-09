# MVP-05-B 最终报告：木工作坊与真实木板产出（Issue #77）

## 1. 交付概况

| 项目 | 值 |
| --- | --- |
| Issue | #77（MVP-05B 木材加工与真实木板产出），父 Issue #55 |
| 分支 | `feat/issue-77-mvp05b-wood-plank` |
| 基线 | `origin/main` = `c0dacf5c4838b441abddaefabef8f8e48f1cf32c` |
| 实际测试 HEAD | `29422ad6a676f731d6bc82ebde992ef1faeaa5c1` |
| Godot | `4.7.2.stable.official.ed1daf0bf` |
| 结果 | 新增 `production_full` 138/138、跨进程 3/3 & 7/7、两档 GUI 各 27/27；16 个相关回归全绿；仅 2 个基线红保持不变（见 §5） |

代码提交：

| 提交 | 内容 |
| --- | --- |
| `c79408f` | 实现：物品 / 配方 / 建筑 / 工作身份 / schema 7 / 生产工作流 / HUD / 本地化 / 验收驱动 |
| `29422ad` | 登记表期望随 Architect 功能分类新增一行而更新（测试侧，非产品逻辑） |

## 2. 按 Issue #77 Scope 逐条交付

| # | Scope 要点 | 落地位置 | 说明 |
| --- | --- | --- | --- |
| 1 | 新增 `wood_workshop` 建筑 | `building_types.gd` `TYPE_WOOD_WORKSHOP` | 2×1、8 `wood.log`、10s、阻挡移动、交互格南侧、`function` 分类；复用现有占位方块表现，未等新美术 |
| 2 | 新增稳定 ID `wood.plank` | `item_types.gd` `ID_WOOD_PLANK` | `is_valid_id` 接受；`player_text` 与本地化表提供名称；`item_view` 追加一列生成式图标（木板），不改动既有列顺序 |
| 3 | `wood_storage` 接受集合加入 `wood.plank`、容量不变 | `building_types.gd` `wood_storage.storage_items` | 仍为 80 单位；集中在一处，账本容量逻辑未改 |
| 4 | 一条固定配方 `wood.log → wood.plank`，数值集中、原型、无电力 | `godot/scripts/world/recipe_types.gd`（新） | `seconds: 4.0`、`input 1`、`output 1`；建筑类型只写 `production_recipe: "plank"`，控制器不硬编码配方数值 |
| 5 | 一个订单启停开关（无配方选择、无队列） | `command_set_production` + 右键 `production_toggle` | 菜单文案随状态切换「开始 / 暂停生产订单」；未完工时菜单不给开关并给出「That workshop is not finished yet」 |
| 6 | `production` 作为 WorkSettings 工作身份，旧 v5 缺行读 0 | `work_settings.gd` `JOB_PRODUCTION` + `KNOWN_JOBS` | WorkSettings schema 仍为 v5；缺失优先级按 0 处理，有专门断言 |
| 7 | 工人真实走到仓库取料入 cargo，再走到工坊工作 | `colony_exploration.gd` `_apply_production_fetch_cycle` → `produce` 段 | 先 `remove_storage` 再 `add_cargo`，失败回填仓库；随后用现有寻路走到工坊交互格。仓库减少在 cargo 增加之前发生（测试断言了顺序） |
| 8 | 周期完成时原子扣料并在地面生成真实木板 | `_apply_production_cycle` | 顺序：复核 → `advance_production` → `remove_cargo` → 地面写入 → `complete_production`；任一步拒绝都回滚到上一步状态，时钟停在完成点以便重试提交同一件 |
| 9 | 木板可被既有 hauling 回库 | 复用 `JOB_HAULING` / `_haul_candidates` 存储分支 | 无新增搬运通道；`wood.plank` 可被 MVP-05-A 取出订单取走 |
| 10 | 订单状态持久化到 ColonyState（子 schema 6→7，根 WorldSave 不动） | `colony_state.gd` `SCHEMA_VERSION = 7` | 只存 `{building, enabled, progress}`；根 `WorldSave` 结构未改 |
| 11 | 瞬时预留 / claim / 未完成周期不存档，读档释放重建；已入 cargo 的输入不复制不删除 | `colony_state.gd` 无预留字段；`production_report` 派生 | 读档后 claim 只能由活着的工人重新生成（断言 `persist_no_claim_survives_the_load` 检查 owner 必须在生产腿上）；cargo 是持久账本，读档后总物品数不变 |
| 12 | 使用现有缺美术占位 | 未新增美术资产 | 工坊用现有建筑占位块；木板用 `item_view` 的生成式图标风格 |

## 3. 设计要点

- **没有第二套库存**：木板从出生起就只存在于 `地面堆 / cargo / storage / building.delivered` 四个既有账本里，`_production` 只记录「订单开关 + 已完成秒数」。
- **没有第二套调度器**：生产目标走现有 `WorkScheduler` claim，两段工作共用同一个 key `produce:<workshop>`，因此两个工人不可能同时为同一台工坊工作，也不会把同一份输入取两次。
- **两段式而不是一次性**：取料与加工分成两条工作腿（先例是 MVP-05-A 的 `retrieve → retrieve_drop`），中途暂停或读档时输入留在 cargo，不会掉落、复制或消失。
- **失败语义按性质区分**：`_fail_work_target(..., charge)` 中，结构性失败（不在工位、仓库没了、订单已暂停、路不通）仍然计入失败上限；转账被拒绝（`produce_storage` / `produce_cargo` / `produce_input` / `produce_output`）不计入，因为账本并没有变化，订单应该能在下一次通过而不是在两次后被永久放弃。
- **守恒口径**：`地面 + cargo + storage + 蓝图 delivered` 的日志数，加上 `木板数`，在生产前后不变；已完工建筑的 `delivered` 单独作为「已被建造消耗」统计，不混进现存物品。

## 4. 已测试

| 范围 | 结果 |
| --- | --- |
| 数据层 + 账本 + schema 7 严格解码 + v6 迁移 + WorkSettings v5 | `production_full` 前 61 条 |
| 建造 → 完工 → 开单（真实搬运材料） | 9 条 |
| 生产循环、暂停/恢复、故障注入、双人争用、回库 | 60 条 |
| 同进程存档往返 | 9 条 |
| 保存 → 退出 → 新进程读档 | `production_prepare` 3/3 + `production_verify` 7/7 |
| 真实 GUI：建造、右键开单、工人取料、地面木板、搬运回库、HUD 生产行 | 1280×720 27/27、900×600 27/27 |
| 相关既有回归 | storage 85、haul 31、cargo 49、build 66、building_research 201、persistence 178、food 88、rest 83、autonomous_work 75、player_hud 43、simulation_clock 27、work_identity 120、readability 69、art_scene 60，全部 exit 0 |

完整矩阵与复跑方式见 `LOCAL_ACCEPTANCE.md`；原始日志与截图在
`runs/head-29422ad6a676/`（含两档 GUI 各 6 张截图）。

## 5. 遗留问题

1. **既有基线红（非本分支引入）**
   - `headless_ground_items`：48/51，3 条 chunk 兼容性断言。
   - `headless_placement_legality`：17/25，本地化错误文案与断言期望不一致（Issue #52 基线）。
   - 父提交 `c0dacf5` 上完全一致，对照日志见 `runs/head-29422ad6a676/baseline-c0dacf5/`。
2. **既有 import 期解析错误**：`power_grid.gd` 三个 `BuildingTypes` 静态方法缺失；不属于本切片，`main` 同样存在，import 退出码仍为 0。
3. **HUD 900×600 既有重叠**：殖民者条与左上「建造 / 殖民者・工作」按钮重叠，`main` 上同样存在（PR #71 验收截图一致），本切片未改动。
4. **视觉细节**：木板图标是生成式占位（12×12，与既有木料/植物/浆果同风格），且可能被选中环或工人精灵部分遮挡；`gui_plank_is_painted` 断言保证它确实被绘制在可见地面上。
5. **产物落点**：优先选工坊周围「可行走 + 无建筑 + 无人站立」的第一格，全部不满足时回退到交互格。没有做「产物堆叠上限」，同一格继续产出会累加数量。

## 6. 边界与合规

- 未合并 PR、未修改 `main`、未关闭父 Issue #55。
- 未改写既有系统：建筑类型表、`ColonyState`、`ChunkData`、cargo、`WorkScheduler`、`NavigationService`、`WorkSettings` 全部复用；新增的是一个建筑类型、一张纯数据配方表、一个子记录、一个工作类别和一组控制器分支。
- 未使用 PR #57 的分支或源码快照，全部从 `c0dacf5` 重新实现。
- 所有 Godot 进程使用独立 `APPDATA` 与独立存档槽，日常存档未被读写。
