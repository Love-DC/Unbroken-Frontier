# Issue #34-A — 树木与木材资源循环：验证报告（第三轮审查修复）

## 1. 交付标识

| 项 | 值 |
| --- | --- |
| 基线 | `main @ 1c77a1115e6062ca56f06c98eaa0a5043d51b2da` |
| 隔离工作区 | `E:/UF-issue34A`（独立仓库，未修改 `E:/Unbroken-Frontier`） |
| 对比工作区 | `E:/UF-issue34A-base`（`git worktree --detach 1c77a111`） |
| 分支 | `feat/issue-34a-tree-wood`（原分支上修复，**未新建 PR**） |
| **代码测试 HEAD** | **`49eb27be0d398b82cbb4e4a1e7e003e966f3ecd9`**（`code_head.txt`；此后只追加 `docs/technical/evidence/issue-34a/` 证据提交，代码不再改动） |
| 引擎 | Godot 4.7.2.stable.official.ed1daf0bf（`D:/工具/Godot_v4.7.2-stable_win64_console.exe`） |
| 总控退出码 | `0`（`sweep.exit` 内容 `EXIT=0`；`sweep.log` 末行 `SWEEP PASS: all 8 stages exited 0 with checks`） |

8 个阶段由 `run_issue34a.sh` 一次性串联执行，判定只看**子进程退出码**与**断言数非零**；日志里的 marker 仅作证据上下文。

## 2. 本轮修复（对应第三轮三项审查意见）

### 2.1 扩散时间片：持久化游标 + 完整重放

原实现的缺陷是 `catch_up()` 只用「当前 `world_time`」抽一次签。Chunk 卸载期间世界时间继续推进时，重载会**永久跳过**中间所有扩散机会。

现在是显式时间片状态机：

- 时间片语义（`tree_types.gd`）：`ESTABLISHMENT_INTERVAL = 20.0`，片 `k` 覆盖 `(k*20, (k+1)*20]`；抽签盐只由 `k` 决定（`establishment_salt_for_slice(k)`），与调用时刻无关。
- 持久化游标：`ChunkData.tree_next_slice`（float）。`-1` = 从未模拟 = t=0 基线，所以首次 catch-up 一定从第 0 片开始重放全部历史，而不是从「现在」开始。
- `TreeEcology.catch_up(data, now, seed, provider, max_slices)` 逐片循环，每片固定做三件事：`grow_to(slice_time)` 生长 → `run_establishment_slice(k, slice_time, seed, provider)` 扩散 → `cursor = slice_time` 写回 `data.tree_next_slice`。
- 固定点快进：某片候选数为 0 时，游标直接跳到「最早成熟时刻」或 `now` 的片边界。**结果不变**（中间片没有候选格，不可能产生树），但避免每个加载区块全扫描历史。有界调用者（`max_slices > 0`）在快进后立即退出，保证流式调度每 tick 只推进一片。
- 暂停不推进：`world_time` 不动时 `catch_up` 的 while 条件不成立，游标保持原值（`no_advance_without_time`、`paused_world_does_not_advance_tree_slices`）。
- 同一片内新幼苗不是种源：`run_establishment_slice` 先对整片做一次 `grow_to` 与候选搜集，再统一写回，因此本片刚建立的幼苗本轮只以 `growth` 初始值存在，不参与本片抽签（`seedling_not_source_in_same_slice`、`seedling_needs_to_mature_before_seeding`）。
- `TreeEcology.signature()` 纳入 `tree_next_slice`，游标不同即签名不同，测试无法用「树相同」掩盖时间线分叉。

### 2.2 跨 Chunk 种源：世界坐标查询 + 时间一致的历史视图

原实现在搜索成熟树时，坐标超出当前 `ChunkData` 范围就直接 `continue`，导致区块边缘森林格永远拿不到隔壁的种源。

