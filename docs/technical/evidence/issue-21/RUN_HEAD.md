# Issue #21 / plant ecology — run head

**Branch:** `feat/issue-21-plant-ecology`
**Base:** `origin/main` `fa64a90` (自然生态设计基线进入 SDD 索引)
**Code + tests commit (head of the code):** `166f1fa` (`fix(eco): bound the historical baseline cache with LRU eviction (#21)`)
**Docs + evidence commit:** 本轮文档提交（见 PR head）
**Earlier commits on this branch:** `42d698d` (第一版实现，53/8/6/7)、`60aa6cb` (海滩与跨区块种源，81/9/6/7)、`97cc08c` (审查 6153844802 五项，92/12/8/7)、`677b7f7` (对应文档与证据)、`2326361` (历史时间语义与植物记忆文件往返，103/12/8/7)、`f9ef9b4` (对应文档与 806 条证据)、`8d4c0d9` (跨区块历史时间感知，812 条)、`b966b27` (对应文档与证据)、`00b403e` (有界增量邻域回放，814 条)、`ddbd0d7` (对应文档与证据)

本目录下的每一份日志、JSON 报告与截图都是 `166f1fa` 这棵树的代码跑出来的；在本分支（模板清理）里同一份代码位于 `godot/`，经合并提交 `137e167` 引入，日志即以该工作目录重跑。JSON 是这次 Godot 运行写入 `user://` 后逐字节复制过来的，未编辑内容。提交之后工作区干净，节点日志里仍写着同样的命令。PR 上的 head 才是权威。

Engine: Godot Engine `v4.7.2.stable.official.ed1daf0bf` (Windows 10)
Binary: `D:/工具/Godot_v4.7.2-stable_win64_console.exe`
Working directory: `E:/Unbroken-Frontier/godot`
Evidence dir: `E:/Unbroken-Frontier/docs/technical/evidence/issue-21`

每份 `*.stdout.log` 末尾一行是 `exit=<code> cmd=<完整命令>`。
JSON 报告由测试驱动写入 `user://plant_ecology_*_report.json`，随后复制为本目录的
`eco_*.json`（内容逐字节相同，未做编辑）。

**本地 Godot 实跑证据，不是 GitHub Actions 通过。** PR #22 的 commit `97cc08c` / `677b7f7` / `2326361` / `f9ef9b4` / `8d4c0d9` / `b966b27` / `00b403e` / `ddbd0d7` / `166f1fa` 都没有 workflow run 或 status check。

## 精确命令与结果

顺序对前四行有意义：`full` 会写出 `legacy` / `broken` 读回的存档 fixture；
`sd01_full` 会写出 `sd01_verify` / `sd01_broken` 读回的槽位。

