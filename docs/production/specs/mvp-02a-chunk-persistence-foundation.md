# MVP-02A 开发规格：区块修改持久化底座

状态：GPT 开发规格 / 待 WorkBuddy 实现 / 尚未验证
任务类型：基础设施修复，不包含矿物玩法。

依据：
- docs/production/WORKFLOW.md
- docs/technical/mvp02-readiness-report.md
- docs/game-design/proposals/mvp-02-mineral-discovery-and-mining.md
- 当前 main 上 scripts/world/chunk_streamer.gd、world_save.gd、chunk_data.gd、scripts/dev/colony_exploration.gd

## 1. 目标

让任何已经修改的 ChunkData 在同一个存档槽生命周期内，不因区块从 active 移入 cached、排入 erase/apply 队列、LRU 淘汰或进程重启而静默丢失。玩家显式保存后，磁盘文件必须包含所有已修改区块；新建 WorldSave 实例重新读取文件时仍能恢复这些区块。

这是后续地表裸矿耗尽、地下矿床采空、设备状态和地面资源堆持久化的前置条件。

## 2. 现状事实与阻塞

当前代码检查确认：
- ChunkStreamer 有 set_disk_provider()，但开发场景没有注入调用。
- ChunkStreamer._flush_dirty() 只遍历 _active，没有调用点；它不覆盖 _cached、_ops 中 queued erase/apply 的数据。
- ChunkStreamer._finish_erase() 可将 modified chunk 交给 provider，但 provider 当前为 null。
- WorldSave.save_modified_chunk() 只更新该对象的内存字典 _modified；磁盘写入发生在 save_world()。
- colony_exploration.gd::save_slot() 每次新建 WorldSave(slot)，并向 save_world() 传入空 modified-chunk 数组；load_slot() 也新建对象，没有保留同一存档会话。
- ChunkData.modified 是现有 dirty 标记；set_tile() 会置 true。

以上均须在 WorkBuddy 当前工作区重新核验，不要盲信报告行号；如 main 已有变化，以实际源码为准。

## 3. 范围

### 必须实现

1. Slot-scoped SaveSession
- 当前活动存档槽持有一个生命周期明确的 WorldSave 实例。
- 加载存档时，先由该实例读取磁盘数据；随后将同一个实例作为 provider 注入 ChunkStreamer。
- 后续保存继续使用同一个实例，不能每次 save 都 new 一个空 WorldSave。
- 切换 slot 时明确切换 session/provider，防止 A 槽数据写入 B 槽。
- 处理 provider 注入时机：必须确保区块第一次生成/加载前已绑定正确的 session；若当前场景生命周期无法保证，需提供安全的初始化/重绑定流程，不能只在 active chunks 已经创建后设置 provider 而遗漏初始磁盘覆盖。

2. 完整 dirty chunk 收集
- 提供可由存档控制器调用的公开保存准备接口（可将现有 _flush_dirty() 重构为公开 API，但不能仅改可见性）。
- 收集所有仍由 ChunkStreamer 持有的唯一 ChunkData：_active、_cached、_ops 中 queued erase 和 queued apply。
- 以 chunk key 去重；同一块不能因 active/cache/queue 状态重叠而写入冲突副本。
- _pending 尚未完成的纯生成任务无需保存；但已修改且排入队列的数据不能遗漏。
- 修改中的 ChunkData 必须交给当前 session 的 save_modified_chunk()，并确保进入下一次真正的磁盘保存。
- LRU 淘汰一个 modified chunk 前，必须先转交给 provider 的 session 内存存档字典；不能直接 erase 掉最后一份引用。

3. 安全 dirty 生命周期
- 不得在磁盘写入成功前清除 dirty 标记或丢弃唯一数据副本。
- 明确区分“转交到 WorldSave 内存字典”和“已经写入 world.json”。
- 磁盘保存失败时，下一次保存仍必须能写入同一批修改；失败不能导致 dirty 数据消失。
- 可以采用显式两阶段提交（收集/写盘成功后确认），也可采用等效且经过测试的实现。若选择保存后保留 modified=true，需说明并验证重复保存无错误；若清除标记，必须只在确认磁盘写入成功后执行。
- 对 provider API 的返回值、文件打开/写入错误进行处理；不得只看 save_world() 被调用就算成功。

4. Load / Save 集成
- save_slot(slot) 必须把完整收集结果写入当前 slot 的 world.json，并保留原有 camera/world_time/ECS/exploration 字段行为。
- load_slot(slot) 必须保留加载后的同一 WorldSave 实例，并让 ChunkStreamer 后续优先从该实例恢复 modified chunks。
- 同一个进程里重复 save、load、save 不得丢失 previously persisted modified chunks。
- 新建 WorldSave(slot) 读取已保存文件，必须能读回之前的 modified chunks。
- 不得以“同一 WorldSave 实例内存回读”代替磁盘级测试。

5. Generator version 处理
- 02A 不改变地形生成算法，因此不要无理由递增 GENERATOR_VERSION。
- load_world() 必须对保存文件中的 generator version 做明确兼容检查，不能继续静默忽略。
- 当前版本匹配的存档正常加载；缺失或不匹配时返回可诊断的失败结果/错误信息，不得静默载入不兼容世界。
- 保持现有 VERSION=1 和 exploration 可选字段兼容性，除非有明确证据说明必须升级格式；如需升级，必须提供旧档迁移与测试。