- **绝对世界格坐标**：种源查询统一改成 `provider(world_tile, at_time)`，`world_tile` 是绝对格坐标，不再先做 chunk 内裁剪。相邻区块的成熟树因此可以为目标区块边缘格提供种源（`east_border_seeded_from_west_chunk`、`negative_border_seeded_across_chunks`、`vertical_border_seeded_across_chunks`，覆盖 `(31,y)→(32,y)`、`(-1,y)↔(0,y)` 与纵向边界）。
- **未加载 ≠ 无树**：provider 返回 `{"available": false}` 表示「此刻无法观测」，调用方必须**跳过该格**并计入 `unresolved`，绝不能当成空地（`unavailable_neighbour_is_not_empty`）。`ChunkStreamer` 把该计数暴露为 `tree_unresolved`。
- **历史时间片用历史状态**：新增 `TreeHistoryView`（`godot/scripts/world/tree_history_view.gd`）。它为 3×3 邻区各建一个影子 `ChunkData`（terrain/corruption 取自真实区块，树通道取自确定性生成基线，游标从 0 开始），按排序后的 chunk key 逐片锁步推进，用的就是 `TreeEcology.advance_one_slice` —— 与线上完全同一条规则。历史重放查询历史片时读到的是**该片时刻**的邻区状态，绝不会读到已经推进到未来的线上区块。
- 视图落后且本轮预算耗尽时返回 `available=false`（而不是旧状态），把「观测不足」显式暴露给上层；`streamer_replay_never_guessed_a_neighbour=true step=0 jump=0` 即断言整轮重放中猜邻区的次数为 0。
- 加载顺序无关：`TreeHistoryView` 与 `CHUNK_KEY` 排序保证 9 个影子块的推进次序固定，与真实加载顺序无关（`chunk_load_order_independent=true ab=[1, 6] ba=[1, 6]`，且 `load_order_fixture_really_established` 证明夹具确实建出了树，不是「两边都空」的假相等）。
- **明确边界（写入文件头注释）**：邻区里的玩家砍伐不会被回放到该邻区的过去——重建「t=40 时隔壁那棵树还在不在」需要逐树编辑日志，本 issue 明确不引入。目标区块自身是活数据，自己的砍伐被尊重；邻区只贡献确定性自然史。结果仍是 `(seed, terrain, corruption, 目标区块存档状态)` 的纯函数，因此加载顺序无法改变它。

### 2.3 存档版本：树木子 schema 升到 v2，迁移规则显式

| 项 | 规则 |
| --- | --- |
| 当前树木子 schema | `TreeTypes.SCHEMA_VERSION = 2`（新增必填字段 `tree_cursor`） |
| 旧子 schema | `TreeTypes.LEGACY_SCHEMA_VERSION = 1`（**不得**出现 `tree_cursor`） |
| root `tree_version` | 必须是 `1` 或 `2`，且必须与每个 chunk 的 `tree_version` **一致**；不一致直接拒绝 |
| `WorldSave` 根版本 | **未升级**（仍为 v4）。理由：树木子 schema 与 WorldSave 根格式正交，根版本只在根结构真的变化时才该动 |
| v2 chunk | 必须带 `tree_cursor`；缺失 → 拒绝 |
| v1 chunk | 必须不带 `tree_cursor`；带了 → 拒绝（历史上不可能出现） |
| v1 迁移 | 游标 = `slice_boundary(saved_world_time)`，即存档时间落在哪一片的右边界；随后该 chunk 标记 `ecology_dirty`，按存档自身的 corruption/terrain 重建树木 |
| 半条记录 | 只有 `trees` 或只有 `tree_version` → 拒绝 |
| 无 ecology 标记却带 `tree_version` | 拒绝 |
| 缺游标的损坏存档 | **拒绝**，不会被静默当作全新森林 |

负向用例先在槽里放一个哨兵区块，再加载坏档，断言 `ok=false` 且 `modified_chunk_count==1 / has_modified_chunk("7,7")` 仍成立 —— 即**没有任何部分替换**（11 个坏档 × 3 条断言 = 33）。

## 3. 阶段测试与完整退出码

| 阶段 | 内容 | 断言数 | 退出码 | 证据 |
| --- | --- | ---: | ---: | --- |
| `unit` | 时间片游标、跳跃等价、跨 Chunk 种源、生命周期、chunk 级 schema | 59 | **0** | `sweep/unit.stdout.log`, `.exit` |
| `integration` | 真实调度/导航/预留/工作周期、跨区块卸载重载、流式 vs 跳跃 | 19 | **0** | `sweep/integration.stdout.log`, `.exit` |
| `persist_write` | 真实场景推进生态并砍伐写槽 | 6 | **0** | `sweep/persist_write.stdout.log`, `.exit` |
| `migration` | 真实 v4 档 → pre-tree 旧档；v1 子 schema 迁移（腐化 + 地形 + 全状态） | 33 | **0** | `sweep/migration.stdout.log`, `.exit` |
| `schema` | 11 个坏档 + 1 个合法档，断言无部分替换 | 38 | **0** | `sweep/schema.stdout.log`, `.exit` |
| `persist_read` | **新 Godot 进程**，同槽读回（含游标续跑） | 9 | **0** | `sweep/persist_read.stdout.log`, `.exit` |
| `shot` | 真实窗口 1280×720 截图 | 10 | **0** | `sweep/shot.stdout.log`, `.exit` |
| `regression` | 既有 15 套，命令参数不变 | 15/15 套（819 条） | **0** | `sweep/regression.log`, `sweep/regression/*.exit` |
| **总计** | | **174 新增断言 + 15 套回归** | **0** | `sweep.log` |

