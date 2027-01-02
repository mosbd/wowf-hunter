# 《魔兽世界：无限》(1.60.1) 客户端引擎与 UI 避坑手册 (`docs/engine-16001.md`)

> 适用场景：编写事件监听、调用暴雪 API、修改窗体布局/模板或排查客户端报错时阅读。
> 本文解释机制、实测现象与实现方法，不另行定义全局规范；强制红线以 `AGENTS.md` 第 2 节为唯一来源。

## 1. 混合引擎身份特征

* **客户端信息**：Flavor `wowf`，Build `1.60.1.71346`，`.toc` 版本 `## Interface: 16001`，`WOW_PROJECT_CAMELOT = 18`。
* **API 选型**：游戏内容虽为 60 级经典旧世 + 原创扩展，但 Lua UI 引擎是**现代 12.x 主线客户端架构**。
  * 必须使用现代命名空间 API：`C_Map`、`UiMapPoint`、`C_SuperTrack`、`C_TooltipInfo`、`TooltipDataProcessor`、`C_NamePlate`、`C_UnitAuras`、`C_QuestLog`、`C_Container`、`NineSliceUtil`、`MinimalSliderWithSteppersTemplate`、`SearchBoxTemplate`。
  * 切勿使用已被移除的旧版 1.15 全局函数（如 `GetQuestLogTitle`、旧式 `GameTooltip:HookScript("OnTooltipSetItem")`）。

## 2. 运行时禁区与防崩规范

1. **`COMBAT_LOG_EVENT_UNFILTERED` 已被引擎禁用**
   * 注册或依赖 `CLEU` 无效甚至报错（`scripts/validate.py` 已设为红线拦截）。
   * 替代方案：使用 `UNIT_SPELLCAST_START` / `UNIT_SPELLCAST_SUCCEEDED`（`"player"`、`"pet"`、`"target"`、`"nameplate*"`）、`UNIT_HEALTH`、`UNIT_PET`、`UNIT_AURA`、`ENCOUNTER_START` / `ENCOUNTER_END`、`START_LOOT_ROLL`、`QUEST_ACCEPTED`、`QUEST_LOG_UPDATE`。
2. **`issecretvalue` 秘密值（Secret Value）防污染**
   * 12.x 引擎在战斗中或受保护场景下，`UnitName`、`UnitHealth`、`C_UnitAuras`、`C_TooltipInfo` 的部分返回值可能是“秘密值”（Secret Value）。对秘密值做 `==`、`..`、模式匹配或用作 table key 会当场抛 Lua 错误。
   * 所有外部输入必须先走 `ns.IsSecret(val)`（内部通过 `pcall(_G.issecretvalue, val)` 安全判定）。
3. **国服字体严格 GBK 字符集限制（防 `▯` 空白方框）**
   * 客户端中文字体缺失所有 Emoji 以及 `⇄` (`U+21C4`)、`▶` (`U+25B6`)、`•` 等非 GBK 符号，渲染出来全是空白框 `▯`。
   * 所有代码与配置必须为 **UTF-8 无 BOM**，且所有字符必须属于 `GBK` 编码可表示子集；图标统一采用暴雪内置贴图内联语法 `|TInterface\...\IconName:15:15:0:0|t`。
4. **角色名“空格分隔服务器后缀”**
   * 除 `"名字-服务器"` 外，`16001` 的 `UnitName` 与 `CHAT_MSG_ADDON` 发送者常返回 `"名字 服务器"`（中间为空格）。提取短名字必须用 `s:match("^([^-%s]+)")`。
5. **首帧 `"未知目标"` (`UNKNOWNOBJECT`) 竞态**
   * 单位刚刷出或小地图软光标首帧探测常拿到 `"未知目标"`。严禁将其缓存入 `learnedRares` 或同步给队友；需用 `ns.IsUnknownName(name)` 拦截并延迟 `0.25s` 重试或回退查询 `MOB_DB[npcID]`。
