# PR #83 审查意见修复验收记录

## 最新 GitHub Actions 验收（2026-12-10）

| 项目 | 结果 |
| --- | --- |
| PR | `#83`（Draft，未合并、未转 Ready） |
| 本次验证的分支 HEAD | `789b78af70b9e8beaeb0a13c9c4963d42d1be583` |
| GitHub Actions run | [48611477426](https://github.com/Love-DC/Unbroken-Frontier/actions/runs/48611477426) |
| Godot | `4.7.2.stable.official.ed1daf0bf` |
| fauna full | **153/153 PASS** |
| 独立进程存档读取 | **7/7 PASS** |
| 旧存档迁移 | **13/13 PASS** |
| Workflow conclusion | **success** |
| 报告 artifact | [fauna-ecology-reports-48611477426](https://github.com/Love-DC/Unbroken-Frontier/actions/runs/48611477426/artifacts/16436871628) |

该工作流在 PR merge ref 上运行；日志中的测试 merge SHA 为 `906f5381067ccad063889b6f754afefee0e3544a`，对应 PR 分支 HEAD `789b78af70b9e8beaeb0a13c9c4963d42d1be583`。工作流覆盖 fauna full、跨进程 persistence 和 migration 三个套件，不等同于下方历史本地 15 套件矩阵。

Godot 项目导入仍输出 `power_grid.gd` 对 `BuildingTypes.power_supply()`、`power_demand()`、`is_power_conduit()` 的既有脚本解析错误；这些不属于本 PR 的 fauna 改动，目标场景及三组 fauna CI 套件仍全部成功。该独立问题未在本次 PR 中改动。

## 1. 运行点

| 项目 | 值 |
| --- | --- |
| PR | `Love-DC/Unbroken-Frontier#83`（Draft，未合并、未转 Ready） |
| 分支 | `feat/issue-82-mvp06a-herbivore-ecology` |
| 前次验收 HEAD | `90de00cba14aec4a99ce82f842ea403e846433a9` |
| **代码 HEAD（本次全部测试的实际运行点；仅测试驱动文案修正）** | **`c0ed4be31e5b9e55a0315d3b6d77de5f1b8e0888`** |
| **证据 HEAD（本文件所在提交）** | **本目录最后一次证据 commit；精确值 `git log -1 --format=%H -- docs/technical/evidence/issue-82/review83/VERIFICATION.md`（本轮交付消息亦列出）** |
| Godot | `4.7.2.stable.official.ed1daf0bf` |
| 引擎路径 | `D:/工具/Godot_v4.7.2-stable_win64_console.exe` |
| 隔离工作区 | `E:/UF-issue82` |
| 基线对照 | `c0dacf5c4838b441abddaefabef8f8e48f1cf32c`（`E:/UF-base`） |

代码 commit `90de00c` 只改 3 个文件：`fauna_ecology.gd`（+58/−6）、`chunk_streamer.gd`（+18/−2）、`fauna_ecology_driver.gd`（+232/−1）。随后的 `c0ed4be` **只改 `fauna_ecology_driver.gd` 的 `_check` 详情字符串**（成功时输出 `source clear`，失败时输出 `source still holds the id`），断言条件与所有运行时代码均未改动；`git diff 90de00c c0ed4be -- godot/scripts/world/` 为空。本目录的证据 commit 位于其后，不改任何 `.gd`/`.tscn`。

本轮证据修正：① `§2.2` 的迁移测试断言数量由“19 项”更正为实际日志中的 **17 项**；② 上述断言的详情文案修正后重新以 `c0ed4be` 跑完 15 个进程，`fauna_full 129/129`，全部日志/JSON/截图/矩阵已重建。

## 2. 修复内容

### 2.1 出生 ID 的时间上限

`BIRTH_MS_LIMIT = 1_000_000_000`（约 11.6 世界日）被移除。出生时刻本来就是 `世界秒 × 1000`，长期沙盒中生成器早晚会写出解析器自己拒绝的 ID。

- 该字段现在按其真实含义约束：**非负、有符号 64 位毫秒整数**（`INT64_MAX_MS` 只是表示边界文档，不是可调上限）。
- `parse_id()` 在转换前检查字面长度（int64 十进制最多 19 位），并要求 `%d` 的规范写法 `str(birth_ms) == parts[4]`，防止溢出回绕/钳位后产生同一身份的第二种拼写。
- 旧档中所有 `birth_ms ≤ 1e9` 的 ID 拼写完全不变，仍可解析；`f:1:2:3:2000000000:1`（旧上限之外）由拒绝改为接受并有专门断言。

新增断言：`id_time_has_no_artificial_cap`、`id_old_cap_value_still_valid`、`id_far_future_roundtrip`、`id_hash_of_far_future_is_stable`，以及完整流水线的 `far_future_id_is_valid`、`far_future_id_seeded_live`、`far_future_id_survives_record`、`far_future_id_keeps_birth_instant`、`far_future_id_save_ok`、`far_future_id_survives_load`。`2×10^12 ms`（约 63 世界年）的个体已实测通过序列化、解码和真实存档读回。

### 2.2 迁入未初始化的目标区块

目标区块可以是常驻的（active/cached）但从未模拟过：`fauna_next_update == -1`。旧逻辑直接 `fauna_append()`，于是该区块第一次 `advance()` 看到非空记录，永久跳过确定性基础种群 —— “模拟过且只有一只”与“兽群真的死绝”无法区分。

- 抽出共享的 `FaunaEcology.ensure_initialized(data, now, seed)`：`advance()` 与跨块落地走**同一条**首次观察规则（空记录生成 t=0 基础种群 + 游标设为 `0.0` + `ecology_dirty`），随后由 `advance()` 按每 tick 最多两个 slice 回放到当前世界时间，未完成部分保留为 backlog。
- `chunk_streamer._land_fauna_transfer()` 在追加之前先初始化目标，然后**重新检查** `MAX_ANIMALS_PER_CHUNK`；超限则以 `land_failures.destination_full` 计数并由 `_return_fauna_transfer()` 把同一个 Dictionary 放回原格、原区块，ID 与 `_from`/`pos` 一并恢复。
- 若目标已持有个体但无游标（旧 payload 才可能出现），保留它们而不再叠加基础种群，避免破坏上限。
- 落地时将迁入个体的 `updated` 标记为源区块离开 slice 时间之后的 `+0.001s`。目标区块回放到该边界时不会提前推进迁入动物；下一个 slice 才恢复正常模拟。
- `_count_at()` 与 `_occupied()` 排除未来到达者，但仍计入当前 slice 已处理的本地动物；否则同 slice 的 `updated` 时间戳会把本地动物错误排除在数量上限之外，导致记录超过 24 并被严格解码拒绝。`_reap()` 也只延后处理尚未到达的迁入个体。
- `fauna_probe()` 新增 `simulated` / `cursor` 字段，测试可以直接观察“从未模拟”这个前提，而不用从数量反推。

新增断言（17 项，全部经生产 API）：`uninit_neighbour_key_after_source`、`uninit_neighbour_active`、`uninit_target_empty_and_never_simulated`、`uninit_baseline_leaves_room`、`uninit_transfer_landed`、`uninit_baseline_and_immigrant_coexist`、`uninit_cursor_initialized`、`uninit_cap_respected`、`uninit_immigrant_keeps_id`、`uninit_immigrant_inside_owner`、`uninit_source_released_identity`、`uninit_no_duplicate_identity`、`uninit_record_decodes`、`uninit_save_ok`、`uninit_slot_has_fauna_marker`、`uninit_saved_block_decodes`、`uninit_save_load_keeps_population`。实测：目标 `cursor=-1 / animals=0` → 迁入后 `count=9 = 基础 8 + 迁入 1`、游标 `603.633874666667`、上限 24 未破、源区块不再持有该 ID、全局出现次数 1，序列化/解码/写入存档/读档后完全一致。

夹具刻意把目标选为 `chunk_key` 排在源之后的邻居（`1,3 → 2,3`），保证 `update_fauna_all()` 先 tick 源区块，跨块落地时目标确实仍处于 `-1`；目标半区腐化使基础种群为 8 而非满额 24，才能同时验证“基础种群存在”和“迁入成功”以及上限重检。当前 CI 夹具使用成年迁入个体（age=1000、hunger=35、condition=0.8），并通过迁入历史回放测试验证：排空目标 backlog 后，迁入个体在到达前的年龄/饥饿/体况不变，本地基础种群与从 t=0 连续回放一致，下一 slice 才推进迁入个体。

## 3. 历史本地运行结果（代码 HEAD `c0ed4be31e5b9e55a0315d3b6d77de5f1b8e0888`）

以下为较早代码 HEAD 的本地 15 进程矩阵，保留作历史回归参考；当前 PR 接受状态以本文件顶部最新 GitHub Actions run 为准。全部命令、每进程 exit code、stdout/stderr 都在本目录 `commands.txt` 与 `runs/`。矩阵由 `build_matrix.py` 从日志解析生成，不是手抄。

| 套件（运行名） | exit | 结果 | 判定 |
| --- | ---: | --- | --- |
| `fauna_full` | 0 | 129/129 | PASS |
| `fauna_persist`（新进程读档） | 0 | 7/7 | PASS |
| `fauna_migration`（旧档迁移） | 0 | 12/12 | PASS |
| `fauna_world_shot`（正式场景 GUI） | 0 | 12/12 | PASS |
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

`runs/suite_matrix.json totals.unexplained_fail = 0`。本分支引入的新失败为 **0**。

## 4. 失败区分

| 类别 | 套件 | 证据 |
| --- | --- | --- |
| 本分支新失败 | 无 | `suite_matrix.json` 中无任何 FAIL 行 |
| 既有基线失败（非本分支引入） | `ground_items` 48/51、`placement_legality` 17/25 | 与 `issue-82/runs/base_*.stdout.log`（未改动的 `c0dacf5` 对照）逐行 `diff` 一致；失败项分别为 `compat_v1_additive_load` / `v2_migrate_load` / `v3_migrate_load`，以及 8 条英文错误文案断言（实现返回中文，Issue #52 遗留） |
| 参数不符（非缺陷） | 无 | 三套需要文档化参数的套件本轮直接使用文档化命令，均 exit 0 |

没有放宽、跳过或修改任何既有断言；`parse_id()` 的新校验是**收紧**而非放宽，既有 ID 的可读范围扩大仅因为去掉了不合理的上限。

## 5. 正式世界场景 GUI 证据

`fauna_world_shot.tscn` 直接实例化 `res://scenes/game/colony_world.tscn`，断言 `official_scene_instantiated`、`official_scene_binds_fauna_layer`、`official_scene_binds_player_hud`；两名殖民者站在真实兽群旁，3× 缩放：

| 文件 | 内容 |
| --- | --- |
| `runs/fw_world_herd.png` | 正式场景中的兽群（1280×720，可辨认的四足剪影，颜色为棕色系） |
| `runs/fw_world_herd_after_tick.png` | 推进世界 tick 后位置改变 |
| `runs/fw_world_fog_memory.png` | 区块转 EXPLORED，兽群以暗色记忆绘制 |

## 6. 机器可读产物

- `runs/suite_matrix.json` — 15 次运行、`code_head`、`engine`、逐套件 exit / 计数 / 判定
- `runs/fauna_ecology_report.json` — 129 条检查
- `runs/fauna_ecology_persist_report.json` — 7 条
- `runs/fauna_ecology_migration_report.json` — 12 条
- `runs/fauna_world_shot_report.json` — 12 条
- `runs/fauna_expected.json` — 跨进程读档的期望值
- `runs/*.stdout.log` / `*.stderr.log` / `*.exit`

复现：`bash run_review83.sh`；`python build_matrix.py` 从日志重建矩阵。

## Follow-up verification — fauna save cursor bound to saved world time

- Tested PR branch HEAD: `5ee9e0e063414081b0961cff622be51f53a40a19`
- GitHub Actions run: [48615854285 — success](https://github.com/Love-DC/Unbroken-Frontier/actions/runs/48615854285)
- Pull-request merge ref used by runner: `1020bc25dab69c9dc5546cabc744a5282b79a103`
- Godot: `4.7.2.stable.official.ed1daf0bf`
- Fauna full: **154/154 PASS**
- Fresh-process persistence read: **7/7 PASS**
- Legacy migration: **13/13 PASS**
- Artifact: [fauna-ecology-reports-48615854285](https://github.com/Love-DC/Unbroken-Frontier/actions/runs/48615854285/artifacts/16437422738)

This run includes the new malformed-save regression: a fauna cursor at 40 seconds is rejected when the save's `saved_world_time` is 30 seconds. `ChunkData.deserialize_ecology()` now passes the save clock into `FaunaEcology.decode()`, which rejects a non-negative fauna cursor beyond that clock (with a 0.0001-second tolerance).

This is targeted fauna/persistence/migration CI only. It does not resolve the separate migrant-to-ahead-destination or fauna-versus-plant-history findings, and it does not replace the required current-HEAD broad regression and real GUI evidence.
