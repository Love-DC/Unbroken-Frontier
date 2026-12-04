# MVP-03-A 验证记录：Architect 菜单、蓝图与放置预览

- 代码 HEAD：`fc0cc3ac169c279fd18db4bcf3010d6d3d9fa67d`
- 分支：`feat/mvp-03-build`（工作区 `E:/UF-mvp03`，独立于主工作区）
- 基线：`2b30927`（PR #38 证据提交；`feat/issue-34a-tree-wood`）
- 本阶段范围：仅 A（菜单 + 选择 + 预览 + 非法反馈 + 蓝图稳定 ID 与存档）。
  B（建材送达）与 C（施工与功能建筑）未开始，文件中已预留 `deliver_material()` /
  `advance_construction()` 两个入口，但本阶段的玩家路径不会调用它们。

## 1. 本阶段成立的规则

| 规则 | 落点 | 证据断言 |
| --- | --- | --- |
| 菜单由数据驱动，新增类型不需要改 UI | `BuildingTypes._DEFINITIONS` 的 `category` + `ArchitectMenu.types_in_category()` | `arch_menu_categories` / `arch_menu_structure_rows` / `arch_menu_switches_category` |
| 菜单显示的费用就是蓝图真实账单 | `ArchitectMenu.cost_text()` 读 `build_materials()` | `arch_menu_row_shows_bill`（`wood_wall` = `2 wood.log  4s`） |
| 蓝图 ≠ 完工建筑 | `ColonyState.STATE_BLUEPRINT` 与 `STATE_COMPLETE` | `arch_blueprint_is_blueprint` / `arch_blueprint_differs_from_finished` |
| 蓝图占格但不挡路 | `place_blueprint()` 写占位；`blocks_movement_at()` 只认 `complete` | `arch_blueprint_blocks_nothing` / `arch_finished_wall_blocks` |
| 蓝图不可用（不能研究） | `colony.building_working_at()` 跳过非完工；`command_selected_research()` 显式拒绝 | `arch_bench_blueprint_not_usable` |
| 放置前有预览，非法给出原因 | `ArchitectMode.preview()` → `BlueprintPreview` | `arch_preview_legal` / `arch_preview_reports_the_refusal` |
| 非法点击不改变任何状态 | `commit()` 只在 `preview().valid` 为真时调用一次 `place_blueprint()` | `arch_overlap_refused` / `arch_overlap_places_nothing` |
| 蓝图 ID 稳定并入库 | `place_blueprint()` 用同一个 `next_building_id` | `arch_blueprint_placed`（`building:1`）/ `arch_bench_blueprint_placed`（`building:2`） |
| 存档往返后蓝图仍是蓝图 | `serialize()` 写 `state`/`delivered`/`progress`；`deserialize()` 校验 | `arch_saved_records_carry_lifecycle` / `arch_blueprint_survives_reload` / `arch_reload_does_not_finish_a_wall` |

## 2. ColonyState schema 与迁移

> **订正（合并 Issue #30 cargo 账本后，见提交 `d50b39a`）**：03A 当时把
> `schema_version` 由 1 升到 **2**，而 Issue #30 也各自升到 2，两条线语义撞车。
> 合并后版本线统一为 **1 → 2（cargo 账本）→ 3（本阶段的生命周期字段）**，
> `SCHEMA_VERSION = 3`、`CARGO_SCHEMA_VERSION = 2`、`LEGACY_SCHEMA_VERSION = 1`。
> 本节以下按合并后的现行版本描述；原始记录中的"2"应读作"3"。

**v1 / v2 → v3 规则是显式且完整的**：低版本记录只可能是「已完工建筑」，因此迁移结果为
`state = complete`、账单全部交付、`progress = build_seconds(type)`。两条硬约束：

- **v1 不得携带 `cargo` 键**：那一代产物不可能有账本，迁移是「空账本」，而不是
  「文件说有什么就信什么」；
- 低版本记录**已经带有** `state`/`delivered`/`progress` 字段时直接拒绝，不做「半个新版本」
  的猜测。

**v3 解码拒绝以下本文件任何 API 都产生不出来的状态**：

- `state` 不在 `{blueprint, complete}` 内；
- 交付数量超出账单、或账单项缺少显式数量（缺键无法与「0」区分）；
- `complete` 但账单未交齐、或进度未到底；
- `blueprint` 但材料已交齐且进度已到位（本可完工却仍是蓝图）；
- `progress` 非有限、为负、或超过该类型的 `build_seconds`。

`place_building()` 保持「直接建完工建筑」的旧语义，因此 02C 全套旧断言无需改写；
玩家路径改走 `place_blueprint()`。

## 3. 测试结果（全部为本 HEAD 实测）

