# 《魔兽世界：无限》(1.60.1) 客户端引擎与 UI 避坑手册 (`docs/engine-16001.md`)

> 适用：事件监听、暴雪 API、窗体布局/模板、客户端报错。强制红线以 `AGENTS.md` 第 2 节为准。

## 1. 1.60.1 官方与社区权威 API 入口

写不熟悉的 API、事件或返回签名前，先核对这些入口，禁止凭 1.12 / Classic / Retail 记忆猜测：

* Blizzard 官方 UI 源码与 `Blizzard_APIDocumentationGenerated`（含 `Blizzard_AuctionHouseUI`）：`https://github.com/Gethe/wow-ui-source/tree/forever/Interface/AddOns`
* 国服 `1.60.1` 提取手册（6624 函数、1816 事件、秘密值规则）：`https://wuxianwow.com/api/`
* 暴雪 `1.60.1` / `forever` / `camelot` API 变更：`https://warcraft.wiki.gg/wiki/Patch_1.60.1/API_changes`
* 机器可读 `api.json` 与 LuaCATS：`https://atraeau.github.io/WoW-Addons/`
* 游戏内：`/api`

## 2. 混合引擎身份特征

* Flavor `wowf`，Build `1.60.1.71346`，`.toc` 为 `## Interface: 16001`，`WOW_PROJECT_CAMELOT = 18`。
* 内容是 60 级经典旧世 + 原创扩展，Lua UI 是现代 12.x 架构。优先 `C_Map`、`C_Item`、`C_Spell`、`C_TooltipInfo`、`C_QuestLog`、`C_Container`、`C_UnitAuras`、`C_NamePlate`、`C_AuctionHouse`、`NineSliceUtil`。
* `C_Item` / `C_Spell` 是权威命名空间；旧全局 `GetItemInfo` / `GetSpellInfo` 可能缺失，调用时先走命名空间再回退。
* 已移除的 1.15 全局（如 `GetQuestLogTitle`、旧式 `GameTooltip:HookScript("OnTooltipSetItem")`）不可用。
* `1.60.1` 热修后 `GetRealmName()` 返回空串、`GetRealmID()` 返回 `0`；生物/宠物/载具/物体 GUID 的服务器与刷怪编号被混淆，仅在本会话内稳定。存档键不要依赖服务器名或 GUID 层号。

## 3. 运行时禁区与防崩规范

