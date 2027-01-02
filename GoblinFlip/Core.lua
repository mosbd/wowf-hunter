local addonName, ns = ...

-- GoblinFlip 核心：SavedVariables 默认值、秘密值守卫、货币格式化与斜杠指令。
-- 本插件独立于 RareHunter / HunterCoop，不写入 WowfHunterFrame 四页签顶栏。

local ADDON_VER = "0.4.2"
ns.ADDON_VER = ADDON_VER

local issecretvalue = _G.issecretvalue

function ns.IsSecret(val)
    if issecretvalue == nil then
        return false
    end
    local ok, res = pcall(issecretvalue, val)
    if not ok then
        return true
    end
    return res == true
end

local DEFAULTS = {
    capitalCopper = 300000,
    maxSingleRatio = 0.30,
    minProfitCopper = 1000,
    minProfit = 5000,
    minUnitProfit = 2000,
    minRoiPct = 20,
    minListings = 3,
    ahCutRate = 0.05,
    lastScanAt = 0,
    priceHistory = {},
    history = {},
    lastSnapshot = {},
    watchlistExtra = {},
    watchlistHidden = {},
    point = "TOPLEFT",
    relPoint = "TOPRIGHT",
    x = 8,
    y = 0,
    userMoved = false,
}

ns.DEFAULTS = DEFAULTS

local function CopyValue(value)
    if type(value) ~= "table" then
        return value
    end
    local out = {}
    for k, v in pairs(value) do
        out[k] = CopyValue(v)
    end
    return out
end

local function ApplyDefaults(db, defaults)
    for k, v in pairs(defaults) do
        if db[k] == nil then
            db[k] = CopyValue(v)
        elseif type(v) == "table" and type(db[k]) == "table" then
            ApplyDefaults(db[k], v)
        end
    end
end

function ns.SanitizeDB(db)
    db = db or ns.db
    if type(db) ~= "table" then
        return
    end
    db.capitalCopper = math.max(10000, math.floor(tonumber(db.capitalCopper) or DEFAULTS.capitalCopper))
    db.maxSingleRatio = tonumber(db.maxSingleRatio) or DEFAULTS.maxSingleRatio
    if db.maxSingleRatio < 0.05 then
        db.maxSingleRatio = 0.05
    elseif db.maxSingleRatio > 1 then
        db.maxSingleRatio = 1
    end
    db.minProfitCopper = math.max(1, math.floor(tonumber(db.minProfitCopper) or DEFAULTS.minProfitCopper))
    if db.minProfit == nil then
        db.minProfit = DEFAULTS.minProfit
    else
        db.minProfit = math.max(0, math.floor(tonumber(db.minProfit) or DEFAULTS.minProfit))
    end
    if db.minUnitProfit == nil then
        db.minUnitProfit = DEFAULTS.minUnitProfit
    else
        db.minUnitProfit = math.max(0, math.floor(tonumber(db.minUnitProfit) or DEFAULTS.minUnitProfit))
    end
    db.minRoiPct = math.max(0, tonumber(db.minRoiPct) or DEFAULTS.minRoiPct)
    db.minListings = math.max(1, math.floor(tonumber(db.minListings) or DEFAULTS.minListings))
    db.ahCutRate = tonumber(db.ahCutRate) or DEFAULTS.ahCutRate
    if db.ahCutRate < 0 then
        db.ahCutRate = 0
    elseif db.ahCutRate > 0.5 then
        db.ahCutRate = 0.5
    end
    db.lastScanAt = math.max(0, math.floor(tonumber(db.lastScanAt) or 0))
    if type(db.priceHistory) ~= "table" then
        db.priceHistory = {}
    end
    if type(db.history) ~= "table" then
        db.history = {}
    end
    if type(db.lastSnapshot) ~= "table" then
        db.lastSnapshot = {}
    end
    local maxSavedTiers = math.max(1, math.floor(tonumber(ns.MAX_SAVED_TIERS) or 5))
    for _, snap in pairs(db.lastSnapshot) do
        if type(snap) == "table" and type(snap.tiers) == "table" then
            while #snap.tiers > maxSavedTiers do
                table.remove(snap.tiers)
            end
        end
    end
    for _, hist in pairs(db.history) do
        if type(hist) == "table" then
            hist.tiers = nil
        end
    end
    if type(db.watchlistExtra) ~= "table" then
        db.watchlistExtra = {}
    end
    if type(db.watchlistHidden) ~= "table" then
        db.watchlistHidden = {}
    end
end

function ns.GetMaxSingleCopper(db)
    db = db or ns.db or DEFAULTS
    local capital = tonumber(db.capitalCopper) or DEFAULTS.capitalCopper
    local ratio = tonumber(db.maxSingleRatio) or DEFAULTS.maxSingleRatio
    return math.floor(capital * ratio)
end

function ns.FormatMoney(copper)
    copper = math.floor(tonumber(copper) or 0)
    local sign = ""
    if copper < 0 then
        sign = "-"
        copper = -copper
    end
    local gold = math.floor(copper / 10000)
    local silver = math.floor((copper % 10000) / 100)
    local remain = copper % 100
    if gold > 0 and silver == 0 and remain == 0 then
        return sign .. gold .. "金"
    end
    if gold > 0 then
        if remain == 0 then
            return sign .. gold .. "金" .. silver .. "银"
        end
        return sign .. gold .. "金" .. silver .. "银" .. remain .. "铜"
    end
    if silver > 0 and remain == 0 then
        return sign .. silver .. "银"
    end
    if silver > 0 then
        return sign .. silver .. "银" .. remain .. "铜"
    end
    return sign .. remain .. "铜"
end

