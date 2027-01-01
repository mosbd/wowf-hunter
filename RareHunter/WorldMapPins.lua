local _, ns = ...

local overlayFrame
local pinPool = {}
local toolbarFrame
local lastRenderedMapID = nil
local lastCanvasW, lastCanvasH = 0, 0

local function HideAllPins()
    for _, pin in ipairs(pinPool) do
        pin:Hide()
    end
end

function ns:RefreshWorldMapPins(force)
    if not (WorldMapFrame and WorldMapFrame:IsShown() and WorldMapFrame.GetCanvas and WorldMapFrame.GetMapID) then
        return
    end

    if _G.WowfHunterSuite and _G.WowfHunterSuite.isShowingCustomDungeonMap then
        HideAllPins()
        if toolbarFrame then toolbarFrame:Hide() end
        lastRenderedMapID = nil
        return
    end

    local canvas = WorldMapFrame:GetCanvas()
    local mapID = WorldMapFrame:GetMapID()
    if not canvas or not mapID then
        HideAllPins()
        return
    end

    local w, h = canvas:GetWidth(), canvas:GetHeight()
    if not w or not h or w <= 10 or h <= 10 then
        return
    end

    if toolbarFrame and toolbarFrame.guideBtn then
        toolbarFrame:Show()
        local total = #(self:GetZoneRares(mapID) or {})
        toolbarFrame.guideBtn:SetText(string.format("稀有图鉴(%d)", total))
        toolbarFrame.pinToggleBtn:SetText((self.db and self.db.worldMapPins) and "标点:开" or "标点:关")
    end

    if not (self.db and self.db.worldMapPins) then
        HideAllPins()
        lastRenderedMapID = nil
        return
    end

    if not force and mapID == lastRenderedMapID and math.abs(w - lastCanvasW) < 1 and math.abs(h - lastCanvasH) < 1 then
        return
    end
    lastRenderedMapID = mapID
    lastCanvasW, lastCanvasH = w, h

    if not overlayFrame then
        overlayFrame = CreateFrame("Frame", nil, canvas)
        overlayFrame:SetAllPoints(canvas)
        overlayFrame:SetFrameLevel(canvas:GetFrameLevel() + 120)
        overlayFrame:EnableMouse(false)
    elseif overlayFrame:GetParent() ~= canvas then
        overlayFrame:SetParent(canvas)
        overlayFrame:SetAllPoints(canvas)
        overlayFrame:EnableMouse(false)
    end

    HideAllPins()

    local list = self:GetZoneRares(mapID)
    if not list or #list == 0 then
        return
    end

    local pinIdx = 0
    for _, item in ipairs(list) do
        local e = item.entry
        local effKind = self:GetEffectiveKind(e)
        for _, pt in ipairs((effKind and item.coords) or {}) do
            pinIdx = pinIdx + 1
            local pin = pinPool[pinIdx]
            if not pin then
                pin = CreateFrame("Button", nil, overlayFrame)
                pin:SetSize(20, 20)
                pin:RegisterForClicks("LeftButtonUp")

                local ring = pin:CreateTexture(nil, "BACKGROUND")
                ring:SetSize(24, 24)
                ring:SetPoint("CENTER", pin, "CENTER", 0, 0)
                ring:SetTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
                ring:SetBlendMode("ADD")
                pin.ring = ring

                local tex = pin:CreateTexture(nil, "ARTWORK")
                tex:SetSize(16, 16)
                tex:SetPoint("CENTER", pin, "CENTER", 0, 0)
                pin.tex = tex

                local seenBadge = pin:CreateFontString(nil, "OVERLAY")
                seenBadge:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
                seenBadge:SetPoint("BOTTOMRIGHT", pin, "BOTTOMRIGHT", 3, -2)
                pin.seenBadge = seenBadge

                local hl = pin:CreateTexture(nil, "HIGHLIGHT")
                hl:SetSize(24, 24)
                hl:SetPoint("CENTER", pin, "CENTER", 0, 0)
                hl:SetTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
                hl:SetBlendMode("ADD")

                pin:SetScript("OnEnter", function(self)
                    if self.entry then
                        ns:ShowRareEntryTooltip(self, self.entry, self.allCoords, self.uiMapID)
                    end
                end)
                pin:SetScript("OnLeave", function()
                    GameTooltip:Hide()
                end)
                pin:SetScript("OnClick", function(self)
                    if self.entry and self.pt then
                        ns:SetRareWaypoint(self.uiMapID, self.pt[1], self.pt[2], self.entry.name, IsShiftKeyDown(), nil)
                    end
                end)
                pinPool[pinIdx] = pin
            end

            pin.entry = e
            pin.pt = pt
            pin.allCoords = item.coords
            pin.uiMapID = mapID

            if effKind == "danger" then
                pin.tex:SetTexture("Interface\\Icons\\Ability_Creature_Cursed_02")
                pin.ring:SetVertexColor(1.0, 0.15, 0.15, 0.75)
            elseif e.fam and e.fam > 0 then
                pin.tex:SetTexture("Interface\\Icons\\Ability_Hunter_BeastTaming")
                pin.ring:SetVertexColor(0.15, 1.0, 0.55, 0.65)
            else
                pin.tex:SetTexture("Interface\\Icons\\INV_Misc_Head_Dragon_01")
                pin.ring:SetVertexColor(1.0, 0.82, 0.2, 0.55)
            end

            pin.seenBadge:SetText(self:HasSeenMobName(e.name) and "|cff00ff66√|r" or "")

            pin:ClearAllPoints()
            pin:SetPoint("CENTER", overlayFrame, "TOPLEFT", (pt[1] / 100) * w, -(pt[2] / 100) * h)
            pin:Show()
        end
    end