6. **插件通信 255 字节硬上限与 10 包突发令牌桶限流**
   * **单包字节与字符边界**：`C_ChatInfo.SendAddonMessage` 单包超过 255 字节会被客户端丢弃；`QLOG_DAT` / `QSYNC_DAT` 分片正文目标 `<= 215` 字节，且必须保证 `PROTO_VER + TAB + MSG_TYPE + TAB + seqPrefix + payload <= 255`；其余可变列表分片正文仍控制在 `<= 190` 字节。完整帧不得超过 255 字节，变长字段由 `FitValue` / `TruncateUtf8` 按合法 UTF-8 字符边界截断（严禁裸 `:sub(1, N)` 劈裂三字节汉字）。
   * **返回值与突发限流队列**：现代 12.x API 返回数值 `Enum.SendAddonMessageResult`（`Success = 0`，`AddonMessageThrottle = 3`，`ChannelThrottle = 8`），`IsAddonSendSuccess` 统一做枚举判别并兼容布尔/nil 返回。客户端内置全局令牌桶（突发上限 **10 包**、每秒恢复 **1 包**），批量状态同步（如 `QLOG_BGN/DAT/END`、`QSYNC_BGN/DAT/END`）必须走带退避重试与同类覆盖（Supersede）的节流队列，接收端先写暂存表、待尾包校验条数一致后再原子替换正式表，且严禁在窗口 `OnShow` 中无冷却重发全量握手包。
   * **全量任务快照的空闲超时与自愈**：37–46 条任务日志在 1 包/秒回填下，`QLOG_BGN` 到 `QLOG_END` 常要 13–18 秒。暂存表必须记录 `startedAt` / `lastAt`，每收到匹配 `QLOG_DAT` / `QSYNC_DAT` 就刷新 `lastAt`；仅当连续 10 秒无分片，或从 BGN 起满 45 秒，才丢弃暂存并 `QASK`。禁止用固定 8 秒墙钟超时，否则接收端会在快照仍在路上时清空暂存，发送端再被 `QASK` 清队列重开，形成 `ns.partnerActiveQuests` 永远提交不了的死循环。对端 `QASK` 到达时，若本机 `bulkQueue` 仍挂着 `QLOG_SNAP` 或 `QSYNC`，必须让在途快照发完。全量握手先排 `QLOG_SNAP` 再排 `GEAR`。`QHINT` 只发送本机标题重复、或与队友当前任务标题撞车的短词。
   * **跨门频道一致性**：判定随机本频道只需 `IsInGroup(LE_PARTY_CATEGORY_INSTANCE)`，切勿叠加 `and IsInInstance()`，否则一人在门内、一人跑尸在门外时会分裂为 `INSTANCE_CHAT` 与 `PARTY` 导致失联。
7. **原生任务日志（`L`）区域折叠导致 `GetInfo` 漏扫**
   * `C_QuestLog.GetNumQuestLogEntries()` 首返回值仅包含展开可见行；若玩家在原生任务栏折叠了某区域标题，`C_QuestLog.GetInfo(i)` 遍历不到该组下的已接任务。
   * 必须结合完全不受折叠影响的 `C_QuestLog.IsOnQuest(questID)` 二次核验，并按角色缓存已知任务元数据，切勿调用 `ExpandQuestHeader`（会触发 `QUEST_LOG_UPDATE` 递归与原生界面跳动）。
8. **任务共享资格与失败回执**
   * 是否可共享以 `C_QuestLog.IsPushableQuest(questID)` 为准，并随 `QLOG_*` 第 5 段 `P|N` 同步给队友。
   * `1.60.1` **没有** `ERR_QUEST_PUSH_NOT_ELIGIBLE_S`。对方不满足条件走 `ERR_QUEST_PUSH_INVALID_S`（zhCN：`无法与%s共享任务`）；任务本身不可共享走 `ERR_QUEST_PUSH_NOT_ALLOWED_S`（zhCN：`无法共享该任务`）。
   * 共享结果会出现在 `UI_INFO_MESSAGE`、`UI_ERROR_MESSAGE`、`CHAT_MSG_SYSTEM`。`16001` 的 `UI_*_MESSAGE` 可能是 `(message)` 或 `(errorType, message)`，匹配时以全局格式串为准，避免把失败误报成已推送。