`run_issue34a.sh` 本轮同时修掉一个**脚本**缺陷：它原先用 `$(dirname "$0")` 拼回归脚本路径，而脚本在开头 `cd "$PROJ"`，相对路径调用时该路径失效（上一版会得到 `exit=127`）。现在开头就把自身目录解析成绝对路径 `SELF_DIR`，并在回归脚本不存在时 `FATAL ... exit 2` 硬失败，不再可能把「找不到脚本」伪装成阶段失败。本次 sweep 就是用**相对路径**调用脚本跑出来的，已覆盖该修复。

## 4. 审查要求 → 断言对照

### 4.1 问题一：补齐时间片重放

| 审查要求 | 断言（真实日志行） |
| --- | --- |
| 有持久化扩散游标 | `tree_cursor_unset_before_first_tick=true cursor=-1.0`、`tree_cursor_advances_on_slice_boundary=true cursor=40.0 slices=2`、`tree_cursor_persisted_roundtrip=true cursor=40.0` |
| 按游标补算**所有**未处理时间片 | `jump_replays_every_slice=true established=139 slices=20 cursor=400.0`（一次跳到 t=400 共重放 20 片，而不是抽一次签） |
| 每片按确定性规则执行 | 盐只由 `k` 决定（`establishment_salt_for_slice(k)`），见 `same_slice_fixture_found=true source=(2, 16)` |
| 多片连续推进 = 一次跳跃 | `jump_and_steps_establish_the_same_trees=true stepped=162 jumped=162` |
| 整条链路（流式）也等价 | `streamer_step_and_jump_agree=true step=d535bc2c58d9 jump=d535bc2c58d9`（**签名逐字节相同**，签名含游标） |
| 卸载 / 保存 / 重载 / 补算 = 持续加载 | `unload_reload_matches_continuous=true cursor=400.0 slices=14`、`restart_resumes_cursor_at_or_after_saved_slice=true reloaded=200.0 saved=200.0` |
| 同 seed / 同初始状态 / 同最终 `world_time` ⇒ 同分布 | `chunk_load_order_independent=true ab=[1, 6] ba=[1, 6]`、`unload_reload_matches_continuous`、`streamer_step_and_jump_agree`（三者均比对签名或逐格树集合） |
| 生长 / 种源扩散 / 持久化时间一致 | `saved_chunk_carries_disperal_cursor=true file=200.0 written=200.0`、`streamer_cursor_follows_world_time=true step=200.0 jump=200.0` |
| 新幼苗不能在同一片立即当种源 | `seedling_not_source_in_same_slice=true a=1478584277 b=0`、`seedling_needs_to_mature_before_seeding=true a_growth=65 b=0` |
| 暂停时不推进时间片 | `no_advance_without_time=true cursor=200.0`、`paused_world_does_not_advance_tree_slices=true clock=200.889->200.889 cursor=200.0->200.0` |
| 腐化地块补算期间仍不恢复树木 | `corruption_survives_replay_gap=true trees=0`、`corruption_permanently_blocks_trees=true residual=0` |

### 4.2 问题二：允许跨 Chunk 种源传播

| 审查要求 | 断言（真实日志行） |
| --- | --- |
| 用绝对世界格坐标查询种源 | provider 签名 `(world_tile, at_time)`；`east_border_seeded_from_west_chunk=true id=352698092 unresolved=0` |
| `(31,y) → (32,y)` | 同上（目标格位于东侧区块西边界，唯一合法种源在 `(31,y)`） |
| `(-1,y) ↔ (0,y)` | `negative_border_seeded_across_chunks=true id=1240374201` |
| 纵向边界 | `vertical_border_seeded_across_chunks=true id=484370509` |
| 仍遵守森林地形 / 腐化 / 有效成熟种源 / 确定性时间片 | `non_forest_target_cannot_be_seeded=true trees=1`、`corrupted_target_cannot_be_seeded=true no tree`、`corrupted_source_cannot_seed=true no tree`、`immature_neighbour_cannot_seed=true no tree` |
| 不能把未加载区块当作无树 | `unavailable_neighbour_is_not_empty=true unresolved=1`、`streamer_replay_never_guessed_a_neighbour=true step=0 jump=0`、`cross_chunk_chunk_authority=true no tree` |
| 历史重放读对应时间片的邻区状态 | `TreeHistoryView` 锁步推进；`streamer_replay_never_guessed_a_neighbour` + 签名一致断言共同证明没有未来状态泄漏 |
| 不同 Chunk 加载顺序不改变最终结果 | `chunk_load_order_independent=true ab=[1, 6] ba=[1, 6]`、`load_order_fixture_really_established=true trees_b=6` |

