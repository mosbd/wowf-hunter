local _, ns = ...

-- ============================================================================
-- GoblinFlip 全服快照扫描契约
--
-- 1.60.1 实测：C_AuctionHouse.ReplicateItems 可用；QueryAuctionItems 不存在。
-- GetReplicateItemInfo(i) 返回顺序：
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
-- LookupItemMeta 读取 GetItemInfo 第 4 返回值 itemLevel 与第 8 返回值 itemStackCount
-- （写入 meta.maxStack），并随 classID 写入 bucket 与 lastSnapshot。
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
-- priceHistory[itemID]：最近 14 次扫描的最低单价样本、medianUnit、seenScans、lastScanAt。
-- 每帧最多处理 CHUNK_SIZE 条。实机有 C_Timer 时，扫完后按 FINALIZE_CHUNK_SIZE 个
-- itemID 分帧整理盘口，状态显示「整理盘口 xx%」，再 PublishDeals 并提示扫描完成。
-- 单测直接调用 FinalizeAggregates / FinishScan，或客户端没有 C_Timer 时，仍同步完成。
-- StartFullScan 必须在 pcall(ReplicateItems) 之前设置 waiting=true，防止同步
-- REPLICATE_ITEM_LIST_UPDATE 被漏接。若事件未到但 GetNumReplicateItems()>0，
-- 2.5s 早检立即 BeginProcessReplicateList，不必空等 12s。
-- ============================================================================

local CHUNK_SIZE = 400
local SCAN_COOLDOWN_SEC = 15 * 60
local HISTORY_CAP = 14
local SCAN_WAIT_SEC = 12
local SCAN_EARLY_CHECK_SEC = 2.5
local MAX_SAVED_TIERS = 5
local FINALIZE_CHUNK_SIZE = 500

ns.SCAN_CHUNK_SIZE = CHUNK_SIZE
ns.SCAN_COOLDOWN_SEC = SCAN_COOLDOWN_SEC
ns.SCAN_WAIT_SEC = SCAN_WAIT_SEC
ns.SCAN_EARLY_CHECK_SEC = SCAN_EARLY_CHECK_SEC
ns.PRICE_HISTORY_CAP = HISTORY_CAP
ns.MAX_SAVED_TIERS = MAX_SAVED_TIERS
ns.FINALIZE_CHUNK_SIZE = FINALIZE_CHUNK_SIZE

local scanState = {
    waiting = false,
    processing = false,
    finalizing = false,
    reeval = false,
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
}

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

function ns.IsAuctionHouseShown()
    local ahFrame = _G.AuctionHouseFrame
    if not ahFrame or not ahFrame.IsShown then
        return false
    end
    local ok, shown = pcall(ahFrame.IsShown, ahFrame)
    return ok and shown == true
end

function ns.GetScanCooldownRemaining(now)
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

