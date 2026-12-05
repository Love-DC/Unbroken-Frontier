# MVP-03 最终整合修复：PR #37 精确物品回滚对齐

- 分支：`feat/mvp-03-build`（工作区 `E:/UF-mvp03`）
- 代码 HEAD：`629d7692409484d907489208155d1af3a444b7d1`
- 前一测试 HEAD：`007337fcaa2f329bab04908f0bf3e2de060a3659`
- 参考提交：`36f1f4f989b51345304bb624da21c5ead7f5f0fc`（`feat/issue-30-colonist-cargo`）
- Godot：`v4.7.2.stable.official.ed1daf0bf`，Windows
- **状态：已推送 `feat/mvp-03-build`，未合并、未建 PR。**

本轮只做局部事务恢复修复：把 PR #37 后续的**精确快照恢复**移植进 MVP-03，
使拾取/放下在台账写入失败时恢复原始物品堆身份，而不是"加回/移除数量"。
未升级 WorldSave 根版本，未改 ColonyState v3 的 cargo 或建筑施工字段，
未触碰树木、木材、Architect、建造、施工或研究流程。

---

## 1. 代码改动（4 个文件）

| 文件 | 改动 |
| --- | --- |
| `godot/scripts/world/chunk_data.gd` | 新增 `capture_item_group()`、`_capture_id_error()`、`restore_item_group()`，写入前严格校验字段集、数量上限、ID 命名空间/坐标/物品类型、组内与整块 ID 唯一性、255 拆分规范、allocator 边界 |
| `godot/scripts/world/chunk_streamer.gd` | 新增 `capture_ground_items_at()`、`restore_ground_items_at()`；只在 chunk active 时读写并刷新地面视图 |
| `godot/scripts/dev/colony_exploration.gd` | `pickup_from_tile()` 移除前快照、台账失败时快照恢复；`drop_cargo_for()` 写入前快照、台账清除失败时快照恢复；新增仅测试使用的台账故障注入钩子（默认空串，不持久化） |
| `godot/scripts/dev/cargo_driver.gd` | 新增 53 条场景/数据层检查：整块库存指纹、堆 ID+数量签名、allocator 对比、故障注入、负向快照逐项校验 |

`git diff --check` 无空白错误。

---

## 2. cargo 专项（隔离 APPDATA：`E:/UF-mvp03/.ufapp/restore-fix-final`）

| 阶段 | 命令要点 | 结果 | 日志 |
| --- | --- | --- | --- |
| unit | `--uf-cargo-mode=unit` | **49/0，exit 0** | `cargo_unit.stdout.log` |
| scene | `--uf-cargo-mode=scene --uf-save-slot=issue30_cargo` | **117/0，exit 0** | `cargo_scene.stdout.log` |
| persist_write | `--uf-cargo-mode=persist_write --uf-save-slot=issue30_cargo` | **7/0，exit 0** | `cargo_persist_write.stdout.log` |
| persist_read（新进程） | `--uf-cargo-mode=persist_read --uf-autoload-save --uf-save-slot=issue30_cargo` | **6/0，exit 0** | `cargo_persist_read.stdout.log` |

所有报告 JSON 的 `head` 都是 `629d7692409484d907489208155d1af3a444b7d1`。
scene 从原来 64 项增加到 117 项；新增项全部与本轮快照恢复有关。

### 2.1 失败事务：地面已改、cargo 写入/清除失败

用 `debug_inject_transfer_fault("cargo_add"/"cargo_remove")` 强制台账半程拒绝，
此时地面写入已经真实发生：

- `roll_pickup_seed_is_two_stacks`：源为 `255 + 5` 两堆；取 11 会把两堆压成一堆，
  数量回滚无法恢复被 retiring 的堆 ID。
- `roll_pickup_ground_exact` / `roll_pickup_stack_count_exact`：逐堆 ID=数量签名与堆数完全相等。
- `roll_pickup_ordinal_restored`：`item_next_ordinal` 不变。
- `roll_pickup_chunk_exact`：**整个 chunk 的 `item_stacks` + allocator** 指纹不变（含无关堆）。
- `roll_pickup_no_cargo`：台账未留下幽灵 cargo。
- `roll_drop_dest_seed` / `roll_drop_ground_exact` / `roll_drop_ordinal_restored` /
  `roll_drop_chunk_exact` / `roll_drop_cargo_kept`：目的堆 `250 → 255 + 5` 的合并被精确撤销，
  cargo 仍在；注入清除后 `roll_drop_works_after_clear` / `roll_drop_conservation` 证明流程可继续。

### 2.2 快照严格校验与负向原子性

每个负向用例都经过 `_restore_probe()`：比较调用前后 `_inventory_of(chunk)`，
即**完整 `item_stacks`（ID、类型、数量、cell）+ `item_next_ordinal`**。
`probe["same"] == true` 证明被拒绝的快照没有修改整个数据对象。

