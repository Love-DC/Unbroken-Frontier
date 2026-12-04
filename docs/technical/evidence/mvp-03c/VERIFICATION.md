# MVP-03-C 验证记录：施工与功能建筑

- 代码 HEAD：`ec03153c98660ea591cd37775c603196a67f0150`
- 分支：`feat/mvp-03-build`（工作区 `E:/UF-mvp03`，独立于主工作区）
- 基线：`2182f93`（MVP-03-B 证据；B 代码 `0e81b9b`）
- 本阶段范围：施工工作自主领取、按统一模拟时间推进、暂停/中断/恢复、木墙挡路、
  木门通行、研究台完工后才可用、旧存档研究台迁移。**不含**正式玩家 HUD 与首次引导（阶段三）。

## 1. 本阶段成立的规则

| 规则 | 落点 | 证据断言 |
| --- | --- | --- |
| 施工是第四种工作，可单独开关 | `WorkSettings.JOB_CONSTRUCTION`（schema 4） | `wall_gets_a_builder` / `pause_status_is_paused` |
| 只有账单交齐的工地才是候选 | `_construction_candidates()` 先问 `is_supplied()` | `wall_not_assigned_while_unsupplied` / `wall_has_no_eager_progress` |
| 材料没到就动不了工 | `advance_construction()` 的 `is_supplied()` 门控 | `wall_refused_without_materials` |
| 施工吃的是统一模拟时间 | 每个周期交付 `colonist.work_period` 秒 | `wall_progress_within_simulated_time`（0.20s 进度 / 0.19s 时钟） |
| 站在工地旁边施工，不站在墙里 | `_probe_candidate` 对 `build` 走 `_plan_adjacent` | `wall_blocks_pathing`（完工后该格不可达） |
| 暂停不丢进度 | 关掉工作 → `_stop_job_for` 停周期；秒数留在 ColonyState | `pause_froze_progress`（0.2500 → 0.2500） |
| 恢复从原处继续 | 重新派发同一工地 | `resume_continues_from_where_it_stopped`（0.25 → 0.30） |
| 世界时钟暂停则不推进 | `SimulationClock` 的 delta 为 0，周期不累积 | `simulation_pause_freezes_construction` / `simulation_resume_continues` |
| 中断不倒退 | 取消周期只丢周期，不丢整点进度 | `interrupt_never_rewinds_progress` |
| 木墙完工后阻挡通行 | `blocks_movement_at()` + `walkability.invalidate()` | `wall_blocks_movement` / `wall_tile_is_not_walkable` / `wall_blocks_pathing` |
| 木门完工后保持通行 | `blocks_movement = false` | `door_does_not_block` / `door_stays_walkable` / `door_can_be_walked_through` |
| 研究台完工后才可研究 | `command_selected_research` 的 `is_complete` 检查（03A 已有） | `bench_blueprint_not_usable` → `bench_usable_after_completion` → `bench_actually_researches` |
| 旧存档的研究台是「已完工」 | v1/v2 迁移重建账单与进度 | `legacy_bench_is_complete` / `legacy_bench_progress_is_full` / `legacy_live_bench_answers_at_its_interact_tile` |
| 半成品存档能回来 | `progress` 随记录序列化 | `persist_progress_restored` / `verify_progress_restored`（0.45 → 0.45） |

## 2. 三个设计决定，和它们各自避免的失败

**施工者站在旁边，不站在格子上。** 木墙的 `interact_offset` 是 `(0,0)`，也就是交互格
就是它自己的格子。如果照搬搬运/研究的「走到交互格」，殖民者会站在墙里把墙砌完，
墙完工的瞬间把自己封死。所以 `build` 走邻格规划（与采矿同一套 `_plan_adjacent`），
`_apply_construction_cycle` 也要求「相邻或站在交互格」。这不是审美问题：它是
`wall_blocks_pathing` 能成立的前提。

**暂停不是新状态。** 关掉 `construction` 这份工作，`_stop_job_for()` 会停掉正在跑的
周期；秒数本来就在 `ColonyState` 的记录里，所以「暂停」不需要额外的标志位。HUD 上的
`paused` 是由「有进度 + 没有人在工作」**推导**出来的，因此它永远不可能和旁边的百分比
互相矛盾——这一点在截图 `03_wall_paused_at_progress` 里可以直接核对（`25%  paused`）。

