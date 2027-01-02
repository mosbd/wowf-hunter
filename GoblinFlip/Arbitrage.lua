local _, ns = ...

-- ============================================================================
-- GoblinFlip 套利引擎契约（纯函数，可供 Lua 5.1 单测直接调用）
--
-- 市场前提（WoW: Forever 1.60.1）：
--   现代商品拍卖行不锁堆叠，买家可以从最低价层起买任意数量；
--   纯一口价，无人使用竞标；低价层经常被压价，适合扫断层。
--
-- 输入 itemAgg:
--   tiers[] = { price, qty } 升序整数单价层
--   minUnit, medianUnit, listingCount, totalQty, vendorSellPrice, quality, name, bindType
-- 不可卖店：ns.IsNonVendorItem 命中内置表、db.nonVendorItems 或 bindType==1 时，
--   EvaluateVendorSweep 与 CollectBrowseVerifyCandidates 立即跳过该物品。
-- 输入 history:
--   samples[], medianUnit, seenScans, lastScanAt
-- 输入 settings:
--   capitalCopper, maxSingleRatio, maxSingleCopper/maxSingleBuy,
--   minProfit / minProfitCopper, minUnitProfit, ahCutRate
-- 利润门槛：四类成交都必须 totalProfit >= minProfit（默认 50 银）。
-- 非堆叠物品（maxStack==1，或 maxStack 未知且 classID 为武器/护甲/配方）
-- 还必须 unitProfit >= minUnitProfit（默认 20 银）。可堆叠商品一次点击买整组，
-- 只看总利润。
--
-- 成交分类:
--   VENDOR     [卖店]  低于卖店价的数量扫货，0% 抽成，受单笔上限截断
--   DISENCHANT [拆魔]  绿色护甲/武器按装等拆出材料期望净利，扣 5% 抽成
--   GAP        [断层]  扫掉可负担的薄 tier1，按保守价重挂，扣 5% 抽成
--   SNIPE      [抄底]  相对至少 3 个小时样本的保守参考价严重低估，扣 5% 抽成，净 ROI >= 30%
-- [断层] 反钓鱼：quality<=1 仅保留 Trade Goods(7)/Consumable(0)/Recipe(9)/Container(1)；
--   tier2 > tier1 * 6 视为钓饵墙；要求 totalQty >= 10 或 listingCount >= 4。
--   可堆叠商品还要求 tier2.qty >= 5 或 listingCount >= 4；不可堆叠要求 tier2.qty >= 2
--   或 history.seenScans >= 2 且 medianUnit > 0。history 满 2 小时样本时，
--   sellPrice 不超过 min(tier2.price - 1, floor(history.medianUnit * 1.5))。
-- [抄底] 必须 history.seenScans >= 3，禁止回退单次 medianUnit 或当次快照中位价；
--   必须有真实多层盘口 tiers[2].price > tiers[1].price；
--   sellPrice = min(refUnit, tier2.price - 1, floor(tier1.price * 5))，且必须高于买价。
-- 绿色护甲/武器（quality==2 且 classID 为 2 或 4）一律排除 [断层]/[抄底]，
-- 即使 hasRandomSuffix 为假；它们只评估 [卖店] 与 [拆魔]。
-- 排序:
--   1) VENDOR 按 netProfit 降序
--   2) DISENCHANT 按 netProfit 降序
--   3) GAP 按 netProfit 降序
--   4) SNIPE 按 netProfit 降序
--
-- 浏览桶 source=="browse" 只有 minPrice + totalQuantity，禁止把 totalQty 当成
--   最低价层数量去出 [卖店]/[拆魔]。EvaluateVendorSweep / EvaluateDisenchantDeal
--   对 source=="browse" 一律返回 nil。已核实多层盘口 source 为
--   "verify" / "watchlist" / "passive" / "replicate"，或单测合成桶 source==nil。
-- 流式上榜：EvaluateSingleItemDeal 只评估当前这一件，评分规则与 EvaluateScan
--   共用 EvaluateItemDeals，禁止另写一套门槛。priceHistory 是整表快照，按 itemID 取行。
--   UpsertStreamedDeal(deals, itemID, deal) 先删掉同 itemID 旧行，deal 非空再追加，
--   再用 SortDeals 按 VENDOR > DISENCHANT > GAP > SNIPE、利润降序重排。
--   返回 changed：新增、替换或删除为 true；原先没有且现在也没有为 false。
--   精扫/复核每跳只做这一件 O(1) 评估 + O(|deals|) 列表更新，禁止对全部
--   lastAggregates 调用 EvaluateScan。
-- CollectBrowseVerifyCandidates：全服浏览盘口只有 1 层（minPrice + totalQuantity），
-- 收尾后挑出最多 MAX_VERIFY_CANDIDATES=80 件候选，交给 SendSearchQuery 精准复核。
-- 优先级 VENDOR > DISENCHANT > SNIPE，组内按估计利润降序，itemID 去重。
-- 候选估计必须继续检查 source=="browse" 桶：对浏览桶做浅拷贝并去掉 source，
--   再调用 EvaluateVendorSweep / EvaluateDisenchantDeal，禁止依赖它们对浏览桶返回成交。
-- VENDOR：卖店价高于最低单价即可（哪怕只高 1 铜），且按可负担数量估计总利润
--   >= max(1, minProfit)；非堆叠还要求单件利润 >= minUnitProfit。浏览估计已通过
--   EvaluateVendorSweep 的也收录。EvaluateVendorSweep 默认仍要求总利润 >= 1 银；
--   仅当 minProfit 或 minProfitCopper 被显式设为 0 时，卖店总利润门槛降到 1 铜。
--   不可卖店物品（内置 5530 致盲粉、用户黑名单、拾取绑定）整件跳过，不占用复核名额。
-- DISENCHANT：浏览估计已通过 EvaluateDisenchantDeal。
-- SNIPE：可转卖（非灰色垃圾、无随机后缀、非绿装护甲/武器），priceHistory 至少 3 个样本，
--   refUnit = ComputeConservativeRefUnit(samples) > 0，
--   minUnit <= floor(refUnit * snipeRefRatio)，且 (refUnit - minUnit) >= minUnitProfit
--   或可堆叠估计总利润 >= minProfit。
-- ============================================================================

