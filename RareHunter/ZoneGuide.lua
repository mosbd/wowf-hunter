local _, ns = ...

local guideFrame
local minimapBtn
local rowPool = {}
local currentFilter = "all" -- all | beast | level | danger | history | settings
local searchQuery = ""
local viewingMapID = nil
local scrollOffset = 0
local currentMaxOffset = 0
local isSyncingSlider = false
local isRefreshingSettings = false
local isResizingPanel = false

local MIN_PANEL_W, MAX_PANEL_W = 700, 1280
local MIN_PANEL_H, MAX_PANEL_H = 460, 960
local NAV_WIDTH = 196

local COMPASS_SHORT = { "↑北", "↗东北", "→东", "↘东南", "↓南", "↙西南", "←西", "↖西北" }

local function HasAtlas(atlasName)
    return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlasName) ~= nil
end

local function ApplySoftShadow(fontStr)
    if not fontStr then
        return
    end
    fontStr:SetShadowColor(0, 0, 0, 0.9)
    fontStr:SetShadowOffset(1, -1)
end

function ns:GetMapDisplayName(uiMapID)
    if not uiMapID then
        return GetRealZoneText() or "当前区域"
    end
    if C_Map and C_Map.GetMapInfo then
        local info = C_Map.GetMapInfo(uiMapID)
        if info and info.name and info.name ~= "" then
            return info.name
        end
    end
    return GetRealZoneText() or ("地图#" .. tostring(uiMapID))
end

local function GetLevelDifficultyHex(mobLvl)
    if not mobLvl or mobLvl <= 0 then
        return "a8a8b2"
    end
    local myLvl = UnitLevel("player") or 16
    local diff = mobLvl - myLvl
    if diff >= 5 then
        return "ff4d4d"
    elseif diff >= 3 then
        return "ff8c42"
    elseif diff >= -2 then
        return "ffd100"
    elseif diff >= -6 then
        return "5ce67e"
    else
        return "8e8e96"
    end
end

local function EstimateDistFromPlayer(uiMapID, targetX, targetY)
    if not (C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition) then
        return nil
    end
    local playerMapID = C_Map.GetBestMapForUnit("player")
    if not playerMapID or playerMapID ~= uiMapID then
        return nil
    end
    local pos = C_Map.GetPlayerMapPosition(playerMapID, "player")
    if not pos or not pos.GetXY then
        return nil
    end
    local px, py = pos:GetXY()
    if not px or not py or (px == 0 and py == 0) then
        return nil
    end
    local dx = (targetX / 100) - px
    local dy = py - (targetY / 100)

    local deg = math.deg(math.atan2(dx, dy))
    if deg < 0 then
        deg = deg + 360
    end
    local dirIdx = (math.floor((deg + 22.5) / 45) % 8) + 1
    local dirStr = COMPASS_SHORT[dirIdx] or ""

    if C_Map.GetMapWorldSize then
        local zw, zh = C_Map.GetMapWorldSize(uiMapID)
        if zw and zh and zw > 0 and zh > 0 then
            local yards = math.floor(math.sqrt((dx * zw) ^ 2 + (dy * zh) ^ 2) + 0.5)
            return string.format("%s %d码", dirStr, yards), yards
        end
    end
    return dirStr, nil
end

function ns:SetRareWaypoint(uiMapID, x, y, name, shareToParty, fromPeer)
    if not uiMapID or not x or not y then
        return false
    end

    local pinLink = nil
    if C_Map and C_Map.SetUserWaypoint and UiMapPoint then
        local ok, res = pcall(function()
            if C_Map.CanSetUserWaypointOnMap and not C_Map.CanSetUserWaypointOnMap(uiMapID) then
                return nil
            end
            local pt = UiMapPoint.CreateFromCoordinates(uiMapID, x / 100, y / 100)
            C_Map.SetUserWaypoint(pt)
            if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
                C_SuperTrack.SetSuperTrackedUserWaypoint(true)
            end
            return C_Map.GetUserWaypointHyperlink and C_Map.GetUserWaypointHyperlink() or nil
        end)
        if ok then
            pinLink = res
        end
    end

    PlaySound((SOUNDKIT and SOUNDKIT.UI_WORLDQUEST_MAP_SELECT) or 856, "Master")

    local mapName = self:GetMapDisplayName(uiMapID)
    if fromPeer then
        self:Print(string.format(
            "|cff66ffbb[队友路标]|r |cffffd100%s|r 标定了目标：|cffff8000<%s>|r @ %s (%.1f, %.1f) — 屏幕3D导航已激活！",
            fromPeer, tostring(name), mapName, x, y
        ))
    else
        self:Print(string.format(
            "已开启3D菱形导航：|cffff8000<%s>|r @ %s (%.1f, %.1f)%s",
            tostring(name), mapName, x, y,
            shareToParty and " |cff66ffbb[已同步给队友]|r" or ""
        ))
    end

    if shareToParty and not fromPeer then
        if self.BroadcastWaypointToPeers then
            self:BroadcastWaypointToPeers(uiMapID, x, y, name)
        end
        if IsInGroup() then
            local chatType = (LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE)) and "INSTANCE_CHAT" or "PARTY"
            local sendFn = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
            if sendFn then
                local linkSuffix = pinLink and (" " .. pinLink) or ""
                local msg = string.format("[RareHunter] 前往蹲守：<%s> @ %s (%.1f, %.1f)%s", tostring(name), mapName, x, y, linkSuffix)
                pcall(sendFn, msg, chatType)
            end
        end
    end
    return true
end

