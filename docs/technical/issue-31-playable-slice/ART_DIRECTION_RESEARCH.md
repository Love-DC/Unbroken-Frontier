# Unbroken Frontier — 跨类型美术参考研究与方向提案

**状态：** GPT 研究提案，等待产品负责人确认。  
**研究基线：** `main @ b9e5024c12745b58ea007113735a05c46257d387`（2026-12-07 核对）。
**视觉路线决策来源：** [Issue #31 最新用户决定（继续 2D）](https://github.com/Love-DC/Unbroken-Frontier/issues/31#issuecomment-7460565522)。  
**入口：** [Issue #31 — 第一段可玩内容与美术方向](https://github.com/Love-DC/Unbroken-Frontier/issues/31)

> 本文建立统一的美术方向，不是素材包，也不授权批量替换资产。引用的游戏图片仅用于风格研究，不是可直接使用的生产素材。

---

## 1. 结论先行

### 推荐的美术概念：风格化绘画自然主义

暂定英文描述：**Painterly Stylized Naturalism**。  
氛围主题暂定：**暮色边疆 / A Frontier at Dusk**。

它不是写实模拟，也不是像素风、低多边形风或简单的卡通平涂。目标是让世界拥有自然材料的可信度、绘本/插画的艺术控制力，以及游戏视角下足够明确的轮廓与信息层级。

核心感受：

- **自然、有生命力：** 森林、草地、石地、水岸和不同区域不能只是换色地块；它们需要有独立的形态、材质和生态特征。
- **温暖但不安全：** 营地可以有木材、灯火、炊烟和生活痕迹；离开营地后，世界逐渐变得辽阔、安静、陌生。
- **黄昏是氛围特色，不是橙色滤镜：** 夕阳暖光、冷色环境阴影、营地局部暖光形成关系；清晨、阴雨、深夜和腐化区域必须有各自的色彩表达。
- **近看精致，远看清楚：** 近距离有笔触、材质和细节；正常经营视角能读懂殖民者、资源和建筑；远距离仍能看出地形、林地、殖民地和危险区域的大形状。

本项目当前已确认采用 **2D 正交俯视**。本研究只比较 2D 内部的绘画方式、形状语言、材质细节和信息层级，不重新比较 2D 与 2.5D。

---

## 2. 跨类型优秀作品研究

这里不按玩法类型筛选，而是按它们能教给我们的美术能力筛选。

### A. The Wild at Heart — 自然环境的插画质感

**研究价值：高，作为环境风格的主要参考。**

开发团队在访谈中明确提到，作品追求类似儿童绘本的插画风格，参考了《Where the Wild Things Are》、吉卜力和 Cartoon Saloon；他们希望画面有大量细节与纹理，同时不同区域仍像自然连续的生态环境。<https://80.lv/articles/story-and-development-of-the-wild-at-heart>

对本项目可借鉴：
- 植被和地面不是规则几何贴图，而是有自然轮廓、层次和材质的绘画对象。
- 不同生态区通过植物形态、地表颜色、密度和气候表达差异。
- 细节服务于“这里有生命”的感觉，而不是平均铺满噪声。

不照搬：它的童话感和角色比例不应成为殖民者设计标准；我们需要更可信的劳动者、建筑与资源辨识度。

参考画面：[The Wild at Heart 环境截图](https://cdn.80.lv/api/upload/content/85/images/6153f98785974/widen_920x0.jpg)

### B. Ori and the Will of the Wisps — 环境层次与光线引导

**研究价值：高，作为自然氛围、层次和光影的主要参考。**

Moon Studios 的美术人员在访谈中谈到，他们会拆解前作的色彩、形状语言、环境叙事、玩法可读性和构图；同时重视宏观世界与微观细节之间的尺度关系。<https://www.cgmagonline.com/interviews/blending-art-and-music-with-ori-and-the-will-of-the-wisps/>

对本项目可借鉴：
- 前景、中景、远景承担不同工作：前景塑造环境包围感，中景承载经营行为，远景提供世界规模。
- 亮度与色相引导注意力，让小型角色和重要资源不会淹没在繁茂环境中。
- 光束、雾气、潮湿反光和局部发光物体可以塑造区域情绪。

不照搬：Ori 是横版关卡构图，不能照搬其遮挡方式和场景密度；殖民地经营视角必须优先保证地图信息可读。

参考画面：[Ori 官方截图与媒体库](https://www.orithegame.com/media/) · [环境概念画](https://mir-s3-cdn-cf.behance.net/project_modules/1400/566974115597195.6051952c751c9.jpg)

### C. Firewatch — 色彩设计与黄昏气氛

**研究价值：高，作为光照和时间氛围的主要参考。**

《Firewatch》的视觉起点来自 Olly Moss 的一张绘画，并借鉴了美国国家公园海报的色彩和图形语言。制作团队解释过，他们并非单纯追求“像一幅油画”，而是追求不同环境、不同时间段独特且有感染力的色彩关系。<https://projectfirewatch.com/info/firewatch/> · <https://www.gadgets360.com/games/features/behind-the-scenes-with-firewatch-the-most-anticipated-game-of-2016-795129>

对本项目可借鉴：
- 黄昏时的暖色主光与冷色远景，能形成强烈的空间和情绪层次。
- 不同时间和环境应有自己的主色关系，而不是全局套一层暖色。
- 大形状、远景渐变和清楚的树木剪影，即使细节不多也能形成记忆点。

不照搬：Firewatch 的第一人称视角与海报式大色块不适合直接转成地面 Tile；更适合指导整体配色、远景和时间氛围。

参考画面：[Firewatch 森林黄昏截图](https://cdn.mos.cms.futurecdn.net/398b4d36fb529d5ab0780d2ab2893969.png)

### D. DREDGE — 环境氛围、轮廓与“安全边界之外”的情绪

**研究价值：中高，只借鉴氛围、色彩和危险区域表达；不作为本项目的渲染路线参考。**

Black Salt Games 的美术人员解释，作品的阴郁、孤立感从早期场景探索中就已确立；环境中看不清的深处、有限的视野和未知空间共同制造紧张感。Unity 的制作访谈也专门讨论了其 3D 资产、水面表现和“cozy horror”氛围。<https://play.google.com/store/apps/editorial?hl=en-US&id=mc_games_editorialevergreen_indie_interview_black_salt_games_fcp> · <https://activation.unity3d.com/resources/crafting-dredge-cozy-atmospheric-horror>

对本项目可借鉴：
- 以环境状态表达危险，而不是只在 HUD 上显示威胁数值。
- 通过远景遮蔽、雾、光线衰减和局部光源，制造未知区域的吸引力。
- 用明暗关系、轮廓、雾气和局部灯光提示空间层次；这些视觉原则可以在当前 2D 管线中通过绘制和 2D 光照实现。

不照搬：DREDGE 的低饱和恐怖氛围不能覆盖整个游戏；殖民地日常需要更丰富、更有生机的色彩。

参考画面：[DREDGE 黄昏海岸截图](https://www.gamesrig.com/img/screenshots/dredge-0604232014151.jpg)

### E. Spiritfarer — 手绘角色与生活温度

**研究价值：中高，作为角色、建筑细节和生活氛围的参考。**

《Spiritfarer》在 2021 Canadian Game Awards 获得最佳艺术指导、最佳配乐和最佳独立游戏奖项。它说明手绘表现、角色设计、环境和声音可以共同塑造情绪，而不是只靠贴图细节。<https://www.cgameawards.ca/canadian-game-awards-spotlight-interview-with-spiritfarers-nicolas-guerin.html>

对本项目可借鉴：
- 角色应该有个性和生活痕迹，而不仅是可区分的棋子。
- 建筑需要有材料、使用痕迹和可读的功能细节。
- 生活场景的情绪来自角色、环境、动画和声音之间的一致性。

不照搬：它的卡通比例和温柔气质过于鲜明，不能直接作为整个殖民地世界的风格模板。

参考画面：[Spiritfarer 游戏画面](https://kotaku.com/app/uploads/2020/08/ni76hoyznoem1kbd3jdx-1200x675.jpg)

### F. Sable — 强烈的视觉识别和世界轮廓

**研究价值：中，作为形状语言和远景构图的参考。**

《Sable》的创意总监谈到作品需要在宏大、氛围化的时刻之间穿插轻松内容，避免整个世界只有一种情绪；作品的视觉灵感也包括 Moebius、宫崎骏和建筑设计。<https://www.wired.com/story/sable-game-interview-shedworks-creative-director/>

对本项目可借鉴：
- 地貌、建筑和树冠应有清晰的大轮廓，形成区域识别。
- 视觉风格应具有可辨认的统一语言，而不是每个素材各自漂亮。
- 大世界需要留白和视觉节奏，不能把所有地块都塞满细节。

不照搬：Sable 的大面积留白和极简纹理可能让殖民地经营场景显得过空。

参考画面：[Sable 游戏画面](https://www.gamespark.jp/imgs/p/vfrvPUfFBDEEkDjVvIkR5MMLlgcGBQQDAgEA/493317.png)

### G. GRIS — 色彩作为情绪结构

**研究价值：中，作为区域色彩与氛围变化的参考。**

创意总监 Conrad Roset 解释过，《GRIS》的色彩从设计早期就参与表达情绪，并且有意保持整套色彩的饱和度规则，使不同颜色能在同一个视觉系统中共存。<https://www.devuego.es/blog/2019/03/07/texto-entrevista-a-conrad-roset-director-creativo-de-gris/>

对本项目可借鉴：
- 区域和时间段可以有各自的颜色主题，但整体饱和度和明度规则必须统一。
- 腐化区域应有独立色彩语言，同时仍属于同一个世界。
- 氛围变化应是有设计的色彩关系，而不是随机调色。

不照搬：GRIS 的大量留白、极简角色和情绪化单色章节不能直接满足持续经营地图的信息需求。

参考画面：[GRIS 环境画面](https://miro.medium.com/v2/resize%3Afit%3A1400/1%2AUzZaUGiQEp3ulNEFCp_LNA.png)

### H. Tunic — 小比例角色与环境形状的关系

**研究价值：中，作为角色轮廓、环境分层和可读性的补充参考。**

《Tunic》的环境使用明确的体积、平台层次和色彩分区。它可用于研究如何在小角色与较大环境之间保持空间阅读，但其斜视/等距式构图不应自动成为本项目的投影方向。

参考画面：[Tunic 场景与构图分析](https://www.rajakabierski.com/blog/tunic)

---

## 3. RimWorld 美化 Mod：研究成熟的“整体升级”方法

跨类型作品负责提供美术上限和视觉语言；RimWorld 美化 Mod 则负责回答一个更贴近本项目的问题：**如何在大量地形、建筑、植物、物品和人物资产中维持统一风格，同时不破坏经营视角的可读性。**

### Vanilla Textures Expanded

这项研究的核心不只是单张贴图更精细，而是覆盖建筑、植物、动物、装备和资源等大量类别，并使用统一的制作方法与视觉规范。公开资料列出 450 多张重绘贴图，以矢量方式制作并导出为原版两倍尺寸。<https://rimworldbase.com/vanilla-textures-expanded-mod/>

**对本项目的启示：** 先有风格规范和资产契约，再批量生产；不能每次生成一张图、每张图重新猜风格。

### ReGrowth 2

它的目标是让不同生态区更自然、更有氛围，同时扩充植物、重绘原有植物、地形和动物；它强调在保留 RimWorld 原有视觉感受的基础上形成整体一致性。<https://steamcommunity.com/workshop/filedetails/?id=2260097569>

**对本项目的启示：** 生物群落应当被视为一个整体艺术系统，而不是单独制作几棵漂亮的树。

### Majestic Foliage Framework

它不仅替换树木图片，还调整植被尺寸、绘制层级和透明/遮挡表现，让高大的树木能与建筑、岩石和殖民者形成合理的视觉关系。<https://steamcommunity.com/workshop/filedetails/?id=2899647123>

**对本项目的启示：** 植被美术必须包含遮挡、透明、大小差异、成长阶段和鼠标交互时的可见性规则；否则漂亮素材进游戏后仍可能挡住玩家。

### Clean Textures

它曾以 220 多张细节增强贴图获得大量订阅，卖点是让环境更干净、更丰富，同时保持原版氛围。当前 Workshop 页面显示该 Mod 已被社区移除并标记为不兼容，因此这里只研究其视觉呈现和社区反响，不建议将其作为当前生产依赖。<https://steamcommunity.com/sharedfiles/filedetails/?id=2865361569>

---

## 4. 三条候选 2D 视觉语言比较

下列路线都遵循已经确认的 2D 正交俯视与现有方格交互。比较的是绘画语言，不是投影或引擎技术路线。

| 路线 | 视觉语言 | 优势 | 主要风险 | 判断 |
|---|---|---|---|---|
| A. 风格化绘画自然主义 | 自然主义形体、手绘笔触、有控制的材质细节；环境可信但不追求照片级细节 | 森林、地表、建筑与资源有丰富材料感；兼顾氛围和轮廓可读性 | 容易塞入过多细节，必须控制笔触密度并做好远景简化 | 首选生产候选 |
| B. 绘本式手绘插画 | 柔和形状、明显笔刷边缘、概括性色块和温暖生活氛围 | 识别度高、亲和力强，适合表现殖民者日常与自然环境 | 轮廓过软、对比不足时，资源与交互状态容易被环境吞没 | 局部风格参考 |
| C. 图形化风格写实 | 清楚的大形状、材质分区、克制轮廓线和较少纹理噪声 | 远景和经营信息容易保持清晰；生产约束与资产一致性容易管理 | 过度几何化会显得塑料或缺少自然生命感 | 可读性补充 |

### 推荐判断（GPT 提案，尚非新的用户确认决策）

建议以 **A：风格化绘画自然主义** 作为首批资产的主候选，吸收 B 的自然笔触与生活温度、吸收 C 的轮廓和信息层级规则。

这不是把每个物体画得更复杂，而是让每种材料都有可信的视觉特征：草地不是噪点，树叶不是一团绿色，木材不是棕色色块，建筑也不是贴在地上的图标。近景保留笔触，常用经营视角优先保留轮廓，远景按区域大形状简化。

先用 Issue #56 的殖民者、地面物品和有限森林样例验证这种语言能否在真实游戏视角下成立；不在试片通过前扩展成整套美术包。

## 5. 建议形成的统一视觉规范

### 色彩与光照

- **黄昏营地：** 温暖的金色/琥珀色主光，环境阴影偏蓝灰或青灰；木材、窗户、火光形成局部温暖区域。
- **晴天自然区：** 绿色不能只有一种饱和度；通过树冠、草地、地表和远景层次区分空间。
- **阴雨与清晨：** 降低对比度，增加湿润反光、雾和冷色环境光，但不牺牲资源、建筑和殖民者轮廓。
- **夜晚：** 环境整体压暗，但关键可交互对象仍能识别；营地灯光成为明确的视觉锚点。
- **腐化：** 使用冷紫、病态灰绿和侵蚀后的土壤/植物形态；不能只是给普通地形整体加紫色滤镜。腐化的视觉必须表现土地失去正常生态活力这一已确认规则。

### 形状与材质

- 树木要有冠层轮廓、树干结构、年龄/大小变化，并且有清晰的遮挡规则。
- 草地、泥土、石地、水岸要依靠材质、边缘和细节密度区分，而不只是不同纯色格子。
- 建筑要看得出木头、石头、金属等材料差别，并能区分蓝图、施工和完工状态。
- 地面物品要有独立、清楚的物品形状；数量和状态不能只靠贴图猜测。
- 殖民者必须在中远距离仍能识别；动作、朝向、服装和工作状态优先于脸部微细节。

### 三档缩放标准

| 视距 | 玩家应该看清什么 |
|---|---|
| 近景 | 材质、树木结构、人物动作、物品形状、建筑细节 |
| 常用经营视角 | 殖民者是谁、在做什么；哪里有资源；建筑是否完成；区域边界在哪里 |
| 远景 | 森林、草原、水域、殖民地、腐化区的整体形状和空间关系 |

远景不应该继续堆微小纹理；需要通过大形状、明暗分区和区域配色维持可读性。

---

## 6. 生产方式：先验证真实游戏资产，再按类别扩展

不采用“生成若干好看的图片后直接打包进游戏”的方式。每个资产都必须有明确用途、独立边界、稳定 pivot/基准点和可重复使用的导入规格。

建议顺序：

1. **统一视觉语言。** 以风格化绘画自然主义作为首选候选，通过少量样例确认笔触、轮廓、颜色关系和细节密度；不把候选风格写成用户已确认决定。
2. **执行当前首批试片（Issue #56）。** 优先制作一名殖民者的基础动作和三种地面物品图标；用成熟树、树桩和灌木样例验证层级、遮挡与可见性。复用现有地形图集和建筑，不在这一步重绘全套环境。
3. **真实场景验收。** 在正式 colony_world 场景的近/常用/远缩放下检查角色、物品、树木、建筑和战争迷雾；据此修订源分辨率、过滤、pivot 与尺寸。
4. **通过后扩展资产类别。** 逐步补齐森林生态组，再处理地形过渡、矿物、建筑与 UI。每次只扩展一个类别，避免风格漂移。
5. **维护资产契约。** 将源文件、帧尺寸、世界尺寸、pivot、透明安全边、过滤/导入设置和场景验证截图一并纳入版本控制。

首批试片用于验证风格和可用性，不代表授权一次性生产完整资产库。

### 评估标准

- 常用经营缩放下，角色、资源与建筑状态一眼可辨；
- 材质有区别，但不过度依赖细碎纹理；
- 资产在地面、森林和腐化背景上都能辨识；
- 透明边界、pivot 和动画帧稳定，缩放时不抖动；
- 能融入当前 16-world-unit 格子、Camera2D、TileMapLayer 和现有遮挡规则；
- 继续遵循战争迷雾与可见性约束；
- 制作成本适合独立项目，可以按类别稳定扩展。

## 7. 当前不做的事

- 当前不启动 2.5D/3D 迁移；只有未来玩家反馈或实际体验明确暴露 2D 表现瓶颈时，才重新评估。
- 不改主线地图投影、网格坐标、寻路或存档。
- 不批量替换现有美术资源。
- 不再提供未经确认的一整包素材。
- 不把上述游戏截图或 Mod 资源直接用作生产资产。
- 不为了追求画面堆砌高密度细节、全局后处理或昂贵实时光照。

---

## 8. 参考资料索引

### 游戏与艺术指导
- [The Wild at Heart — 80 Level 制作访谈](https://80.lv/articles/story-and-development-of-the-wild-at-heart)
- [Ori and the Will of the Wisps — Moon Studios 美术访谈](https://www.cgmagonline.com/interviews/blending-art-and-music-with-ori-and-the-will-of-the-wisps/)
- [Ori 官方媒体截图库](https://www.orithegame.com/media/)
- [Firewatch — 项目介绍与视觉起源](https://projectfirewatch.com/info/firewatch/)
- [Firewatch — Campo Santo 美术与色彩访谈](https://www.gadgets360.com/games/features/behind-the-scenes-with-firewatch-the-most-anticipated-game-of-2016-795129)
- [DREDGE — Unity 对 3D 资产和氛围的访谈](https://activation.unity3d.com/resources/crafting-dredge-cozy-atmospheric-horror)
- [DREDGE — Black Salt Games 美术人员访谈](https://play.google.com/store/apps/editorial?hl=en-US&id=mc_games_editorialevergreen_indie_interview_black_salt_games_fcp)
- [Spiritfarer — Creative Director 访谈](https://www.cgameawards.ca/canadian-game-awards-spotlight-interview-with-spiritfarers-nicolas-guerin.html)
- [Sable — WIRED 创意总监访谈](https://www.wired.com/story/sable-game-interview-shedworks-creative-director/)
- [GRIS — 创意总监访谈](https://www.devuego.es/blog/2019/03/07/texto-entrevista-a-conrad-roset-director-creativo-de-gris/)
- [Tunic — 环境与构图分析](https://www.rajakabierski.com/blog/tunic)

### RimWorld 美化 Mod
- [Vanilla Textures Expanded](https://steamcommunity.com/sharedfiles/filedetails/?id=2016436324)
- [ReGrowth 2](https://steamcommunity.com/workshop/filedetails/?id=2260097569)
- [Majestic Foliage Framework](https://steamcommunity.com/sharedfiles/filedetails/?id=2899647123)
- [Clean Textures](https://steamcommunity.com/sharedfiles/filedetails/?id=2865361569)（仅研究历史视觉方案；当前页面标记为已移除/不兼容）

---

**提案状态：视觉语言建议，待产品负责人决定是否采用。** 项目当前 2D 正交俯视路线已确认；本文不提议当前迁移 2.5D。