function ns.LookupItemMeta(itemID)
    itemID = SafeNumber(itemID)
    if not itemID or itemID <= 0 then
        return nil, false
    end
    local getter = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    if not getter then
        return nil, false
    end
    local ok, itemName, _, itemQuality, itemLevel, _, _, _, itemStackCount, _, _, sellPrice, classID, subClassID = pcall(getter, itemID)
    if not ok then
        return nil, false
    end
    if ns.IsSecret(itemName) or ns.IsSecret(itemQuality) or ns.IsSecret(itemLevel) or ns.IsSecret(itemStackCount) or ns.IsSecret(sellPrice) or ns.IsSecret(classID) or ns.IsSecret(subClassID) then
        return nil, false
    end
    if not itemName then
        if _G.C_Item and _G.C_Item.RequestLoadItemDataByID then
            pcall(_G.C_Item.RequestLoadItemDataByID, itemID)
        end
        return nil, true
    end
    return {
        itemName = itemName,
        itemQuality = SafeNumber(itemQuality) or 0,
        itemLevel = SafeNumber(itemLevel) or 0,
        maxStack = SafeNumber(itemStackCount),
        vendorSellPrice = SafeNumber(sellPrice) or 0,
        classID = SafeNumber(classID),
        subClassID = SafeNumber(subClassID),
    }, false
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
    if listing.pendingItem then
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
                itemLevel = bucket.itemLevel,
                maxStack = bucket.maxStack,
                tiers = CopyTiers(bucket.tiers, MAX_SAVED_TIERS),
                scannedAt = scanAt,
                source = source or "scan",
            }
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
            hist.samples[#hist.samples + 1] = unit
            while #hist.samples > HISTORY_CAP do
                table.remove(hist.samples, 1)
            end
            hist.medianUnit = ns.Median(hist.samples)
            hist.seenScans = (tonumber(hist.seenScans) or 0) + 1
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
        if pending or not meta then
            stillPending = true
        elseif bucket then
            bucket.name = meta.itemName or bucket.name
            bucket.classID = meta.classID or bucket.classID
            bucket.subClassID = meta.subClassID or bucket.subClassID
            bucket.vendorSellPrice = meta.vendorSellPrice or bucket.vendorSellPrice
            bucket.quality = meta.itemQuality or bucket.quality
            bucket.itemLevel = meta.itemLevel or bucket.itemLevel
            bucket.maxStack = meta.maxStack or bucket.maxStack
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
                listing.pendingItem = false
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
                listing.pendingItem = false
            end
            scanState.pendingItems[itemID] = nil
        end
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

local function PublishDeals()
    ns.lastAggregates = scanState.aggregates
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
    ns.UpdatePriceHistory(ns.db, slice, scanAt)
    ns.MergeLastSnapshot(ns.db, slice, scanAt, "replicate")
end

local function CompleteScan()
    scanState.processing = false
    scanState.waiting = false
    scanState.finalizing = false
    scanState.finalizePhase = nil
    if ns.db then
        ns.db.lastScanAt = scanState.finalizeNow or ((time and time()) or 0)
    end
    if next(scanState.pendingItems) ~= nil then
        scanState.reeval = true
        if _G.C_Timer and _G.C_Timer.After then
            _G.C_Timer.After(0.6, function()
                if scanState.reeval then
                    ns.ReevaluatePendingItems()
                    PublishDeals()
                    scanState.reeval = false
                end
            end)
        else
            ns.ReevaluatePendingItems()
            PublishDeals()
            scanState.reeval = false
        end
    end
    local dealCount = ns.lastDeals and #ns.lastDeals or 0
    ns:Print("扫描完成，发现 " .. tostring(dealCount) .. " 条可捡漏挂单。")
    if ns.SetScanStatus then
        ns:SetScanStatus("扫描完成 " .. tostring(dealCount) .. " 条")
    end
end

local function PublishScanDeals()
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
        ns.UpdatePriceHistory(ns.db, scanState.aggregates, scanState.finalizeNow)
        ns.MergeLastSnapshot(ns.db, scanState.aggregates, scanState.finalizeNow, "replicate")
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
    if ns.SetScanStatus then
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
    if ns.SetScanStatus then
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

function ns.StartFullScan()
    if scanState.processing or scanState.waiting or scanState.finalizing then
        ns:Print("正在扫描中，请稍候。")
        return false
    end
    if ns.IsWatchlistScanRunning and ns.IsWatchlistScanRunning() then
        ns:Print("正在扫硬通货，请先停止或等它完成。")
        return false
    end
    if not ns.IsAuctionHouseShown() then
        ns:Print("请先打开拍卖行，再点【全服快照】。")
        return false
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
    scanState.waiting = true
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
        ns.ReevaluatePendingItems()
        PublishDeals()
    end
end

function ns:InitScanner()
    if ns._scannerReady then
        return
    end
    ns._scannerReady = true
    local frame = CreateFrame("Frame")
    frame:RegisterEvent("REPLICATE_ITEM_LIST_UPDATE")
    frame:RegisterEvent("AUCTION_HOUSE_SHOW")
    frame:RegisterEvent("AUCTION_HOUSE_CLOSED")
    frame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
    frame:SetScript("OnEvent", function(_, event)
        if event == "REPLICATE_ITEM_LIST_UPDATE" then
            ns.OnReplicateItemListUpdate()
        elseif event == "AUCTION_HOUSE_SHOW" then
            if ns.HookAuctionHouseFrame then
                ns.HookAuctionHouseFrame()
            end
            if ns.ShowFlipPanel then
                ns:ShowFlipPanel()
            end
        elseif event == "AUCTION_HOUSE_CLOSED" then
            scanState.waiting = false
            if ns.StopWatchlistScan then
                ns.StopWatchlistScan()
            end
            if ns.HideFlipPanel then
                ns:HideFlipPanel()
            end
        elseif event == "GET_ITEM_INFO_RECEIVED" then
            if scanState.reeval or next(scanState.pendingItems) ~= nil then
                ns.ReevaluatePendingItems()
                if not scanState.processing then
                    PublishDeals()
                end
            end
        end
    end)
    ns.scannerFrame = frame
end