| # | 套件 | 命令 | 结果 | 日志 |
|---|---|---|---|---|
| 1 | 生态 full | `--path . res://scenes/dev/plant_ecology_test.tscn -- --uf-eco-mode=full --uf-mvp-hud` | `ok=true total=116 failed=0` | `eco_full.*`、`eco_full.json` |
| 2 | 生态 legacy（旧存档） | `… --uf-eco-mode=legacy --uf-mvp-hud --uf-save-slot=eco_legacy --uf-autoload-save` | `ok=true total=12 failed=0` | `eco_legacy.*`、`eco_legacy.json` |
| 3 | 生态 broken（坏档） | `… --uf-eco-mode=broken --uf-mvp-hud --uf-save-slot=eco_broken --uf-autoload-save` | `ok=true total=8 failed=0` | `eco_broken.*`、`eco_broken.json` |
| 4 | 生态 shot（图形证据） | `… --uf-eco-mode=shot --uf-mvp-hud --uf-eco-shot-prefix=<evidence dir>/eco_` | `ok=true total=7 failed=0` | `eco_shot.*`、`eco_shot.json`、`eco_plants.png`、`eco_harvested.png`、`eco_corrupted.png` |
| 5 | SDD-01 full | `--headless --path . res://scenes/dev/autonomous_work_test.tscn -- --uf-work-mode=full` | `ok=true passed=75/75` | `sd01_full.*` |
| 6 | SDD-01 冷启动 | `… --uf-save-slot=work_a --uf-autoload-save --uf-work-mode=verify` | `ok=true passed=5/5` | `sd01_verify.*` |
| 7 | SDD-01 坏槽位 | `… --uf-save-slot=work_bad --uf-autoload-save --uf-work-mode=broken` | `ok=true passed=4/4` | `sd01_broken.*` |
| 8 | SDD-01 重复 ID | `… res://scenes/dev/autonomous_work_duplicate_test.tscn -- --uf-work-mode=dup` | `ok=true passed=2/2` | `sd01_dup.*` |
| 9 | SDD-01 HUD 截图 | `… --uf-work-mode=shot --uf-mvp-hud --uf-work-shot-prefix=<evidence dir>/sd01_` | `ok=true passed=7/7` | `sd01_shot.*`、`sd01_*.png` |
| 10 | MVP-01 | `--headless --path . res://scenes/dev/colony_exploration_test.tscn -- --uf-mvp-auto` | `ok=true checks=31` | `mvp01_auto.*` |
| 11 | SimulationClock | `--headless --path . res://scenes/dev/simulation_clock_test.tscn -- --uf-clock-mode=full` | `ok=true passed=27/27` | `clock_full.*` |
| 12 | Navigation | `--headless --path . res://scenes/dev/navigation_test.tscn --` | `ok=true passed=31/31` | `nav_full.*` |
| 13 | MVP-02A 持久化 | `--headless --path . res://scenes/dev/persistence_test.tscn -- --uf-persist-mode=full --uf-mvp-speed=2400` | `ok=true passed=178/178` | `mvp02a_persist.*` |
| 14 | MVP-02B 矿循环 | `--headless --path . res://scenes/dev/ore_loop_test.tscn -- --uf-ore-mode=full --uf-save-slot=mvp02b_ore --uf-mvp-speed=2400` | `ok=true passed=150/150` | `mvp02b_ore.*` |
| 15 | MVP-02C-A 研究 | `--headless --path . res://scenes/dev/building_research_test.tscn -- --uf-02c-mode=full --uf-save-slot=mvp02c_a --uf-mvp-speed=2400` | `ok=true passed=166/166` | `mvp02c_a.*` |

合计 **819 条断言全部通过**：生态 143（116+12+8+7）、SDD-01 93（75+5+4+2+7）、其余 583（31+27+31+178+150+166）。
上一轮记录的是 814 条（生态 full 111）；本轮不是沿用旧结果，而是以 `166f1fa` 重新执行全部 15 套后的新计数（新增 5 条基线缓存检查）。

## 审查 6153844802 的五条要求 → 证据落点

| # | 要求 | 实现 | 证明它的检查 |
|---|---|---|---|
| 1 | 自然生长 / 种源扩散 / 扩散游标要有**独立的轻量持久化**，不能因为怕影响槽位隔离就丢掉 | `ChunkData.ecology_dirty` 与 `modified` 分离；稀疏记录 `{key, coord, ecology_only, ecology}` 不复制地形；淘汰前暂存 | `natural_change_is_not_a_terrain_edit`、`natural_record_is_sparse`、`natural_seedling_written`、`natural_seedling_survives_cold_start`、`natural_cursor_survives_cold_start`、`ambient_chunk_stays_sparse`、`edited_chunk_is_not_downgraded`、`isolation_slot_a_state` / `isolation_slot_b_state` |
| 2 | 新区块首次模拟要**从世界时间基线确定性追赶**，有界 slice/backlog，不能直接跳到 now | `plant_next_slice == -1` → 置 0；每 tick 最多 2 片、每片 20 秒，余量按 `backlog` 上报 | `spread_origin_catch_up`、`spread_is_bounded_per_tick`（背账 8）、`spread_backlog_drains`（补完 10 片）、`spread_slices_not_replayed`、`spread_time_independent` |
| 3 | 腐化必须**跨区块边界**，所有受影响区块一致且可持久化 | `corrupt_area()` 世界空间解析（活动 → LRU → 存档 → 生成），单事务、全部标脏、非驻留区块立刻落盘 | `_test_corruption_area` 的 10 项：区块内部 / 四条边 / 四个角 / 未加载区块，逐格核对腐化、无植被、区块标脏、记录已写盘 |
| 4 | 植物最后观察记忆进入 `ExplorationState` 并完成版本迁移 | `STATE_VERSION` 2→3，第 8 字段打包物种/成熟/腐化；`MIN_STATE_VERSION = 2` 接受 v2 并迁移 | `fog_remembered_plant_restored`、`fog_remembered_plant_follows_slot`、`fog_v2_payload_has_no_plants`、`explore_v3_record_shape`（8 字段）、`explore_v2_still_migrates`、`explore_future_version_rejected`（v4） |
| 5 | 三种植被收敛为**一种通用野生植被**，配置模块保持可扩展 | `PlantTypes.WILD = 1` 唯一物种，`MAX_SPECIES = WILD`，表结构保留 | `single_generic_species`、`baseline_plants_on_suitable_terrain`、`shot_plants`（HUD `wild vegetation`） |

