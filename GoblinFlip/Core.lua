local addonName, ns = ...

-- GoblinFlip 核心：SavedVariables 默认值、秘密值守卫、货币格式化与斜杠指令。
-- 本插件独立于 RareHunter / HunterCoop，不写入 WowfHunterFrame 四页签顶栏。

local ADDON_VER = "0.5.5"
ns.ADDON_VER = ADDON_VER
ns.VERSION = ADDON_VER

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
    itemMeta = {},
    watchlistExtra = {},
    watchlistHidden = {},
    nonVendorItems = {},
    heatmapSamples = {},
    heatmapAuto = false,
    vendorQueue = {},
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
    if db.minProfit == nil then
        if db.minProfitCopper ~= nil then
            db.minProfit = math.max(0, math.floor(tonumber(db.minProfitCopper) or DEFAULTS.minProfit))
        else
            db.minProfit = DEFAULTS.minProfit
        end
    else
        db.minProfit = math.max(0, math.floor(tonumber(db.minProfit) or DEFAULTS.minProfit))
    end
    db.minProfitCopper = db.minProfit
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
    db.itemMeta = db.itemMeta or {}
    if type(db.itemMeta) ~= "table" then
        db.itemMeta = {}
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
    if type(db.nonVendorItems) ~= "table" then
        db.nonVendorItems = {}
    end
    db.heatmapAuto = db.heatmapAuto == true
    if type(db.heatmapSamples) ~= "table" then
        db.heatmapSamples = {}
    end
    if type(db.vendorQueue) ~= "table" then
        db.vendorQueue = {}
    end
    for _, entry in pairs(db.vendorQueue) do
        if type(entry) == "table" then
            if entry.remainingQty ~= nil then
                entry.remainingQty = math.max(0, math.floor(tonumber(entry.remainingQty) or 0))
            end
            if entry.graceUntil ~= nil then
                local graceUntil = tonumber(entry.graceUntil)
                if graceUntil then
                    entry.graceUntil = math.floor(graceUntil)
                else
                    entry.graceUntil = nil
                end
            end
        end
    end
    if ns.PruneVendorQueue then
        ns.PruneVendorQueue(nil, db)
    end
    if ns.SanitizeHeatmapSamples then
        ns.SanitizeHeatmapSamples(db)
    end
end

function ns.GetMaxSingleCopper(db)
    db = db or ns.db or DEFAULTS
    local capital = tonumber(db.capitalCopper) or DEFAULTS.capitalCopper
    local ratio = tonumber(db.maxSingleRatio) or DEFAULTS.maxSingleRatio
    return math.floor(capital * ratio)
end

function ns.FormatSilverInput(copper)
    copper = math.floor(tonumber(copper) or 0)
    if copper < 0 then
        copper = 0
    end
    local whole = math.floor(copper / 100)
    local frac = copper % 100
    if frac == 0 then
        return tostring(whole)
    end
    if frac < 10 then
        return tostring(whole) .. ".0" .. tostring(frac)
    end
    if frac % 10 == 0 then
        return tostring(whole) .. "." .. tostring(math.floor(frac / 10))
    end
    return tostring(whole) .. "." .. tostring(frac)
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

local function ApplyProfitCopper(field, copper)
    if not ns.db then
        return false
    end
    copper = tonumber(copper)
    if copper == nil or copper < 0 then
        return false
    end
    ns.db[field] = math.max(0, math.floor(copper))
    if field == "minProfit" then
        ns.db.minProfitCopper = ns.db.minProfit
    end
    ns.SanitizeDB(ns.db)
    RefreshDealViews()
    return true
end

function ns.SetMinProfitCopper(copper)
    return ApplyProfitCopper("minProfit", copper)
end

function ns.SetMinUnitProfitCopper(copper)
    return ApplyProfitCopper("minUnitProfit", copper)
end

function ns.NoteUserActivity(now)
    now = tonumber(now) or ((_G.time and time()) or 0)
    ns.lastUserActionAt = now
    return ns.lastUserActionAt
end

