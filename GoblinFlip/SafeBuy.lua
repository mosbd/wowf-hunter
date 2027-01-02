local _, ns = ...

-- ============================================================================
-- GoblinFlip 安全买 1 件契约
--
-- 仅针对当前拍卖行 ItemSearchResults 中的不可堆叠物品。
-- 1 次硬件点击最多调用 1 次 C_AuctionHouse.PlaceBid(auctionID, buyoutAmount)。
-- 禁止自动连买、禁止一次点击买多件、禁止绑定滚轮。
-- PlaceBid 带 HasRestrictions，必须从按钮 OnClick 硬件事件里同步调用，
--   禁止在 C_Timer / 事件回调里补买。
-- 实时盘口读 GetNumItemSearchResults / GetItemSearchResultInfo；
--   返回值先 pcall 再 ns.IsSecret。1.60.1 分组非商品 buyoutAmount 已是单件一口价。
-- 合格挂单必须同时满足：
--   auctionID 有效且不在途/刚买过；buyoutAmount > 0（丢弃纯竞标）；
--   containsOwnerItem ~= true；可卖店（not ns.IsNonVendorItem 且 vendorSellPrice > 0）；
--   buyoutAmount < vendorSellPrice；
--   (vendorSellPrice - buyoutAmount) >= effectiveMinUnitProfit
--     （minUnitProfit > 0 时用该值，否则至少 1 铜）；
--   GetMoney 可用且非秘密时 buyoutAmount <= GetMoney()；
--   不超过 maxSingleBuy。
-- 买按钮在下列情况禁用：拍卖行关闭、当前不是不可堆叠 ItemSearchResults、
--   0 条合格挂单、出价在途。在途锁在 ITEM_SEARCH_RESULTS_UPDATED /
--   AUCTION_HOUSE_THROTTLED_SYSTEM_READY 或 BUY_INFLIGHT_TIMEOUT_SEC 后释放，
--   避免永久卡住。
-- 低于卖店价的 PlaceBid 成功发出后，立刻 ns.EnqueueVendorItem 写入 vendorQueue，
--   并 ns.NoteVendorQueueBought 把 remainingQty +1，供分批取信卖店时保留队列。
-- 「下一件」只跳到 lastDeals 里下一条 [卖店]，不触发购买。
-- 浮窗挂 UIParent，锚到 FlipPanel 下方或 AuctionHouseFrame 外侧，
--   禁止 Parent / SetScript / 写字段到 AuctionHouseFrame。
-- ============================================================================

local BAR_W = 332
local BAR_H = 58
local BUY_INFLIGHT_TIMEOUT_SEC = 2.5
local BUY_BTN_W = 220
local NEXT_BTN_W = 96

ns.SAFE_BUY_INFLIGHT_TIMEOUT_SEC = BUY_INFLIGHT_TIMEOUT_SEC

local bar
local eventFrame
local ahOpen = false
local activeItemKey = nil
local activeItemID = nil
local inFlight = false
local inFlightAuctionID = nil
local inFlightToken = 0
local purchasedIDs = {}
local lastVendorDealIndex = 0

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

local function SafeBool(value)
    if ns.IsSecret(value) then
        return nil
    end
    return value == true
end

local function Now()
    if _G.GetTime then
        local t = GetTime()
        if not ns.IsSecret(t) then
            return tonumber(t) or 0
        end
    end
    if _G.time then
        return tonumber(time()) or 0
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

local function AuctionHouseIsOpen()
    if ns.IsAuctionHouseShown then
        return ns.IsAuctionHouseShown() == true
    end
    local ah = _G.AuctionHouseFrame
    if not ah or not ah.IsShown then
        return ahOpen == true
    end
    local ok, shown = pcall(ah.IsShown, ah)
    if not ok or ns.IsSecret(shown) then
        return ahOpen == true
    end
    return shown == true
end