### 不在本任务实现

- 不新增矿物、资源通道、地下发现位图、矿床或库存。
- 不新增扫描器、深钻机、科技、建筑、电力或殖民者采矿行为。
- 不改 ChunkGenerator 地形输出、ChunkView atlas、迷雾逻辑或 MVP-01 玩家操作。
- 不启用 GLoot、不改 ECS 后端、不升级或删除插件。
- 不修理与本任务无关的已知技术债，除非它直接阻塞持久化验收；如确实需要，先在 PR 中说明原因和影响。

## 4. 必须覆盖的保存边界

测试必须证明下列数据都能进入同一 session 并写入文件：
- active chunk；
- 已 unload 并位于 LRU cache 的 chunk；
- 已从 active 移除、但 erase 仍排在 _ops 中的 chunk data；
- 已排队等待 apply 的 chunk data；
- 负坐标 chunk；
- 超过 CACHE_LIMIT=256 后被 LRU 淘汰的 modified chunk（淘汰前已转交给 session 内存存档字典，随后显式 save，再由全新 WorldSave 实例读取）。

如果当前队列实现下某种状态无法通过自然场景稳定制造，可添加仅供测试使用的受控驱动/钩子；不要为了测试改变真实运行语义，也不要把未实际进入的状态报告为已测试。

## 5. 验收测试

至少建立独立的 persistence regression driver / test scene / JSON report，使用隔离测试 slot，并在测试后清理测试数据。测试需包括：

1. Active immediate save：修改 active chunk，不移动殖民者，调用 save；新建 WorldSave 实例读文件，确认修改存在。
2. Unload and reload：修改 chunk，真正移动相机/世界中心使其 unload，重新进入 load radius；确认磁盘恢复值而不是重新生成值。
3. LRU eviction：修改 chunk，真实触发超过 256 的缓存淘汰；执行 save，再由新实例读取，确认数据存在。
4. Queued erase save：等待目标 chunk 的 erase 确实处于 _ops 队列（使用可观察状态确认），在 erase 执行完成前保存；新实例读文件后确认数据存在。
5. Queued apply save：让已修改 chunk 处于 queued apply 状态，在 apply 完成前保存；确认新实例可读。
6. Negative coordinates：至少一个 x<0、y<0 的 chunk 完成修改、保存、重启式读取和恢复。
7. Repeated session save/load：同一 slot 多次保存、加载、再次修改和保存；多批不同 chunk 修改都保留。
8. Save failure safety：制造可控的写盘失败；确认返回失败、dirty/会话中的修改未丢失，恢复可写后重试成功。
9. Generator version compatibility：当前版本正常；缺失/错误版本有明确失败或兼容标记，不能静默成功。
10. Legacy exploration compatibility：包含和缺失 exploration 字段的旧格式文件都按既有约定处理，不回归 MVP-01。

每项报告需包含测试目标、初始条件、真实操作、预期值、实际值和结果。使用新 WorldSave 实例读取实际 world.json；不得只检查 _modified 字典。

## 6. 回归与运行证据

- 运行新增 persistence 测试（headless）。
- 运行现有 ChunkData/WorldSave 原生与 VECS save regression。
- 运行 MVP-01 headless 与 graphical 回归；至少确认 31/31 headless、38/38 graphical（含截图校验）仍通过，或解释与本改动无关的环境性差异。
- 因为修改 ChunkStreamer，重新运行适用的 chunk core、streamer 生命周期/预算测试；确认 1024 tile operations/frame 预算没有回归。
- 使用 Godot 4.7.2-stable 在目标 Windows 环境实际运行开发场景，完成一次真实 save → 关闭/重新启动场景或进程 → load → 验证 chunk 恢复。
- 将 stdout/stderr 分开记录，单独检查 Godot ERROR / WARNING；测试 JSON 的 ok=true 不能替代日志检查。
- 未运行的项目明确标为“未运行”，不得写成 PASS。

## 7. Git 与交付

- 从最新 main 建立分支：feat/mvp-02a-persistence-foundation；不要直接在 main 开发。
- 开始前确认工作区干净、拉取最新 main；不得覆盖用户未提交的本地改动。
- 先检查实际源码和调用链，再实施；如发现本规格与最新源码冲突，记录证据并采用不破坏既有行为的修正方案。
- 完成后提交并 push，创建目标为 main 的 PR。
- PR 描述列出：改动文件、session/provider 生命周期、dirty 收集覆盖范围、失败处理、测试结果、Godot 实际运行证据、未解决问题。
- 不要自行合并 PR。
- 更新或新增技术文档，明确哪些内容是实现事实、哪些是实测结果；不要将 GPT 提议写成用户已确认规则。

## 8. 完成定义

只有同时满足以下条件才可报告 02A 完成：
- SaveSession 与 ChunkStreamer provider 的生命周期正确；
- active/cache/queued erase/queued apply/evicted chunk 的修改均不会静默丢失；
- 新 WorldSave 实例从磁盘文件能读到保存结果；
- 保存失败不会清除或丢弃修改；
- generator version 检查行为明确且旧档兼容测试通过；
- 新增测试和适用回归通过；
- Godot 4.7.2 真实运行 save/restart/load 验证完成；
- PR 已创建，测试与日志证据完整。

本任务完成后交由 GPT 独立审查 PR；通过前不要开始 MVP-02B 或 MVP-02C。
