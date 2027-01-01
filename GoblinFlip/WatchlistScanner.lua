local _, ns = ...

-- ============================================================================
-- GoblinFlip 硬通货精扫与被动询价契约
--
-- 精扫走 C_AuctionHouse.SendSearchQuery(itemKey, sorts, false)，itemKey 由
-- MakeItemKey(itemID) 生成。接口缺失时只提示，不改走 QueryAuctionItems。
-- 队列一次只查 1 个 itemID；等 COMMODITY_SEARCH_RESULTS_UPDATED 或
-- ITEM_SEARCH_RESULTS_UPDATED。IsThrottledMessageSystemReady() 为假时进入等待，
-- 刷新状态「硬通货 n/N 等待限流」，并以 THROTTLE_RETRY_SEC（0.5s）轮询重试；
-- 同时保留 AUCTION_HOUSE_THROTTLED_SYSTEM_READY 作为即时唤醒（该事件在 1.60.1
-- 可能漏发或早于检查触发）。throttleTimerPending 防止叠加重试定时器。
-- 每件间隔 WATCH_PACE_SEC（0.5s），单件超时 WATCH_ITEM_TIMEOUT_SEC（3s）后跳过，
-- 避免 0 挂单或 SendSearchQuery 被限流静默丢弃后卡死队列。
-- AUCTION_HOUSE_CLOSED 或点【停止扫描】立即收束。
-- 商品价层读 GetNumCommoditySearchResults / GetCommoditySearchResultInfo
-- （unitPrice + quantity）。非商品回退 GetNumItemSearchResults /
-- GetItemSearchResultInfo：1.60.1 实测分组非商品（如图样：信念外衣 14512）
-- 的 buyoutAmount 已是单件一口价，quantity 是同价挂单条数，禁止再除 quantity。
-- 全服快照 GetReplicateItemInfo：可堆叠商品仍按 buyoutPrice / count 取单价；
-- maxStack==1 的分组非商品把 buyoutPrice 直接当作单件一口价。
-- 聚合结果写入与全服快照相同的 tiers = { { price, qty }, ... }，再交给 Arbitrage.lua。
-- 玩家在原生拍卖行手动搜索时，同样监听上述结果事件，被动写入 history /
-- lastSnapshot，不额外发查询。
-- ============================================================================

local WATCH_PACE_SEC = 0.5
local WATCH_ITEM_TIMEOUT_SEC = 3
local THROTTLE_RETRY_SEC = 0.5
local PASSIVE_DEDUPE_SEC = 2

ns.WATCH_PACE_SEC = WATCH_PACE_SEC
ns.WATCH_ITEM_TIMEOUT_SEC = WATCH_ITEM_TIMEOUT_SEC
ns.THROTTLE_RETRY_SEC = THROTTLE_RETRY_SEC

local watchState = {
    running = false,
    waitingThrottle = false,
    waitingResult = false,
    throttleTimerPending = false,
    index = 0,
    total = 0,
    currentItemID = nil,
    queue = {},
    token = 0,
    aggregates = {},
}

ns.watchState = watchState

local function SafeNumber(value)
    if value == nil or ns.IsSecret(value) then
        return nil
    end
    return tonumber(value)
end

local function Now()
    if _G.GetTime then
        return GetTime()
    end
    return 0
end

local function After(delay, fn)
    if _G.C_Timer and _G.C_Timer.After then
        _G.C_Timer.After(delay, fn)
        return
    end
    fn()
end

function ns.HasPreciseSearchAPI()
    local api = _G.C_AuctionHouse
    return api
        and api.SendSearchQuery
        and api.MakeItemKey
        and api.GetNumCommoditySearchResults
        and api.GetCommoditySearchResultInfo
end

function ns.IsWatchlistScanRunning()
    return watchState.running == true
end

function ns.GetWatchlistScanProgress()
    return watchState.index, watchState.total, watchState.currentItemID
end

local function SnapshotHistory()
    if ns.SnapshotPriceHistory then
        return ns.SnapshotPriceHistory(ns.db)
    end
    return (ns.db and ns.db.priceHistory) or {}
end

local function PublishWatchDeals()
    ns.lastAggregates = ns.lastAggregates or {}
    for itemID, bucket in pairs(watchState.aggregates) do
        ns.lastAggregates[itemID] = bucket
    end
    if ns.RecomputeDeals then
        ns.RecomputeDeals()
    end
    if ns.RefreshFlipPanel then
        ns:RefreshFlipPanel()
    end
end

