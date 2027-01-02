local _, ns = ...

-- ============================================================================
-- GoblinFlip 硬通货观察名单契约
--
-- 内置表只收录已在 ItemSparse.db2（build 1.60.1.71346，locale zhCN）核对过的
-- 高周转硬通货 itemID。禁止凭记忆改 ID；天蓝染料=249409、奥术水晶=12363、幻影之尘=16204。
-- 名单面向 30 金本金、单笔不超过 9 金、总利润至少 50 银；铜矿石/亚麻布/宁神花等
-- 不足 1 银的新手原料很难干净越过利润门槛，故不进内置表，需要时用 /gf add 自选。
-- 运行时名单 = 内置表 - GoblinFlipDB.watchlistHidden + GoblinFlipDB.watchlistExtra。
-- /gf add <itemLink|itemID> 加入；/gf del 从当前名单移除；/gf list 打印数量与自定义改动。
-- ============================================================================

-- 59 条：无限新货 / 声望团本元素 / 附魔 / 中高阶矿锭布皮药草 / 常用消耗品。名称以 1.60.1 zhCN 为准。
ns.WATCHLIST_BUILTIN = {
    { itemID = 249409, name = "天蓝染料" },
    { itemID = 249429, name = "无瑕鳞片" },
    { itemID = 273125, name = "巫妖的食指" },
    { itemID = 273128, name = "造物者火花" },
    { itemID = 249424, name = "玫瑰盖菇" },
    { itemID = 250072, name = "迅击肉排" },
    { itemID = 12363, name = "奥术水晶" },
    { itemID = 12809, name = "守护之石" },
    { itemID = 12431, name = "寒水魂精" },
    { itemID = 20404, name = "暮光密文信" },
    { itemID = 7077, name = "火焰之心" },
    { itemID = 7069, name = "元素空气" },
    { itemID = 14227, name = "铁网蛛丝" },
    { itemID = 11040, name = "晨光麦" },
    { itemID = 7969, name = "秘银马刺" },
    { itemID = 13467, name = "冰盖草" },
    { itemID = 16204, name = "幻影之尘" },
    { itemID = 16202, name = "次级不灭精华" },
    { itemID = 16203, name = "强效不灭精华" },
    { itemID = 11176, name = "梦境之尘" },
    { itemID = 11174, name = "次级虚空精华" },
    { itemID = 11175, name = "强效虚空精华" },
    { itemID = 11178, name = "大块强光碎片" },
    { itemID = 14343, name = "小块魔光碎片" },
    { itemID = 14344, name = "大块魔光碎片" },
    { itemID = 11137, name = "幻象之尘" },
    { itemID = 11135, name = "强效秘法精华" },
    { itemID = 11082, name = "强效星界精华" },
    { itemID = 10939, name = "强效魔法精华" },
    { itemID = 2841, name = "青铜锭" },
    { itemID = 3575, name = "铁锭" },
    { itemID = 3859, name = "钢锭" },
    { itemID = 2776, name = "金矿石" },
    { itemID = 3577, name = "金锭" },
    { itemID = 3858, name = "秘银矿石" },
    { itemID = 3860, name = "秘银锭" },
    { itemID = 7911, name = "真银矿石" },
    { itemID = 6037, name = "真银锭" },
    { itemID = 10620, name = "瑟银矿石" },
    { itemID = 12359, name = "瑟银锭" },
    { itemID = 4306, name = "丝绸" },
    { itemID = 4305, name = "丝绸卷" },
    { itemID = 4338, name = "魔纹布" },
    { itemID = 14047, name = "符文布" },
    { itemID = 14048, name = "符文布卷" },
    { itemID = 4234, name = "重皮" },
    { itemID = 4304, name = "厚皮" },
    { itemID = 8170, name = "硬甲皮" },
    { itemID = 8846, name = "格罗姆之血" },
    { itemID = 13463, name = "梦叶草" },
    { itemID = 13465, name = "山鼠草" },
    { itemID = 13466, name = "瘟疫花" },
    { itemID = 13468, name = "黑莲花" },
    { itemID = 13446, name = "特效治疗药水" },
    { itemID = 6149, name = "强效法力药水" },
    { itemID = 13444, name = "特效法力药水" },
    { itemID = 13452, name = "猫鼬药剂" },
    { itemID = 21546, name = "神圣能量药剂" },
    { itemID = 10562, name = "高爆炸弹" },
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

ns.GetWatchlistIDs = ns.GetWatchlist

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