function ns.SetHeatmapAuto(enabled)
    if not ns.db then
        return false
    end
    ns.db.heatmapAuto = enabled == true
    ns.SanitizeDB(ns.db)
    if ns.SyncHeatmapTicker then
        ns.SyncHeatmapTicker()
    end
    if ns.RefreshFlipPanel then
        ns:RefreshFlipPanel()
    end
    return true
end

local function CountHeatmapSlots(db)
    local n = 0
    if type(db) ~= "table" or type(db.heatmapSamples) ~= "table" then
        return 0
    end
    for _ in pairs(db.heatmapSamples) do
        n = n + 1
    end
    return n
end

local function HandleHeatmapSlash(rest)
    rest = strtrim(tostring(rest or "")):lower()
    if not ns.db then
        ns:Print("设置尚未就绪，请稍后再试。")
        return
    end
    if rest == "on" then
        ns.SetHeatmapAuto(true)
        ns:Print("15分钟热力采样已开启。拍卖行打开且空闲时，每个整点刻度最多采 1 帧。")
        return
    end
    if rest == "off" then
        ns.SetHeatmapAuto(false)
        ns:Print("15分钟热力采样已关闭。手动全服扫描仍会填空档。")
        return
    end
    if rest == "" or rest == "status" then
        local state = ns.db.heatmapAuto and "开" or "关"
        local slot = ns.HeatmapSlot and ns.HeatmapSlot() or 0
        ns:Print("15分采:" .. state .. "，已存 " .. tostring(CountHeatmapSlots(ns.db)) .. " 帧，当前刻度 " .. tostring(slot))
        return
    end
    ns:Print("用法：|cffffd100/gf heatmap on|off|status|r")
end

local function ParseSilverArg(rest)
    rest = strtrim(tostring(rest or ""))
    if rest == "" then
        return nil, true
    end
    local silver = tonumber(rest)
    if silver == nil or silver < 0 then
        return nil, false
    end
    return silver, true
end

local function SilverArgToCopper(silver)
    return math.max(0, math.floor((tonumber(silver) or 0) * 100 + 0.5))
end

local function EnsureNonVendorTable(db)
    db = db or ns.db
    if type(db) ~= "table" then
        return nil
    end
    if type(db.nonVendorItems) ~= "table" then
        db.nonVendorItems = {}
    end
    return db
end