9. **同名任务链与已交标记**
   * 经典旧世大量任务链复用同一标题、不同 `questID`（如希尔斯布莱德之战 `527/528/529/532/539/541`）。比对集合里标题撞车时，用 `#questID` + `C_QuestLog.GetQuestObjectives` 第一条 `text`（去掉 `0/6` 进度尾巴）区分阶段；目标短词走独立 `QHINT` 报文，避免改写 `QLOG_*` 第 5 段 `P|N` 导致旧端把不可共享任务误判为可共享。
   * Lua 模式按字节匹配，全角冒号 `：` 不能写进 `[]` 字符类，否则会拆开 UTF-8 字节；去掉目标进度尾巴时要对 ASCII `:` 与全角 `：` 分别做整字面量匹配。
   * 任务已交后会离开日志，`IsOnQuest` 为假，但 `C_QuestLog.IsQuestFlaggedCompleted(questID)` 仍为真。对队友当前任意已接 `questID` 都要查该标记（先 `ns.IsSecret`），显示 `已交` 而非 `未接`；并用 `QDONE` 把结果回告队友。`QSYNC` 只覆盖副本/挑战追踪表，不能代替野外任务链的已交回告。
   * 原生追踪栏用 `C_QuestLog.GetNumQuestWatches` / `GetQuestIDForQuestWatchIndex` / `AddQuestWatch` / `RemoveQuestWatch`，必要时回退旧全局函数；是否已追踪以 `C_QuestLog.GetQuestWatchType(questID)` 非空为准（`0` 自动追踪也算已追踪）。调用返回值先走 `ns.IsSecret`。放弃任务必须 `SetSelectedQuest` + `SetAbandonQuest` 后弹出暴雪 `ABANDON_QUEST` 确认框，禁止插件直接删任务。
   * 队友缺任务时的共享请求走插件报文 `QREQ`（`<qid>^<title>`），接收端只在本地聊天框提示 `[队友请求共享]`，不发小队公开频道。共享失败若判定为资格/前置不足，记 `prereqBlocked` 并显示 `卡前置`。
10. **任务标签 `C_QuestLog.GetQuestTagInfo` 不可把精英当成副本**
   * `Enum.QuestTag.Group = 1` 是精英/组队任务（zhCN 常显示 `精英`），**不是**地下城。野外精英任务如《苦楚药剂》会被误标 `[副本]` 并挤进【副本任务】筛选。
   * 副本/团队判定只认 `Dungeon=81`、`Heroic=85`、`Raid=62`、`Raid10=88`、`Raid25=89`，或 `tagName` 含 `地下城` / `团队` / `Dungeon` / `Raid`。`tagID == 1` 与 `精英` / `组队` 一律排除。
   * `knownQuests[].isDungeon` / `isElite` 必须允许被新扫描结果覆盖；登录时若实时标签明确则刷新缓存。标签接口暂不可用时保留原缓存，避免把真正的副本/团队任务误清掉。
   * 任务对齐行：副本/团队任务标 `[副本]` 并进入【副本任务】；精英/组队任务标 `[精英]`，不进入【副本任务】。`[不可共享]` / `[卡前置]` 仍接在类型标签后面。
11. **登录瞬间已装备物品的 `GetItemInfo` 经常未缓存**
   * `PLAYER_LOGIN` 时 `GetInventoryItemLink("player", slot)` 往往已有链接，但 `C_Item.GetItemInfo(link)` / `GetItemInfo(link)` 仍返回 `nil`。此时若把该槽记成 `{ score = 0, dps = 0 }`，分装比对会把身上的同款武器误报成巨大升级，并把 `0:0` 通过 `GEAR` 同步给队友。
   * 已装备但未缓存的槽位必须标为未完成，禁止写入 `0/0`；可调用 `C_Item.RequestLoadItemDataByID`，并在 `PLAYER_ENTERING_WORLD` 与 `GET_ITEM_INFO_RECEIVED` 后重扫、再 `SendGearSync()`。悬停比对必须现场读取当前装备槽，不能只信登录快照。