1. **禁用 `COMBAT_LOG_EVENT_UNFILTERED`**（`validate.py` 拦截）。替代：`UNIT_SPELLCAST_START` / `UNIT_SPELLCAST_SUCCEEDED`、`UNIT_HEALTH`、`UNIT_PET`、`UNIT_AURA`、`ENCOUNTER_START` / `ENCOUNTER_END`、`START_LOOT_ROLL`、`QUEST_ACCEPTED`、`QUEST_LOG_UPDATE`。
2. **秘密值**：战斗或受保护场景下 `UnitName`、`UnitHealth`、`C_UnitAuras`、`C_TooltipInfo` 等可能返回 secret。禁止对秘密值做 `==`、`..`、模式匹配或当 table key。外部输入先走 `ns.IsSecret(val)`。
3. **GBK**：中文字体缺 Emoji 与非 GBK 符号（会显示 `▯`）。源文件 UTF-8 无 BOM，字符须可被 GBK 表示；图标用 `|TInterface\...\IconName:15:15:0:0|t`。
4. **角色名空格后缀**：`UnitName` / `CHAT_MSG_ADDON` 常返回 `"名字 服务器"`。短名用 `s:match("^([^-%s]+)")`。
5. **首帧 `"未知目标"`**：禁止写入 `learnedRares` 或同步队友；`ns.IsUnknownName(name)` 拦截后延迟 `0.25s` 重试或回退 `MOB_DB[npcID]`。
6. **插件通信**：单包 `<= 255` 字节；令牌桶突发 10 包、每秒恢复 1 包。分片长度、空闲超时、`QASK` 在途守卫与报文表以 `HunterCoop/CoopSync.lua` 顶部契约为准。变长字段用 `FitValue` / `TruncateUtf8`，禁止裸 `:sub(1, N)`。随机本频道只判 `IsInGroup(LE_PARTY_CATEGORY_INSTANCE)`，不要叠加 `IsInInstance()`。
7. **任务日志折叠**：`GetNumQuestLogEntries()` 只含展开行。用 `C_QuestLog.IsOnQuest(questID)` 复核，禁止 `ExpandQuestHeader`。
8. **任务共享**：资格看 `C_QuestLog.IsPushableQuest`。`1.60.1` 无 `ERR_QUEST_PUSH_NOT_ELIGIBLE_S`；失败分别走 `ERR_QUEST_PUSH_INVALID_S` / `ERR_QUEST_PUSH_NOT_ALLOWED_S`。`UI_*_MESSAGE` 可能是 `(message)` 或 `(errorType, message)`。
9. **同名任务链**：标题撞车时用 `#questID` + 第一条目标短词；短词走 `QHINT`。全角 `：` 不能写入 `[]`。已交看 `IsQuestFlaggedCompleted`，用 `QDONE` 回告。放弃任务走暴雪 `ABANDON_QUEST` 确认框。缺任务请求走 `QREQ`。
10. **任务标签**：`Enum.QuestTag.Group = 1` 是精英/组队，不是副本。副本/团队只认 `Dungeon=81`、`Heroic=85`、`Raid=62`、`Raid10=88`、`Raid25=89`，或 `tagName` 含 `地下城` / `团队` / `Dungeon` / `Raid`。
11. **登录未缓存装备**：`GetInventoryItemLink` 已有链接时 `C_Item.GetItemInfo` 仍可能为 `nil`。禁止把未缓存槽写成 `0/0`；`C_Item.RequestLoadItemDataByID` 后在 `GET_ITEM_INFO_RECEIVED` 重扫。
12. **`C_Item.GetItemStats` 返回 rating**：`ITEM_MOD_CRIT_RATING_SHORT` / `ITEM_MOD_CRIT_RANGED_RATING_SHORT` / `ITEM_MOD_HIT_RATING_SHORT` 是等级值，不是百分比。实测 1% 暴击返回 `14`，1% 命中返回 `10`。分装权重按 rating 计：暴击 `1.0`/点、命中 `1.2`/点。Tooltip 中文行仍是百分比（`使你造成致命一击的几率提高1%` / `使你击中目标的几率提高1%`），只能在 `GetItemStats` 未给出分数时按 1% 暴击 14 分、1% 命中 12 分回退，禁止把 rating 权重套到百分比上。
13. **拍卖行 `C_AuctionHouse`**
    * 全服实时扫描走 `SendBrowseQuery` + `RequestMoreBrowseResults`（无 15 分钟冷却），读浏览行的实时 `minPrice` / `totalQuantity`。`GetBrowseResults()` 返回截至当前的累计数组；`AUCTION_HOUSE_BROWSE_RESULTS_UPDATED` 无载荷，表示首屏/重置；`AUCTION_HOUSE_BROWSE_RESULTS_ADDED` 的 `addedBrowseResults` 只含本页新增行。摄入必须按增量进行：首屏读一次累计结果，之后只吃新增页或尾切片，禁止每页从 `1..N` 全量重建并清空 `itemMetaCache`。`HasFullBrowseResults()` 为假时立即翻页，并以 `0.25s` 轮询补漏。扫描进行中必须忽略 `GET_ITEM_INFO_RECEIVED` 风暴，结束后再合并重估。
    * 多层盘口深度走 `MakeItemKey` + `SendSearchQuery`（约 100 次/分钟，禁止用来扫全服）。商品读 `GetCommoditySearchResultInfo`（`unitPrice` + `quantity`）；非商品读 `GetItemSearchResultInfo`。`1.60.1` 分组非商品的 `buyoutAmount` 已是单件一口价，禁止再除以 `quantity`（例如 `14512` 的 `30016`）。浏览结果只有 `minPrice` / `totalQuantity` 一层，`totalQuantity` 是全价层总量，不能当成最低价层数量；未复核的 `source=="browse"` 桶禁止出 `[卖店]` / `[拆魔]`，也无法给出 `[抄底]` / `[断层]` 所需的 `tier2`。全服浏览收尾后只对最多 80 件候选逐件 `SendSearchQuery` 复核；复核结果 `source` 为 `verify`，0 条一口价则丢弃该浏览桶，超时则保留浏览桶并继续队列，未复核桶仍不出 `[卖店]` / `[拆魔]`。精扫与复核每返回一件只评估该 `itemID` 并增量写入成交列表，达标立刻刷新侧栏；扫描中左键成交行先 `StopWatchlistScan` 再发手动搜索，避免与后台 `SendSearchQuery` 队列冲突。
    * `ReplicateItems` 仅作浏览接口缺失时的回退：商品切片可能截断或过期、服务端约每小时刷新、高峰期限流，且有约 15 分钟冷却。回退时 `GetReplicateItemInfo` 的可堆叠 `buyoutPrice` 是挂单总价，单价 `math.floor(buyoutPrice / count)`；`maxStack==1` 时 `buyoutPrice` 已是单件一口价。`QueryAuctionItems` 不存在。纯一口价，丢弃无 `buyoutPrice` 的挂单，不回退 `minBid`。
    * `C_Item.GetItemInfo` 第 11 返回值仍是 `sellPrice`，第 14 返回值是 `bindType`（`1` = 拾取绑定）。`1.60.1` 热修后 `致盲粉`（`itemID = 5530`）无法卖店，但 `sellPrice` 仍为 `125`，不能只凭卖店价判断可卖。GoblinFlip 用内置/用户不可卖店名单与 `bindType == 1` 排除假 `[卖店]`。
    * `/reload` 后 `GetItemInfo` 缓存是冷的，未命中时返回 `nil`。GoblinFlip 把真实静态字段写入 `GoblinFlipDB.itemMeta`；冷缓存时仍 `RequestLoadItemDataByID`，并立刻回退 `itemMeta` 或非占位 `lastSnapshot`。全新物品可再读 `C_AuctionHouse.GetItemKeyInfo` 的 `itemName` / `quality`。禁止用 `"物品XXXX"` / `0` 覆盖已保存的真实元数据。浏览收尾若仍有 pending 物品，解析后再补跑一次精准复核，候选用已复核集合去重。
    * 限流：`IsThrottledMessageSystemReady()` 为假时用 `C_Timer` 轮询重试（精扫 `0.2s`，浏览补漏 `0.25s`），并同时监听 `AUCTION_HOUSE_THROTTLED_SYSTEM_READY`（该事件可能漏发或早到）。精扫件间隔 `0.05s`、单件超时 `1.5s`，真正节奏交给限流接口。返回值先 `pcall` 再 `ns.IsSecret`。
    * `Blizzard_AuctionHouseUI` 按需加载，仅在 `AUCTION_HOUSE_SHOW` 后惰性 `HookScript`。侧栏 `CreateFrame(..., UIParent)`，禁止 Parent / `SetScript` / 写字段到 `AuctionHouseFrame`。实现细节见 `GoblinFlip/*.lua` 顶部契约。
    * 热力采样按 `time()` 对齐 900 秒刻度。手动全服扫描复用当次 `aggregates` 填空档；后台采样只走已有浏览接口，且不得改 `lastDeals` 或启动精准复核。
    * 卖店：背包读 `C_Container.GetContainerNumSlots` / `GetContainerItemInfo`（`itemID` / `stackCount` / `isLocked` / `hasNoValue`），出售走 `C_Container.UseContainerItem`。扫描范围是 `0 .. NUM_TOTAL_EQUIPPED_BAG_SLOTS`（含材料包 `Enum.BagIndex.ReagentBag = 5`）；未装备材料包时 `GetContainerNumSlots(5)` 为 0 / nil / 秘密值，按空包跳过。`1.60.1` 上正常可卖格子的 `isLocked` / `hasNoValue` / `stackCount` 可能为 `nil`：`nil` 视为未锁定、有卖店价、数量 1；仅 `ns.IsSecret` 为真时丢弃该格。商人出售约 8 件/突发，GoblinFlip 每批 6 格、间隔 0.35 秒；连续 3 次合格格子数不下降则停止。只卖 `vendorQueue` 里未过期的 `itemID`，浮窗挂 `UIParent` 并锚到 `MerchantFrame` 外侧，禁止改商人框内部，也禁止在 `MERCHANT_SHOW` 时自动卖出。`安全买 1 件` 成功出价后给该条目 `remainingQty +1`；卖出按格子实际数量扣减。`remainingQty > 0` 时背包暂时清空也不删队列。没有剩余计数或计数到 0 且背包为 0 时，不立刻删除，写入 120 秒滑动宽限 `graceUntil`；宽限内再卖完一批则刷新。`PruneVendorQueue` 在宽限到期且背包仍为 0，或超过 24 小时 TTL 时剔除。
    * 安全买 1 件：非商品一口价走 `C_AuctionHouse.PlaceBid(auctionID, buyoutAmount)`。该接口带 `HasRestrictions`，必须在按钮硬件点击里同步调用，禁止 `/run`、定时器或一次点击连买。`ITEM_SEARCH_RESULTS_UPDATED` 载荷是 `itemKey`；读 `GetNumItemSearchResults` / `GetItemSearchResultInfo` 时先 `pcall` 再 `ns.IsSecret`。GoblinFlip 只对当前不可堆叠 `ItemSearchResults` 买最便宜且低于卖店价、满足单件利润/现金/单笔上限的 1 条挂单，并在出价在途时锁按钮，直到结果刷新、限流恢复或超时。
