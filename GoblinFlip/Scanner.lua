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
-- 且 saleStatus 为 0 或 nil 的一口价挂单。
-- 聚合键为 itemID：minUnitBuyout、secondUnitBuyout（第二低单价，防诱饵锚点）、
-- listingCount、totalQty、listings（按单价升序）。
-- priceHistory[itemID]：最近 14 次扫描的最低单价样本、medianUnit、seenScans、lastScanAt。
-- 每帧最多处理 CHUNK_SIZE 条，避免 15000+ 挂单卡死客户端。
-- ============================================================================

local CHUNK_SIZE = 400
local SCAN_COOLDOWN_SEC = 15 * 60
local HISTORY_CAP = 14
local SCAN_WAIT_SEC = 12

ns.SCAN_CHUNK_SIZE = CHUNK_SIZE
ns.SCAN_COOLDOWN_SEC = SCAN_COOLDOWN_SEC
ns.PRICE_HISTORY_CAP = HISTORY_CAP

local scanState = {
    waiting = false,
    processing = false,
    reeval = false,
    index = 0,
    total = 0,
    startedAt = 0,
    aggregates = {},
    pendingItems = {},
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
    local frame = _G.AuctionHouseFrame
    if not frame or not frame.IsShown then
        return false
    end
    local ok, shown = pcall(frame.IsShown, frame)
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
    local ok, itemName, _, itemQuality, _, _, _, _, _, _, _, sellPrice, classID, subClassID = pcall(getter, itemID)
    if not ok then
        return nil, false
    end
    if ns.IsSecret(itemName) or ns.IsSecret(itemQuality) or ns.IsSecret(sellPrice) or ns.IsSecret(classID) then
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
        vendorSellPrice = SafeNumber(sellPrice) or 0,
        classID = SafeNumber(classID),
        subClassID = SafeNumber(subClassID),
    }, false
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
    if not count or count <= 0 or not buyoutPrice or buyoutPrice <= 0 or not itemID or itemID <= 0 then
        return nil
    end
    if saleStatus ~= nil and saleStatus ~= 0 then
        return nil
    end
    local unitBuyout = buyoutPrice / count
    local meta, pending = ns.LookupItemMeta(itemID)
    local listing = {
        index = index,
        itemID = itemID,
        name = (meta and meta.itemName) or name or ("物品" .. tostring(itemID)),
        count = count,
        quality = (meta and meta.itemQuality) or quality or 0,
        buyoutPrice = buyoutPrice,
        unitBuyout = unitBuyout,
        vendorSellPrice = meta and meta.vendorSellPrice or 0,
        classID = meta and meta.classID or nil,
        subClassID = meta and meta.subClassID or nil,
        texture = SafeNumber(texture),
        pendingItem = pending and true or false,
        hasAllInfo = hasAllInfo,
    }
    return listing
end

