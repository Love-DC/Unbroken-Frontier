# MVP-05-B 最终报告：木工作坊与真实木板产出（Issue #77）

## 1. 交付概况

| 项目 | 值 |
| --- | --- |
| Issue | #77（MVP-05B 木材加工与真实木板产出），父 Issue #55 |
| 分支 | `feat/issue-77-mvp05b-wood-plank` |
| 基线 | `origin/main` = `c0dacf5c4838b441abddaefabef8f8e48f1cf32c` |
| 实际测试 HEAD | `5c96e31287d0c8c64bcb37b576d26e97c846bc90`（本轮测试工作树含下述新增测试改动，生产代码未变） |
| 父提交 | `45ee8558e9ba19f5d714d95819e130b1d562fb47` |
| Godot | `4.7.2.stable.official.ed1daf0bf` |
| 结果 | `production_full` 138/138；原有跨进程 3/3 & 7/7；新增 carrier 跨进程 14/14 & 21/21；两档 GUI 各 27/27；17 个相关回归中 15 个全绿、2 个既有基线红（见 §5），无新增失败 |
| 精确提交验证 | `b49dadbdaca39c10addaff97f7c12f497ffb2f9a`（全新 `E:/UF-pr78-final-b49` 隔离 worktree，测试前 `git status --porcelain` 为空，仅重跑 carrier 两进程） |

代码提交：

| 提交 | 内容 |
| --- | --- |
| `c79408f` | 实现：物品 / 配方 / 建筑 / 工作身份 / schema 7 / 生产工作流 / HUD / 本地化 / 验收驱动 |
| `29422ad` | 登记表期望随 Architect 功能分类新增一行而更新（测试侧，非产品逻辑） |
| `b49dadb` | 新增非首位 carrier 的跨进程回归测试与验收脚本；**未修改任何生产代码**（上述完整矩阵所在提交） |
| 本次 | 在精确提交 `b49dadb` 的干净 checkout 上补跑两个 carrier 进程并提交证据；未改测试、脚本或生产代码 |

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
| **新增：非首位 carrier 跨进程恢复** | `carrier_prepare` 14/14 + `carrier_verify` 21/21，均 exit 0 |
| **精确提交验证（干净 checkout）** | `b49dadb` 上 `carrier_prepare` 14/14 + `carrier_verify` 21/21，exit 0；仅这两个测试，未重跑完整矩阵 |
| 真实 GUI：建造、右键开单、工人取料、地面木板、搬运回库、HUD 生产行 | 1280×720 27/27、900×600 27/27，viewport 与请求一致 |
| 相关既有回归 | storage 85、haul 31、cargo 49、build 66、building_research 201、persistence 178、food 88、rest 83、autonomous_work 75、player_hud 43、simulation_clock 27、work_identity 120、readability 69、art_scene 60，全部 exit 0 |

两种口径必须区分：上表的 `production_full`、原有 prepare/verify、GUI 与全部相关回归是在
`E:/UF-pr78-carrier-recovery` 上以 `5c96e31` 为基准、包含当时尚未提交的新增测试驱动改动的工作树中
完成；生产代码与该基准一致。本次精确提交验证则在 `E:/UF-pr78-final-b49` 的干净 `b49dadb` checkout
上执行，只重跑新增的两个跨进程测试，没有重跑完整矩阵。

### 新增 carrier 跨进程测试覆盖

`godot/scripts/dev/production_driver.gd` 的 `carrier_prepare` / `carrier_verify`：

