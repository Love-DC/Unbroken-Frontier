# Issue #28 / SDD-02 Phase 1：统一地面物品堆验证报告（审查修复 rev 2）

**状态：** 已按 PR #29 独立审查修复 · 本机 Godot 4.7.2 实测 · 等待第二轮独立审查，**未合并**
**代码测试 HEAD：** `400ef6d71d98ff1f2b564da9af2df11eb1138fe2`
**审查时 PR HEAD：** `48ebb82a7f89a065d8d92dfb85de4e38b9ca0e9e`
**基线 HEAD：** `132402c9c9ad31f685d019795381ae74436961b4`（最新 `main`，开工前重新 fetch 确认）
**引擎：** `4.7.2.stable.official.ed1daf0bf`，`D:/工具/Godot_v4.7.2-stable_win64_console.exe`
**一键命令：** `BIN=... PROJ=... OUT=... ISO=... bash docs/technical/evidence/issue-28/run_issue28.sh`
**总退出码：** `0`（`ISSUE28 SWEEP PASS: all 8 stages exited 0`）

> 判定只看子进程退出码，不看日志字符串。每阶段独立保留 stdout/stderr 与 `.exit` 文件。
> 本报告对应代码 HEAD `400ef6d`；其后只追加证据与 PR 文档。

---

## 1. 独立审查问题与修复

### 1.1 阻塞问题：部分移除生成不可读存档

**修复前：** `remove_ground_items()` 就地扣减 stack 数量。同格同类型 `255 + 5` 移除 1 后变成 `254 + 5`；而 `_decode_item_records()` 要求除最后一堆外每堆必须为 255。结果是 API 自己生成的合法运行时状态保存后再读会被拒绝，可能造成玩家存档不可加载。

**修复后：**

- 新增 `ChunkData._canonicalize_item_stacks()`，并在 `add_ground_items()` 与 `remove_ground_items()` 写完后调用。
- 按 `(cell_index, item_type_id)` 分组，把 count 重新压成规范布局：除末堆外均为 255，零数量堆删除；总量严格守恒。
- **保留仍有物品的 stack ID**。只有该操作确实清空的 ID 才会退役，避免“主堆清了却把仍有物品的溢出堆 ID 换掉”。
- 运行时 `s:` ID 的 ordinal 改为数值排序，避免 `s:...:10` 在字符串排序中排到 `s:...:2` 前面。
- 不新增第二套权威、不分配新 ID、不放宽 `_decode_item_records()` 的严格校验。

`255 + 5` 移除 1 后稳定得到 `255 + 4`；再添加 2 得到 `255 + 6`；主堆移除 255 后由原溢出堆 ID 保留 5 个单位；连续部分移除与完全移除也都保持可序列化。

### 1.2 证据准确性问题：v1 fixture 含有 v1 原生格式没有的通道

**修复前：** 旧 v1 fixture 给 v1 root 手工加入四条资源通道。报告虽已披露，但容易被理解为“真实历史 v1 带地面矿堆”。

**修复后：**

- 新增 `ChunkData.serialize_v1_compat()`：只写 `key` / `coord` / `tiles_b64` / `modified`，没有四条资源通道、没有生态 payload、没有 `item_stacks`。
- 真实 v1 fixture 使用 `issue28_v1_true` 槽，跨进程验证确定性资源重建、地形编辑保留、生态基线与历史追赶、物品数据为空、重写 v4 后不会再迁移。
- 原“带附加资源通道的 v1”保留为**人工兼容性夹具**，测试名统一改为 `compat_v1_additive_*`，不再称作真实 v1。
- v2/v3 原始地面矿堆迁移测试保留。

---

## 2. 本轮修改文件与提交

| 文件 | 修改 |
|---|---|
| `godot/scripts/world/chunk_data.gd` | 新增 `_runtime_ordinal()` / `_canonicalize_item_stacks()`；增删接口调用规范化；新增 `serialize_v1_compat()`；更新排序与 fixture 注释 |
| `godot/scripts/dev/ground_items_driver.gd` | 新增 16 条堆布局回归；新增真实 v1 fixture 写入/跨进程读取/重写 v4 校验；人工 v1 检查改名；生态 catch-up 基线对齐 |
| `docs/technical/evidence/issue-28/run_issue28.sh` | 复制 `before_v1_true.json` / `after_v1_true.json` 到迁移样本目录 |