local function CopyItemKey(itemKey)
    if itemKey == nil or ns.IsSecret(itemKey) or type(itemKey) ~= "table" then
        return nil
    end
    local itemID = SafeNumber(itemKey.itemID)
    if not itemID or itemID <= 0 then
        return nil
    end
    return {
        itemID = math.floor(itemID),
        itemLevel = math.floor(SafeNumber(itemKey.itemLevel) or 0),
        itemSuffix = math.floor(SafeNumber(itemKey.itemSuffix) or 0),
        battlePetSpeciesID = math.floor(SafeNumber(itemKey.battlePetSpeciesID) or 0),
    }
end

local function MakeKeyForItem(itemID)
    itemID = SafeNumber(itemID)
    if not itemID or itemID <= 0 then
        return nil
    end
    local api = _G.C_AuctionHouse
    if api and api.MakeItemKey then
        local ok, key = pcall(api.MakeItemKey, math.floor(itemID))
        if ok then
            local copied = CopyItemKey(key)
            if copied then
                return copied
            end
        end
    end
    return {
        itemID = math.floor(itemID),
        itemLevel = 0,
        itemSuffix = 0,
        battlePetSpeciesID = 0,
    }
end

local function CurrentMinUnitProfit()
    local db = ns.db or ns.DEFAULTS or {}
    return math.max(0, math.floor(tonumber(db.minUnitProfit) or 0))
end

local function EffectiveMinUnitProfit()
    local minUnit = CurrentMinUnitProfit()
    if minUnit > 0 then
        return minUnit
    end
    return 1
end

local function CurrentMaxSingleBuy()
    if ns.GetArbitrageSettings then
        local settings = ns.GetArbitrageSettings()
        if type(settings) == "table" then
            local cap = SafeNumber(settings.maxSingleBuy or settings.maxSingleCopper)
            if cap and cap > 0 then
                return math.floor(cap)
            end
        end
    end
    if ns.GetMaxSingleCopper then
        return ns.GetMaxSingleCopper(ns.db)
    end
    return 90000
end

local function PlayerMoney()
    if not _G.GetMoney then
        return nil
    end
    local ok, money = pcall(_G.GetMoney)
    if not ok then
        return nil
    end
    return SafeNumber(money)
end

local function ResolveItemMeta(itemID)
    if ns.LookupItemMeta then
        local meta = ns.LookupItemMeta(itemID)
        if type(meta) == "table" then
            return meta
        end
    end
    return nil
end

local function ItemIsNonStackable(itemID, meta)
    local record = {
        maxStack = meta and meta.maxStack,
        classID = meta and meta.classID,
    }
    if ns.IsNonStackable then
        return ns.IsNonStackable(record) == true
    end
    local maxStack = SafeNumber(record.maxStack)
    if maxStack and maxStack > 1 then
        return false
    end
    return maxStack == 1
end