| 要求 | 断言 |
| --- | --- |
| 单堆 / 多堆恢复 | `restore_fixture_is_single_stack`、`restore_fixture_is_full_plus_remainder`、`restore_accepts_its_own_capture`、`restore_accepts_single_stack_capture` |
| 超过单堆上限 / 非法数量 | `restore_rejects_over_cap_count`、`restore_rejects_zero_count` |
| 非法 stack ID | `restore_rejects_unknown_namespace`、`restore_rejects_malformed_stack_id` |
| 伪造坐标 / 物品类型 | `restore_rejects_id_naming_another_cell`、`...another_chunk`、`...another_type`、`restore_rejects_forged_cell_record`、`restore_rejects_forged_type_record` |
| 与其他堆 ID 冲突 | `restore_rejects_id_owned_by_another_group`、`restore_rejects_duplicate_id_in_capture` |
| allocator 回退 / 非法值 | `restore_rejects_ordinal_behind_own_ids`、`...allocator_rewind`、`...negative_ordinal`、`...oversized_ordinal`、`...fractional_ordinal`、`...string_ordinal` |
| 额外字段 / 缺失字段 | `restore_rejects_extra_fields`、`restore_rejects_missing_field`、`...missing_stack_list`、`...missing_ordinal` |
| 非规范拆分 | `restore_rejects_non_canonical_split` |
| 无关堆保持不变 | `restore_keeps_other_group`、`restore_keeps_ordinal` |

---

## 3. MVP-03 最终验收（隔离 APPDATA：`E:/UF-mvp03/.ufapp/restore-fix-accept`）

| 阶段 | 命令要点 | 结果 | 日志 |
| --- | --- | --- | --- |
| 图形窗口全链路 | `--uf-accept-mode=full --uf-save-slot=mvp03_acceptance --uf-accept-shot-prefix=...` | **42/42，exit 0** | `accept_graphical.stdout.log` |
| 新进程读档 | `--uf-accept-mode=verify --uf-autoload-save --uf-save-slot=mvp03_acceptance` | **9/9，exit 0** | `accept_verify.stdout.log` |

图形窗口产出 11 张截图于 `screenshots/acceptance/`，
含 `03_wood_on_the_ground.png`（地面木材提示）、`04/05/06/06b/07`（蓝图、送达、完工墙/门、研究台）
与 `08_research_under_way.png`、`09_saved.png`。

### 相关地面物品 / 存档定向回归（隔离 APPDATA：`E:/UF-mvp03/.ufapp/restore-fix-regress`）

| 阶段 | 命令要点 | 结果 | 日志 |
| --- | --- | --- | --- |
| MVP-03-B 搬运 | `--uf-haul-mode=full --uf-save-slot=mvp03_haul` | **31/31，exit 0** | `regress_haul.stdout.log` |
| MVP-03-C 施工 | `--uf-build-mode=full --uf-save-slot=mvp03c_build` | **66/66，exit 0** | `regress_build.stdout.log` |
| 02C 建筑/研究（headless） | `--uf-02c-mode=full --uf-save-slot=mvp02c_a` | **201/201，exit 0** | `regress_02c.stdout.log` |

02C 的历史图形窗口记录是 210/210；此处 headless 少了 9 条 `shot_*`，不是回归。
本轮按要求未重跑全部 819 条历史回归。

stderr 只有已知噪音：`Capture not registered: 'beehave'`，以及 02C 故意加载坏存档的
负向测试堆栈（`work_settings is invalid`）；没有脚本解析错误或断言失败。

---

## 4. 复现命令

```bash
G="D:/工具/Godot_v4.7.2-stable_win64_console.exe"
H=629d7692409484d907489208155d1af3a444b7d1
D=E:/UF-mvp03/docs/technical/evidence/mvp-03-restore-fix

# cargo 四段（前两段可 headless，persist_read 必须是新进程）
APPDATA=E:/UF-mvp03/.ufapp/restore-fix-final "$G" --headless --path E:/UF-mvp03/godot \
  res://scenes/dev/cargo_test.tscn -- --uf-cargo-mode=unit --uf-head=$H
APPDATA=E:/UF-mvp03/.ufapp/restore-fix-final "$G" --headless --path E:/UF-mvp03/godot \
  res://scenes/dev/cargo_test.tscn -- --uf-cargo-mode=scene \
  --uf-save-slot=issue30_cargo --uf-head=$H
APPDATA=E:/UF-mvp03/.ufapp/restore-fix-final "$G" --headless --path E:/UF-mvp03/godot \
  res://scenes/dev/cargo_test.tscn -- --uf-cargo-mode=persist_write \
  --uf-save-slot=issue30_cargo --uf-head=$H
APPDATA=E:/UF-mvp03/.ufapp/restore-fix-final "$G" --headless --path E:/UF-mvp03/godot \
  res://scenes/dev/cargo_test.tscn -- --uf-cargo-mode=persist_read \
  --uf-autoload-save --uf-save-slot=issue30_cargo --uf-head=$H

# 最终验收：full 与 verify 必须串行、共用同一 APPDATA
APPDATA=E:/UF-mvp03/.ufapp/restore-fix-accept "$G" --path E:/UF-mvp03/godot \
  res://scenes/dev/acceptance_test.tscn -- --uf-accept-mode=full \
  --uf-save-slot=mvp03_acceptance \
  --uf-accept-shot-prefix=$D/screenshots/acceptance/
APPDATA=E:/UF-mvp03/.ufapp/restore-fix-accept "$G" --headless --path E:/UF-mvp03/godot \
  res://scenes/dev/acceptance_test.tscn -- --uf-accept-mode=verify \
  --uf-autoload-save --uf-save-slot=mvp03_acceptance
```

所有 APPDATA 均在 `E:/UF-mvp03/.ufapp/` 下，未触碰真实玩家存档。
