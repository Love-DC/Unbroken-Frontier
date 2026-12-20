# 用 JSON 创作野生动物

这个接口适用于带动物内容支持的源码版本，不代表已推送到手机或其他发行渠道。使用独立测试档尝试，避免替换常用存档依赖。通用目录与命名见[创作指南](../README.md)。

## 最小示例：田野食草动物

将下面内容保存为 UTF-8 的 `garden.field_grazer.json`。也可以直接下载[示例 JSON](garden.field_grazer.json)；文件名去掉扩展名后必须等于清单 `id`。此切片是**动物专用的内容包**，不要混入植物、配方、视野或工时字段；其他现有扩展仍可用各自的包启用。

```json
{
  "schema": 1,
  "id": "garden.field_grazer",
  "version": 1,
  "provider": "content",
  "default_enabled": false,
  "animals": [
    {
      "key": "garden.field_grazer",
      "species_id": 2,
      "name": "Field grazer",
      "template": "wild_herbivore",
      "appearance": "coat.teal"
    }
  ]
}
```

- **身份不是显示名。** `key` 是稳定的两段命名键，例如 `garden.field_grazer`。`name` 是显示名称，最多 48 字，不含控制字符或首尾空白。保留 `uf.*` 给内置内容。改名字仍会改变模块内容摘要。
- **数字不自动分配。** `species_id` 是显式整数。加载器按探索记录能表示的范围校验：`0` 表示空，`1` 保留给原生动物，示例使用 `2`，`16` 及以上不能使用。不要把 `2–15` 的表示范围理解为每个编号都已有玩法验收或已逐个完成玩法验收。一次启用的包不能重复 `key` 或 `species_id`；报错会指出冲突的清单及位置。改变启用顺序不会重排编号。发布后不要把旧编号或旧键改派给别的物种。
- **只能复用现有行为。** 唯一行为模板是 `wild_herbivore`；外观目前只能选 `coat.ochre` 或 `coat.teal`。它们复用原有轮廓与预设配色，不是纹理路径。不能加入脚本、行为事件、任意纹理或更改配对/怀孕周期。

- **可选成龄年龄。** 在单条动物记录内写 `"mature_age_seconds": 180`，表示幼兽累积 180 个游戏世界秒才算成年；允许 60–600 的整数。不填则跟原生食草动物一样，在 90 世界秒成年。该门槛用于配对和已有狩猎指令的成年检查；狩猎仍须配置掉落，并满足可见、可达等既有条件。自然生成的个体按种子在各自的成年门槛以下取得初始年龄，仍以幼年生成；进食速度和繁殖周期不变。如修改已发布包，请发新版本并用新殖民地验证，旧档仍要求原始清单。

## 安装、启用和取消

1. 将清单放到独立测试档的 `user://mods/`，不复制到正式常用档。打开游戏的「MOD 管理」，勾选 `garden.field_grazer`，选择「应用到新档」，再在殖民地列表点「新建殖民地」。
2. 在当前视野内寻找自然生成的动物。模板仍受正常生态、地形和区块容量限制；仅安装包不会自动启用，镜头移动也不会照亮未被观察的区域。验证版本在正常开局视野内看到第二物种，并用同一档的独立重开保留了原个体。
3. 若新的殖民地不想带这个物种，取消勾选、应用到新档，再新建。**不要尝试在运行中的世界热切换**；它不支持把动物从旧档移除或让旧档随新档选择变更。

## 已保存的世界要求原包

用测试版保存、关掉进程，再从正式菜单「继续殖民地」。已启用的包会跟随世界锁定模块 ID、精确版本及内容摘要。安装新包不会改变既有存档，原生存档也不会自动引入新物种。

遇到缺包、安装版本与存档不匹配、或同版本但内容不符，找回该存档当时使用的**原始清单文件**，以原文件名放回 `user://mods/`，然后重试。不要只把新文件的 `version` 改回旧数字，也不要改世界文件中的编号或摘要来跳过检查。保留旧包，新版用新档试验；此切片不转换已保存的物种身份。

## 维护者验证入口

- 样例包文件：`docs/creators/animals/garden.field_grazer.json`。
- 实窗驱动：`godot/scripts/dev/test_creator_animals_window.gd`。在独立用户目录安装示例，`XDG_DATA_HOME` 必须是名为 `uf-creator-animals-*` 的独立目录，`UF_FAUNA_PUBLIC_PROFILE` 必须是该进程实际的 `user://`。Godot 4.7.2 Linux X11 使用 `--create`，退出后另进程 `--reload`；`--reject` 使用同一隔离档，检查缺包、错版、摘要变化和脚本字段均被拒，随后还原原包。
- 原生对照：`godot/scripts/dev/test_creator_animals_native_window.gd`。换一个从未使用的测试目录，安装但不勾选示例，再验证原生开局与保存。
示例命令从仓库根目录执行，假定已通过 Godot 4.7.2 导入项目并安装示例；前三条共享同一个隔离档：

```bash
export XDG_DATA_HOME="$(mktemp -d /tmp/uf-creator-animals-XXXXXX)"
export UF_FAUNA_PUBLIC_PROFILE="$XDG_DATA_HOME/godot/app_userdata/Unbroken Frontier"
mkdir -p "$UF_FAUNA_PUBLIC_PROFILE/mods"
cp docs/creators/animals/garden.field_grazer.json "$UF_FAUNA_PUBLIC_PROFILE/mods/"
godot --path godot --rendering-method gl_compatibility --resolution 1280x720 --script res://scripts/dev/test_creator_animals_window.gd -- --create
godot --path godot --rendering-method gl_compatibility --resolution 1280x720 --script res://scripts/dev/test_creator_animals_window.gd -- --reload
godot --headless --path godot --script res://scripts/dev/test_creator_animals_window.gd -- --reject
```

这些是显式启动的 Linux 实窗／无头回归，不是默认启用的 CI 工作流。图块差异是预设配色，不表示有正式新美术或游戏场景内的姓名标签。

## 可选狩猎掉落和营养

[garden.orchard_grazer.json](garden.orchard_grazer.json) 是独立示例。用唯一的 `game.*` 物品 ID 声明 `drop`，并填写物品名 `name` 和每只动物的掉落数量 `count`。成年动物才能按原版的单人右键狩猎流程产出这份物品；没有 drop 的 MOD 动物维持原来的观察行为。

- 只有明确在 drop 中填写 `nutrition`（1–100）才把该掉落加入既有食物资料，例如果园食草动物的掉落。它按同一套饥饿、路线和库存规则被居民食用，不自动生成菜谱。
- 不填营养的掉落只是材料，可正常拾取，配方可以引用其物品 ID。原版 `food.raw_meat` 不能被 MOD 重新声明，仍不能直接吃。
- 不要复用另一动物的掉落 ID；活动包之间的重复会被拒绝。上述配置随动物包版本和内容摘要一起锁定。