### 4.3 存档与版本

见 §2.3 表格；对应断言：`ecology_payload_has_trees=true version=2`、`root_has_tree_version=true tree_version=2`、`chunk_current_root_requires_cursor=true v2 without tree_cursor`、`v1_payload_migrates_with_save_time=true cursor=300.0`、`v1_payload_with_cursor_rejected=true v1 + tree_cursor`、`chunk_version_must_match_root=true root=1 chunk=2`、`v1_migration_cursor_from_save_time=true cursor=600.0 expected=600.0`、`v1_migration_no_tree_on_blocked_cells=true corrupted/non-forest empty`、`v1_migration_reports_current_schema=true saved=1 current=2`，以及 `schema_*` 11 组拒绝 + `schema_no_partial_*` 11 条。

## 5. 关键结果行

`head=` 为代码测试 HEAD 全 40 位（日志原样）：

```
[ISSUE34A_RESULT] mode=unit ok=true passed=59 failed=0 exit=0 head=49eb27be0d398b82cbb4e4a1e7e003e966f3ecd9
[ISSUE34A_RESULT] mode=integration ok=true passed=19 failed=0 exit=0 head=49eb27be0d398b82cbb4e4a1e7e003e966f3ecd9
[ISSUE34A_RESULT] mode=persist_write ok=true passed=6 failed=0 exit=0 head=49eb27be0d398b82cbb4e4a1e7e003e966f3ecd9
[ISSUE34A_RESULT] mode=migration ok=true passed=33 failed=0 exit=0 head=49eb27be0d398b82cbb4e4a1e7e003e966f3ecd9
[ISSUE34A_RESULT] mode=schema ok=true passed=38 failed=0 exit=0 head=49eb27be0d398b82cbb4e4a1e7e003e966f3ecd9
[ISSUE34A_RESULT] mode=persist_read ok=true passed=9 failed=0 exit=0 head=49eb27be0d398b82cbb4e4a1e7e003e966f3ecd9
[ISSUE34A_RESULT] mode=shot ok=true passed=10 failed=0 exit=0 head=49eb27be0d398b82cbb4e4a1e7e003e966f3ecd9
REGRESSION PASS: all 15 suites exited 0
SWEEP PASS: all 8 stages exited 0 with checks
```

时间片等价（三条互相独立的证据链，签名均含游标 `tree_next_slice`）：

```
[ISSUE34A_CHECK] jump_and_steps_establish_the_same_trees=true stepped=162 jumped=162
[ISSUE34A_CHECK] unload_reload_matches_continuous=true cursor=400.0 slices=14
[ISSUE34A_CHECK] streamer_step_and_jump_agree=true step=d535bc2c58d9 jump=d535bc2c58d9
[ISSUE34A_CHECK] streamer_cursor_follows_world_time=true step=200.0 jump=200.0
```

跨 Chunk 种源：

```
[ISSUE34A_CHECK] east_border_seeded_from_west_chunk=true id=352698092 unresolved=0
[ISSUE34A_CHECK] negative_border_seeded_across_chunks=true id=1240374201
[ISSUE34A_CHECK] vertical_border_seeded_across_chunks=true id=484370509
[ISSUE34A_CHECK] chunk_load_order_independent=true ab=[1, 6] ba=[1, 6]
[ISSUE34A_CHECK] unavailable_neighbour_is_not_empty=true unresolved=1
```

## 6. 截图（真实窗口，1280×720）

| 文件 | 内容 |
| --- | --- |
| `sweep/shots/01_forest_generated.png` | 相机 4× 近景对准待砍伐的那棵树；`tree_overlay_rendered=true atlas=1` |
| `sweep/shots/02_tree_chopped.png` | 同一位置砍伐后；`shot_tree_overlay_erased=true rendered=-1`、`shot_wood_on_ground=true wood.log=4` |
| `sweep/shots/03_cross_chunk_tree.png` | 跨区块边界 `(32,5)` 的树 |
| `sweep/shots/pixel_diff.txt` | 01 与 02 逐像素对比：`changed_pixels=2080`，包围盒 `614,330–665,385`（4× 缩放下即**恰好一格**），中心 `640,352` 正是视口中心 |