- 进程 A 在全新隔离 slot 中真实放置仓库与工坊，通过普通玩家移动命令占用 `Colonist0`，让 `Colonist1` 在两人 production 优先级同为 1 时真实地从仓库取走 1 个 `wood.log` 入 cargo；保存前断言 `Colonist0` cargo 为空、storage 已减少、claim 归 `Colonist1`、失败计数为 0、物品总量守恒。
- 进程 B 用 `--uf-autoload-save --uf-save-slot=mvp05b_carrier_recovery` 在新的 Godot 进程读档；先暂停模拟检查初始状态，再恢复调度。断言订单与 cargo 恢复、两人优先级相同且 stable ID 顺序为 `Colonist0` → `Colonist1`、旧 claim 未从存档 restored、`Colonist0` 从未领取或执行 `produce`、目标 failed-target 计数全程不增加、`Colonist1` 重新获得工作并恰好消耗 1 个原木产出 1 个木板、地面/cargo/storage/delivered 总量守恒。
- 实测结果：现有 `_measure_candidates()` 中的 carrier 过滤在该跨进程边界下有效；未修改 `_assign_work()`、调度器或任何生产代码。

精确提交验证细节见 `runs/head-b49dadbdaca3/README.md`：干净 checkout 初次直接启动两个测试时，
因缺少 Godot 生成的翻译二进制与 `.godot/imported` 贴图资源而失败（原始日志保留在
`attempt-1-no-import/`）；按此前完整验收的同一方式执行一次标准资源导入后，两进程分别为
14/14 与 21/21、exit 0。未修改测试期望、测试代码或生产代码，资源导入不是第三个测试用例。

完整矩阵与复跑方式见 `LOCAL_ACCEPTANCE.md`；原始日志与截图在 `runs/head-5c96e31287d0/`
（含两档 GUI 各 6 张截图）；精确提交干净 checkout 复跑证据在 `runs/head-b49dadbdaca3/`。

## 5. 遗留问题

1. **既有基线红（非本分支引入）**
   - `headless_ground_items`：48/51，3 条 chunk 兼容性断言（`compat_v1_additive_load` / `v2_migrate_load` / `v3_migrate_load`）。
   - `headless_placement_legality`：17/25，8 条本地化错误文案断言（Issue #52 基线）。
   - 本轮在 PR HEAD `5c96e31` 上得到上述结果；同日在父提交 `c0dacf5` 上用同一 Godot 4.7.2 与独立 APPDATA 复跑，得到完全相同的 48/51 与 17/25，且失败断言一一对应。对照日志见 `runs/head-5c96e31287d0/baseline-c0dacf5-current/`。
2. **既有 import 期解析错误**：`power_grid.gd` 三个 `BuildingTypes` 静态方法缺失；不属于本切片，`main` 同样存在，import 退出码仍为 0。
3. **HUD 900×600 既有重叠**：殖民者条与左上「建造 / 殖民者・工作」按钮重叠，`main` 上同样存在（PR #71 验收截图一致），本切片未改动。
4. **视觉细节**：木板图标是生成式占位（12×12，与既有木料/植物/浆果同风格），且可能被选中环或工人精灵部分遮挡；`gui_plank_is_painted` 断言保证它确实被绘制在可见地面上。
5. **产物落点**：优先选工坊周围「可行走 + 无建筑 + 无人站立」的第一格，全部不满足时回退到交互格。没有做「产物堆叠上限」，同一格继续产出会累加数量。

## 6. 边界与合规

- 未合并 PR、未修改 `main`、未关闭父 Issue #55。
- 未改写既有系统：建筑类型表、`ColonyState`、`ChunkData`、cargo、`WorkScheduler`、`NavigationService`、`WorkSettings` 全部复用；新增的是一个建筑类型、一张纯数据配方表、一个子记录、一个工作类别和一组控制器分支。
- 未使用 PR #57 的分支或源码快照，全部从 `c0dacf5` 重新实现。
- 所有 Godot 进程使用独立 `APPDATA` 与独立存档槽，日常存档未被读写。
- 本轮 carrier 回归通过后，按约定**没有**增加 `_assign_work()` guard、没有重构调度器、没有改动生产代码；只改测试驱动与验收脚本。
- 本次精确提交验证只新增证据与报告，未改测试驱动、验收脚本或生产代码；未新建 PR、未合并 PR、未关闭 Issue #77 或父 Issue #55。
