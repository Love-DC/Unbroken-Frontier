# MVP-02B 地表裸矿循环

分支：`feat/mvp-02b-surface-ore-loop`（基线 `main` = `963508717b76ac292aeae09d826f9f2a10ce5665`）
本轮验证 HEAD：`ae2d23c9a7063ae25067ab6ef540f553b14dd2ff`
合并授权：仓库所有者已明确授权 ChatGPT 在独立审查通过后直接合并；合并操作会绑定本次核验的 PR HEAD SHA。

## 变更

| 提交 | 内容 |
|---|---|
| `f5d9c72` | 实现 + 测试：四组资源通道、确定性生成、独立覆盖层、迷雾记忆、采矿工作周期、存档 v1→v2 迁移与严格加载 |
| `203487b` | 实现说明、逐份日志分析、16 次运行的 stdout/stderr 与 JSON 报告、10 张截图 |
| `dffc3c9` | PR 描述 |
| `a0bb7a8` | **修复**：`load_world()` 之后把探索 payload 真正应用回 `FogController` |
| `e773767` | **测试**：真实 `--uf-autoload-save` 下验证远离出生点的迷雾记忆恢复 |
| `a4f0a38` | **修复**：覆盖层写入改为采样 `ops_since_start()` 增量，覆盖迷雾重绘/单格刷新/apply/erase |
| `4955e8f` | **测试**：清空探索状态后走 `load_slot()` 验证记录被恢复 |
| `ae2d23c` | **测试**：`ore_overlay_ops_accounted` 断言 set / erase 均有记录 |

## 实现要点

**1. 数据（`chunk_data.gd`）** — 在 32×32 区块上新增四条与 `tiles` 平行的 `PackedByteArray`（`surface_ore_ids` / `surface_ore_remaining` / `ground_ore_ids` / `ground_ore_counts`），长度恒为 1024。地形 ID 与地形 atlas 完全未被触碰。全部不变量收敛到 `SurfaceOre.validate_cell()`（ID 范围、数量范围、ID/数量配对、同格矿种一致）。玩法写入只有 `mine_one_unit()` 一个入口，它在同一次调用中完成“减 1 / 耗尽归零 / 地面堆 +1 / 置 `modified`”。`deserialize()` 对四通道“全有→逐格校验、部分有→拒绝、全无且 `with_resources`→拒绝、全无且 v1 迁移路径→补 1024 个 0”，不存在“跳过后继续”的分支。

**2. 生成（`surface_ore.gd` + `chunk_generator.gd`）** — 铁/铜各用独立噪声种子（`91001` / `92717`），输出只依赖绝对世界坐标与 `surface_resource_generator_version=1`，不用全局 RNG，不依赖加载顺序或线程完成顺序。海洋格永不出矿。初始区域保底由固定锚点列表取首个非海洋格（实测铁 `(2,3)`、铜 `(-3,2)`），纯函数、不共享可变缓存（生成跑在工作线程上）。地形版本仍为 `1`，地形输出逐格比对纯函数一致。

**3. 渲染（`ore_view.gd`）** — 独立 `TileMapLayer`（`OreLayer`），自有 14 张运行时绘制的瓦片（7 种状态 + 7 张暗色），不复用地形 tileset，既有 atlas 编号零位移。`_desired_atlas()` 是唯一的迷雾判断点：未探索不画、可见读实时、已探索只读记忆。写入量由 `ChunkStreamer._record_ore_view_ops()` 每帧采样两次累计器增量统计（见下）。

**4. 迷雾记忆（`exploration_state.gd`）** — `STATE_VERSION=2`，v1 三元组严格 3 字段、v2 严格 7 字段；坐标精确 int32、地形合法、资源四元组过 `validate_cell`、坐标不重复；全部校验通过才整体替换 `_cells`。只有 `VISIBLE` 才刷新资源记忆。

**5. 玩法（`colonist.gd` / `colony_exploration.gd`）** — 右键分流：可见且有储量的矿格走采矿，其余仍走 MVP-01 移动，未探索格不进入采矿分支。入场格取八邻域中直线距离最近者，平局按固定方向顺序。到达后才累计进度，每满一个周期产 1 单位；未完成的周期中断不扣矿、不产出；工作进度不入档。

**6. 存档（`world_save.gd`）** — 根存档 `1 → 2`，新增独立 `surface_resource_generator_version=1`，v2 缺少它即整档失败（绝不退回重建，否则会把已耗尽的矿复活）。v1 迁移只重建缺少资源通道的记录，地形 tiles 与 `modified` 原样保留，下次保存写 v2。探索 payload 先用临时 `ExplorationState` 预检，通过后才替换会话；`modified_chunks` 任一条失败即整档失败。