**完工只差一次缓存失效。** B 阶段已经把 `Walkability` 改成询问 `blocks_movement_at()`，
所以 C 阶段完工时只需要 `walkability.invalidate()`，下一次寻路就会把那格当成实体。
木门之所以存在，就是因为 `blocks_movement = false` 走的是同一条判定的另一侧。

## 3. schema 变化：work_settings 4

`work_settings` 的 `jobs` 列表多了一项 `construction`。版本号随之从 3 升到 4：

- v3 用当前规则解码（形状相同，只是列表更短），因此 B 阶段以及更早的存档照常加载；
- 旧构建读到新存档时，会先在版本检查上被明确拒绝，而不是死在「未知工作 id」上。

`colony_state` **不变**（仍是 3）：C 阶段没有新增持久化字段，进度与生命周期都是 03A 定的。

回归影响：`autonomous_work_driver` 里三处把 `version == 3` 写死的断言改为相对常量
`WorkSettingsScript.SCHEMA_VERSION`，与 02C 里 `SCHEMA_VERSION + 1` 同一个教训——
字面量会在下次升版时静默变成另一个测试。

## 4. 测试结果（全部为本 HEAD 实测）

| 套件 | 命令要点 | 结果 | 日志 |
| --- | --- | --- | --- |
| C 全量（headless） | `--uf-build-mode=full --uf-save-slot=mvp03c_build` | **66/66，exit 0** | `build_headless.stdout.log` |
| C 全量（窗口 + HUD + 截图） | 追加 `--uf-mvp-hud --uf-build-shot-prefix=...` | **69/69，exit 0** | `build_graphical.stdout.log` |
| C 存档准备 | `--uf-build-mode=prepare --uf-save-slot=mvp03c_build_restart` | **4/4，exit 0** | `build_prepare.stdout.log` |
| C 跨进程读档 | `--uf-build-mode=verify --uf-autoload-save --uf-save-slot=mvp03c_build_restart` | **7/7，exit 0** | `build_verify.stdout.log` |
| 02C 全量（窗口 + HUD + 截图） | `--uf-02c-mode=full --uf-save-slot=mvp02c_a --uf-mvp-hud` | **210/210，exit 0** | `regress_02c_graphical.stdout.log` |
| 自主工作 | `--uf-work-mode=full` | **75/75，exit 0** | `regress_autonomous_work.stdout.log` |
| cargo 单元 / 场景 / 存档写 / 存档读 | `--uf-cargo-mode=unit|scene|persist_write|persist_read` | **49 / 64 / 7 / 6，exit 0** | `regress_cargo_*.stdout.log` |
| 美术集成 | `--uf-art-mode=scene` | **52/0，exit 0** | `regress_art_scene.stdout.log` |
| B 全量（回归） | `--uf-haul-mode=full --uf-save-slot=mvp03_haul` | **31/31，exit 0** | `regress_haul.stdout.log` |

69 与 66 的差是 3 条 `shot_*`。回归套件在 `6c07381` 上跑完，此后只有 `build_driver.gd`
一处断言收紧（不参与这些套件），因此结果对该 HEAD 同样成立。

## 5. 截图（`screenshots/`）

| 文件 | 内容 |
| --- | --- |
| `01_wall_ready_to_build.png` | 材料交齐、施工者待命：HUD `wood_wall building:1  wood.log 2/2  0%  ready to build` |
| `02_wall_finished.png` | 完工实体墙：工地行消失（不再列为在建），工作行 `[finished wood wall building:1]`，墙面为实心木纹、无虚线 |
| `03_wall_paused_at_progress.png` | 暂停：`wood_wall building:1  wood.log 2/2  25%  paused`，工作行 `C0  idle [construction disabled]` |

三张都在 1280x720、HUD 开启、相机缩放到 5.0 下拍摄。读图提示：殖民者标记（白色圆环 +
黄色）**紧邻**墙而不是压在墙上——这正是第 2 节第一条决定的可见证据。

