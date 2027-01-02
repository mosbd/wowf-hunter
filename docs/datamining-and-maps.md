# 数据挖掘与副本地图拼接规范 (`docs/datamining-and-maps.md`)

> 适用：新增副本路线、补充《无限》原创地图/首领/稀有数据，或校准副本地图坐标。

## 1. 副本为何要自定义拼接地图

* Build `1.60.1.71346` 的 `UiMap.db2` **不含地下城或团本**（仅 `947` 艾泽拉斯、经典野外 `1411..1461`、《无限》新野外 `2482..2665`）。
* 副本内按 `M` 时 `C_Map.GetBestMapForUnit("player")` 为 `nil`，大地图回退 `mapID = 947`。
* CASC 仍保留官方手绘副本地图与小地图切片。`HunterCoop/RouteTracker.lua` 的 `HunterCoopDungeonMapBoard` 用 `Texture:SetTexture(fileDataID)` 拼接；点 `[切换世界地图]` 时隐藏副本底图与标点。

## 2. 两种切片规格

`HunterCoop/CoopData.lua` 的 `dungeon.floors` 支持：

1. **`grid = "4x3"`**（经典手绘羊皮卷）
   * CASC：`interface/worldmap/<dungeon>/<dungeon><floor>_1.blp` .. `_12.blp`（12 张 `256×256`，行优先 `1..12`；文件名列表是字典序 `_1, _10, _11, _12, _2.._9`）。
   * 有效画面 **`1002 × 668`**：第 1~3 列各 `256/1002`，第 4 列 `234/1002` 且 `SetTexCoord(0, 234/256, ...)`；第 1~2 行各 `256/668`，第 3 行 `156/668` 且 `SetTexCoord(..., 0, 156/256)`。
   * 血色修道院用 `interface/worldmap/scarletmonasteryold/`（`5333983..5334053`）。沉没的神庙用 `interface/worldmap/thetempleofatalhakkar/`。祖尔法拉克文件名无层号：`zulfarrak1.blp` .. `zulfarrak12.blp`。

2. **`grid = "3x2"`**（《无限》原创俯视地形）
   * CASC：`world/minimaps/<instanceID>/map<X>_<Y>.blp`（6 张；`1.60.1.71346` 实测 `512×512`，宽高比 `1.5:1`，画布拉伸铺满）。
   * 外围常有纯灰/纯黑空瓦片；选定坐标前用像素极差（如 Pillow `im.getextrema()`）确认是真实地形。

## 3. `1.60.1.71346` 权威数据查询 (`wago.tools`)

扩充副本或区域时查询当前构建，禁止凭记忆猜 ID 或译名：

* `Map.db2`：`https://wago.tools/db2/Map/csv?build=1.60.1.71346`
* `LFGDungeons.db2`：`https://wago.tools/db2/LFGDungeons/csv?build=1.60.1.71346&locale=zhCN`
* `ContentTuning.db2`：`https://wago.tools/db2/ContentTuning/csv?build=1.60.1.71346`（`MinLevelSquish` 为准入/怪物基准等级）
* `DungeonEncounter.db2`：`https://wago.tools/db2/DungeonEncounter/csv?build=1.60.1.71346&locale=zhCN`
* `UiMap.db2`：`https://wago.tools/db2/UiMap/csv?build=1.60.1.71346&locale=zhCN`
* `AreaPOI.db2`：`https://wago.tools/db2/AreaPOI/csv?build=1.60.1.71346&locale=zhCN`
* 搜 FileDataID：`https://wago.tools/api/files?search=minimaps%2F2970&version=1.60.1.71346`
* 读贴图：`https://wago.tools/api/casc/<fileDataID>?version=1.60.1.71346`（并发 `<= 3`，超时重试）
