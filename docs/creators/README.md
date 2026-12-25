# 用 JSON 制作 Unbroken Frontier 模块

[独立创作、窗口截图与存档验收记录](verification.md) · [运行边界与测试入口](architecture.md)

从 [三份可运行模块和一个组合](example/) 开始。[雾谷灯莓](community/) 展示如何用专属作物串起两道生产、改变工时和替换视野。使用 Godot 4.7.2 打开本项目即可测试。下列文件均为 UTF-8 JSON，加载器只读取数据。

## 先跑一次

在仓库根目录用 PowerShell 7 执行。首次打开项目时先用 Godot 导入 godot/project.godot，或执行下列 import 命令。已经导入可跳过。

```powershell
$env:GODOT4 = 'D:/工具/Godot_v4.7.2-stable_win64_console.exe' # 换成自己的路径
& $env:GODOT4 --headless --editor --path godot --import
pwsh -NoProfile -File tools/check-mods.ps1 -Pack docs/creators/example
pwsh -NoProfile -File tools/check-mods.ps1 -Pack docs/creators/community -Production
pwsh -NoProfile -File tools/check-mods.ps1 -Pack docs/creators/delta -Production
pwsh -NoProfile -File tools/check-mods.ps1 -Pack docs/creators/identity -Identity
pwsh -NoProfile -File tools/check-mods.ps1 -Pack docs/creators/community -Window -PlayerFlow
pwsh -NoProfile -File docs/creators/scale.ps1
```

复制 example 到自己的目录，改完把 -Pack 换成新目录。检查器使用独立 Windows 用户数据目录，两次启动游戏，输出 create 和 reload 两行 [MOD_PASS] 才算成功。-Window 使用窗口模式。日志在打印的 .uf-tmp 子目录。通过测试不会安装到你的常用存档。

`-Window -PlayerFlow` 专用于雾谷灯莓。它会打开真实游戏窗口，自动探路、建造、采收、生产并重启读取，请让窗口独立运行几分钟。手动试玩时，短视野下先向出生点西南探路，在成熟树林附近建造木材仓库、食品储箱、暖棚催果房和灯莓蒸糕坊。采收金灯莓，等仓库收到至少 8 个后，依次右键两座工坊，各下单一次，检查食品储箱中的 2 份餐食。

`scale.ps1` 会在临时目录生成 32 个模块、512 道配方，检查载入、菜单和存档。遇到 `demo.mill.json: recipes[0].id` 时，打开该文件，检查第一条配方的 id。重复 id 时还会给出首次声明位置。修复后重跑同一命令。

## 文件契约

每个包目录只放一个 profile.json 和一到多个 `作者.模块.json`。profile 是测试用的启用表，值必须是布尔，文件名去掉 .json 后等于 id。新模块默认关闭。正式游玩只将模块文件复制到 `user://mods/`（Windows 源码版默认 `%APPDATA%\Godot\app_userdata\Unbroken Frontier\mods\`，不存在时创建），主菜单打开「MOD 管理」，勾选所需模块，应用到新档，新建殖民地。

| 字段 | 规则 |
| --- | --- |
| schema | 固定整数 1 |
| id | 形如 garden.flax 的两段标识，合计最多 48 字符。每段以小写英文字母开头，后跟小写字母、数字、下划线。uf.* 保留 |
| version | 正整数 1 到 2147483647。修改已发布规则后递增 |
| default_enabled | 第三方固定 false |
| provider | content 或 visibility |
| requires | 可选，对象，从依赖 id 映射到所需的精确版本。作者必须在组合中显式启用依赖 |
| plants / recipes | 可选，以下定义的数组 |
| items | 可选，仅 `content` 模块可用；声明新的独立物品 |
| work_time_factor | 可选，所有生产配方所需时间乘以此数。各模块相乘，单项和最终结果均在 0.25 到 4 之间 |
| visibility | 仅 visibility 模块使用，必填对象。shape 为 circle、diamond 或 square，radius 为可选整数 1 到 32 格，缺省沿用场景值 |

每个文件最多 65536 字节。额外字段会被拒绝。最多同时启用 32 个社区模块。依赖先于使用者，无依赖冲突时按 id 字典序。重复物种或配方、循环、版本冲突会阻止开局。

### 物品：改原版还是新增 MOD 物品？

- **改原版（开发者从源码启动）：**编辑 [`godot/data/builtin_items.json`](../../godot/data/builtin_items.json)。例如找到 `"id":"food.berry"`，把 `nutrition` 从 25 改为 31；完整退出游戏，再从 Godot 运行项目，新进程会读取该值。修改已导出的版本需要重新导出，不能把这个文件放进 `user://mods/` 来覆盖原版。
- **新增 MOD 物品：**从 [蜂蜜饼示例](standalone-items/README.md) 开始。在 `provider: "content"` 的包里添加 `items`，如 `{"id":"game.honeycake","name":"蜂蜜饼","nutrition":32}`。使用新的 `game.*` ID，名称为 1–48 字符的单行文本；`nutrition` 可省略，有值则必须是 1–100 的数。按上面的步骤安装、启用，并用新档测试。不能重声明原版物品或组合中他人的物品。