## 6. 过程中发现并修复的问题

1. **完工木墙被画上「工作站」框**：`building_view` 原来对所有 `complete` 记录画交互格
   青色框，于是墙和门也长出一个研究台才该有的框。改为只对
   `BuildingTypes.category() == CATEGORY_FUNCTION` 绘制——语义规则，将来熔炉/工坊
   仍然会有。截图 `02_wall_finished.png` 是修复后的样子。
2. **驱动里木墙段全部红了 32 条**：`place_blueprint_at` 返回 `no building selected`——
   忘了先 `choose_building(TYPE_WOOD_WALL)`。门/研究台段有选，所以只有墙段红。
   这不是产品缺陷，但值得记录：建筑师会话要求「先选类型再点地」，测试也必须照做。
3. **GDScript 内联 lambda 必须写 `return`**：`func() -> bool: expr` 直接解析失败，
   整个脚本不加载，日志里只有一行 `Parse Error`。
4. **断言强度自查**：`wall_progress_within_simulated_time` 最初给了整整 1 秒的余量
   （4 秒的墙就是 25%），能藏住超额发放。收紧为「时钟 + 一个周期」后仍通过
   （0.20s 进度 / 0.19s 时钟）。
5. **`interrupt_keeps_site_progress` 名字不诚实**：`>=` 只能证明「不倒退」。改名
   `interrupt_never_rewinds_progress`，并在注释里写明「取消周期 ≠ 不再推进」——
   调度器会重新派发，那是恢复而不是继续中断。
6. 环境：`02C` 截图档第一次因 `.ufapp/02c_shots/` 不存在而红了 8 条 `shot_*`
   （写 PNG 失败），建目录后 210/210。这类红是参数/环境问题，与逻辑无关。

## 7. 未覆盖 / 遗留（进入阶段三前必须知道）

1. **地面物品堆仍无画面**（B 阶段记录）：最终验收的「砍树 → 拾取木材」目前只能靠
   HUD 的 `On ground here:` 与调试接口观察。属阶段三/美术。
2. HUD 仍是开发诊断面板：`Explored / FPS / Path calls / Claims` 等全部暴露；
   正式 HUD、工作状态与失败原因的玩家化措辞、首进引导都在阶段三。
3. 施工只支持一个殖民者占用一个工地（claim 串行化）。多人协同加速、施工队列、
   优先级插队都没有实现，也不在本阶段范围。
4. 拆除（`X`）对半成品工地的语义仍是「直接移除」，不退还材料；仓储/退款属后续阶段。
5. 墙与门的连通性只验证到「单格可通行性 + 寻路可达」，没有房间/围合判定。
6. 施工没有动画与音效，只有进度百分比与贴图状态切换。

## 8. 复现命令

```bash
cd E:/UF-mvp03/godot

# 新工作树首次必须先导入
APPDATA="E:/UF-mvp03/.ufapp/app" Godot --headless --path . --import

# C 全量（headless）
APPDATA="E:/UF-mvp03/.ufapp/app" Godot --headless --path . \
  res://scenes/dev/build_test.tscn -- --uf-build-mode=full --uf-save-slot=mvp03c_build

# C 全量（窗口 + HUD + 截图）
APPDATA="E:/UF-mvp03/.ufapp/app" Godot --path . \
  res://scenes/dev/build_test.tscn -- --uf-build-mode=full \
  --uf-save-slot=mvp03c_build_g --uf-mvp-hud \
  --uf-build-shot-prefix=E:/UF-mvp03/docs/technical/evidence/mvp-03c/screenshots/

# 跨进程：半成品工地存盘 -> 新进程读回
APPDATA="E:/UF-mvp03/.ufapp/app" Godot --headless --path . \
  res://scenes/dev/build_test.tscn -- --uf-build-mode=prepare --uf-save-slot=mvp03c_build_restart
APPDATA="E:/UF-mvp03/.ufapp/app" Godot --headless --path . \
  res://scenes/dev/build_test.tscn -- --uf-build-mode=verify --uf-autoload-save --uf-save-slot=mvp03c_build_restart
```
