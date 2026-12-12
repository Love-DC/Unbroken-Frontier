# PR #83 第三轮审查修复验收记录

## 1. 运行点

| 项目 | 值 |
| --- | --- |
| PR | `Love-DC/Unbroken-Frontier#83`（Draft，未合并、未转 Ready） |
| 分支 | `feat/issue-82-mvp06a-herbivore-ecology` |
| 上一轮代码 HEAD | `c0ed4be31e5b9e55a0315d3b6d77de5f1b8e0888` |
| **代码 HEAD（本轮全部测试的实际运行点）** | **`70da8dd09afcee6fe033fa3196af7374cfdc570c`** |
| **证据 HEAD** | **本目录最后一次证据 commit；精确值 `git log -1 --format=%H -- docs/technical/evidence/issue-82/review2/VERIFICATION.md`，交付消息亦列出** |
| Godot | `4.7.2.stable.official.ed1daf0bf` |
| 基线对照 | `c0dacf5c4838b441abddaefabef8f8e48f1cf32c`（`E:/UF-base`） |

代码 commit `70da8dd` 只改 5 个文件：`fauna_ecology.gd`、`chunk_streamer.gd`、`world_save.gd`、`colony_exploration.gd`、`fauna_ecology_driver.gd`。前两项 Review 修复（int64 出生 ID、迁入未模拟区块先建基础种群）保持不变。

## 2. 三条修复

### 2.1 动物移动遵守 Walkability / ColonyState 建筑阻挡

- `ChunkStreamer` 新增 `set_fauna_blocked_query()`；控制器把共享的 `fauna_tile_blocked()`（只读 `Walkability.is_walkable()`）注入 streamer，动物没有自己的第二套建筑规则。
- `ctx["blocked"]` 进入 `FaunaEcology._walkable()`：完成建筑阻挡，Blueprint 不阻挡；`Walkability` 已有的 dynamic block / 地形判定也一并生效。
- `_try_step()` 增加对角门控：对角步的两个正交邻格都必须可走，不能从两面墙的墙角穿过。
- 新增回归：`fauna_blueprint_placed`、`fauna_blueprint_stays_walkable`、`fauna_walks_over_blueprint`、`fauna_finished_wall_recorded`、`fauna_finished_wall_blocks`、`fauna_finished_wall_stops_step`、`fauna_corner_walls_complete`、`fauna_no_diagonal_corner_cut`、`fauna_moves_after_corner_opens`。全部通过真实 `place_building` / 完成的墙与真实控制器 tick，不是伪造 ctx。

### 2.2 首次观察遵守世界时间零点基线

依据 `docs/game-design/natural-resource-ecology-v1.md` §5：新区域以 t=0 基线开始，再确定性推导到当前世界时间。

- `baseline_animals()` 生成的是 t=0 幼年个体（age=0），不再是“玩家走到才出现的成年兽群”。
- `ensure_initialized()` 把游标钉在 `0.0` 而不是 `now`；`advance()` 初始化后继续走有界 slice 回放，而不立即返回。
- 与 `PlantEcology.advance_spread()` / `TreeEcology` 同一范式：t=0 基线 + 每 tick 有界补算 + 持久化游标。
- 存档迁移仍保持此前已确认的规则（游标=存档世界时间、基线为成年个体），新增 `migration_baseline_stays_adult` 防回归。
- 新增回归：`late_first_observe_starts_at_zero`（`added=24/24 cursor=0/0`）、`late_first_observe_no_mature_cohort`（24/24 幼年）、`late_first_observe_matches_continuous`（t=600 与从 0 连续观察逐字节同签名）、`late_first_observe_cursor_persists`。

### 2.3 长时间卸载的确定性生态补算