## 审查 6155327410 的两条剩余要求 → 证据落点

| # | 要求 | 实现 | 证明它的检查 |
|---|---|---|---|
| 1 | 历史切片要按真实时间执行：新苗的建立时间属于对应切片，后续切片看到此前切片长成的植物，追赶结束与目标 world_time 一致；保留有界 slice/backlog，不能用无界循环 | `advance_spread()` 在每片开始前把整块结算到该片时刻（`t=(k+1)×20s`），幼苗 `plant_updated` 用该片时刻；有欠账时整块停在游标而非 `now`，欠账清空后才结算到目标时刻；`ChunkStreamer` 不再提前 `catch_up(now)` | `history_slice_count_matches`（10 片）、`history_cursor_equal`、`history_paths_identical_state`（逐格比较 type/biomass/flags/updated/corruption + 游标）、`history_seedling_stamped_at_slice_time`（8 株历史幼苗，时间戳早于 T 且已长大）、原有 `spread_is_bounded_per_tick` / `spread_backlog_drains` / `spread_slices_not_replayed` 全部保持 |
| 2 | 植物探索记忆要真实落盘、冷启动与槽隔离，不能只是内存 payload 替换 | 迷雾在 A/B 槽对**同一坐标**分别观察成熟植株 / 腐化地面，`save_slot()` 写盘；新 `WorldSave` 实例从文件读回 payload（植物码 17 / 32）；`load_slot()` 恢复 EXPLORED 渲染 | `fog_file_a_written`、`fog_file_a_cold_read`、`fog_file_b_written`、`fog_file_slots_have_different_memory`（17 ≠ 32）、`fog_file_reload_a_explored`（`dim_vegetation_mature`）、`fog_file_reload_b_explored`（`dim_corrupted`）、`fog_file_b_cold_read_matches_live`；v2 迁移与未来版本拒绝检查保留在原位置 |

## 审查 6156249016 的一条剩余要求 → 证据落点

| # | 要求 | 实现 | 证明它的检查 |
|---|---|---|---|
| 1 | 跨区块历史扩散必须读取该切片时刻的邻区块状态；不能用未来状态向前 `catch_up()` 冒充回滚；保留每 tick 两片和 backlog | `PlantEcology` 的 provider 支持 `(world_tile, at_time)`；`ChunkStreamer` 仅在有历史欠账时构造 `PlantHistoryView`，从确定性基线按排序后的区块顺序逐片重放；普通 tick 仍用当前状态查询。`PlantHistoryView` 只重建植物通道，保留地形/腐化世界事实，不修改活动区块；生成基线缓存避免每次查询重复生成整块 | `cross_history_neighbor_source_matures_midway`（邻块中途出现并成熟、目标随后获得邻源种苗）、`cross_history_replay_starts_before_source`（回放从邻源出现之前开始）、`cross_history_budget_preserved`（首 tick 2 片 / backlog 13）、`cross_history_backlog_drained`（15 片补完、游标 300）、`cross_history_target_paths_identical` / `cross_history_neighbor_paths_identical`（t=0 连续模拟 vs 邻块已在 T、目标首次在 T 加载，两块都逐格比较 type/biomass/flags/updated/corruption + 游标） |