即：两张真实画面之间唯一变化的区域，就是被砍掉的那一格；树精灵消失与地面木材产出发生在同一次提交里。

## 7. 既有生态 / 物品 / 存档回归

干净基线 worktree `E:/UF-issue34A-base` 与功能分支使用同一 `run_regression.sh`、同一隔离 APPDATA 策略。

| 套件 | 基线 exit | 功能 exit | 基线断言 | 功能断言 |
| --- | ---: | ---: | ---: | ---: |
| eco_full | 0 | 0 | 116 | 116 |
| eco_legacy | 0 | 0 | 12 | 12 |
| eco_broken | 0 | 0 | 8 | 8 |
| eco_shot | 0 | 0 | 7 | 7 |
| sd01_full | 0 | 0 | 75 | 75 |
| sd01_verify | 0 | 0 | 5 | 5 |
| sd01_broken | 0 | 0 | 4 | 4 |
| sd01_dup | 0 | 0 | 2 | 2 |
| sd01_shot | 0 | 0 | 7 | 7 |
| mvp01_auto | 0 | 0 | 31 | 31 |
| clock_full | 0 | 0 | 27 | 27 |
| nav_full | 0 | 0 | 31 | 31 |
| mvp02a_persist | 0 | 0 | 178 | 178 |
| mvp02b_ore | 0 | 0 | 150 | 150 |
| mvp02c_a | 0 | 0 | 166 | 166 |

- 15/15 退出码全 0；按「断言名 + PASS/FAIL」做集合比对：**基线 819 条、功能 819 条，差集为空、翻转 0 条**（`suites 15 baseline_checks 819 feature_checks 819 suites_with_diff 0 flipped 0`）。
- 归一化 stderr 的 ERROR/WARNING 行（数字归一为 `#`）：基线 45 行、功能 45 行，**差异 0 条**。实际内容为负向用例刻意打印的加载失败日志与 `Capture not registered: 'beehave'` 提示，均为基线既有。
- 原始日志在 `sweep/regression/` 与 `baseline/`（`baseline/base_head.txt` = `1c77a111`）。

## 8. 前两轮修复要点（本轮仍有效，未回退）

1. **砍伐即移除个体**：`commit_chop()` 清空 `tree_id/tree_growth/tree_roots/tree_updated` 四通道，无树桩状态，`REGROW_PER_SECOND` 已删除；被砍格只能靠**有效成熟种源**在后续时间片重新建立，且新个体 `seedling_id` 把建立时间折进哈希，必然不同于旧 id。
2. **旧档迁移以存档自身 corruption/terrain 为准**：`TreeEcology.adopt_baseline()` 逐格判定，腐化格与非森林格连同 id/roots/时钟一起清空。
3. **schema 严格化**：root/chunk 版本强耦合、半条记录拒绝、坏档不部分替换（本轮在此基础上加 `tree_cursor` 约束并升到 v2）。

## 9. 用户数据与隔离

所有 Godot 进程（导入、各阶段、截图）统一导出隔离 `APPDATA`（本次为 `E:/UF-issue34A/.workbuddy/tmp/ev-appdata-r4`）；真实玩家档案与 `saves/default` 未被写入。主工作区 `E:/Unbroken-Frontier` 未被修改，真实玩家存档未被触碰。

## 10. 证据链接与复现

- **PR #38**（原 PR，未新建、未合并）：https://github.com/Love-DC/Unbroken-Frontier/pull/38
- 代码提交：`49eb27be0d398b82cbb4e4a1e7e003e966f3ecd9`
- 复现（脚本已支持相对路径调用）：

```bash
APPDATA="<tmp>/ev-appdata" \
PROJ="E:/UF-issue34A/godot" \
OUT="E:/UF-issue34A/docs/technical/evidence/issue-34a/sweep" \
HEAD_VALUE=49eb27be0d398b82cbb4e4a1e7e003e966f3ecd9 \
bash docs/technical/evidence/issue-34a/run_issue34a.sh
```

## 11. 已知环境事实（与本次改动无关）

- 历史轮次中 `mvp02a_persist` 曾有一次在引擎启动后、首条断言前以 `exit=139`（SIGSEGV）退出，stderr 为空；同命令重跑 3 次均 `178/178`。本轮 sweep 未复现。
- `godot/scripts/world/power_grid.gd` 在基线上就有 `BuildingTypes.is_power_conduit()/power_demand()/power_supply()` 未定义的解析错误（导入日志可见），本轮未触碰该模块。
- 回归 stderr 中的 `ERROR: Capture not registered: 'beehave'` 为既有插件提示，基线一致。
