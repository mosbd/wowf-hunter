local _, ns = ...

-- ============================================================================
-- GoblinFlip 拆魔期望值契约（纯函数，可供 Lua 5.1 单测直接调用）
--
-- 仅评估 quality == 2 的绿色护甲（classID 4）与武器（classID 2）。
-- 随机后缀装备（suffixID ~= 0）仍可拆魔；绿色护甲/武器一律不走 [抄底]/[断层] 转卖。
-- itemLevel 取 GetItemInfo 第 4 返回值，并写入聚合 bucket 与 lastSnapshot。
--
-- 材料编号已对照 ItemSparse.db2（build 1.60.1.71346，locale zhCN）：
--   奇异之尘 10940、次级魔法精华 10938、强效魔法精华 10939、小块微光碎片 10978、
--   次级星界精华 10998、灵魂之尘 11083、强效星界精华 11082、大块微光碎片 11084、
--   次级秘法精华 11134、小块闪光碎片 11138、幻象之尘 11137、强效秘法精华 11135、
--   大块闪光碎片 11139、次级虚空精华 11174、小块强光碎片 11177、梦境之尘 11176、
--   强效虚空精华 11175、大块强光碎片 11178、次级不灭精华 16202、小块魔光碎片 14343、
--   幻影之尘 16204、强效不灭精华 16203、大块魔光碎片 14344。
--
-- 绿色拆出权重：
--   护甲 0.75 尘 / 0.20 精华 / 0.05 碎片；ilvl 5-15 无碎片时 0.80 尘 / 0.20 精华。
--   武器 0.20 尘 / 0.75 精华 / 0.05 碎片；ilvl 5-15 无碎片时 0.20 尘 / 0.80 精华。
-- 期望数量：1-2 取 1.5，2-3 取 2.5，4-6 取 5.0，碎片固定 1.0。
--
-- 材料保守单价：当前扫描 aggregates.minUnit -> lastSnapshot.minUnit
--   -> priceHistory.medianUnit。主产物尘或精华价格未知（0/nil）则跳过，禁止编造价。
-- expectedGross 按权重 * 均量 * 单价求和；
-- expectedNet = floor(expectedGross * (1 - ahCutRate))，默认 5% 抽成；
-- netProfit = expectedNet - tier1.price；roi = netProfit / tier1.price。
-- 触发 kind=DISENCHANT [拆魔]：tier1.price > 0、不超过单笔上限、
--   netProfit >= minProfit（默认 50 银）且 roi >= 0.25。
--   绿色护甲/武器 maxStack 为 1，EvaluateItemDeals 还会要求单件净利 >= minUnitProfit。
-- source=="browse" 的浏览桶只有 minPrice + totalQuantity，可能把纯竞标或 1 件薄货
--   伪装成可买数量；EvaluateDisenchantDeal 对未复核浏览桶一律返回 nil。
-- ============================================================================

local DISENCHANT_MIN_ROI = 0.25

-- minLevel, maxLevel, dustID, dustAvg, essenceID, essenceAvg, shardID, shardAvg
local BRACKETS = {
    { 5, 15, 10940, 1.5, 10938, 1.5, 0, 0 },
    { 16, 20, 10940, 2.5, 10939, 1.5, 10978, 1.0 },
    { 21, 25, 10940, 5.0, 10998, 1.5, 10978, 1.0 },
    { 26, 30, 11083, 1.5, 11082, 1.5, 11084, 1.0 },
    { 31, 35, 11083, 3.5, 11134, 1.5, 11138, 1.0 },
    { 36, 40, 11137, 1.5, 11135, 1.5, 11139, 1.0 },
    { 41, 45, 11137, 3.5, 11174, 1.5, 11177, 1.0 },
    { 46, 50, 11176, 1.5, 11175, 1.5, 11178, 1.0 },
    { 51, 55, 11176, 3.5, 16202, 1.5, 14343, 1.0 },
    { 56, 65, 16204, 3.5, 16203, 1.5, 14344, 1.0 },
}

ns.DISENCHANT_BRACKETS = BRACKETS
ns.DISENCHANT_MIN_ROI = DISENCHANT_MIN_ROI

local function Num(value, fallback)
    local n = tonumber(value)
    if n == nil then
        return fallback
    end
    return n
end

local function PositivePrice(value)
    local n = math.floor(Num(value, 0))
    if n > 0 then
        return n
    end
    return nil
end

local function LookupBucket(map, itemID)
    if type(map) ~= "table" or not itemID then
        return nil
    end
    local row = map[itemID] or map[tostring(itemID)]
    if type(row) == "table" then
        return row
    end
    return nil
end

function ns.GetDisenchantBracket(itemLevel)
    itemLevel = math.floor(Num(itemLevel, 0))
    for i = 1, #BRACKETS do
        local row = BRACKETS[i]
        if itemLevel >= row[1] and itemLevel <= row[2] then
            return {
                minLevel = row[1],
                maxLevel = row[2],
                dustID = row[3],
                dustAvg = row[4],
                essenceID = row[5],
                essenceAvg = row[6],
                shardID = (row[7] and row[7] > 0) and row[7] or nil,
                shardAvg = row[8],
            }
        end
    end
    return nil
end