local function PersistMarket(aggregates, scanAt, source)
    if not ns.db then
        return
    end
    if ns.MergeLastSnapshot then
        ns.MergeLastSnapshot(ns.db, aggregates, scanAt, source)
    end
    if ns.UpdatePriceHistory then
        ns.UpdatePriceHistory(ns.db, aggregates, scanAt)
    end
end

function ns.ReadCommoditySearchAggregate(itemID)
    itemID = SafeNumber(itemID)
    local api = _G.C_AuctionHouse
    if not itemID or itemID <= 0 or not api or not api.GetNumCommoditySearchResults or not api.GetCommoditySearchResultInfo then
        return nil
    end
    local ok, total = pcall(api.GetNumCommoditySearchResults, itemID)
    total = ok and SafeNumber(total) or 0
    if not total or total <= 0 then
        return nil
    end
    local aggregates = {}
    for i = 1, total do
        local rok, result = pcall(api.GetCommoditySearchResultInfo, itemID, i)
        if rok and type(result) == "table" and not ns.IsSecret(result) then
            local unitPrice = SafeNumber(result.unitPrice)
            local quantity = SafeNumber(result.quantity)
            if unitPrice and unitPrice > 0 and quantity and quantity > 0 then
                local meta = ns.LookupItemMeta and select(1, ns.LookupItemMeta(itemID))
                ns.IngestListing({
                    itemID = itemID,
                    name = (meta and meta.itemName) or ("物品" .. tostring(itemID)),
                    count = quantity,
                    quality = meta and meta.itemQuality or 1,
                    buyoutPrice = unitPrice * quantity,
                    unitBuyout = unitPrice,
                    vendorSellPrice = meta and meta.vendorSellPrice or 0,
                    classID = meta and meta.classID,
                    subClassID = meta and meta.subClassID,
                    itemLevel = meta and meta.itemLevel,
                    maxStack = meta and meta.maxStack,
                }, aggregates)
            end
        end
    end
    ns.FinalizeAggregates(aggregates)
    return aggregates[itemID]
end

function ns.ReadItemSearchAggregate(itemID, itemKey)
    itemID = SafeNumber(itemID)
    local api = _G.C_AuctionHouse
    if not itemID or itemID <= 0 or not api or not api.GetNumItemSearchResults or not api.GetItemSearchResultInfo then
        return nil
    end
    if itemKey == nil or ns.IsSecret(itemKey) then
        if not api.MakeItemKey then
            return nil
        end
        local mok, key = pcall(api.MakeItemKey, itemID)
        if not mok or key == nil or ns.IsSecret(key) then
            return nil
        end
        itemKey = key
    end
    local ok, total = pcall(api.GetNumItemSearchResults, itemKey)
    total = ok and SafeNumber(total) or 0
    if not total or total <= 0 then
        return nil
    end
    local aggregates = {}
    for i = 1, total do
        local rok, result = pcall(api.GetItemSearchResultInfo, itemKey, i)
        if rok and type(result) == "table" and not ns.IsSecret(result) then
            local quantity = SafeNumber(result.quantity)
            local buyoutAmount = SafeNumber(result.buyoutAmount)
            if quantity and quantity > 0 and buyoutAmount and buyoutAmount > 0 then
                -- 1.60.1 实测：分组非商品的 buyoutAmount 已是单件一口价。
                -- 图样：信念外衣 14512 返回 buyoutAmount=30016、quantity=8，
                -- 单价就是 30016；若再除 quantity 会得到假的 3752 卖店差价。
                local unit = math.floor(buyoutAmount)
                if unit > 0 then
                    local suffixID = 0
                    if result.itemKey and not ns.IsSecret(result.itemKey) then
                        suffixID = SafeNumber(result.itemKey.itemSuffix) or 0
                    end
                    if suffixID == 0 and result.itemLink then
                        suffixID = ns.ParseItemSuffix and ns.ParseItemSuffix(result.itemLink) or 0
                    end
                    local meta = ns.LookupItemMeta and select(1, ns.LookupItemMeta(itemID))
                    ns.IngestListing({
                        itemID = itemID,
                        suffixID = suffixID,
                        itemLink = (result.itemLink and not ns.IsSecret(result.itemLink)) and result.itemLink or nil,
                        name = (meta and meta.itemName) or ("物品" .. tostring(itemID)),
                        count = quantity,
                        quality = meta and meta.itemQuality or 1,
                        buyoutPrice = unit * quantity,
                        unitBuyout = unit,
                        vendorSellPrice = meta and meta.vendorSellPrice or 0,
                        classID = meta and meta.classID,
                        subClassID = meta and meta.subClassID,
                        itemLevel = meta and meta.itemLevel,
                        maxStack = meta and meta.maxStack,
                    }, aggregates)
                end
            end
        end
    end
    ns.FinalizeAggregates(aggregates)
    return aggregates[itemID]
