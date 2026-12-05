# MVP-03 阶段三 / 最终验收：第一条可玩的殖民地建造循环

- 代码 HEAD：`629d7692409484d907489208155d1af3a444b7d1`（当前；第 1–7 节历史证据的 HEAD 为 `007337fcaa2f329bab04908f0bf3e2de060a3659`，见第 8 节）
- 分支：`feat/mvp-03-build`（工作区 `E:/UF-mvp03`，独立于主工作区 `E:/Unbroken-Frontier`）
- 环境：Godot `v4.7.2.stable.official.ed1daf0bf`，Windows
- 基线：`abf9bb0`（阶段三玩家 HUD 第一版）、`b5c8830`（MVP-03-C 证据）
- **状态：已推送，未合并。** 独立审查与验收由 ChatGPT 负责。

本阶段把 A（Architect 蓝图）、B（建材送达）、C（施工与功能建筑）串成一条
**从正式主菜单启动、用真实图形窗口操作**的链路，并补上玩家可读的界面。
范围严格按任务书：没有实现完整建筑目录、复杂仓储或房间模拟。

---

## 1. 最终验收链路（任务书逐项对照）

驱动 `godot/scripts/dev/acceptance_driver.gd`，场景 `godot/scenes/dev/acceptance_test.tscn`。
所有操作都是真实输入：`InputEventMouseButton` / `InputEventMouseMotion` /
`InputEventKey`，经 `get_viewport().get_canvas_transform()` 换算世界坐标；
没有一步直接调用业务 API 来「代替玩家点击」。

| 任务书要求 | 驱动断言 | 结果 |
| --- | --- | --- |
| 从正式主菜单启动全新世界 | `menu_loaded` / `menu_has_new_game` / `menu_enters_the_colony` | PASS |
| 正式入口绑定玩家 HUD、无诊断数据 | `colony_has_player_hud` / `hud_has_no_diagnostics` | PASS |
| 首次进入引导 | `guide_is_open` / `guide_dismissed_by_enter` | PASS |
| 砍树 | `found_trees` / `tree_visible` / `tree_chopped_into_wood`（wood at `(-6, 9)`） | PASS |
| 拾取木材 | `wood_picked_up`（真实右键，`carried=3`） | PASS |
| 放置蓝图 | `wall_blueprint_placed_by_input`（B 菜单 → 选类型 → 左键） | PASS |
| 蓝图落在点击的格子 | `wall_landed_where_clicked`（asked `(-6,10)`, colony says `(-6,10)`） | PASS |
| 搬运材料 | `materials_reach_the_site`（`wood.log: 2`） | PASS |
| 施工 | `wall_finished_itself`（fraction=1.00） | PASS |
| 木墙阻挡通行 | `wall_now_blocks` | PASS |
| 木门完工且可通行 | `door_finished` / `door_stays_passable` | PASS |
| 研究台完工 | `bench_materials_arrive`（6 logs）/ `bench_finished`（1.00） | PASS |
| 使用完工研究台推进研究 | `research_started_by_key`（R 键，seconds=1.00） | PASS |
| 保存退出 | `save_written` / `save_toast_shown`（F5，Toast "Saved"） | PASS |
| 重新加载 | 第二进程 `verify` 9/9（见下） | PASS |

`--uf-accept-mode=full` 在**图形窗口**下跑完并写出
`user://mvp03_acceptance_report.json`；`--uf-accept-mode=verify` 是**另一个进程**，
直接进入 `colony_world.tscn` 读 `session_autoload_result`，核对：存档加载成功、
墙仍是 complete 且仍挡路、门仍可通行、研究秒数没有回退、HUD 仍无诊断标记、
完工工地不再出现在 BUILD SITES。

报告 JSON 的检查项 `ok=true`、`completed=true`、42 checks，与日志 `42/42` 一致。
（这一致性是本阶段修的一个真问题：报告原先在 `ok` 计算之前落盘，文件写着
`ok=false` 而日志写着 `42/42`，审查者会读到自相矛盾的结论。）

## 2. 阶段三：玩家可玩性