function ns.GetDisenchantWeights(classID, hasShard)
    classID = Num(classID, -1)
    if classID == 4 then
        if hasShard then
            return 0.75, 0.20, 0.05
        end
        return 0.80, 0.20, 0
    end
    if classID == 2 then
        if hasShard then
            return 0.20, 0.75, 0.05
        end
        return 0.20, 0.80, 0
    end
    return nil
end

function ns.LookupMatMinUnit(matID, aggregates)
    matID = math.floor(Num(matID, 0))
    if matID <= 0 then
        return nil
    end
    local bucket = LookupBucket(aggregates, matID)
    local price = bucket and PositivePrice(bucket.minUnit or bucket.minUnitBuyout)
    if price then
        return price
    end
    local db = ns.db
    if type(db) == "table" then
        local snap = LookupBucket(db.lastSnapshot, matID)
        price = snap and PositivePrice(snap.minUnit or snap.minUnitBuyout)
        if price then
            return price
        end
        local hist = LookupBucket(db.priceHistory, matID)
        price = hist and PositivePrice(hist.medianUnit)
        if price then
            return price
        end
    end
    return nil
end

function ns.ComputeDisenchantExpectedGross(itemAgg, aggregates)
    if type(itemAgg) ~= "table" then
        return nil
    end
    local quality = Num(itemAgg.quality, 0)
    if quality ~= 2 then
        return nil
    end
    local classID = Num(itemAgg.classID, -1)
    if classID ~= 2 and classID ~= 4 then
        return nil
    end
    local bracket = ns.GetDisenchantBracket(itemAgg.itemLevel)
    if not bracket then
        return nil
    end
    local hasShard = bracket.shardID ~= nil
    local dustW, essenceW, shardW = ns.GetDisenchantWeights(classID, hasShard)
    if not dustW then
        return nil
    end
    local dustPrice = ns.LookupMatMinUnit(bracket.dustID, aggregates)
    local essencePrice = ns.LookupMatMinUnit(bracket.essenceID, aggregates)
    if not dustPrice or not essencePrice then
        return nil
    end
    local shardPrice = 0
    if hasShard and shardW > 0 then
        shardPrice = ns.LookupMatMinUnit(bracket.shardID, aggregates) or 0
    end
    local expectedGross = dustW * bracket.dustAvg * dustPrice
        + essenceW * bracket.essenceAvg * essencePrice
        + shardW * bracket.shardAvg * shardPrice
    return expectedGross, bracket, dustPrice, essencePrice, shardPrice
end

function ns.EvaluateDisenchantDeal(itemAgg, settings, aggregates)
    settings = settings or (ns.BuildArbitrageSettings and ns.BuildArbitrageSettings()) or {}
    if type(itemAgg) ~= "table" or type(itemAgg.tiers) ~= "table" or not itemAgg.tiers[1] then
        return nil
    end
    -- 浏览盘口未给出真实一口价层，未复核前禁止出 [拆魔]。
    if itemAgg.source == "browse" then
        return nil
    end
    local expectedGross, bracket = ns.ComputeDisenchantExpectedGross(itemAgg, aggregates)
    if not expectedGross or expectedGross <= 0 then
        return nil
    end
    local tier1 = itemAgg.tiers[1]
    local buyPrice = math.floor(Num(tier1.price, 0))
    if buyPrice <= 0 then
        return nil
    end
    local maxBuy = settings.maxSingleBuy or settings.maxSingleCopper or 90000
    if buyPrice > maxBuy then
        return nil
    end
    local cut = Num(settings.ahCutRate, 0.05)
    local expectedNet = math.floor(expectedGross * (1 - cut))
    local netProfit = expectedNet - buyPrice
    local roi = netProfit / buyPrice
    local minProfit = Num(settings.minProfit, Num(settings.minProfitCopper, 5000))
    if netProfit < minProfit or roi < (settings.disenchantMinRoi or DISENCHANT_MIN_ROI) then
        return nil
    end
    local classID = Num(itemAgg.classID, 0)
    local kindLabel = "绿甲"
    if classID == 2 then
        kindLabel = "绿武"
    end
    return {
        kind = "DISENCHANT",
        tag = "[拆魔]",
        itemID = itemAgg.itemID,
        name = (itemAgg.name or itemAgg.itemName) or ("物品" .. tostring(itemAgg.itemID or 0)),
        count = 1,
        buyQty = 1,
        quality = 2,
        buyoutPrice = buyPrice,
        totalCost = buyPrice,
        unitBuyout = buyPrice,
        itemLevel = math.floor(Num(itemAgg.itemLevel, 0)),
        gearLabel = kindLabel,
        expectedGross = expectedGross,
        expectedNet = expectedNet,
        sellPrice = expectedNet,
        refUnit = expectedNet,
        netUnitProfit = netProfit,
        netProfit = netProfit,
        roi = roi,
        roiPct = roi * 100,
        listingCount = itemAgg.listingCount,
        totalQty = itemAgg.totalQty,
        classID = classID,
        maxStack = itemAgg.maxStack or 1,
        ahCutRate = cut,
        dustID = bracket and bracket.dustID,
        essenceID = bracket and bracket.essenceID,
        shardID = bracket and bracket.shardID,
        hasRandomSuffix = itemAgg.hasRandomSuffix and true or false,
    }
end