14. **WorldMapFrame 污染**：禁止 `AddDataProvider`、`AddCanvasClickHandler`、对地图框 `SetScript`、向 `WorldMapFrame` / `ScrollContainer` / `GetCanvas()` 写字段，以及不安全代码调用 `ToggleWorldMap` / `ShowUIPanel(WorldMapFrame)`。覆盖层挂 `GetCanvas()`，监视帧挂 `UIParent`。打开任务详情只 `SetSelectedQuest` 并提示按 `L`；副本地图未开时提示按 `M`。

## 4. UI 布局与模板实测经验

1. `NineSlicePanelTemplate` 层级高于 parent 的 `OVERLAY`；标题 `FontString` 挂在 `nineSlice` 上。
2. 不用 `UIPanelScrollFrameTemplate`（轨道错位）；用 `rowPool` + `minimal-scrollbar-small-*`。
3. 安全按钮：视觉 `Frame` 与 `SecureActionButtonTemplate` 分离；战斗中禁止 `SetAttribute` / `Show/Hide` / `SetPoint`，挂到 `PLAYER_REGEN_ENABLED`。
4. 左文字 + 右角标时同时锚 `LEFT`、`RIGHT` 到 badge `-6`，并 `SetWordWrap(false)`。
5. `SuiteShell.lua` 双目录字节级镜像；同步只用 `validate.py --sync-from RareHunter|HunterCoop`。