function ns:ShowRareEntryTooltip(owner, entry, coords, uiMapID)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    local effKind = self:GetEffectiveKind(entry) or entry.kind
    local seen = self:HasSeenMobName(entry.name)
    local titlePrefix = seen and "|cff5ce67e[已偶遇] |r" or ""
    if effKind == "danger" then
        GameTooltip:AddLine(titlePrefix .. "|cffff4d4d" .. entry.name .. " (高危巡逻)|r")
    else
        GameTooltip:AddLine(titlePrefix .. "|cffffd100" .. entry.name .. "|r")
    end

    local lvlStr = (entry.lvl and entry.lvl > 0)
        and ((entry.maxLvl and entry.maxLvl > entry.lvl) and (entry.lvl .. "-" .. entry.maxLvl .. "级") or (entry.lvl .. "级"))
        or "等级未知"
    local famInfo = (entry.fam and entry.fam > 0) and self.PET_FAMILIES_BY_ID[entry.fam] or nil
    if famInfo then
        local myLvl = UnitLevel("player") or 16
        local tameTag = (entry.lvl and entry.lvl > myLvl)
            and string.format("|cffff6644(差%d级可抓)|r", entry.lvl - myLvl)
            or "|cff5ce67e(可驯服野兽)|r"
        GameTooltip:AddLine(string.format("%s · %s %s", lvlStr, famInfo.name, tameTag), 0.92, 0.92, 0.95)
        GameTooltip:AddLine("专属技能：" .. famInfo.skill, 0.65, 0.85, 1.0)
        GameTooltip:AddLine("宠物食谱：" .. famInfo.diet, 0.75, 0.95, 0.75)
    else
        local kindLabel = (effKind == "danger") and "高危巡逻精英" or "稀有精英"
        GameTooltip:AddLine(lvlStr .. " · " .. kindLabel, 0.85, 0.85, 0.9)
    end

    if entry.note then
        GameTooltip:AddLine("备注：" .. entry.note, 1.0, 0.82, 0.0, true)
    end

    if coords and #coords > 0 then
        local cParts = {}
        for _, pt in ipairs(coords) do
            cParts[#cParts + 1] = string.format("(%.1f, %.1f)", pt[1], pt[2])
        end
        GameTooltip:AddLine("刷新坐标：" .. table.concat(cParts, "  "), 0.75, 0.75, 0.8)
    end

    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("左键：开启屏幕 3D 菱形导航", 0.4, 0.95, 0.6)
    GameTooltip:AddLine("Shift+左键：同步路标给队友并发送到小队", 0.6, 0.85, 1.0)
    GameTooltip:Show()
end

function ns:GetZoneSummaryCounts(uiMapID)
    local list = self:GetZoneRares(uiMapID) or {}
    local total, beasts, dangers, seenCount = 0, 0, 0, 0
    for _, item in ipairs(list) do
        local e = item.entry
        local effKind = self:GetEffectiveKind(e)
        if effKind then
            total = total + 1
            if e.fam and e.fam > 0 and effKind ~= "danger" then
                beasts = beasts + 1
            end
            if effKind == "danger" then
                dangers = dangers + 1
            end
            if self:HasSeenMobName(e.name) then
                seenCount = seenCount + 1
            end
        end
    end
    return total, beasts, dangers, seenCount
end

local function MatchesSearch(entry)
    if not searchQuery or searchQuery == "" then
        return true
    end
    local q = searchQuery
    if entry.name and entry.name:lower():find(q, 1, true) then
        return true
    end
    if entry.note and entry.note:lower():find(q, 1, true) then
        return true
    end
    local famInfo = (entry.fam and entry.fam > 0) and ns.PET_FAMILIES_BY_ID[entry.fam] or nil
    if famInfo then
        if famInfo.name:lower():find(q, 1, true) or famInfo.skill:lower():find(q, 1, true) then
            return true
        end
    end
    return false
end

local function MatchesHistorySearch(h)
    if not searchQuery or searchQuery == "" then
        return true
    end
    local q = searchQuery
    return (h.name and h.name:lower():find(q, 1, true))
        or (h.loc and h.loc:lower():find(q, 1, true))
        or (h.finder and h.finder:lower():find(q, 1, true))
        or (h.detail and h.detail:lower():find(q, 1, true))
end

local function MatchesFilter(entry, filterKey)
    local effKind = ns:GetEffectiveKind(entry)
    if not effKind then
        return false
    end
    if not MatchesSearch(entry) then
        return false
    end
    if filterKey == "beast" then
        return (entry.fam and entry.fam > 0) and effKind ~= "danger"
    elseif filterKey == "danger" then
        return effKind == "danger"
    elseif filterKey == "level" then
        local myLvl = UnitLevel("player") or 16
        local l = entry.lvl or 0
        return l > 0 and l >= (myLvl - 5) and l <= (myLvl + 4)
    end
    return true
end

local function GetLayoutMetrics()
    local fs = (ns.db and ns.db.fontSize) or 14
    fs = math.max(10, math.min(22, fs))
    local scale = fs / 12
    local autoW = math.max(820, math.floor(740 * scale))
    local autoH = math.max(540, math.floor(510 + (fs - 12) * 14))
    local panelW = (ns.db and ns.db.panelWidth) or autoW
    local panelH = (ns.db and ns.db.panelHeight) or autoH
    panelW = math.max(MIN_PANEL_W, math.min(MAX_PANEL_W, panelW))
    panelH = math.max(MIN_PANEL_H, math.min(MAX_PANEL_H, panelH))
    local rowH = fs + 16
    return fs, scale, panelW, panelH, rowH
end

local function SaveGuideAnchor(frame)
    if not frame or not ns.db then
        return
    end
    local pt, _, rpt, x, y = frame:GetPoint(1)
    if pt and rpt then
        ns.db.guidePoint = pt
        ns.db.guideRelPoint = rpt
        ns.db.guideX = math.floor((x or 0) + 0.5)
        ns.db.guideY = math.floor((y or 0) + 0.5)
    end
end

local function SetScrollOffset(newOffset)
    local clamped = math.max(0, math.min(math.floor((newOffset or 0) + 0.5), currentMaxOffset))
    if clamped ~= scrollOffset then
        scrollOffset = clamped
        ns:RefreshZoneGuide()
    elseif guideFrame and guideFrame.scrollBar and not isSyncingSlider then
        isSyncingSlider = true
        guideFrame.scrollBar:SetValue(scrollOffset)
        isSyncingSlider = false
    end
end

local function HandleMouseWheel(_, delta)
    if currentFilter == "settings" then
        return
    end
    SetScrollOffset(scrollOffset - (delta * 3))
end

local function CreateNativeRedButton(parent, width, height, text)
    local ok, btn = pcall(CreateFrame, "Button", nil, parent, "SharedButtonSmallTemplate")
    if not ok or not btn then
        btn = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    end
    if text then
        btn:SetText(text)
    end
    local fsObj = btn.GetFontString and btn:GetFontString() or btn.Text
    local textW = (fsObj and fsObj.GetStringWidth and fsObj:GetStringWidth()) or 0
    btn:SetSize(math.max(width, math.ceil(textW + 28)), height or 22)
    return btn
end

local CATEGORY_TITLES = {
    all      = "全部稀有",
    beast    = "可抓野兽",
    level    = "适级推荐",
    danger   = "高危预警",
    history  = "狩猎纪念册",
    settings = "插件设置",
}

function ns:RefreshZoneGuide(overrideMapID)
    if not guideFrame or not guideFrame:IsShown() then
        return
    end

    local fs, _, panelW, panelH, rowH = GetLayoutMetrics()
    if isResizingPanel then
        panelW = math.max(MIN_PANEL_W, math.min(MAX_PANEL_W, math.floor((guideFrame:GetWidth() or panelW) + 0.5)))
        panelH = math.max(MIN_PANEL_H, math.min(MAX_PANEL_H, math.floor((guideFrame:GetHeight() or panelH) + 0.5)))
    else
        guideFrame:SetSize(panelW, panelH)
    end

    local playerMapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") or nil
    if overrideMapID and overrideMapID ~= viewingMapID then
        scrollOffset = 0
    end
    local mapID = overrideMapID or viewingMapID or playerMapID
    viewingMapID = mapID

    local mapName = self:GetMapDisplayName(mapID)
    local total, beasts, dangers, seenCount = self:GetZoneSummaryCounts(mapID)
    local histCount = (self.db and self.db.history) and #self.db.history or 0

    guideFrame.windowTitle:SetText("RareHunter 稀有图鉴")

    -- 更新左侧分类按钮选中态与计数
    local navCounts = {
        all = total,
        beast = beasts,
        danger = dangers,
        history = histCount,
    }
    for _, btn in ipairs(guideFrame.navBtns or {}) do
        local isSel = (btn.key == currentFilter)
        btn.isSelected = isSel
        if isSel then
            btn.label:SetTextColor(1.0, 1.0, 1.0)
            btn.countText:SetTextColor(1.0, 1.0, 1.0)
            btn.activeTex:Show()
            btn.hoverTex:Hide()
        else
            btn.label:SetTextColor(1.0, 0.82, 0.0)
            btn.countText:SetTextColor(0.62, 0.62, 0.68)
            btn.activeTex:Hide()
        end
        local cnt = navCounts[btn.key]
        btn.countText:SetText(cnt ~= nil and tostring(cnt) or "")
    end

    local isSettings = (currentFilter == "settings")
    local isHistory = (currentFilter == "history")

    -- 顶部搜索框与右侧功能按钮显隐切换
    if isSettings then
        guideFrame.searchBox:Hide()
        guideFrame.backBtn:Hide()
        guideFrame.headerActionBtn:SetText("默认设置")
        guideFrame.headerActionBtn:Show()
        guideFrame.sectionTitle:SetText("控制与界面")
        guideFrame.sectionSub:SetText("")
    else
        guideFrame.searchBox:Show()
        if playerMapID and mapID ~= playerMapID and not isHistory then
            guideFrame.backBtn:Show()
        else
            guideFrame.backBtn:Hide()
        end
        if isHistory then
            guideFrame.sectionTitle:SetText("狩猎纪念册")
            guideFrame.sectionSub:SetText(string.format("累计记录 %d 次偶遇", histCount))
            if histCount > 0 then
                guideFrame.headerActionBtn:SetText("清空记录")
                guideFrame.headerActionBtn:Show()
            else
                guideFrame.headerActionBtn:Hide()
            end
        else
            guideFrame.sectionTitle:SetText(string.format("%s · %s", mapName, CATEGORY_TITLES[currentFilter] or "稀有图鉴"))
            guideFrame.sectionSub:SetText(string.format("已偶遇 %d / %d", seenCount, total))
            guideFrame.headerActionBtn:Hide()
        end
    end

    -- 切换右侧内容画布：设置页 vs 虚拟列表页
    if isSettings then
        guideFrame.listPane:Hide()
        guideFrame.settingsPane:Show()

        isRefreshingSettings = true
        for _, row in ipairs(guideFrame.settingChecks or {}) do
            local checked = not not (self.db and self.db[row.dbKey])
            row.cb:SetChecked(checked)
            if row.statusText then
                if row.dbKey == "minimapRadar" and self.GetRadarStatusText then
                    row.statusText:SetText(self:GetRadarStatusText())
                elseif row.dbKey == "partyAnnounce" and self.GetSyncStatusText then
                    row.statusText:SetText(self:GetSyncStatusText())
                end
            end
        end
        if guideFrame.fontSliderControl then
            guideFrame.fontSliderControl:SetControlValue((self.db and self.db.fontSize) or 14)
        end
        if guideFrame.bannerSliderControl then
            local pct = math.floor(((self.db and self.db.bannerScale) or 1.0) * 100 + 0.5)
            guideFrame.bannerSliderControl:SetControlValue(pct)
        end
        isRefreshingSettings = false

        guideFrame.footerText:SetText("提示：拖拽右下角可自由调整窗口尺寸  ·  双机插件已支持自动握手同步")
        return
    end

    guideFrame.settingsPane:Hide()
    guideFrame.listPane:Show()

    local items = {}
    if isHistory then
        for idx, h in ipairs((self.db and self.db.history) or {}) do
            if MatchesHistorySearch(h) then
                items[#items + 1] = { isHistory = true, histIdx = idx, hist = h }
            end
        end
    else
        local rawList = self:GetZoneRares(mapID) or {}
        for _, item in ipairs(rawList) do
            if MatchesFilter(item.entry, currentFilter) then
                items[#items + 1] = item
            end
        end
    end

    local listPaneH = panelH - 110 - 50
    local visibleRows = math.max(4, math.floor(listPaneH / rowH))
    currentMaxOffset = math.max(0, #items - visibleRows)
    if scrollOffset > currentMaxOffset then
        scrollOffset = currentMaxOffset
    end

    -- 同步右侧极简细滚动条（单页足够时自动隐藏）
    local listContainer = guideFrame.listContainer
    if guideFrame.scrollBar then
        isSyncingSlider = true
        guideFrame.scrollBar:SetMinMaxValues(0, currentMaxOffset)
        guideFrame.scrollBar:SetValue(scrollOffset)
        isSyncingSlider = false

        listContainer:ClearAllPoints()
        listContainer:SetPoint("TOPLEFT", guideFrame.listPane, "TOPLEFT", 0, 0)
        if currentMaxOffset > 0 then
            listContainer:SetPoint("BOTTOMRIGHT", guideFrame.listPane, "BOTTOMRIGHT", -20, 0)
            guideFrame.scrollBar:Show()
            guideFrame.scrollUpBtn:Show()
            guideFrame.scrollDownBtn:Show()
            guideFrame.scrollUpBtn:SetAlpha(scrollOffset > 0 and 0.95 or 0.3)
            guideFrame.scrollDownBtn:SetAlpha(scrollOffset < currentMaxOffset and 0.95 or 0.3)
        else
            listContainer:SetPoint("BOTTOMRIGHT", guideFrame.listPane, "BOTTOMRIGHT", -2, 0)
            guideFrame.scrollBar:Hide()
            guideFrame.scrollUpBtn:Hide()
            guideFrame.scrollDownBtn:Hide()
        end
    end

    for _, r in ipairs(rowPool) do
        r:Hide()
    end

    guideFrame.emptyText:SetFont(STANDARD_TEXT_FONT, math.min(15, fs), "")
    if #items == 0 then
        if searchQuery ~= "" then
            guideFrame.emptyText:SetText("未找到匹配“" .. searchQuery .. "”的目标")
        elseif isHistory then
            guideFrame.emptyText:SetText("狩猎纪念册暂无记录，去野外偶遇第一只稀有吧")
        else
            guideFrame.emptyText:SetText(total == 0 and "当前区域暂无野外稀有数据" or "当前分类下暂无匹配目标")
        end
        guideFrame.emptyText:Show()
    else
        guideFrame.emptyText:Hide()
    end

    local contentW = math.max(420, panelW - NAV_WIDTH - (currentMaxOffset > 0 and 68 or 50))
    local leftColW = isHistory
        and math.floor(math.min(contentW * 0.28, math.max(135, 8.2 * fs + 24)))
        or math.floor(math.min(contentW * 0.33, math.max(155, 9.6 * fs + 28)))
    local rightColW = isHistory
        and math.floor(math.min(contentW * 0.35, math.max(155, 10.2 * fs + 28)))
        or math.floor(math.min(contentW * 0.24, math.max(105, 7.2 * fs + 22)))

    for slot = 1, visibleRows do
        local dataIdx = scrollOffset + slot
        local item = items[dataIdx]
        if not item then
            break
        end

        local row = rowPool[slot]
        if not row then
            row = CreateFrame("Button", nil, listContainer)
            row:RegisterForClicks("LeftButtonUp")
            row:EnableMouseWheel(true)
            row:SetScript("OnMouseWheel", HandleMouseWheel)

            local bg = row:CreateTexture(nil, "BACKGROUND")
            bg:SetAllPoints(row)
            row.bg = bg

            local hl = row:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints(row)
            hl:SetColorTexture(1.0, 0.92, 0.65, 0.08)

            local checkTex = row:CreateTexture(nil, "ARTWORK")
            checkTex:SetSize(14, 14)
            checkTex:SetPoint("LEFT", row, "LEFT", 8, 0)
            if HasAtlas("checkmark-minimal") then
                checkTex:SetAtlas("checkmark-minimal", false)
            else
                checkTex:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
            end
            row.checkTex = checkTex

            local leftTxt = row:CreateFontString(nil, "OVERLAY")
            leftTxt:SetJustifyH("LEFT")
            leftTxt:SetWordWrap(false)
            ApplySoftShadow(leftTxt)
            row.leftTxt = leftTxt

            local rightTxt = row:CreateFontString(nil, "OVERLAY")
            rightTxt:SetPoint("RIGHT", row, "RIGHT", -10, 0)
            rightTxt:SetJustifyH("RIGHT")
            rightTxt:SetWordWrap(false)
            ApplySoftShadow(rightTxt)
            row.rightTxt = rightTxt

            local midTxt = row:CreateFontString(nil, "OVERLAY")
            midTxt:SetPoint("LEFT", leftTxt, "RIGHT", 12, 0)
            midTxt:SetPoint("RIGHT", rightTxt, "LEFT", -12, 0)
            midTxt:SetJustifyH("LEFT")
            midTxt:SetWordWrap(false)
            ApplySoftShadow(midTxt)
            row.midTxt = midTxt

            row:SetScript("OnEnter", function(self)
                if self.entry then
                    ns:ShowRareEntryTooltip(self, self.entry, self.coords, self.uiMapID)
                elseif self.histItem then
                    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                    GameTooltip:AddLine("|cffffd100" .. tostring(self.histItem.name or "?") .. "|r")
                    GameTooltip:AddLine("详情：" .. tostring(self.histItem.detail or ""), 0.9, 0.9, 0.92)
                    GameTooltip:AddLine("位置：" .. tostring(self.histItem.loc or ""), 1.0, 0.82, 0.0)
                    GameTooltip:AddLine("发现：" .. tostring(ns.ShortPlayerName(self.histItem.finder) or "") .. "  (" .. tostring(self.histItem.time or "") .. ")", 0.72, 0.92, 0.8)
                    GameTooltip:Show()
                end
            end)
            row:SetScript("OnLeave", function()
                GameTooltip:Hide()
            end)
            row:SetScript("OnClick", function(self)
                if self.coords and self.coords[1] and self.entry then
                    ns:SetRareWaypoint(self.uiMapID, self.coords[1][1], self.coords[1][2], self.entry.name, IsShiftKeyDown(), nil)
                end
            end)
            rowPool[slot] = row
        end

        row:SetHeight(rowH - 1)
        row.leftTxt:SetFont(STANDARD_TEXT_FONT, fs, "")
        row.leftTxt:SetWidth(leftColW)
        row.midTxt:SetFont(STANDARD_TEXT_FONT, math.max(11, fs - 1), "")
        row.rightTxt:SetFont(STANDARD_TEXT_FONT, math.max(11, fs - 1), "")
        row.rightTxt:SetWidth(rightColW)

        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", listContainer, "TOPLEFT", 0, -((slot - 1) * rowH))
        row:SetPoint("TOPRIGHT", listContainer, "TOPRIGHT", 0, -((slot - 1) * rowH))

        if item.isHistory then
            local h = item.hist
            local shortFinder = ns.ShortPlayerName and ns.ShortPlayerName(h.finder) or (h.finder or "")
            row.entry = nil
            row.coords = nil
            row.histItem = h
            row.checkTex:Hide()
            row.leftTxt:ClearAllPoints()
            row.leftTxt:SetPoint("LEFT", row, "LEFT", 10, 0)

            row.bg:SetColorTexture(1, 1, 1, (dataIdx % 2 == 0) and 0.025 or 0.0)
            row.leftTxt:SetText(string.format("|cff8e8e96%d.|r  |cffffd100%s|r", item.histIdx, h.name or "?"))
            row.midTxt:SetText(string.format("|cffb8b8c0%s  ·  %s|r", h.detail or "", h.loc or ""))
            row.rightTxt:SetText(string.format("|cffe8e8ec%s|r  |cff8e8e96%s|r", shortFinder, h.time or ""))
        else
            local e = item.entry
            local effKind = self:GetEffectiveKind(e) or e.kind
            local pt = item.coords and item.coords[1]
            row.entry = e
            row.coords = item.coords
            row.histItem = nil
            row.uiMapID = mapID

            row.leftTxt:ClearAllPoints()
            row.leftTxt:SetPoint("LEFT", row, "LEFT", 28, 0)
            if self:HasSeenMobName(e.name) then
                row.checkTex:Show()
            else
                row.checkTex:Hide()
            end

            if effKind == "danger" then
                row.bg:SetColorTexture(0.45, 0.08, 0.08, (dataIdx % 2 == 0) and 0.22 or 0.14)
            else
                row.bg:SetColorTexture(1, 1, 1, (dataIdx % 2 == 0) and 0.025 or 0.0)
            end

            local lvlHex = GetLevelDifficultyHex(e.lvl)
            local lvlTag = (e.lvl and e.lvl > 0) and string.format("|cff%s%2d级|r  ", lvlHex, e.lvl) or "|cff8e8e96??级|r  "
            local nameHex = (effKind == "danger") and "ff5555" or ((e.fam and e.fam > 0) and "ffd100" or "f0e6d2")
            row.leftTxt:SetText(lvlTag .. "|cff" .. nameHex .. e.name .. "|r")

            local famInfo = (e.fam and e.fam > 0) and self.PET_FAMILIES_BY_ID[e.fam] or nil
            if effKind == "danger" then
                row.midTxt:SetText("|cffd88888" .. (e.note or "越级巡逻精英") .. "|r")
            elseif famInfo then
                local shortSkill = strtrim(famInfo.skill:match("^([^%(]+)") or famInfo.skill)
                row.midTxt:SetText(string.format("|cffe6cfa0%s|r |cffa8a8b2· %s|r", famInfo.name, shortSkill))
            else
                row.midTxt:SetText("|cffa8a8b2" .. (e.note or "野外稀有") .. "|r")
            end

            if pt then
                local distStr = EstimateDistFromPlayer(mapID, pt[1], pt[2])
                if distStr then
                    row.rightTxt:SetText("|cffffd100" .. distStr .. "|r")
                else
                    row.rightTxt:SetText(string.format("|cffc8c8d0%.1f, %.1f|r", pt[1], pt[2]))
                end
            else
                row.rightTxt:SetText("|cff77777f未知|r")
            end
        end

        row:Show()
    end

    local pageStr = (#items > visibleRows)
        and string.format("显示 %d–%d / %d    ·    ", scrollOffset + 1, math.min(#items, scrollOffset + visibleRows), #items)
        or ""
    guideFrame.footerText:SetText(pageStr .. "左键目标开启 3D 导航    ·    Shift+左键双人同步路标")
end

-- 创建原版【设置选项】同款深色内凹勾选框行
local function CreateSettingsCheckRow(parent, yOffset, labelText, descText, dbKey, onToggle)
    local row = CreateFrame("Button", nil, parent)
    row:SetHeight(30)
    row:SetPoint("TOPLEFT", parent, "TOPLEFT", 6, yOffset)
    row:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -12, yOffset)

    local hover = row:CreateTexture(nil, "BACKGROUND")
    hover:SetAllPoints(row)
    hover:SetColorTexture(1, 1, 1, 0.06)
    hover:Hide()
    row.hover = hover

    local label = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    label:SetPoint("LEFT", row, "LEFT", 18, 0)
    label:SetWidth(210)
    label:SetJustifyH("LEFT")
    label:SetText(labelText)
    ApplySoftShadow(label)

    local cb = CreateFrame("CheckButton", nil, row)
    cb:SetSize(26, 25)
    cb:SetPoint("LEFT", row, "LEFT", 242, 0)
    if HasAtlas("checkbox-minimal") and HasAtlas("checkmark-minimal") then
        local norm = cb:CreateTexture(nil, "BACKGROUND")
        norm:SetAllPoints(cb)
        norm:SetAtlas("checkbox-minimal", false)
        cb:SetNormalTexture(norm)

        local pushed = cb:CreateTexture(nil, "BACKGROUND")
        pushed:SetAllPoints(cb)
        pushed:SetAtlas("checkbox-minimal", false)
        pushed:SetAlpha(0.8)
        cb:SetPushedTexture(pushed)

        local chk = cb:CreateTexture(nil, "ARTWORK")
        chk:SetAllPoints(cb)
        chk:SetAtlas("checkmark-minimal", false)
        cb:SetCheckedTexture(chk)

        local hl = cb:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints(cb)
        hl:SetAtlas("checkbox-minimal", false)
        hl:SetBlendMode("ADD")
        hl:SetAlpha(0.35)
        cb:SetHighlightTexture(hl)
    else
        cb:SetNormalTexture("Interface\\Buttons\\UI-CheckBox-Up")
        cb:SetPushedTexture("Interface\\Buttons\\UI-CheckBox-Down")
        cb:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight", "ADD")
        cb:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
    end

    local statusText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    statusText:SetPoint("LEFT", cb, "RIGHT", 12, 0)
    statusText:SetTextColor(0.68, 0.68, 0.74)
    ApplySoftShadow(statusText)
    row.statusText = statusText

    local function ToggleValue()
        if not ns.db then
            return
        end
        ns.db[dbKey] = not ns.db[dbKey]
        cb:SetChecked(ns.db[dbKey])
        PlaySound(ns.db[dbKey] and 856 or 857, "Master")
        if onToggle then
            onToggle()
        end
        ns:RefreshZoneGuide()
    end

    local function ShowTip(owner)
        hover:Show()
        GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
        GameTooltip:AddLine(labelText, 1, 0.82, 0)
        GameTooltip:AddLine(descText, 0.88, 0.88, 0.92, true)
        GameTooltip:Show()
    end
    local function HideTip()
        hover:Hide()
        GameTooltip:Hide()
    end

    row:SetScript("OnEnter", ShowTip)
    row:SetScript("OnLeave", HideTip)
    row:SetScript("OnClick", ToggleValue)
    cb:SetScript("OnEnter", function() ShowTip(row) end)
    cb:SetScript("OnLeave", HideTip)
    cb:SetScript("OnClick", function()
        if not isRefreshingSettings then
            ToggleValue()
        end
    end)

    row.cb = cb
    row.dbKey = dbKey
    return row
end

-- 创建原版【设置选项】同款 `< ——◆—— > 数值` 步进滑条行
local function CreateSettingsSliderRow(parent, yOffset, labelText, descText, minVal, maxVal, stepVal, formatFn, onChangeFn)
    local row = CreateFrame("Frame", nil, parent)
    row:SetHeight(34)
    row:SetPoint("TOPLEFT", parent, "TOPLEFT", 6, yOffset)
    row:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -12, yOffset)
    row:EnableMouse(true)

    local hover = row:CreateTexture(nil, "BACKGROUND")
    hover:SetAllPoints(row)
    hover:SetColorTexture(1, 1, 1, 0.06)
    hover:Hide()

    local label = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    label:SetPoint("LEFT", row, "LEFT", 18, 0)
    label:SetWidth(210)
    label:SetJustifyH("LEFT")
    label:SetText(labelText)
    ApplySoftShadow(label)

    row:SetScript("OnEnter", function(self)
        hover:Show()
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(labelText, 1, 0.82, 0)
        GameTooltip:AddLine(descText, 0.88, 0.88, 0.92, true)
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function()
        hover:Hide()
        GameTooltip:Hide()
    end)

    -- 优先使用客户端原生 MinimalSliderWithSteppersTemplate
    local steps = math.max(1, math.floor((maxVal - minVal) / stepVal + 0.5))
    local ok, nativeStepper = pcall(function()
        if not MinimalSliderWithSteppersMixin then
            error("no mixin")
        end
        local s = CreateFrame("Frame", nil, row, "MinimalSliderWithSteppersTemplate")
        s:SetWidth(250)
        s:SetPoint("LEFT", row, "LEFT", 242, 0)
        local formatters = {}
        formatters[MinimalSliderWithSteppersMixin.Label.Right] = formatFn
        s:Init(minVal, minVal, maxVal, steps, formatters)
        s:RegisterCallback(MinimalSliderWithSteppersMixin.Event.OnValueChanged, function(_, value)
            if not isRefreshingSettings then
                local snapped = math.floor((value - minVal) / stepVal + 0.5) * stepVal + minVal
                snapped = math.max(minVal, math.min(maxVal, snapped))
                onChangeFn(snapped)
            end
        end, s)
        return s
    end)

    if ok and nativeStepper then
        function row:SetControlValue(v)
            nativeStepper:SetValue(v)
        end
        return row
    end

    -- 兜底极简步进滑块 `< ——◆—— > 14`
    local backStep = CreateFrame("Button", nil, row)
    backStep:SetSize(16, 16)
    backStep:SetPoint("LEFT", row, "LEFT", 242, 0)
    local backTxt = backStep:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    backTxt:SetPoint("CENTER")
    backTxt:SetText("<")

    local slider = CreateFrame("Slider", nil, row)
    slider:SetOrientation("HORIZONTAL")
    slider:SetSize(190, 12)
    slider:SetPoint("LEFT", backStep, "RIGHT", 6, 0)
    slider:SetMinMaxValues(minVal, maxVal)
    slider:SetValueStep(stepVal)
    slider:SetObeyStepOnDrag(true)

    local sTrack = slider:CreateTexture(nil, "BACKGROUND")
    sTrack:SetHeight(4)
    sTrack:SetPoint("LEFT", slider, "LEFT", 0, 0)
    sTrack:SetPoint("RIGHT", slider, "RIGHT", 0, 0)
    sTrack:SetColorTexture(0.22, 0.22, 0.25, 0.9)

    local sThumb = slider:CreateTexture(nil, "ARTWORK")
    sThumb:SetSize(14, 14)
    sThumb:SetTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
    slider:SetThumbTexture(sThumb)

    local fwdStep = CreateFrame("Button", nil, row)
    fwdStep:SetSize(16, 16)
    fwdStep:SetPoint("LEFT", slider, "RIGHT", 6, 0)
    local fwdTxt = fwdStep:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    fwdTxt:SetPoint("CENTER")
    fwdTxt:SetText(">")

    local valLabel = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    valLabel:SetPoint("LEFT", fwdStep, "RIGHT", 8, 0)
    valLabel:SetTextColor(1.0, 0.82, 0.0)

    slider:SetScript("OnValueChanged", function(_, value)
        local snapped = math.floor((value - minVal) / stepVal + 0.5) * stepVal + minVal
        snapped = math.max(minVal, math.min(maxVal, snapped))
        valLabel:SetText(formatFn(snapped))
        if not isRefreshingSettings then
            onChangeFn(snapped)
        end
    end)
    backStep:SetScript("OnClick", function() slider:SetValue(math.max(minVal, slider:GetValue() - stepVal)) end)
    fwdStep:SetScript("OnClick", function() slider:SetValue(math.min(maxVal, slider:GetValue() + stepVal)) end)

    function row:SetControlValue(v)
        slider:SetValue(v)
        valLabel:SetText(formatFn(v))
    end
    return row
end

local function EnsureGuideFrame()
    if guideFrame then
        return guideFrame
    end

    local _, _, initW, initH = GetLayoutMetrics()
    guideFrame = CreateFrame("Frame", "RareHunterZoneGuideFrame", UIParent)
    guideFrame:SetSize(initW, initH)
    if ns.db and ns.db.guidePoint and ns.db.guideRelPoint then
        guideFrame:SetPoint(ns.db.guidePoint, UIParent, ns.db.guideRelPoint, ns.db.guideX or 0, ns.db.guideY or 20)
    else
        guideFrame:SetPoint("CENTER", UIParent, "CENTER", 0, 20)
    end
    guideFrame:SetFrameStrata("HIGH")
    guideFrame:SetToplevel(true)
    guideFrame:SetClampedToScreen(true)
    if guideFrame.SetClampRectInsets then
        guideFrame:SetClampRectInsets(0, 0, 0, 0)
    end
    guideFrame:SetMovable(true)
    guideFrame:SetResizable(true)
    if guideFrame.SetResizeBounds then
        guideFrame:SetResizeBounds(MIN_PANEL_W, MIN_PANEL_H, MAX_PANEL_W, MAX_PANEL_H)
    elseif guideFrame.SetMinResize then
        guideFrame:SetMinResize(MIN_PANEL_W, MIN_PANEL_H)
    end
    guideFrame:EnableMouse(true)
    guideFrame:EnableMouseWheel(true)
    guideFrame:SetScript("OnMouseWheel", HandleMouseWheel)
    guideFrame:RegisterForDrag("LeftButton")
    guideFrame:SetScript("OnDragStart", guideFrame.StartMoving)
    guideFrame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SaveGuideAnchor(self)
    end)
    guideFrame:SetScript("OnSizeChanged", function()
        if isResizingPanel then
            ns:RefreshZoneGuide()
        end
    end)
    guideFrame:HookScript("OnShow", function()
        PlaySound((SOUNDKIT and SOUNDKIT.IG_CHARACTER_INFO_OPEN) or 839, "Master")
    end)
    guideFrame:HookScript("OnHide", function()
        PlaySound((SOUNDKIT and SOUNDKIT.IG_CHARACTER_INFO_CLOSE) or 840, "Master")
    end)

    -- 1. 原生【设置选项】半透明烟熏暗底 + 无头像平顶金属外框
    local headerBarBg = guideFrame:CreateTexture(nil, "BACKGROUND")
    headerBarBg:SetPoint("TOPLEFT", guideFrame, "TOPLEFT", 4, -3)
    headerBarBg:SetPoint("BOTTOMRIGHT", guideFrame, "TOPRIGHT", -3, -23)
    headerBarBg:SetColorTexture(0.06, 0.06, 0.07, 0.96)

    local mainBg = guideFrame:CreateTexture(nil, "BACKGROUND")
    mainBg:SetPoint("TOPLEFT", guideFrame, "TOPLEFT", 5, -23)
    mainBg:SetPoint("BOTTOMRIGHT", guideFrame, "BOTTOMRIGHT", -3, 4)
    mainBg:SetColorTexture(0.09, 0.09, 0.10, 0.90)

    local okNS, nineSlice = pcall(CreateFrame, "Frame", nil, guideFrame, "NineSlicePanelTemplate")
    if okNS and nineSlice and NineSliceUtil and NineSliceUtil.GetLayout and NineSliceUtil.ApplyLayout then
        local layout = NineSliceUtil.GetLayout("ButtonFrameTemplateNoPortrait") or NineSliceUtil.GetLayout("Dialog")
        if layout then
            NineSliceUtil.ApplyLayout(nineSlice, layout)
        end
    end

    local windowTitle = guideFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    windowTitle:SetPoint("TOP", guideFrame, "TOP", 0, -5)
    ApplySoftShadow(windowTitle)
    guideFrame.windowTitle = windowTitle

    local okClose, topCloseBtn = pcall(CreateFrame, "Button", nil, guideFrame, "UIPanelCloseButtonDefaultAnchors")
    if not okClose or not topCloseBtn then
        topCloseBtn = CreateFrame("Button", nil, guideFrame, "UIPanelCloseButton")
        topCloseBtn:SetPoint("TOPRIGHT", guideFrame, "TOPRIGHT", -2, -2)
    end

    tinsert(UISpecialFrames, "RareHunterZoneGuideFrame")

    -- 2. 顶栏右侧原生搜索框 + 跨图返回按钮
    local okSearch, searchBox = pcall(CreateFrame, "EditBox", "RareHunterGuideSearchBox", guideFrame, "SearchBoxTemplate")
    if not okSearch or not searchBox then
        searchBox = CreateFrame("EditBox", "RareHunterGuideSearchBox", guideFrame, "InputBoxTemplate")
    end
    searchBox:SetSize(250, 22)
    searchBox:SetPoint("TOPRIGHT", guideFrame, "TOPRIGHT", -22, -32)
    searchBox:SetAutoFocus(false)
    if searchBox.Instructions then
        searchBox.Instructions:SetText("搜索")
    end
    searchBox:SetScript("OnTextChanged", function(self)
        if SearchBoxTemplate_OnTextChanged then
            pcall(SearchBoxTemplate_OnTextChanged, self)
        end
        local txt = strtrim(self:GetText() or ""):lower()
        if txt ~= searchQuery then
            searchQuery = txt
            scrollOffset = 0
            ns:RefreshZoneGuide()
        end
    end)
    searchBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)
    guideFrame.searchBox = searchBox

    local backBtn = CreateNativeRedButton(guideFrame, 96, 22, "回当前图")
    backBtn:SetPoint("RIGHT", searchBox, "LEFT", -10, 0)
    backBtn:SetScript("OnClick", function()
        scrollOffset = 0
        viewingMapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") or nil
        ns:RefreshZoneGuide(viewingMapID)
    end)
    guideFrame.backBtn = backBtn

    -- 主内框边线（对齐原生 SettingsPanel 的双栏上沿与下沿）
    local topDivider = guideFrame:CreateTexture(nil, "BORDER")
    topDivider:SetHeight(1)
    topDivider:SetPoint("TOPLEFT", guideFrame, "TOPLEFT", 16, -62)
    topDivider:SetPoint("TOPRIGHT", guideFrame, "TOPRIGHT", -16, -62)
    topDivider:SetColorTexture(0.32, 0.28, 0.20, 0.55)

    local bottomDivider = guideFrame:CreateTexture(nil, "BORDER")
    bottomDivider:SetHeight(1)
    bottomDivider:SetPoint("BOTTOMLEFT", guideFrame, "BOTTOMLEFT", 16, 44)
    bottomDivider:SetPoint("BOTTOMRIGHT", guideFrame, "BOTTOMRIGHT", -16, 44)
    bottomDivider:SetColorTexture(0.32, 0.28, 0.20, 0.55)

    -- 3. 左侧分类导航栏（与【设置选项】左栏完全同构）
    local navPane = CreateFrame("Frame", nil, guideFrame)
    navPane:SetWidth(NAV_WIDTH)
    navPane:SetPoint("TOPLEFT", guideFrame, "TOPLEFT", 16, -63)
    navPane:SetPoint("BOTTOMLEFT", guideFrame, "BOTTOMLEFT", 16, 45)
    guideFrame.navPane = navPane

    local navBg = navPane:CreateTexture(nil, "BACKGROUND")
    navBg:SetAllPoints(navPane)
    navBg:SetColorTexture(0.05, 0.05, 0.06, 0.45)

    local navRightBorder = navPane:CreateTexture(nil, "BORDER")
    navRightBorder:SetWidth(1)
    navRightBorder:SetPoint("TOPRIGHT", navPane, "TOPRIGHT", 0, 0)
    navRightBorder:SetPoint("BOTTOMRIGHT", navPane, "BOTTOMRIGHT", 0, 0)
    navRightBorder:SetColorTexture(0.32, 0.28, 0.20, 0.65)

    local navCursorY = -8
    local function AddNavGroupHeader(title, headerIdx)
        local hdr = CreateFrame("Frame", nil, navPane)
        hdr:SetHeight(28)
        hdr:SetPoint("TOPLEFT", navPane, "TOPLEFT", 6, navCursorY)
        hdr:SetPoint("TOPRIGHT", navPane, "TOPRIGHT", -7, navCursorY)

        local hBg = hdr:CreateTexture(nil, "BACKGROUND")
        local atlasName = "Options_CategoryHeader_" .. tostring(headerIdx or 1)
        if HasAtlas(atlasName) then
            hBg:SetAllPoints(hdr)
            hBg:SetAtlas(atlasName, false)
        else
            hBg:SetAllPoints(hdr)
            hBg:SetColorTexture(0.22, 0.17, 0.10, 0.72)
            local hLine = hdr:CreateTexture(nil, "BORDER")
            hLine:SetHeight(1)
            hLine:SetPoint("BOTTOMLEFT", hdr, "BOTTOMLEFT", 0, 0)
            hLine:SetPoint("BOTTOMRIGHT", hdr, "BOTTOMRIGHT", 0, 0)
            hLine:SetColorTexture(0.45, 0.36, 0.22, 0.6)
        end

        local lbl = hdr:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        lbl:SetPoint("LEFT", hdr, "LEFT", 12, 0)
        lbl:SetText(title)
        ApplySoftShadow(lbl)
        navCursorY = navCursorY - 32
    end

    guideFrame.navBtns = {}
    local function AddNavCategoryButton(key, title)
        local btn = CreateFrame("Button", nil, navPane)
        btn:SetHeight(24)
        btn:SetPoint("TOPLEFT", navPane, "TOPLEFT", 8, navCursorY)
        btn:SetPoint("TOPRIGHT", navPane, "TOPRIGHT", -9, navCursorY)
        btn.key = key

        local activeTex = btn:CreateTexture(nil, "BACKGROUND")
        activeTex:SetAllPoints(btn)
        if HasAtlas("Options_List_Active") then
            activeTex:SetAtlas("Options_List_Active", false)
        else
            activeTex:SetColorTexture(0.55, 0.44, 0.14, 0.45)
        end
        activeTex:Hide()
        btn.activeTex = activeTex

        local hoverTex = btn:CreateTexture(nil, "BACKGROUND")
        hoverTex:SetAllPoints(btn)
        if HasAtlas("Options_List_Hover") then
            hoverTex:SetAtlas("Options_List_Hover", false)
        else
            hoverTex:SetColorTexture(1.0, 0.85, 0.35, 0.14)
        end
        hoverTex:Hide()
        btn.hoverTex = hoverTex

        local lbl = btn:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        lbl:SetPoint("LEFT", btn, "LEFT", 18, 0)
        lbl:SetJustifyH("LEFT")
        lbl:SetText(title)
        ApplySoftShadow(lbl)
        btn.label = lbl

        local countText = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        countText:SetPoint("RIGHT", btn, "RIGHT", -10, 0)
        countText:SetJustifyH("RIGHT")
        ApplySoftShadow(countText)
        btn.countText = countText

        btn:SetScript("OnEnter", function(self)
            if not self.isSelected then
                self.hoverTex:Show()
                self.label:SetTextColor(1.0, 0.94, 0.65)
            end
        end)
        btn:SetScript("OnLeave", function(self)
            self.hoverTex:Hide()
            if not self.isSelected then
                self.label:SetTextColor(1.0, 0.82, 0.0)
            end
        end)
        btn:SetScript("OnClick", function()
            currentFilter = key
            scrollOffset = 0
            PlaySound((SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON) or 856, "Master")
            ns:RefreshZoneGuide()
        end)

        guideFrame.navBtns[#guideFrame.navBtns + 1] = btn
        navCursorY = navCursorY - 25
    end

    AddNavGroupHeader("区域图鉴", 1)
    AddNavCategoryButton("all",    "全部稀有")
    AddNavCategoryButton("beast",  "可抓野兽")
    AddNavCategoryButton("level",  "适级推荐")
    AddNavCategoryButton("danger", "高危预警")

    navCursorY = navCursorY - 12
    AddNavGroupHeader("记录与系统", 2)
    AddNavCategoryButton("history",  "狩猎纪念册")
    AddNavCategoryButton("settings", "插件设置")

    -- 4. 右侧主内容区头部（大白字标题 + 右侧默认设置/清空按钮）
    local rightHeader = CreateFrame("Frame", nil, guideFrame)
    rightHeader:SetHeight(40)
    rightHeader:SetPoint("TOPLEFT", navPane, "TOPRIGHT", 18, -4)
    rightHeader:SetPoint("TOPRIGHT", guideFrame, "TOPRIGHT", -22, -67)

    local sectionTitle = rightHeader:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    sectionTitle:SetPoint("LEFT", rightHeader, "LEFT", 4, 0)
    ApplySoftShadow(sectionTitle)
    guideFrame.sectionTitle = sectionTitle

    local headerActionBtn = CreateNativeRedButton(rightHeader, 96, 22, "默认设置")
    headerActionBtn:SetPoint("RIGHT", rightHeader, "RIGHT", 0, 0)
    headerActionBtn:SetScript("OnClick", function()
        if not ns.db then
            return
        end
        if currentFilter == "settings" then
            ns.db.enabled = true
            ns.db.minimapRadar = true
            ns.db.dangerAlert = true
            ns.db.partyAnnounce = true
            ns.db.sound = true
            ns.db.worldMapPins = true
            ns.db.fontSize = 14
            ns.db.bannerScale = 1.0
            ns.db.panelWidth = nil
            ns.db.panelHeight = nil
            if ns.RefreshMinimapRadar then ns:RefreshMinimapRadar() end
            if ns.RefreshWorldMapPins then ns:RefreshWorldMapPins(true) end
            if ns.ApplyAlertPosition then ns:ApplyAlertPosition() end
            PlaySound(856, "Master")
            ns:RefreshZoneGuide()
            ns:Print("已恢复默认设置。")
        elseif currentFilter == "history" then
            wipe(ns.db.history)
            PlaySound(856, "Master")
            ns:RefreshZoneGuide()
            if ns.RefreshWorldMapPins then ns:RefreshWorldMapPins(true) end
            ns:Print("狩猎纪念册记录已清空。")
        end
    end)
    guideFrame.headerActionBtn = headerActionBtn

    local sectionSub = rightHeader:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    sectionSub:SetPoint("RIGHT", rightHeader, "RIGHT", -4, 0)
    sectionSub:SetTextColor(0.68, 0.68, 0.74)
    ApplySoftShadow(sectionSub)
    guideFrame.sectionSub = sectionSub

    local sectionLine = guideFrame:CreateTexture(nil, "BORDER")
    sectionLine:SetHeight(1)
    sectionLine:SetPoint("TOPLEFT", rightHeader, "BOTTOMLEFT", 0, -2)
    sectionLine:SetPoint("TOPRIGHT", rightHeader, "BOTTOMRIGHT", 0, -2)
    sectionLine:SetColorTexture(0.32, 0.28, 0.20, 0.38)

    -- 5A. 右侧列表画布 + 极简细滚动条（MinimalScrollBar 视觉同款）
    local listPane = CreateFrame("Frame", nil, guideFrame)
    listPane:SetPoint("TOPLEFT", sectionLine, "BOTTOMLEFT", 0, -6)
    listPane:SetPoint("BOTTOMRIGHT", guideFrame, "BOTTOMRIGHT", -20, 50)
    listPane:EnableMouse(true)
    listPane:EnableMouseWheel(true)
    listPane:SetScript("OnMouseWheel", HandleMouseWheel)
    guideFrame.listPane = listPane

    local listContainer = CreateFrame("Frame", nil, listPane)
    listContainer:SetPoint("TOPLEFT", listPane, "TOPLEFT", 0, 0)
    listContainer:SetPoint("BOTTOMRIGHT", listPane, "BOTTOMRIGHT", -20, 0)
    listContainer:EnableMouse(true)
    listContainer:EnableMouseWheel(true)
    listContainer:SetScript("OnMouseWheel", HandleMouseWheel)
    guideFrame.listContainer = listContainer

    local upBtn = CreateFrame("Button", nil, listPane)
    upBtn:SetSize(12, 10)
    upBtn:SetPoint("TOPRIGHT", listPane, "TOPRIGHT", -2, -2)
    local upTex = upBtn:CreateTexture(nil, "ARTWORK")
    upTex:SetAllPoints(upBtn)
    if HasAtlas("minimal-scrollbar-small-arrow-top") then
        upTex:SetAtlas("minimal-scrollbar-small-arrow-top", false)
    else
        upTex:SetTexture("Interface\\Buttons\\UI-ScrollBar-ScrollUpButton-Up")
    end
    upBtn:SetScript("OnClick", function() SetScrollOffset(scrollOffset - 1) end)
    guideFrame.scrollUpBtn = upBtn

    local downBtn = CreateFrame("Button", nil, listPane)
    downBtn:SetSize(12, 10)
    downBtn:SetPoint("BOTTOMRIGHT", listPane, "BOTTOMRIGHT", -2, 2)
    local downTex = downBtn:CreateTexture(nil, "ARTWORK")
    downTex:SetAllPoints(downBtn)
    if HasAtlas("minimal-scrollbar-small-arrow-bottom") then
        downTex:SetAtlas("minimal-scrollbar-small-arrow-bottom", false)
    else
        downTex:SetTexture("Interface\\Buttons\\UI-ScrollBar-ScrollDownButton-Up")
    end
    downBtn:SetScript("OnClick", function() SetScrollOffset(scrollOffset + 1) end)
    guideFrame.scrollDownBtn = downBtn

    local scrollBar = CreateFrame("Slider", "RareHunterGuideScrollBar", listPane)
    scrollBar:SetOrientation("VERTICAL")
    scrollBar:SetWidth(8)
    scrollBar:SetPoint("TOP", upBtn, "BOTTOM", 0, -4)
    scrollBar:SetPoint("BOTTOM", downBtn, "TOP", 0, 4)
    scrollBar:EnableMouse(true)
    scrollBar:EnableMouseWheel(true)
    scrollBar:SetMinMaxValues(0, 0)
    scrollBar:SetValueStep(1)
    scrollBar:SetObeyStepOnDrag(true)

    local trackBg = scrollBar:CreateTexture(nil, "BACKGROUND")
    trackBg:SetWidth(4)
    trackBg:SetPoint("TOP", scrollBar, "TOP", 0, 0)
    trackBg:SetPoint("BOTTOM", scrollBar, "BOTTOM", 0, 0)
    trackBg:SetColorTexture(0.03, 0.03, 0.04, 0.72)

    local thumb = scrollBar:CreateTexture(nil, "ARTWORK")
    thumb:SetSize(6, 36)
    if HasAtlas("minimal-scrollbar-small-thumb-middle") then
        thumb:SetAtlas("minimal-scrollbar-small-thumb-middle", false)
    else
        thumb:SetColorTexture(0.68, 0.54, 0.28, 0.92)
    end
    scrollBar:SetThumbTexture(thumb)
    scrollBar.thumb = thumb

    scrollBar:SetScript("OnMouseWheel", HandleMouseWheel)
    scrollBar:SetScript("OnValueChanged", function(_, value)
        if not isSyncingSlider then
            SetScrollOffset(value)
        end
    end)
    guideFrame.scrollBar = scrollBar

    local emptyText = listContainer:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    emptyText:SetPoint("CENTER", listContainer, "CENTER", 0, 0)
    ApplySoftShadow(emptyText)
    guideFrame.emptyText = emptyText

    -- 5B. 右侧独立【插件设置】页（严格复刻原生设置选项排版）
    local settingsPane = CreateFrame("Frame", nil, guideFrame)
    settingsPane:SetPoint("TOPLEFT", sectionLine, "BOTTOMLEFT", 0, -8)
    settingsPane:SetPoint("BOTTOMRIGHT", guideFrame, "BOTTOMRIGHT", -20, 50)
    settingsPane:Hide()
    guideFrame.settingsPane = settingsPane

    local subHdr1 = settingsPane:CreateFontString(nil, "OVERLAY", "GameFontHighlightMedium")
    subHdr1:SetPoint("TOPLEFT", settingsPane, "TOPLEFT", 6, -4)
    subHdr1:SetText("雷达与提醒")
    ApplySoftShadow(subHdr1)

    guideFrame.settingChecks = {
        CreateSettingsCheckRow(settingsPane, -30,  "启用稀有扫描总开关",   "开启或暂停全部稀有与巡逻怪侦测。", "enabled", function() if ns.RefreshMinimapRadar then ns:RefreshMinimapRadar() end end),
        CreateSettingsCheckRow(settingsPane, -62,  "小地图追踪红点雷达",   "脱战时自动扫描 100 码猎人追踪红点（需开启追踪野兽/人型/隐藏生物等）。", "minimapRadar", function() if ns.RefreshMinimapRadar then ns:RefreshMinimapRadar() end end),
        CreateSettingsCheckRow(settingsPane, -94,  "越级高危巡逻预警",     "遇到高出你当前等级 ≥3 级或骷髅级的巡逻精英时触发红色警报。", "dangerAlert"),
        CreateSettingsCheckRow(settingsPane, -126, "自动发送小队坐标通报", "发现稀有目标时自动在小队频道播报精确坐标，并与队友插件实时共享。", "partyAnnounce"),
        CreateSettingsCheckRow(settingsPane, -158, "播放主声道报警音效",   "发现稀有或高危精英时播放警报提示音。", "sound"),
        CreateSettingsCheckRow(settingsPane, -190, "在大地图显示刷新标点", "打开大地图 (M) 时在画布上显示本图稀有与可抓野兽的刷新点图标。", "worldMapPins", function() if ns.RefreshWorldMapPins then ns:RefreshWorldMapPins(true) end end),
    }

    local subHdr2 = settingsPane:CreateFontString(nil, "OVERLAY", "GameFontHighlightMedium")
    subHdr2:SetPoint("TOPLEFT", settingsPane, "TOPLEFT", 6, -234)
    subHdr2:SetText("界面与调试")
    ApplySoftShadow(subHdr2)

    guideFrame.fontSliderControl = CreateSettingsSliderRow(
        settingsPane, -262,
        "列表文字大小",
        "调整图鉴与纪念册列表的字号 (10 ~ 22)，窗口骨架保持标准比例不溢出。",
        10, 22, 1,
        function(v) return tostring(math.floor(v + 0.5)) end,
        function(v)
            if ns.db then
                ns.db.fontSize = v
                ns:RefreshZoneGuide()
            end
        end
    )

    guideFrame.bannerSliderControl = CreateSettingsSliderRow(
        settingsPane, -298,
        "报警横幅缩放",
        "调整屏幕上方发现稀有弹窗的整体缩放比例 (70% ~ 160%)。",
        70, 160, 10,
        function(v) return string.format("%d%%", math.floor(v + 0.5)) end,
        function(v)
            if ns.db then
                ns.db.bannerScale = v / 100
                if ns.ApplyAlertPosition then
                    ns:ApplyAlertPosition()
                end
            end
        end
    )

    local testRowLabel = settingsPane:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    testRowLabel:SetPoint("TOPLEFT", settingsPane, "TOPLEFT", 24, -342)
    testRowLabel:SetText("功能自检与缓存")
    ApplySoftShadow(testRowLabel)

    local btnTestLocal = CreateNativeRedButton(settingsPane, 106, 22, "本地测试弹窗")
    btnTestLocal:SetPoint("TOPLEFT", settingsPane, "TOPLEFT", 248, -338)
    btnTestLocal:SetScript("OnClick", function()
        if SlashCmdList["RAREHUNTER"] then
            SlashCmdList["RAREHUNTER"]("test")
        end
    end)

    local btnTestSync = CreateNativeRedButton(settingsPane, 106, 22, "双机同步测试")
    btnTestSync:SetPoint("LEFT", btnTestLocal, "RIGHT", 8, 0)
    btnTestSync:SetScript("OnClick", function()
        if SlashCmdList["RAREHUNTER"] then
            SlashCmdList["RAREHUNTER"]("test sync")
        end
    end)

    local btnClearCD = CreateNativeRedButton(settingsPane, 106, 22, "清空冷却缓存")
    btnClearCD:SetPoint("LEFT", btnTestSync, "RIGHT", 8, 0)
    btnClearCD:SetScript("OnClick", function()
        if SlashCmdList["RAREHUNTER"] then
            SlashCmdList["RAREHUNTER"]("clear")
        end
    end)

    -- 6. 底栏：柔和提示文字 + 右下角原版【关闭】按钮 + 边角缩放手柄
    local bottomCloseBtn = CreateNativeRedButton(guideFrame, 96, 22, "关闭")
    bottomCloseBtn:SetPoint("BOTTOMRIGHT", guideFrame, "BOTTOMRIGHT", -22, 12)
    bottomCloseBtn:SetScript("OnClick", function()
        guideFrame:Hide()
    end)

    local footerText = guideFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    footerText:SetPoint("LEFT", guideFrame, "BOTTOMLEFT", 22, 22)
    footerText:SetPoint("RIGHT", bottomCloseBtn, "LEFT", -16, 0)
    footerText:SetJustifyH("LEFT")
    footerText:SetWordWrap(false)
    footerText:SetTextColor(0.68, 0.68, 0.74)
    ApplySoftShadow(footerText)
    guideFrame.footerText = footerText

    local resizeGrip = CreateFrame("Button", nil, guideFrame)
    resizeGrip:SetSize(14, 14)
    resizeGrip:SetPoint("BOTTOMRIGHT", guideFrame, "BOTTOMRIGHT", -4, 4)
    resizeGrip:SetFrameLevel(guideFrame:GetFrameLevel() + 15)
    resizeGrip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    resizeGrip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    resizeGrip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    resizeGrip:SetAlpha(0.55)
    resizeGrip:RegisterForClicks("RightButtonUp")

    resizeGrip:SetScript("OnEnter", function(self)
        self:SetAlpha(1.0)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("调整窗口大小", 1, 0.82, 0)
        GameTooltip:AddLine("左键拖拽：自由调整宽高\n右键点击：恢复默认尺寸", 0.88, 0.88, 0.92, true)
        GameTooltip:Show()
    end)
    resizeGrip:SetScript("OnLeave", function(self)
        self:SetAlpha(0.55)
        GameTooltip:Hide()
    end)
    resizeGrip:SetScript("OnMouseDown", function(_, button)
        if button == "LeftButton" then
            isResizingPanel = true
            guideFrame:StartSizing("BOTTOMRIGHT")
        end
    end)
    resizeGrip:SetScript("OnMouseUp", function(_, button)
        if button == "LeftButton" and isResizingPanel then
            guideFrame:StopMovingOrSizing()
            isResizingPanel = false
            if ns.db then
                ns.db.panelWidth = math.floor((guideFrame:GetWidth() or 820) + 0.5)
                ns.db.panelHeight = math.floor((guideFrame:GetHeight() or 540) + 0.5)
            end
            SaveGuideAnchor(guideFrame)
            ns:RefreshZoneGuide()
        end
    end)
    resizeGrip:SetScript("OnClick", function(_, button)
        if button == "RightButton" and ns.db then
            ns.db.panelWidth = nil
            ns.db.panelHeight = nil
            PlaySound(856, "Master")
            ns:RefreshZoneGuide()
            SaveGuideAnchor(guideFrame)
        end
    end)

    local elapsedAcc = 0
    guideFrame:SetScript("OnUpdate", function(_, elapsed)
        elapsedAcc = elapsedAcc + elapsed
        if elapsedAcc >= 1.5 then
            elapsedAcc = 0
            if currentFilter ~= "settings" then
                ns:RefreshZoneGuide()
            end
        end
    end)

    guideFrame:Hide()
    return guideFrame
end

function ns:ToggleZoneGuide(targetMapID, filterOverride)
    local f = EnsureGuideFrame()
    if filterOverride then
        currentFilter = filterOverride
        scrollOffset = 0
    end
    if targetMapID then
        if targetMapID ~= viewingMapID then
            scrollOffset = 0
        end
        viewingMapID = targetMapID
        f:Show()
        self:RefreshZoneGuide(targetMapID)
        return
    end
    if f:IsShown() and not filterOverride then
        f:Hide()
    else
        scrollOffset = 0
        if WorldMapFrame and WorldMapFrame:IsShown() and WorldMapFrame.GetMapID then
            viewingMapID = WorldMapFrame:GetMapID()
        else
            viewingMapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") or nil
        end
        f:Show()
        self:RefreshZoneGuide(viewingMapID)
    end
end

-- 小地图边缘猎人快捷按钮
local function UpdateMinimapBtnPos()
    if not minimapBtn or not Minimap then
        return
    end
    local angle = math.rad((ns.db and ns.db.minimapBtnAngle) or 208)
    local rx = (Minimap:GetWidth() / 2) + 6
    local ry = (Minimap:GetHeight() / 2) + 6
    minimapBtn:ClearAllPoints()
    minimapBtn:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * rx, math.sin(angle) * ry)
end

function ns:InitMinimapButton()
    if minimapBtn or not Minimap then
        return
    end

    minimapBtn = CreateFrame("Button", "RareHunterMinimapButton", Minimap)
    minimapBtn:SetSize(31, 31)
    minimapBtn:SetFrameStrata("MEDIUM")
    minimapBtn:SetFrameLevel(8)
    minimapBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    minimapBtn:RegisterForDrag("LeftButton")

    local icon = minimapBtn:CreateTexture(nil, "BACKGROUND")
    icon:SetSize(20, 20)
    icon:SetPoint("CENTER", minimapBtn, "CENTER", 0, 0)
    icon:SetTexture("Interface\\Icons\\Ability_Hunter_SniperShot")

    local border = minimapBtn:CreateTexture(nil, "OVERLAY")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT", minimapBtn, "TOPLEFT", 0, 0)
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

    local hl = minimapBtn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(minimapBtn)
    hl:SetTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    hl:SetBlendMode("ADD")

    minimapBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        local mapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") or nil
        local zoneName = ns:GetMapDisplayName(mapID)
        local total, beasts, dangers, seenCount = ns:GetZoneSummaryCounts(mapID)

        GameTooltip:AddLine("|cffffd100RareHunter 稀有雷达 v0.7.0|r")
        GameTooltip:AddLine(string.format("当前区域：%s", zoneName), 0.92, 0.92, 0.95)
        GameTooltip:AddLine(string.format("本图收录：%d 只  ·  可抓宠：%d 只  ·  已偶遇：%d/%d", total, beasts, seenCount, total), 0.78, 0.86, 0.95)
        if dangers > 0 then
            GameTooltip:AddLine(string.format("注意：本图含 %d 类越级高危精英", dangers), 1.0, 0.45, 0.45)
        end
        GameTooltip:AddLine("雷达状态：" .. (ns.GetRadarStatusText and ns:GetRadarStatusText() or ""), 0.82, 0.82, 0.85)
        GameTooltip:AddLine("双机互联：" .. (ns.GetSyncStatusText and ns:GetSyncStatusText() or ""), 0.82, 0.82, 0.85)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("左键：打开/关闭稀有图鉴面板", 0.45, 0.95, 0.62)
        GameTooltip:AddLine("右键：直接打开插件设置页", 0.65, 0.85, 1.0)
        GameTooltip:AddLine("拖拽：调整按钮环绕角度", 0.62, 0.62, 0.66)
        GameTooltip:Show()
    end)
    minimapBtn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    minimapBtn:SetScript("OnClick", function(_, button)
        if button == "LeftButton" then
            ns:ToggleZoneGuide()
        elseif button == "RightButton" then
            local mapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") or nil
            ns:ToggleZoneGuide(mapID, "settings")
        end
    end)

    minimapBtn:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local cx, cy = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale()
            cx, cy = cx / scale, cy / scale
            local deg = math.deg(math.atan2(cy - my, cx - mx))
            if ns.db then
                ns.db.minimapBtnAngle = deg
            end
            UpdateMinimapBtnPos()
        end)
    end)
    minimapBtn:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
    end)

    UpdateMinimapBtnPos()
end

local zoneWatcher = CreateFrame("Frame")
zoneWatcher:RegisterEvent("ZONE_CHANGED_NEW_AREA")
zoneWatcher:SetScript("OnEvent", function()
    if guideFrame and guideFrame:IsShown() and not (WorldMapFrame and WorldMapFrame:IsShown()) then
        viewingMapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") or nil
        ns:RefreshZoneGuide(viewingMapID)
    end
end)
