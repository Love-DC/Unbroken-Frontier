# MVP-03 实测日志与反证分析

引擎：`Godot Engine v4.7.2.stable.official.ed1daf0bf`，Windows 10。
被测工作区 HEAD：见 `RUN_HEAD.txt`（提交后补）。
所有 `ok=true` 均以逐条 `[PASS]/[FAIL]` 行与 JSON 报告交叉核对；故意注入的错误日志单列在「反证」一节。

## 1. 正式结果（全部实跑）

| 套件 | 命令要点 | 结果 |
| --- | --- | --- |
| MVP-03 full headless | `auto_mining_test.tscn -- --uf-03-mode=full` | 61/61 |
| MVP-03 full graphical | 同上 + `--uf-mvp-hud --uf-03-shot-prefix` | 63/63（2 张截图断言） |
| MVP-03 prepare | `--uf-03-mode=prepare` | 4/4 |
| MVP-03 verify（跨进程） | `--uf-03-mode=verify --uf-autoload-save --uf-save-slot=mvp03_restart` | 7/7 headless；8/8 graphical（含重启截图） |
| MVP-03 broken-start | `--uf-03-mode=broken-start --uf-autoload-save --uf-save-slot=mvp03_broken` | 5/5 |
| MVP-02C-A full headless/graphical | `--uf-02c-mode=full --uf-save-slot=mvp02c_a --uf-mvp-speed=2400` | 166/166，166/166 |
| MVP-02C-A prepare → verify | 对应模式与 restart slot | 9/9 → 19/19 |
| MVP-02C-A broken-start ×9 | 9 种坏档各一次 | 20/20 × 9 |
| MVP-02B full headless/graphical | `--uf-ore-mode=full --uf-save-slot=mvp02b_ore --uf-mvp-speed=2400` | 148/148，148/148 |
| MVP-02A persistence | `--uf-persist-mode=full --uf-mvp-speed=2400` | 174/174 |
| MVP-01 headless/graphical | `colony_exploration_test.tscn -- --uf-mvp-auto` | 31 项 ok=true，31 项 ok=true |
| Tile budget | `tile_budget_test.tscn` | 28 项 ok=true，max_frame_ops=1024，budget_exceeded=0 |
| Chunk core | `test_chunk_core.gd` | 12 项 ok=true |
| Save roundtrip native / vecs | `test_save_roundtrip.gd -- --backend=…` | 19/19，19/19 |
| ECS facade native / vecs | `test_ecs_facade.gd -- --backend=…` | 17/17，17/17 |

注：02C-A / 02B / MVP-01 的图形运行未传截图前缀，因此计数与历史带截图的 172/151/38 不同；本轮全部报告已按运行后立即复制的方式归档，避免 headless 与 graphical 共用文件名互相覆盖。

## 2. 关键实测值

- `mine_autonomous_target_found`：C0 在已发现矿 `(3,3)` 上进入 `auto=true, has_target=true`，认领owner=0；走到邻格后 `working=true`，`remaining 2 → 1 → 0`。
- `mine_reselect_after_depletion`：`(3,3)` 采空后其认领释放，C0 改选 `(6,3)` 并重新登记认领。
- `claim_two_workers` / `claim_distinct_tiles`：两名开启开关的殖民者分别认领 `(3,3)` 与 `(6,3)`，没有重复认领。
- `claim_single_target_only_one_worker`：仅 `(6,3)` 有矿时，两人中只有一人取得工作，另一人 `has_target=false`。
- `hidden_*` 与 `stale_memory_*`：`(28,28)` 始终是 `UNEXPLORED`；`(14,14)` 是 `EXPLORED`、实时有矿但记忆为空；两者都没有被选中，殖民者没有朝它们移动。
- `save_contains_work_settings`：`{"version":1,"auto_mine":[0]}`；删掉该字段的旧档读入后两个开关都关闭。
- `bad_save_rejected` / `bad_save_error_specific`：重复索引坏档被拒，诊断串 `work_settings.auto_mine has a duplicate colonist index`，原文件哈希不变。
- `broken_*`：坏档启动时 `_load_failed=true`、拒绝写盘、原文件哈希不变、active_chunks=0。

## 3. 反证（故意改坏代码后重跑，随后已还原）

1. 在 `_run_auto_mining()` 开头直接 `return`（禁用整个自主循环）：full **45/58**（13 项 FAIL，覆盖目标发现、认领、采矿、采空改选、互斥）。
2. 目标发现从「记忆矿」改成「实时区块矿」（第一次临时改动误用了错误的键名 `ore_remaining`，实时字典实际键为 `remaining`，因此只造成了全量无目标；更正键名后重跑）：full **58/61**，`hidden_not_selected` / `stale_memory_not_selected` / `hidden_no_wander` 三项 FAIL，C0 直接选中了未观察过的 `(14,14)`，证明迷雾守卫断言有效。
3. 去掉占用检查（`occupied.has(k)` 恒假）：full **60/61**，`claim_single_target_only_one_worker` FAIL，两名殖民者同时工作于 `(6,3)`，证明互斥断言有效。

所有反证改动均已从工作区移除；最终 headless 61/61、graphical 63/63。

## 4. 日志中的预期错误

- `ERROR: [WorldSave:mvp03_auto_mining] load failed: work_settings is invalid: work_settings.auto_mine has a duplicate colonist index`：来自坏档断言的故意触发。
- `ERROR: Capture not registered: 'beehave'`：插件卸载噪声，历史各阶段均存在，与本次改动无关。
