# 数据挖掘与副本地图拼接规范 (`docs/datamining-and-maps.md`)

> 适用场景：新增副本路线、补充《无限》原创地图/首领/稀有数据，或校准副本地图坐标时阅读。

## 1. 为什么《无限》副本需要自定义拼接地图？

* 在客户端构建 `1.60.1.71346` 中，`UiMap.db2` **不包含任何地下城或团本条目**（仅含 `947` 艾泽拉斯、经典野外区域 `1411..1461` 及《无限》新增野外图 `2482..2665`）。
* 玩家在副本内按 `M` 打开 `WorldMapFrame` 时，`C_Map.GetBestMapForUnit("player")` 为 `nil`，大地图默认回退显示 `mapID = 947`（艾泽拉斯世界全图）。
* **解决方案**：客户端底层 CASC 资源包中完整保留了官方手绘副本地图与小地图俯视切片，无需携带任何外部图片文件，直接在 `HunterCoop/RouteTracker.lua` 的 `HunterCoopDungeonMapBoard` 上通过数值 `FileDataID`（`Texture:SetTexture(fileDataID)`）无缝拼接渲染，并在玩家点击右上角 `[切换世界地图]` 时彻底隐藏副本底图与标点（绝不在世界图海面上残留圆标）。

## 2. 两种副本地图切片规格

在 `HunterCoop/CoopData.lua` 的 `dungeon.floors` 中支持两种标准网格：

1. **`grid = "4x3"`（经典副本暴雪手绘羊皮卷）**
   * 对应 CASC 路径 `interface/worldmap/<dungeon>/<dungeon><floor>_1.blp` .. `_12.blp`（共 12 张 `256×256` 贴图，按行优先 `1..12` 排列；注意从文件名列表提取时区分字典序 `_1, _10, _11, _12, _2.._9` 与数值序 `1..12`）。
   * 有效画面像素为 **`1002 × 668`**：第 1~3 列各占 `256/1002` 宽，第 4 列占 `234/1002` 宽且 `SetTexCoord(0, 234/256, ...)`；第 1~2 行各占 `256/668` 高，第 3 行占 `156/668` 高且 `SetTexCoord(..., 0, 156/256)`。
   * **特例提醒**：血色修道院必须选用经典四翼路径 `interface/worldmap/scarletmonasteryold/`（`5333983..5334053`），不可用合翼重制后的 `scarletmonastery/`。沉没的神庙经典路径是 `interface/worldmap/thetempleofatalhakkar/`。祖尔法拉克切片文件名无层号，形如 `zulfarrak1.blp` .. `zulfarrak12.blp`。

2. **`grid = "3x2"`（《无限》原创副本俯视地形图）**
   * 对应 CASC 路径 `world/minimaps/<instanceID>/map<X>_<Y>.blp`（6 张贴图拼成 3×2；`1.60.1.71346` 实测为 `512×512`，宽高比仍是 `1.5:1`，与 `1002 × 668` 一致，由画布拉伸铺满）。
   * **选片校验**：`world/minimaps/<id>/` 外围常有一圈纯灰/纯黑填充空瓦片；选定 `3×2` 坐标前，务必抽样检查瓦片像素极差（如 Python Pillow `im.getextrema()`），确保选中的是非纯色真实地形区。

## 3. `1.60.1.71346` 权威数据查询接口 (`wago.tools`)

扩充新副本或新区域时，直接查询与当前客户端一致的 `1.60.1.71346` 构建版本，切勿凭记忆猜测 ID 或译名：

* **全地图与副本 `instanceID` (`Map.db2`)**：
  `https://wago.tools/db2/Map/csv?build=1.60.1.71346`
* **官方简体中文副本名与等级索引 (`LFGDungeons.db2` + `ContentTuning.db2`)**：
  * `https://wago.tools/db2/LFGDungeons/csv?build=1.60.1.71346&locale=zhCN`
  * `https://wago.tools/db2/ContentTuning/csv?build=1.60.1.71346`（对应 `MinLevelSquish` 字段即为副本准入/怪物基准等级）
* **官方简体中文首领名与顺序 (`DungeonEncounter.db2`)**：
  `https://wago.tools/db2/DungeonEncounter/csv?build=1.60.1.71346&locale=zhCN`
* **搜索与预览 CASC 贴图文件**：
  * 搜索文件 ID：`https://wago.tools/api/files?search=minimaps%2F2970&version=1.60.1.71346`
  * 读取贴图字节：`https://wago.tools/api/casc/<fileDataID>?version=1.60.1.71346`（注意并发请求控制在 `<= 3` 线程并设置超时重试，避免触发限流）。
