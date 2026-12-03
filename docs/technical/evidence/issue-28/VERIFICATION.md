# Issue #28 / SDD-02 Phase 1：统一地面物品堆验证报告

**状态：** 已实现 · 本机 Godot 4.7.2 实测 · 等待独立审查，**未合并**
**测试 HEAD：** `20f3fdc53c1776761f38301ff7afca2464a7291f`（代码提交；证据在后一个提交中生成）
**基线 HEAD：** `132402c9c9ad31f685d019795381ae74436961b4`（最新 `main`，开工前重新 fetch 确认）
**引擎：** `4.7.2.stable.official.ed1daf0bf`，`D:/工具/Godot_v4.7.2-stable_win64_console.exe`
**一键命令：** `BIN=... PROJ=... OUT=... ISO=... bash docs/technical/evidence/issue-28/run_issue28.sh`
**总退出码：** `0`（`ISSUE28 SWEEP PASS: all 8 stages exited 0`）

> 判定只看子进程退出码，不看日志字符串。每阶段都保留独立 stdout/stderr 与 `.exit` 文件。

---

## 1. 实现摘要

| 文件 | 作用 |
|---|---|
| `godot/scripts/world/item_types.gd`（新） | 三个稳定 ID：`ore.iron` / `ore.copper` / `plant.material`；上限 255；植物转换率 `1.0` 单位/生物量集中配置；`plant.material` 不声明为食物/燃料/建材 |
| `godot/scripts/world/chunk_data.gd` | `item_stacks` 成为地面库存唯一权威；`add_ground_items()` / `remove_ground_items()` / `get_ground_items()` 集中处理合并、拆分和校验；稳定 ID `s:<chunk_x>:<chunk_y>:<cell>:<type>:<ordinal>`，ordinal 逐区块持久；迁移 ID `m:<world_x>:<world_y>:<type>:0` |
| `godot/scripts/world/plant_ecology.gd` | `prepare_harvest()` 纯计划 → 输出堆可提交 → `commit_harvest()` 扣生物量；不足一个整数单位不产出，余量留在植物上；根系/恢复/腐化规则未改 |
| `godot/scripts/world/chunk_streamer.gd` | 采集把 `ChunkData.add_ground_items` 作为 item_commit 绑定进去；新增只读 `get_ground_items_at()` |
| `godot/scripts/world/world_save.gd` | 根版本 3 → 4（`item_version=1`）；v1/v2/v3 读档迁移；v4 只写 `item_stacks`；双权威/坏记录整档拒绝；ecology-only 遇物品升级为完整记录 |
| 4 个既有测试驱动 | 旧记录形状与 v3 根期望同步到 v4；新增/保留严格拒绝用例，未降低断言强度 |
| `godot/scripts/dev/ground_items_driver.gd` + `ground_items_test.tscn`（新） | 7 个模式：`unit` / `prepare` / `verify` / `migrate_write` / `migrate_read` / `migrate_reload` / `shot` |

**兼容策略**：内存里保留 `ground_ore_ids` / `ground_ore_counts` 作为**只读派生视图**，仅供既有 HUD 与旧断言读取；它们不参与写入、不作为权威、**不写入 v4 存档**。同格混种时视图只显示排序靠前的一种矿，这是已知限制（见 §6）。

**与规格的等价实现差异**：规格建议「新 ID 分配器状态持久化于根存档」。本实现改为**逐区块持久的 `item_next_ordinal`**，ID 由区块坐标＋格索引＋类型＋ordinal 纯函数派生，迁移 ID 使用独立 `m:` 命名空间。效果相同（重启不复用、无加载顺序依赖、ID 唯一稳定），但避免再引入一个与区块生命周期脱节的全局计数器。

---

## 2. 测试阶段与真实退出码（全部对应 HEAD `20f3fdc`）

| 阶段 | 进程 | 断言 | 退出码 |
|---|---|---:|---:|
| `unit` | 1 | 44/44 | 0 |
| `prepare_save` | 2（真实写盘） | 15/15 | 0 |
| `verify_restart` | 3（**新进程**读回） | 5/5 | 0 |
| `migrate_write_v123` | 4（写 v1/v2/v3 文件） | 4/4 | 0 |
| `migrate_read_v123` | 5（**新进程**迁移并重写 v4） | 12/12 | 0 |
| `migrate_reload_v4` | 6（**新进程**再读 v4） | 9/9 | 0 |
| `screenshot` | 7（有窗口实机） | 5/5 | 0 |
| `regression_sweep` | 15 套 × 独立 Godot 进程 | 819/819 | 0 |

新增阶段共 **94 条断言**；`docs/technical/evidence/issue-28/run.log` 保存逐阶段 PASS/FAIL 与总退出码；各 `issue28/<stage>.exit` 为原始子进程退出码。

### 覆盖点

