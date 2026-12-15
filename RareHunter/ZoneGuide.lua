local _, ns = ...

local rareCanvas
local rowPool = {}
local currentFilter = "all" -- all | beast | level | danger | history
local searchQuery = ""
local viewingMapID = nil
local scrollOffset = 0
local currentMaxOffset = 0
local isSyncingSlider = false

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

local function GetRareCanvasMetrics()
    local suite = _G.WowfHunterSuite
    local fs, panelW, panelH = 14, 860, 560
    if suite and suite.GetShellMetrics then
        fs, panelW, panelH = suite:GetShellMetrics()
    end
    if _G.WowfHunterFrame and _G.WowfHunterFrame:IsShown() then
        panelW = math.floor((_G.WowfHunterFrame:GetWidth() or panelW) + 0.5)
        panelH = math.floor((_G.WowfHunterFrame:GetHeight() or panelH) + 0.5)
    end
    local rowH = fs + 18
    return fs, panelW, panelH, rowH
end

local function SetScrollOffset(newOffset)
    local clamped = math.max(0, math.min(math.floor((newOffset or 0) + 0.5), currentMaxOffset))
    if clamped ~= scrollOffset then
        scrollOffset = clamped
        ns:RefreshZoneGuide()
    elseif rareCanvas and rareCanvas.scrollBar and not isSyncingSlider then
        isSyncingSlider = true
        rareCanvas.scrollBar:SetValue(scrollOffset)
        isSyncingSlider = false
    end
end

local function HandleMouseWheel(_, delta)
    SetScrollOffset(scrollOffset - (delta * 3))
end

local CATEGORY_TITLES = {
    all     = "全部稀有",
    beast   = "可抓野兽",
    level   = "适级推荐",
    danger  = "高危预警",
    history = "狩猎纪念册",
}

function ns:IsRareCanvasVisible()
    local suite = _G.WowfHunterSuite
    return suite and suite.IsTabVisible and suite:IsTabVisible("rare")
end

