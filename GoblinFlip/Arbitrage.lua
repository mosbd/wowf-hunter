local _, ns = ...

-- ============================================================================
-- GoblinFlip 套利引擎契约（纯函数，可供 Lua 5.1 单测直接调用）
--
-- 输入 listing:
--   itemID, name, count, quality, buyoutPrice, unitBuyout,
--   vendorSellPrice, classID, subClassID
-- 输入 itemAgg:
--   minUnitBuyout, secondUnitBuyout, listingCount, totalQty, listings
-- 输入 history:
--   samples[], medianUnit, seenScans, lastScanAt
-- 输入 settings:
--   capitalCopper, maxSingleRatio, minProfitCopper, minRoiPct,
--   minListings, ahCutRate
--
-- 成交分类:
--   VENDOR  卖店必赚：unitBuyout < vendorSellPrice，0% 抽成，整单净利 >= 100
--   SNIPE   低价抄底：保守参考价扣 5% 抽成后净利与 ROI 达标
-- 排序:
--   1) VENDOR 按 netProfit 降序
--   2) SNIPE 且 fastMoving 按 netProfit 降序
--   3) 其余 SNIPE 按 netProfit 降序
-- ============================================================================

local FAST_CLASS = {
    [0] = true, -- Consumable
    [6] = true, -- Projectile
    [7] = true, -- Trade Goods
}

local function Num(value, fallback)
    local n = tonumber(value)
    if n == nil then
        return fallback
    end
    return n
end

function ns.BuildArbitrageSettings(db)
    db = db or ns.db or ns.DEFAULTS or {}
    local capital = math.max(1, math.floor(Num(db.capitalCopper, 300000)))
    local ratio = Num(db.maxSingleRatio, 0.30)
    return {
        capitalCopper = capital,
        maxSingleRatio = ratio,
        maxSingleCopper = math.floor(capital * ratio),
        minProfitCopper = math.max(1, math.floor(Num(db.minProfitCopper, 1000))),
        minRoiPct = Num(db.minRoiPct, 20),
        minListings = math.max(1, math.floor(Num(db.minListings, 3))),
        ahCutRate = Num(db.ahCutRate, 0.05),
        vendorMinProfit = 100,
    }
end

function ns.IsFastMoving(classID)
    local id = tonumber(classID)
    return id ~= nil and FAST_CLASS[id] == true
end

function ns.PassesLiquidityGuard(itemAgg, history, settings)
    settings = settings or ns.BuildArbitrageSettings()
    local listingCount = Num(itemAgg and itemAgg.listingCount, 0)
    if listingCount >= settings.minListings then
        return true
    end
    local seen = Num(history and history.seenScans, 0)
    local median = Num(history and history.medianUnit, 0)
    return seen >= 2 and median > 0
end

function ns.ResolveRefUnit(itemAgg, history, settings)
    settings = settings or ns.BuildArbitrageSettings()
    local second = Num(itemAgg and itemAgg.secondUnitBuyout, 0)
    local median = Num(history and history.medianUnit, 0)
    local listingCount = Num(itemAgg and itemAgg.listingCount, 0)
    local seen = Num(history and history.seenScans, 0)
    local hasSecond = second > 0
    local hasMedian = median > 0
    if hasSecond and hasMedian then
        return math.min(second, median)
    end
    if hasSecond and listingCount >= settings.minListings then
        return second
    end
    if hasMedian and seen >= 2 then
        return median
    end
    return nil
end

function ns.EvaluateVendorDeal(listing, settings)
    settings = settings or ns.BuildArbitrageSettings()
    if type(listing) ~= "table" then
        return nil
    end
    local count = math.floor(Num(listing.count, 0))
    local buyout = math.floor(Num(listing.buyoutPrice, 0))
    local vendor = math.floor(Num(listing.vendorSellPrice, 0))
    local unit = Num(listing.unitBuyout, 0)
    if unit <= 0 and count > 0 then
        unit = buyout / count
    end
    if vendor <= 0 or unit <= 0 or count <= 0 or buyout <= 0 then
        return nil
    end
    if unit >= vendor then
        return nil
    end
    if buyout > settings.maxSingleCopper then
        return nil
    end
    local netProfit = math.floor((vendor - unit) * count)
    if netProfit < (settings.vendorMinProfit or 100) then
        return nil
    end
    local roiPct = 0
    if unit > 0 then
        roiPct = ((vendor - unit) / unit) * 100
    end
    return {
        kind = "VENDOR",
        tag = "[卖店]",
        fastMoving = false,
        itemID = listing.itemID,
        name = listing.name or listing.itemName or ("物品" .. tostring(listing.itemID or 0)),
        count = count,
        quality = listing.quality or listing.itemQuality or 1,
        buyoutPrice = buyout,
        unitBuyout = unit,
        vendorSellPrice = vendor,
        refUnit = vendor,
        netUnitProfit = vendor - unit,
        netProfit = netProfit,
        roiPct = roiPct,
        listingCount = listing.listingCount,
        classID = listing.classID,
        ahCutRate = 0,
    }