提交列表（原 PR 分支）：

1. `20f3fdc53c1776761f38301ff7afca2464a7291f` — 初始统一地面物品堆实现
2. `48ebb82a7f89a065d8d92dfb85de4e38b9ca0e9e` — 初始验证证据
3. `523d7fa7ce53a80ffcf5b7a775f836c3ef712aa6` — 修复部分移除堆布局；新增真实 v1 fixture
4. `400ef6d71d98ff1f2b564da9af2df11eb1138fe2` — 对齐真实 v1 生态 catch-up 基线（代码测试 HEAD）
5. 证据提交在验证完成后追加，最终分支 HEAD 以 PR #29 页面为准

---

## 3. 测试阶段与真实退出码（全部对应 HEAD `400ef6d`）

| 阶段 | 进程 | 断言 | 退出码 |
|---|---|---:|---:|
| `unit` | 1 | 60/60 | 0 |
| `prepare_save` | 2（真实写盘） | 15/15 | 0 |
| `verify_restart` | 3（**新进程**读回） | 5/5 | 0 |
| `migrate_write_v123` | 4（写人工 v1/v2/v3 + 真实 v1） | 5/5 | 0 |
| `migrate_read_v123` | 5（**新进程**迁移并重写 v4） | 20/20 | 0 |
| `migrate_reload_v4` | 6（**新进程**再读 v4） | 16/16 | 0 |
| `screenshot` | 7（有窗口实机） | 5/5 | 0 |
| `regression_sweep` | 15 套 × 独立 Godot 进程 | 819/819 | 0 |

新增阶段共 **126 条断言**（上一轮 94，新增 32）；15 套既有回归 **819 条断言**全部退出 0。总脚本 `SWEEP_EXIT=0`。

### 3.1 新增堆布局覆盖（16 条）

1. 添加 260 得到 `255 + 5`，布局规范。
2. stack ID 唯一且格式含 chunk/cell/type/ordinal。
3. 移除 1 后总量 259，布局 `255 + 4`。
4. 部分移除后两个原 stack ID 都保留。
5. 部分移除状态序列化 → 新实例反序列化成功且逐项一致。
6. 再添加 2 合并为 `255 + 6`，未分配新 ID。
7. 主堆移除 255 后，仍有物品的溢出堆 ID 保留。
8. 溢出堆再移除 1 后布局仍规范、ID 不变。
9. 完全移除后无 stack、无残留数量。
10. 连续 10 次部分移除后总量 250、规范单堆、序列化往返成功。
11. 连续部分移除后再完全移除，无残留。
12. 多类型共存（iron/copper/plant.material）分别规范。
13. 全局 stack ID 无重复。
14. 多类型状态序列化往返成功。

其余断言覆盖初始注册、严格拒绝、采矿/采集原子性、负坐标、稀疏记录升级、真实存档往返。

### 3.2 既有回归

15 套全部 `exit=0`：clock 27、eco broken 8、eco full 116、eco legacy 12、eco shot 7、mvp01 31、mvp02a 178、mvp02b ore 150、mvp02c_a 166、nav 31、sd01 broken 4、dup 2、full 75、shot 7、verify 5。合计 819。

---

## 4. 真实 v1 迁移证据

`issue28_review2_final/migration_samples/before_v1_true.json` 是跨进程读档前从隔离 `user://` 直接复制的原始文件：

- root `version=1`
- 无 `item_version`
- 无 `surface_resource_generator_version`
- 无 `ecology_version`
- chunk 只有 `tiles_b64`，无 `surface_ore_ids_b64` / `surface_ore_remaining_b64` / `ground_ore_ids_b64` / `ground_ore_counts_b64`
- 无 `item_stacks`、无 `ecology`

`after_v1_true.json` 是迁移并重写后的 v4 文件：

