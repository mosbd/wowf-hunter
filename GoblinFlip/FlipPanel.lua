local _, ns = ...

-- GoblinFlip 侧栏：挂到 UIParent，仅通过 HookScript 跟随 AuctionHouseFrame 显隐。
-- 严禁把本面板或任何子框体 Parent 到 AuctionHouseFrame，严禁 SetScript 替换暴雪脚本。

local FRAME_W = 332
local FRAME_H = 534
local ROW_H = 40
local VISIBLE_ROWS = 8

local panel
local hookedAH = false
local filterKind = "ALL"
local scrollOffset = 0
local dismissed = {}
local rowPool = {}
local scanStatusText = "打开拍卖行后可扫硬通货或做全服实时扫描"

local function ApplyShadow(fontStr)
    if not fontStr then
        return
    end
    fontStr:SetShadowColor(0, 0, 0, 0.9)
    fontStr:SetShadowOffset(1, -1)
end

local function MakeFont(parent, size)
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    fs:SetFont((fs.GetFont and select(1, fs:GetFont())) or "Fonts\\FRIZQT__.TTF", size or 12, "")
    ApplyShadow(fs)
    return fs
end

local function CurrentMinProfitCopper()
    local db = ns.db or ns.DEFAULTS or {}
    if db.minProfit ~= nil then
        return math.max(0, math.floor(tonumber(db.minProfit) or 0))
    end
    if db.minProfitCopper ~= nil then
        return math.max(0, math.floor(tonumber(db.minProfitCopper) or 0))
    end
    return 5000
end

local function CurrentMinUnitCopper()
    local db = ns.db or ns.DEFAULTS or {}
    if db.minUnitProfit ~= nil then
        return math.max(0, math.floor(tonumber(db.minUnitProfit) or 0))
    end
    return 2000
end

local function FormatSilverBox(copper)
    if ns.FormatSilverInput then
        return ns.FormatSilverInput(copper)
    end
    copper = math.floor(tonumber(copper) or 0)
    if copper % 100 == 0 then
        return tostring(math.floor(copper / 100))
    end
    return tostring(copper / 100)
end

local function BoxHasFocus(box)
    if not box or not box.HasFocus then
        return false
    end
    local focused = box:HasFocus()
    if ns.IsSecret(focused) then
        return true
    end
    return focused == true
end

local function ReadSilverBox(box)
    if not box or not box.GetText then
        return nil
    end
    local text = box:GetText()
    if ns.IsSecret(text) then
        return nil
    end
    if strtrim then
        text = strtrim(tostring(text or ""))
    else
        text = tostring(text or "")
    end
    if text == "" then
        return nil
    end
    local silver = tonumber(text)
    if silver == nil or silver < 0 then
        return nil
    end
    return silver
end

local function RestoreProfitBox(box, copper)
    if box and box.SetText then
        box:SetText(FormatSilverBox(copper))
    end
end

local function MakeButton(parent, w, h, text)
    local btn = CreateFrame("Button", nil, parent)
    btn:SetSize(w, h)
    local bg = btn:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(btn)
    bg:SetColorTexture(0.16, 0.13, 0.08, 0.95)
    btn.bg = bg
    local label = MakeFont(btn, 12)
    label:SetPoint("CENTER", btn, "CENTER", 0, 0)
    label:SetText(text or "")
    btn.label = label
    local hl = btn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(btn)
    hl:SetColorTexture(1.0, 0.92, 0.65, 0.10)
    return btn
end

local function DealKey(deal)
    return tostring(deal.kind or "")
        .. ":"
        .. tostring(deal.itemID)
        .. ":"
        .. tostring(deal.totalCost or deal.buyoutPrice)
        .. ":"
        .. tostring(deal.buyQty or deal.count)
end

