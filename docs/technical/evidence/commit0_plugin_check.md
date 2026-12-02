# Commit 0 插件与 autoload 检查

来源：实测结果（Godot 4.7.2 headless/editor/F5 运行）
状态：已验证
Commit ID：dd787a2（chore: stabilize project baseline）
机器环境：Microsoft Windows 11 专业版 10.0.26300 / AMD Ryzen 5 5600 / AMD Radeon RX 6650 XT / Godot 4.7.2.stable (gl_compatibility)

## 运行命令与退出码

| 命令 | 退出码 | 日志 |
|---|---|---|
| `--headless --path <P> --import` | 0 | `commit0_import.log` |
| `--headless --path <P> --editor --quit-after 2 --verbose` | 0 | `commit0_editor_headless.log` |
| `--path <P> --quit-after 180 --verbose` | 0 | `commit0_f5.log` |
| `--path <P> --scene res://spikes/commit0_shot/shot.tscn --quit-after 400` | 0 | `commit0_shot.log` / `commit0_f5.png` |

`<P>` = `E:/Unbroken-Frontier/godot`

## 错误扫描

对 `commit0_*.log` 扫描 `ERROR|SCRIPT ERROR|Parse Error|Failed to load autoload|Cannot open file`：
- 0 条错误。
- 仅 1 条 `WARNING: Scan thread aborted...`（`--quit-after 2` 主动退出 editor 导致的文件扫描线程中止，非插件错误）。
- `commit0_f5.log` 含 `[vortarisecs] world created`，说明 VortarisECS GDExtension 在 Godot 4.7.2 下加载成功。

## 4 个后加 autoload 的 UID 落点（外部事实）

| Autoload | UID | 实际文件 |
|---|---|---|
| BeehaveGlobalMetrics | `uid://c3ktl6ontsdt7` | `addons/beehave/metrics/beehave_global_metrics.gd` |
| BeehaveGlobalDebugger | `uid://bl3ma400hpvsh` | `addons/beehave/debug/global_debugger.gd` |
| DialogueManager | `uid://c3rodes2l3gxb` | `addons/dialogue_manager/dialogue_manager.gd` |
| PhantomCameraManager | `uid://duq6jhf6unyis` | `addons/phantom_camera/scripts/managers/phantom_camera_manager.gd` |

`dialogue_manager/` 已在本次提交入库，避免 autoload 引用缺失。

## 9 个启用的 editor plugin（外部事实，project.godot:43）

1. `addons/beehave/plugin.cfg` — Beehave 2.9.3（后加）
2. `addons/dialogue_manager/plugin.cfg` — Dialogue Manager 4.2.0（后加，本次提交）
3. `addons/maaacks_game_template/plugin.cfg` — Maaack's Game Template 1.8.0
4. `addons/maaacks_music_controller/plugin.cfg` — 1.8.0
5. `addons/maaacks_scene_loader/plugin.cfg` — 1.8.0
6. `addons/maaacks_ui_sound_controller/plugin.cfg` — 1.8.0
7. `addons/phantom_camera/plugin.cfg` — Phantom Camera 0.12（后加）
8. `addons/plugin_updater/plugin.cfg` — 0.5.1
9. `addons/vortarisecs/plugin.cfg` — VortarisECS 0.4.1（后加）

GLoot 3.0.2 目录已提交但**未启用**（不在 `[editor_plugins] enabled`，无 `[gloot]` 段、无 autoload），符合计划。

## 截图

`commit0_f5.png`：历史截图，当时的 Godot 引擎启动画面（`opening.tscn`）；该模板场景已在模板清理中移除，现默认入口为 `godot/scenes/game/colony_world.tscn`。截图由引擎内 `Viewport.get_texture().get_image().save_png()` 生成，非 OS 级截屏。
