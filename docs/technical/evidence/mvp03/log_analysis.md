# MVP-03 实测日志与反证分析（交互设计修正后）

引擎：`Godot Engine v4.7.2.stable.official.ed1daf0bf`，Windows 10。
被测工作区 HEAD / 远端映射：见 `RUN_HEAD.txt`。
所有 `ok=true` 均以逐条 `[PASS]/[FAIL]` 行与 JSON 报告交叉核对；故意注入的错误日志单列在「反证」一节。

## 1. 正式结果（全部实跑）

| 套件 | 命令要点 | 结果 |
| --- | --- | --- |
| MVP-03 full headless | `auto_mining_test.tscn -- --uf-03-mode=full` | 97/97 |
| MVP-03 full graphical | 同上 + `--uf-mvp-hud --uf-03-shot-prefix` | 100/100（3 张截图断言） |
| MVP-03 prepare | `--uf-03-mode=prepare` | 4/4 |
| MVP-03 verify（跨进程） | `--uf-03-mode=verify --uf-autoload-save --uf-save-slot=mvp03_restart` | 7/7 |
| MVP-03 broken-start | `--uf-03-mode=broken-start --uf-autoload-save --uf-save-slot=mvp03_broken` | 5/5 |
| MVP-02C-A full headless / graphical | `--uf-02c-mode=full --uf-save-slot=mvp02c_a --uf-mvp-speed=2400` | 166/166、166/166 |
| MVP-02C-A prepare → verify | 对应模式与 restart slot | 9/9 → 19/19 |
| MVP-02C-A broken-start ×9 | 9 种坏档各一次 | 20/20 × 9 |
| MVP-02B full headless / graphical | `--uf-ore-mode=full --uf-save-slot=mvp02b_ore --uf-mvp-speed=2400` | 148/148、148/148 |
| MVP-02A persistence | `--uf-persist-mode=full --uf-mvp-speed=2400` | 174/174 |
| MVP-01 auto headless / graphical | `colony_exploration_test.tscn -- --uf-mvp-auto` | 31 项 ok=true、31 项 ok=true |
| MVP-01 default speed | `--uf-mvp-default-speed` | ok=true，96.0 单位/秒，`camera_independent_of_colonist` max_gap=111.2 |
| Tile budget | `tile_budget_test.tscn` | 28 项 ok=true，max_frame_ops=1024，budget_exceeded=0 |
| Chunk core | `test_chunk_core.gd` | 12 项 ok=true |
| Save roundtrip native / vecs | `test_save_roundtrip.gd -- --backend=…` | 19 项 ok=true ×2 |
| ECS facade native / vecs | `test_ecs_facade.gd -- --backend=…` | 17 项 ok=true ×2 |

MVP-01 的 chunk 卸载段在回归 driver 内显式打开 follow 再关闭，这是为了让「区块围绕镜头流送」的旧断言仍可被验证；游戏默认没有跟随。速度段的旧 `camera_follows` 断言改为 `camera_independent_of_colonist`：殖民者移动 96 像素时镜头保持不动（gap=111.2）。

本轮所有报告已按运行后立即复制的方式归档，避免 headless 与 graphical 共用文件名互相覆盖。带截图前缀的图形运行生成 `shot_00..shot_04`。

## 2. 关键实测值

- `camera_wasd_moves_view` / `camera_arrows_move_view`：按住 D / DOWN 后镜头 x/y 分别增加；`camera_wasd_not_colonist` 显示两名殖民者坐标变化 < 0.001。
- `camera_wasd_clears_follow` / `camera_drag_clears_follow`：显式打开 follow 后，一次键盘或中键拖动即把 `follow` 置为 false。
- `camera_f_refocus`：镜头先被移开 200 像素，按 F 后与选中殖民者距离 < 1，且 `camera_f_does_not_follow` 确认为 one-shot。
- `camera_wheel_zoom` / `camera_middle_drag`：滚轮改变 zoom；中键拖动产生 >1 像素的镜头位移。
- `select_left_click` / `right_click_move` / `right_click_mine`：事件输入选中 `c-01`；右键地面产生移动命令，右键可见矿产生 `kind=mine` 且 `auto_mining=false`。
- `work_panel_visible` / `work_panel_rows` / `work_panel_cycles_priority`：面板默认可见，两行分别显示 `c-01`、`c-02`，点击循环 OFF→1→2→3→OFF；`work_panel_priority_enables_worker` 确认 P2 会让殖民者进入可自主工作状态。
- `save_contains_work_settings`：`{"version":2,"jobs":["mining"],"priorities":{"c-01":{"mining":2}}}`；`priority_follows_stable_id` 在把 `_colonists` 顺序反转后，P2 仍属于 `c-01`。
- `indexed_migrates_to_id`：旧 `{version:1,auto_mine:[1]}` 读入后，`c-02` 得到 P1，`c-01` 仍为 OFF。
- `bad_save_rejected` / `bad_save_error_specific`：优先级 99 的坏档被拒，诊断串 `work_settings priority for 'c-01/mining' is invalid`，原文件哈希不变。
- `broken_*`：坏档启动时 `_load_failed=true`、拒绝写盘、原文件哈希不变、active_chunks=0。
- 自主采矿与迷雾 / 互斥断言沿用第一版：`hidden_*`、`stale_memory_*`、`mine_reselect_after_depletion`、`claim_distinct_tiles` 等全部保持通过。

## 3. 反证（故意改坏代码后重跑，随后已还原）

1. 注释掉 `_process()` 中的 `_handle_camera_keys(delta)`：full **94/97**，`camera_wasd_moves_view`、`camera_wasd_clears_follow`、`camera_arrows_move_view` 三项 FAIL，证明按键确实驱动镜头而非测试直接调用。
2. 把 `colonist_stable_id()` 临时改为返回场景索引：full **91/97**，`select_left_click`、`work_panel_rows`、`priority_follows_stable_id`、`indexed_migrates_to_id` 等 FAIL，证明稳定 ID 与顺序无关性被真实断言覆盖。
3. 让 `auto_mine_enabled()` 恒返回 false：full **80/97**，面板优先级断言与自主发现 / 认领 / 采空改选全部 FAIL，证明面板优先级确实接到了自主工作循环。

第一版已有的反证（禁用自主循环、实时区块读目标泄漏迷雾、移除占用检查）仍然有效，本轮未重复注入；迷雾与互斥断言在新 full 套件中继续全绿。

所有反证改动均已从工作区移除；最终 headless 97/97、graphical 100/100。

## 4. 日志中的预期错误

- `ERROR: [WorldSave:mvp03_auto_mining] load failed: work_settings is invalid: work_settings priority for 'c-01/mining' is invalid`：来自坏档断言的故意触发。
- `ERROR: Capture not registered: 'beehave'`：插件卸载噪声，历史各阶段均存在，与本次改动无关。