## 审查后修复的三处问题

| 问题 | 修复 |
|---|---|
| `load_world()` 只**校验**探索 payload，没有把它装回 `FogController`；真实 `--uf-autoload-save` 启动后只剩出生点视野，远端记忆静默丢失 | `_bind_initial_session()` 与 `load_slot()` 在加载成功后显式 `apply_exploration()`，且必须发生在 streamer 开始加载区块之前；应用失败视为加载失败 |
| `ore_set_ops` / `ore_erased_ops` 只统计 streamer 自己发起的调用，`FogController.refresh_tiles()` 的重绘完全漏计 | 改为每帧前后各采样一次 `ore_view.ops_since_start()` 的累计增量，apply / erase / 刷新 / 采矿全部计入，并暴露本帧值与累计值 |
| 上述两点缺少可失败的断言 | 新增 5 条 `prepare` 断言、2 条 `verify` 断言、1 条 `load_slot` 断言、1 条 `ore_overlay_ops_accounted` |

## 实测（本机 Godot 4.7.2 / Windows，证据见 `docs/technical/evidence/mvp02b/`，`RUN_HEAD.txt` 记录运行 HEAD）

| 套件 | 结果 |
|---|---|
| MVP-02B 全量 headless | **148/148 PASS** |
| MVP-02B 全量 图形（含 3 张截图检查） | **151/151 PASS** |
| 跨进程重启：prepare / verify（新进程读盘） | **9/9** / **10/10 PASS** |
| 坏档启动 ×3（非法矿种 / 探索版本 3 / 缺通道） | **17/17 ×3 PASS**，原档 sha256 不变、`active_chunks=0`、拒绝保存 |
| 反向验证（故意注回旧行为） | full **147/148**、verify **8/10**（应失败，证明断言有效） |
| MVP-02A 持久化回归 | **174/174 PASS** |
| MVP-01 headless / 图形 | **31/31** / **38/38 PASS** |
| TileMap 预算 | **28/28 PASS**，`max_frame_ops=1024`、`budget_exceeded=0` |
| chunk_core / save_roundtrip(native,vecs) / ecs_facade(native,vecs) | **12/12** / **14/14 ×2** / **17/17 ×2 PASS** |

关键实测值：

- 初始 2×2 区块 4096 格含矿 32 格、海洋含矿 0；初始半径 16 内铁 6 格、铜 7 格。
- 采矿序列 `3/0 → 2/1 → 1/2 → 0/3`；把隐藏格真实储量改成 9 后记忆仍为 2，且存盘里写的也是 2。
- 存档 `version=2`、`surface_resource_generator_version=1`、`cells=903`、101141 字节。
- **远端记忆**：`prepare` 在世界 `(128,128)`（离出生点 128 格）注入铁 `remaining=2`，存盘文件里该格为 `[128,128,2,1,2,0,0]`；`verify` 新进程启动后该格 `tile_state=1`（EXPLORED）、`get_remembered_ore={ore_id:1, ore_remaining:2}`、覆盖层渲染 `dim_iron_vein`。
- **覆盖层计数**：`ore_set_total=17`、`ore_erased_total=2`、`max_frame_ops=1024`、`budget_exceeded=0`。

## 反向验证（证明断言能抓住回归）

把两处 `apply_exploration` 临时删掉重跑，断言如期变红：

- `verify`：`verify_exploration_memory_restored {tile:(128,128), state:0, memory:{ore_id:0,...}}`、`verify_explored_ore_renders_from_memory none` → 8/10。
- `full`：`load_slot_restores_exploration saved=323 restored=308` → 147/148。

日志见 `counterproof_verify.*` / `counterproof_full.*`，之后代码已还原并重跑全部正式套件。

## 本轮自查发现的真实缺陷：JSON 数字没有整数类型

第一版把版本闸门写成 `typeof(version) != TYPE_INT`。真实读盘路径立刻红了一片（17 项失败，日志 `save version is not an integer`）：Godot 的 `JSON.parse_string()` 只还原出一种数字类型，`2` 读回来是 `2.0`，于是**所有正常存档都被判为损坏**。

修复不是放宽成 `int()` 截断，而是精确整数语义：接受 int，或有限、数学上为整、在范围内的 float；`2.5`、`"2"`、`NAN` 仍然拒绝。对应测试改成三条：整值 float 必须受理并归一为 int、`1.5` 必须拒绝、字符串必须拒绝。02A 没暴露这条，是因为 02A 的探索测试直接喂内存字典，没经过 JSON 往返。