12. **拍卖行全服扫描优先走 `C_AuctionHouse.SendBrowseQuery`，禁止 Parent 到 `AuctionHouseFrame`**
   * `1.60.1.71346` 实机核对：`C_AuctionHouse.SendBrowseQuery`、`GetBrowseResults`、`HasFullBrowseResults` 均为可用。全服扫描优先 `pcall(SendBrowseQuery, { searchString = "", sorts = {}, filters = {} })`，监听 `AUCTION_HOUSE_BROWSE_RESULTS_UPDATED` / `AUCTION_HOUSE_BROWSE_RESULTS_ADDED` / `AUCTION_HOUSE_THROTTLED_SYSTEM_READY`，用 `GetBrowseResults()` 读取 `BrowseResultInfo`（`itemKey.itemID`、`minPrice`、`totalQuantity`）。该路径给出当前最低一口价与总量，没有 `ReplicateItems` 的约 15 分钟冷却，也不吃过期小时缓存。扫描进行中禁止再开一次。
   * `StartFullScan` 必须在发出 `SendBrowseQuery` **之前**设置 `waiting=true` 且 `mode="browse"`。每次浏览更新用 `pcall` + `ns.IsSecret` 读结果；`HasFullBrowseResults()` 为假时调用 `RequestMoreBrowseResults()`，并再挂 `0.35s` 轮询，因为限流恢复事件可能漏发。连续约 20s 没有新结果时，用已收到的行收束，禁止一直挂起。按 `itemID` 聚合：同 ID 多行（不同后缀/装等）保留最便宜 `minPrice`、累加 `totalQuantity`，`listingCount` 记浏览行数。浏览盘口只有最低价层，因此可触发 `[卖店]` / `[拆魔]`，不会凭单层盘口误报 `[抄底]` / `[断层]`。收尾仍按物品分帧整理。
   * 仅当浏览接口缺失时，才回退 `C_AuctionHouse.ReplicateItems`。`QueryAuctionItems` 不存在，`AuctionHouseFrame` 存在。回退路径监听 `REPLICATE_ITEM_LIST_UPDATE`，再用 `GetNumReplicateItems` / `GetReplicateItemInfo(i)`（索引 `0 .. n-1`）分帧读取。该接口有约 15 分钟冷却。
   * `GetReplicateItemInfo` 返回值与外部物品缓存一样可能是秘密值，必须先 `pcall` 再 `ns.IsSecret`。实机核对：可堆叠商品的 `buyoutPrice` 是该条挂单总价，单价用 `math.floor(buyoutPrice / count)`；例如金矿石 `maxStack=20`、`count=3`、`buyoutPrice=2697` 得到单价 `899`。不可堆叠物品（`GetItemInfo` 第 8 返回值 `itemStackCount`/`maxStack == 1`）不能按多件堆叠出售；合服快照会把同价配方/装备合成一条，此时 `count` 是同价挂单条数，`buyoutPrice` 已是单件一口价。例如 `图样：信念外衣`（`14512`）`count=8`、`buyoutPrice=30016`，单价必须保持 `30016`，禁止再除以 `count` 得到假的 `37银52铜`。`LookupItemMeta` 按 `itemID` 做单次扫描缓存，避免 27 万挂单反复调用 `GetItemInfo`。`1.60.1` 拍卖行为纯一口价，无有效 `buyoutPrice` 的挂单直接丢弃，不回退 `minBid`。商品按单价层合并，买家可以从最低价层起买任意数量。
   * 回退路径的 `StartFullScan` 必须在 `pcall(ReplicateItems)` **之前**设置 `waiting=true`。`1.60.1` 上 `ReplicateItems()` 可能同步触发 `REPLICATE_ITEM_LIST_UPDATE`；若此时仍未进入等待，事件会被漏接，随后空等到超时。
   * 若回退事件未到，约 2.5s 后若 `GetNumReplicateItems() > 0`，立即解析已缓存快照，不必空等 12s。12s 仍超时则同样先看缓存；缓存条数为 0 时提示 `快照冷却中，可先用扫硬通货`。
   * 合服拍卖行凌晨可到 27 万+ 挂单。`IngestListing` 只能按 `itemID` 累加 `tierQty` / `totalQty` / `listingCount`，并用 O(1) 跟踪最便宜 1 条挂单；禁止把每条挂单塞进 `unitPrices` / `listings`。扫到 `扫描中 100%` 后若在单帧里对 27 万条做 `table.sort`，并深拷贝全部价格层写入 `lastSnapshot` 与 `history`，会触发 `Script ran too long`，界面卡在 100% 到不了 `扫描完成`。
   * `FinalizeAggregates` 只排序每个物品的 distinct 价格层。实机有 `C_Timer.After` 时，收尾按 `FINALIZE_CHUNK_SIZE`（500）个 `itemID` 分帧整理，状态显示 `整理盘口 xx%`，再估价并提示扫描完成。单测直接调用 `FinishScan` / `FinalizeAggregates`，或环境没有 `C_Timer` 时，仍同步完成。
   * `LookupItemMeta` 读取 `GetItemInfo` 第 4 返回值 `itemLevel` 与第 8 返回值 `itemStackCount`（存为 `maxStack`），写入聚合 bucket 与 `lastSnapshot`，供 `[拆魔]` 按装等选择附魔材料，并判断不可堆叠装备/配方。`lastSnapshot[itemID].tiers` 只持久化最低 `MAX_SAVED_TIERS`（5）层，足够 `[卖店]` / `[拆魔]` / `[断层]` / `[抄底]` 与离线对照；`history[itemID]` 只保留 `minUnit` / `medianUnit` / `listingCount` / `totalQty` / `lastSeenAt` / `source`，不再复制 `tiers`。
   * 捡漏利润门槛默认 `minProfit=5000`（50 银）、`minUnitProfit=2000`（20 银）。四类成交都必须总利润达到 `minProfit`；不可堆叠物品还必须单件净利达到 `minUnitProfit`。可用 `/gf minprofit <银数>` 与 `/gf minunit <银数>` 调整，`0` 表示关闭对应门槛。
   * `priceHistory` 按小时桶去重：同一小时多次扫描只覆盖最后一条最低单价，避免把同一堵 7 金钓饵墙写成多条样本。参考价用 `ComputeConservativeRefUnit`：丢掉高于最低样本 4 倍的极端高价，再取下四分位或中位。`[抄底]` 必须至少 3 个小时样本，且要有 `tiers[2].price > tiers[1].price` 的真实多层盘口；卖价不超过 `min(refUnit, tier2.price - 1, floor(tier1.price * 5))`。`[断层]` 要求第二层有足够数量或挂单支撑；有 2 个小时样本时卖价不超过历史中位的 1.5 倍。绿色护甲/武器（`quality==2` 且 `classID` 为 2 或 4）只评估 `[卖店]` / `[拆魔]`，即使 `hasRandomSuffix` 为假也不走转卖。
   * 硬通货精扫走 `C_AuctionHouse.MakeItemKey` + `SendSearchQuery(itemKey, sorts, false)`，一次只查一件。商品读 `GetNumCommoditySearchResults` / `GetCommoditySearchResultInfo`（`unitPrice` + `quantity`）；非商品回退 `GetNumItemSearchResults` / `GetItemSearchResultInfo`。`1.60.1` 实测：分组非商品的 `buyoutAmount` 已是单件一口价，`quantity` 是同价挂单条数。例如 `图样：信念外衣`（`14512`）返回 `buyoutAmount=30016`、`quantity=8`，单价就是 `30016`（`3金16铜`）；若再除以 `quantity` 会得到假的 `37银52铜`，并误报低于卖店价 `1金50银` 的 `[卖店]`。全服快照对可堆叠商品仍按 `buyoutPrice / count` 取单价；`maxStack==1` 的分组挂单同样把 `buyoutPrice` 当作单件一口价。结果事件是 `COMMODITY_SEARCH_RESULTS_UPDATED` / `ITEM_SEARCH_RESULTS_UPDATED`，限流恢复事件是 `AUCTION_HOUSE_THROTTLED_SYSTEM_READY`。精确询价大约每分钟 100 次，禁止拿它扫全服。玩家手动搜索时只读已返回结果写入 `GoblinFlipDB.history` / `lastSnapshot`，不追加查询。
   * `1.60.1` 实测：连续约 4 次 `SendSearchQuery` 后 `C_AuctionHouse.IsThrottledMessageSystemReady()` 会返回 `false`。`AUCTION_HOUSE_THROTTLED_SYSTEM_READY` 可能漏发，也可能在检查前已经触发。精扫在限流时必须刷新面板为 `硬通货 n/N 等待限流`，并以 `0.5s` 轮询 `IsThrottledMessageSystemReady()` 重试，同时仍监听该恢复事件作即时唤醒；禁止只等事件，否则扫描会卡在限流处。每件查询间隔用 `0.5s`，降低打满突发限额的概率。`SendSearchQuery` 被限流静默丢弃时，仍靠单件 `3s` 超时跳过。
   * 观察名单 itemID 必须对照 `ItemSparse.db2`（`1.60.1.71346`）核对：天蓝染料 `249409`、奥术水晶 `12363`、幻影之尘 `16204`，禁止沿用过时或口误编号。内置表保持约 59 条，方便无冷却精扫尽快跑完。
   * `Blizzard_AuctionHouseUI` 为按需加载，只能在 `AUCTION_HOUSE_SHOW` 后惰性 `HookScript` `AuctionHouseFrame` 的 `OnShow`/`OnHide`。
   * 捡漏侧栏必须 `CreateFrame(..., UIParent)`，严禁 Parent 到 `AuctionHouseFrame` 或其子框体，严禁 `SetScript` 替换拍卖行脚本，严禁向 `AuctionHouseFrame` 写自定义字段。