local function Num(value, fallback)
    local n = tonumber(value)
    if n == nil then
        return fallback
    end
    return n
end

-- 致盲粉 5530：WoW: Forever 1.60.1 热修后无法卖店，但 GetItemInfo 仍返回 sellPrice=125。
ns.NON_VENDOR_BUILTIN = { [5530] = true }

function ns.IsNonVendorItem(itemID, db, itemAgg)
    itemID = tonumber(itemID)
    if itemID and ns.NON_VENDOR_BUILTIN and ns.NON_VENDOR_BUILTIN[itemID] then
        return true
    end
    db = db or ns.db
    if itemID and type(db) == "table" and type(db.nonVendorItems) == "table" then
        if db.nonVendorItems[itemID] or db.nonVendorItems[tostring(itemID)] then
            return true
        end
    end
    if itemAgg and tonumber(itemAgg.bindType) == 1 then
        return true
    end
    return false
end

function ns.IsNonStackable(record)
    if type(record) ~= "table" then
        return false
    end
    local maxStack = tonumber(record.maxStack)
    if maxStack and maxStack > 1 then
        return false
    end
    if maxStack == 1 then
        return true
    end
    local classID = tonumber(record.classID)
    return classID == 2 or classID == 4 or classID == 9
end

function ns.BuildArbitrageSettings(db)
    db = db or ns.db or ns.DEFAULTS or {}
    local capital = math.max(1, math.floor(Num(db.capitalCopper, 300000)))
    local ratio = Num(db.maxSingleRatio, 0.30)
    local maxSingle = math.floor(capital * ratio)
    local minProfit
    if db.minProfit ~= nil then
        minProfit = math.max(0, math.floor(Num(db.minProfit, 5000)))
    elseif db.minProfitCopper ~= nil then
        minProfit = math.max(0, math.floor(Num(db.minProfitCopper, 1000)))
    else
        minProfit = 5000
    end
    local minUnitProfit = math.max(0, math.floor(Num(db.minUnitProfit, 2000)))
    return {
        capitalCopper = capital,
        maxSingleRatio = ratio,
        maxSingleCopper = maxSingle,
        maxSingleBuy = maxSingle,
        minProfit = minProfit,
        minProfitCopper = minProfit,
        minUnitProfit = minUnitProfit,
        minRoiPct = Num(db.minRoiPct, 20),
        snipeMinRoiPct = 30,
        gapMinMargin = 0.25,
        minListings = math.max(1, math.floor(Num(db.minListings, 3))),
        ahCutRate = Num(db.ahCutRate, 0.05),
        vendorMinProfit = 100,
        snipeRefRatio = 0.65,
    }