function ns:Print(msg)
    local frame = _G.DEFAULT_CHAT_FRAME
    if frame and frame.AddMessage then
        frame:AddMessage("|cffffd100[GoblinFlip]|r " .. tostring(msg))
    end
end

function ns.SetCapitalCopper(copper)
    if not ns.db then
        return
    end
    ns.db.capitalCopper = math.max(10000, math.floor(tonumber(copper) or DEFAULTS.capitalCopper))
    ns.SanitizeDB(ns.db)
    if ns.RecomputeDeals then
        ns.RecomputeDeals()
    end
    if ns.RefreshFlipPanel then
        ns:RefreshFlipPanel()
    end
end

local function RefreshDealViews()
    if ns.RecomputeDeals then
        ns.RecomputeDeals()
    end
    if ns.RefreshFlipPanel then
        ns:RefreshFlipPanel()
    end
end

local function ParseSilverArg(rest)
    rest = strtrim(tostring(rest or ""))
    if rest == "" then
        return nil, true
    end
    local silver = tonumber(rest)
    if silver == nil or silver < 0 or silver ~= math.floor(silver) then
        return nil, false
    end
    return silver, true
end

local function HandleSlash(msg)
    local raw = strtrim(tostring(msg or ""))
    local cmd, rest = raw:match("^(%S+)%s*(.-)$")
    cmd = cmd and cmd:lower() or ""
    rest = rest or ""
    if cmd == "" or cmd == "toggle" then
        if ns.ToggleFlipPanel then
            ns:ToggleFlipPanel()
        else
            ns:Print("面板尚未就绪，请打开拍卖行后再试。")
        end
        return
    end
    if cmd == "scan" then
        if ns.StartFullScan then
            ns.StartFullScan()
        end
        return
    end
    if cmd == "watch" or cmd == "hard" then
        if ns.StartWatchlistScan then
            ns.StartWatchlistScan()
        end
        return
    end
    if cmd == "add" or cmd == "del" then
        local itemID = ns.ParseItemID and ns.ParseItemID(rest)
        if not itemID then
            ns:Print("用法：|cffffd100/gf " .. cmd .. " <物品链接或物品ID>|r")
            return
        end
        local ok, info
        if cmd == "add" then
            ok, info = ns.AddWatchlistItem(itemID, ns.db)
        else
            ok, info = ns.RemoveWatchlistItem(itemID, ns.db)
        end
        ns:Print(info or (ok and "已更新观察名单" or "观察名单未改动"))
        return
    end
    if cmd == "list" then
        if ns.PrintWatchlist then
            ns.PrintWatchlist(ns.db)
        end
        return
    end
    if cmd == "minprofit" then
        local silver, ok = ParseSilverArg(rest)
        if not ok then
            ns:Print("用法：|cffffd100/gf minprofit <银数>|r，0 或正整数")
            return
        end
        if not ns.db then
            ns:Print("设置尚未就绪，请稍后再试。")
            return
        end
        if silver == nil then
            ns:Print("当前最低总利润 " .. ns.FormatMoney(ns.db.minProfit or DEFAULTS.minProfit) .. "。用法 /gf minprofit <银数>")
            return
        end
        ns.db.minProfit = silver * 100
        ns.SanitizeDB(ns.db)
        RefreshDealViews()
        ns:Print("最低总利润已设为 " .. ns.FormatMoney(ns.db.minProfit))
        return
    end
    if cmd == "minunit" then
        local silver, ok = ParseSilverArg(rest)
        if not ok then
            ns:Print("用法：|cffffd100/gf minunit <银数>|r，0 或正整数")
            return
        end
        if not ns.db then
            ns:Print("设置尚未就绪，请稍后再试。")
            return
        end
        if silver == nil then
            ns:Print("当前非堆叠单件利润 " .. ns.FormatMoney(ns.db.minUnitProfit or DEFAULTS.minUnitProfit) .. "。用法 /gf minunit <银数>")
            return
        end
        ns.db.minUnitProfit = silver * 100
        ns.SanitizeDB(ns.db)
        RefreshDealViews()
        ns:Print("非堆叠单件利润已设为 " .. ns.FormatMoney(ns.db.minUnitProfit))
        return
    end
    ns:Print("指令：|cffffd100/gf|r 面板 | |cffffd100/gf watch|r 扫硬通货 | |cffffd100/gf scan|r 全服扫描 | |cffffd100/gf add/del/list|r 观察名单 | |cffffd100/gf minprofit/minunit|r 利润门槛")
end

_G.SLASH_GOBLINFLIP1 = "/gf"
_G.SLASH_GOBLINFLIP2 = "/goblinflip"
_G.SlashCmdList = _G.SlashCmdList or {}
_G.SlashCmdList["GOBLINFLIP"] = HandleSlash

local coreFrame = CreateFrame("Frame")
coreFrame:RegisterEvent("ADDON_LOADED")
coreFrame:RegisterEvent("PLAYER_LOGIN")
coreFrame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and arg1 == addonName then
        _G.GoblinFlipDB = _G.GoblinFlipDB or {}
        ApplyDefaults(_G.GoblinFlipDB, DEFAULTS)
        ns.SanitizeDB(_G.GoblinFlipDB)
        ns.db = _G.GoblinFlipDB
    elseif event == "PLAYER_LOGIN" then
        if ns.InitFlipPanel then
            ns:InitFlipPanel()
        end
        if ns.InitScanner then
            ns:InitScanner()
        end
        if ns.InitWatchlistScanner then
            ns:InitWatchlistScanner()
        end
        ns:Print("已加载 v" .. ADDON_VER .. "。打开拍卖行后点【扫硬通货】或【全服扫描】，或输入 /gf。")
    end
end)