13. **`WorldMapFrame` 污染会拦截原生地图标记的 Shift+点击**
   * `1.60.1` 使用现代地图画布。插件若调用 `WorldMapFrame:AddDataProvider`、`AddCanvasClickHandler`、`WorldMapFrame:SetScript`，或向 `WorldMapFrame` / `ScrollContainer` / `GetCanvas()` 写入自定义字段，会污染大地图钉池与点击路径。
   * 从插件不安全代码调用 `ToggleWorldMap`、`ShowUIPanel(WorldMapFrame)`、`QuestMapFrame_OpenToQuestDetails`，或把监视帧/工具条直接挂到 `WorldMapFrame` / `ScrollContainer`，同样会污染大地图。此后玩家在 `WorldMapFrame` 上 Shift+点击原生用户标记（提示为 `地图标记分享`）会走 `ChatEdit_InsertLink`，并弹出 `ADDON_ACTION_BLOCKED`。
   * 正确做法：独立覆盖层挂到 `WorldMapFrame:GetCanvas()`；用 `WorldMapFrame:HookScript("OnShow")` / `OnHide` 与 `hooksecurefunc(WorldMapFrame, "OnMapChanged", ...)` 刷新；监视帧挂 `UIParent`。插件引用放在 local / namespace 表，禁止 `SetScript` 替换暴雪脚本，禁止向暴雪地图框写键，禁止拦截原生标记的 Shift+点击，禁止挂钩 `ChatEdit_InsertLink`。
   * 打开任务详情时只调用 `C_QuestLog.SetSelectedQuest`，并提示玩家按 `L` 打开原生日志。打开副本地图时若大地图尚未显示，提示玩家按 `M`，等硬件按键打开后再刷新覆盖层。