end

function ns.EvaluateSnipeDeal(listing, itemAgg, history, settings)
    settings = settings or ns.BuildArbitrageSettings()
    if type(listing) ~= "table" then
        return nil
    end
    local quality = Num(listing.quality, Num(listing.itemQuality, 0))
    if quality < 1 then
        return nil
    end
    local count = math.floor(Num(listing.count, 0))
    local buyout = math.floor(Num(listing.buyoutPrice, 0))
    local unit = Num(listing.unitBuyout, 0)
    if unit <= 0 and count > 0 then
        unit = buyout / count
    end
    if count <= 0 or buyout <= 0 or unit <= 0 then
        return nil
    end
    if buyout > settings.maxSingleCopper then
        return nil
    end
    if not ns.PassesLiquidityGuard(itemAgg, history, settings) then
        return nil
    end
    local refUnit = ns.ResolveRefUnit(itemAgg, history, settings)
    if not refUnit or refUnit <= 0 then
        return nil
    end
    local taxed = math.floor(refUnit * (1 - settings.ahCutRate))
    local netUnitProfit = taxed - unit
    local netProfit = math.floor(netUnitProfit * count)
    local roiPct = (netUnitProfit / unit) * 100
    if netProfit < settings.minProfitCopper or roiPct < settings.minRoiPct then
        return nil
    end
    local classID = listing.classID or (itemAgg and itemAgg.classID)
    local fast = ns.IsFastMoving(classID)
    return {
        kind = "SNIPE",
        tag = fast and "[快销]" or "[抄底]",
        fastMoving = fast,
        itemID = listing.itemID,
        name = listing.name or listing.itemName or ("物品" .. tostring(listing.itemID or 0)),
        count = count,
        quality = quality,
        buyoutPrice = buyout,
        unitBuyout = unit,
        vendorSellPrice = listing.vendorSellPrice,
        refUnit = refUnit,
        taxedUnit = taxed,
        netUnitProfit = netUnitProfit,
        netProfit = netProfit,
        roiPct = roiPct,
        listingCount = itemAgg and itemAgg.listingCount or listing.listingCount,
        classID = classID,
        ahCutRate = settings.ahCutRate,
        secondUnitBuyout = itemAgg and itemAgg.secondUnitBuyout,
        medianUnit = history and history.medianUnit,
    }
end

local function DealSortKey(deal)
    if deal.kind == "VENDOR" then
        return 1
    end
    if deal.fastMoving then
        return 2
    end
    return 3
end

function ns.SortDeals(deals)
    table.sort(deals, function(a, b)
        local ka = DealSortKey(a)
        local kb = DealSortKey(b)
        if ka ~= kb then
            return ka < kb
        end
        if a.netProfit ~= b.netProfit then
            return a.netProfit > b.netProfit
        end
        return (a.itemID or 0) < (b.itemID or 0)
    end)
    return deals
end

function ns.EvaluateItemDeals(itemAgg, history, settings)
    settings = settings or ns.BuildArbitrageSettings()
    local deals = {}
    if type(itemAgg) ~= "table" or type(itemAgg.listings) ~= "table" then
        return deals
    end
    for i = 1, #itemAgg.listings do
        local listing = itemAgg.listings[i]
        listing.listingCount = itemAgg.listingCount
        listing.classID = listing.classID or itemAgg.classID
        listing.name = listing.name or itemAgg.name
        local vendorDeal = ns.EvaluateVendorDeal(listing, settings)
        if vendorDeal then
            vendorDeal.listingCount = itemAgg.listingCount
            deals[#deals + 1] = vendorDeal
        else
            local snipeDeal = ns.EvaluateSnipeDeal(listing, itemAgg, history, settings)
            if snipeDeal then
                deals[#deals + 1] = snipeDeal
            end
        end
    end
    return deals
end

function ns.EvaluateScan(aggregates, priceHistory, settings)
    settings = settings or ns.BuildArbitrageSettings()
    priceHistory = priceHistory or {}
    local deals = {}
    if type(aggregates) ~= "table" then
        return deals
    end
    for itemID, itemAgg in pairs(aggregates) do
        local history = priceHistory[itemID] or priceHistory[tostring(itemID)]
        local itemDeals = ns.EvaluateItemDeals(itemAgg, history, settings)
        for i = 1, #itemDeals do
            deals[#deals + 1] = itemDeals[i]
        end
    end
    return ns.SortDeals(deals)
end
