# 协作入口

- 所有开发者（含 AI）必须遵守[产品设计纲领 v0.1](docs/game-design/product-design-principles.md)。专项设计按[第 9 节](docs/game-design/product-design-principles.md#9-专项设计评审规范)审查，设计确认与执行分工按[第 10 节](docs/game-design/product-design-principles.md#10-设计权与执行权)执行。发现设计缺口时，提交源码和测试证据，不擅自补写机制或修改纲领。
- [UF 产品战略与整体设计](docs/game-design/overall-game-design.md#0-开发战略与权责)：整体玩法、当前交付边界与架构预留。
- [MIRA 公开战略入口](https://github.com/Love-DC/MIRA#readme)：跨项目协作参考，不替代 UF 的私有开发规则。
- [开发与交付规则](README.md)及[当前队列 #103](https://github.com/Love-DC/Unbroken-Frontier/issues/103)：以最新 main、认领和实际测试结果为准；遵守现有技术子域分工。在独立分支提交草稿 PR，保留他人工作，不把 UF 私有内容传入公共仓库。

- [UF 开发与集成手册](docs/production/uf-development-flow.md) 规定开工计划、单一写入者、Dot 与 WorkBuddy 的交接和分批验收。

- **长期调度**：新设计批准只归档并进入 #103 关联任务队列，不抢占在途任务。优先接续认领，空闲时领取依赖满足且无冲突的 Ready 任务。开发并行、共享文件单一写入者、CI 与合并串行。即时模式维护设计和计划，Dot 组织执行与交付；常规技术问题自主解决，重大设计变更提交审阅。以开发手册长期调度章节取代历史临时调度限制。
