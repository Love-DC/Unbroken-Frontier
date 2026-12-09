# MVP-05-B 本地验收记录（Issue #77）

本目录保存 MVP-05-B「木工作坊与真实木板产出」的可复现验收记录。所有 Godot 进程都在隔离
`APPDATA` 下运行（见 `runs/*/environment.txt` 的 `ISOLATION`），日常存档槽未被读写。

## 1. 环境

| 项目 | 值 |
| --- | --- |
| Godot | `4.7.2.stable.official.ed1daf0bf`（`D:/工具/Godot_v4.7.2-stable_win64_console.exe`） |
| 基线 | `origin/main` = `c0dacf5c4838b441abddaefabef8f8e48f1cf32c` |
| 实际测试 HEAD | `5c96e31287d0c8c64bcb37b576d26e97c846bc90` |
| 父提交 | `45ee8558e9ba19f5d714d95819e130b1d562fb47` |
| 驱动 | `godot/scripts/dev/production_driver.gd` + `godot/scenes/dev/production_test.tscn` |
| 一键复跑 | `bash docs/technical/evidence/issue-77-local-acceptance/run_acceptance.sh` |

每个进程的 `*.cmdline.txt` / `*.exit` / `*.stdout.log` / `*.stderr.log` / `*.appdata.txt`
都在 `runs/head-5c96e31287d0/` 下；`manifest.txt` 记录 HEAD、父提交与工作树状态。父提交对照运行在
`runs/head-5c96e31287d0/baseline-c0dacf5-current/`。

## 2. 矩阵与结果

| 套件 | 命令要点 | 结果 |
| --- | --- | --- |
| `production_full` | `--uf-production-mode=full` | **138/138**，exit 0 |
| `production_prepare` | `--uf-production-mode=prepare --uf-save-slot=mvp05b_production` | **3/3**，exit 0 |
| `production_verify` | `--uf-production-mode=verify --uf-autoload-save --uf-save-slot=mvp05b_production` | **7/7**，exit 0 |
| `carrier_prepare` | `--uf-production-mode=carrier_prepare --uf-save-slot=mvp05b_carrier_recovery` | **14/14**，exit 0 |
| `carrier_verify` | `--uf-production-mode=carrier_verify --uf-autoload-save --uf-save-slot=mvp05b_carrier_recovery` | **21/21**，exit 0 |
| `gui_1280x720` | `--windowed --resolution 1280x720 --uf-production-mode=gui` | **27/27**，exit 0，viewport 1280×720 |
| `gui_900x600` | `--windowed --resolution 900x600 --uf-production-mode=gui` | **27/27**，exit 0，viewport 900×600 |
| `headless_storage` | `--uf-storage-mode=full` | 85/85 |
| `headless_haul` | 默认 full | 31/31 |
| `headless_cargo` | 默认 unit | 49/49 |
| `headless_build` | 默认 full | 66/66 |
| `headless_building_research` | `--uf-02c-mode=full` | 201/201 |
| `headless_persistence` | 默认 | 178/178 |
| `headless_food_loop` | 默认 | 88/88 |
| `headless_rest_loop` | 默认 | 83/83 |
| `headless_autonomous_work` | 默认 | 75/75 |
| `headless_player_hud` | 默认 full | 43/43 |
| `headless_simulation_clock` | 默认 | 27/27 |
| `headless_work_identity` | 默认 full | 120/120 |
| `headless_readability` | 默认 | 69/69 |
| `headless_art_scene` | 默认 | 60/60 |
| `headless_ground_items` | 默认 unit | **48/51**（既有红，见 §4） |
| `headless_placement_legality` | 默认 | **17/25**（既有红，见 §4） |

`import` 退出码 0；stderr 仅 3 条既有 `power_grid.gd` 解析错误（`is_power_conduit` /
`power_demand` / `power_supply`），该脚本不在本切片内，`main` 同样存在。

`runs/head-c79408f08f9b/` 与 `runs/head-29422ad6a676/` 是历史轮次，保留用于追溯；
本轮实际结果为 `runs/head-5c96e31287d0/`。产品代码在本轮与历史轮次之间没有变化。

## 3. `production_full` 覆盖的 138 条断言

