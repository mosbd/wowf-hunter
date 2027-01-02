local _, ns = ...

-- ============================================================================
-- GoblinFlip 全服扫描契约
--
-- 1.60.1.71346 实机：C_AuctionHouse.SendBrowseQuery / GetBrowseResults /
-- HasFullBrowseResults 均可用。StartFullScan 优先走实时浏览：
--   pcall(SendBrowseQuery, { searchString = "", sorts = {}, filters = {} })
-- 必须先设 waiting=true 且 mode="browse"，再发查询，防止同步
-- AUCTION_HOUSE_BROWSE_RESULTS_UPDATED 被漏接。
-- 监听 AUCTION_HOUSE_BROWSE_RESULTS_UPDATED / AUCTION_HOUSE_BROWSE_RESULTS_ADDED /
-- AUCTION_HOUSE_THROTTLED_SYSTEM_READY。GetBrowseResults() 返回截至当前的累计数组；
-- AUCTION_HOUSE_BROWSE_RESULTS_ADDED 的 addedBrowseResults 只含本页新增行。
-- 浏览摄入必须按增量 O(delta) 进行：UPDATED 时 BeginAggregation 一次并读入
-- 1..#results，写入 browseIngestedCount；ADDED 优先只摄入事件载荷，禁止每页
-- 从 1..N 全量 RebuildBrowseAggregates，也禁止每页清空 itemMetaCache。
-- 载荷缺失时只摄入尾切片 results[browseIngestedCount+1 .. #results]。
-- browseKindCount 在 IngestBrowseResult 新建 bucket 时递增，禁止每页
-- CountAggregateKinds。THROTTLED_SYSTEM_READY 与 0.25s 轮询只检查
-- HasFullBrowseResults / 停滞超时 / RequestMoreBrowseResults；仅当
-- browseIngestedCount==0（漏接首个 UPDATED）才读一次 GetBrowseResults。
-- 扫描 waiting/processing/finalizing 期间 GET_ITEM_INFO_RECEIVED 立即返回；
-- 扫描结束后用 0.5s 合并突发，避免每秒数百次 PublishDeals。
-- HasFullBrowseResults() 为假时立即调用 RequestMoreBrowseResults（零人工延迟），
-- 并以 0.25s 轮询补漏（限流恢复事件可能漏发）。连续 20s 无新结果则收束已收行，
-- 禁止无限等待。浏览接口无 15 分钟冷却，只禁止扫描进行中再开一次。
-- BrowseResultInfo：itemKey.itemID / itemKey.itemSuffix / itemKey.itemLevel、
-- minPrice、totalQuantity。按 itemID 聚合：保留最便宜 minPrice，累加 totalQty，
-- listingCount 为浏览行数；itemSuffix ~= 0 记 hasRandomSuffix。
-- 浏览盘口只有最低价，tiers = { { price = minPrice, qty = totalQty } }，
-- source = "browse"。qty 实际是全价层总量，禁止据此出 [卖店]/[拆魔]；
-- 单层盘口也不会误报 [抄底]/[断层]。LookupItemMetaCached 补 name/quality/vendorSellPrice/classID/
-- subClassID/itemLevel/maxStack/bindType；meta.itemLevel 为空时回退 itemKey.itemLevel。
-- /reload 后 C_Item.GetItemInfo 缓存是冷的。真实结果写入 GoblinFlipDB.itemMeta[itemID]
-- = { n, q, l, s, v, c, sc, b }。GetItemInfo 为 nil 时仍 RequestLoadItemDataByID，
-- 并立刻回退 itemMeta（pending=false）或 lastSnapshot 中非 "物品XXXX" 的旧记录
-- （pending=true）。禁止在 pending 时用占位名 / 0 / nil 覆盖已保存的真实元数据。
-- 全新物品若 GetItemInfo 仍空，IngestBrowseResult 再读 GetItemKeyInfo 的 itemName/quality，
-- 避免 quality=0 被当成灰色垃圾。
-- 收尾仍按 FINALIZE_CHUNK_SIZE 分帧，避免 5000+ 物品卡顿。
-- CompleteScan 在 source=="browse" 且精确询价接口可用、拍卖行仍打开时，
-- 调用 CollectBrowseVerifyCandidates 挑出最多 80 件候选，立即 StartCandidateVerifyScan。
-- 若收尾时仍有 pending 物品，ReevaluatePendingItems 解析后再补跑一次精准复核；
-- verifiedCandidates 去重，browseVerifyRetryPasses 上限 2，禁止循环重入。
-- 复核用真实一口价层覆盖浏览桶，并把 source 写成 "verify"；0 条一口价则删除该物品。
-- 超时未复核的浏览桶继续保留，但 EvaluateScan 不会从中发出 [卖店]/[拆魔]。
-- 拍卖行已关、接口缺失或候选为空时，仍按原路径立即提示扫描完成，禁止空等。
--
-- 仅当 SendBrowseQuery 不可用时，回退 C_AuctionHouse.ReplicateItems。
-- QueryAuctionItems 不存在。GetReplicateItemInfo(i) 返回顺序：
--   name, texture, count, quality, usable, level, levelType, minBid, minIncrement,
--   buyoutPrice, bidAmount, highBidder, bidderFullName, owner, ownerFullName,
--   saleStatus, itemID, hasAllInfo
-- 索引从 0 到 GetNumReplicateItems()-1。仅收录 buyoutPrice>0、count>0、itemID>0
-- 且 saleStatus 为 0 或 nil 的一口价挂单。无人使用竞标，buyoutPrice 无效时直接丢弃，
-- 绝不回退到 minBid。
-- 实机 1.60.1 已核对：可堆叠商品的 buyoutPrice 是该条挂单总价。
-- 例如 金矿石 maxStack=20、count=3、buyoutPrice=2697，unitBuyout = math.floor(2697 / 3) = 899。
-- 不可堆叠物品（maxStack==1）不能按多件堆叠出售。合服快照会把同价配方/装备
-- 合成一条，count 是同价挂单条数，buyoutPrice 已是单件一口价。
-- 例如 图样：信念外衣 14512、maxStack==1、count=8、buyoutPrice=30016，
-- 单价必须保持 30016，禁止再除以 count 得到假的 3752。
-- LookupItemMeta 读取 GetItemInfo 第 4 返回值 itemLevel、第 8 返回值 itemStackCount
-- （写入 meta.maxStack）与第 14 返回值 bindType（先经 ns.IsSecret），并随 classID
-- 写入 bucket 与 lastSnapshot。bindType==1 视为拾取绑定，不参与 [卖店]。
-- 全服扫描按 itemID 缓存 LookupItemMeta，同一物品最多查询一次 GetItemInfo。
-- 聚合键为 itemID：按整数 unitBuyout 合并为升序价格层
-- tiers = { { price = p1, qty = q1 }, { price = p2, qty = q2 }, ... }，
-- 并给出 totalQty、listingCount、minUnit、medianUnit。
-- 同时保留 minUnitBuyout / secondUnitBuyout 作为最低层与第二层单价。
-- 全服快照可达 27 万+ 挂单：IngestListing 只累加 tierQty / totalQty / listingCount，
-- 并用 O(1) 跟踪最便宜 1 条 cheapestListing（listings = { cheapest }），禁止把每条
-- 挂单塞进 unitPrices 或 listings 后再在单帧里全量排序。
-- FinalizeAggregates 只对每个物品的 distinct 价格层排序。
-- lastSnapshot[itemID].tiers 只保留最低 MAX_SAVED_TIERS 层；history[itemID] 不存 tiers。
-- priceHistory[itemID]：按小时桶去重的最低单价样本、保守 medianUnit、seenScans、
-- lastScanAt、lastHourBucket。同一小时多次扫描只覆盖最后一条样本。
-- ComputeConservativeRefUnit 丢掉高于最低样本 4 倍的钓饵墙，再取下四分位/中位。
-- 每帧最多处理 CHUNK_SIZE 条。实机有 C_Timer 时，扫完后按 FINALIZE_CHUNK_SIZE 个
-- itemID 分帧整理盘口，状态显示「整理盘口 xx%」，再 PublishDeals 并提示扫描完成。
-- 单测直接调用 FinalizeAggregates / FinishScan，或客户端没有 C_Timer 时，仍同步完成。
-- 回退路径 StartFullScan 必须在 pcall(ReplicateItems) 之前设置 waiting=true，防止同步
-- REPLICATE_ITEM_LIST_UPDATE 被漏接。若事件未到但 GetNumReplicateItems()>0，
-- 2.5s 早检立即 BeginProcessReplicateList，不必空等 12s。回退路径仍保留 15 分钟冷却。
--
-- 热力采样：HEATMAP_SLOT_SEC=900，slot=math.floor(now/900)*900，对齐 :00/:15/:30/:45。
-- 帧写入 GoblinFlipDB.heatmapSamples[slot]；同一刻度已有帧则永不覆盖。
-- 手动 browse/replicate 全服扫描完成后，若该刻度仍空，从 scanState.aggregates 记
-- src="manual" 紧凑帧，不额外发拍卖行查询。w 只保留观察名单 itemID。
-- 超过 HEATMAP_MAX_SLOTS=1344 时丢掉最旧刻度。
-- GoblinFlipDB.heatmapAuto 默认 false。开启且拍卖行打开时，每 15s 检查空档；
-- 扫描/复核/精扫进行中，或 now-lastUserActionAt<30，则不启动后台采样。
-- 后台 scanState.heatmapOnly 只写 heatmapSamples 并保温 itemMeta，禁止改 ns.lastDeals、
-- 禁止 MaybeStartBrowseVerify、禁止清空侧栏成交行。用户点成交行、全服扫描或扫硬通货时
-- 立即 AbortHeatmapScan，手动操作零等待。
-- ============================================================================

local CHUNK_SIZE = 400
local SCAN_COOLDOWN_SEC = 15 * 60
local HISTORY_CAP = 14
local SCAN_WAIT_SEC = 12
local SCAN_EARLY_CHECK_SEC = 2.5
local MAX_SAVED_TIERS = 5
local FINALIZE_CHUNK_SIZE = 500
local BROWSE_POLL_SEC = 0.25
local BROWSE_STALL_SEC = 20
local ITEM_INFO_DEBOUNCE_SEC = 0.5
local HEATMAP_SLOT_SEC = 900
local HEATMAP_MAX_SLOTS = 1344
local HEATMAP_IDLE_SEC = 30
local HEATMAP_TICK_SEC = 15

ns.SCAN_CHUNK_SIZE = CHUNK_SIZE
ns.SCAN_COOLDOWN_SEC = SCAN_COOLDOWN_SEC
ns.SCAN_WAIT_SEC = SCAN_WAIT_SEC
ns.SCAN_EARLY_CHECK_SEC = SCAN_EARLY_CHECK_SEC
ns.PRICE_HISTORY_CAP = HISTORY_CAP
ns.MAX_SAVED_TIERS = MAX_SAVED_TIERS
ns.FINALIZE_CHUNK_SIZE = FINALIZE_CHUNK_SIZE
ns.BROWSE_POLL_SEC = BROWSE_POLL_SEC
ns.BROWSE_STALL_SEC = BROWSE_STALL_SEC
ns.ITEM_INFO_DEBOUNCE_SEC = ITEM_INFO_DEBOUNCE_SEC
ns.HEATMAP_SLOT_SEC = HEATMAP_SLOT_SEC
ns.HEATMAP_MAX_SLOTS = HEATMAP_MAX_SLOTS
ns.HEATMAP_IDLE_SEC = HEATMAP_IDLE_SEC
ns.HEATMAP_TICK_SEC = HEATMAP_TICK_SEC

local scanState = {
    waiting = false,
    processing = false,
    finalizing = false,
    reeval = false,
    mode = nil,
    source = "replicate",
    index = 0,
    total = 0,
    startedAt = 0,
    aggregates = {},
    pendingItems = {},
    itemMetaCache = {},
    finalizeIDs = {},
    finalizeIndex = 1,
    finalizePhase = nil,
    finalizeNow = 0,
    browseLastCount = 0,
    browseLastProgressAt = 0,
    browsePollPending = false,
    browseToken = 0,
    browseIngestedCount = 0,
    browseKindCount = 0,
    itemInfoDebouncePending = false,
    heatmapOnly = false,
    verifiedCandidates = {},
    browseVerifyRetryPasses = 0,
    hadPendingAtComplete = false,
    heatmapManualPending = false,
}

ns.lastUserActionAt = 0
local heatmapTickerToken = 0

ns.scanState = scanState
ns.lastDeals = {}
ns.lastAggregates = {}

local function SafeNumber(value)
    if value == nil or ns.IsSecret(value) then
        return nil
    end
    return tonumber(value)
end

local function SafeString(value)
    if value == nil or ns.IsSecret(value) then
        return nil
    end
    if type(value) ~= "string" then
        return nil
    end
    return value
end

function ns.QuantityMedian(tiers, totalQty)
    totalQty = tonumber(totalQty) or 0
    if type(tiers) ~= "table" or #tiers == 0 or totalQty <= 0 then
        return 0
    end
    local midA = math.floor((totalQty + 1) / 2)
    local midB = math.floor((totalQty + 2) / 2)
    local seen = 0
    local priceA, priceB = nil, nil
    for i = 1, #tiers do
        seen = seen + (tonumber(tiers[i].qty) or 0)
        if not priceA and seen >= midA then
            priceA = tiers[i].price
        end
        if not priceB and seen >= midB then
            priceB = tiers[i].price
            break
        end
    end
    priceA = priceA or tiers[#tiers].price
    priceB = priceB or priceA
    if totalQty % 2 == 1 then
        return priceA
    end
    return math.floor((priceA + priceB) / 2)
end

function ns.Median(samples)
    if type(samples) ~= "table" or #samples == 0 then
        return 0
    end
    local copy = {}
    for i = 1, #samples do
        copy[i] = samples[i]
    end
    table.sort(copy)
    local n = #copy
    if n % 2 == 1 then
        return copy[(n + 1) / 2]
    end
    return math.floor((copy[n / 2] + copy[n / 2 + 1]) / 2)
end

function ns.ComputeConservativeRefUnit(samples)
    if type(samples) ~= "table" or #samples == 0 then
        return 0
    end
    local copy = {}
    for i = 1, #samples do
        local value = tonumber(samples[i]) or 0
        if value > 0 then
            copy[#copy + 1] = value
        end
    end
    if #copy == 0 then
        return 0
    end
    table.sort(copy)
    local minSample = copy[1]
    local clean = {}
    if #copy >= 2 and minSample > 0 then
        local cap = minSample * 4
        for i = 1, #copy do
            if copy[i] <= cap then
                clean[#clean + 1] = copy[i]
            end
        end
    else
        clean = copy
    end
    if #clean == 0 then
        clean = copy
    end
    if #clean <= 3 then
        return ns.Median(clean)
    end
    local idx = math.max(1, math.floor((#clean + 1) * 0.25))
    return clean[idx]
end

function ns.HasBrowseScanAPI()
    local api = _G.C_AuctionHouse
    return api and api.SendBrowseQuery and api.GetBrowseResults and api.HasFullBrowseResults
end

function ns.IsAuctionHouseShown()
    local ahFrame = _G.AuctionHouseFrame
    if not ahFrame or not ahFrame.IsShown then
        return false
    end
    local ok, shown = pcall(ahFrame.IsShown, ahFrame)
    return ok and shown == true
end

function ns.GetScanCooldownRemaining(now)
    if ns.HasBrowseScanAPI() then
        return 0
    end
    local db = ns.db
    if not db then
        return 0
    end
    now = now or (time and time()) or 0
    local last = tonumber(db.lastScanAt) or 0
    if last <= 0 then
        return 0
    end
    local remain = SCAN_COOLDOWN_SEC - (now - last)
    if remain < 0 then
        return 0
    end
    return remain
end

function ns.FormatCooldown(seconds)
    seconds = math.max(0, math.floor(tonumber(seconds) or 0))
    local mins = math.floor(seconds / 60)
    local secs = seconds % 60
    return string.format("%d:%02d", mins, secs)
end

local function ItemMetaDB()
    local db = ns.db or _G.GoblinFlipDB
    if type(db) ~= "table" then
        return nil
    end
    return db
end

local function PlaceholderItemName(itemID)
    return "物品" .. tostring(itemID)
end

local function IsPlaceholderItemName(name, itemID)
    if name == nil or ns.IsSecret(name) or type(name) ~= "string" or name == "" then
        return true
    end
    return name == PlaceholderItemName(itemID)
end

local function RequestLoadItemData(itemID)
    if _G.C_Item and _G.C_Item.RequestLoadItemDataByID then
        pcall(_G.C_Item.RequestLoadItemDataByID, itemID)
    end
end

local function LiveMetaFromCompact(row)
    if type(row) ~= "table" or ns.IsSecret(row) then
        return nil
    end
    local name = row.n or row.itemName or row.name
    if name == nil or ns.IsSecret(name) or type(name) ~= "string" or name == "" then
        return nil
    end
    return {
        itemName = name,
        itemQuality = SafeNumber(row.q or row.itemQuality or row.quality) or 0,
        itemLevel = SafeNumber(row.l or row.itemLevel) or 0,
        maxStack = SafeNumber(row.s or row.maxStack),
        vendorSellPrice = SafeNumber(row.v or row.vendorSellPrice) or 0,
        classID = SafeNumber(row.c or row.classID),
        subClassID = SafeNumber(row.sc or row.subClassID),
        bindType = SafeNumber(row.b or row.bindType),
    }
end

function ns.PersistItemMeta(itemID, meta)
    itemID = SafeNumber(itemID)
    if not itemID or itemID <= 0 or type(meta) ~= "table" then
        return
    end
    if IsPlaceholderItemName(meta.itemName, itemID) then
        return
    end
    local db = ItemMetaDB()
    if not db then
        return
    end
    db.itemMeta = db.itemMeta or {}
    local prev = db.itemMeta[itemID] or db.itemMeta[tostring(itemID)]
    local row = {
        n = meta.itemName,
        q = meta.itemQuality,
        l = meta.itemLevel,
        s = meta.maxStack,
        v = meta.vendorSellPrice,
        c = meta.classID,
        sc = meta.subClassID,
        b = meta.bindType,
    }
    if type(prev) == "table" then
        if row.s == nil then
            row.s = prev.s
        end
        if row.c == nil then
            row.c = prev.c
        end
        if row.sc == nil then
            row.sc = prev.sc
        end
        if row.b == nil then
            row.b = prev.b
        end
        if row.l == nil then
            row.l = prev.l
        end
    end
    db.itemMeta[itemID] = row
end

local function LookupStoredItemMeta(itemID)
    local db = ItemMetaDB()
    if not db then
        return nil, false
    end
    if type(db.itemMeta) == "table" then
        local row = db.itemMeta[itemID] or db.itemMeta[tostring(itemID)]
        local meta = LiveMetaFromCompact(row)
        if meta and not IsPlaceholderItemName(meta.itemName, itemID) then
            return meta, false
        end
    end
    if type(db.lastSnapshot) == "table" then
        local snap = db.lastSnapshot[itemID] or db.lastSnapshot[tostring(itemID)]
        if type(snap) == "table" and not ns.IsSecret(snap) and not IsPlaceholderItemName(snap.name, itemID) then
            if snap.vendorSellPrice ~= nil or snap.quality ~= nil then
                return {
                    itemName = snap.name,
                    itemQuality = SafeNumber(snap.quality) or 0,
                    itemLevel = SafeNumber(snap.itemLevel) or 0,
                    maxStack = SafeNumber(snap.maxStack),
                    vendorSellPrice = SafeNumber(snap.vendorSellPrice) or 0,
                    classID = SafeNumber(snap.classID),
                    subClassID = SafeNumber(snap.subClassID),
                    bindType = SafeNumber(snap.bindType),
                }, true
            end
        end
    end
    return nil, false
end

function ns.LookupBrowseItemKeyInfo(itemKey)
    if itemKey == nil or ns.IsSecret(itemKey) or type(itemKey) ~= "table" then
        return nil
    end
    local api = _G.C_AuctionHouse
    if not api or not api.GetItemKeyInfo then
        return nil
    end
    local ok, info = pcall(api.GetItemKeyInfo, itemKey)
    if not ok or info == nil or ns.IsSecret(info) or type(info) ~= "table" then
        return nil
    end
    local itemName = SafeString(info.itemName)
    local quality = SafeNumber(info.quality)
    if (not itemName or itemName == "") and quality == nil then
        return nil
    end
    return {
        itemName = itemName,
        itemQuality = quality,
    }
end

function ns.LookupItemMeta(itemID)
    itemID = SafeNumber(itemID)
    if not itemID or itemID <= 0 then
        return nil, false
    end
    local getter = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    local itemName, itemQuality, itemLevel, itemStackCount, sellPrice, classID, subClassID, bindType
    local liveOK = false
    if getter then
        local ok
        ok, itemName, _, itemQuality, itemLevel, _, _, _, itemStackCount, _, _, sellPrice, classID, subClassID, bindType = pcall(getter, itemID)
        if ok and not (ns.IsSecret(itemName) or ns.IsSecret(itemQuality) or ns.IsSecret(itemLevel) or ns.IsSecret(itemStackCount) or ns.IsSecret(sellPrice) or ns.IsSecret(classID) or ns.IsSecret(subClassID) or ns.IsSecret(bindType)) then
            liveOK = true
        end
    end
    if liveOK and itemName then
        local meta = {
            itemName = itemName,
            itemQuality = SafeNumber(itemQuality) or 0,
            itemLevel = SafeNumber(itemLevel) or 0,
            maxStack = SafeNumber(itemStackCount),
            vendorSellPrice = SafeNumber(sellPrice) or 0,
            classID = SafeNumber(classID),
            subClassID = SafeNumber(subClassID),
            bindType = SafeNumber(bindType),
        }
        ns.PersistItemMeta(itemID, meta)
        return meta, false
    end
    RequestLoadItemData(itemID)
    local stored, pending = LookupStoredItemMeta(itemID)
    if stored then
        return stored, pending
    end
    return nil, true
end

function ns.ResetItemMetaCache()
    scanState.itemMetaCache = {}
end

function ns.LookupItemMetaCached(itemID)
    itemID = SafeNumber(itemID)
    if not itemID or itemID <= 0 then
        return nil, false
    end
    local cache = scanState.itemMetaCache
    if type(cache) ~= "table" then
        cache = {}
        scanState.itemMetaCache = cache
    end
    local cached = cache[itemID]
    if cached then
        return cached.meta, cached.pending
    end
    local meta, pending = ns.LookupItemMeta(itemID)
    cache[itemID] = {
        meta = meta,
        pending = pending and true or false,
    }
    return meta, pending
end

function ns.ComputeReplicateUnitBuyout(buyoutPrice, count, record)
    buyoutPrice = math.floor(tonumber(buyoutPrice) or 0)
    count = math.floor(tonumber(count) or 0)
    if buyoutPrice <= 0 or count <= 0 then
        return 0
    end
    -- 不可堆叠分组挂单：buyoutPrice 已是单件一口价，count 是同价条数。
    if count > 1 and ns.IsNonStackable and ns.IsNonStackable(record) then
        return buyoutPrice
    end
    return math.floor(buyoutPrice / count)
end

function ns.ParseItemSuffix(link)
    if not link or ns.IsSecret(link) or type(link) ~= "string" then
        return 0
    end
    local suffix = link:match("item:%-?%d+:%-?%d+:%-?%d+:%-?%d+:%-?%d+:%-?%d+:(%-?%d+)")
    return tonumber(suffix) or 0
end

function ns.ReadReplicateItemLink(index)
    local api = _G.C_AuctionHouse
    if not api or not api.GetReplicateItemLink then
        return nil
    end
    local ok, link = pcall(api.GetReplicateItemLink, index)
    if not ok or ns.IsSecret(link) then
        return nil
    end
    return link
end

function ns.ReadReplicateItem(index)
    local api = _G.C_AuctionHouse
    if not api or not api.GetReplicateItemInfo then
        return nil
    end
    local ok, name, texture, count, quality, usable, level, levelType, minBid, minIncrement, buyoutPrice, bidAmount, highBidder, bidderFullName, owner, ownerFullName, saleStatus, itemID, hasAllInfo =
        pcall(api.GetReplicateItemInfo, index)
    if not ok then
        return nil
    end
    count = SafeNumber(count)
    buyoutPrice = SafeNumber(buyoutPrice)
    itemID = SafeNumber(itemID)
    quality = SafeNumber(quality)
    saleStatus = SafeNumber(saleStatus)
    name = SafeString(name)
    -- 纯一口价市场：没有有效 buyoutPrice 的挂单直接忽略，不使用 minBid。
    if not count or count <= 0 or not buyoutPrice or buyoutPrice <= 0 or not itemID or itemID <= 0 then
        return nil
    end
    if saleStatus ~= nil and saleStatus ~= 0 then
        return nil
    end
    -- 先取物品缓存，再按 maxStack 决定是否除以 count。金矿石 3 个 2697 -> 899。
    local meta, pending = ns.LookupItemMetaCached(itemID)
    local unitBuyout = ns.ComputeReplicateUnitBuyout(buyoutPrice, count, {
        maxStack = meta and meta.maxStack,
        classID = meta and meta.classID,
    })
    if unitBuyout <= 0 then
        return nil
    end
    local link = ns.ReadReplicateItemLink(index)
    local suffixID = ns.ParseItemSuffix(link)
    local listing = {
        index = index,
        itemID = itemID,
        suffixID = suffixID,
        itemLink = link,
        name = (meta and meta.itemName) or name or ("物品" .. tostring(itemID)),
        count = count,
        quality = (meta and meta.itemQuality) or quality or 0,
        buyoutPrice = buyoutPrice,
        unitBuyout = unitBuyout,
        vendorSellPrice = meta and meta.vendorSellPrice or 0,
        classID = meta and meta.classID or nil,
        subClassID = meta and meta.subClassID or nil,
        itemLevel = meta and meta.itemLevel or nil,
        maxStack = meta and meta.maxStack or nil,
        bindType = meta and meta.bindType or nil,
        texture = SafeNumber(texture),
        pendingItem = pending and true or false,
        hasAllInfo = hasAllInfo,
    }
    return listing
end

function ns.BeginAggregation()
    scanState.aggregates = {}
    scanState.pendingItems = {}
    ns.ResetItemMetaCache()
    scanState.finalizing = false
    scanState.finalizeIDs = {}
    scanState.finalizeIndex = 1
    scanState.finalizePhase = nil
    scanState.finalizeNow = 0
    scanState.browseIngestedCount = 0
    scanState.browseKindCount = 0
    scanState.verifiedCandidates = {}
    scanState.browseVerifyRetryPasses = 0
    scanState.hadPendingAtComplete = false
    scanState.heatmapManualPending = false
    return scanState.aggregates
end

local function ListingIsCheaper(listing, current)
    if type(current) ~= "table" then
        return true
    end
    local unit = tonumber(listing.unitBuyout) or 0
    local curUnit = tonumber(current.unitBuyout) or 0
    if unit ~= curUnit then
        return unit < curUnit
    end
    return (tonumber(listing.buyoutPrice) or 0) < (tonumber(current.buyoutPrice) or 0)
end

local function RememberCheapestListing(bucket, listing)
    if ListingIsCheaper(listing, bucket.cheapestListing) then
        bucket.cheapestListing = listing
    end
    bucket.listings = bucket.listings or {}
    bucket.listings[1] = bucket.cheapestListing
    bucket.listings[2] = nil
end

function ns.IngestListing(listing, aggregates)
    aggregates = aggregates or scanState.aggregates
    if type(listing) ~= "table" then
        return
    end
    local itemID = SafeNumber(listing.itemID)
    local count = SafeNumber(listing.count)
    local buyout = SafeNumber(listing.buyoutPrice)
    if not itemID or itemID <= 0 or not count or count <= 0 or not buyout or buyout <= 0 then
        return
    end
    local unit = listing.unitBuyout
    if unit == nil then
        unit = ns.ComputeReplicateUnitBuyout(buyout, count, listing)
    else
        unit = math.floor(unit)
    end
    if unit <= 0 then
        return
    end
    listing.unitBuyout = unit
    local bucket = aggregates[itemID]
    if not bucket then
        bucket = {
            itemID = itemID,
            name = listing.name,
            listingCount = 0,
            totalQty = 0,
            minUnit = nil,
            medianUnit = nil,
            minUnitBuyout = nil,
            secondUnitBuyout = nil,
            listings = {},
            cheapestListing = nil,
            tierQty = {},
            tiers = {},
            classID = listing.classID,
            subClassID = listing.subClassID,
            vendorSellPrice = listing.vendorSellPrice or 0,
            quality = listing.quality or 0,
            itemLevel = listing.itemLevel or 0,
            maxStack = listing.maxStack,
            bindType = listing.bindType,
            pendingItem = false,
            hasRandomSuffix = false,
        }
        aggregates[itemID] = bucket
    end
    if listing.suffixID and listing.suffixID ~= 0 then
        bucket.hasRandomSuffix = true
    end
    bucket.listingCount = bucket.listingCount + 1
    bucket.totalQty = bucket.totalQty + count
    bucket.tierQty[unit] = (bucket.tierQty[unit] or 0) + count
    RememberCheapestListing(bucket, listing)
    if listing.name and listing.name ~= "" then
        bucket.name = listing.name
    end
    if listing.classID then
        bucket.classID = listing.classID
    end
    if listing.vendorSellPrice and listing.vendorSellPrice > 0 then
        bucket.vendorSellPrice = listing.vendorSellPrice
    end
    if listing.quality and listing.quality > (bucket.quality or 0) then
        bucket.quality = listing.quality
    end
    if listing.itemLevel and listing.itemLevel > (bucket.itemLevel or 0) then
        bucket.itemLevel = listing.itemLevel
    end
    if listing.maxStack then
        bucket.maxStack = listing.maxStack
    end
    if listing.bindType ~= nil then
        bucket.bindType = listing.bindType
    end
    if listing.pendingItem then
        bucket.pendingItem = true
        scanState.pendingItems[itemID] = true
    end
end

function ns.FinalizeBucket(bucket)
    if type(bucket) ~= "table" then
        return bucket
    end
    local prices = {}
    for price in pairs(bucket.tierQty or {}) do
        prices[#prices + 1] = price
    end
    table.sort(prices)
    local tiers = {}
    for i = 1, #prices do
        local price = prices[i]
        tiers[i] = { price = price, qty = bucket.tierQty[price] }
    end
    bucket.tiers = tiers
    bucket.minUnit = prices[1]
    bucket.minUnitBuyout = prices[1]
    bucket.secondUnitBuyout = prices[2]
    bucket.medianUnit = ns.QuantityMedian(tiers, bucket.totalQty)
    local cheapest = bucket.cheapestListing
    if type(cheapest) ~= "table" and type(bucket.listings) == "table" then
        cheapest = bucket.listings[1]
    end
    if type(cheapest) == "table" then
        cheapest.listingCount = bucket.listingCount
        cheapest.name = cheapest.name or bucket.name
        cheapest.classID = cheapest.classID or bucket.classID
        cheapest.vendorSellPrice = cheapest.vendorSellPrice or bucket.vendorSellPrice
        bucket.cheapestListing = cheapest
        bucket.listings = { cheapest }
    else
        bucket.listings = {}
    end
    bucket.unitPrices = nil
    return bucket
end

function ns.FinalizeAggregates(aggregates)
    aggregates = aggregates or scanState.aggregates
    for _, bucket in pairs(aggregates) do
        ns.FinalizeBucket(bucket)
    end
    return aggregates
end

local function CopyTiers(tiers, maxCount)
    local out = {}
    if type(tiers) ~= "table" then
        return out
    end
    local n = #tiers
    maxCount = tonumber(maxCount)
    if maxCount and maxCount > 0 and n > maxCount then
        n = maxCount
    end
    for i = 1, n do
        local tier = tiers[i]
        out[i] = {
            price = tonumber(tier.price) or 0,
            qty = tonumber(tier.qty) or 0,
        }
    end
    return out
end

local function HeatmapNow(now)
    if now ~= nil then
        return math.floor(tonumber(now) or 0)
    end
    if _G.time then
        return math.floor(tonumber(time()) or 0)
    end
    return 0
end

function ns.HeatmapSlot(now)
    now = HeatmapNow(now)
    return math.floor(now / HEATMAP_SLOT_SEC) * HEATMAP_SLOT_SEC
end

local function HeatmapFrameAt(samples, slot)
    if type(samples) ~= "table" then
        return nil
    end
    local frame = samples[slot]
    if type(frame) ~= "table" then
        frame = samples[tostring(slot)]
    end
    if type(frame) ~= "table" then
        return nil
    end
    return frame
end

function ns.HeatmapSlotFilled(db, slot)
    db = db or ns.db
    if type(db) ~= "table" then
        return false
    end
    slot = slot or ns.HeatmapSlot()
    return HeatmapFrameAt(db.heatmapSamples, slot) ~= nil
end

local function CollectWatchlistSet(db)
    local set = {}
    local ids = nil
    if ns.GetWatchlistIDs then
        ids = ns.GetWatchlistIDs(db)
    elseif ns.GetWatchlist then
        ids = ns.GetWatchlist(db)
    end
    if type(ids) ~= "table" then
        return set
    end
    for i = 1, #ids do
        local itemID = tonumber(ids[i])
        if itemID and itemID > 0 then
            set[itemID] = true
        end
    end
    return set
end

function ns.PruneHeatmapSamples(db)
    db = db or ns.db
    if type(db) ~= "table" or type(db.heatmapSamples) ~= "table" then
        return 0
    end
    local maxSlots = math.max(1, math.floor(tonumber(ns.HEATMAP_MAX_SLOTS) or HEATMAP_MAX_SLOTS))
    local slots = {}
    for key in pairs(db.heatmapSamples) do
        local slot = tonumber(key)
        if slot then
            slots[#slots + 1] = math.floor(slot)
        else
            db.heatmapSamples[key] = nil
        end
    end
    table.sort(slots)
    local extra = #slots - maxSlots
    local removed = 0
    if extra > 0 then
        for i = 1, extra do
            local slot = slots[i]
            db.heatmapSamples[slot] = nil
            db.heatmapSamples[tostring(slot)] = nil
            removed = removed + 1
        end
    end
    return removed
end

function ns.SanitizeHeatmapSamples(db)
    db = db or ns.db
    if type(db) ~= "table" then
        return
    end
    if type(db.heatmapSamples) ~= "table" then
        db.heatmapSamples = {}
        return
    end
    local cleaned = {}
    for key, frame in pairs(db.heatmapSamples) do
        local slot = tonumber(key)
        if slot and type(frame) == "table" then
            slot = math.floor(slot)
            slot = math.floor(slot / HEATMAP_SLOT_SEC) * HEATMAP_SLOT_SEC
            local watch = {}
            if type(frame.w) == "table" then
                for itemKey, row in pairs(frame.w) do
                    local itemID = tonumber(itemKey)
                    if itemID and itemID > 0 and type(row) == "table" then
                        watch[itemID] = {
                            m = math.max(0, math.floor(tonumber(row.m) or 0)),
                            q = math.max(0, math.floor(tonumber(row.q) or 0)),
                        }
                    end
                end
            end
            local src = frame.src
            if src ~= "auto" then
                src = "manual"
            end
            cleaned[slot] = {
                t = math.max(0, math.floor(tonumber(frame.t) or slot)),
                s = slot,
                src = src,
                kinds = math.max(0, math.floor(tonumber(frame.kinds) or 0)),
                qty = math.max(0, math.floor(tonumber(frame.qty) or 0)),
                belowVendor = math.max(0, math.floor(tonumber(frame.belowVendor) or 0)),
                w = watch,
            }
        end
    end
    db.heatmapSamples = cleaned
    ns.PruneHeatmapSamples(db)
end

function ns.BuildHeatmapFrame(aggregates, src, now)
    now = HeatmapNow(now)
    local slot = ns.HeatmapSlot(now)
    local kinds = 0
    local qty = 0
    local belowVendor = 0
    local watch = {}
    local watchSet = CollectWatchlistSet(ns.db)
    for itemID, bucket in pairs(aggregates or {}) do
        if type(bucket) == "table" then
            kinds = kinds + 1
            local totalQty = math.max(0, math.floor(tonumber(bucket.totalQty) or 0))
            qty = qty + totalQty
            local minUnit = tonumber(bucket.minUnit) or tonumber(bucket.minUnitBuyout) or 0
            local vendor = tonumber(bucket.vendorSellPrice) or 0
            if vendor > 0 and minUnit > 0 and vendor > minUnit then
                belowVendor = belowVendor + 1
            end
            local id = tonumber(bucket.itemID) or tonumber(itemID)
            if id and watchSet[id] and minUnit > 0 then
                watch[id] = {
                    m = math.floor(minUnit),
                    q = totalQty,
                }
            end
        end
    end
    if src ~= "auto" then
        src = "manual"
    end
    return {
        t = now,
        s = slot,
        src = src,
        kinds = kinds,
        qty = qty,
        belowVendor = belowVendor,
        w = watch,
    }
end

function ns.RecordHeatmapSample(aggregates, src, now)
    local db = ns.db
    if type(db) ~= "table" then
        return false
    end
    if type(db.heatmapSamples) ~= "table" then
        db.heatmapSamples = {}
    end
    now = HeatmapNow(now)
    local slot = ns.HeatmapSlot(now)
    if ns.HeatmapSlotFilled(db, slot) then
        return false
    end
    db.heatmapSamples[slot] = ns.BuildHeatmapFrame(aggregates, src, now)
    ns.PruneHeatmapSamples(db)
    return true
end

function ns.MergeLastSnapshot(db, aggregates, scanAt, source)
    db = db or ns.db
    if type(db) ~= "table" then
        return
    end
    db.lastSnapshot = db.lastSnapshot or {}
    db.history = db.history or {}
    scanAt = scanAt or ((time and time()) or 0)
    for itemID, bucket in pairs(aggregates or {}) do
        if type(bucket) == "table" then
            local pending = bucket.pendingItem == true
            if not pending and type(bucket.cheapestListing) == "table" then
                pending = bucket.cheapestListing.pendingItem == true
            end
            local prev = db.lastSnapshot[itemID] or db.lastSnapshot[tostring(itemID)]
            local snap = {
                itemID = bucket.itemID or itemID,
                name = bucket.name,
                minUnit = bucket.minUnit or bucket.minUnitBuyout,
                medianUnit = bucket.medianUnit,
                listingCount = bucket.listingCount,
                totalQty = bucket.totalQty,
                vendorSellPrice = bucket.vendorSellPrice,
                quality = bucket.quality,
                classID = bucket.classID,
                subClassID = bucket.subClassID,
                itemLevel = bucket.itemLevel,
                maxStack = bucket.maxStack,
                bindType = bucket.bindType,
                tiers = CopyTiers(bucket.tiers, MAX_SAVED_TIERS),
                scannedAt = scanAt,
                source = source or "scan",
            }
            if pending and type(prev) == "table" then
                if IsPlaceholderItemName(snap.name, itemID) and not IsPlaceholderItemName(prev.name, itemID) then
                    snap.name = prev.name
                end
                if (snap.vendorSellPrice == nil or snap.vendorSellPrice == 0) and tonumber(prev.vendorSellPrice) and tonumber(prev.vendorSellPrice) > 0 then
                    snap.vendorSellPrice = prev.vendorSellPrice
                end
                if (snap.quality == nil or snap.quality == 0) and tonumber(prev.quality) and tonumber(prev.quality) > 0 then
                    snap.quality = prev.quality
                end
                if snap.classID == nil and prev.classID ~= nil then
                    snap.classID = prev.classID
                end
                if snap.subClassID == nil and prev.subClassID ~= nil then
                    snap.subClassID = prev.subClassID
                end
                if snap.maxStack == nil and prev.maxStack ~= nil then
                    snap.maxStack = prev.maxStack
                end
                if snap.bindType == nil and prev.bindType ~= nil then
                    snap.bindType = prev.bindType
                end
                if (snap.itemLevel == nil or snap.itemLevel == 0) and tonumber(prev.itemLevel) and tonumber(prev.itemLevel) > 0 then
                    snap.itemLevel = prev.itemLevel
                end
            end
            db.lastSnapshot[itemID] = snap
            db.history[itemID] = {
                minUnit = snap.minUnit,
                medianUnit = snap.medianUnit,
                listingCount = snap.listingCount,
                totalQty = snap.totalQty,
                lastSeenAt = scanAt,
                source = snap.source,
            }
        end
    end
end

function ns.UpdatePriceHistory(db, aggregates, scanAt)
    db = db or ns.db
    if type(db) ~= "table" then
        return
    end
    db.priceHistory = db.priceHistory or {}
    db.history = db.history or {}
    scanAt = scanAt or ((time and time()) or 0)
    for itemID, bucket in pairs(aggregates or {}) do
        local unit = bucket.minUnit or bucket.minUnitBuyout
        if unit and unit > 0 then
            local hist = db.priceHistory[itemID]
            if type(hist) ~= "table" then
                hist = { samples = {}, medianUnit = 0, seenScans = 0, lastScanAt = 0 }
                db.priceHistory[itemID] = hist
            end
            hist.samples = hist.samples or {}
            local hourBucket = math.floor(scanAt / 3600)
            if hist.lastHourBucket == hourBucket and #hist.samples > 0 then
                local lastSample = tonumber(hist.samples[#hist.samples]) or unit
                hist.samples[#hist.samples] = math.min(lastSample, unit)
            else
                hist.samples[#hist.samples + 1] = unit
                while #hist.samples > HISTORY_CAP do
                    table.remove(hist.samples, 1)
                end
            end
            hist.lastHourBucket = hourBucket
            hist.medianUnit = ns.ComputeConservativeRefUnit(hist.samples)
            hist.seenScans = #hist.samples
            hist.lastScanAt = scanAt
            local rich = db.history[itemID]
            if type(rich) ~= "table" then
                rich = {}
                db.history[itemID] = rich
            end
            rich.minUnit = unit
            rich.medianUnit = hist.medianUnit
            rich.listingCount = bucket.listingCount
            rich.totalQty = bucket.totalQty
            rich.tiers = nil
            rich.lastSeenAt = scanAt
        end
    end
end

function ns.ReevaluatePendingItems()
    local aggregates = scanState.aggregates
    local stillPending = false
    for itemID in pairs(scanState.pendingItems) do
        if type(scanState.itemMetaCache) == "table" then
            scanState.itemMetaCache[itemID] = nil
        end
        local meta, pending = ns.LookupItemMeta(itemID)
        local bucket = aggregates[itemID]
        if (pending or not meta) and not (meta and bucket) then
            stillPending = true
        end
        if meta and bucket then
            bucket.name = meta.itemName or bucket.name
            bucket.classID = meta.classID or bucket.classID
            bucket.subClassID = meta.subClassID or bucket.subClassID
            bucket.vendorSellPrice = meta.vendorSellPrice or bucket.vendorSellPrice
            bucket.quality = meta.itemQuality or bucket.quality
            bucket.itemLevel = meta.itemLevel or bucket.itemLevel
            bucket.maxStack = meta.maxStack or bucket.maxStack
            if meta.bindType ~= nil then
                bucket.bindType = meta.bindType
            end
            local listings = bucket.listings or {}
            for i = 1, #listings do
                local listing = listings[i]
                listing.name = meta.itemName or listing.name
                listing.classID = meta.classID or listing.classID
                listing.subClassID = meta.subClassID or listing.subClassID
                listing.vendorSellPrice = meta.vendorSellPrice or listing.vendorSellPrice
                listing.quality = meta.itemQuality or listing.quality
                listing.itemLevel = meta.itemLevel or listing.itemLevel
                listing.maxStack = meta.maxStack or listing.maxStack
                if meta.bindType ~= nil then
                    listing.bindType = meta.bindType
                end
                listing.pendingItem = pending and true or false
            end
            if type(bucket.cheapestListing) == "table" then
                local listing = bucket.cheapestListing
                listing.name = meta.itemName or listing.name
                listing.classID = meta.classID or listing.classID
                listing.subClassID = meta.subClassID or listing.subClassID
                listing.vendorSellPrice = meta.vendorSellPrice or listing.vendorSellPrice
                listing.quality = meta.itemQuality or listing.quality
                listing.itemLevel = meta.itemLevel or listing.itemLevel
                listing.maxStack = meta.maxStack or listing.maxStack
                if meta.bindType ~= nil then
                    listing.bindType = meta.bindType
                end
                listing.pendingItem = pending and true or false
            end
            local live = ns.lastAggregates and ns.lastAggregates[itemID]
            if type(live) == "table" and live ~= bucket then
                live.name = meta.itemName or live.name
                live.classID = meta.classID or live.classID
                live.subClassID = meta.subClassID or live.subClassID
                live.vendorSellPrice = meta.vendorSellPrice or live.vendorSellPrice
                live.quality = meta.itemQuality or live.quality
                live.itemLevel = meta.itemLevel or live.itemLevel
                live.maxStack = meta.maxStack or live.maxStack
                if meta.bindType ~= nil then
                    live.bindType = meta.bindType
                end
            end
            if pending then
                stillPending = true
            else
                bucket.pendingItem = false
                scanState.pendingItems[itemID] = nil
            end
        end
    end
    if ns.db then
        ns.MergeLastSnapshot(ns.db, aggregates, scanState.finalizeNow or ((time and time()) or 0), scanState.source or "scan")
    end
    return not stillPending
end

function ns.SnapshotPriceHistory(db)
    local snap = {}
    if type(db) ~= "table" or type(db.priceHistory) ~= "table" then
        return snap
    end
    for itemID, hist in pairs(db.priceHistory) do
        if type(hist) == "table" then
            local samples = {}
            if type(hist.samples) == "table" then
                for i = 1, #hist.samples do
                    samples[i] = hist.samples[i]
                end
            end
            snap[itemID] = {
                samples = samples,
                medianUnit = hist.medianUnit,
                seenScans = hist.seenScans,
                lastScanAt = hist.lastScanAt,
                lastHourBucket = hist.lastHourBucket,
            }
        end
    end
    return snap
end

function ns.RecomputeDeals()
    local settings = ns.BuildArbitrageSettings(ns.db)
    local history = ns.evalPriceHistory or (ns.db and ns.db.priceHistory)
    ns.lastDeals = ns.EvaluateScan(ns.lastAggregates or scanState.aggregates, history, settings)
    return ns.lastDeals
end

local function PreciseScanRunning()
    return ns.IsWatchlistScanRunning and ns.IsWatchlistScanRunning()
end

local function PublishDeals()
    if scanState.heatmapOnly then
        return
    end
    -- 精准复核进行中时 lastAggregates 已被真实盘口改写，禁止用浏览桶整表覆盖。
    if not PreciseScanRunning() then
        ns.lastAggregates = scanState.aggregates
    end
    ns.RecomputeDeals()
    if ns.RefreshFlipPanel then
        ns:RefreshFlipPanel()
    end
end

local function CollectAggregateIDs(aggregates)
    local ids = {}
    for itemID in pairs(aggregates or {}) do
        ids[#ids + 1] = itemID
    end
    return ids
end

local function PersistScanSlice(ids, startIndex, lastIndex, scanAt)
    if not ns.db then
        return
    end
    local slice = {}
    local aggregates = scanState.aggregates or {}
    for i = startIndex, lastIndex do
        local itemID = ids[i]
        slice[itemID] = aggregates[itemID]
    end
    if scanState.heatmapOnly then
        ns.MergeLastSnapshot(ns.db, slice, scanAt, scanState.source or "browse")
        return
    end
    ns.UpdatePriceHistory(ns.db, slice, scanAt)
    ns.MergeLastSnapshot(ns.db, slice, scanAt, scanState.source or "replicate")
end

local function MaybeStartBrowseVerify()
    if scanState.heatmapOnly then
        return false
    end
    if scanState.source ~= "browse" then
        return false
    end
    if not (ns.HasPreciseSearchAPI and ns.HasPreciseSearchAPI()) then
        return false
    end
    if not (ns.IsAuctionHouseShown and ns.IsAuctionHouseShown()) then
        return false
    end
    if not ns.CollectBrowseVerifyCandidates or not ns.StartCandidateVerifyScan then
        return false
    end
    local settings = nil
    if ns.GetArbitrageSettings then
        settings = ns.GetArbitrageSettings()
    elseif ns.BuildArbitrageSettings then
        settings = ns.BuildArbitrageSettings(ns.db)
    end
    local history = ns.evalPriceHistory or (ns.db and ns.db.priceHistory)
    local candidates = ns.CollectBrowseVerifyCandidates(scanState.aggregates, history, settings)
    if type(candidates) ~= "table" or #candidates <= 0 then
        return false
    end
    scanState.verifiedCandidates = scanState.verifiedCandidates or {}
    local fresh = {}
    for i = 1, #candidates do
        local itemID = tonumber(candidates[i])
        if itemID and not scanState.verifiedCandidates[itemID] then
            fresh[#fresh + 1] = itemID
        end
    end
    if #fresh <= 0 then
        return false
    end
    ns:Print("全服扫描完成，开始精准复核 " .. tostring(#fresh) .. " 件候选...")
    if ns.SetScanStatus then
        ns:SetScanStatus("精准复核中 1/" .. tostring(#fresh) .. "...")
    end
    local started = ns.StartCandidateVerifyScan(fresh) and true or false
    if started then
        for i = 1, #fresh do
            scanState.verifiedCandidates[fresh[i]] = true
        end
    end
    return started
end

local function MaybeRetryBrowseVerifyAfterReeval()
    if scanState.source ~= "browse" then
        return false
    end
    if PreciseScanRunning() then
        return false
    end
    if not scanState.hadPendingAtComplete then
        return false
    end
    local passes = tonumber(scanState.browseVerifyRetryPasses) or 0
    if passes >= 2 then
        return false
    end
    scanState.browseVerifyRetryPasses = passes + 1
    return MaybeStartBrowseVerify()
end

local function RecordCompletedHeatmap(src)
    if not ns.RecordHeatmapSample then
        return false
    end
    return ns.RecordHeatmapSample(scanState.aggregates, src, scanState.finalizeNow)
end

local function AfterPendingItemsResolved()
    ns.ReevaluatePendingItems()
    if not PreciseScanRunning() then
        PublishDeals()
    end
    scanState.reeval = false
    if scanState.heatmapManualPending then
        scanState.heatmapManualPending = false
        RecordCompletedHeatmap("manual")
    end
    MaybeRetryBrowseVerifyAfterReeval()
end

local function CompleteScan()
    local heatmapOnly = scanState.heatmapOnly == true
    scanState.processing = false
    scanState.waiting = false
    scanState.finalizing = false
    scanState.finalizePhase = nil
    if heatmapOnly then
        RecordCompletedHeatmap("auto")
        scanState.heatmapOnly = false
        scanState.heatmapManualPending = false
        scanState.reeval = false
        scanState.pendingItems = {}
        return
    end
    if ns.db then
        ns.db.lastScanAt = scanState.finalizeNow or ((time and time()) or 0)
    end
    scanState.hadPendingAtComplete = next(scanState.pendingItems) ~= nil
    if scanState.hadPendingAtComplete then
        scanState.heatmapManualPending = true
    else
        RecordCompletedHeatmap("manual")
    end
    if scanState.hadPendingAtComplete then
        scanState.reeval = true
        if _G.C_Timer and _G.C_Timer.After then
            _G.C_Timer.After(0.6, function()
                if scanState.reeval then
                    AfterPendingItemsResolved()
                end
            end)
        else
            AfterPendingItemsResolved()
        end
    end
    if PreciseScanRunning() or MaybeStartBrowseVerify() then
        return
    end
    local dealCount = ns.lastDeals and #ns.lastDeals or 0
    ns:Print("扫描完成，发现 " .. tostring(dealCount) .. " 条可捡漏挂单。")
    if ns.SetScanStatus then
        ns:SetScanStatus("扫描完成 " .. tostring(dealCount) .. " 条")
    end
end

local function PublishScanDeals()
    if scanState.heatmapOnly then
        return
    end
    -- 先按扫描前的历史估价，再写入本次最低价，避免当次低价把参考中位价拉低。
    ns.evalPriceHistory = ns.SnapshotPriceHistory(ns.db)
    PublishDeals()
end

function ns.FinishScan()
    scanState.waiting = false
    scanState.finalizing = false
    ns.FinalizeAggregates(scanState.aggregates)
    scanState.finalizeNow = (time and time()) or 0
    PublishScanDeals()
    if ns.db then
        if scanState.heatmapOnly then
            ns.MergeLastSnapshot(ns.db, scanState.aggregates, scanState.finalizeNow, scanState.source or "browse")
        else
            ns.UpdatePriceHistory(ns.db, scanState.aggregates, scanState.finalizeNow)
            ns.MergeLastSnapshot(ns.db, scanState.aggregates, scanState.finalizeNow, scanState.source or "replicate")
        end
    end
    CompleteScan()
end

local function SetFinalizeStatus()
    local ids = scanState.finalizeIDs or {}
    local total = #ids
    local done = math.max(0, (scanState.finalizeIndex or 1) - 1)
    local pct = 0
    if total > 0 then
        pct = math.floor((done / total) * 100)
        if pct > 100 then
            pct = 100
        end
    else
        pct = 100
    end
    if scanState.finalizePhase == "persist" then
        pct = 50 + math.floor(pct / 2)
        if pct > 100 then
            pct = 100
        end
    else
        pct = math.floor(pct / 2)
    end
    if scanState.heatmapOnly then
        return
    end
    if ns.SetScanStatus then
        ns:SetScanStatus("整理盘口 " .. tostring(pct) .. "%")
    end
end

function ns.ProcessFinishChunk()
    if not scanState.finalizing then
        return false
    end
    local ids = scanState.finalizeIDs or {}
    local total = #ids
    local startIndex = scanState.finalizeIndex or 1
    if scanState.finalizePhase == "finalize" then
        local last = math.min(total, startIndex + FINALIZE_CHUNK_SIZE - 1)
        local aggregates = scanState.aggregates or {}
        for i = startIndex, last do
            ns.FinalizeBucket(aggregates[ids[i]])
        end
        scanState.finalizeIndex = last + 1
        SetFinalizeStatus()
        if scanState.finalizeIndex <= total then
            if _G.C_Timer and _G.C_Timer.After then
                _G.C_Timer.After(0, function()
                    ns.ProcessFinishChunk()
                end)
            else
                return ns.ProcessFinishChunk()
            end
            return false
        end
        PublishScanDeals()
        scanState.finalizePhase = "persist"
        scanState.finalizeIndex = 1
        if total <= 0 then
            CompleteScan()
            return true
        end
        if _G.C_Timer and _G.C_Timer.After then
            _G.C_Timer.After(0, function()
                ns.ProcessFinishChunk()
            end)
            return false
        end
        return ns.ProcessFinishChunk()
    end
    if scanState.finalizePhase == "persist" then
        local last = math.min(total, startIndex + FINALIZE_CHUNK_SIZE - 1)
        if total > 0 then
            PersistScanSlice(ids, startIndex, last, scanState.finalizeNow)
        end
        scanState.finalizeIndex = last + 1
        SetFinalizeStatus()
        if scanState.finalizeIndex <= total then
            if _G.C_Timer and _G.C_Timer.After then
                _G.C_Timer.After(0, function()
                    ns.ProcessFinishChunk()
                end)
            else
                return ns.ProcessFinishChunk()
            end
            return false
        end
        CompleteScan()
        return true
    end
    CompleteScan()
    return true
end

function ns.BeginChunkedFinishScan()
    scanState.waiting = false
    scanState.processing = true
    scanState.finalizing = true
    scanState.finalizeNow = (time and time()) or 0
    scanState.finalizeIDs = CollectAggregateIDs(scanState.aggregates)
    scanState.finalizeIndex = 1
    scanState.finalizePhase = "finalize"
    if ns.SetScanStatus and not scanState.heatmapOnly then
        ns:SetScanStatus("整理盘口 0%")
    end
    return ns.ProcessFinishChunk()
end

function ns.ProcessScanChunk(chunkSize)
    if not scanState.processing then
        return false
    end
    chunkSize = chunkSize or CHUNK_SIZE
    local total = scanState.total
    local startIndex = scanState.index
    local last = math.min(total - 1, startIndex + chunkSize - 1)
    for i = startIndex, last do
        local listing = ns.ReadReplicateItem(i)
        if listing then
            ns.IngestListing(listing, scanState.aggregates)
        end
    end
    scanState.index = last + 1
    local done = scanState.index >= total
    local pct = 0
    if total > 0 then
        pct = math.floor((scanState.index / total) * 100)
        if pct > 100 then
            pct = 100
        end
    end
    if ns.SetScanStatus and not scanState.heatmapOnly then
        ns:SetScanStatus("扫描中 " .. tostring(pct) .. "%...")
    end
    if done then
        if _G.C_Timer and _G.C_Timer.After then
            ns.BeginChunkedFinishScan()
        else
            ns.FinishScan()
        end
        return true
    end
    if _G.C_Timer and _G.C_Timer.After then
        _G.C_Timer.After(0, function()
            ns.ProcessScanChunk(chunkSize)
        end)
    end
    return false
end

function ns.BeginProcessReplicateList()
    local api = _G.C_AuctionHouse
    if not api or not api.GetNumReplicateItems then
        ns:Print("当前客户端缺少全服快照接口。")
        return
    end
    local ok, total = pcall(api.GetNumReplicateItems)
    total = ok and SafeNumber(total) or 0
    ns.BeginAggregation()
    scanState.waiting = false
    scanState.processing = true
    scanState.index = 0
    scanState.total = total or 0
    scanState.startedAt = (_G.GetTime and GetTime()) or 0
    if scanState.total <= 0 then
        ns.FinishScan()
        return
    end
    ns.ProcessScanChunk(CHUNK_SIZE)
end

function ns.OnReplicateEarlyCheck()
    if not scanState.waiting then
        return false
    end
    local api = _G.C_AuctionHouse
    local total = 0
    if api and api.GetNumReplicateItems then
        local ok, n = pcall(api.GetNumReplicateItems)
        total = ok and SafeNumber(n) or 0
    end
    if total and total > 0 then
        ns.BeginProcessReplicateList()
        return true
    end
    return false
end

function ns.OnReplicateScanTimeout()
    if not scanState.waiting then
        return false
    end
    scanState.waiting = false
    local api = _G.C_AuctionHouse
    local total = 0
    if api and api.GetNumReplicateItems then
        local ok, n = pcall(api.GetNumReplicateItems)
        total = ok and SafeNumber(n) or 0
    end
    if total and total > 0 then
        ns:Print("全服快照等待超时，改用已缓存的 " .. tostring(total) .. " 条挂单。")
        ns.BeginProcessReplicateList()
        return true
    end
    ns:Print("快照冷却中，可先用扫硬通货。")
    if ns.SetScanStatus then
        ns:SetScanStatus("快照冷却中，可先用扫硬通货")
    end
    return false
end

local function NowClock()
    if _G.GetTime then
        return GetTime()
    end
    return 0
end

local function CountAggregateKinds(aggregates)
    local n = 0
    for _ in pairs(aggregates or {}) do
        n = n + 1
    end
    return n
end

function ns.IngestBrowseResult(row, aggregates)
    aggregates = aggregates or scanState.aggregates
    if type(row) ~= "table" or ns.IsSecret(row) then
        return
    end
    local itemKey = row.itemKey
    if itemKey ~= nil and ns.IsSecret(itemKey) then
        return
    end
    local itemID = SafeNumber(itemKey and itemKey.itemID)
    local minPrice = SafeNumber(row.minPrice)
    local totalQty = SafeNumber(row.totalQuantity)
    local itemSuffix = SafeNumber(itemKey and itemKey.itemSuffix) or 0
    local keyItemLevel = SafeNumber(itemKey and itemKey.itemLevel) or 0
    if not itemID or itemID <= 0 or not minPrice or minPrice <= 0 or not totalQty or totalQty <= 0 then
        return
    end
    minPrice = math.floor(minPrice)
    totalQty = math.floor(totalQty)
    local meta, pending = ns.LookupItemMetaCached(itemID)
    local keyInfo = nil
    if not meta then
        keyInfo = ns.LookupBrowseItemKeyInfo(itemKey)
    end
    local itemLevel = meta and meta.itemLevel or nil
    if itemLevel == nil or itemLevel <= 0 then
        itemLevel = keyItemLevel
    end
    local bucket = aggregates[itemID]
    if not bucket then
        bucket = {
            itemID = itemID,
            name = (meta and meta.itemName) or (keyInfo and keyInfo.itemName) or ("物品" .. tostring(itemID)),
            listingCount = 0,
            totalQty = 0,
            minUnit = nil,
            medianUnit = nil,
            minUnitBuyout = nil,
            secondUnitBuyout = nil,
            listings = {},
            cheapestListing = nil,
            tierQty = {},
            tiers = {},
            classID = meta and meta.classID or nil,
            subClassID = meta and meta.subClassID or nil,
            vendorSellPrice = meta and meta.vendorSellPrice or 0,
            quality = (meta and meta.itemQuality) or (keyInfo and keyInfo.itemQuality) or 0,
            itemLevel = itemLevel or 0,
            maxStack = meta and meta.maxStack or nil,
            bindType = meta and meta.bindType or nil,
            pendingItem = false,
            hasRandomSuffix = false,
            source = "browse",
        }
        aggregates[itemID] = bucket
        if aggregates == scanState.aggregates then
            scanState.browseKindCount = (scanState.browseKindCount or 0) + 1
        end
    end
    if itemSuffix ~= 0 then
        bucket.hasRandomSuffix = true
    end
    bucket.listingCount = bucket.listingCount + 1
    bucket.totalQty = bucket.totalQty + totalQty
    if not bucket.minUnit or minPrice < bucket.minUnit then
        bucket.minUnit = minPrice
    end
    bucket.tierQty = {}
    bucket.tierQty[bucket.minUnit] = bucket.totalQty
    bucket.source = "browse"
    if meta then
        bucket.name = meta.itemName or bucket.name
        bucket.classID = meta.classID or bucket.classID
        bucket.subClassID = meta.subClassID or bucket.subClassID
        bucket.vendorSellPrice = meta.vendorSellPrice or bucket.vendorSellPrice
        bucket.quality = meta.itemQuality or bucket.quality
        if meta.itemLevel and meta.itemLevel > 0 then
            bucket.itemLevel = meta.itemLevel
        elseif (not bucket.itemLevel or bucket.itemLevel <= 0) and itemLevel and itemLevel > 0 then
            bucket.itemLevel = itemLevel
        end
        bucket.maxStack = meta.maxStack or bucket.maxStack
        if meta.bindType ~= nil then
            bucket.bindType = meta.bindType
        end
    else
        if keyInfo then
            if keyInfo.itemName and keyInfo.itemName ~= "" then
                bucket.name = keyInfo.itemName
            end
            if keyInfo.itemQuality ~= nil then
                bucket.quality = keyInfo.itemQuality
            end
        end
        if (not bucket.itemLevel or bucket.itemLevel <= 0) and itemLevel and itemLevel > 0 then
            bucket.itemLevel = itemLevel
        end
    end
    if pending then
        bucket.pendingItem = true
        scanState.pendingItems[itemID] = true
    end
    local listing = {
        itemID = itemID,
        suffixID = itemSuffix,
        name = bucket.name,
        count = totalQty,
        quality = bucket.quality or 0,
        buyoutPrice = minPrice,
        unitBuyout = bucket.minUnit,
        vendorSellPrice = bucket.vendorSellPrice or 0,
        classID = bucket.classID,
        subClassID = bucket.subClassID,
        itemLevel = bucket.itemLevel,
        maxStack = bucket.maxStack,
        bindType = bucket.bindType,
        pendingItem = pending and true or false,
    }
    if not bucket.cheapestListing or minPrice <= (tonumber(bucket.cheapestListing.unitBuyout) or minPrice) then
        bucket.cheapestListing = listing
        bucket.listings = { listing }
    end
end

function ns.ReadBrowseResults()
    local api = _G.C_AuctionHouse
    if not api or not api.GetBrowseResults then
        return nil
    end
    local ok, results = pcall(api.GetBrowseResults)
    if not ok or results == nil or ns.IsSecret(results) or type(results) ~= "table" then
        return nil
    end
    return results
end

function ns.BrowseHasFullResults()
    local api = _G.C_AuctionHouse
    if not api or not api.HasFullBrowseResults then
        return false
    end
    local ok, full = pcall(api.HasFullBrowseResults)
    if not ok or ns.IsSecret(full) then
        return false
    end
    return full == true
end

function ns.IngestBrowseSlice(rows, fromIndex, toIndex)
    if type(rows) ~= "table" or ns.IsSecret(rows) then
        return 0
    end
    fromIndex = math.floor(tonumber(fromIndex) or 1)
    toIndex = math.floor(tonumber(toIndex) or #rows)
    if fromIndex < 1 then
        fromIndex = 1
    end
    local ingested = 0
    for i = fromIndex, toIndex do
        local row = rows[i]
        if row ~= nil and not ns.IsSecret(row) then
            ns.IngestBrowseResult(row, scanState.aggregates)
            ingested = ingested + 1
        end
    end
    return ingested
end

function ns.RebuildBrowseAggregates(results)
    ns.BeginAggregation()
    scanState.source = "browse"
    scanState.mode = "browse"
    if type(results) ~= "table" then
        return 0
    end
    local n = #results
    ns.IngestBrowseSlice(results, 1, n)
    scanState.browseIngestedCount = n
    return n
end

local function FinishBrowseScan()
    scanState.waiting = false
    scanState.browsePollPending = false
    scanState.processing = true
    if _G.C_Timer and _G.C_Timer.After then
        ns.BeginChunkedFinishScan()
    else
        ns.FinishScan()
    end
end

local function BrowseKindCount()
    local kinds = tonumber(scanState.browseKindCount) or 0
    if kinds > 0 then
        return kinds
    end
    return CountAggregateKinds(scanState.aggregates)
end

local function NoteBrowseProgress(rowCount)
    rowCount = tonumber(rowCount) or (scanState.browseIngestedCount or 0)
    if rowCount > (scanState.browseLastCount or 0) then
        scanState.browseLastCount = rowCount
        scanState.browseLastProgressAt = NowClock()
    end
    local kinds = BrowseKindCount()
    if ns.SetScanStatus and not scanState.heatmapOnly then
        ns:SetScanStatus("全服实时扫描中：已收 " .. tostring(kinds) .. " 种...")
    end
    return kinds
end

local function IngestBrowseTailIfNeeded()
    local ingested = scanState.browseIngestedCount or 0
    if ingested > 0 then
        return ingested
    end
    local results = ns.ReadBrowseResults()
    if not results then
        return 0
    end
    local n = #results
    if n <= 0 then
        return 0
    end
    ns.IngestBrowseSlice(results, 1, n)
    scanState.browseIngestedCount = n
    NoteBrowseProgress(n)
    return n
end

local function RequestMoreBrowseIfNeeded()
    if ns.BrowseHasFullResults() then
        return false
    end
    local api = _G.C_AuctionHouse
    if api and api.RequestMoreBrowseResults then
        pcall(api.RequestMoreBrowseResults)
        return true
    end
    return false
end

local function CatchUpBrowseTail()
    local ingested = scanState.browseIngestedCount or 0
    local results = ns.ReadBrowseResults()
    if not results then
        return ingested
    end
    local n = #results
    local startAt = ingested + 1
    if n >= startAt then
        ns.IngestBrowseSlice(results, startAt, n)
        scanState.browseIngestedCount = n
        NoteBrowseProgress(n)
    end
    return scanState.browseIngestedCount or 0
end

local function ContinueBrowseScan(allowCatchUp)
    local kinds = BrowseKindCount()
    local rowCount = scanState.browseIngestedCount or 0
    if ns.BrowseHasFullResults() then
        if allowCatchUp then
            CatchUpBrowseTail()
        end
        FinishBrowseScan()
        return true
    end
    RequestMoreBrowseIfNeeded()
    local now = NowClock()
    local last = scanState.browseLastProgressAt or scanState.startedAt or now
    if (now - last) >= BROWSE_STALL_SEC then
        if kinds > 0 or rowCount > 0 then
            if not scanState.heatmapOnly then
                ns:Print("全服实时扫描等待超时，改用已收到的 " .. tostring(kinds) .. " 种商品。")
            end
            FinishBrowseScan()
            return true
        end
        local heatmapOnly = scanState.heatmapOnly == true
        scanState.waiting = false
        scanState.heatmapOnly = false
        if not heatmapOnly then
            ns:Print("全服实时扫描超时，可先用扫硬通货。")
            if ns.SetScanStatus then
                ns:SetScanStatus("全服实时扫描超时，可先用扫硬通货")
            end
        end
        return false
    end
    ns.ScheduleBrowsePoll()
    return false
end

function ns.ScheduleBrowsePoll()
    if scanState.browsePollPending then
        return
    end
    if not (_G.C_Timer and _G.C_Timer.After) then
        return
    end
    scanState.browsePollPending = true
    local token = scanState.browseToken
    _G.C_Timer.After(BROWSE_POLL_SEC, function()
        scanState.browsePollPending = false
        if scanState.browseToken ~= token then
            return
        end
        ns.OnBrowseResultsPoll()
    end)
end

function ns.OnBrowseResultsUpdated()
    if not scanState.waiting or scanState.mode ~= "browse" then
        return false
    end
    ns.BeginAggregation()
    scanState.source = "browse"
    scanState.mode = "browse"
    local results = ns.ReadBrowseResults()
    local rowCount = 0
    if results then
        rowCount = #results
        ns.IngestBrowseSlice(results, 1, rowCount)
        scanState.browseIngestedCount = rowCount
    end
    NoteBrowseProgress(rowCount)
    return ContinueBrowseScan(false)
end

function ns.OnBrowseResultsAdded(addedRows)
    if not scanState.waiting or scanState.mode ~= "browse" then
        return false
    end
    if type(addedRows) == "table" and not ns.IsSecret(addedRows) and #addedRows > 0 then
        ns.IngestBrowseSlice(addedRows, 1, #addedRows)
        scanState.browseIngestedCount = (scanState.browseIngestedCount or 0) + #addedRows
    else
        local results = ns.ReadBrowseResults()
        if results then
            local n = #results
            local startAt = (scanState.browseIngestedCount or 0) + 1
            if n >= startAt then
                ns.IngestBrowseSlice(results, startAt, n)
                scanState.browseIngestedCount = n
            end
        end
    end
    NoteBrowseProgress(scanState.browseIngestedCount)
    return ContinueBrowseScan(false)
end

function ns.OnBrowseThrottleReady()
    if not scanState.waiting or scanState.mode ~= "browse" then
        return false
    end
    IngestBrowseTailIfNeeded()
    return ContinueBrowseScan(true)
end

function ns.OnBrowseResultsPoll()
    if not scanState.waiting or scanState.mode ~= "browse" then
        return false
    end
    IngestBrowseTailIfNeeded()
    return ContinueBrowseScan(true)
end

function ns.ScheduleItemInfoReeval()
    if scanState.waiting or scanState.processing or scanState.finalizing or PreciseScanRunning() then
        return
    end
    if not (scanState.reeval or next(scanState.pendingItems) ~= nil) then
        return
    end
    if _G.C_Timer and _G.C_Timer.After then
        if scanState.itemInfoDebouncePending then
            return
        end
        scanState.itemInfoDebouncePending = true
        _G.C_Timer.After(ITEM_INFO_DEBOUNCE_SEC, function()
            scanState.itemInfoDebouncePending = false
            if scanState.waiting or scanState.processing or scanState.finalizing or PreciseScanRunning() then
                return
            end
            if scanState.reeval or next(scanState.pendingItems) ~= nil then
                AfterPendingItemsResolved()
            end
        end)
        return
    end
    AfterPendingItemsResolved()
end

local function StartBrowseScan()
    local api = _G.C_AuctionHouse
    scanState.waiting = true
    scanState.mode = "browse"
    scanState.source = "browse"
    scanState.startedAt = NowClock()
    scanState.browseLastCount = 0
    scanState.browseLastProgressAt = scanState.startedAt
    scanState.browsePollPending = false
    scanState.browseToken = (scanState.browseToken or 0) + 1
    scanState.browseIngestedCount = 0
    scanState.browseKindCount = 0
    scanState.verifiedCandidates = {}
    scanState.browseVerifyRetryPasses = 0
    scanState.hadPendingAtComplete = false
    scanState.heatmapManualPending = false
    ns.BeginAggregation()
    scanState.source = "browse"
    if ns.SetScanStatus and not scanState.heatmapOnly then
        ns:SetScanStatus("全服实时扫描中：已收 0 种...")
    end
    if not scanState.heatmapOnly then
        ns:Print("已请求全服实时扫描，正在等待服务器返回。")
    end
    local ok = pcall(api.SendBrowseQuery, { searchString = "", sorts = {}, filters = {} })
    if not ok then
        local heatmapOnly = scanState.heatmapOnly == true
        scanState.waiting = false
        scanState.heatmapOnly = false
        if not heatmapOnly then
            ns:Print("全服实时扫描请求失败，请稍后再试。")
        end
        return false
    end
    if scanState.waiting and (scanState.browseIngestedCount or 0) == 0 then
        ns.OnBrowseResultsUpdated()
    end
    if scanState.waiting then
        ns.ScheduleBrowsePoll()
    end
    return true
end

function ns.AbortHeatmapScan()
    if scanState.heatmapOnly ~= true then
        return false
    end
    scanState.heatmapOnly = false
    scanState.waiting = false
    scanState.processing = false
    scanState.finalizing = false
    scanState.finalizePhase = nil
    scanState.browsePollPending = false
    scanState.browseToken = (scanState.browseToken or 0) + 1
    scanState.reeval = false
    scanState.itemInfoDebouncePending = false
    return true
end

local function ScanBusy()
    return scanState.processing or scanState.waiting or scanState.finalizing
end

function ns.StartHeatmapScan()
    if ScanBusy() then
        return false
    end
    if ns.IsWatchlistScanRunning and ns.IsWatchlistScanRunning() then
        return false
    end
    if not ns.IsAuctionHouseShown() then
        return false
    end
    if ns.HeatmapSlotFilled(ns.db) then
        return false
    end
    if not ns.HasBrowseScanAPI() then
        return false
    end
    scanState.heatmapOnly = true
    return StartBrowseScan()
end

function ns.HeatmapAutoTick()
    local db = ns.db
    if type(db) ~= "table" or db.heatmapAuto ~= true then
        return false
    end
    if not ns.IsAuctionHouseShown() then
        return false
    end
    if ScanBusy() then
        return false
    end
    if ns.IsWatchlistScanRunning and ns.IsWatchlistScanRunning() then
        return false
    end
    local now = HeatmapNow()
    local last = tonumber(ns.lastUserActionAt) or 0
    if (now - last) < HEATMAP_IDLE_SEC then
        return false
    end
    if ns.HeatmapSlotFilled(db, ns.HeatmapSlot(now)) then
        return false
    end
    return ns.StartHeatmapScan()
end

function ns.SyncHeatmapTicker()
    heatmapTickerToken = heatmapTickerToken + 1
    local db = ns.db
    if type(db) ~= "table" or db.heatmapAuto ~= true then
        return
    end
    if not (_G.C_Timer and _G.C_Timer.After) then
        return
    end
    local token = heatmapTickerToken
    local function tick()
        if token ~= heatmapTickerToken then
            return
        end
        ns.HeatmapAutoTick()
        if token == heatmapTickerToken and ns.db and ns.db.heatmapAuto == true then
            _G.C_Timer.After(HEATMAP_TICK_SEC, tick)
        end
    end
    _G.C_Timer.After(HEATMAP_TICK_SEC, tick)
end

function ns.StartFullScan()
    if ns.NoteUserActivity then
        ns.NoteUserActivity()
    end
    if scanState.heatmapOnly then
        ns.AbortHeatmapScan()
    end
    scanState.heatmapOnly = false
    if scanState.processing or scanState.waiting or scanState.finalizing then
        ns:Print("正在扫描中，请稍候。")
        return false
    end
    if ns.IsWatchlistScanRunning and ns.IsWatchlistScanRunning() then
        if ns.watchState and ns.watchState.mode == "verify" then
            ns:Print("正在精准复核，请先停止或等它完成。")
        else
            ns:Print("正在扫硬通货，请先停止或等它完成。")
        end
        return false
    end
    if not ns.IsAuctionHouseShown() then
        ns:Print("请先打开拍卖行，再点【全服扫描】。")
        return false
    end
    if ns.HasBrowseScanAPI() then
        return StartBrowseScan()
    end
    local remain = ns.GetScanCooldownRemaining()
    if remain > 0 then
        ns:Print("全服快照冷却中，剩余 " .. ns.FormatCooldown(remain) .. "。")
        if ns.RefreshFlipPanel then
            ns:RefreshFlipPanel()
        end
        return false
    end
    local api = _G.C_AuctionHouse
    if not api or not api.ReplicateItems then
        ns:Print("当前客户端不支持 C_AuctionHouse.ReplicateItems。")
        return false
    end
    -- 必须先进入 waiting，再调 ReplicateItems。1.60.1 上该调用可能同步触发
    -- REPLICATE_ITEM_LIST_UPDATE；若 waiting 仍为 false，OnReplicateItemListUpdate 会漏接。
    scanState.heatmapOnly = false
    scanState.waiting = true
    scanState.mode = "replicate"
    scanState.source = "replicate"
    scanState.startedAt = (_G.GetTime and GetTime()) or 0
    if ns.SetScanStatus then
        ns:SetScanStatus("等待全服快照...")
    end
    ns:Print("已请求全服拍卖快照，正在等待服务器返回。")
    local ok = pcall(api.ReplicateItems)
    if not ok then
        scanState.waiting = false
        ns:Print("全服快照请求失败，请稍后再试。")
        return false
    end
    if scanState.waiting and _G.C_Timer and _G.C_Timer.After then
        _G.C_Timer.After(SCAN_EARLY_CHECK_SEC, function()
            ns.OnReplicateEarlyCheck()
        end)
        _G.C_Timer.After(SCAN_WAIT_SEC, function()
            ns.OnReplicateScanTimeout()
        end)
    end
    return true
end

function ns.OnReplicateItemListUpdate()
    if scanState.waiting then
        ns.BeginProcessReplicateList()
        return
    end
    if scanState.reeval then
        AfterPendingItemsResolved()
    end
end

function ns:InitScanner()
    if ns._scannerReady then
        return
    end
    ns._scannerReady = true
    local frame = CreateFrame("Frame")
    frame:RegisterEvent("REPLICATE_ITEM_LIST_UPDATE")
    frame:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    frame:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
    frame:RegisterEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    frame:RegisterEvent("AUCTION_HOUSE_SHOW")
    frame:RegisterEvent("AUCTION_HOUSE_CLOSED")
    frame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
    frame:RegisterEvent("AUCTION_HOUSE_PURCHASE_COMPLETED")
    frame:RegisterEvent("COMMODITY_PURCHASE_SUCCEEDED")
    frame:RegisterEvent("ITEM_PURCHASED")
    frame:SetScript("OnEvent", function(_, event, arg1)
        if event == "REPLICATE_ITEM_LIST_UPDATE" then
            ns.OnReplicateItemListUpdate()
        elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
            ns.OnBrowseResultsUpdated()
        elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
            ns.OnBrowseResultsAdded(arg1)
        elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
            ns.OnBrowseThrottleReady()
        elseif event == "AUCTION_HOUSE_SHOW" then
            if ns.NoteUserActivity then
                ns.NoteUserActivity()
            end
            if ns.HookAuctionHouseFrame then
                ns.HookAuctionHouseFrame()
            end
            if ns.ShowFlipPanel then
                ns:ShowFlipPanel()
            end
            ns.SyncHeatmapTicker()
        elseif event == "AUCTION_HOUSE_CLOSED" then
            if scanState.heatmapOnly then
                ns.AbortHeatmapScan()
            end
            scanState.waiting = false
            scanState.browsePollPending = false
            scanState.browseToken = (scanState.browseToken or 0) + 1
            scanState.itemInfoDebouncePending = false
            if ns.StopWatchlistScan then
                ns.StopWatchlistScan()
            end
            if ns.HideFlipPanel then
                ns:HideFlipPanel()
            end
        elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" or event == "COMMODITY_PURCHASE_SUCCEEDED" or event == "ITEM_PURCHASED" then
            if ns.NoteUserActivity then
                ns.NoteUserActivity()
            end
            if scanState.heatmapOnly then
                ns.AbortHeatmapScan()
            end
        elseif event == "GET_ITEM_INFO_RECEIVED" then
            if scanState.waiting or scanState.processing or scanState.finalizing or PreciseScanRunning() then
                return
            end
            ns.ScheduleItemInfoReeval()
        end
    end)
    ns.scannerFrame = frame
    ns.SyncHeatmapTicker()
end