function ns.BeginAggregation()
    scanState.aggregates = {}
    scanState.pendingItems = {}
    return scanState.aggregates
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
    local unit = listing.unitBuyout or (buyout / count)
    local bucket = aggregates[itemID]
    if not bucket then
        bucket = {
            itemID = itemID,
            name = listing.name,
            listingCount = 0,
            totalQty = 0,
            minUnitBuyout = nil,
            secondUnitBuyout = nil,
            listings = {},
            unitPrices = {},
            classID = listing.classID,
            subClassID = listing.subClassID,
            vendorSellPrice = listing.vendorSellPrice or 0,
            quality = listing.quality or 0,
        }
        aggregates[itemID] = bucket
    end
    bucket.listingCount = bucket.listingCount + 1
    bucket.totalQty = bucket.totalQty + count
    bucket.unitPrices[#bucket.unitPrices + 1] = unit
    bucket.listings[#bucket.listings + 1] = listing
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
    if listing.pendingItem then
        scanState.pendingItems[itemID] = true
    end
end

function ns.FinalizeAggregates(aggregates)
    aggregates = aggregates or scanState.aggregates
    for _, bucket in pairs(aggregates) do
        table.sort(bucket.unitPrices)
        table.sort(bucket.listings, function(a, b)
            if a.unitBuyout ~= b.unitBuyout then
                return a.unitBuyout < b.unitBuyout
            end
            return a.buyoutPrice < b.buyoutPrice
        end)
        bucket.minUnitBuyout = bucket.unitPrices[1]
        bucket.secondUnitBuyout = bucket.unitPrices[2]
        for i = 1, #bucket.listings do
            bucket.listings[i].listingCount = bucket.listingCount
            bucket.listings[i].name = bucket.listings[i].name or bucket.name
            bucket.listings[i].classID = bucket.listings[i].classID or bucket.classID
            bucket.listings[i].vendorSellPrice = bucket.listings[i].vendorSellPrice or bucket.vendorSellPrice
        end
    end
    return aggregates
end

function ns.UpdatePriceHistory(db, aggregates, scanAt)
    db = db or ns.db
    if type(db) ~= "table" then
        return
    end
    db.priceHistory = db.priceHistory or {}
    scanAt = scanAt or ((time and time()) or 0)
    for itemID, bucket in pairs(aggregates or {}) do
        local unit = bucket.minUnitBuyout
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
        end
    end
end

function ns.ReevaluatePendingItems()
    local aggregates = scanState.aggregates
    local stillPending = false
    for itemID in pairs(scanState.pendingItems) do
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
            for i = 1, #bucket.listings do
                local listing = bucket.listings[i]
                listing.name = meta.itemName or listing.name
                listing.classID = meta.classID or listing.classID
                listing.subClassID = meta.subClassID or listing.subClassID
                listing.vendorSellPrice = meta.vendorSellPrice or listing.vendorSellPrice
                listing.quality = meta.itemQuality or listing.quality
                listing.pendingItem = false
            end
            scanState.pendingItems[itemID] = nil
        end
    end
    return not stillPending
end

function ns.RecomputeDeals()
    local settings = ns.BuildArbitrageSettings(ns.db)
    ns.lastDeals = ns.EvaluateScan(ns.lastAggregates or scanState.aggregates, ns.db and ns.db.priceHistory, settings)
    return ns.lastDeals
end

local function PublishDeals()
    ns.lastAggregates = scanState.aggregates
    ns.RecomputeDeals()
    if ns.RefreshFlipPanel then
        ns:RefreshFlipPanel()
    end
end

function ns.FinishScan()
    scanState.processing = false
    scanState.waiting = false
    ns.FinalizeAggregates(scanState.aggregates)
    local now = (time and time()) or 0
    if ns.db then
        ns.UpdatePriceHistory(ns.db, scanState.aggregates, now)
        ns.db.lastScanAt = now
    end
    PublishDeals()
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
        ns.FinishScan()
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

function ns.StartFullScan()
    if scanState.processing or scanState.waiting then
        ns:Print("正在扫描中，请稍候。")
        return false
    end
    if not ns.IsAuctionHouseShown() then
        ns:Print("请先打开拍卖行，再点【全服扫漏】。")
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
    local ok = pcall(api.ReplicateItems)
    if not ok then
        ns:Print("全服快照请求失败，请稍后再试。")
        return false
    end
    scanState.waiting = true
    scanState.startedAt = (_G.GetTime and GetTime()) or 0
    if ns.SetScanStatus then
        ns:SetScanStatus("等待全服快照...")
    end
    ns:Print("已请求全服拍卖快照，正在等待服务器返回。")
    if _G.C_Timer and _G.C_Timer.After then
        _G.C_Timer.After(SCAN_WAIT_SEC, function()
            if scanState.waiting then
                scanState.waiting = false
                ns:Print("等待全服快照超时，请确认拍卖行仍打开后重试。")
                if ns.SetScanStatus then
                    ns:SetScanStatus("快照超时")
                end
            end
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
