# 功能矩阵与后续开发路线图 (`docs/roadmap.md`)

> 元数据见 [knowledge-manifest.json](knowledge-manifest.json)。`last_verified` 超过 180 天会被校验拦截；涉及游戏数据库的结论必须重新查询后才能续期。

> 适用：规划下一阶段、扩充野外区域与猎人工具。

## 1. 当前基线

* **SuiteShell**：`WowfHunterFrame` 四页签 + `/wh debug` 隔离调试台。
* **`RareHunter` v0.9.0**：43 张经典野外图稀有/名宠、100 码雷达、3D 导航。
* **`HunterCoop` v0.6.2**：任务对齐五视图；13–60 级 30 本全覆盖；战术坞与分装。分装只按猎人有效属性比较，纯法系/治疗武器与护甲记 0 分，不提示 `[有提升!]`。`C_Item.GetItemStats` 的暴击/命中按 1.60.1 rating 计分（1% 暴击 = 14 rating = 14 分，1% 命中 = 10 rating = 12 分），不再把 rating 当成百分比放大。
* **`GoblinFlip` v0.5.5**：大批量低于卖店价的货分多趟取信再卖时，卖店队列不再在第一包卖空后立刻丢掉。`安全买 1 件` 每成功 `PlaceBid` 一次就把 `vendorQueue[itemID].remainingQty` 加 1；卖出时按该格实际 `stackCount` 扣减。`remainingQty > 0` 时即使背包暂时为 0 也保留条目（仍受 24 小时 TTL）。原生拍卖行买入没有该计数时，卖空后进入 120 秒滑动宽限 `graceUntil`；2 分钟内再取一包卖掉会刷新宽限。宽限到期且背包仍为 0 才剔除。背包没有可卖格子时浮窗仍隐藏。`清` 与 `/gf vqueue clear` 立即清空。不可堆叠 `[卖店]` 增加固定位置 `安全买 1 件`：每次硬件点击最多 `PlaceBid` 当前 `ItemSearchResults` 里最便宜的 1 条合格挂单，价格不低于卖店价、利润不足、现金不够或超过单笔上限时立刻锁按钮；`下一件` 跳到下一条 `[卖店]`，买下后写入 `vendorQueue`。`/gf minprofit` / `/gf minunit` 接受 `0.5` 这类小数银，且 `minProfit` 与 `minProfitCopper` 保持同步。硬通货精扫 + `SendBrowseQuery` 全服实时扫描（按页增量摄入，`ReplicateItems` 仅回退）+ 浏览收尾后最多 80 件 `SendSearchQuery` 精准复核 + `/reload` 后用 `GoblinFlipDB.itemMeta` 恢复物品名/卖店价/品质 + 30 金 `[卖店]` / `[拆魔]` / `[断层]` / `[抄底]`。侧栏标题显示 `v0.5.5`，并用 `总利(银)` / `单次(银)` 直接改利润门槛。左键 `[卖店]` 成交行写入 `vendorQueue`（24 小时过期）；打开商人后浮窗一键只卖队列内合格格子（含单件/不可堆叠，并扫描材料包 bag 5），超过 6 格按 0.35 秒分批，连续 3 次格子数不下降则停止，绝不在 `MERCHANT_SHOW` 时静默卖出。全服扫描按 15 分钟墙钟刻度写入 `heatmapSamples`，同一 `:00/:15/:30/:45` 只留 1 帧；可选 `/gf heatmap on` 在拍卖行空闲时后台补采，用户点成交或手动扫描会立刻让路。本地 `python scripts/heatmap_report.py --sv GoblinFlip.lua --out heatmap.html` 生成星期×小时热力图。浏览桶只有 `minPrice` / `totalQuantity`，未复核前不出 `[卖店]` / `[拆魔]`，避免把全价层总量误当成最低价层数量。卖店复核候选只要卖店价高于最低单价即可入选（可堆叠商品即使单件只高 1 铜），总利润仍看 `minProfit`；`/gf minprofit 0` 时已核实 `[卖店]` 可低至 1 铜总利润，默认仍要求至少 1 银。内置不可卖店名单排除 `致盲粉`（5530）与拾取绑定物品，避免 1.60.1 热修后 `sellPrice` 未清零造成的假 `[卖店]`。精扫队列以 `0.05s` 间隔推进，限流时 `0.2s` 轮询，单件 `1.5s` 超时跳过，节奏交给 `IsThrottledMessageSystemReady()`。精扫与复核每核实一件就只评估该物品并立刻上榜，未达标薄货不重绘侧栏；扫描中左键成交行会先停后台队列再打开拍卖行搜索。

30 本数据在 `HunterCoop/CoopData.lua`。首领中文名以 `DungeonEncounter.db2`（`1.60.1.71346`）为准。奥卡兹监狱仅 1 张非空切片，`floors = {}`。原创本任务编号未核验，`quests = {}`。

## 2. 下一阶段

* **新野外稀有 (`UiMap.db2`)**：`海加尔山 (2482)`、`塞弗拉斯岛 (2521)`、`河间地 (2548)`、`辛德拉 (2652)`。
* **猎人宠物技能进修速查**：按技能等级（撕咬/爪击/俯冲/突进/闪电吐息/畏缩）反查最近可驯服野兽并一键 3D 导航。