end

function ns.GetArbitrageSettings()
    return ns.BuildArbitrageSettings(ns.db)
end

ns.MAX_VERIFY_CANDIDATES = 80

function ns.IsUnverifiedBrowseBucket(itemAgg)
    return type(itemAgg) == "table" and itemAgg.source == "browse"
end

local function BrowseEstimateCopy(itemAgg)
    if type(itemAgg) ~= "table" or itemAgg.source ~= "browse" then
        return itemAgg
    end
    local copy = {}
    for key, value in pairs(itemAgg) do
        copy[key] = value
    end
    copy.source = nil
    return copy
end

function ns.PassesDealProfitGates(deal, itemAgg, settings)
    settings = settings or ns.BuildArbitrageSettings()
    if type(deal) ~= "table" then
        return false
    end
    local totalProfit = math.floor(Num(deal.netProfit, 0))
    local minProfit = math.floor(Num(settings.minProfit, Num(settings.minProfitCopper, 5000)))
    if totalProfit < minProfit then
        return false
    end
    local record = itemAgg or deal
    if ns.IsNonStackable(record) then
        local unitProfit = math.floor(Num(deal.netUnitProfit, totalProfit))
        local minUnitProfit = math.floor(Num(settings.minUnitProfit, 2000))
        if unitProfit < minUnitProfit then
            return false
        end
    end
    return true
end

function ns.PassesLiquidityGuard(itemAgg, history, settings)
    settings = settings or ns.BuildArbitrageSettings()
    local listingCount = Num(itemAgg and itemAgg.listingCount, 0)
    local totalQty = Num(itemAgg and itemAgg.totalQty, 0)
    if listingCount >= settings.minListings or totalQty >= 3 or listingCount >= 2 then
        return true
    end
    local seen = Num(history and history.seenScans, 0)
    local median = Num(history and history.medianUnit, 0)
    return seen >= 2 and median > 0
end

function ns.ResolveRefUnit(itemAgg, history, settings)
    settings = settings or ns.BuildArbitrageSettings()
    local histMedian = Num(history and history.medianUnit, 0)
    local seen = Num(history and history.seenScans, 0)
    if seen >= 2 and histMedian > 0 then
        return histMedian
    end
    local scanMedian = Num(itemAgg and itemAgg.medianUnit, 0)
    if scanMedian > 0 and ns.PassesLiquidityGuard(itemAgg, history, settings) then
        return scanMedian
    end
    local second = Num(itemAgg and itemAgg.secondUnitBuyout, 0)
    if second <= 0 and itemAgg and itemAgg.tiers and itemAgg.tiers[2] then
        second = Num(itemAgg.tiers[2].price, 0)
    end
    if second > 0 then
        return second
    end
    return nil
end

local function ItemName(itemAgg)
    return (itemAgg and (itemAgg.name or itemAgg.itemName)) or ("物品" .. tostring(itemAgg and itemAgg.itemID or 0))
end