| 套件 | 命令要点 | 结果 | 日志 |
| --- | --- | --- | --- |
| 02C 全量（窗口 + HUD + 截图） | `--uf-02c-mode=full --uf-mvp-hud --uf-02c-shot-prefix=...` | **210/210，exit 0** | `full_210.stdout.log` |
| 02C 重启准备 | `--uf-02c-mode=prepare --uf-save-slot=mvp02c_a_restart` | **9/9，exit 0** | `prepare.stdout.log` |
| 02C 重启校验（跨进程读档） | `--uf-02c-mode=verify --uf-autoload-save --uf-save-slot=mvp02c_a_restart` | **19/19，exit 0** | `verify.stdout.log` |
| 美术集成（场景） | `art_scene_test.tscn -- --uf-art-mode=scene` | **52/0，exit 0** | `art_scene.stdout.log` |

02C 全量从基线 166 条增长到 210 条：

- `+31` 条 MVP-03-A 断言（`arch_*`）；
- `+4` 条 registry / schema 断言（新增类型与「当前版本合法」）；
- `+8` 条截图断言（`shot_*`，仅窗口模式带 `--uf-02c-shot-prefix` 时产生）；
- 基线 166 条中，`registry_placeable_list` 与 `colony_bad_schema_rejected` 因
  「新增类型」「本次升版后 2 变成合法旧版本」两条语义变化而改写，其余原样通过。
  合并 cargo 后该断言已改为相对常量 `SCHEMA_VERSION + 1`，不再随版本号再次变红。

## 4. 过程中发现并修复的问题

1. **新建工作区缺全局类缓存**：`E:/UF-mvp03` 首次运行全部 `_controller.call(...)`
   返回 `Nonexistent function`，根因是 `.godot/global_script_class_cache.cfg` 未生成，
   `class_name WorkSettings` 等标识符解析失败，控制器脚本退化为纯 `Node2D`。
   先跑一次 `--headless --import` 生成缓存后恢复正常。这不是代码缺陷，但会让
   任何新工作树的首轮测试全红，已记录在复现命令里。
2. **HUD 文案重复**：`Placing: Placing wood_wall at (6,6)`，改为由 `status_text()`
   自带前缀，HUD 不再拼接。

## 5. 截图（`screenshots/`）

| 文件 | 内容 |
| --- | --- |
| `mvp03a_06_architect_menu.png` | 菜单打开：`[structure] function` 两个分类，Wood Door `3 wood.log 5s`、Wood Wall `2 wood.log 4s` |
| `mvp03a_07_architect_preview.png` | 合法预览：`Placing wood_wall at (6,6)  [LMB: place  RMB/Esc: back]`，地面绿色格框 |
| `mvp03a_08_architect_blueprint.png` | 蓝图已放置（`Buildings: 1`）＋ 同格再放被拒：`blocked: footprint overlaps building 'building:1' at (6,6)`，红色格框 |

## 6. 复现命令

```bash
cd E:/UF-mvp03/godot

# 新工作树首次必须先导入，否则 class_name 解析失败会让所有 call 报错
APPDATA="E:/UF-mvp03/.ufapp/app" Godot --headless --path . --import

# 02C 全量（无截图）
APPDATA="E:/UF-mvp03/.ufapp/app" Godot --headless --path . \
  res://scenes/dev/building_research_test.tscn -- \
  --uf-02c-mode=full --uf-save-slot=mvp02c_a --uf-mvp-speed=2400

# 02C 跨进程存档
APPDATA="E:/UF-mvp03/.ufapp/app" Godot --headless --path . \
  res://scenes/dev/building_research_test.tscn -- \
  --uf-02c-mode=prepare --uf-save-slot=mvp02c_a_restart
APPDATA="E:/UF-mvp03/.ufapp/app" Godot --headless --path . \
  res://scenes/dev/building_research_test.tscn -- \
  --uf-02c-mode=verify --uf-autoload-save --uf-save-slot=mvp02c_a_restart

# 美术（需要图形窗口才能出 shot）
APPDATA="E:/UF-mvp03/.ufapp/app" Godot --headless --path . \
  res://scenes/dev/art_scene_test.tscn -- --uf-art-mode=scene
```

## 7. 未覆盖（留给 B / C）

> B 阶段已交付，下列第 1 条与「送料」相关部分见 `../mvp-03b/VERIFICATION.md`；
> 其余仍待 C。本节保留 03A 当时的原始记录，未按后续进展改写。

- 蓝图不会自行领取搬运任务，建材不会从地面进入 `delivered`（B）。
- 施工进度没有任何殖民者推进；`advance_construction()` 有单元级规则但无施工作业（C）。
- 木墙完工后阻挡通行的实际寻路效果未接线（C 接入 `walkability`）。
- 木门「保持通行」只体现在 `blocks_movement=false`，未做开门动画。
- 正式 HUD、工作状态与失败原因、首次进入引导属阶段三（Issue #32）。
