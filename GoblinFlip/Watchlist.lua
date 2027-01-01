local _, ns = ...

-- ============================================================================
-- GoblinFlip 硬通货观察名单契约
--
-- 内置表只收录已在 ItemSparse.db2（build 1.60.1.71346，locale zhCN/enUS）核对过的
-- 经典高周转商品 itemID。禁止凭记忆改 ID；宁神花=2447、银叶草=765、魔皇草=785。
-- 运行时名单 = 内置表 - GoblinFlipDB.watchlistHidden + GoblinFlipDB.watchlistExtra。
-- /gf add <itemLink|itemID> 加入；/gf del 从当前名单移除；/gf list 打印数量与自定义改动。
-- ============================================================================

-- 55 条：矿锭 / 布皮 / 草药 / 附魔材料 / 常用药水。名称以 1.60.1 zhCN 为准。
ns.WATCHLIST_BUILTIN = {
    { itemID = 2770, name = "铜矿石" },
    { itemID = 2840, name = "铜锭" },
    { itemID = 2771, name = "锡矿石" },
    { itemID = 2841, name = "青铜锭" },
    { itemID = 2772, name = "铁矿石" },
    { itemID = 3575, name = "铁锭" },
    { itemID = 2776, name = "金矿石" },
    { itemID = 3577, name = "金锭" },
    { itemID = 3858, name = "秘银矿石" },
    { itemID = 3860, name = "秘银锭" },
    { itemID = 10620, name = "瑟银矿石" },
    { itemID = 12359, name = "瑟银锭" },
    { itemID = 2589, name = "亚麻布" },
    { itemID = 2592, name = "毛料" },
    { itemID = 4306, name = "丝绸" },
    { itemID = 4338, name = "魔纹布" },
    { itemID = 14047, name = "符文布" },
    { itemID = 2318, name = "轻皮" },
    { itemID = 2319, name = "中皮" },
    { itemID = 4234, name = "重皮" },
    { itemID = 4304, name = "厚皮" },
    { itemID = 8170, name = "硬甲皮" },
    { itemID = 2447, name = "宁神花" },
    { itemID = 765, name = "银叶草" },
    { itemID = 785, name = "魔皇草" },
    { itemID = 2450, name = "石南草" },
    { itemID = 2453, name = "跌打草" },
    { itemID = 3356, name = "皇血草" },
    { itemID = 3357, name = "活根草" },
    { itemID = 3818, name = "枯叶草" },
    { itemID = 8839, name = "盲目草" },
    { itemID = 13463, name = "梦叶草" },
    { itemID = 13465, name = "山鼠草" },
    { itemID = 13466, name = "瘟疫花" },
    { itemID = 13467, name = "冰盖草" },
    { itemID = 13468, name = "黑莲花" },
    { itemID = 10940, name = "奇异之尘" },
    { itemID = 11083, name = "灵魂之尘" },
    { itemID = 11137, name = "幻象之尘" },
    { itemID = 11176, name = "梦境之尘" },
    { itemID = 16204, name = "幻影之尘" },
    { itemID = 10938, name = "次级魔法精华" },
    { itemID = 10939, name = "强效魔法精华" },
    { itemID = 11082, name = "强效星界精华" },
    { itemID = 11135, name = "强效秘法精华" },
    { itemID = 11175, name = "强效虚空精华" },
    { itemID = 16203, name = "强效不灭精华" },
    { itemID = 1710, name = "强效治疗药水" },
    { itemID = 3928, name = "超强治疗药水" },
    { itemID = 13446, name = "特效治疗药水" },
    { itemID = 6149, name = "强效法力药水" },
    { itemID = 13444, name = "特效法力药水" },
    { itemID = 13452, name = "猫鼬药剂" },
    { itemID = 5634, name = "自由行动药剂" },
    { itemID = 2459, name = "迅捷药水" },
}

local builtinIndex = {}
for i = 1, #ns.WATCHLIST_BUILTIN do
    builtinIndex[ns.WATCHLIST_BUILTIN[i].itemID] = ns.WATCHLIST_BUILTIN[i]
end
ns.WATCHLIST_BUILTIN_INDEX = builtinIndex

local function EnsureWatchTables(db)
    db = db or ns.db
    if type(db) ~= "table" then
        return nil
    end
    if type(db.watchlistExtra) ~= "table" then
        db.watchlistExtra = {}
    end
    if type(db.watchlistHidden) ~= "table" then
        db.watchlistHidden = {}
    end
    return db
end