function ns.EvaluateVendorSweep(itemAgg, settings)
    settings = settings or ns.BuildArbitrageSettings()
    if type(itemAgg) ~= "table" or type(itemAgg.tiers) ~= "table" then
        return nil
    end
    -- 浏览盘口把 totalQuantity 误写成最低价层数量，未复核前禁止出 [卖店]。
    if ns.IsUnverifiedBrowseBucket(itemAgg) then
        return nil
    end
    if ns.IsNonVendorItem(itemAgg.itemID, ns.db, itemAgg) then
        return nil
    end
    local vendor = math.floor(Num(itemAgg.vendorSellPrice, 0))
    if vendor <= 0 then
        return nil
    end
    local maxBuy = settings.maxSingleBuy or settings.maxSingleCopper
    local qty, cost = 0, 0
    for i = 1, #itemAgg.tiers do
        local tier = itemAgg.tiers[i]
        local price = math.floor(Num(tier.price, 0))
        local tierQty = math.floor(Num(tier.qty, 0))
        if price <= 0 or tierQty <= 0 then
            -- skip malformed tier
        elseif price >= vendor then
            break
        else
            local remain = maxBuy - cost
            local affordable = math.floor(remain / price)
            if affordable <= 0 then
                break
            end
            local take = math.min(tierQty, affordable)
            qty = qty + take
            cost = cost + take * price
        end
    end
    if qty <= 0 or cost <= 0 then
        return nil
    end
    local netProfit = vendor * qty - cost
    local vendorFloor = settings.vendorMinProfit or 100
    local minProfit = settings.minProfit
    if minProfit == nil then
        minProfit = settings.minProfitCopper
    end
    if minProfit ~= nil and math.floor(Num(minProfit, 0)) == 0 then
        vendorFloor = 1
    end
    if netProfit < vendorFloor then
        return nil
    end
    local unit = math.floor(cost / qty)
    local roiPct = 0
    if cost > 0 then
        roiPct = (netProfit / cost) * 100
    end
    return {
        kind = "VENDOR",
        tag = "[卖店]",
        itemID = itemAgg.itemID,
        name = ItemName(itemAgg),
        count = qty,
        buyQty = qty,
        quality = itemAgg.quality or 1,
        buyoutPrice = cost,
        totalCost = cost,
        unitBuyout = unit,
        vendorSellPrice = vendor,
        refUnit = vendor,
        sellPrice = vendor,
        netUnitProfit = vendor - unit,
        netProfit = netProfit,
        roiPct = roiPct,
        listingCount = itemAgg.listingCount,
        totalQty = itemAgg.totalQty,
        classID = itemAgg.classID,
        maxStack = itemAgg.maxStack,
        ahCutRate = 0,
    }
end

function ns.IsGreenGearResaleBlocked(itemAgg)
    if type(itemAgg) ~= "table" then
        return false
    end
    local quality = Num(itemAgg.quality, 0)
    local classID = Num(itemAgg.classID, -1)
    return quality == 2 and (classID == 2 or classID == 4)
end