- **物品堆**：三 ID 注册、未知 ID/非法数量拒绝；260 单位拆成 255+5；同格 iron / copper / plant.material 共存；精确移除且剩余 stack ID 不变；查询返回副本；重复 ID、未知类型、越界 cell、非规范拆堆、双权威通道全部拒绝；记录顺序反转后 ID 不变。
- **采矿原子性**：注入 `count=0` 的坏堆后 `mine_one_unit()` 拒绝，矿脉 `remaining` 不变；清除坏堆后矿脉 3→2、地面 iron+1；矿脉与地面堆不再要求同种矿。
- **采集原子性**：注入失败的 item_commit 后生物量保持 5.0、无物品；正常提交后生物量 5.0→1.0、`plant.material` ×4、根系保留；0.5 生物量产出 0 物品且余量留在植物。
- **真实存档往返**：进程 2 用真实控制器采矿（铁/铜）、采集植物、镜头移出再移回（区块卸载/重载后 stack 逐项一致）、`save_slot()` 写盘；进程 3 全新启动读回，版本 4、`migrated_from_version=0`、三类 stack 的 ID/类型/数量/格索引逐项一致。
- **迁移**：v1/v2/v3 三个文件（含负坐标铁堆、铜堆、已采空矿脉）分别由新进程读取；`m:-30:3:ore.iron:0 ×7` 与 `m:-3:2:ore.copper:0 ×3` 逐格一致；采空矿脉不复活；重写后仍是 v4 且不重复迁移；再次新进程读取仍一致。
- **既有回归**：15 套全部退出 0 —— eco full/legacy/broken/shot、sd01 full/verify/broken/dup/shot、mvp01_auto、clock_full、nav_full、mvp02a_persist、mvp02b_ore（150/150）、mvp02c_a（166/166）。覆盖矿物、植物生态、迷雾、存档槽隔离、殖民者工作、镜头与暂停。

### 迁移前后存档对比

`issue28/migration_samples/before_v{1,2,3}.json` 是读档前从隔离 `user://` 直接复制的原始文件；`after_v{1,2,3}.json` 是迁移后重写的文件：

| 版本 | 根版本 | 旧地面通道 | 新 stack |
|---|---|---|---|
| v1 | 1 → 4 | `cell93=copper×3`，`cell98=iron×7` | `m:-3:2:ore.copper:0 ×3`，`m:-30:3:ore.iron:0 ×7` |
| v2 | 2 → 4 | 同上 | 同上 |
| v3 | 3 → 4 | 同上 | 同上 |

v1 夹具使用「带四个附加资源通道的 v1 记录」——原始 v1 格式本身没有地面通道；无通道的 v1 记录仍按既有确定性重建路径处理（由旧回归覆盖）。

---

## 3. 数据安全与环境

- 所有 Godot 子进程均设置隔离 `APPDATA`（`E:/UF-iso/issue28-final/*`），跨进程链共用同一目录、回归使用独立子目录。
- 真实用户数据：`real_userdata_manifest_before.txt` / `after.txt`，91 文件 md5 清单逐行相同（manifest md5 `5891dc14c299c4612c1db66ac8b08e55`）；`saves/default/world.json` 仍为 `c69b5c6ec9db58657652d5895d1f0fb5`，大小 440452 未变。
- 错误/警告：与 main 基线（`menu-branding/regression/*.stderr.log`）逐条比对，`45` 条 / `28` 类完全相同；唯一文本差异是预期的版本列表从三个版本变成四个版本。新增 7 个阶段的 stderr 各只有既有的 `Capture not registered: 'beehave'`。无 `SCRIPT ERROR` / `Parse Error`。
- 截图：`issue28/ground_items.png`（有窗口 1280×720，overlay 列出 iron ×1 / copper ×1 / plant.material ×4）。

---

## 4. 证据目录

```
docs/technical/evidence/issue-28/
├── VERIFICATION.md                 # 本报告
├── run.log                         # 一键脚本 stdout + 总退出码
├── run_issue28.sh                  # 可重跑脚本
├── real_userdata_manifest_before.txt / after.txt
└── issue28/
    ├── <stage>.stdout.log / .stderr.log / .exit   # 8 个阶段各自证据
    ├── regression/                # 15 套逐套 stdout/stderr/exit
    ├── migration_samples/         # v1/v2/v3 迁移前后真实存档
    └── ground_items.png           # 实机截图
```

---

## 5. 未覆盖、已知问题与存档风险

1. **未实现**（Issue 明确排除）：殖民者携带/拾取/放下、仓库与自动物流、生产配方、背包 UI、品质/耐久。
2. **仅显示可见格**：未新增地面物品记忆 UI；已探索但不可见的格子只显示既有探索记忆，不暴露实时物品。
3. **只读兼容视图**：同格两种矿石时 `get_ground_ore_id/count()`（HUD 使用）只报告一种；权威数据始终是 `item_stacks`。后续 HUD 应迁移到 `get_ground_items_at()`。
4. **字体/本地化**与暂停菜单外观沿用上一轮状态，本 Issue 未触碰。
5. **存档兼容**：v1–v3 仍可读且只迁移一次；一旦用新版本保存就**不可回退**到旧版本（根版本 4 与 `item_stacks` 对旧程序未知）。同时携带新旧地面通道、重复 stack ID、未知类型、非法数量/坐标的存档会被整档拒绝而不是跳过坏记录——这是刻意的 fail-closed 行为。
6. **逐区块 ordinal**：迁移 ID 与运行时 ID 分命名空间；把 `item_stacks` 手工粘贴到另一个区块可能破坏 ID 与坐标的一致性，加载器会拒绝格式错误但不会猜测语义。
7. **无 CI**：以上均为本机 Godot 4.7.2 实测；仓库无 GitHub Actions 状态检查。
