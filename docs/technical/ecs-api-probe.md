# VortarisECS 0.4.1 API 探针报告

来源：实测结果（Godot 4.7.2 headless 真实运行）
状态：已验证
Commit ID：`test: add VortarisECS API probe`（Commit 1）
证据：`evidence/ecs_api_probe_report.json`、`evidence/commit1_probe_headless.log`、`evidence/vortarisecs_api_xml/`

## 1. 结论摘要

- `Engine.has_singleton("VECS")` = `true`，`Engine.get_singleton("VECS")` 返回 `VECSWorld` 实例（headless 下同样可用）。
- A1 要求的 6 项能力全部有运行时 `ok/fail` 与错误文本，无空白项；`conclusion.verified_items` 为 7 项，`failed_items` 为空。
- `vecs_usable = true`：Commit 2 的 VECSBackend 可以基于本报告已验证 API 实现。

## 2. 已验证 API（运行时调用成功）

| 项 | 实际签名 / 行为 | 验证结果 |
|---|---|---|
| 单例 | `Engine.get_singleton("VECS") -> VECSWorld` | ok |
| 实体创建 | `VECSWorld.create_entity() -> VECSEntity`，调用后 `entity_count()` 增加 | ok |
| 组件注册 | `VECSWorld.register_component(name: String, fields: Array) -> bool`；字段元素为 `{"name": String, "type": String}`；实测可接受的 type 值为 `Bool`、`Vector2`、`Vector3`（`Int`/`Float`/`String`/`int` 等均返回 false 或报 unknown field type） | ok |
| 组件添加 | `VECSEntity.add_component(type_name: String, fields: Dictionary)`；调用后 `entities_to_data()` 中出现该组件名 | ok（字段值写入未验证） |
| 组件查询 | `VECSWorld.query() -> VECSQueryBuilder`；`with_all(Array)`、`with_any(Array)`、`execute() -> Array`、`execute_one() -> VECSEntity` 均可调用 | ok（过滤语义见第 4 节） |
| 全量实体 | `VECSWorld.entities_to_data(max_entities: int = 默认) -> Array[Dictionary]`，元素结构 `{ "id": int, "components": { name: { field: value } } }` | ok |
| 快照序列化 | `VECSWorld.serialize_snapshot_json_string() -> String`，产出可解析 JSON | ok |
| 快照反序列化 | `VECSWorld.deserialize_snapshot_json(data) -> bool`，返回 true | ok |
| 快照元数据 | `VECSWorld.get_snapshot_data() -> Dictionary`，键为 `protocol / version / stats / components / systems / entities` | ok |

## 3. 注册类与导出文档

ClassDB 确认注册：`VECSWorld`、`VECSEntity`、`VECSComponent`、`VECSComponentType`、`VECSQueryBuilder`、`VECSCommandBuffer`、`VECSObserver`、`VECSSystem`、`VECSNetworkSync`、`VECSSyncStrategy`、`VECSSnapshotReplication`。

`--headless --editor --doctool <dir> --gdextension-docs` 成功导出 `doc_classes/*.xml`，其中 `VECSWorld.xml` 给出 `register_component(String name, Array fields) -> bool`，与运行时探针一致。交叉证据已保留。

## 4. `with_all([])` 语义（必须按实测记录）

- 实测条件：1 个实体，`entity_count() = 1`。
- `with_all([]).execute()` 返回 `size=1`，与实体总数一致 → 本运行环境下**空数组表现为全量查询**。
- `with_all(["ProbePos"])`、`with_all(["ProbePos","ProbeTag"])` 均返回 `size=1`。
- `with_all(["NotRegisteredComponent"])` 也返回 `size=1` → **组件名过滤语义不可靠**，不得据此实现 `query_all_component`。
- 决策（技术建议，已按证据作出）：Commit 2 的 `query_all_component()` 一律走 `entities_to_data()` 按组件名过滤，不依赖 `with_all` 过滤；`with_all([])` 仅用于计时/统计，不作为权威查询结果。

## 5. 失败与限制

- 组件字段类型只验证了 `Bool`/`Vector2`/`Vector3`；`Int`/`Float`/`String` 等字符串形式被拒绝。Commit 2/5 若需要整数/字符串字段，采用 `Dictionary` 字段值并通过 `entities_to_data()` 验证；若无法写入，则记录为 High 限制并继续用 NativeBackend 做 A4 往返。
- `VECSEntity.add_component` 返回 `null`（签名 return type = void），成功判定依据是 `entities_to_data()` 中出现组件名，而不是返回值。
- 未验证项：observer、network sync、二进制序列化、跨会话实体引用映射。均不得在后续代码中当作可用 API。

## 6. 对 Commit 2 的约束

1. VECSBackend 只使用第 2 节已验证调用；其余一律 `has_method()` 守卫并返回明确失败。
2. 其他系统不直接调 `VECS`，统一通过 `ECSWorld` 门面。
3. 默认后端设为 `vecs`；若 Commit 2 自测发现门面接口无法覆盖，则切 `native` 并在验收文档标注。
