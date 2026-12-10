# MVP-06A 野生食草动物生态 — 本地验收记录（Issue #82）

本文件只记录**实际执行过**的运行。没有执行的检查项不会被写成 PASS。所有数字来自同目录下 `runs/*.stdout.log` 与 `runs/*.exit`，没有手工转录。

## 1. 基线与环境

| 项目 | 值 |
| --- | --- |
| 远程基线 `main` | `c0dacf5c4838b441abddaefabef8f8e48f1cf32c` |
| 分支 | `feat/issue-82-mvp06a-herbivore-ecology` |
| **代码 HEAD（所有运行的实际工作点）** | `d6b53663f07507ba4e598a51f916e240aa4b933c` |
| 该 HEAD 的父提交 | `c0dacf5c4838b441abddaefabef8f8e48f1cf32c` |
| Godot | `4.7.2.stable.official.ed1daf0bf`（`runs/../godot-version.txt`） |
| 引擎路径 | `D:/工具/Godot_v4.7.2-stable_win64_console.exe` |
| 隔离工作区 | `E:/UF-issue82`（独立 worktree；日常 checkout 未改动） |
| 基线对照工作区 | `E:/UF-base`（独立 worktree，detached `c0dacf5`） |
| 隔离 APPDATA | 每个 Godot 进程独立（`.evidence/appdata/<suite>/`，未提交，体积原因） |
| 用户存档 | 未读写 |

`checkout-head.txt`：`d6b53663f07507ba4e598a51f916e240aa4b933c`
`worktree-status.txt`：除本证据目录与两个 Godot 自动生成的 `.gd.uid` 外无改动。

## 2. 套件矩阵（34 次运行）

`runs/suite_matrix.json` 是本表的机器可读来源，由 `build_matrix.py` 从 `runs/*.stdout.log` + `runs/*.exit` 解析生成。

| # | 套件 | exit | passed/total | 判定 |
| --- | --- | --- | --- | --- |
| 1 | `import` | 0 | 1/1 | PASS |
| 2 | `fauna_full` | 0 | 102/102 | PASS |
| 3 | `fauna_persist` | 0 | 7/7 | PASS |
| 4 | `fauna_migration` | 0 | 12/12 | PASS |
| 5 | `fauna_world_shot` | 0 | 12/12 | PASS |
| 6 | `plant_full` | 0 | 116/116 | PASS |
| 7 | `tree_loop` | 0 | 73/73 | PASS |
| 8 | `ore_loop` | 1 | 150/151 | INVALID INVOCATION（见 §4） |
| 9 | `ground_items` | 2 | 48/51 | PRE-EXISTING BASELINE FAILURE（见 §5） |
| 10 | `persistence` | 0 | 178/178 | PASS |
| 11 | `world_streaming` | 0 | 1/1（`holes=0 avg=7.19 p95=15.64 max=16.19`） | PASS |
| 12 | `simulation_clock` | 0 | 27/27 | PASS |
| 13 | `colony_exploration` | 0 | 31/31 | PASS |
| 14 | `building_research` | 1 | 200/201 | INVALID INVOCATION（见 §4） |
| 15 | `player_hud` | 0 | 43/43 | PASS |
| 16 | `ux01` | 0 | 83/83 | PASS |
| 17 | `work_identity` | 0 | 120/120 | PASS |
| 18 | `work_identity_roster` | 0 | 26/26 | PASS（文档化参数） |
| 19 | `storage` | 0 | 85/85 | PASS |
| 20 | `haul` | 0 | 31/31 | PASS |
| 21 | `cargo` | 0 | 49/49 | PASS |
| 22 | `autonomous_work` | 0 | 75/75 | PASS |
| 23 | `navigation` | 0 | 31/31 | PASS |
| 24 | `camera_control` | 0 | 57/57 | PASS |
| 25 | `rest_loop` | 0 | 83/83 | PASS |
| 26 | `food_loop` | 0 | 88/88 | PASS |
| 27 | `readability` | 0 | 69/69 | PASS |
| 28 | `tile_budget` | 0 | 28/28（`max_frame_ops=1024 budget_exceeded=0`） | PASS |
| 29 | `art_assets` | 0 | 60/60 | PASS |
| 30 | `placement_legality` | 2 | 17/25 | PRE-EXISTING BASELINE FAILURE（见 §5） |
| 31 | `base_ground_items` | 2 | 48/51 | BASELINE CONTROL RUN（§5 对照） |
| 32 | `base_placement_legality` | 2 | 17/25 | BASELINE CONTROL RUN（§5 对照） |
| 33 | `ore_loop_documented` | 0 | 151/151 | PASS（文档化参数） |
| 34 | `building_research_documented` | 0 | 201/201 | PASS（文档化参数） |