local function VisibleDeals()
    local src = ns.lastDeals or {}
    local out = {}
    for i = 1, #src do
        local deal = src[i]
        local key = DealKey(deal)
        if not dismissed[key] then
            if filterKind == "ALL" or deal.kind == filterKind then
                out[#out + 1] = deal
            end
        end
    end
    return out
end

local function FormatDealAction(deal)
    local qty = deal.buyQty or deal.count or 1
    local cost = deal.totalCost or deal.buyoutPrice or 0
    if deal.kind == "VENDOR" then
        return "买" .. tostring(qty) .. "个(共" .. ns.FormatMoney(cost) .. ") -> 卖店净赚" .. ns.FormatMoney(deal.netProfit)
    end
    if deal.kind == "DISENCHANT" then
        local roiPct = math.floor((deal.roiPct or ((deal.roi or 0) * 100)) + 0.5)
        return "拆装等"
            .. tostring(deal.itemLevel or 0)
            .. tostring(deal.gearLabel or "绿甲")
            .. " 买"
            .. ns.FormatMoney(deal.unitBuyout or cost)
            .. " -> 期望净赚"
            .. ns.FormatMoney(deal.netProfit)
            .. " (+"
            .. tostring(roiPct)
            .. "%)"
    end
    if deal.kind == "GAP" then
        return "扫"
            .. tostring(qty)
            .. "个(共"
            .. ns.FormatMoney(cost)
            .. ") -> 墙"
            .. ns.FormatMoney(deal.nextWallPrice or 0)
            .. " 净赚"
            .. ns.FormatMoney(deal.netProfit)
    end
    return "买"
        .. tostring(qty)
        .. "个(共"
        .. ns.FormatMoney(cost)
        .. ") -> 估"
        .. ns.FormatMoney(deal.refUnit or deal.sellPrice or 0)
        .. " 净赚"
        .. ns.FormatMoney(deal.netProfit)
end

local function DriveNativeSearchBar(itemName)
    local ahFrame = _G.AuctionHouseFrame
    if not ahFrame or not itemName or ns.IsSecret(itemName) then
        return false
    end
    local bar = ahFrame.SearchBar
    if not bar then
        return false
    end
    local box = bar.SearchBox or bar
    if box.SetText then
        pcall(box.SetText, box, itemName)
    end
    if bar.StartSearch then
        pcall(bar.StartSearch, bar)
        return true
    end
    if bar.SearchButton and bar.SearchButton.Click then
        pcall(bar.SearchButton.Click, bar.SearchButton)
        return true
    end
    return false
end

function ns.SearchAuctionItem(itemID, itemName)
    -- 先走原生搜索栏，让拍卖行界面真正切到该物品；再补一次精确 itemKey 查询。
    local navigated = DriveNativeSearchBar(itemName)
    local ah = _G.C_AuctionHouse
    if ah and ah.MakeItemKey and ah.SendSearchQuery then
        local ok, key = pcall(ah.MakeItemKey, itemID)
        if ok and key ~= nil and not ns.IsSecret(key) then
            pcall(ah.SendSearchQuery, key, {}, false)
        end
    end
    return navigated
end

local function ShowDealTooltip(row, deal)
    local tip = _G.GameTooltip
    if not tip or not deal then
        return
    end
    tip:SetOwner(row, "ANCHOR_LEFT")
    if deal.itemID and tip.SetItemByID then
        pcall(tip.SetItemByID, tip, deal.itemID)
    elseif deal.name then
        tip:SetText(deal.name)
    end
    tip:AddLine(" ")
    tip:AddLine("买入数量  " .. tostring(deal.buyQty or deal.count or 1), 1, 0.92, 0.7)
    tip:AddLine("买入单价  " .. ns.FormatMoney(deal.unitBuyout), 1, 0.92, 0.7)
    tip:AddLine("总成本  " .. ns.FormatMoney(deal.totalCost or deal.buyoutPrice), 1, 0.92, 0.7)
    if deal.kind == "VENDOR" then
        tip:AddLine("卖店价  " .. ns.FormatMoney(deal.vendorSellPrice or deal.refUnit), 0.4, 1, 0.5)
        tip:AddLine("扣0%抽成后净利  " .. ns.FormatMoney(deal.netProfit), 0.4, 1, 0.5)
    elseif deal.kind == "DISENCHANT" then
        tip:AddLine("装等  " .. tostring(deal.itemLevel or 0) .. "  " .. tostring(deal.gearLabel or ""), 0.85, 0.55, 1)
        tip:AddLine("期望拆出净值  " .. ns.FormatMoney(deal.expectedNet or deal.refUnit), 0.85, 0.55, 1)
        tip:AddLine("扣5%抽成后净利  " .. ns.FormatMoney(deal.netProfit), 0.85, 0.55, 1)
    elseif deal.kind == "GAP" then
        tip:AddLine("下一堵价格墙  " .. ns.FormatMoney(deal.nextWallPrice or 0), 1, 0.82, 0.25)
        tip:AddLine("保守卖价  " .. ns.FormatMoney(deal.sellPrice or deal.refUnit), 0.55, 0.8, 1)
        tip:AddLine("扣5%抽成后净利  " .. ns.FormatMoney(deal.netProfit), 0.55, 0.8, 1)
    else
        tip:AddLine("保守参考价  " .. ns.FormatMoney(deal.refUnit), 0.55, 0.8, 1)
        tip:AddLine("扣5%抽成后净利  " .. ns.FormatMoney(deal.netProfit), 0.55, 0.8, 1)
    end
    tip:AddLine("当前挂单数  " .. tostring(deal.listingCount or 0), 0.85, 0.85, 0.85)
    if deal.kind == "VENDOR" then
        tip:AddLine("左键在拍卖行定位该物品并加入卖店队列，右键暂时隐藏本条", 0.7, 0.7, 0.7)
    else
        tip:AddLine("左键在拍卖行定位该物品，右键暂时隐藏本条", 0.7, 0.7, 0.7)
    end
    tip:Show()
end

local function RefreshTitle()
    if not panel or not panel.title then
        return
    end
    local ver = ns.VERSION or ns.ADDON_VER or ""
    panel.title:SetText("GoblinFlip v" .. tostring(ver))
end

local function RefreshHeatmapButton()
    if not panel or not panel.heatmapBtn then
        return
    end
    if ns.db and ns.db.heatmapAuto then
        panel.heatmapBtn.label:SetText("15分采:开")
        panel.heatmapBtn.bg:SetColorTexture(0.22, 0.32, 0.16, 0.95)
    else
        panel.heatmapBtn.label:SetText("15分采:关")
        panel.heatmapBtn.bg:SetColorTexture(0.16, 0.13, 0.08, 0.95)
    end
end

local function RefreshProfitBoxes()
    if not panel then
        return
    end
    if panel.minProfitBox and not BoxHasFocus(panel.minProfitBox) then
        RestoreProfitBox(panel.minProfitBox, CurrentMinProfitCopper())
    end
    if panel.minUnitBox and not BoxHasFocus(panel.minUnitBox) then
        RestoreProfitBox(panel.minUnitBox, CurrentMinUnitCopper())
    end
end

local function CommitProfitBox(box, currentCopper, setter)
    local silver = ReadSilverBox(box)
    if silver == nil then
        RestoreProfitBox(box, currentCopper)
        return
    end
    local copper = math.floor(silver * 100 + 0.5)
    if setter then
        setter(copper)
    end
    if box == panel.minProfitBox then
        RestoreProfitBox(box, CurrentMinProfitCopper())
    else
        RestoreProfitBox(box, CurrentMinUnitCopper())
    end
end

local function MakeEditBox(parent, w, h)
    local editBox = CreateFrame("EditBox", nil, parent)
    editBox:SetSize(w, h)
    if editBox.SetAutoFocus then
        editBox:SetAutoFocus(false)
    end
    editBox:EnableMouse(true)
    if editBox.SetFont then
        editBox:SetFont("Fonts\\FRIZQT__.TTF", 12, "")
    end
    if editBox.SetTextInsets then
        editBox:SetTextInsets(4, 4, 0, 0)
    end
    if editBox.SetMaxLetters then
        editBox:SetMaxLetters(8)
    end
    if editBox.SetJustifyH then
        editBox:SetJustifyH("CENTER")
    end
    local bg = editBox:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(editBox)
    bg:SetColorTexture(0.12, 0.10, 0.06, 0.95)
    editBox.bg = bg
    return editBox
end

local function RefreshCapitalLine()
    if not panel then
        return
    end
    local db = ns.db or ns.DEFAULTS
    local capital = db.capitalCopper or 300000
    local cap = ns.GetMaxSingleCopper(db)
    panel.capitalLine:SetText("本金 " .. ns.FormatMoney(capital) .. " · 单笔上限 " .. ns.FormatMoney(cap))
end

local function RefreshScanButton()
    if not panel then
        return
    end
    if panel.watchBtn then
        if ns.IsWatchlistScanRunning and ns.IsWatchlistScanRunning() then
            panel.watchBtn.label:SetText("停止扫描")
            panel.watchBtn.bg:SetColorTexture(0.42, 0.18, 0.10, 0.95)
        else
            panel.watchBtn.label:SetText("扫硬通货")
            panel.watchBtn.bg:SetColorTexture(0.28, 0.22, 0.08, 0.95)
        end
    end
    local state = ns.scanState
    if state and (state.processing or state.waiting or state.finalizing) and not state.heatmapOnly then
        panel.scanBtn.label:SetText("全服扫描中")
        return
    end
    if ns.IsWatchlistScanRunning and ns.IsWatchlistScanRunning() and ns.watchState and ns.watchState.mode == "verify" then
        panel.scanBtn.label:SetText("全服扫描中")
        return
    end
    local remain = ns.GetScanCooldownRemaining and ns.GetScanCooldownRemaining() or 0
    if remain > 0 then
        panel.scanBtn.label:SetText("冷却 " .. ns.FormatCooldown(remain))
    else
        panel.scanBtn.label:SetText("全服扫描")
    end
end

local function RefreshFilterButtons()
    if not panel then
        return
    end
    local tabs = panel.filterTabs
    for i = 1, #tabs do
        local tab = tabs[i]
        if tab.kind == filterKind then
            tab.bg:SetColorTexture(0.42, 0.32, 0.12, 0.95)
        else
            tab.bg:SetColorTexture(0.14, 0.12, 0.08, 0.92)
        end
    end
end

local function RefreshRows()
    if not panel then
        return
    end
    local deals = VisibleDeals()
    local maxOffset = math.max(0, #deals - VISIBLE_ROWS)
    if scrollOffset > maxOffset then
        scrollOffset = maxOffset
    end
    if #deals == 0 then
        panel.emptyText:Show()
    else
        panel.emptyText:Hide()
    end
    for slot = 1, VISIBLE_ROWS do
        local row = rowPool[slot]
        local deal = deals[scrollOffset + slot]
        if not deal then
            row:Hide()
        else
            row:Show()
            row.deal = deal
            local tagColor = "|cff55dd77"
            if deal.kind == "DISENCHANT" then
                tagColor = "|cffcc66ff"
            elseif deal.kind == "GAP" then
                tagColor = "|cffffd100"
            elseif deal.kind == "SNIPE" then
                tagColor = "|cff66b3ff"
            end
            row.line1:SetText(tagColor .. (deal.tag or "") .. "|r " .. tostring(deal.name) .. " x" .. tostring(deal.buyQty or deal.count))
            row.line2:SetText(FormatDealAction(deal))
        end
    end
    panel.statusLine:SetText(scanStatusText)
    RefreshScanButton()
    RefreshCapitalLine()
    RefreshFilterButtons()
    RefreshProfitBoxes()
    RefreshTitle()
    RefreshHeatmapButton()
end

function ns:SetScanStatus(text)
    scanStatusText = text or scanStatusText
    if panel and panel.statusLine then
        panel.statusLine:SetText(scanStatusText)
        RefreshScanButton()
    end
end

function ns:RefreshFlipPanel()
    RefreshRows()
    if ns.RefreshSafeBuyBar then
        ns.RefreshSafeBuyBar()
    end
end

local function AnchorPanel()
    if not panel then
        return
    end
    panel:ClearAllPoints()
    local db = ns.db
    local ah = _G.AuctionHouseFrame
    if db and db.userMoved and db.point then
        panel:SetPoint(db.point, _G.UIParent, db.relPoint or db.point, db.x or 0, db.y or 0)
    elseif ah and ah.IsShown and ah:IsShown() then
        panel:SetPoint("TOPLEFT", ah, "TOPRIGHT", 8, 0)
    else
        panel:SetPoint("CENTER", _G.UIParent, "CENTER", 420, 0)
    end
    if panel.GetLeft and panel:GetLeft() then
        local right = panel:GetRight() or 0
        local screenW = (_G.UIParent and UIParent.GetWidth and UIParent:GetWidth()) or 0
        if screenW > 0 and right > screenW - 4 then
            panel:ClearAllPoints()
            panel:SetPoint("TOPRIGHT", _G.UIParent, "TOPRIGHT", -12, -80)
        end
    end
end

local function SavePanelPosition()
    if not panel or not ns.db then
        return
    end
    local point, _, relPoint, x, y = panel:GetPoint(1)
    ns.db.point = point
    ns.db.relPoint = relPoint
    ns.db.x = x
    ns.db.y = y
    ns.db.userMoved = true
end

function ns.HookAuctionHouseFrame()
    if hookedAH then
        return
    end
    local ah = _G.AuctionHouseFrame
    if not ah or not ah.HookScript then
        return
    end
    ah:HookScript("OnShow", function()
        if ns.ShowFlipPanel then
            ns:ShowFlipPanel()
        end
    end)
    ah:HookScript("OnHide", function()
        if ns.HideFlipPanel then
            ns:HideFlipPanel()
        end
    end)
    hookedAH = true
end

function ns:ShowFlipPanel()
    if not panel then
        ns:InitFlipPanel()
    end
    if not panel then
        return
    end
    ns.HookAuctionHouseFrame()
    AnchorPanel()
    panel:Show()
    RefreshRows()
    if ns.RefreshSafeBuyBar then
        ns.RefreshSafeBuyBar()
    end
end

function ns:HideFlipPanel()
    if panel then
        panel:Hide()
    end
    if ns.RefreshSafeBuyBar then
        ns.RefreshSafeBuyBar()
    end
end

function ns:ToggleFlipPanel()
    if panel and panel:IsShown() then
        ns:HideFlipPanel()
    else
        ns:ShowFlipPanel()
    end
end

local function CreateRow(parent, slot)
    local row = CreateFrame("Button", nil, parent)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", parent, "TOPLEFT", 8, -((slot - 1) * ROW_H))
    row:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -8, -((slot - 1) * ROW_H))
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    local bg = row:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(row)
    bg:SetColorTexture(1, 1, 1, (slot % 2 == 0) and 0.04 or 0.015)
    row.bg = bg
    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(row)
    hl:SetColorTexture(1.0, 0.92, 0.65, 0.08)
    local line1 = MakeFont(row, 12)
    line1:SetPoint("TOPLEFT", row, "TOPLEFT", 6, -4)
    line1:SetPoint("TOPRIGHT", row, "TOPRIGHT", -6, -4)
    line1:SetJustifyH("LEFT")
    line1:SetWordWrap(false)
    row.line1 = line1
    local line2 = MakeFont(row, 11)
    line2:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 6, 4)
    line2:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -6, 4)
    line2:SetJustifyH("LEFT")
    line2:SetWordWrap(false)
    row.line2 = line2
    row:SetScript("OnEnter", function(self)
        ShowDealTooltip(self, self.deal)
    end)
    row:SetScript("OnLeave", function()
        if _G.GameTooltip then
            GameTooltip:Hide()
        end
    end)
    row:SetScript("OnClick", function(self, button)
        local deal = self.deal
        if not deal then
            return
        end
        if button == "RightButton" then
            dismissed[DealKey(deal)] = true
            RefreshRows()
            return
        end
        -- 扫描中左键先停后台询价队列，已核实成交留在 lastDeals，再打开该物品。
        if ns.NoteUserActivity then
            ns.NoteUserActivity()
        end
        if ns.AbortHeatmapScan then
            ns.AbortHeatmapScan()
        end
        if ns.IsWatchlistScanRunning and ns.IsWatchlistScanRunning() and ns.StopWatchlistScan then
            ns.StopWatchlistScan()
        end
        if deal.kind == "VENDOR" and ns.EnqueueVendorItem then
            ns.EnqueueVendorItem(deal.itemID, deal.name, deal.vendorSellPrice)
        end
        if ns.SetSafeBuyItemID then
            ns.SetSafeBuyItemID(deal.itemID, deal.name)
        end
        ns.SearchAuctionItem(deal.itemID, deal.name)
    end)
    row:EnableMouseWheel(true)
    row:SetScript("OnMouseWheel", function(_, delta)
        scrollOffset = scrollOffset - delta
        if scrollOffset < 0 then
            scrollOffset = 0
        end
        RefreshRows()
    end)
    return row
