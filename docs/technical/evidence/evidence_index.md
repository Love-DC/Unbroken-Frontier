# 第一阶段证据索引

来源：实测结果 | 状态：已验证 | 环境：Godot 4.7.2.stable / Windows 11 / gl_compatibility
所有路径相对 `E:/Unbroken-Frontier/docs/technical/evidence/`。

## Commit 0 — 基线

- `commit0_import.log`： Godot 资源导入，退出码 0。
- `commit0_editor_headless.log`：headless 编辑器扫描，退出码 0。
- `commit0_f5.log`：F5 主场景运行，含 `[vortarisecs] world created`。
- `commit0_f5.png`：历史 opening.tscn 运行截图（该模板场景已在模板清理中移除；当前入口见 `template-cleanup/`）。
- `commit0_shot.log`：截图命令日志。
- `commit0_plugin_check.md`：autoload UID 落点、9 个启用插件、错误扫描结论。

## Commit 1 — ECS API 探针

- `commit1_probe_headless.log`：探针运行日志（`[PROBE_BEGIN]/[PROBE_END]` 标记）。
- `commit1_doctool.log`：GDExtension 文档导出日志。
- `ecs_api_probe_report.json`：A1 完整 JSON 报告。
- `vortarisecs_api_xml/doc_classes/*.xml`：11 个 VECS 类的导出 API 文档（交叉证据）。
- 结论文档：`../ecs-api-probe.md`。

## Commit 2 — ECS 门面

- `commit2_vecs.log` / `commit2_native.log`：两后端门面自测日志。
- `ecs_facade_report_vecs.json` / `ecs_facade_report_native.json`：19 项检查明细。
- `commit2_facade_diff.md`：接口一致性、实测发现与限制。

## Commit 3 — 区块核心

- `commit3_a2a3.log`：A2/A3 断言运行日志。
- `chunk_core_report.json`：哈希、负坐标、1000 块后重生成、边界 mismatch 明细。

## Commit 4 — 流式加载

- `commit4_headless.log`：headless 扫掠日志。
- `commit4_sweep.log`：图形窗口扫掠日志。
- `sweep_report.json`：A5 性能指标（平均/P95/P99/最大帧增量、空洞数、streamer 统计）。
- `f5_streaming.png`：纯地形地图 F5 截图。
- `f2_hud.png`：VortarisECS Runtime Overlay + 自研 HUD 的 F2 截图。
- `commit4_streaming.md`：结果汇总与线程规则说明。

## Commit 5 — 世界存档

- `commit5_roundtrip_vecs.log` / `commit5_roundtrip_native.log`：两后端 64 实体往返日志。
- `save_roundtrip_report_vecs.json` / `save_roundtrip_report_native.json`：12 项检查明细。
- `commit5_version_mismatch.log`：版本守卫专项证据。

## Commit 6 — 最终回归

- `commit6_probe.log`：探针重跑。
- `commit6_facade_vecs.log` / `commit6_facade_native.log`：门面重跑。
- `commit6_chunk_core.log`：区块核心重跑。
- `commit6_streaming.log`：流式加载重跑（holes=0，max=7.67ms）。
- `commit6_save_vecs.log` / `commit6_save_native.log`：存档重跑。
- `commit6_final_check.log`：最终编辑器/插件检查。
- 汇总文档：`../phase1-acceptance.md`。