合计：**本分支引入的新失败 0 项**（`suite_matrix.json.totals.unexplained_fail = 0`）。

## 3. 实际执行命令

完整命令原文见 `commands.txt`、`commands-rest.txt`、`commands-tail.txt`、`commands-documented.txt`。所有引擎参数与驱动参数之间必须有独立 `--` 分隔符；放在 `--` 之前的驱动参数会被引擎自己吃掉，驱动会静默停在等待状态（本轮第一批验收就因此空转了 29 分钟，已修正脚本）。

动物新套件（本切片的核心运行）：

```
# 进程内 102 条
Godot --headless --path E:/UF-issue82/godot res://scenes/dev/fauna_ecology_test.tscn \
  -- --uf-fauna-mode=full --uf-suite-id=fauna_full --uf-head=d6b5366

# 跨进程：先写存档（含 fauna_expected.json 期望值）
Godot --headless --path E:/UF-issue82/godot res://scenes/dev/fauna_ecology_test.tscn \
  -- --uf-fauna-mode=persist_read --uf-save-slot=fauna_persist --uf-autoload-save \
     --uf-suite-id=fauna_persist --uf-head=d6b5366

# 旧档迁移
Godot --headless --path E:/UF-issue82/godot res://scenes/dev/fauna_ecology_test.tscn \
  -- --uf-fauna-mode=migration --uf-suite-id=fauna_migration --uf-head=d6b5366

# 正式世界场景 GUI（非 headless）
Godot --path E:/UF-issue82/godot res://scenes/dev/fauna_world_shot.tscn \
  -- --uf-fauna-shot-prefix=E:/UF-issue82/docs/technical/evidence/issue-82/runs/fw_
```

`fauna_persist` 是**两个进程**：`fauna_full` 那一轮结束时写入存档槽 `fauna_persist` 并产出
`runs/../fauna_expected.json`（断言 `persist_fixture_saved`、`persist_expected_written`）；
随后独立启动的新进程用 `--uf-autoload-save --uf-fauna-mode=persist_read` 加载该存档并逐项比对。

## 4. 参数不符导致的红

| 套件 | 裸命令 | 唯一失败项 | 修正后 |
| --- | --- | --- | --- |
| `ore_loop` | exit 1，150/151 | `[FAIL] save_session_slot slot=default` | `--uf-ore-mode=full --uf-save-slot=mvp02b_ore --uf-mvp-speed=2400` → 151/151 exit 0 |
| `building_research` | exit 1，200/201 | `[FAIL] save_session_slot default` | `--uf-02c-mode=full --uf-save-slot=mvp02c_a` → 201/201 exit 0 |
| `work_identity_roster` | 未按 roster 模式调用会跑整套 identity 断言 | — | `--uf-identity-mode=roster` → 26/26 exit 0 |

三者都不是代码缺陷：默认会话槽与既有套件的存档槽约定冲突，属既有测试脚手架的调用契约。

## 5. 既有基线失败对照

在**未改动的**基线 worktree `E:/UF-base`（detached `c0dacf5`）上用同一条命令、同一个 Godot 重跑：

| 套件 | 本分支 HEAD | 基线 `c0dacf5` | 失败项 |
| --- | --- | --- | --- |
| `ground_items` | 48/51，exit 2 | 48/51，exit 2 | `compat_v1_additive_load`、`v2_migrate_load`、`v3_migrate_load` |
| `placement_legality` | 17/25，exit 2 | 17/25，exit 2 | `ocean_origin_rejected`、`unavailable_terrain_rejected`、`sealed_by_walls_rejected`、`bench_interact_blocked_rejected`、`preview_rejects_ocean`、`commit_rechecks_gate`、`overlap_still_rejected`、`out_of_range_still_rejected` |