function ns:RefreshZoneGuide(overrideMapID)
    if not rareCanvas or not self:IsRareCanvasVisible() then
        return
    end
    local suite = _G.WowfHunterSuite
    local navW = (suite and suite.NAV_W) or 204
    local fs, panelW, panelH, rowH = GetRareCanvasMetrics()

    local playerMapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") or nil
    if overrideMapID and overrideMapID ~= viewingMapID then
        scrollOffset = 0
    end
    local mapID = overrideMapID or viewingMapID or playerMapID
    viewingMapID = mapID

    local mapName = self:GetMapDisplayName(mapID)
    local total, beasts, dangers, seenCount = self:GetZoneSummaryCounts(mapID)
    local histCount = (self.db and self.db.history) and #self.db.history or 0

    local navCounts = {
        all     = total,
        beast   = beasts,
        danger  = dangers,
        history = histCount,
    }
    rareCanvas.navPane:UpdateSelection(currentFilter, function(key)
        return navCounts[key]
    end)

    local isHistory = (currentFilter == "history")
    rareCanvas.searchBox:Show()

    if isHistory then
        rareCanvas.sectionTitle:SetText("狩猎纪念册")
        rareCanvas.sectionSub:SetText(string.format("累计记录 %d 次野外偶遇", histCount))
        if histCount > 0 then
            rareCanvas.headerActionBtn:SetText("清空记录")
            rareCanvas.headerActionBtn._mode = "clear_hist"
            rareCanvas.headerActionBtn:Show()
        else
            rareCanvas.headerActionBtn:Hide()
        end
    else
        rareCanvas.sectionTitle:SetText(string.format("%s · %s", mapName, CATEGORY_TITLES[currentFilter] or "稀有图鉴"))
        rareCanvas.sectionSub:SetText(string.format("已偶遇 %d / %d  ·  可抓野兽 %d", seenCount, total, beasts))
        if playerMapID and mapID ~= playerMapID then
            rareCanvas.headerActionBtn:SetText("回当前图")
            rareCanvas.headerActionBtn._mode = "back_map"
            rareCanvas.headerActionBtn:Show()
        else
            rareCanvas.headerActionBtn:Hide()
        end
    end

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

    local listPaneH = math.max(140, panelH - 63 - 45 - 58)
    local visibleRows = math.max(4, math.floor(listPaneH / rowH))
    currentMaxOffset = math.max(0, #items - visibleRows)
    if scrollOffset > currentMaxOffset then
        scrollOffset = currentMaxOffset
    end

    local listContainer = rareCanvas.listContainer
    isSyncingSlider = true
    rareCanvas.scrollBar:SetMinMaxValues(0, currentMaxOffset)
    rareCanvas.scrollBar:SetValue(scrollOffset)
    isSyncingSlider = false

    listContainer:ClearAllPoints()
    listContainer:SetPoint("TOPLEFT", rareCanvas.listPane, "TOPLEFT", 0, 0)
    if currentMaxOffset > 0 then
        listContainer:SetPoint("BOTTOMRIGHT", rareCanvas.listPane, "BOTTOMRIGHT", -20, 0)
        rareCanvas.scrollBar:Show()
        rareCanvas.scrollUpBtn:Show()
        rareCanvas.scrollDownBtn:Show()
        rareCanvas.scrollUpBtn:SetAlpha(scrollOffset > 0 and 0.95 or 0.3)
        rareCanvas.scrollDownBtn:SetAlpha(scrollOffset < currentMaxOffset and 0.95 or 0.3)
    else
        listContainer:SetPoint("BOTTOMRIGHT", rareCanvas.listPane, "BOTTOMRIGHT", -2, 0)
        rareCanvas.scrollBar:Hide()
        rareCanvas.scrollUpBtn:Hide()
        rareCanvas.scrollDownBtn:Hide()
    end

    for _, r in ipairs(rowPool) do
        r:Hide()
    end

    rareCanvas.emptyText:SetFont(STANDARD_TEXT_FONT, math.min(15, fs), "")
    if #items == 0 then
        if searchQuery ~= "" then
            rareCanvas.emptyText:SetText("未找到匹配“" .. searchQuery .. "”的目标")
        elseif isHistory then
            rareCanvas.emptyText:SetText("狩猎纪念册暂无记录，去野外偶遇第一只稀有吧")
        else
            rareCanvas.emptyText:SetText(total == 0 and "当前区域暂无野外稀有数据" or "当前分类下暂无匹配目标")
        end
        rareCanvas.emptyText:Show()
    else
        rareCanvas.emptyText:Hide()
    end

    local contentW = math.max(420, panelW - navW - (currentMaxOffset > 0 and 74 or 56))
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
        and string.format("显示 %d-%d / %d    ·    ", scrollOffset + 1, math.min(#items, scrollOffset + visibleRows), #items)
        or ""
    if suite and suite.SetFooterText then
        suite:SetFooterText(pageStr .. "左键目标开启 3D 导航    ·    Shift+左键同步路标给队友")
    end
end

local function BuildRareCanvas(hostBody)
    local suite = _G.WowfHunterSuite
    rareCanvas = CreateFrame("Frame", nil, hostBody)
    rareCanvas:SetAllPoints(hostBody)
    rareCanvas:EnableMouseWheel(true)
    rareCanvas:SetScript("OnMouseWheel", HandleMouseWheel)

    -- 1. 统一规格 204px 左侧业务分类栏（不含任何设置项）
    local navPane = suite:CreateStandardNavPane(rareCanvas)
    rareCanvas.navPane = navPane

    local function SelectFilter(key)
        currentFilter = key
        scrollOffset = 0
        ns:RefreshZoneGuide()
    end

    navPane:AddHeader("区域图鉴", 1, 0)
    navPane:AddItem("all",    "全部稀有", SelectFilter)
    navPane:AddItem("beast",  "可抓野兽", SelectFilter)
    navPane:AddItem("level",  "适级推荐", SelectFilter)
    navPane:AddItem("danger", "高危预警", SelectFilter)

    navPane:AddHeader("狩猎记录", 2, 12)
    navPane:AddItem("history", "狩猎纪念册", SelectFilter)

    -- 2. 右侧业务区头部（搜索框与操作按钮下沉至此，彻底释放一级顶栏！）
    local rightHeader = CreateFrame("Frame", nil, rareCanvas)
    rightHeader:SetHeight(46)
    rightHeader:SetPoint("TOPLEFT", navPane, "TOPRIGHT", 18, -6)
    rightHeader:SetPoint("TOPRIGHT", rareCanvas, "TOPRIGHT", -6, -6)

    local okSearch, searchBox = pcall(CreateFrame, "EditBox", "RareHunterGuideSearchBox", rightHeader, "SearchBoxTemplate")
    if not okSearch or not searchBox then
        searchBox = CreateFrame("EditBox", "RareHunterGuideSearchBox", rightHeader, "InputBoxTemplate")
    end
    searchBox:SetSize(205, 22)
    searchBox:SetPoint("TOPRIGHT", rightHeader, "TOPRIGHT", -2, -2)
    searchBox:SetAutoFocus(false)
    if searchBox.Instructions then
        searchBox.Instructions:SetText("搜索名字 / 宠技")
    end
    searchBox:SetScript("OnTextChanged", function(box)
        if SearchBoxTemplate_OnTextChanged then
            pcall(SearchBoxTemplate_OnTextChanged, box)
        end
        local txt = strtrim(box:GetText() or ""):lower()
        if txt ~= searchQuery then
            searchQuery = txt
            scrollOffset = 0
            ns:RefreshZoneGuide()
        end
    end)
    searchBox:SetScript("OnEscapePressed", function(box)
        box:ClearFocus()
    end)
    rareCanvas.searchBox = searchBox

    local headerActionBtn = suite.CreateNativeButton(rightHeader, 92, 22, "回当前图")
    headerActionBtn:SetPoint("RIGHT", searchBox, "LEFT", -8, 0)
    headerActionBtn:SetScript("OnClick", function(btn)
        PlaySound(856, "Master")
        if btn._mode == "clear_hist" and ns.db and ns.db.history then
            wipe(ns.db.history)
            ns:RefreshZoneGuide()
            if ns.RefreshWorldMapPins then ns:RefreshWorldMapPins(true) end
            ns:Print("狩猎纪念册记录已清空。")
        else
            scrollOffset = 0
            viewingMapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") or nil
            ns:RefreshZoneGuide(viewingMapID)
        end
    end)
    rareCanvas.headerActionBtn = headerActionBtn

    local sectionTitle = rightHeader:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    sectionTitle:SetPoint("TOPLEFT", rightHeader, "TOPLEFT", 2, -1)
    sectionTitle:SetPoint("RIGHT", headerActionBtn, "LEFT", -10, 0)
    sectionTitle:SetJustifyH("LEFT")
    sectionTitle:SetWordWrap(false)
    ApplySoftShadow(sectionTitle)
    rareCanvas.sectionTitle = sectionTitle

    local sectionSub = rightHeader:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    sectionSub:SetPoint("BOTTOMLEFT", rightHeader, "BOTTOMLEFT", 2, 2)
    sectionSub:SetPoint("RIGHT", rightHeader, "RIGHT", -4, 0)
    sectionSub:SetJustifyH("LEFT")
    sectionSub:SetWordWrap(false)
    sectionSub:SetTextColor(0.74, 0.76, 0.82)
    ApplySoftShadow(sectionSub)
    rareCanvas.sectionSub = sectionSub

    local sectionLine = rareCanvas:CreateTexture(nil, "BORDER")
    sectionLine:SetHeight(1)
    sectionLine:SetPoint("TOPLEFT", rightHeader, "BOTTOMLEFT", 0, -2)
    sectionLine:SetPoint("TOPRIGHT", rightHeader, "BOTTOMRIGHT", 0, -2)
    sectionLine:SetColorTexture(0.32, 0.28, 0.20, 0.42)

    -- 3. 右侧虚拟滚动列表
    local listPane = CreateFrame("Frame", nil, rareCanvas)
    listPane:SetPoint("TOPLEFT", sectionLine, "BOTTOMLEFT", 0, -6)
    listPane:SetPoint("BOTTOMRIGHT", rareCanvas, "BOTTOMRIGHT", -4, 4)
    listPane:EnableMouse(true)
    listPane:EnableMouseWheel(true)
    listPane:SetScript("OnMouseWheel", HandleMouseWheel)
    rareCanvas.listPane = listPane

    local listContainer = CreateFrame("Frame", nil, listPane)
    listContainer:SetPoint("TOPLEFT", listPane, "TOPLEFT", 0, 0)
    listContainer:SetPoint("BOTTOMRIGHT", listPane, "BOTTOMRIGHT", -20, 0)
    listContainer:EnableMouse(true)
    listContainer:EnableMouseWheel(true)
    listContainer:SetScript("OnMouseWheel", HandleMouseWheel)
    rareCanvas.listContainer = listContainer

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
    rareCanvas.scrollUpBtn = upBtn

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
    rareCanvas.scrollDownBtn = downBtn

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
    scrollBar:SetScript("OnMouseWheel", HandleMouseWheel)
    scrollBar:SetScript("OnValueChanged", function(_, value)
        if not isSyncingSlider then
            SetScrollOffset(value)
        end
    end)
    rareCanvas.scrollBar = scrollBar

    local emptyText = listContainer:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    emptyText:SetPoint("CENTER", listContainer, "CENTER", 0, 0)
    ApplySoftShadow(emptyText)
    rareCanvas.emptyText = emptyText

    local elapsedAcc = 0
    rareCanvas:SetScript("OnUpdate", function(_, elapsed)
        elapsedAcc = elapsedAcc + elapsed
        if elapsedAcc >= 1.5 then
            elapsedAcc = 0
            if ns:IsRareCanvasVisible() then
                ns:RefreshZoneGuide()
            end
        end
    end)

    return rareCanvas
end

function ns:InitZoneGuideCanvas()
    local suite = _G.WowfHunterSuite
    if not suite or not suite.RegisterCanvas then
        return
    end
    suite:RegisterCanvas("rare", BuildRareCanvas, function()
        if not viewingMapID then
            viewingMapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") or nil
        end
        ns:RefreshZoneGuide(viewingMapID)
    end)
    suite.ToggleRarePanel = function(mapOverride, filterOverride)
        ns:ToggleZoneGuide(mapOverride, filterOverride)
    end
end

function ns:ToggleZoneGuide(targetMapID, filterOverride)
    local suite = _G.WowfHunterSuite
    if not suite or not suite.SwitchTab then
        return
    end
    if filterOverride == "settings" then
        suite:SwitchTab("settings", "rare")
        return
    end
    if filterOverride then
        currentFilter = filterOverride
        scrollOffset = 0
    end
    if targetMapID then
        if targetMapID ~= viewingMapID then
            scrollOffset = 0
        end
        viewingMapID = targetMapID
        suite:SwitchTab("rare")
        self:RefreshZoneGuide(targetMapID)
        return
    end
    if self:IsRareCanvasVisible() and not filterOverride then
        if _G.WowfHunterFrame then _G.WowfHunterFrame:Hide() end
    else
        scrollOffset = 0
        if WorldMapFrame and WorldMapFrame:IsShown() and WorldMapFrame.GetMapID then
            viewingMapID = WorldMapFrame:GetMapID()
        else
            viewingMapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") or nil
        end
        suite:SwitchTab("rare")
    end
end

local zoneWatcher = CreateFrame("Frame")
zoneWatcher:RegisterEvent("ZONE_CHANGED_NEW_AREA")
zoneWatcher:SetScript("OnEvent", function()
    if ns:IsRareCanvasVisible() and not (WorldMapFrame and WorldMapFrame:IsShown()) then
        viewingMapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") or nil
        ns:RefreshZoneGuide(viewingMapID)
    end
end)