对照路径刻意让邻块在历史中途才产生并成熟种源：初始邻块 border 列为空，成熟带在块内；路径 A 两个块从 t=0 每片同步推进，路径 B 邻块已到 T=300、目标块首次在 T 加载并有界追赶。若 provider 读取邻块当前状态，两条路径的目标块会立即分叉，逐格比较会失败。生产代码只在 `plant_next_slice + 20s <= world_time` 时启用时间感知回放；普通 tick 保持原有轻量路径。

## 审查 6157493298 的一条新增要求 → 证据落点

| # | 要求 | 实现 | 证明它的检查 |
|---|---|---|---|
| 1 | 同一目标区块追赶期间增量保留邻域历史视图；邻域回放要有明确单 tick 上限；用真实 `ChunkStreamer` 生命周期在较大 world_time 连续多个 tick 验证，且不随历史长度增长 | `ChunkStreamer._ecology_history_by_chunk` 按目标区块缓存视图，只在目标数据被替换或卸载时重建；`PlantHistoryView.begin_tick()` + `advance_to()` 每个历史区块最多 2 片，shipped round-robin 全局上限 4 片/tick；视图落后已保存游标时先按预算追平，追不平就跳过目标本 tick，绝不让 provider 用旧状态答复；统计字段 `history_slices` / `history_budget` / `history_view_created` / `history_budget_deferred` | `cross_history_budget_bounded_in_real_streamer`：world_time 一次跳 600 秒（backlog 104），连续 34 个真实 `update_ecology()` tick，逐 tick 邻域切片数 `[4,4,3,4,…,4]` 最大 4、预算 4、后段 4 不超过前段 4；`cross_history_views_reused_not_rebuilt`：49 个活动视图只在预热期创建，后 8 tick 新增 0。原有 `cross_history_target_paths_identical` / `cross_history_neighbor_paths_identical` 与全部 812 条断言保持通过 |

真实路径测试调用的是 controller 的 `debug_advance_ecology(seconds, all_chunks=false)`，也就是正式游戏每 0.25 模拟秒走的那条 `ChunkStreamer.update_ecology()` round-robin；不是直接 new 一个 `PlantHistoryView`。独立 A/B 双区块逐格对照保留，验证这次增量/预算改动没有破坏跨区块确定性。`history_budget_deferred` 记录的是"本 tick 预算已用完，目标本 tick 不推进"，不是无界重放；其数值只出现在追赶已保存游标的预热 tick。

## 审查 6158124615 的一条剩余要求 → 证据落点

| # | 要求 | 实现 | 证明它的检查 |
|---|---|---|---|
| 1 | `_ecology_baseline_cache` 不能随探索范围无界增长；用简单有界缓存/LRU 淘汰；淘汰后重建仍确定性；不破坏 `PlantHistoryView` 与时间推进语义 | 新增 `ECOLOGY_BASELINE_CACHE_LIMIT = CACHE_LIMIT`（256），`_ecology_baseline_order` 最旧在前，命中即移到末尾；`_cache_ecology_baseline()` 超限时淘汰最旧项并累加 `baseline_evicted_total`；缓存对象只读，调用方每次都 `duplicate()` 全部数组，因此重建结果与原始生成逐字节一致；统计新增 `baseline_cache_size` / `baseline_cache_limit` / `baseline_evicted_total` | `baseline_cache_bounded_in_real_streamer`（真实 34 tick 生命周期后 `size=81 ≤ min(256, 49×9)`、淘汰 0）、`baseline_cache_size_capped_after_overflow`（插入 272 个不同区块后 `size=256`、淘汰 98）、`baseline_cache_evicted_chunk_regenerates_identically`（被淘汰区块重建后 tiles / plant_type / biomass / flags / updated 与首次及 `ChunkGenerator.generate()` 完全一致，142 株）、`baseline_cache_kept_entries_stay_identical`（未淘汰项内容不变，326 株） |