## 复现命令

```bash
G="D:/工具/Godot_v4.7.2-stable_win64_console.exe"
P="E:/Unbroken-Frontier/maaack's-game-template"
E="E:/Unbroken-Frontier/docs/technical/evidence/mvp02b"

# 全量（headless）
"$G" --headless --path "$P" res://scenes/dev/ore_loop_test.tscn -- \
  --uf-ore-mode=full --uf-save-slot=mvp02b_ore --uf-mvp-speed=2400 \
  > $E/ore_full.stdout.log 2> $E/ore_full.stderr.log

# 全量（图形 + HUD + 截图）
"$G" --path "$P" res://scenes/dev/ore_loop_test.tscn -- \
  --uf-ore-mode=full --uf-save-slot=mvp02b_ore --uf-mvp-speed=2400 \
  --uf-mvp-hud --uf-ore-shot-prefix="E:/Unbroken-Frontier/docs/technical/evidence/mvp02b/shot_" \
  > $E/ore_full_graphical.stdout.log 2> $E/ore_full_graphical.stderr.log

# 跨进程重启
"$G" --headless --path "$P" res://scenes/dev/ore_loop_test.tscn -- \
  --uf-ore-mode=prepare --uf-save-slot=mvp02b_restart --uf-mvp-speed=2400
"$G" --headless --path "$P" res://scenes/dev/ore_loop_test.tscn -- \
  --uf-ore-mode=verify --uf-autoload-save --uf-save-slot=mvp02b_restart --uf-mvp-speed=2400

# 坏档启动（kind = ore | exploration | missing-channel）
"$G" --headless --path "$P" res://scenes/dev/ore_loop_test.tscn -- \
  --uf-ore-mode=broken-start --uf-autoload-save --uf-save-slot=mvp02b_broken \
  --uf-broken-kind=ore --uf-mvp-speed=2400

# 回归
"$G" --headless --path "$P" res://scenes/dev/persistence_test.tscn -- --uf-persist-mode=full --uf-mvp-speed=2400
"$G" --headless --path "$P" res://scenes/dev/colony_exploration_test.tscn -- --uf-mvp-auto --uf-mvp-speed=2400
"$G" --path "$P" res://scenes/dev/colony_exploration_test.tscn -- \
  --uf-mvp-auto --uf-mvp-speed=2400 --uf-mvp-hud --uf-mvp-shot-prefix="E:/Unbroken-Frontier/docs/technical/evidence/mvp02b/mvp01_graphical_"
"$G" --headless --path "$P" res://scenes/dev/tile_budget_test.tscn -- --uf-mvp-speed=2400
"$G" --headless --path "$P" --script res://scripts/world/test_chunk_core.gd
"$G" --headless --path "$P" --script res://scripts/world/test_save_roundtrip.gd -- --backend=native
"$G" --headless --path "$P" --script res://scripts/ecs/test_ecs_facade.gd -- --backend=native
```

日志卫生：18 次运行的 36 份日志中 `WARNING` / `SCRIPT ERROR` / `Parse Error` / `budget exceeded` 全为 0；16 次正式运行的 `[FAIL]` 为 0，仅两份反向验证日志各有 1 条 / 2 条预期失败。`ERROR` 只出现在四类受控位置（Beehave 退出基线、故意注入的保存失败、故意构造的坏档拒绝、vecs 后端既有的颜色解析报错），逐条对应表见 `docs/technical/evidence/mvp02b/log_analysis.md`。

## 未解决的问题

1. `OreLayer` 的写入已可观测（`ore_set_total` / `ore_erased_total` / 本帧值），但仍未纳入 1024 ops/帧阈值；当前密度下 FPS 39–56，未量化极端密度。
2. 无碰撞/寻路，入场格在未来地形规则下可能不可达；规格明确不宣称障碍规避。
3. 探索 payload 体积线性增长：约 900 格 ≈ 88KB，占存档 101KB 的主要部分；本阶段不压缩。
4. 同格不支持混矿（矿脉矿种必须与地面堆一致）。

## 未运行的项目

长时间 soak、并发重复生成竞态压测、极端矿密度绘制耗时、非 Windows 平台、最终美术资源替换。

## 结论

规格第 5 节列出的确定性、迷雾、玩法边界、持久化与版本迁移检查均有对应的实跑断言，且 MVP-01/02A 回归全绿。独立审查通过后，按仓库所有者已授予的权限直接合并。