| 分组 | 条数 | 内容 |
| --- | --- | --- |
| 数据层 | 17 | `wood.plank` 稳定 ID、工坊可建造/功能分类/阻挡移动/生产类型、配方归属与数值、仓库接受集合与容量不变、`production` 是已知工作身份 |
| 账本（ColonyState） | 21 | 订单记录随建筑创建、默认关闭、配方/时长查询、未开单不推进、秒数记账与钳制、幂等完成、只在产出后复位、蓝图不能开单、非生产建筑拒绝、拆除清理 |
| schema 7 严格解码 | 16 | 往返、拒绝未知 owner / 非 bool 标记 / 负进度 / 越界进度 / 缺行 / 重复行 / **蓝图带运行中订单**、污染探测不变、v6 迁移补齐关闭记录、v6 夹带 `production` 拒绝 |
| WorkSettings v5 | 7 | 旧档缺 `production` 读作 0，其余优先级不变，序列化列出该工作，往返保持 0 |
| 建造路径 | 9 | 蓝图阶段不能开单、上下文菜单不给开关、真实搬运建造、完工后菜单出现开关、命令开单、报表可读 |
| 生产循环 | 16 | 从仓库取料入 cargo（仓库先减少）、claim 持有、两段工作身份、地面出现木板、时钟复位、一料一板、守恒、持续生产、料空即停、无多余产出 |
| 暂停 | 12 | 工作途中暂停：订单关、cargo 不减、工人停、claim 释放、时钟冻结在 0.12s、零产出、守恒；恢复后完成同一件；真实上下文菜单暂停 |
| 故障注入 | 14 | 取料搬运 `produce_storage` / `produce_cargo`、扣料 `produce_input`、产出写入 `produce_output`：每次拒绝都回到上一步状态，重试只提交一次 |
| 争用 | 7 | 两工人一工位：同一输入不被复制、峰值携带 ≤ 1、恰好两板、仓库清空、`work_report` 暴露 `production` 优先级 |
| 回库 | 7 | 地面木板被既有搬运入库、地面清空、守恒、`wood.plank` 可被 MVP-05-A 取出订单取走 |
| 存档 | 9 | 进度推进后保存、读档后订单与进度恢复、claim 只由活着的工人生成（不是从存档还原）、守恒且不复制 cargo |
| GUI 坐标 | 2 | 屏幕/世界往返（每次 GUI 点击前） |

## 3A. carrier 跨进程恢复测试（本轮新增）

| 阶段 | 断言数 | 关键实测事实 |
| --- | --- | --- |
| `carrier_prepare` | 14 | 两人 production 优先级均为 1；`Colonist0` 先于 `Colonist1`；`Colonist0` 用真实移动命令保持忙碌；`Colonist1` 真实从 storage 取走 1 个 `wood.log`；保存时 `Colonist0` cargo=0、`Colonist1` cargo=1、storage=0、claim=`Colonist1`、failed-target=0、原木总量=1、木板总量=0 |
| `carrier_verify` | 21 | 新进程读档后订单/cargo/优先级恢复，初始 claim 为空（无旧 claim 依赖）；`Colonist0` 被先评估但未领取 produce，`Colonist1` 重新获得 claim 并完成生产；failed-target 全程保持 0；最终原木 0、木板 1、总量守恒；`Colonist0` 始终 cargo=0 |

测试直接复用现有只读接口 `debug_failures_for("produce:<id>")` 与 `debug_claim_owner()`，未为失败计数新增调试框架。实测未触发生产代码修改：`_measure_candidates()` 的 carrier 过滤在跨进程读档边界下有效。

## 4. 已知红（基线一致，非本切片引入）

| 套件 | 本分支 | 父提交 `c0dacf5` | 说明 |
| --- | --- | --- | --- |
| `headless_ground_items` | 48/51 | 48/51 | 3 条 chunk 兼容性断言，基线一致 |
| `headless_placement_legality` | 17/25 | 17/25 | 8 条本地化错误文案断言（Issue #52 基线） |

本轮父提交列在同一 Godot 4.7.2 环境下重新实测，失败断言与 PR HEAD 一一对应。原始日志：
`runs/head-5c96e31287d0/baseline-c0dacf5-current/`（父提交 `c0dacf5` 上的同两条套件输出）。
本轮没有新增失败。

## 5. 截图

`gui_1280x720/shots/` 与 `gui_900x600/shots/` 各 6 张，均由正式入口驱动：

1. `01_workshop_blueprint_placed` — 通过「建造」按钮 + Architect 菜单数字键放置蓝图
2. `02_workshop_completed` — 真实搬运材料后完工
3. `03_production_context_menu` — 右键工坊，菜单出现「开始生产订单 / 拆除」
4. `04_worker_carrying_log_to_workshop` — 工人背着 1 个木料走向工坊
5. `05_plank_on_the_ground` — 工坊旁地面上出现木板图标，HUD 生产行显示 `加工中 x/4.0 秒`
6. `06_plank_in_storage` — 既有搬运把木板送回仓库，HUD 容量行随之变化

## 6. 复跑方式

```bash
bash docs/technical/evidence/issue-77-local-acceptance/run_acceptance.sh
```

脚本使用 `E:/UF-PR-Validation/ux02-helpers.sh` 的 `uf_init / uf_import / uf_suite / uf_raw /
uf_gui / uf_finalize`，每个进程独立 `APPDATA`，证据目录按 `head-<sha>` 命名。