上限复用既有 `CACHE_LIMIT` 数值而不是新造一套策略；256 足以覆盖活动区域可能触及的 9×9 邻域跨度，正常游玩不会抖动。测试调用的是 `ChunkStreamer.debug_ecology_origin()` → `_ecology_origin_for()`，也就是真实回放取基线的那条路径，没有另建一份缓存来"通过测试"。视图复用与每 tick 4 片预算的断言（`cross_history_views_reused_not_rebuilt`、`cross_history_budget_bounded_in_real_streamer`）在新提交上仍然通过，说明这次淘汰没有改动回放生命周期。

**已知边界（未扩大范围）：** 历史回放从确定性生成基线重建植物通道，并保留当前地形/腐化标记；它不重建玩家在历史中途逐次采集/清除植物的事件时间线。因此本轮保证的是自然扩散历史与跨区块加载顺序确定性，不是把任意玩家编辑反向回滚到任意时刻。

## 生态四套各自证明了什么

| 套件 | 覆盖 |
|---|---|
| `full`（116） | 生成确定性与顺序无关、基线落在适合地形、**贫瘠地形（海洋/海滩/石地/雪地）一株不长**、**只有一种物种**、腐化远处存在且无植被、采集保留根并再生到上限、无根不恢复、腐化原子清除并阻断生长与新苗、扩散必须有成熟种源且在种子半径内、**种源可以来自隔壁区块**（有/无 provider 对比、结果可复现、四种来源一致）、首次模拟从原点追赶 + 有界欠账 + 不重放、**历史切片真实时间确定性对照**、**双区块跨区块历史回放确定性对照**（邻源中途出现并成熟、逐格比较两块全部生态字段与游标、预算与 backlog 不变）、**真实 streamer 多 tick 邻域回放预算与视图复用**、**历史基线缓存有界与淘汰后重建一致**、**跨区块腐化**（内部/四边/四角/未加载区块，逐格核对且写盘）、存档写读、**自然生态的稀疏记录与冷启动**、**槽位隔离**、**编辑过的区块不会被降级成稀疏记录**、迷雾三态 + **植物记忆的文件级往返与槽位隔离**、以及"没有一格既腐化又有植被"的全局不变量；末尾写出 legacy/broken 的存档 fixture 并检查写成功 |
| `legacy`（12） | 无标记的 v3 与 v2 根版本存档都能加载；世界时间从存档的 500 秒续起；基线被重建并补齐到存档时刻（生物量达到上限）；**迁移只碰植物通道，地形与矿石/地面堆逐字节不变**；**稀疏记录读回后地形与生成结果一致、植物与游标来自记录**；重存后文件带完整生态标记 |
| `broken`（8） | 声明了生态版本却缺少 payload 的区块被拒绝且错误指向具体区块；坏档阻断保存；既腐化又植被的格子被拒绝；未来 schema 版本被拒绝；缺少 generator 版本被拒绝；**稀疏记录缺 payload 被拒绝**；**声称稀疏却带地形的记录被拒绝** |
| `shot`（7） | 成熟野生植被（HUD `wild vegetation 24/24 mature`）→ 采集后同格变幼株（`vegetation_young`）→ 腐化地面无植被（`corrupted`，本 tick 清除 12 株，HUD `Corruption cleared: 12`） |

## 本轮回归抓到的四个真实问题

都不是"测试写错"，而是实现或测试假设真的错了。