| 要求 | 落点 |
| --- | --- |
| 正式玩家 HUD | `scripts/ui/player_hud.gd`，在 `colony_world.tscn` 绑定；开发面板 `exploration_hud.gd` 只由测试场景绑定 |
| 殖民者工作状态与失败原因 | 选中卡：`job_label` + `colonist_detail` + `reason_label`（`target_blocked` → "blocked - something is in the way"，未知原因原样透传） |
| 蓝图材料与施工进度 | BUILD SITES 面板：`2/2 wood  25%  Under construction` / `Paused` / `Waiting for materials` |
| 操作帮助与首次进入引导 | F1 帮助面板、首现引导（记忆按会话槽位存 `user://player_guide_seen.json`，Enter/Esc 关闭后不再重复） |
| 隐藏开发诊断数据 | `PlayerText.DIAGNOSTIC_MARKERS` + `is_player_facing()` 把「正式入口不许出现 FPS / Explored / Path calls」变成断言 |
| 保存 / 读取 | F5 / F9 + 短 Toast；无需文件对话框 |

**本阶段新增的补漏：地面物品提示行。** 砍下的木材目前没有画面精灵（见第 6 节），
玩家原本只能靠开发面板或猜。`player_hud.gd` 现在在提示条上方显示
`On the ground here: 3 wood`（截图 `03_wood_on_the_ground.png` 可直接核对），
由控制器 `has_ground_items()` 做雾可见性门控——雾下的格子绝不泄露内容。
文案集中在 `PlayerText.ground_line()`，可无窗口断言。

## 3. 验收过程暴露并修复的四个真缺陷

这些都不是测试驱动的问题，是链路跑不通的根因：

1. **同优先级饿死搬运。** 新世界把四项工作都设为 `ENABLED_PRIORITY(1)`。
   同 rank 的候选按目标键排序，而每个殖民者每轮只有有限寻路额度，
   于是 `chop:` 目标全部排在 `haul:...:deliver` 之前，殖民者背着 3 根木头
   一直砍树，工地永远 `waiting for materials`。修法：
   `_seed_new_game_jobs()` 按 `new_game_jobs` 列表顺序分配 1/2/3/4 优先级，
   场景顺序改为 `construction, hauling, chopping, mining`——先完成玩家放的蓝图。
2. **蓝图落位偏一格。** 预览读 OS 鼠标、提交读 `hover_tile()`（最后一次输入事件），
   两者在相机移动/合成事件下会不一致（曾出现 asked `(-6,10)` / 实际 `(-7,9)`）。
   修法：控制器 `_input()` 统一记录指针像素，`hover_tile()` 与
   `place_blueprint_at_cursor()` 走同一个 `_build_cursor_tile()` 解析。
3. **两格宽研究台永远 0%。** 原站位判定是「相邻于 footprint 原点」，而研究台
   交互格在占地之外，施工者走到正确位置后被判「not standing at the build site」。
   修法：`_apply_construction_cycle()` 改为相对交互格判定；`_probe_candidate()`
   对 `build` 传入 `_site_footprint()` 作为 `blocked`，施工者不会站进自己的占地格。
4. **报告 JSON 与日志矛盾。** 见第 1 节。

## 4. 测试结果（全部为代码 HEAD `007337f` 实测）

| 套件 | 命令要点 | 结果 | 日志 |
| --- | --- | --- | --- |
| 最终验收（图形窗口 + 11 张截图） | `--uf-accept-mode=full --uf-save-slot=mvp03_acceptance --uf-accept-shot-prefix=...` | **42/42，exit 0** | `accept_graphical.stdout.log` |
| 最终验收（headless） | `--uf-accept-mode=full --uf-save-slot=mvp03_accept_headless` | **31/31，exit 0** | `accept_headless.stdout.log` |
| 跨进程读档（新进程） | `--uf-accept-mode=verify --uf-autoload-save --uf-save-slot=mvp03_acceptance` | **9/9，exit 0** | `accept_verify.stdout.log` |
| 玩家 HUD | `--uf-hud-mode=full` | **40/40，exit 0** | `regress_hud.stdout.log` |
| 02C 建筑/研究（图形 + HUD + 截图） | `--uf-02c-mode=full --uf-save-slot=mvp02c_a --uf-mvp-hud` | **210/210，exit 0** | `regress_02c.stdout.log` |
| MVP-03-C 施工 | `--uf-build-mode=full --uf-save-slot=mvp03c_build` | **66/66，exit 0** | `regress_build.stdout.log` |
| MVP-03-B 搬运 | `--uf-haul-mode=full --uf-save-slot=mvp03_haul` | **31/31，exit 0** | `regress_haul.stdout.log` |
| 自主工作 | `--uf-work-mode=full` | **75/75，exit 0** | `regress_autonomous.stdout.log` |
| cargo 单元 | `--uf-cargo-mode=unit` | **49/0，exit 0** | `regress_cargo_unit.stdout.log` |
| cargo 场景 | `--uf-cargo-mode=scene --uf-save-slot=issue30_cargo` | **64/0，exit 0** | `regress_cargo_scene.stdout.log` |
| cargo 存档写 | `--uf-cargo-mode=persist_write --uf-save-slot=issue30_cargo` | **7/0，exit 0** | `regress_cargo_persist_write.stdout.log` |
| cargo 存档读（新进程） | `--uf-cargo-mode=persist_read --uf-autoload-save --uf-save-slot=issue30_cargo` | **6/0，exit 0** | `regress_cargo_persist_read.stdout.log` |
| 美术集成 | `--uf-art-mode=scene` | **52/0，exit 0** | `regress_art.stdout.log` |