local function CollectSortedIDs(source)
    local ids = {}
    if type(source) ~= "table" then
        return ids
    end
    for key, enabled in pairs(source) do
        if enabled then
            local itemID = tonumber(key)
            if itemID and itemID > 0 then
                ids[#ids + 1] = math.floor(itemID)
            end
        end
    end
    table.sort(ids)
    return ids
end

local function PrintNoVendorList(db)
    db = EnsureNonVendorTable(db) or {}
    local builtin = CollectSortedIDs(ns.NON_VENDOR_BUILTIN)
    local custom = CollectSortedIDs(db.nonVendorItems)
    ns:Print("不可卖店名单：内置 " .. tostring(#builtin) .. "，自选 " .. tostring(#custom))
    if #builtin > 0 then
        local labels = {}
        for i = 1, #builtin do
            local itemID = builtin[i]
            if itemID == 5530 then
                labels[#labels + 1] = "5530(致盲粉)"
            else
                labels[#labels + 1] = tostring(itemID)
            end
        end
        ns:Print("内置: " .. table.concat(labels, ", "))
    end
    if #custom > 0 then
        local labels = {}
        for i = 1, #custom do
            labels[#labels + 1] = tostring(custom[i])
        end
        ns:Print("自选: " .. table.concat(labels, ", "))
    end
end

local function HandleNoVendorSlash(rest)
    rest = strtrim(tostring(rest or ""))
    if not ns.db then
        ns:Print("设置尚未就绪，请稍后再试。")
        return
    end
    local db = EnsureNonVendorTable(ns.db)
    local sub, subrest = rest:match("^(%S+)%s*(.-)$")
    sub = sub and sub:lower() or ""
    subrest = subrest or ""
    if sub == "" then
        ns:Print("用法：|cffffd100/gf novendor <物品ID>|r  |  |cffffd100/gf novendor del <物品ID>|r  |  |cffffd100/gf novendor list|r")
        return
    end
    if sub == "list" then
        PrintNoVendorList(db)
        return
    end
    if sub == "del" then
        local itemID = ns.ParseItemID and ns.ParseItemID(subrest)
        if not itemID then
            ns:Print("用法：|cffffd100/gf novendor del <物品ID>|r")
            return
        end
        local hadCustom = db.nonVendorItems[itemID] or db.nonVendorItems[tostring(itemID)]
        db.nonVendorItems[itemID] = nil
        db.nonVendorItems[tostring(itemID)] = nil
        if ns.NON_VENDOR_BUILTIN and ns.NON_VENDOR_BUILTIN[itemID] then
            ns:Print(tostring(itemID) .. " 是内置不可卖店物品，仍会排除 [卖店]。")
        elseif hadCustom then
            ns:Print("已从不可卖店名单移除 " .. tostring(itemID))
        else
            ns:Print("不可卖店名单里没有 " .. tostring(itemID))
        end
        RefreshDealViews()
        return
    end
    local itemID = ns.ParseItemID and ns.ParseItemID(rest)
    if not itemID then
        ns:Print("用法：|cffffd100/gf novendor <物品ID>|r")
        return
    end
    db.nonVendorItems[itemID] = true
    db.nonVendorItems[tostring(itemID)] = nil
    ns:Print("已加入不可卖店名单 " .. tostring(itemID))
    RefreshDealViews()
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
            ns:Print("用法：|cffffd100/gf minprofit <银数>|r，0 或正数，可带小数")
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
        ns.SetMinProfitCopper(SilverArgToCopper(silver))
        ns:Print("最低总利润已设为 " .. ns.FormatMoney(ns.db.minProfit))
        return
    end
    if cmd == "minunit" then
        local silver, ok = ParseSilverArg(rest)
        if not ok then
            ns:Print("用法：|cffffd100/gf minunit <银数>|r，0 或正数，可带小数")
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
        ns.SetMinUnitProfitCopper(SilverArgToCopper(silver))
        ns:Print("非堆叠单件利润已设为 " .. ns.FormatMoney(ns.db.minUnitProfit))
        return
    end
    if cmd == "novendor" then
        HandleNoVendorSlash(rest)
        return
    end
    if cmd == "heatmap" then
        HandleHeatmapSlash(rest)
        return
    end
    if cmd == "vqueue" then
        if ns.HandleVendorQueueSlash then
            ns.HandleVendorQueueSlash(rest)
        else
            ns:Print("卖店队列尚未就绪。")
        end
        return
    end
    if cmd == "sell" then
        if ns.HandleVendorSellSlash then
            ns.HandleVendorSellSlash()
        else
            ns:Print("卖店队列尚未就绪。")
        end
        return
    end
    ns:Print("指令：|cffffd100/gf|r 面板 | |cffffd100/gf watch|r 扫硬通货 | |cffffd100/gf scan|r 全服扫描 | |cffffd100/gf add/del/list|r 观察名单 | |cffffd100/gf minprofit/minunit|r 利润门槛")
    ns:Print("|cffffd100/gf novendor <物品ID>|r 加入不可卖店名单；|cffffd100/gf novendor del <物品ID>|r 移除；|cffffd100/gf novendor list|r 查看")
    ns:Print("|cffffd100/gf heatmap on|off|status|r 开关 15 分钟热力采样")
    ns:Print("|cffffd100/gf vqueue|r 查看卖店队列；|cffffd100/gf vqueue clear|r 清空；商人打开时 |cffffd100/gf sell|r 卖出队列货物")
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
        _G.GoblinFlipDB.vendorQueue = _G.GoblinFlipDB.vendorQueue or {}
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
        if ns.InitVendorSeller then
            ns:InitVendorSeller()
        end
        if ns.InitSafeBuy then
            ns:InitSafeBuy()
        end
        ns:Print("已加载 v" .. ADDON_VER .. "。打开拍卖行后点【扫硬通货】或【全服扫描】，或输入 /gf。")
    end
end)