| 现象 | 原因 | 处理 |
|---|---|---|
| `mvp02a t12_old_slot_reloads` 失败：回滚后重存旧槽位，磁盘上的地形改动消失 | `modified` 在一次成功写盘后被清掉，第二次存档就把"已编辑但看起来干净"的区块降级成稀疏记录，只留下生态 payload | 新增 `ChunkData.terrain_persisted`：带过地形的区块永远按完整记录写；单测 `edited_chunk_is_not_downgraded` |
| `mvp02a t11_a_file_only_own_chunk` 失败：A 槽文件里出现 B 也改过的 `2,2` | 断言写的是"文件里只有自己那个 key"，而稀疏生态记录本来就会为玩家只是路过、被模拟过的区块留下条目 | 断言改成它真正想守的不变量：`_terrain_keys(file) == [自己的 key]`，其余记录必须是稀疏的，且读 B 的区块得到 A 自己的确定性基线（`t11_a_file_has_no_b_terrain`） |
| `mvp02b` 6 项、`mvp02c_a` 1 项失败：探索记忆仍断言 7 字段 / version=2 / 未来版本 3 被拒绝 | 这些断言描述的是"当前 schema 是 v2"，而审查要求把植物记忆加进去，schema 必然变 | 更新到 v3 / 8 字段 / 未来版本 4，并补两条：7 字段必须是非法 v3（`explore_v3_wrong_length_rejected`）、v2 仍能迁移且植物记忆为空（`explore_v2_still_migrates`） |
| `isolation_slot_b_state biomass=3.07 expected=3.00`（偶发） | `start_new_world` 会 reset 时钟（不再是 suite 开头设的暂停态），带根的幼苗在 `_wait_active` 的几十帧里真实生长 | 每次 `load_slot` 之后**立刻**暂停时钟再等帧，读数不再依赖跑得多快 |

另外两次失败是**证据本身误导**，也一并修了：

- `eco_corrupted.png` 早先那张图里 HUD 的 `Plant under cursor` 读的是一株植物，不是腐化地——光标位置的 `warp_mouse` 在窗口未获得焦点时不生效（从 shell 驱动场景时会这样）。现在 `_warp_mouse_to` 明确标注为 best effort，**没有任何断言或证据结论依赖光标读数**；腐化图靠 `shot_corruption_drawn`（该格确实是 `corrupted`）+ HUD 的 `Corruption cleared` 计数来证明。
- `--headless` 跑 `--uf-eco-mode=full` 会挂住（窗口/HUD 路径），因此生态四套一律用窗口模式跑，脚本里也是这样写的。

`2326361`、`8d4c0d9`、`00b403e` 与 `166f1fa` 四轮**都没有新增失败**：改动只影响生态推进时序、邻域回放生命周期与新增检查；15 套在各自提交上整体重跑后全绿，没有修改任何既有断言期望值来掩盖差异。

## stderr 说明

- `eco_full` / `eco_legacy` / `eco_shot` / `mvp01_auto` / `nav_full` / `sd01_verify` / `sd01_shot`
  只有 `ERROR: Capture not registered: 'beehave'.` —— 引擎/插件退出期噪声，与本任务无关。
- `eco_broken` 的
  `[WorldSave:eco_broken] load failed: modified_chunks[0] is missing its ecology payload`、
  `… ecology payload is invalid`、`… ecology version mismatch: 99`、
  `… missing ecology_generator_version`、以及两条稀疏记录拒绝
  全部是**故意**构造的坏档，套件断言的就是这些拒绝。
- `clock_full`、`mvp02a_persist`、`mvp02b_ore`、`mvp02c_a`、`sd01_full`、`sd01_broken`、`sd01_dup`
  各自负向 fixture 的正常 `push_error`。

## 复现注意事项

- `legacy` / `broken` **必须**带 `--uf-save-slot` 与 `--uf-autoload-save`；缺参数会得到一条明确的
  `eco_*_autoload_missing` 失败，而不是静默通过。
- 生态四套用**窗口模式**（截图与 HUD 读数在同一份日志里；`shot` 必须真实渲染）。
- 生态 fixture（`eco_legacy` / `eco_broken` / `eco_bad_*` / `eco_legacy_v2`）每次跑 `full` 都会重写；
  `legacy` 模式最后会重存 `eco_legacy`，所以**顺序必须是 full → legacy → broken**。
- 新增的 `eco_fog_a` / `eco_fog_b` 槽由 `full` 自己写入，不依赖手工 fixture。
- 所有槽位在 `%APPDATA%/Godot/app_userdata/Unbroken Frontier/saves/` 下。模板项目名 `Maaack's Game Template` 对应的旧目录只属于重命名前的历史运行，不再用于复现。
