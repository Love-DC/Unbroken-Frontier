# MVP-03-B 验证记录：建材送达

- 代码 HEAD：`0e81b9b36428e27e5217628e84fa9b4bdea9d179`
- 分支：`feat/mvp-03-build`（工作区 `E:/UF-mvp03`，独立于主工作区）
- 基线：`d50b39a`（MVP-03-A 与 Issue #30 cargo 账本合并，schema 统一到 3）
- 本阶段范围：仅 B（殖民者领取搬运工作、真实 `wood.log`、材料状态可见可存档、
  搬运失败或中断不丢物品）。C（施工与功能建筑）未开始：
  `advance_construction()` 存在且受 `is_supplied()` 门控，但**没有任何作业会调用它**，
  因此本阶段的蓝图为 0% 且不会自己变完工。

## 1. 本阶段成立的规则

| 规则 | 落点 | 证据断言 |
| --- | --- | --- |
| 搬运是第四种工作，可单独开关 | `WorkSettings.JOB_HAULING` + `KNOWN_JOBS` | `haul_hauling_enabled`（默认优先级 1） |
| 蓝图缺什么就搬什么 | `_haul_candidates()` 按 `missing_materials()` 逐项生成 | `haul_report` 的 `rows[].bill` / `missing` |
| 一次搬运拆成"取货"与"送货"两段 | `haul:<site>:pickup:<item>` / `haul:<site>:deliver:<carrier>` | `int_pickup_happened` → `haul_materials_delivered` |
| 已持货的殖民者不再被派去取货 | `needs_empty_cargo` 过滤在 `_measure_candidates()` 里生效 | `_carrier_exists_for()` 阻止重复采购 |
| 送货只交账单，余量留在背上 | `deliver_material()` 只接收缺额 | `haul_partial_load_stays_carried`（10 搬入 → 交 2 存 8） |
| 交付失败不销毁物品 | 先 `remove_cargo` 再 `deliver_material`，被拒则 `add_cargo` 回填 | `atomic_complete_site_refuses_delivery` / `atomic_overfill_refused` 后 `carried` 不变 |
| 中断不丢物品 | 载货存在 ColonyState，不在行程里 | `int_interrupted_keeps_cargo`（7 全在背上） |
| 全程守恒 | 地面 + 背负 + 已交付 = 播种数量 | `int_conserved_after_interrupt` / `haul_conserved` / `persist_conserved` |
| 送齐材料不等于完工 | `deliver_material()` 不碰 `state`/`progress` | `haul_blueprint_still_a_blueprint` |
| 材料与背负都能存档 | 都在 ColonyState，同一个 `serialize()` | `persist_delivered_restored` / `persist_cargo_restored` / `verify_*` |
| 蓝图可站立、可通行（否则送不到自己工地） | `Walkability` 改问 `blocks_movement_at()` | `haul_materials_delivered`（改动前恒为 `target_blocked: building`） |

## 2. 为什么事务顺序是固定的

`deliver_material()` 的契约是 **accepted, not consumed**：拒绝或部分交付时，余量留在
调用方手里，函数自己不销毁任何物品。因此 `_apply_haul_cycle()` 必须先
`remove_cargo(take)`、再 `deliver_material(take)`、被拒时 `add_cargo(take)` 回填。

反过来写（先交付、成功后再扣背包）看似更自然，但一旦交付被拒或只收一部分，
就会出现"背包已扣、账单没收"的净损失——也就是物品凭空消失。`_run_atomicity_checks()`
就是为了在没有人参与的情况下把这个顺序钉死：对已完工站点与已供满蓝图各投一次，
两次都要求 `ok=false` 且 `carried` 不变。

## 3. schema 3 与两代迁移（承接 03A）

`SCHEMA_VERSION = 3` 是本阶段与基线合并后的**唯一一条**版本线，不是 03A 当时的 2：

- `LEGACY_SCHEMA_VERSION = 1`：线最开始那一代；
- `CARGO_SCHEMA_VERSION = 2`：加上 cargo 账本的那一代（Issue #30）；
- `3`：加上 `state` / `delivered` / `progress` 生命周期的那一代（MVP-03-A）。

`migrating = payload_version < SCHEMA_VERSION`，所以 v1 与 v2 **都**按"记录一律是完工
建筑"迁移，并把账本与进度按类型表重建。两条硬约束：

- v1 携带 `cargo` 键即拒绝——那一代产物不可能有账本，迁移是"空账本"而不是"文件说什么就信什么"；
- 低版本记录若已带 `state`/`delivered`/`progress`，同样拒绝，不做"半个新版本"的猜测。

本阶段**不改 schema**：`delivered` 与 `cargo` 都已经在 v3 里。03A 文档里写的"schema 2"
已订正为 3（见 `../mvp-03a/VERIFICATION.md` 第 2 节），因为合并 cargo 时版本线被统一了。