end

function ns.ReadSearchAggregate(itemID, itemKey)
    local bucket = ns.ReadCommoditySearchAggregate(itemID)
    if bucket then
        return bucket
    end
    return ns.ReadItemSearchAggregate(itemID, itemKey)
end

local function RecordObservation(itemID, bucket, source)
    if not itemID or type(bucket) ~= "table" then
        return false
    end
    local minUnit = bucket.minUnit or bucket.minUnitBuyout
    if not minUnit or minUnit <= 0 then
        return false
    end
    local db = ns.db
    if type(db) ~= "table" then
        return false
    end
    db.history = db.history or {}
    local prev = db.history[itemID] or db.history[tostring(itemID)]
    local nowStamp = (_G.time and time()) or 0
    if type(prev) == "table" then
        local lastSeen = tonumber(prev.lastSeenAt) or 0
        local lastMin = tonumber(prev.minUnit) or 0
        if lastMin == minUnit and (nowStamp - lastSeen) < PASSIVE_DEDUPE_SEC then
            return false
        end
    end
    local aggregates = {}
    aggregates[itemID] = bucket
    ns.lastAggregates = ns.lastAggregates or {}
    ns.lastAggregates[itemID] = bucket
    ns.evalPriceHistory = SnapshotHistory()
    PersistMarket(aggregates, nowStamp, source or "passive")
    if ns.RecomputeDeals then
        ns.RecomputeDeals()
    end
    if ns.RefreshFlipPanel then
        ns:RefreshFlipPanel()
    end
    return true
end

function ns.RecordPassiveSearch(itemID, itemKey)
    if watchState.running and watchState.currentItemID == itemID then
        return false
    end
    local bucket = ns.ReadSearchAggregate(itemID, itemKey)
    if not bucket then
        return false
    end
    return RecordObservation(itemID, bucket, "passive")
end

local function FinishWatchlistScan(stopped)
    watchState.running = false
    watchState.waitingResult = false
    watchState.waitingThrottle = false
    watchState.throttleTimerPending = false
    watchState.currentItemID = nil
    local nowStamp = (_G.time and time()) or 0
    ns.evalPriceHistory = SnapshotHistory()
    PublishWatchDeals()
    PersistMarket(watchState.aggregates, nowStamp, "watchlist")
    local dealCount = ns.lastDeals and #ns.lastDeals or 0
    if stopped then
        ns:Print("已停止硬通货扫描。")
        if ns.SetScanStatus then
            ns:SetScanStatus("硬通货扫描已停止")
        end
    else
        ns:Print("硬通货扫描完成，发现 " .. tostring(dealCount) .. " 条可捡漏挂单。")
        if ns.SetScanStatus then
            ns:SetScanStatus("硬通货完成 " .. tostring(dealCount) .. " 条")
        end
    end
    if ns.RefreshFlipPanel then
        ns:RefreshFlipPanel()
    end
end

function ns.StopWatchlistScan()
    if not watchState.running then
        return false
    end
    watchState.token = watchState.token + 1
    FinishWatchlistScan(true)
    return true
end

local QueryCurrentItem

local function AdvanceWatchlist(token)
    if not watchState.running or token ~= watchState.token then
        return
    end
    watchState.waitingResult = false
    watchState.index = watchState.index + 1
    if watchState.index > watchState.total then
        FinishWatchlistScan(false)
        return
    end
    After(WATCH_PACE_SEC, function()
        if watchState.running and token == watchState.token then
            QueryCurrentItem(token)
        end
    end)
end

local function SendCurrentQuery(token)
    if not watchState.running or token ~= watchState.token then
        return
    end
    local api = _G.C_AuctionHouse
    if not ns.HasPreciseSearchAPI() then
        ns:Print("当前客户端缺少精确询价接口。")
        ns.StopWatchlistScan()
        return
    end
    if api.IsThrottledMessageSystemReady then
        local ok, ready = pcall(api.IsThrottledMessageSystemReady)
        if ok and ready == false then
            watchState.waitingThrottle = true
            if ns.SetScanStatus then
                ns:SetScanStatus("硬通货 " .. tostring(watchState.index) .. "/" .. tostring(watchState.total) .. " 等待限流")
            end
            if ns.RefreshFlipPanel then
                ns:RefreshFlipPanel()
            end
            if not watchState.throttleTimerPending then
                watchState.throttleTimerPending = true
                After(THROTTLE_RETRY_SEC, function()
                    watchState.throttleTimerPending = false
                    if watchState.running and token == watchState.token and watchState.waitingThrottle then
                        SendCurrentQuery(token)
                    end
                end)
            end
            return
        end
    end
    local itemID = watchState.queue[watchState.index]
    watchState.currentItemID = itemID
    watchState.waitingThrottle = false
    watchState.throttleTimerPending = false
    watchState.waitingResult = true
    local mok, itemKey = pcall(api.MakeItemKey, itemID)
    if not mok or itemKey == nil or ns.IsSecret(itemKey) then
        AdvanceWatchlist(token)
        return
    end
    local sorts = {}
    pcall(api.SendSearchQuery, itemKey, sorts, false)
    if ns.SetScanStatus then
        ns:SetScanStatus("硬通货 " .. tostring(watchState.index) .. "/" .. tostring(watchState.total))
    end
    if ns.RefreshFlipPanel then
        ns:RefreshFlipPanel()
    end
    After(WATCH_ITEM_TIMEOUT_SEC, function()
        if watchState.running and token == watchState.token and watchState.waitingResult and watchState.currentItemID == itemID then
            AdvanceWatchlist(token)
        end
    end)