function ns.EvaluateGapDeal(itemAgg, history, settings)
    settings = settings or ns.BuildArbitrageSettings()
    if type(itemAgg) ~= "table" or type(itemAgg.tiers) ~= "table" or #itemAgg.tiers < 2 then
        return nil
    end
    if itemAgg.hasRandomSuffix then
        return nil
    end
    if ns.IsGreenGearResaleBlocked(itemAgg) then
        return nil
    end
    local quality = Num(itemAgg.quality, 1)
    if quality < 1 then
        return nil
    end
    local classID = Num(itemAgg.classID, -1)
    if quality <= 1 and classID ~= 0 and classID ~= 1 and classID ~= 7 and classID ~= 9 then
        return nil
    end
    local totalQty = Num(itemAgg.totalQty, 0)
    local listingCount = Num(itemAgg.listingCount, 0)
    if totalQty < 10 and listingCount < 4 then
        return nil
    end
    local tier1 = itemAgg.tiers[1]
    local tier2 = itemAgg.tiers[2]
    local t1Price = math.floor(Num(tier1.price, 0))
    local t1Qty = math.floor(Num(tier1.qty, 0))
    local t2Price = math.floor(Num(tier2.price, 0))
    local t2Qty = math.floor(Num(tier2.qty, 0))
    if t1Price <= 0 or t1Qty <= 0 or t2Price <= 0 then
        return nil
    end
    if t2Price > t1Price * 6 then
        return nil
    end
    local seen = Num(history and history.seenScans, 0)
    local histMedian = Num(history and history.medianUnit, 0)
    if ns.IsNonStackable(itemAgg) then
        if t2Qty < 2 and not (seen >= 2 and histMedian > 0) then
            return nil
        end
    elseif t2Qty < 5 and listingCount < 4 then
        return nil
    end
    local maxBuy = settings.maxSingleBuy or settings.maxSingleCopper
    local tier1Cost = t1Price * t1Qty
    if tier1Cost > maxBuy then
        return nil
    end
    local rawSell = t2Price
    local median = Num(itemAgg.medianUnit, 0)
    if median <= 0 then
        median = Num(history and history.medianUnit, 0)
    end
    if median > 0 then
        rawSell = math.min(rawSell, math.floor(median * 1.35))
    end
    local sellPrice = math.max(1, rawSell - 1)
    if seen >= 2 and histMedian > 0 then
        sellPrice = math.min(sellPrice, t2Price - 1, math.floor(histMedian * 1.5))
    end
    if sellPrice <= t1Price then
        return nil
    end
    local cut = settings.ahCutRate or 0.05
    local netPerUnit = math.floor(sellPrice * (1 - cut)) - t1Price
    local netProfit = netPerUnit * t1Qty
    local margin = 0
    if t1Price > 0 then
        margin = netPerUnit / t1Price
    end
    if margin < (settings.gapMinMargin or 0.25) or netProfit < settings.minProfitCopper then
        return nil
    end
    return {
        kind = "GAP",
        tag = "[断层]",
        itemID = itemAgg.itemID,
        name = ItemName(itemAgg),
        count = t1Qty,
        buyQty = t1Qty,
        quality = quality,
        buyoutPrice = tier1Cost,
        totalCost = tier1Cost,
        unitBuyout = t1Price,
        nextWallPrice = t2Price,
        rawSell = rawSell,
        sellPrice = sellPrice,
        refUnit = sellPrice,
        medianUnit = median,
        netUnitProfit = netPerUnit,
        netProfit = netProfit,
        margin = margin,
        roiPct = margin * 100,
        listingCount = listingCount,
        totalQty = totalQty,
        classID = itemAgg.classID,
        maxStack = itemAgg.maxStack,
        ahCutRate = cut,
    }
end