- 删除 `_coarse_catch_up()` 的闭式跳变。`advance()` 对所有缺口统一使用最多 `MAX_SLICES_PER_TICK=2` 个真实 slice，剩余量写进 `backlog` 并保留在持久游标里，后续 tick 继续回放。
- 因此卸载期间的真实啃食、配对、出生、饥饿与死亡都按同一确定性规则发生，不再出现“有充足食物却只因区块卸载而饿死”。
- 新增回归：`long_unload_bounded_with_backlog`（`slices=2 backlog=38 cursor=120`）、`long_unload_grazes_real_plants`（`eaten=103`、生物量真实下降）、`long_unload_breeds_after_gap`（`born=1 fed=103`）、`long_unload_drains_backlog`（游标追到 500）、`long_unload_starves_without_food`（`died=2 count=0`）、`long_unload_matches_continuous`（与连续观察同签名）。
- 既有 `offline_gap_*` 三条断言原本编码了“长缺口只用闭式饥饿补算、不移动不繁殖”的旧规则；该规则已被本次审查明确否决，因此改为**更强**的新规则断言：必须有界 2 片、`backlog>0`、`coarse_slices==0`、空种群不被补满、游标不得跳到 `now`。没有跳过测试，也没有降低通过门槛。
- `save_load_keeps_plant_biomass` 在存档往返前后暂停模拟时钟，避免把实时植物生长误判成 fauna 写档错误；断言阈值本身未变。

## 3. 实际运行结果

15 个 Godot 4.7.2 进程，逐进程 stdout/stderr/exit 在 `runs/`；精确 argv 在 `commands.txt`。`runs/suite_matrix.json` 由 `build_matrix.py` 从日志解析生成。

| 套件 | exit | 结果 | 判定 |
| --- | ---: | --- | --- |
| `fauna_full` | 0 | 148/148 | PASS |
| `fauna_persist`（新进程读档） | 0 | 7/7 | PASS |
| `fauna_migration` | 0 | 13/13 | PASS |
| `fauna_world_shot` | 0 | 12/12 | PASS |
| `plant_full` | 0 | 116/116 | PASS |
| `tree_loop` | 0 | 73/73 | PASS |
| `persistence` | 0 | 178/178 | PASS |
| `world_streaming` | 0 | holes=0 | PASS |
| `simulation_clock` | 0 | 27/27 | PASS |
| `colony_exploration` | 0 | 31/31 | PASS |
| `ore_loop_documented` | 0 | 151/151 | PASS（文档化参数） |
| `building_research_documented` | 0 | 201/201 | PASS（文档化参数） |
| `work_identity_roster` | 0 | 26/26 | PASS（文档化参数） |
| `ground_items` | 2 | 48/51 | **既有基线失败** |
| `placement_legality` | 2 | 17/25 | **既有基线失败** |

`runs/suite_matrix.json totals.unexplained_fail = 0`，本分支引入的新失败为 **0**。

## 4. 失败分类

| 类别 | 证据 |
| --- | --- |
| 本分支新失败 | 无 |
| 既有基线失败 | `ground_items 48/51`、`placement_legality 17/25`；与未改动的 `c0dacf5` 对照日志逐行 `diff` 一致（`../runs/base_*.stdout.log`），不是本轮引入 |
| 参数不符 | 无；三套需文档化参数的套件本轮直接使用文档化命令 |
| stderr | 仅引擎退出期 `beehave` / ObjectDB 噪声与负例测试主动 `push_error`；无新增脚本解析错误或致命错误 |

## 5. 正式世界场景 GUI 证据

`fauna_world_shot.tscn` 直接实例化 `res://scenes/game/colony_world.tscn`，断言官方场景与 FaunaLayer/HUD 绑定；两名殖民者站在真实兽群旁 3× 缩放截图：

| 文件 | 内容 |
| --- | --- |
| `runs/fw_world_herd.png` | 正式场景兽群（1280×720，可辨认四足剪影） |
| `runs/fw_world_herd_after_tick.png` | 推进 tick 后位置改变 |
| `runs/fw_world_fog_memory.png` | EXPLORED 暗色记忆 |

## 6. 机器可读产物

- `runs/suite_matrix.json`：15 次运行、HEAD、engine、exit、计数与判定
- `runs/fauna_ecology_report.json`（148 条）、`fauna_ecology_persist_report.json`（7）、`fauna_ecology_migration_report.json`（13）、`fauna_world_shot_report.json`（12）、`fauna_expected.json`
- `runs/*.stdout.log`、`*.stderr.log`、`*.exit`

复现：`bash run_review2.sh`；`python build_matrix.py` 从日志重建矩阵。