## 4. 测试结果（全部为本 HEAD 实测）

| 套件 | 命令要点 | 结果 | 日志 |
| --- | --- | --- | --- |
| haul 全量（headless） | `--uf-haul-mode=full --uf-save-slot=mvp03_haul` | **31/31，exit 0** | `haul_headless.stdout.log` |
| haul 全量（窗口 + HUD + 截图） | 追加 `--uf-mvp-hud --uf-haul-shot-prefix=...` | **35/35，exit 0** | `haul_graphical.stdout.log` |
| haul 存档准备 | `--uf-haul-mode=prepare --uf-save-slot=mvp03b_haul_restart` | **5/5，exit 0** | `haul_prepare.stdout.log` |
| haul 跨进程读档 | `--uf-haul-mode=verify --uf-autoload-save --uf-save-slot=mvp03b_haul_restart` | **9/9，exit 0** | `haul_verify.stdout.log` |
| 02C 全量（窗口 + HUD + 截图） | `--uf-02c-mode=full --uf-save-slot=mvp02c_a --uf-mvp-hud` | **210/210，exit 0** | `regress_02c_graphical.stdout.log` |
| cargo 单元 | `--uf-cargo-mode=unit` | **49/0，exit 0** | `cargo_unit.stdout.log` |
| cargo 场景 | `--uf-cargo-mode=scene --uf-save-slot=issue30_cargo` | **64/0，exit 0** | `cargo_scene.stdout.log` |
| cargo 存档写 | `--uf-cargo-mode=persist_write --uf-save-slot=issue30_cargo` | **7/0，exit 0** | `cargo_persist_write.stdout.log` |
| cargo 存档读（新进程） | `--uf-cargo-mode=persist_read --uf-autoload-save` | **6/0，exit 0** | `cargo_persist_read.stdout.log` |
| 美术集成（场景） | `--uf-art-mode=scene` | **52/0，exit 0** | `art_scene.stdout.log` |

35 与 31 的差就是 4 条 `shot_*`：截图只在带前缀的窗口模式下才产生。

承载改动的套件说明：cargo 与美术套件不加载 `haul_driver.gd`，02C 也不加载，
因此它们在本 HEAD 与上一个 HEAD（仅差驱动内的 verify 显示）上结果等价；
02C 的 210/210 直接覆盖了 `Walkability` 改动对研究、寻路与放置的影响面。

## 5. 中断那一处需要说明的差异

同一个断言在两种模式下数值不同，且都不是失败：

```
haul_headless    int_conserved_after_interrupt ground=0 carried=7 delivered=0 total=7 expected=7
haul_graphical   int_conserved_after_interrupt ground=0 carried=5 delivered=2 total=7 expected=7
```

`cancel_work` 之后殖民者仍会进入下一次工作周期，窗口模式里它已经又跑完一趟并交了 2。
断言本身只要求三者之和等于播种数量，这正是要证明的东西（中断不产生净损失），
所以两种结局都合法——如果换成"中断后必须一动不动"，这条测试就会恒假。

## 6. 过程中发现并修复的问题

1. **搬运永远失败：`unreachable: target_blocked: building`**。`Walkability` 原来把"该格有
   任何建筑记录"当作阻挡，蓝图于是挡住了自己，殖民者无法站到工地旁边。改为询问
   `colony.blocks_movement_at(tile)` 后立即转绿；这也正是 C 阶段"完工木墙挡路、木门通行"
   要走的同一个入口。
2. **chop 分支丢了 `return`**（合并 cargo 时引入）：砍完会继续执行到采矿，一次工作周期
   干两件事。已补，并把 `haul` 分支并列接上。
3. **首世界块未加载就播种**：`debug_add_ground_items` 在首帧拒绝，测试因此红在启动时序上。
   `_seed_pile()` 改为最多重试 60 帧（且必须 `await`，否则重试静默不发生）。
4. **断言比事实更苛刻**：原 `haul_ground_still_has_the_rest` 假定殖民者只拿走账单，
   实际它按载重一次取走整堆。改为 `haul_pile_fully_picked_up`（地面归零）＋
   `haul_partial_load_stays_carried`（余量在背上）＋守恒，三条合起来才是真实契约。
5. **`atomic_overfill_refused` 打错靶**：对未供满的蓝图交 99 会被**部分接收**（合法）。
   改为在已供给后交 1，才真正命中 `already has enough`。
6. **截图第一版说明不了问题**：zoom 1 时 1x1 木墙是 32px 的糊点，且 architect 光标的高亮
   正好盖住工地。改为取景时释放光标、缩放到 5.0（仅 opt-in 截图路径，运行逻辑不变）。
7. **环境问题（非代码）**：02C 窗口档第一次运行 `exit=139` 段错误，stdout 无输出、
   stderr 为空，重跑同一条命令即 210/210。未能复现，记录在此以免后来者误判为回归。
   另有两条"假红"由参数引起：`cargo scene` 必须带 `--uf-save-slot=issue30_cargo`
   （驱动断言该槽位）、02C 必须带 `--uf-save-slot=mvp02c_a`，否则红在
   `scene_bound_to_slot` / `save_session_slot` 上，与逻辑无关。