function ns.EvaluateSnipeDeal(itemAgg, history, settings)
    settings = settings or ns.BuildArbitrageSettings()
    if type(itemAgg) ~= "table" then
        return nil
    end
    if itemAgg.hasRandomSuffix then
        return nil
    end
    if ns.IsGreenGearResaleBlocked(itemAgg) then
        return nil
    end
    local quality = Num(itemAgg.quality, 0)
    if quality < 1 then
        return nil
    end
    local seen = Num(history and history.seenScans, 0)
    local refUnit = math.floor(Num(history and history.medianUnit, 0))
    if seen < 3 or refUnit <= 0 then
        return nil
    end
    if type(itemAgg.tiers) ~= "table" or not itemAgg.tiers[1] or not itemAgg.tiers[2] then
        return nil
    end
    local tier1 = itemAgg.tiers[1]
    local tier2 = itemAgg.tiers[2]
    local unit = math.floor(Num(tier1.price, 0))
    local t2Price = math.floor(Num(tier2.price, 0))
    if unit <= 0 or t2Price <= unit then
        return nil
    end
    local maxBuy = settings.maxSingleBuy or settings.maxSingleCopper
    if unit > maxBuy then
        return nil
    end
    if unit > math.floor(refUnit * (settings.snipeRefRatio or 0.65)) then
        return nil
    end
    local sellPrice = math.min(refUnit, t2Price - 1, math.floor(unit * 5))
    if sellPrice <= unit then
        return nil
    end
    local cut = settings.ahCutRate or 0.05
    local taxed = math.floor(sellPrice * (1 - cut))
    local netUnitProfit = taxed - unit
    local roiPct = (netUnitProfit / unit) * 100
    if roiPct < (settings.snipeMinRoiPct or 30) then
        return nil
    end
    local avail = 1
    if itemAgg.tiers and itemAgg.tiers[1] then
        avail = math.max(1, math.floor(Num(itemAgg.tiers[1].qty, 1)))
    end
    local buyQty = math.min(avail, math.floor(maxBuy / unit))
    if buyQty <= 0 then
        return nil
    end
    -- 单件装备/配方/背包优先按 1 件展示；严重低估的商品可买到单笔上限。
    if avail <= 1 then
        buyQty = 1
    end
    local totalCost = buyQty * unit
    local netProfit = netUnitProfit * buyQty
    if netProfit < settings.minProfitCopper or totalCost > maxBuy then
        return nil
    end
    return {
        kind = "SNIPE",
        tag = "[抄底]",
        itemID = itemAgg.itemID,
        name = ItemName(itemAgg),
        count = buyQty,
        buyQty = buyQty,
        quality = quality,
        buyoutPrice = totalCost,
        totalCost = totalCost,
        unitBuyout = unit,
        vendorSellPrice = itemAgg.vendorSellPrice,
        refUnit = refUnit,
        sellPrice = sellPrice,
        taxedUnit = taxed,
        netUnitProfit = netUnitProfit,
        netProfit = netProfit,
        roiPct = roiPct,
        margin = netUnitProfit / unit,
        listingCount = itemAgg.listingCount,
        totalQty = itemAgg.totalQty,
        classID = itemAgg.classID,
        maxStack = itemAgg.maxStack,
        ahCutRate = cut,
        medianUnit = history and history.medianUnit or itemAgg.medianUnit,
    }
end

local function DealSortKey(deal)
    if deal.kind == "VENDOR" then
        return 1
    end
    if deal.kind == "DISENCHANT" then
        return 2
    end
    if deal.kind == "GAP" then
        return 3
    end
    return 4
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