## 3. UI 布局与模板实测经验

1. **`NineSlicePanelTemplate` 遮挡标题**：`CreateFrame("Frame", nil, parent, "NineSlicePanelTemplate")` 的渲染层级高于 `parent` 自身的 `OVERLAY` 层；窗口顶部标题 `FontString` 必须挂载在 `nineSlice` 上。
2. **避免使用 `UIPanelScrollFrameTemplate`**：在 `16001` 中滚动区域与滚动条轨道存在错位，统一使用虚拟滚动行池（`rowPool`）+ `minimal-scrollbar-small-*` 细滚动条。
3. **安全动作按钮脱战延迟更新**：`RareHunter` 索敌横幅采用普通 `Frame` 视觉层 + `SecureActionButtonTemplate` 点击层分离设计；`InCombatLockdown()` 为真时严禁调用 `SetAttribute`、`Show/Hide` 或 `SetPoint`，挂起至 `PLAYER_REGEN_ENABLED` 执行。
4. **左栏防碰撞锚点**：列表行或左侧导航项同时包含左文字与右计数角标时，左文字必须同时设置 `SetPoint("LEFT", ...)`、`SetPoint("RIGHT", badge, "LEFT", -6, 0)` 与 `SetWordWrap(false)`，物理杜绝文字长短变化引起重叠。
5. **无依赖双插件加载序**：客户端按目录字母序加载插件（`HunterCoop` 先于 `RareHunter`），且玩家可能单独启用其一。因此 `SuiteShell.lua` 在两个目录各保留一份完全相同的幂等副本（通过 `_shellVer` 保证全局只初始化一次）；确认权威源后，用 `python scripts/validate.py --sync-from RareHunter` 或 `--sync-from HunterCoop` 显式同步，不再提供隐式覆盖开关。