## 7. 截图（`screenshots/`）

四张都在 1280x720 窗口、HUD 开启、相机缩放到 5.0 下拍摄。

| 文件 | 内容 |
| --- | --- |
| `01_blueprint_waiting_for_materials.png` | 蓝图已放置、地面堆 10 根已播种、尚未搬运。HUD：`wood_wall building:1  wood.log 0/2  0%  waiting for materials`；`Colonist0 empty` |
| `02_colonist_carrying_the_load.png` | 行程中段：殖民者已取货、正走向工地。HUD：`Colonist0 wood.log x10 cargo:1`，蓝图仍是 `0/2  waiting for materials` |
| `03_bill_supplied_site_still_blueprint.png` | 交齐账单但仍是蓝图。HUD：`wood.log 2/2  0%  ready to build`；`Colonist0 M0 R0 H1 idle [delivered 2 wood.log to building:1]`；`Colonist0 wood.log x8` |
| `04_supplied_site_after_reload.png` | 重新读档后：`wood.log 2/2  ready to build` 与 `Colonist0 wood.log x8` 均恢复，工地依然是蓝图 |

读图提示（避免误判为缺陷）：03/04 里殖民者就站在已交付的工地上，它自己的标记挡住了
蓝图帖图的一部分；蓝图的视觉形态由 01/02 两图直接给出。地面堆目前**没有**渲染
（见第 8 节第 1 条），所以 01 里看不到那 10 根木材，只有 HUD 的 `0/2 waiting for materials`
与播种日志能证明它存在。

## 8. 未覆盖 / 遗留

1. **地面物品堆没有画面**（本轮新发现，影响最终验收的"砍树 → 拾取木材"观感）：
   `ChunkData` 里有堆、HUD 的 `On ground here:` 与 `--uf-*` 调试都能读到，但
   `colony_exploration` 没有任何绘制地面堆的代码。玩家目前看不见地上的木材。
   属于阶段三（Issue #32 可玩性）或单独美术任务，本阶段不扩范围，已记入遗留。
2. `advance_construction()` 无人调用 → 蓝图恒 0%，完工依赖 C。
3. 木墙完工挡路、木门保持通行的**实际寻路**未验证（`blocks_movement_at` 入口已就绪）。
4. 一次搬运会取走整堆（受载重 60 限制），不做"只取账单"的精细取货；仓储/分拣属后续阶段。
5. 搬运没有优先级细化（只有总开关与 1..4 档），也没有"最近工地优先"的显式策略。
6. HUD 仍是开发诊断面板（`Explored / FPS / Path calls` 等），正式 HUD 属阶段三。

## 9. 复现命令

```bash
cd E:/UF-mvp03/godot

# 新工作树首次必须先导入，否则 class_name 解析失败会让所有 call 报错
APPDATA="E:/UF-mvp03/.ufapp/app" Godot --headless --path . --import

# haul 全量（headless）
APPDATA="E:/UF-mvp03/.ufapp/app" Godot --headless --path . \
  res://scenes/dev/haul_test.tscn -- --uf-haul-mode=full --uf-save-slot=mvp03_haul

# haul 全量（窗口 + HUD + 截图）
APPDATA="E:/UF-mvp03/.ufapp/app" Godot --path . \
  res://scenes/dev/haul_test.tscn -- --uf-haul-mode=full \
  --uf-save-slot=mvp03_haul_graphical --uf-mvp-hud \
  --uf-haul-shot-prefix=E:/UF-mvp03/docs/technical/evidence/mvp-03b/screenshots/

# 跨进程：先 prepare 再 verify（两个独立进程）
APPDATA="E:/UF-mvp03/.ufapp/app" Godot --headless --path . \
  res://scenes/dev/haul_test.tscn -- --uf-haul-mode=prepare --uf-save-slot=mvp03b_haul_restart
APPDATA="E:/UF-mvp03/.ufapp/app" Godot --headless --path . \
  res://scenes/dev/haul_test.tscn -- --uf-haul-mode=verify --uf-autoload-save --uf-save-slot=mvp03b_haul_restart

# 回归（槽位是断言的一部分，不能随意改）
APPDATA="E:/UF-mvp03/.ufapp/app" Godot --path . \
  res://scenes/dev/building_research_test.tscn -- --uf-02c-mode=full \
  --uf-save-slot=mvp02c_a --uf-mvp-hud --uf-02c-shot-prefix=<临时目录>/
APPDATA="E:/UF-mvp03/.ufapp/app" Godot --headless --path . \
  res://scenes/dev/cargo_test.tscn -- --uf-cargo-mode=scene --uf-save-slot=issue30_cargo
```