function ns.EvaluateItemDeals(itemAgg, history, settings, aggregates)
    settings = settings or ns.BuildArbitrageSettings()
    local deals = {}
    if type(itemAgg) ~= "table" then
        return deals
    end
    local vendorDeal = ns.EvaluateVendorSweep(itemAgg, settings)
    if vendorDeal then
        if ns.PassesDealProfitGates(vendorDeal, itemAgg, settings) then
            deals[#deals + 1] = vendorDeal
        end
        return deals
    end
    if ns.EvaluateDisenchantDeal then
        local deDeal = ns.EvaluateDisenchantDeal(itemAgg, settings, aggregates)
        if deDeal then
            if ns.PassesDealProfitGates(deDeal, itemAgg, settings) then
                deals[#deals + 1] = deDeal
            end
            return deals
        end
    end
    local gapDeal = ns.EvaluateGapDeal(itemAgg, history, settings)
    if gapDeal then
        if ns.PassesDealProfitGates(gapDeal, itemAgg, settings) then
            deals[#deals + 1] = gapDeal
        end
        return deals
    end
    local snipeDeal = ns.EvaluateSnipeDeal(itemAgg, history, settings)
    if snipeDeal and ns.PassesDealProfitGates(snipeDeal, itemAgg, settings) then
        deals[#deals + 1] = snipeDeal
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
        itemAgg.itemID = itemAgg.itemID or itemID
        local history = priceHistory[itemID] or priceHistory[tostring(itemID)]
        local itemDeals = ns.EvaluateItemDeals(itemAgg, history, settings, aggregates)
        for i = 1, #itemDeals do
            deals[#deals + 1] = itemDeals[i]
        end
    end
    return ns.SortDeals(deals)
end

function ns.EvaluateSingleItemDeal(itemAgg, priceHistory, settings)
    settings = settings or ns.BuildArbitrageSettings()
    if type(itemAgg) ~= "table" then
        return nil
    end
    local itemID = itemAgg.itemID
    local history = nil
    if type(priceHistory) == "table" and itemID ~= nil then
        history = priceHistory[itemID] or priceHistory[tostring(itemID)]
        if type(history) ~= "table" then
            history = nil
        end
    end
    local itemDeals = ns.EvaluateItemDeals(itemAgg, history, settings, ns.lastAggregates)
    if type(itemDeals) == "table" then
        return itemDeals[1]
    end
    return nil
end

function ns.UpsertStreamedDeal(deals, itemID, deal)
    if type(deals) ~= "table" then
        return false
    end
    itemID = tonumber(itemID)
    if not itemID then
        return false
    end
    local had = false
    local i = 1
    while i <= #deals do
        local row = deals[i]
        if type(row) == "table" and tonumber(row.itemID) == itemID then
            table.remove(deals, i)
            had = true
        else
            i = i + 1
        end
    end
    if deal ~= nil then
        deals[#deals + 1] = deal
        ns.SortDeals(deals)
        return true
    end
    if had then
        ns.SortDeals(deals)
        return true
    end
    return false
end

local function HistoryRow(priceHistory, itemID)
    if type(priceHistory) ~= "table" then
        return nil
    end
    local row = priceHistory[itemID] or priceHistory[tostring(itemID)]
    if type(row) == "table" then
        return row
    end
    return nil
end

local function BucketMinUnit(itemAgg)
    local minUnit = math.floor(Num(itemAgg and (itemAgg.minUnit or itemAgg.minUnitBuyout), 0))
    if minUnit <= 0 and itemAgg and itemAgg.tiers and itemAgg.tiers[1] then
        minUnit = math.floor(Num(itemAgg.tiers[1].price, 0))
    end
    return minUnit
end

local function AffordableQty(minUnit, totalQty, settings)
    totalQty = math.max(0, math.floor(Num(totalQty, 0)))
    minUnit = math.floor(Num(minUnit, 0))
    if minUnit <= 0 or totalQty <= 0 then
        return 0
    end
    local maxBuy = math.floor(Num(settings.maxSingleBuy, Num(settings.maxSingleCopper, 0)))
    local maxAffordable = math.floor(maxBuy / minUnit)
    if maxAffordable < 0 then
        maxAffordable = 0
    end
    return math.min(totalQty, maxAffordable)
end

local function RememberCandidate(best, itemID, group, profit)
    itemID = math.floor(Num(itemID, 0))
    if itemID <= 0 then
        return
    end
    profit = math.floor(Num(profit, 0))
    local prev = best[itemID]
    if not prev or group < prev.group or (group == prev.group and profit > prev.profit) then
        best[itemID] = {
            itemID = itemID,
            group = group,
            profit = profit,
        }
    end
end

local function VendorCandidateProfit(itemAgg, settings)
    local vendor = math.floor(Num(itemAgg.vendorSellPrice, 0))
    local minUnit = BucketMinUnit(itemAgg)
    if vendor <= 0 or minUnit <= 0 then
        return nil
    end
    local unitProfit = vendor - minUnit
    if unitProfit <= 0 then
        return nil
    end
    local qty = AffordableQty(minUnit, itemAgg.totalQty, settings)
    if qty <= 0 then
        return nil
    end
    local totalProfit = unitProfit * qty
    local minProfit = math.floor(Num(settings.minProfit, Num(settings.minProfitCopper, 5000)))
    local profitFloor = math.max(1, minProfit)
    if ns.IsNonStackable(itemAgg) then
        local minUnitProfit = math.floor(Num(settings.minUnitProfit, 2000))
        if unitProfit < minUnitProfit or totalProfit < profitFloor then
            return nil
        end
    elseif totalProfit < profitFloor then
        return nil
    end
    return totalProfit
end

local function SnipeCandidateProfit(itemAgg, history, settings)
    if type(itemAgg) ~= "table" then
        return nil
    end
    if itemAgg.hasRandomSuffix then
        return nil
    end
    if ns.IsGreenGearResaleBlocked(itemAgg) then
        return nil
    end
    local quality = math.floor(Num(itemAgg.quality, 0))
    if quality < 1 then
        return nil
    end
    local samples = history and history.samples
    if type(samples) ~= "table" or #samples < 3 then
        return nil
    end
    local refUnit = 0
    if ns.ComputeConservativeRefUnit then
        refUnit = math.floor(Num(ns.ComputeConservativeRefUnit(samples), 0))
    end
    if refUnit <= 0 then
        return nil
    end
    local minUnit = BucketMinUnit(itemAgg)
    if minUnit <= 0 then
        return nil
    end
    local ratio = Num(settings.snipeRefRatio, 0.65)
    if minUnit > math.floor(refUnit * ratio) then
        return nil
    end
    local unitProfit = refUnit - minUnit
    local minUnitProfit = math.floor(Num(settings.minUnitProfit, 2000))
    local minProfit = math.floor(Num(settings.minProfit, Num(settings.minProfitCopper, 5000)))
    local qty = AffordableQty(minUnit, itemAgg.totalQty, settings)
    if qty <= 0 then
        qty = 1
    end
    local totalProfit = unitProfit * qty
    if unitProfit >= minUnitProfit then
        return totalProfit
    end
    if not ns.IsNonStackable(itemAgg) and totalProfit >= minProfit then
        return totalProfit
    end
    return nil
end

function ns.CollectBrowseVerifyCandidates(aggregates, priceHistory, settings)
    settings = settings or ns.GetArbitrageSettings()
    priceHistory = priceHistory or {}
    local best = {}
    if type(aggregates) ~= "table" then
        return {}
    end
    for itemID, itemAgg in pairs(aggregates) do
        if type(itemAgg) == "table" then
            itemAgg.itemID = itemAgg.itemID or itemID
            -- 不可卖店物品不进入精准复核，避免浪费 SendSearchQuery 名额。
            if not ns.IsNonVendorItem(itemAgg.itemID, ns.db, itemAgg) then
                local history = HistoryRow(priceHistory, itemAgg.itemID)
                -- 浏览桶仍要估计候选；成交评估本身会拒绝 source=="browse"。
                local estimateAgg = BrowseEstimateCopy(itemAgg)
                local vendorProfit = VendorCandidateProfit(estimateAgg, settings)
                local vendorDeal = ns.EvaluateVendorSweep(estimateAgg, settings)
                if vendorDeal and ns.PassesDealProfitGates(vendorDeal, estimateAgg, settings) then
                    vendorProfit = math.max(vendorProfit or 0, math.floor(Num(vendorDeal.netProfit, 0)))
                end
                if vendorProfit then
                    RememberCandidate(best, itemAgg.itemID, 1, vendorProfit)
                end
                if ns.EvaluateDisenchantDeal then
                    local deDeal = ns.EvaluateDisenchantDeal(estimateAgg, settings, aggregates)
                    if deDeal and ns.PassesDealProfitGates(deDeal, estimateAgg, settings) then
                        RememberCandidate(best, itemAgg.itemID, 2, deDeal.netProfit)
                    end
                end
                local snipeProfit = SnipeCandidateProfit(itemAgg, history, settings)
                if snipeProfit then
                    RememberCandidate(best, itemAgg.itemID, 3, snipeProfit)
                end
            end
        end
    end
    local rows = {}
    for _, row in pairs(best) do
        rows[#rows + 1] = row
    end
    table.sort(rows, function(a, b)
        if a.group ~= b.group then
            return a.group < b.group
        end
        if a.profit ~= b.profit then
            return a.profit > b.profit
        end
        return a.itemID < b.itemID
    end)
    local cap = math.max(1, math.floor(Num(ns.MAX_VERIFY_CANDIDATES, 80)))
    local out = {}
    for i = 1, math.min(#rows, cap) do
        out[i] = rows[i].itemID
    end
    return out
end