function ns.ParseItemID(input)
    if input == nil or ns.IsSecret(input) then
        return nil
    end
    local text = tostring(input)
    if _G.strtrim then
        text = strtrim(text)
    else
        text = text:match("^%s*(.-)%s*$") or text
    end
    if text == "" then
        return nil
    end
    local numeric = tonumber(text)
    if numeric and numeric > 0 and tostring(math.floor(numeric)) == text then
        return math.floor(numeric)
    end
    local fromLink = text:match("item:(%d+)")
    if fromLink then
        local itemID = tonumber(fromLink)
        if itemID and itemID > 0 then
            return math.floor(itemID)
        end
    end
    return nil
end

function ns.GetWatchlist(db)
    db = EnsureWatchTables(db)
    local hidden = (db and db.watchlistHidden) or {}
    local extra = (db and db.watchlistExtra) or {}
    local seen = {}
    local out = {}
    for i = 1, #ns.WATCHLIST_BUILTIN do
        local row = ns.WATCHLIST_BUILTIN[i]
        local itemID = row.itemID
        if not hidden[itemID] and not hidden[tostring(itemID)] then
            seen[itemID] = true
            out[#out + 1] = itemID
        end
    end
    for key, enabled in pairs(extra) do
        local itemID = tonumber(key)
        if enabled and itemID and itemID > 0 and not seen[itemID] then
            if not hidden[itemID] and not hidden[tostring(itemID)] then
                seen[itemID] = true
                out[#out + 1] = itemID
            end
        end
    end
    table.sort(out)
    return out
end

function ns.GetWatchlistCount(db)
    return #ns.GetWatchlist(db)
end

function ns.IsWatchlistItem(itemID, db)
    itemID = tonumber(itemID)
    if not itemID then
        return false
    end
    local list = ns.GetWatchlist(db)
    for i = 1, #list do
        if list[i] == itemID then
            return true
        end
    end
    return false
end

function ns.AddWatchlistItem(itemID, db)
    itemID = tonumber(itemID)
    db = EnsureWatchTables(db)
    if not db or not itemID or itemID <= 0 then
        return false, "无效物品编号"
    end
    itemID = math.floor(itemID)
    db.watchlistHidden[itemID] = nil
    db.watchlistHidden[tostring(itemID)] = nil
    if builtinIndex[itemID] then
        return true, "已恢复内置硬通货 " .. tostring(itemID)
    end
    db.watchlistExtra[itemID] = true
    return true, "已加入观察名单 " .. tostring(itemID)
end

function ns.RemoveWatchlistItem(itemID, db)
    itemID = tonumber(itemID)
    db = EnsureWatchTables(db)
    if not db or not itemID or itemID <= 0 then
        return false, "无效物品编号"
    end
    itemID = math.floor(itemID)
    local extra = db.watchlistExtra[itemID] or db.watchlistExtra[tostring(itemID)]
    db.watchlistExtra[itemID] = nil
    db.watchlistExtra[tostring(itemID)] = nil
    if builtinIndex[itemID] then
        db.watchlistHidden[itemID] = true
        return true, "已从观察名单移除 " .. tostring(itemID)
    end
    if extra then
        return true, "已从观察名单移除 " .. tostring(itemID)
    end
    return false, "观察名单里没有 " .. tostring(itemID)
end

function ns.PrintWatchlist(db)
    db = EnsureWatchTables(db) or {}
    local list = ns.GetWatchlist(db)
    local extraCount, hiddenCount = 0, 0
    for _, enabled in pairs(db.watchlistExtra or {}) do
        if enabled then
            extraCount = extraCount + 1
        end
    end
    for _, hidden in pairs(db.watchlistHidden or {}) do
        if hidden then
            hiddenCount = hiddenCount + 1
        end
    end
    ns:Print("硬通货观察名单 " .. tostring(#list) .. " 条（内置 " .. tostring(#ns.WATCHLIST_BUILTIN) .. "，自选 +" .. tostring(extraCount) .. "，隐藏 " .. tostring(hiddenCount) .. "）")
    if extraCount > 0 then
        local extras = {}
        for key, enabled in pairs(db.watchlistExtra) do
            if enabled then
                extras[#extras + 1] = tostring(tonumber(key) or key)
            end
        end
        table.sort(extras)
        ns:Print("自选加入: " .. table.concat(extras, ", "))
    end
    if hiddenCount > 0 then
        local hidden = {}
        for key, flag in pairs(db.watchlistHidden) do
            if flag then
                hidden[#hidden + 1] = tostring(tonumber(key) or key)
            end
        end
        table.sort(hidden)
        ns:Print("已隐藏: " .. table.concat(hidden, ", "))
    end
end