- root `version=4`、`item_version=1`
- chunk 有 `item_stacks`，但没有旧地面通道
- `item_stacks=[]`：真实 v1 没有地面通道，因此不会凭空生成物品
- `tiles_b64` MD5 前缀与修复前同为 `5504af7ed29e`：地形编辑原样保留
- 地表矿脉数组与确定性生成器一致；地面只读视图为空
- 植物层按生成器基线 + 文件内 `world_time=12.0` 历史追赶，类型/生物量/根系/更新时间/腐化/游标逐项一致
- 再次新进程读取 `migrated_from_version=0`，不重复迁移

**区分说明：**

| fixture | 性质 | 用途 |
|---|---|---|
| `before_v1_true.json` | 符合历史定义的真实 v1（无资源通道） | 证明确定性重建、生态追赶、无物品凭空生成 |
| `before_v1.json` | 人工构造的“v1 + 四条附加资源通道” | 证明若旧档确含地面通道，能迁移成 `m:` stack；**不代表真实历史 v1** |
| `before_v2.json` / `before_v3.json` | v2/v3 原生格式 | 保留原地面矿堆迁移覆盖 |

人工 v1/v2/v3 的迁移结果仍为：`cell 98 iron×7 → m:-30:3:ore.iron:0`，`cell 93 copper×3 → m:-3:2:ore.copper:0`；负坐标、已采空矿脉不复活。

---

## 5. 数据安全与环境

- 所有 Godot 子进程设置隔离 `APPDATA`（`E:/UF-iso/issue28-review2-pass/*`）；跨进程链共用同一目录，回归使用独立子目录。
- 真实用户数据：`real_userdata_manifest_review2_before.txt` / `after.txt`，91 文件 md5 清单逐行相同，manifest md5 同为 `ece16d14ea7c2e6a73ed54ea217f1cf2`。
- `saves/default/world.json` md5 仍为 `c69b5c6ec9db58657652d5895d1f0fb5`。
- 错误/警告：新增 7 个阶段的 stderr 只有既有 `Capture not registered: 'beehave'`；15 套回归的坏档/失败注入错误与既有基线一致。未发现 `SCRIPT ERROR` 或 `Parse Error`。
- 截图：`issue28_review2_final/ground_items.png`（有窗口 1280×720）。

---

## 6. 证据目录

```
docs/technical/evidence/issue-28/
├── VERIFICATION.md                      # 本报告（rev 2）
├── run_review2_final.log                 # 最终一键脚本 stdout + SWEEP_EXIT
├── real_userdata_manifest_review2_before.txt / after.txt
└── issue28_review2_final/
    ├── <stage>.stdout.log / .stderr.log / .exit
    ├── regression/                       # 15 套逐套日志与退出码
    ├── migration_samples/                # before/after_v{1,1_true,2,3}.json
    └── ground_items.png
```

上一轮证据 `issue28/` 与 `run.log` 保留，便于对照；本轮失败诊断日志保留在 `issue28_review2_diag/` 与 `run_review2.log`，未删除失败证据。

---

## 7. 未覆盖、已知问题与存档风险

1. Issue 明确排除的功能未实现：搬运/拾取/放下、仓库与物流、生产配方、背包 UI、品质/耐久。
2. 未新增地面物品记忆 UI；已探索但不可见的格子只显示既有探索记忆。
3. 同格两种矿石时，旧只读 HUD 视图只报告一种；权威数据始终是 `item_stacks`。
4. 规范化会在同 group 的现有 stack ID 之间移动 count，以保证存档规范；ID 本身不会被普通移除随意替换，只有确实归零的 stack 才退役。
5. 真实 v1 无地面通道，因此“v1 地面堆迁移”只能用人工兼容性夹具覆盖；历史真实性由 `before_v1_true.json` 单独证明。
6. v1–v3 可读且只迁移一次；写入 v4 后不可回退。双权威、重复 ID、未知类型、非法数量/坐标、非规范拆堆仍整档拒绝。
7. 无 GitHub Actions；以上均为本机 Godot 4.7.2 实测。

**本轮结论：修复可复现阻塞问题，等待 ChatGPT 第二轮独立审查；不自行宣称验收通过，不合并 PR。**
