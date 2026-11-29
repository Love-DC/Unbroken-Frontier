# Commit 2 ECS 门面与后端测试结果

来源：实测结果（Godot 4.7.2 headless）
状态：已验证
Commit ID：`feat: add ECS facade and backends`（Commit 2）
机器环境：Windows 11 专业版 10.0.26300 / Ryzen 5 5600 / RX 6650 XT / Godot 4.7.2.stable

## 统一接口

`ECSWorld` 门面方法：`create_entity / destroy_entity / set_component / get_component / query_all_component / snapshot / restore / stats / backend_name`。所有调用经门面，不直接调用 VECS。项目配置 `uf/ecs/backend = "vecs"`（`project.godot [uf]`），可切 `"native"`。

| 方法 | VECSBackend | NativeBackend |
|---|---|---|
| create_entity | 已验证 | 已验证 |
| destroy_entity | 已验证 | 已验证 |
| set_component | 已验证（先 `has_component` → `add_component` → `set_field`） | 已验证 |
| get_component | 已验证（`get_field` / `getf` / `entities_to_data` 回退） | 已验证 |
| query_all_component | 已验证（走 `entities_to_data()` 过滤，不依赖 `with_all` 过滤） | 已验证 |
| snapshot | 已验证 | 已验证 |
| restore | 已验证 | 已验证 |
| stats | 已验证（VECS `get_debug_stats()` 原样透传） | 已验证 |

## 测试命令

```
"<GODOT>" --headless --path "<P>" --script "res://scripts/ecs/test_ecs_facade.gd" -- --backend=vecs --verbose
"<GODOT>" --headless --path "<P>" --script "res://scripts/ecs/test_ecs_facade.gd" -- --backend=native --verbose
```

结果：两后端均 `ok=true`，19 项检查全部 true。证据：`commit2_vecs.log`、`commit2_native.log`、`ecs_facade_report_vecs.json`、`ecs_facade_report_native.json`。

## 关键实测发现

1. VECS 组件字段类型只接受 `Bool`、`Vector2`、`Vector2i`、`Vector3`、`Vector3i`、`Vector4`、`Vector4i`、`Color`、`Quaternion`、`Basis`、`Transform2D`、`Transform3D`、`AABB`、`Rect2`（来自运行时错误与 DLL 字符串交叉验证）；`Int`/`Float`/`String` 不被接受。因此 A4 测试组件使用 `Vector2i`/`Bool`/`Color`。
2. 仅注册组件类型不会把组件附加到实体；必须先 `add_component` 再 `set_field`，否则字段为空。该行为由 Commit 2 实测修正并固化到 `VECSBackend.set_component()`。
3. VECS `deserialize_snapshot_json()` 能重建实体与组件结构，但不恢复 Vector2i/Color 字段值（字段归零）。门面在 restore 后用已验证的 `set_field` 路径按统一快照重新写入字段值，保证往返规范化 diff=0。该处理写在 `VECSBackend.restore()`，并在报告中标明。
4. `entities_to_data()` 会把字段值字符串化（如 `"(0, 0)"`）；门面快照保留调用方写入的原生值，便于跨平台/跨会话往返，VECS 原始快照放在 `backend_payload` 作交叉证据。

## 未解决问题

- VECS 原生 JSON 反序列化对非 Bool 字段的值恢复不可靠（High）。后续若依赖 VECS 原生存档，需要进一步验证 `deserialize_snapshot_json_mapped` 或二进制序列化；本阶段门面已绕过该限制。
- observer、网络同步、二进制序列化仍未验证，后续代码不得调用。