`42 - 31 = 11` 是 11 条 `shot_*` 截图检查（仅带前缀的窗口模式产生）。
所有 stderr 只有两类噪音：`Capture not registered: 'beehave'`（已知），以及
02C 一条**故意加载坏存档**的负向测试 `work_settings is invalid`（预期）。

### 参数说明（非回归）

`cargo persist_read` 首次跑出现 6 红，原因是省略了
`--uf-save-slot=issue30_cargo`，autoload 去找 `user://saves/default/world.json`
而不是写入的那个存档。补上槽位后 6/0。这是启动参数问题，不是本阶段改动引起的。

## 5. 截图（`screenshots/`）

`acceptance/`（11 张，真实窗口逐步截）：

| 文件 | 内容 |
| --- | --- |
| `00_main_menu.png` | 正式主菜单 |
| `01_first_entry.png` | 首次进入引导 |
| `02_before_chop.png` | 选中殖民者、镜头对准树 |
| `03_wood_on_the_ground.png` | 砍下的木材；右下 `On the ground here: 3 wood` |
| `04_blueprint_placed.png` | B 菜单放下的墙蓝图、BUILD SITES `0/2 wood  Waiting for materials` |
| `05_materials_delivered.png` | 材料送达 `2/2 wood  ready to build` |
| `06_wall_finished.png` | 实心完工木墙（无青框/虚线），工地行消失，卡片 `finished wood wall` |
| `06b_door_finished.png` | 木门完工且通行 |
| `07_bench_finished.png` | 研究台完工 |
| `08_research_under_way.png` | `Research: Deep Drilling 33%`，卡片 `Researching Deep Drilling` |
| `09_saved.png` | F5 保存后的 Toast |

另有 `screenshots/01..03*.png`（玩家 HUD 驱动 4 张）、
`screenshots/02c_reg/`（02C 回归 9 张）。

人工核验要点：`06` 的墙是实心木纹、没有蓝图虚线或青色工作站框；
`03` 的黄色地面提示行确实在暗色提示条上方；所有玩家截图都没有
FPS / Explored / Path calls / Claims 等诊断字样。

## 6. 剩余问题

1. **地面物品堆仍无画面精灵。** 砍下的木材、矿石只能靠 HUD 的
   `On the ground here:` 行与日志看见，世界里没有可见的物品图标。
   本阶段用「光标提示行」把「砍树 → 拾取」从盲操作变成可读操作，
   但没有补美术资源。建议列为一个独立的美术/表现任务。
2. **建筑目录仍是最小的三种**（木墙、木门、研究台）。按任务书刻意未扩展
   完整目录、复杂仓储或房间模拟。
3. **玩家 HUD 尚不能调整工作优先级**，只能在引导/帮助里看到分工；
   新世界的默认顺序已保证「先建造后采集」，但玩家无法在游戏内重排。
4. 一次 `02C` 窗口档曾出现 `exit=139`（stdout/stderr 皆空），重跑同命令即
   `210/210`，未复现；本阶段所有命令均 exit 0。

## 7. 复现命令