对照日志：`runs/base_ground_items.*`、`runs/base_placement_legality.*`。

```
$ diff <(grep -E '^\[FAIL\]' runs/ground_items.stdout.log) \
       <(grep -E '^\[FAIL\]' runs/base_ground_items.stdout.log)
$ echo $?
0
```

两者的 `[ISSUE28_RESULT]` / `[PLACEMENT_LEGALITY_RESULT]` 行在 passed/failed 上完全一致；`placement_legality` 的 8 条失败是本地化错误文案（中文）与断言期望（英文）不一致，属 Issue #52 就存在的基线问题。

## 6. 机器可读产物索引

| 文件 | 内容 |
| --- | --- |
| `runs/suite_matrix.json` | 34 次运行的 exit code、结果行、passed/total、判定 |
| `runs/fauna_ecology_report.json` | `fauna_full` 的 102 条断言逐条 `{detail, ok}` + `fauna` 运行统计 + `head`/`engine`/`seed` |
| `runs/fauna_ecology_persist_report.json` | 跨进程读档 7 条 |
| `runs/fauna_ecology_migration_report.json` | 旧档迁移 12 条 |
| `runs/fauna_world_shot_report.json` | 正式场景 GUI 12 条 |
| `runs/fauna_expected.json` | 写入进程产出的期望快照（`ids`、`signature`、`cursor`、`biomass`） |
| `runs/*.stdout.log` / `*.stderr.log` / `*.exit` | 每个套件的原始输出与退出码 |
| `runs/fw_world_herd.png` | 正式场景截图：兽群在殖民者旁（1280×720） |
| `runs/fw_world_herd_after_tick.png` | 推进 8 个世界 tick 后，位置已改变 |
| `runs/fw_world_fog_memory.png` | 区块转 EXPLORED 后兽群以暗色记忆绘制 |

`fauna_full` 报告里的关键运行统计：`animals=777`、`chunks=49`、`backlog=0`、`slices_total=2083`、`born_total=59`、`died_total=11`、`biomass_eaten_total=32202.0`、`transferred_total=15`、`land_failures={}`。

## 7. 覆盖不足与已知偏差

1. `fauna_full` 里 `cross_chunk_transfer_happened` 的 detail 是 `transfers=2 east=0->1 failures={}`：只观察到 2 次成功转移，不是压测规模。跨区块路径的主要保障来自原子性与 ID 不变性断言，不是大样本统计。
2. `offline_gap` 只覆盖一次 30 秒以上的粗补算场景（`coarse=43`），没有覆盖多个连续粗补算窗口叠加。
3. `world_streaming` 的 `holes=0` 是在本切片默认视距与 49 常驻区块下测得，不代表更大视距。
4. `placement_legality` 的 8 条与 `ground_items` 的 3 条既有失败**未修复**（超出 Issue #82 范围，且修复需要动 Issue #52 的本地化契约与 chunk 兼容夹具），仅做了基线复现对照。
5. `import` 阶段 Godot 为两个缺少 sidecar 的既有脚本生成了 `.gd.uid`
   （`godot/scripts/dev/fixture_preflight_driver.gd.uid`、
   `godot/scripts/dev/regression_result.gd.uid`）。仓库已跟踪 400 个同类文件，
   故这两个也一并入库；它们不改变任何运行行为。

## 8. 复现方式

```bash
git worktree add E:/UF-issue82 d6b53663f07507ba4e598a51f916e240aa4b933c
export APPDATA=E:/UF-issue82/.evidence/appdata   # 每进程独立目录亦可
G=/d/工具/Godot_v4.7.2-stable_win64_console.exe
"$G" --headless --path E:/UF-issue82/godot --import
for s in commands.txt commands-rest.txt commands-tail.txt commands-documented.txt; do
  while read -r name cmd; do
    [ -z "$name" ] && continue
    timeout 420 $cmd > runs/$name.stdout.log 2> runs/$name.stderr.log
    echo "exit=$?" > runs/$name.exit
  done < "$s"
done
python build_matrix.py
```