end

function ns:InitWorldMapPins()
    if toolbarFrame or not WorldMapFrame then
        return
    end

    -- 工具条挂到 UIParent，只锚到大地图；禁止把子框体挂到 WorldMapFrame / ScrollContainer。
    -- 锚点用 ScrollContainer，避免 GetCanvas() 随平移缩放把工具条拖出可视区域。
    local function GetWorldMapToolbarAnchor()
        return WorldMapFrame.ScrollContainer or WorldMapFrame.BorderFrame or WorldMapFrame
    end
    toolbarFrame = CreateFrame("Frame", "RareHunterWorldMapToolbar", UIParent)
    toolbarFrame:SetSize(224, 24)
    toolbarFrame:SetFrameStrata("HIGH")
    local anchor = GetWorldMapToolbarAnchor()
    toolbarFrame:SetPoint("BOTTOMLEFT", anchor, "BOTTOMLEFT", 28, 16)
    toolbarFrame:SetFrameLevel((anchor.GetFrameLevel and anchor:GetFrameLevel() or 1) + 50)
    toolbarFrame:Hide()

    local function AnchorWorldMapToolbar()
        if not toolbarFrame or not WorldMapFrame then
            return
        end
        local mapAnchor = GetWorldMapToolbarAnchor()
        toolbarFrame:ClearAllPoints()
        toolbarFrame:SetPoint("BOTTOMLEFT", mapAnchor, "BOTTOMLEFT", 28, 16)
        toolbarFrame:SetFrameLevel((mapAnchor.GetFrameLevel and mapAnchor:GetFrameLevel() or 1) + 50)
    end

    local ok1, guideBtn = pcall(CreateFrame, "Button", nil, toolbarFrame, "SharedButtonSmallTemplate")
    if not ok1 or not guideBtn then
        guideBtn = CreateFrame("Button", nil, toolbarFrame, "UIPanelButtonTemplate")
    end
    guideBtn:SetSize(124, 24)
    guideBtn:SetPoint("LEFT", toolbarFrame, "LEFT", 0, 0)
    guideBtn:SetText("稀有图鉴")
    guideBtn:SetScript("OnClick", function()
        local mapID = WorldMapFrame.GetMapID and WorldMapFrame:GetMapID() or nil
        ns:ToggleZoneGuide(mapID)
    end)
    toolbarFrame.guideBtn = guideBtn

    local ok2, pinToggleBtn = pcall(CreateFrame, "Button", nil, toolbarFrame, "SharedButtonSmallTemplate")
    if not ok2 or not pinToggleBtn then
        pinToggleBtn = CreateFrame("Button", nil, toolbarFrame, "UIPanelButtonTemplate")
    end
    pinToggleBtn:SetSize(88, 24)
    pinToggleBtn:SetPoint("LEFT", guideBtn, "RIGHT", 4, 0)
    pinToggleBtn:SetText("标点:开")
    pinToggleBtn:SetScript("OnClick", function()
        if ns.db then
            ns.db.worldMapPins = not ns.db.worldMapPins
            ns:RefreshWorldMapPins(true)
        end
    end)
    toolbarFrame.pinToggleBtn = pinToggleBtn

    -- 监视帧常驻 UIParent：工具条隐藏后 OnUpdate 会停，不能把刷新挂在工具条自己身上。
    local watchFrame = CreateFrame("Frame", nil, UIParent)
    local acc = 0
    watchFrame:SetScript("OnUpdate", function(_, elapsed)
        if not (WorldMapFrame and WorldMapFrame:IsShown()) then
            if toolbarFrame and toolbarFrame:IsShown() then
                toolbarFrame:Hide()
            end
            return
        end
        acc = acc + elapsed
        if acc >= 0.20 then
            acc = 0
            local mapID = WorldMapFrame.GetMapID and WorldMapFrame:GetMapID() or nil
            local changed = (mapID ~= lastRenderedMapID)
            ns:RefreshWorldMapPins(false)
            if changed and ns.IsRareCanvasVisible and ns:IsRareCanvasVisible() then
                ns:RefreshZoneGuide(mapID)
            end
        end
    end)

    WorldMapFrame:HookScript("OnShow", function()
        lastRenderedMapID = nil
        AnchorWorldMapToolbar()
        if toolbarFrame then
            toolbarFrame:Show()
        end
        ns:RefreshWorldMapPins(true)
    end)
    WorldMapFrame:HookScript("OnHide", function()
        if toolbarFrame then
            toolbarFrame:Hide()
        end
        HideAllPins()
    end)
    if hooksecurefunc and type(WorldMapFrame.OnMapChanged) == "function" then
        hooksecurefunc(WorldMapFrame, "OnMapChanged", function()
            lastRenderedMapID = nil
            AnchorWorldMapToolbar()
            ns:RefreshWorldMapPins(true)
            local mapID = WorldMapFrame.GetMapID and WorldMapFrame:GetMapID() or nil
            if ns.IsRareCanvasVisible and ns:IsRareCanvasVisible() then
                ns:RefreshZoneGuide(mapID)
            end
        end)
    end
end