```bash
cd E:/UF-mvp03/godot
G="D:/工具/Godot_v4.7.2-stable_win64_console.exe"

# 图形窗口最终验收（写存档 + 11 张截图 + 报告 JSON）
APPDATA="E:/UF-mvp03/.ufapp/final" "$G" --path . \
  res://scenes/dev/acceptance_test.tscn -- --uf-accept-mode=full \
  --uf-save-slot=mvp03_acceptance \
  --uf-accept-shot-prefix=E:/UF-mvp03/docs/technical/evidence/mvp-03-player/screenshots/acceptance/

# 第二进程读档
APPDATA="E:/UF-mvp03/.ufapp/final" "$G" --headless --path . \
  res://scenes/dev/acceptance_test.tscn -- --uf-accept-mode=verify \
  --uf-autoload-save --uf-save-slot=mvp03_acceptance

# 回归（其余命令见第 4 节表格）
APPDATA="E:/UF-mvp03/.ufapp/regress" "$G" --headless --path . \
  res://scenes/dev/build_test.tscn -- --uf-build-mode=full --uf-save-slot=mvp03c_build
```

`full` 与 `verify` 必须**串行**且共用同一个 `APPDATA`，否则两个进程会争用
`user://mvp03_acceptance_report.json`。

---

## 8. 后续增量：PR #37 精确物品回滚对齐（HEAD `629d769`）

上表与本文件第 1–7 节记录的是 `007337f` 的完整验收。此后在同分支上做了一个
**局部事务恢复修复**，代码 HEAD 更新为
`629d7692409484d907489208155d1af3a444b7d1`。修复把 PR #37 的
`ChunkData.capture_item_group()` / `restore_item_group()` 与
`ChunkStreamer.capture_ground_items_at()` / `restore_ground_items_at()` 移植进来，
`pickup_from_tile()` / `drop_cargo_for()` 在台账失败时用精确快照恢复，
不再用加回/移除数量。ColonyState v3 与 WorldSave 根版本未变，
树木、木材、Architect、建造、施工和研究流程未改。

复验结果（隔离 APPDATA，完整证据见 `../mvp-03-restore-fix/VERIFICATION.md`）：
cargo unit 49/0、scene 117/0、persist_write 7/0、persist_read 6/0；
图形窗口最终验收 42/42、新进程读档 9/9；搬运 31/31、施工 66/66、
02C 建筑/研究 headless 201/201。本轮按任务书未重跑全部 819 条历史回归。

---

## 9. 后续增量：PR #39 蓝图放置合法性（HEAD `ff1a8c0`）

代码测试 HEAD：`ff1a8c029fc7118833c0e18b12b82e4bf7cc31eb`。`can_place()` 接入共享
Walkability 地点提供者：逐个 footprint 格禁止水域，要求至少一处可施工邻格，
并保证声明在占地外的功能交互格完工后仍可用；腐化陆地不因此被禁止。预览与点击
提交共用同一闸门，提交时重新校验。schema v3、WorldSave 根版本、cargo、树木/木材、
施工和研究流程未改。

复验（隔离 APPDATA，完整证据见 `../mvp-03-placement-legality/VERIFICATION.md`）：
放置合法性 23/23、图形窗口 42/42、新进程读档 9/9、搬运 31/31、施工 66/66、
02C 建筑/研究 201/201，全部真实退出码为 0。本轮同样未重跑全部 819 条历史回归。

---

## 10. ChatGPT 复审后的第二轮修复（HEAD `cc091fdf`）

代码测试 HEAD：`cc091fdfcee21b644202df3b980e445ba6c79709`。本轮不改变第 1–9 节的
任何已通过流程，只做两处复审修复：

1. 正式 PlayerHUD 新增可见 Architect 面板。按 B 后玩家能读到分类、数字键对应的
   建筑名与材料费用、当前选择；数字键进入放置后能看到建筑、坐标、操作说明、
   `Can place here` 或 `status_text()` 给出的具体 `blocked:` 原因；B 关闭后面板隐藏。
   面板只读控制器的 `architect_status()`，没有第二套建筑状态数据。
2. 放置闸门的可施工位置由四邻格扩为八邻格，与实际施工系统的 `APPROACH_ORDER`、
   `_plan_adjacent()`、`_is_adjacent_to()` 一致；拒绝文案改为 “no usable construction
   position”，不把局部检查说成全局路径保证。

复验（隔离 APPDATA，完整证据与截图见 `../mvp-03-placement-legality/VERIFICATION.md`）：
放置合法性 25/25（含八格全封负向、对角工作位正向与真实 NavigationService 可达验证）、
HUD 真实图形窗口输入 24/24（断言读取正式 PlayerHUD 的可见文本，不使用业务 API 代替输入）、
图形窗口 42/42、新进程读档 9/9、搬运 31/31、施工 66/66、02C 建筑/研究 201/201，
全部真实退出码为 0。本轮按任务书未重跑全部 819 条历史回归。