end

function ns:InitFlipPanel()
    if panel then
        return panel
    end
    panel = CreateFrame("Frame", "GoblinFlipFrame", _G.UIParent)
    panel:SetSize(FRAME_W, FRAME_H)
    panel:SetFrameStrata("HIGH")
    panel:SetClampedToScreen(true)
    panel:EnableMouse(true)
    panel:SetMovable(true)
    panel:RegisterForDrag("LeftButton")
    panel:SetScript("OnDragStart", function(self)
        self:StartMoving()
    end)
    panel:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SavePanelPosition()
        if ns.RefreshSafeBuyBar then
            ns.RefreshSafeBuyBar()
        end
    end)
    panel:Hide()

    local border = panel:CreateTexture(nil, "BORDER")
    border:SetAllPoints(panel)
    border:SetColorTexture(0.42, 0.34, 0.18, 0.90)
    local bg = panel:CreateTexture(nil, "BACKGROUND")
    bg:SetPoint("TOPLEFT", panel, "TOPLEFT", 1, -1)
    bg:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -1, 1)
    bg:SetColorTexture(0.06, 0.06, 0.08, 0.94)

    local title = MakeFont(panel, 14)
    title:SetPoint("TOPLEFT", panel, "TOPLEFT", 12, -10)
    title:SetJustifyH("LEFT")
    title:SetWordWrap(false)
    title:SetText("GoblinFlip v" .. tostring(ns.VERSION or ns.ADDON_VER or ""))
    panel.title = title

    local closeBtn = MakeButton(panel, 22, 18, "X")
    closeBtn:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -8, -8)
    closeBtn:SetScript("OnClick", function()
        ns:HideFlipPanel()
    end)

    local heatmapBtn = MakeButton(panel, 78, 18, "15分采:关")
    heatmapBtn:SetPoint("RIGHT", closeBtn, "LEFT", -6, 0)
    heatmapBtn:SetScript("OnClick", function()
        local enabled = not (ns.db and ns.db.heatmapAuto)
        if ns.SetHeatmapAuto then
            ns.SetHeatmapAuto(enabled)
        end
        RefreshHeatmapButton()
    end)
    panel.heatmapBtn = heatmapBtn
    title:SetPoint("RIGHT", heatmapBtn, "LEFT", -6, 0)

    local capitalLine = MakeFont(panel, 12)
    capitalLine:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
    capitalLine:SetPoint("RIGHT", panel, "RIGHT", -12, 0)
    capitalLine:SetJustifyH("LEFT")
    capitalLine:SetWordWrap(false)
    panel.capitalLine = capitalLine

    local minusBtn = MakeButton(panel, 22, 18, "-")
    minusBtn:SetPoint("TOPLEFT", capitalLine, "BOTTOMLEFT", 0, -6)
    minusBtn:SetScript("OnClick", function()
        local db = ns.db
        if db then
            ns.SetCapitalCopper((db.capitalCopper or 300000) - 50000)
        end
    end)
    local plusBtn = MakeButton(panel, 22, 18, "+")
    plusBtn:SetPoint("LEFT", minusBtn, "RIGHT", 4, 0)
    plusBtn:SetScript("OnClick", function()
        local db = ns.db
        if db then
            ns.SetCapitalCopper((db.capitalCopper or 300000) + 50000)
        end
    end)

    local presets = { 150000, 300000, 500000, 1000000 }
    local presetLabels = { "15g", "30g", "50g", "100g" }
    local prev = plusBtn
    for i = 1, #presets do
        local btn = MakeButton(panel, 40, 18, presetLabels[i])
        btn:SetPoint("LEFT", prev, "RIGHT", 4, 0)
        local copper = presets[i]
        btn:SetScript("OnClick", function()
            ns.SetCapitalCopper(copper)
        end)
        prev = btn
    end

    local minProfitLabel = MakeFont(panel, 11)
    minProfitLabel:SetPoint("TOPLEFT", minusBtn, "BOTTOMLEFT", 0, -8)
    minProfitLabel:SetText("总利(银)")
    panel.minProfitLabel = minProfitLabel

    local minProfitBox = MakeEditBox(panel, 44, 18)
    minProfitBox:SetPoint("LEFT", minProfitLabel, "RIGHT", 4, 0)
    minProfitBox:SetScript("OnEnterPressed", function(self)
        CommitProfitBox(self, CurrentMinProfitCopper(), ns.SetMinProfitCopper)
        if self.ClearFocus then
            self:ClearFocus()
        end
    end)
    minProfitBox:SetScript("OnEditFocusLost", function(self)
        CommitProfitBox(self, CurrentMinProfitCopper(), ns.SetMinProfitCopper)
    end)
    minProfitBox:SetScript("OnEscapePressed", function(self)
        RestoreProfitBox(self, CurrentMinProfitCopper())
        if self.ClearFocus then
            self:ClearFocus()
        end
    end)
    panel.minProfitBox = minProfitBox

    local minUnitLabel = MakeFont(panel, 11)
    minUnitLabel:SetPoint("LEFT", minProfitBox, "RIGHT", 10, 0)
    minUnitLabel:SetText("单次(银)")
    panel.minUnitLabel = minUnitLabel

    local minUnitBox = MakeEditBox(panel, 44, 18)
    minUnitBox:SetPoint("LEFT", minUnitLabel, "RIGHT", 4, 0)
    minUnitBox:SetScript("OnEnterPressed", function(self)
        CommitProfitBox(self, CurrentMinUnitCopper(), ns.SetMinUnitProfitCopper)
        if self.ClearFocus then
            self:ClearFocus()
        end
    end)
    minUnitBox:SetScript("OnEditFocusLost", function(self)
        CommitProfitBox(self, CurrentMinUnitCopper(), ns.SetMinUnitProfitCopper)
    end)
    minUnitBox:SetScript("OnEscapePressed", function(self)
        RestoreProfitBox(self, CurrentMinUnitCopper())
        if self.ClearFocus then
            self:ClearFocus()
        end
    end)
    panel.minUnitBox = minUnitBox

    local watchBtn = MakeButton(panel, 148, 22, "扫硬通货")
    watchBtn:SetPoint("TOPLEFT", minProfitLabel, "BOTTOMLEFT", 0, -8)
    watchBtn.bg:SetColorTexture(0.28, 0.22, 0.08, 0.95)
    watchBtn:SetScript("OnClick", function()
        dismissed = {}
        if ns.StartWatchlistScan then
            ns.StartWatchlistScan()
        end
        RefreshScanButton()
    end)
    panel.watchBtn = watchBtn

    local scanBtn = MakeButton(panel, 148, 22, "全服扫描")
    scanBtn:SetPoint("LEFT", watchBtn, "RIGHT", 8, 0)
    scanBtn:SetScript("OnClick", function()
        dismissed = {}
        if ns.StartFullScan then
            ns.StartFullScan()
        end
        RefreshScanButton()
    end)
    panel.scanBtn = scanBtn

    local statusLine = MakeFont(panel, 11)
    statusLine:SetPoint("TOPLEFT", watchBtn, "BOTTOMLEFT", 0, -6)
    statusLine:SetPoint("RIGHT", panel, "RIGHT", -12, 0)
    statusLine:SetJustifyH("LEFT")
    statusLine:SetWordWrap(false)
    panel.statusLine = statusLine

    local filterTabs = {}
    local filterDefs = {
        { kind = "ALL", label = "全部" },
        { kind = "VENDOR", label = "卖店" },
        { kind = "DISENCHANT", label = "拆魔" },
        { kind = "GAP", label = "断层" },
        { kind = "SNIPE", label = "抄底" },
    }
    local filterPrev
    for i = 1, #filterDefs do
        local def = filterDefs[i]
        local tab = MakeButton(panel, 58, 20, def.label)
        tab.kind = def.kind
        if i == 1 then
            tab:SetPoint("TOPLEFT", statusLine, "BOTTOMLEFT", 0, -8)
        else
            tab:SetPoint("LEFT", filterPrev, "RIGHT", 4, 0)
        end
        tab:SetScript("OnClick", function()
            filterKind = def.kind
            scrollOffset = 0
            RefreshRows()
        end)
        filterTabs[i] = tab
        filterPrev = tab
    end
    panel.filterTabs = filterTabs

    local list = CreateFrame("Frame", nil, panel)
    list:SetPoint("TOPLEFT", panel, "TOPLEFT", 8, -202)
    list:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -8, 12)
    panel.list = list

    local emptyText = MakeFont(list, 12)
    emptyText:SetPoint("LEFT", list, "LEFT", 12, 0)
    emptyText:SetPoint("RIGHT", list, "RIGHT", -12, 0)
    emptyText:SetJustifyH("CENTER")
    emptyText:SetWordWrap(true)
    emptyText:SetText("暂无捡漏。可先扫硬通货，或改总利/单次，也可用 /gf minprofit")
    panel.emptyText = emptyText

    for slot = 1, VISIBLE_ROWS do
        rowPool[slot] = CreateRow(list, slot)
    end

    panel:EnableMouseWheel(true)
    panel:SetScript("OnMouseWheel", function(_, delta)
        scrollOffset = scrollOffset - delta
        if scrollOffset < 0 then
            scrollOffset = 0
        end
        RefreshRows()
    end)
    panel:SetScript("OnUpdate", function(self, elapsed)
        self._cdElapsed = (self._cdElapsed or 0) + (elapsed or 0)
        if self._cdElapsed >= 1 then
            self._cdElapsed = 0
            RefreshScanButton()
        end
    end)

    ns.flipPanel = panel
    RefreshRows()
    return panel
end