end

QueryCurrentItem = function(token)
    SendCurrentQuery(token)
end

function ns.OnWatchlistSearchResult(itemID, itemKey)
    itemID = SafeNumber(itemID)
    if not itemID and type(itemKey) == "table" and not ns.IsSecret(itemKey) then
        itemID = SafeNumber(itemKey.itemID)
    end
    if not itemID then
        return
    end
    if watchState.running and watchState.waitingResult and watchState.currentItemID == itemID then
        local bucket = ns.ReadSearchAggregate(itemID, itemKey)
        if bucket then
            watchState.aggregates[itemID] = bucket
            ns.lastAggregates = ns.lastAggregates or {}
            ns.lastAggregates[itemID] = bucket
            ns.RecomputeDeals()
            if ns.RefreshFlipPanel then
                ns:RefreshFlipPanel()
            end
        end
        AdvanceWatchlist(watchState.token)
        return
    end
    ns.RecordPassiveSearch(itemID, itemKey)
end

function ns.OnAuctionHouseThrottleReady()
    if watchState.running and watchState.waitingThrottle then
        SendCurrentQuery(watchState.token)
    end
end

function ns.StartWatchlistScan()
    if watchState.running then
        return ns.StopWatchlistScan()
    end
    if ns.scanState and (ns.scanState.processing or ns.scanState.waiting or ns.scanState.finalizing) then
        ns:Print("正在全服快照扫描中，请稍候。")
        return false
    end
    if not ns.IsAuctionHouseShown or not ns.IsAuctionHouseShown() then
        ns:Print("请先打开拍卖行，再点【扫硬通货】。")
        return false
    end
    if not ns.HasPreciseSearchAPI() then
        ns:Print("当前客户端缺少 C_AuctionHouse.SendSearchQuery，无法扫硬通货。")
        return false
    end
    local queue = ns.GetWatchlist and ns.GetWatchlist(ns.db) or {}
    if #queue == 0 then
        ns:Print("观察名单是空的，先用 /gf add 加入物品。")
        return false
    end
    watchState.token = watchState.token + 1
    watchState.running = true
    watchState.waitingResult = false
    watchState.waitingThrottle = false
    watchState.throttleTimerPending = false
    watchState.queue = queue
    watchState.total = #queue
    watchState.index = 1
    watchState.currentItemID = nil
    watchState.aggregates = {}
    ns.evalPriceHistory = SnapshotHistory()
    ns:Print("开始扫硬通货，共 " .. tostring(watchState.total) .. " 条，无全服快照冷却。")
    SendCurrentQuery(watchState.token)
    return true
end

function ns:InitWatchlistScanner()
    if ns._watchlistScannerReady then
        return
    end
    ns._watchlistScannerReady = true
    local frame = CreateFrame("Frame")
    frame:RegisterEvent("COMMODITY_SEARCH_RESULTS_UPDATED")
    frame:RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED")
    frame:RegisterEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    frame:RegisterEvent("AUCTION_HOUSE_CLOSED")
    frame:SetScript("OnEvent", function(_, event, arg1)
        if event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
            ns.OnWatchlistSearchResult(arg1, nil)
        elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
            local itemID = nil
            if type(arg1) == "table" and not ns.IsSecret(arg1) then
                itemID = arg1.itemID
            end
            ns.OnWatchlistSearchResult(itemID, arg1)
        elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
            ns.OnAuctionHouseThrottleReady()
        elseif event == "AUCTION_HOUSE_CLOSED" then
            if watchState.running then
                ns.StopWatchlistScan()
            end
        end
    end)
    ns.watchlistScannerFrame = frame
end
