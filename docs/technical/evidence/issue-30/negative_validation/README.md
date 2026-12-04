# 反向验证：把修复撤销后重跑 scene

目的只有一个：证明 §5.2 的用例不是"恒真"。只跑通过版本无法区分"测试有效"与"测试没测到东西"，
所以把六项修复逐条撤销、在同一隔离 `APPDATA` 下重跑同一命令，看断言是否真的变红。

## 撤销的六处（仅临时改动，未提交）

| 文件 | 撤销内容 |
|---|---|
| `godot/scripts/dev/colony_exploration.gd` | `_fail_work_target()` 里的 `_release_manual(colonist_id)` |
| 同上 | `_switch_slot_and_save()` 里的 `target_colony.validate_cargo_holders()` 校验 |
| 同上 | `_switch_slot_and_save()` 末尾的 `_sync_cargo_visuals()` |
| 同上 | `start_new_world()` 末尾的 `_sync_cargo_visuals()` |
| 同上 | `load_slot()` 里 `candidate_colony.validate_cargo_holders()` 校验 |
| 同上 | `pickup_from_tile()` / `drop_cargo_for()` 的 `restore_ground_items_at()` 改回 `add_ground_items_at()` / `remove_ground_items_at()` |

## 命令

```
APPDATA=<一次性目录> godot --headless --path . \
  res://scenes/dev/cargo_test.tscn -- --uf-cargo-mode=scene \
  --uf-save-slot=issue30_cargo --uf-head=t
```

## 结果

```
[CARGO_RESULT] mode=scene ok=false passed=146 failed=16 exit=2
```

变红的 16 条（原始 stdout 见 `scene_reverted.stdout.log`）：

```
manual_claim_released_without_dispatch  roll_pickup_ground_exact
roll_pickup_ordinal_restored            roll_drop_ordinal_restored
new_world_clears_badge                  slot_switch_back_badge_iron
slot_empty_badge_cleared                switch_to_ghost_slot_refused
switch_ghost_error_names_cargo          switch_ghost_keeps_slot
switch_ghost_keeps_cargo                ghost_holder_load_refused
ghost_holder_error_names_cargo          ghost_load_keeps_cargo
ghost_load_keeps_badge                  ghost_load_recovered_cargo
```

恢复修复后同一命令回到 `passed=162 failed=0 exit=0`（见同级目录的 `scene.stdout.log`）。

## 有意留在绿色里的两条

`roll_pickup_stack_count_exact` 与 `roll_drop_ground_exact` 在撤销版本下仍然为真——这是预期结果，
也正是它们不能单独承担结论的原因：

- 拾取侧：把 11 加回 249 后仍然是两堆，只有 ID 变了。堆"数量"对得上，`roll_pickup_ground_exact`
  的签名比较才抓得住差别。
- 放下侧：从合并后的 `255+5` 减去 10 会回到单堆 250，形状恰好一致，只有分配器被推进了一格，
  `roll_drop_ordinal_restored` 才抓得住差别。

换句话说，数量、堆数、ID 签名、分配器计数四条断言各自覆盖一种"看起来恢复了其实没恢复"的形态，
缺一条就会漏掉一种。
