# MVP-01 第一轮审查修复：本轮重跑日志分析

时间：2026-11-30（GMT+8）
分支：`feat/mvp-01-colonist-fog`
HEAD：`edd8d366d5a4bac11533f900c8b5ef456d46dd68`
Godot：4.7.2-stable official，Windows，gl_compatibility

## 本轮命令

```text
"<GODOT_CONSOLE>" --headless --path "E:/Unbroken-Frontier/maaack's-game-template" \
  --scene "res://scenes/dev/colony_exploration_test.tscn" \
  -- --uf-mvp-auto --uf-mvp-speed=9000

"<GODOT_CONSOLE>" --path "E:/Unbroken-Frontier/maaack's-game-template" \
  --scene "res://scenes/dev/colony_exploration_test.tscn" \
  -- --uf-mvp-auto --uf-mvp-speed=9000 --uf-mvp-hud \
  --uf-mvp-shot-prefix="E:/Unbroken-Frontier/docs/technical/evidence/mvp01/final_rerun/shot_"

"<GODOT_CONSOLE>" --headless --path "E:/Unbroken-Frontier/maaack's-game-template" \
  --script "res://scripts/world/test_chunk_core.gd"

"<GODOT_CONSOLE>" --headless --path "E:/Unbroken-Frontier/maaack's-game-template" \
  --script "res://scripts/world/test_save_roundtrip.gd" -- --backend=native
"<GODOT_CONSOLE>" --headless --path "E:/Unbroken-Frontier/maaack's-game-template" \
  --script "res://scripts/world/test_save_roundtrip.gd" -- --backend=vecs

"<GODOT_CONSOLE>" --headless --path "E:/Unbroken-Frontier/maaack's-game-template" \
  --script "res://scripts/ecs/test_ecs_facade.gd" -- --backend=native --verbose
"<GODOT_CONSOLE>" --headless --path "E:/Unbroken-Frontier/maaack's-game-template" \
  --script "res://scripts/ecs/test_ecs_facade.gd" -- --backend=vecs --verbose
```

## 成功标记与报告

| 日志 | 成功标记 | JSON 报告 | 检查数 |
|---|---|---|---|
| `mvp01_headless.log` | `[MVP01_RESULT] ok=true` | `mvp01_evidence_report.json` | 31 |
| `mvp01_graphical.log` | `[MVP01_RESULT] ok=true` | `mvp01_evidence_report_graphical.json` | 38 |
| `regress_chunk_core.log` | `[CHUNK_CORE_RESULT] ok=true` | `chunk_core_report.json` | 12 |
| `regress_save_native.log` | `[SAVE_RESULT] backend=native ok=true` | `save_roundtrip_report_native.json` | 12 |
| `regress_save_vecs.log` | `[SAVE_RESULT] backend=vecs ok=true` | `save_roundtrip_report_vecs.json` | 12 |
| `regress_ecs_native.log` | `[FACADE_RESULT] backend=native ok=true` | `ecs_facade_report_native.json` | 17 |
| `regress_ecs_vecs.log` | `[FACADE_RESULT] backend=vecs ok=true` | `ecs_facade_report_vecs.json` | 17 |

每个日志均只有一个对应成功标记，七个 JSON 的 `ok` 均为 `true`。这不代表可以忽略 ERROR；下面逐项分类。

## ERROR / WARNING 分类

| 日志 | tile budget WARNING | SCRIPT ERROR / Parse Error | `ERROR:` 行数 | 来源分类 |
|---|---:|---:|---:|---|
| `mvp01_headless.log` | 0 | 0 | 1 | Beehave 退出清理 1 |
| `mvp01_graphical.log` | 0 | 0 | 1 | Beehave 退出清理 1 |
| `regress_chunk_core.log` | 0 | 0 | 1 | Beehave 退出清理 1 |
| `regress_save_native.log` | 0 | 0 | 1 | Beehave 退出清理 1 |
| `regress_save_vecs.log` | 0 | 0 | 69 | Beehave 退出清理 1；VECS `Invalid color name` 64；VECS `component is already registered` 4 |
| `regress_ecs_native.log` | 0 | 0 | 1 | Beehave 退出清理 1 |
| `regress_ecs_vecs.log` | 0 | 0 | 9 | Beehave 退出清理 1；VECS `Invalid color name` 4；VECS `component is already registered` 4 |

### 1. Beehave 退出清理 ERROR

所有 7 个日志的末尾均出现：

```text
ERROR: Capture not registered: 'beehave'.
   at: unregister_message_capture (core/debugger/engine_debugger.cpp:62)
```

它出现在测试成功标记和 `get_tree().quit()` 之后，由 Beehave 插件在进程退出时注销 debugger capture 触发。历史证据 `review_after_fix_headless.log`、`review_after_fix_graphical.log` 中同样存在。它是真实引擎 ERROR 行，但不是本 PR 的断言失败，也不是区块流式加载错误；本轮不修改插件，列为未解决问题。

### 2. VECS 恢复路径 ERROR

`regress_save_vecs.log` 有 64 条 `Invalid color name`，`regress_ecs_vecs.log` 有 4 条，调用栈指向 `scripts/ecs/vecs_backend.gd:214` 的 `deserialize_snapshot_json`。VECS 原生 JSON 反序列化收到字符串化 `Color(0.0, 0.2, 0.3, 1.0)`，尝试按颜色名解析而报错。门面随后在 `vecs_backend.gd:229-238` 通过已验证的 `set_component` 路径重写类型化字段，所以快照往返断言仍通过。

另有 4 条 `component is already registered`（两份 VECS 日志各 4 条），来自插件内部组件重复注册。上述数量和调用栈在历史 `review_regress_save_vecs.log`、`review_regress_ecs_vecs.log` 中完全一致，均非本轮 MVP-01 修复引入。它们是真实 ERROR，属于插件兼容/技术债，列为未解决问题。

### 3. 区块 tile operation budget

本轮 7 个日志中 `budget exceeded` 均为 0。修复前原始日志 `auto_headless.log`、`auto_graphical.log` 仍保留在 `before_fix/` 与上级目录，分别含 48 条警告；`review_before_fix_headless.log` 保留 125 条警告。修复采用统一 per-frame 配额守卫 `_can_apply_chunk()`，覆盖生成、缓存恢复和磁盘恢复路径，没有重构流式系统。

## 目视证据

- `shot_06_restore_visible_normal.png`：殖民者周围为正常亮度圆形可见区；外围可见暗色已探索地形与纯黑未探索区。
- `shot_07_restore_dim_after_leave.png`：殖民者离开后，原区域保持为暗色已探索地形，新位置为正常亮度可见区。

## 结论

MVP-01 的三条审查问题均已修复，本轮全部自动化测试通过，tile budget 警告为 0。日志中仍有 Beehave 与 VECS 插件层 ERROR；它们不是 MVP-01 测试失败，但必须作为未解决问题保留，不能声称本轮日志“零 ERROR”。