local function ReadLiveItemResults(itemKey)
    local api = _G.C_AuctionHouse
    if not api or not api.GetNumItemSearchResults or not api.GetItemSearchResultInfo then
        return {}
    end
    if itemKey == nil or ns.IsSecret(itemKey) then
        return {}
    end
    local ok, total = pcall(api.GetNumItemSearchResults, itemKey)
    total = ok and SafeNumber(total) or 0
    if not total or total <= 0 then
        return {}
    end
    local rows = {}
    for i = 1, math.floor(total) do
        local rok, result = pcall(api.GetItemSearchResultInfo, itemKey, i)
        if rok and type(result) == "table" and not ns.IsSecret(result) then
            rows[#rows + 1] = result
        end
    end
    return rows
end

local function ListingIsEligible(result, itemID, vendorSellPrice, bindType, money, maxBuy, minProfit)
    if type(result) ~= "table" or ns.IsSecret(result) then
        return false, nil
    end
    local auctionID = SafeNumber(result.auctionID)
    if not auctionID or auctionID <= 0 then
        return false, nil
    end
    auctionID = math.floor(auctionID)
    if inFlight and inFlightAuctionID == auctionID then
        return false, nil
    end
    if purchasedIDs[auctionID] then
        return false, nil
    end
    local buyoutAmount = SafeNumber(result.buyoutAmount)
    if not buyoutAmount or buyoutAmount <= 0 then
        return false, nil
    end
    buyoutAmount = math.floor(buyoutAmount)
    local owner = SafeBool(result.containsOwnerItem)
    if owner == nil or owner == true then
        return false, nil
    end
    if ns.IsNonVendorItem and ns.IsNonVendorItem(itemID, ns.db, { bindType = bindType }) then
        return false, nil
    end
    if not vendorSellPrice or vendorSellPrice <= 0 then
        return false, nil
    end
    if buyoutAmount >= vendorSellPrice then
        return false, nil
    end
    local unitProfit = vendorSellPrice - buyoutAmount
    if unitProfit < minProfit then
        return false, nil
    end
    if money ~= nil and buyoutAmount > money then
        return false, nil
    end
    if maxBuy and maxBuy > 0 and buyoutAmount > maxBuy then
        return false, nil
    end
    return true, {
        auctionID = auctionID,
        buyoutAmount = buyoutAmount,
        unitProfit = unitProfit,
        quantity = math.max(1, math.floor(SafeNumber(result.quantity) or 1)),
    }
end

function ns.CollectSafeBuyListings(itemKey)
    itemKey = CopyItemKey(itemKey) or CopyItemKey(activeItemKey)
    if not itemKey then
        return {}, nil
    end
    local itemID = itemKey.itemID
    local meta = ResolveItemMeta(itemID)
    local vendorSellPrice = math.floor(SafeNumber(meta and meta.vendorSellPrice) or 0)
    local bindType = SafeNumber(meta and meta.bindType)
    local money = PlayerMoney()
    local maxBuy = CurrentMaxSingleBuy()
    local minProfit = EffectiveMinUnitProfit()
    local eligible = {}
    local rows = ReadLiveItemResults(itemKey)
    for i = 1, #rows do
        local ok, listing = ListingIsEligible(rows[i], itemID, vendorSellPrice, bindType, money, maxBuy, minProfit)
        if ok and listing then
            eligible[#eligible + 1] = listing
        end
    end
    table.sort(eligible, function(a, b)
        if a.buyoutAmount ~= b.buyoutAmount then
            return a.buyoutAmount < b.buyoutAmount
        end
        return a.auctionID < b.auctionID
    end)
    return eligible, {
        itemID = itemID,
        itemKey = itemKey,
        meta = meta,
        vendorSellPrice = vendorSellPrice,
        bindType = bindType,
        money = money,
        maxBuy = maxBuy,
        minProfit = minProfit,
        nonStackable = ItemIsNonStackable(itemID, meta),
        itemName = (meta and meta.itemName) or ("物品" .. tostring(itemID)),
    }
end

function ns.FindCheapestSafeBuyListing(itemKey)
    local eligible, info = ns.CollectSafeBuyListings(itemKey)
    return eligible[1], eligible, info
end

local function RemainingProfit(eligible)
    local total = 0
    for i = 1, #eligible do
        total = total + (eligible[i].unitProfit or 0)
    end
    return total
end

function ns.GetSafeBuyState()
    local open = AuctionHouseIsOpen()
    local cheapest, eligible, info = nil, {}, nil
    if open and activeItemKey then
        cheapest, eligible, info = ns.FindCheapestSafeBuyListing(activeItemKey)
    end
    local canBuy = false
    local reason = "closed"
    if not open then
        reason = "closed"
    elseif inFlight then
        reason = "inflight"
    elseif not activeItemKey or not info then
        reason = "noitem"
    elseif not info.nonStackable then
        reason = "stackable"
    elseif not cheapest then
        reason = "none"
    else
        canBuy = true
        reason = "ready"
    end
    return {
        ahOpen = open,
        itemID = activeItemID,
        itemKey = activeItemKey,
        itemName = info and info.itemName or nil,
        vendorSellPrice = info and info.vendorSellPrice or 0,
        cheapest = cheapest,
        eligible = eligible,
        eligibleCount = #eligible,
        remainingProfit = RemainingProfit(eligible),
        inFlight = inFlight == true,
        canBuy = canBuy,
        reason = reason,
        nonStackable = info and info.nonStackable or false,
    }
end

local function ListingStillLive(itemKey, auctionID)
    if not auctionID then
        return false
    end
    local rows = ReadLiveItemResults(itemKey)
    for i = 1, #rows do
        local liveID = SafeNumber(rows[i] and rows[i].auctionID)
        if liveID and math.floor(liveID) == auctionID then
            return true
        end
    end
    return false
end

local function ReleaseInFlight(allowRetry)
    local auctionID = inFlightAuctionID
    inFlight = false
    inFlightAuctionID = nil
    if allowRetry and auctionID and ListingStillLive(activeItemKey, auctionID) then
        purchasedIDs[auctionID] = nil
    end
end

local function ArmInFlight(auctionID)
    inFlight = true
    inFlightAuctionID = auctionID
    inFlightToken = inFlightToken + 1
    local token = inFlightToken
    After(BUY_INFLIGHT_TIMEOUT_SEC, function()
        if token == inFlightToken and inFlight then
            ReleaseInFlight(true)
            if ns.RefreshSafeBuyBar then
                ns.RefreshSafeBuyBar()
            end
        end
    end)
end

function ns.ReleaseSafeBuyInFlight()
    if not inFlight then
        return false
    end
    ReleaseInFlight(true)
    if ns.RefreshSafeBuyBar then
        ns.RefreshSafeBuyBar()
    end
    return true
end

function ns.SetSafeBuyItemKey(itemKey)
    local copied = CopyItemKey(itemKey)
    if not copied then
        return false
    end
    activeItemKey = copied
    activeItemID = copied.itemID
    if ns.RefreshSafeBuyBar then
        ns.RefreshSafeBuyBar()
    end
    return true
end

function ns.SetSafeBuyItemID(itemID, itemName)
    local key = MakeKeyForItem(itemID)
    if not key then
        return false
    end
    activeItemKey = key
    activeItemID = key.itemID
    if itemName and not ns.IsSecret(itemName) then
        ns.safeBuyHintName = tostring(itemName)
    end
    if ns.RefreshSafeBuyBar then
        ns.RefreshSafeBuyBar()
    end
    return true
end

function ns.ClearSafeBuyTarget()
    activeItemKey = nil
    activeItemID = nil
    ns.safeBuyHintName = nil
    if ns.RefreshSafeBuyBar then
        ns.RefreshSafeBuyBar()
    end
end

local function PrunePurchasedIDs(itemKey)
    local live = {}
    local rows = ReadLiveItemResults(itemKey)
    for i = 1, #rows do
        local auctionID = SafeNumber(rows[i] and rows[i].auctionID)
        if auctionID and auctionID > 0 then
            live[math.floor(auctionID)] = true
        end
    end
    for auctionID in pairs(purchasedIDs) do
        if not live[auctionID] then
            purchasedIDs[auctionID] = nil
        end
    end
end

function ns.OnSafeBuySearchResults(itemKey)
    local copied = CopyItemKey(itemKey)
    if not copied then
        return false
    end
    local scanning = ns.IsWatchlistScanRunning and ns.IsWatchlistScanRunning()
    if scanning and activeItemID and copied.itemID ~= activeItemID then
        return false
    end
    if not scanning or not activeItemID or copied.itemID == activeItemID then
        activeItemKey = copied
        activeItemID = copied.itemID
    end
    PrunePurchasedIDs(activeItemKey)
    if inFlight then
        ReleaseInFlight(false)
    end
    if ns.RefreshSafeBuyBar then
        ns.RefreshSafeBuyBar()
    end
    return true
end

function ns.ExecuteSafeBuyClick()
    if inFlight then
        return false, "inflight"
    end
    if not AuctionHouseIsOpen() then
        return false, "closed"
    end
    local state = ns.GetSafeBuyState()
    if not state.canBuy or not state.cheapest then
        if ns.RefreshSafeBuyBar then
            ns.RefreshSafeBuyBar()
        end
        return false, state.reason
    end
    -- 点击瞬间再读一遍实时盘口，防止按钮刷新后价格已变。
    local cheapest, _, info = ns.FindCheapestSafeBuyListing(activeItemKey)
    if not cheapest or not info or not info.nonStackable then
        if ns.RefreshSafeBuyBar then
            ns.RefreshSafeBuyBar()
        end
        return false, "none"
    end
    local api = _G.C_AuctionHouse
    if not api or not api.PlaceBid then
        return false, "noapi"
    end
    local auctionID = cheapest.auctionID
    local buyoutAmount = cheapest.buyoutAmount
    ArmInFlight(auctionID)
    purchasedIDs[auctionID] = true
    local ok = pcall(api.PlaceBid, auctionID, buyoutAmount)
    if ns.EnqueueVendorItem and info.vendorSellPrice and buyoutAmount < info.vendorSellPrice then
        ns.EnqueueVendorItem(info.itemID, info.itemName, info.vendorSellPrice)
    end
    if ok and ns.NoteVendorQueueBought then
        ns.NoteVendorQueueBought(info.itemID, 1)
    end
    if ns.NoteUserActivity then
        ns.NoteUserActivity()
    end
    if ns.RefreshSafeBuyBar then
        ns.RefreshSafeBuyBar()
    end
    if not ok then
        purchasedIDs[auctionID] = nil
        ReleaseInFlight(false)
        return false, "placebid"
    end
    return true, auctionID, buyoutAmount
end

local function VendorDeals()
    local src = ns.lastDeals or {}
    local out = {}
    for i = 1, #src do
        local deal = src[i]
        if type(deal) == "table" and deal.kind == "VENDOR" then
            out[#out + 1] = deal
        end
    end
    return out
end

function ns.JumpToNextVendorDeal()
    local deals = VendorDeals()
    if #deals == 0 then
        if ns.Print then
            ns:Print("当前没有下一条 [卖店] 成交。")
        end
        return false
    end
    local start = lastVendorDealIndex
    if activeItemID then
        for i = 1, #deals do
            if SafeNumber(deals[i].itemID) == activeItemID then
                start = i
                break
            end
        end
    end
    local nextIndex = start + 1
    if nextIndex > #deals then
        nextIndex = 1
    end
    local deal = deals[nextIndex]
    lastVendorDealIndex = nextIndex
    local itemID = SafeNumber(deal.itemID)
    local name = deal.name
    if ns.NoteUserActivity then
        ns.NoteUserActivity()
    end
    if ns.AbortHeatmapScan then
        ns.AbortHeatmapScan()
    end
    if ns.IsWatchlistScanRunning and ns.IsWatchlistScanRunning() and ns.StopWatchlistScan then
        ns.StopWatchlistScan()
    end
    ns.SetSafeBuyItemID(itemID, name)
    if ns.SearchAuctionItem then
        ns.SearchAuctionItem(itemID, name)
    else
        local api = _G.C_AuctionHouse
        if api and api.SendSearchQuery then
            local key = MakeKeyForItem(itemID)
            if key then
                pcall(api.SendSearchQuery, key, {}, false)
            end
        end
    end
    if ns.RefreshSafeBuyBar then
        ns.RefreshSafeBuyBar()
    end
    return true, itemID
end

local function MakeFont(parent, size)
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    if fs.SetFont then
        fs:SetFont((fs.GetFont and select(1, fs:GetFont())) or "Fonts\\FRIZQT__.TTF", size or 12, "")
    end
    if fs.SetShadowColor then
        fs:SetShadowColor(0, 0, 0, 0.9)
    end
    if fs.SetShadowOffset then
        fs:SetShadowOffset(1, -1)
    end
    return fs
end

local function MakeButton(parent, w, h, text)
    local btn = CreateFrame("Button", nil, parent)
    btn:SetSize(w, h)
    local bg = btn:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(btn)
    bg:SetColorTexture(0.16, 0.13, 0.08, 0.95)
    btn.bg = bg
    local label = MakeFont(btn, 12)
    label:SetPoint("LEFT", btn, "LEFT", 4, 0)
    label:SetPoint("RIGHT", btn, "RIGHT", -4, 0)
    label:SetJustifyH("CENTER")
    label:SetWordWrap(false)
    label:SetText(text or "")
    btn.label = label
    local hl = btn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(btn)
    hl:SetColorTexture(1.0, 0.92, 0.65, 0.10)
    btn.enabled = true
    function btn:Enable()
        self.enabled = true
        if self.label and self.label.SetTextColor then
            self.label:SetTextColor(1, 0.92, 0.7)
        end
    end
    function btn:Disable()
        self.enabled = false
        if self.label and self.label.SetTextColor then
            self.label:SetTextColor(0.55, 0.55, 0.55)
        end
    end
    function btn:IsEnabled()
        return self.enabled ~= false
    end
    function btn:SetEnabled(flag)
        if flag then
            self:Enable()
        else
            self:Disable()
        end
    end
    return btn
end

local function FormatStatus(state)
    if not state.ahOpen then
        return "打开拍卖行后可安全买 1 件"
    end
    if state.inFlight then
        return "正在购买，等待拍卖行刷新"
    end
    if not state.itemID then
        return "搜索不可堆叠物品后可安全买 1 件"
    end
    local name = state.itemName or ns.safeBuyHintName or ("物品" .. tostring(state.itemID))
    if not state.nonStackable then
        return tostring(name) .. " 可堆叠，请用原生购买"
    end
    if not state.cheapest then
        return tostring(name) .. " 无可买挂单"
    end
    local buy = ns.FormatMoney and ns.FormatMoney(state.cheapest.buyoutAmount) or tostring(state.cheapest.buyoutAmount)
    local profit = ns.FormatMoney and ns.FormatMoney(state.cheapest.unitProfit) or tostring(state.cheapest.unitProfit)
    local remain = ns.FormatMoney and ns.FormatMoney(state.remainingProfit) or tostring(state.remainingProfit)
    return tostring(name)
        .. " "
        .. buy
        .. " +"
        .. profit
        .. " 余"
        .. tostring(state.eligibleCount)
        .. " +"
        .. remain
end

local function FormatBuyLabel(state)
    if state.inFlight then
        return "购买中"
    end
    if not state.canBuy or not state.cheapest then
        return "安全买 1 件"
    end
    local buy = ns.FormatMoney and ns.FormatMoney(state.cheapest.buyoutAmount) or tostring(state.cheapest.buyoutAmount)
    return "安全买 1 件 " .. buy
end

local function AnchorBar()
    if not bar then
        return
    end
    bar:ClearAllPoints()
    local panel = ns.flipPanel
    local ah = _G.AuctionHouseFrame
    if panel and panel.IsShown and panel:IsShown() then
        bar:SetPoint("TOPLEFT", panel, "BOTTOMLEFT", 0, -6)
    elseif ah then
        bar:SetPoint("TOPLEFT", ah, "TOPRIGHT", 8, 0)
    else
        bar:SetPoint("CENTER", _G.UIParent, "CENTER", 420, -280)
    end
end

function ns.RefreshSafeBuyBar()
    if not bar then
        return
    end
    if not AuctionHouseIsOpen() then
        bar:Hide()
        return
    end
    AnchorBar()
    local state = ns.GetSafeBuyState()
    bar.status:SetText(FormatStatus(state))
    bar.buyBtn.label:SetText(FormatBuyLabel(state))
    if state.canBuy then
        bar.buyBtn:Enable()
        bar.buyBtn.bg:SetColorTexture(0.22, 0.32, 0.16, 0.95)
    else
        bar.buyBtn:Disable()
        bar.buyBtn.bg:SetColorTexture(0.16, 0.13, 0.08, 0.95)
    end
    bar:Show()
end

local function EnsureBar()
    if bar then
        return bar
    end
    bar = CreateFrame("Frame", "GoblinFlipSafeBuyFrame", _G.UIParent)
    bar:SetSize(BAR_W, BAR_H)
    bar:SetFrameStrata("HIGH")
    bar:SetClampedToScreen(true)
    bar:EnableMouse(true)
    bar:Hide()
    local border = bar:CreateTexture(nil, "BORDER")
    border:SetAllPoints(bar)
    border:SetColorTexture(0.42, 0.34, 0.18, 0.90)
    local bg = bar:CreateTexture(nil, "BACKGROUND")
    bg:SetPoint("TOPLEFT", bar, "TOPLEFT", 1, -1)
    bg:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", -1, 1)
    bg:SetColorTexture(0.06, 0.06, 0.08, 0.94)
    local status = MakeFont(bar, 11)
    status:SetPoint("TOPLEFT", bar, "TOPLEFT", 8, -6)
    status:SetPoint("TOPRIGHT", bar, "TOPRIGHT", -8, -6)
    status:SetJustifyH("LEFT")
    status:SetWordWrap(false)
    status:SetText("搜索不可堆叠物品后可安全买 1 件")
    bar.status = status
    local buyBtn = MakeButton(bar, BUY_BTN_W, 24, "安全买 1 件")
    buyBtn:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", 8, 6)
    buyBtn:SetScript("OnClick", function()
        ns.ExecuteSafeBuyClick()
    end)
    bar.buyBtn = buyBtn
    local nextBtn = MakeButton(bar, NEXT_BTN_W, 24, "下一件")
    nextBtn:SetPoint("LEFT", buyBtn, "RIGHT", 8, 0)
    nextBtn:SetScript("OnClick", function()
        ns.JumpToNextVendorDeal()
    end)
    bar.nextBtn = nextBtn
    ns.safeBuyFrame = bar
    return bar
end

local function OnAuctionHouseShow()
    ahOpen = true
    EnsureBar()
    ns.RefreshSafeBuyBar()
end

local function OnAuctionHouseClosed()
    ahOpen = false
    ReleaseInFlight(false)
    purchasedIDs = {}
    ns.ClearSafeBuyTarget()
    if bar then
        bar:Hide()
    end
end

function ns:InitSafeBuy()
    EnsureBar()
    if eventFrame then
        return eventFrame
    end
    eventFrame = CreateFrame("Frame")
    eventFrame:RegisterEvent("AUCTION_HOUSE_SHOW")
    eventFrame:RegisterEvent("AUCTION_HOUSE_CLOSED")
    eventFrame:RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED")
    eventFrame:RegisterEvent("ITEM_SEARCH_RESULTS_ADDED")
    eventFrame:RegisterEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    eventFrame:RegisterEvent("AUCTION_HOUSE_PURCHASE_COMPLETED")
    eventFrame:RegisterEvent("ITEM_PURCHASED")
    eventFrame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
    eventFrame:SetScript("OnEvent", function(_, event, arg1)
        if event == "AUCTION_HOUSE_SHOW" then
            OnAuctionHouseShow()
        elseif event == "AUCTION_HOUSE_CLOSED" then
            OnAuctionHouseClosed()
        elseif event == "ITEM_SEARCH_RESULTS_UPDATED" or event == "ITEM_SEARCH_RESULTS_ADDED" then
            ns.OnSafeBuySearchResults(arg1)
        elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
            if inFlight then
                ReleaseInFlight(true)
            end
            ns.RefreshSafeBuyBar()
        elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" or event == "ITEM_PURCHASED" then
            if inFlight then
                ReleaseInFlight(false)
            end
            ns.RefreshSafeBuyBar()
        elseif event == "GET_ITEM_INFO_RECEIVED" then
            ns.RefreshSafeBuyBar()
        end
    end)
    ns.safeBuyEventFrame = eventFrame
    if AuctionHouseIsOpen() then
        OnAuctionHouseShow()
    end
    return eventFrame
end

function ns.IsSafeBuyInFlight()
    return inFlight == true
end
