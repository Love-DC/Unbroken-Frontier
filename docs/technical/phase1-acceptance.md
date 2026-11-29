# Unbroken Frontier 第一阶段验收报告

来源：用户明确确认（执行指令）+ 实测结果（Godot 4.7.2 真实运行）
状态：A1–A5 已验证（证据见下）
执行方式：按 Commit 0 → Commit 6 顺序，未逐 Commit 等待确认；无阻断暂停。
机器环境：Microsoft Windows 11 专业版 10.0.26300 / AMD Ryzen 5 5600 6-Core / AMD Radeon RX 6650 XT / Godot 4.7.2.stable.official.ed1daf0bf / gl_compatibility。

## 1. Commit 列表

| # | Commit ID | Message |
|---|---|---|
| 0 | `dd787a2` | `chore: stabilize project baseline` |
| 1 | `13d296e` | `test: add VortarisECS API probe` |
| 2 | `bae38b6` | `feat: add ECS facade and backends` |
| 3 | `3cb61b1` | `feat: add deterministic chunk core` |
| 4 | `c0f8c1e` | `feat: add chunk streaming visualization` |
| 5 | `344fc7d` | `feat: add independent world save` |
| 6 | 本提交 | `test: complete phase one acceptance` |

## 2. 验收结果

| 项 | 状态 | 实测结果 | 证据 |
|---|---|---|---|
| A1 ECS API 探明 | 已验证 | JSON 报告 7 项 verified、0 项 failed；实体创建、组件注册、添加、查询、序列化、反序列化均含 ok/fail 与错误文本 | `evidence/ecs_api_probe_report.json`、`evidence/commit1_probe_headless.log`、`evidence/vortarisecs_api_xml/`、`ecs-api-probe.md` |
| A2 区块生成确定性 | 已验证 | 5 个含负坐标区块各两次 SHA256 一致；连续生成 1000 块后首块哈希一致 | `evidence/chunk_core_report.json`、`evidence/commit3_a2a3.log` |
| A3 区块边界连续 | 已验证 | 边缘与绝对世界坐标参考 mismatch=0；扫掠 20 块可见空洞=0 | `evidence/chunk_core_report.json`、`evidence/sweep_report.json` |
| A4 快照往返一致 | 已验证 | 64 实体 / 4 组件；VECS 与 Native 均 restore=true、规范化 diff=0；版本不符返回明确错误不崩溃 | `evidence/save_roundtrip_report_vecs.json`、`evidence/save_roundtrip_report_native.json`、`evidence/commit6_save_vecs.log`、`evidence/commit6_save_native.log`、`evidence/commit5_version_mismatch.log` |
| A5 运行与性能 | 已验证 | 每帧最多 1 块 / 1024 tile；平均 6.90 ms、P95 6.90 ms、P99 6.92 ms、最大帧增量 7.67 ms（≤16 ms）；`get_debug_stats()` 与 query usec 已记录 | `evidence/sweep_report.json`、`evidence/commit6_streaming.log`、`evidence/f5_streaming.png`、`evidence/f2_hud.png` |

所有验收项初始均为“未验证”，仅在取得上述真实运行证据后改为“已验证”。

## 3. 插件兼容性检查

- VortarisECS 0.4.1：`compatibility_minimum = "4.7"`，本机 4.7.2 加载成功（日志 `[vortarisecs] world created`）；运行时探针确认 11 个类注册与核心 API 可用。
- Beehave 2.9.3、Dialogue Manager 4.2.0、PhantomCamera 0.12：9 个插件启用后 headless/editor/F5 均无 `Failed to load autoload` 或脚本错误。
- GLoot 3.0.2：已入库但未启用，符合计划；只提交不修改源码。
- 证据：`evidence/commit0_plugin_check.md`、`evidence/commit0_*.log`、`evidence/ecs-api-probe.md`。

## 4. 主要交付文件

- `maaack's-game-template/scripts/ecs/`：ECSWorld 门面、VECSBackend、NativeBackend、门面自测。
- `maaack's-game-template/scripts/world/`：区块坐标/数据/生成器/后台任务/流式加载/视图/WorldSave/两个断言测试。
- `maaack's-game-template/scripts/dev/`：HUD 与自动扫掠。
- `maaack's-game-template/scenes/dev/world_streaming_test.tscn`：可运行演示场景。
- `maaack's-game-template/spikes/ecs_api_probe/`：ECS API 探针。
- `maaack's-game-template/systems/`、`data/`：后续系统接口空壳与数据目录（本阶段无玩法逻辑）。
- `docs/technical/`：本报告、探针报告与 `evidence/` 证据目录。

## 5. 性能数据（最终回归）

| 指标 | 数值 |
|---|---|
| 扫掠区块数 | 20 |
| 平均帧时间 | 6.90 ms |
| P95 | 6.90 ms |
| P99 | 6.92 ms |
| 最大帧增量 | 7.67 ms |
| 帧样本 | 900 |
| 生成 / 加载 / 卸载 | 189 / 189 / 112 |
| Active / Cached / Pending | 77 / 112 / 0 |
| 可见空洞 | 0 |
| 单次后台生成耗时 | 41 ms（工作线程，不占主线程帧预算） |

## 6. 未解决问题与限制

1. **High**：VECS 原生 `deserialize_snapshot_json()` 不恢复 Vector2i/Color 字段值（字段归零）。门面在 `restore()` 后通过已验证的 `set_field` 路径重新写入字段值，A4 已通过；若未来依赖 VECS 原生存档，需进一步验证 `deserialize_snapshot_json_mapped` 或二进制序列化。
2. **Medium**：VECS 组件字段类型仅支持 `Bool`/`Vector2`/`Vector2i`/`Vector3`/`Vector3i`/`Vector4`/`Vector4i`/`Color`/`Quaternion`/`Basis`/`Transform2D`/`Transform3D`/`AABB`/`Rect2`；`Int`/`Float`/`String` 不被接受。后续物品/研究数值需用受支持类型或 Native 后端。
3. **Medium**：`with_all([])` 在本运行环境返回全部实体，但 `with_all(["未注册组件"])` 也返回全部实体，组件过滤语义不可靠；门面全量查询统一走 `entities_to_data()`。
4. **Medium**：`ChunkStreamer.set_disk_provider(WorldSave)` 的运行时注入路径已实现（`has_modified_chunk`/`load_modified_chunk`/`save_modified_chunk`），但演示场景未在运行时注入；磁盘修改数据的端到端行为尚未单独截图验证。世界存档本身的保存/加载/版本守卫已实测。
5. **Low**：占位 TileSet 为 6 种实色，无美术资源；本阶段为技术验证，非产品表现。
6. **记录**：模板夹带上游 `AGENTS.md`（no-agents 政策）；按用户明确指令未修改该文件。
7. 未验证且不得调用：VECS observer、网络同步、二进制序列化、跨会话实体引用映射。

## 7. 结论

第一阶段无限地图技术验证完成：确定性 Seed、负坐标区块、程序化生成、后台纯数据生成、主线程渲染、流式加载/卸载/缓存、ECS 门面双后端、独立世界存档、可视化调试与自动化测试均有真实运行证据。后续系统（地形探索、资源建造、殖民者 AI、生存研究）已预留目录与接口空壳，本阶段未实现玩法逻辑。