原版 `id` 是存档和配方的引用，请保持不变；`name` 是翻译键，只改中文显示请改 [翻译表](../../godot/localization/unbroken_frontier.csv) 的对应译文，不要改键。物品定义描述「它是什么」，不会自动设定产出、配方、搬运或仓储规则；例如新增蜂蜜饼还需要有配方或其他来源来产出它。

### 仓储变体

[原木专箱样例](storage/ISOLATED_VALIDATION.md)可以在新档用 JSON 添加一个现有木仓的变体。它沿用原造价、占地和容量，仅收选定的原木或木板；原版木仓的收纳能力不变。

### 野生动物

使用[创作者动物指南与 JSON 样例](animals/CREATOR_GUIDE.md)。动物使用独立内容包，只复用内置食草行为及预设配色，不支持脚本、任意素材、热启停或自定义繁殖参数。只安装不会启用；每个殖民地独立记录它的版本与内容。

### 植物

见 [garden.flax](example/garden.flax.json)。每项要求整数 id 3 到 16，与启用组合中其他物种不同。编号 3 到 15 沿用原有探索记忆；观察到编号 16 时使用扩展探索记录。必填 name（1 到 48 字）、color（#RRGGBB）、weight（0.01 到 1）。草地与森林中，野草 0.8、浆果 0.2 加各扩展权重后归一化。可选 max_biomass 6 到 100，默认 24。可选 regrow_rate 0.01 到 5，默认 0.25。采收产出 plant.material。

需要专属原料时给植物增加可选字段 `"harvest": "crop.flax"`。名称按模块 ID 的格式，以 crop. 开头，在组合内唯一。木仓和大仓会接收这种物品，显示该植物的名字，可以直接在配方中写 `"input":{"crop.flax":3}`。记得在工坊包的 requires 中引用植物模块。专属原料不会自动成为可食物品。缺省仍收获 plant.material。

### 工坊和生产链

见 [garden.mill](example/garden.mill.json)。一项生成一座可建造的木工坊变体和同 ID 配方。五个字段均必填。id 沿用模块命名规则，name 最多 12 字，seconds 为 0.1 到 3600 秒。input 和 output 均为单键物品对象，整数数量 1 到 60，输入输出必须不同。使用下列已有物品，将上一道产物用作下一道输入即可串联。生产仍需建造、供料和安排订单。

`plant.material`、`wood.log`、`wood.plank`、`food.berry`、`food.meal`、`ore.iron`、`ore.copper`、`metal.iron`。

工坊以配方 id 注册，数量受清单文件大小和启用模块数约束。建造菜单每页显示 24 项，用左右翻页按钮或上下方向键浏览。数字键始终对应分类开头的前九项。超过 32 条配方时，检查工具还会在开局和重载时核对每一页。

[潮汐竹](delta/) 用五个模块展示专属作物、扎竹场、竹板压坊、工时系数和菱形视野。单道或两道工序的组合可以在检查命令后追加 `-Production` 运行受控物流验证，配方按依赖顺序排列，第一道产出需要足够第二道单次投入。

生产验证使用预置建筑和受控工时。若首道原料来自所选植物，出生点附近需要一株可见、可达、成熟且足量的植株。工人会采收并搬运。其余首道原料由测试放在地面。若场景不满足此条件，请先查看 [MOD_PLANT] 和 [MOD_FAILED]，检查视野半径、种群权重、单株产量和工序用量。

游玩「雾谷灯莓」时，在 MOD 管理中关闭官方迷雾、勾选全部五个 mistvale 模块。新开局按 G 框选可见金灯莓，安排采集、搬运和生产。准备木仓、食物仓和功能建筑中的暖棚催果房、灯莓蒸糕坊。下达各一批订单，8 份金灯莓先制成 4 份浆果，再制成 2 份餐食。原版物品仍使用原版名称和图标。

### 三种视野配置

- 原版圆形视野使用 `{"uf.fog_of_war":true}`。
- 关闭迷雾使用 `{"uf.fog_of_war":false}`。当前驻留区块可见，未加载区块不会因此生成。
- 替换时关掉官方模块并选中一个提供者，例如 `{"uf.fog_of_war":false,"garden.scout":true}`。菱形使用横纵距离之和，方形使用两者最大值。替换模式仍有探索记忆。

## 兼容性

世界创建后锁定选择。安装或移除未选中的模块不会改变旧档。启用的社区模块按版本和内容摘要固定，缺包、同版本改内容或换了版本均需恢复原文件才能继续。修改作品前留存原文件，用新档试验。此版本只支持一个运行中的殖民地和声明式规则，没有通用脚本接口、局内热切换或自动存档迁移。

全组合最多 14 个自定义植物编号，不能把同一编号重用于另一种植物。`-Identity` 专用于 [双档测试包](identity/)，包含编号 15 和 3 的两种植物。测试在临时目录模拟缺少其中一包、恢复文件、倒序读取两个世界，核对存档哈希、已探索的植物记忆、仓库原料和再次采收结果。
