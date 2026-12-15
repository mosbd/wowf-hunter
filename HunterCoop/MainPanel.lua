local _, ns = ...

local coopCanvas
local rowPool = {}
local currentNav = "dungeon:wc" -- "dungeon:<key>" | "zonequests" | "outdoor" | "records"
local currentSubMode = "quests" -- "quests" | "steps"
local scrollOffset = 0
local currentMaxOffset = 0
local isSyncingSlider = false

local function FormatQuestStatusPill(whoLabel, st)
    if st == "completed" then
        return string.format("%s %s:|cff5ce67e已完成|r", ns.ICONS.READY, whoLabel)
    elseif st == "ready" then
        return string.format("%s %s:|cff5ce67e可交!|r", ns.ICONS.READY, whoLabel)
    elseif st == "active" then
        return string.format("%s %s:|cffffd100已接|r", ns.ICONS.READY, whoLabel)
    elseif st == "missing" then
        return string.format("%s %s:|cffff6666未接|r", ns.ICONS.NOTREADY, whoLabel)
    end
    return string.format("%s |cff888892%s:待连线|r", ns.ICONS.WAITING, whoLabel)
end

local function FormatLiveProgPill(whoLabel, entry, isConnected)
    if not isConnected then
        return string.format("%s |cff888892%s:待连线|r", ns.ICONS.WAITING, whoLabel)
    end
    if not entry then
        return string.format("%s %s:|cffff6666未接|r", ns.ICONS.NOTREADY, whoLabel)
    end
    if entry.ready or entry.prog == "可交!" then
        return string.format("%s %s:|cff5ce67e可交!|r", ns.ICONS.READY, whoLabel)
    end
    return string.format("%s %s:|cffffd100%s|r", ns.ICONS.READY, whoLabel, entry.prog or "已接")
end

local function GetCoopCanvasMetrics()
    local suite = _G.WowfHunterSuite
    local fs, panelW, panelH = 14, 860, 560
    if suite and suite.GetShellMetrics then
        fs, panelW, panelH = suite:GetShellMetrics()
    end
    if _G.WowfHunterFrame and _G.WowfHunterFrame:IsShown() then
        panelW = math.floor((_G.WowfHunterFrame:GetWidth() or panelW) + 0.5)
        panelH = math.floor((_G.WowfHunterFrame:GetHeight() or panelH) + 0.5)
    end
    local rowH = fs + 32
    return fs, panelW, panelH, rowH
end

local function SetScroll(val)
    local clamped = math.max(0, math.min(math.floor((val or 0) + 0.5), currentMaxOffset))
    if clamped ~= scrollOffset then
        scrollOffset = clamped
        ns:RefreshMainPanel()
    elseif coopCanvas and coopCanvas.scrollBar and not isSyncingSlider then
        isSyncingSlider = true
        coopCanvas.scrollBar:SetValue(scrollOffset)
        isSyncingSlider = false
    end
end

local function OnWheel(_, delta)
    SetScroll(scrollOffset - (delta * 2))
end

local function BuildZoneQuestDiffRows()
    local myList = ns:ScanActiveQuestLogEntries()
    local myById = {}
    local unionIds = {}
    local seen = {}

    for _, e in ipairs(myList) do
        myById[e.id] = e
        if not seen[e.id] then
            seen[e.id] = true
            unionIds[#unionIds + 1] = e.id
        end
    end
    for qid, _ in pairs(ns.partnerActiveQuests or {}) do
        if not seen[qid] then
            seen[qid] = true
            unionIds[#unionIds + 1] = qid
        end
    end

    local curZone = GetRealZoneText() or GetZoneText() or ""
    local rows = {}
    for _, qid in ipairs(unionIds) do
        local me = myById[qid]
        local pe = ns.partnerActiveQuests and ns.partnerActiveQuests[qid] or nil
        local zone = (me and me.zone) or (pe and pe.zone) or "任务"
        local title = (me and me.title) or (pe and pe.title) or ("任务#" .. tostring(qid))
        local mismatch = (ns.partnerName ~= nil) and ((me == nil and pe ~= nil) or (me ~= nil and pe == nil))
        local inCurZone = (curZone ~= "" and zone:find(curZone, 1, true) ~= nil)
        rows[#rows + 1] = {
            kind = "zonequest",
            qid = qid,
            title = title,
            zone = zone,
            myEntry = me,
            pEntry = pe,
            mismatch = mismatch,
            inCurZone = inCurZone,
        }
    end

    table.sort(rows, function(a, b)
        if a.mismatch ~= b.mismatch then
            return a.mismatch
        end
        if a.inCurZone ~= b.inCurZone then
            return a.inCurZone
        end
        if a.zone ~= b.zone then
            return a.zone < b.zone
        end
        return a.title < b.title
    end)

    return rows
end

local function BuildDisplayRows()
    local rows = {}
    local dKey = currentNav:match("^dungeon:(.+)$")
    if dKey then
        local d = ns.DUNGEON_BY_KEY[dKey]
        if not d then
            return rows
        end
        if currentSubMode == "quests" then
            for _, q in ipairs(d.quests or {}) do
                rows[#rows + 1] = { kind = "quest", quest = q }
            end
        else
            local curStep = ns:GetCurrentStepIndex(d)
            for idx, st in ipairs(d.steps or {}) do
                rows[#rows + 1] = { kind = "step", dungeonKey = d.key, stepIdx = idx, isCurrent = (idx == curStep), isDone = (idx < curStep), step = st }
            end
        end
    elseif currentNav == "zonequests" then
        return BuildZoneQuestDiffRows()
    elseif currentNav == "outdoor" then
        for _, z in ipairs(ns.FEATURED_OUTDOOR) do
            for _, q in ipairs(z.quests or {}) do
                rows[#rows + 1] = { kind = "quest", quest = q, zoneBadge = z.zoneName }
            end
        end
    elseif currentNav == "records" then
        for idx, rec in ipairs((ns.db and ns.db.clearRecords) or {}) do
            rows[#rows + 1] = { kind = "record", idx = idx, rec = rec }
        end
    end
    return rows
end

function ns:IsCoopCanvasVisible()
    local suite = _G.WowfHunterSuite
    return suite and suite.IsTabVisible and suite:IsTabVisible("coop")
end

function ns:FocusActiveDungeonStep()
    local activeD, inDungeon = self:GetActiveDungeon()
    if inDungeon and activeD then
        currentNav = "dungeon:" .. activeD.key
        currentSubMode = "steps"
        scrollOffset = 0
    end
end

function ns:RefreshMainPanel()
    if not coopCanvas or not self:IsCoopCanvasVisible() then
        return
    end

    local suite = _G.WowfHunterSuite
    local fs, panelW, panelH, rowH = GetCoopCanvasMetrics()

    -- 1. 刷新内容区右上职责胶囊（取代旧版霸占一级顶栏的长横条！）
    local myRole = self:GetMyRole()
    coopCanvas.rolePillBtn:SetText("我的职责：" .. self:GetRoleLabel(myRole, false))

    -- 2. 刷新统一左栏选中态与角标
    local zqCount = #BuildZoneQuestDiffRows()
    coopCanvas.navPane:UpdateSelection(currentNav, function(key, btn)
        if btn.extra and btn.extra.quests then
            local haveCnt, totalCnt = 0, #(btn.extra.quests or {})
            for _, q in ipairs(btn.extra.quests or {}) do
                if self:GetLocalQuestState(q.id) ~= "missing" then
                    haveCnt = haveCnt + 1
                end
            end
            return string.format("%d/%d", haveCnt, totalCnt)
        elseif key == "zonequests" then
            return tostring(zqCount)
        elseif key == "records" then
            return tostring(#((self.db and self.db.clearRecords) or {}))
        end
        return ""
    end)

    local dKey = currentNav:match("^dungeon:(.+)$")
    local activeDungeon = dKey and self.DUNGEON_BY_KEY[dKey] or nil
    local recCount = #((self.db and self.db.clearRecords) or {})

    -- 3. 刷新章节头与动态按钮链（严格左向锚点链，绝不与标题重叠）
    coopCanvas.openTrackerBtn:SetShown(activeDungeon ~= nil)
    coopCanvas.previewMapBtn:SetShown(activeDungeon ~= nil)
    coopCanvas.navEntranceBtn:SetShown(activeDungeon ~= nil)
    coopCanvas.clearRecBtn:SetShown(currentNav == "records" and recCount > 0)

    coopCanvas.rolePillBtn:ClearAllPoints()
    if activeDungeon then
        coopCanvas.rolePillBtn:SetPoint("RIGHT", coopCanvas.navEntranceBtn, "LEFT", -6, 0)
    elseif currentNav == "records" and recCount > 0 then
        coopCanvas.rolePillBtn:SetPoint("RIGHT", coopCanvas.clearRecBtn, "LEFT", -6, 0)
    else
        coopCanvas.rolePillBtn:SetPoint("TOPRIGHT", coopCanvas.headerBlock, "TOPRIGHT", 0, -1)
    end

    if activeDungeon then
        coopCanvas.sectionTitle:SetText(string.format("%s  |cffb8b8c0(%s)|r", activeDungeon.name, activeDungeon.levelRange))
        coopCanvas.subDesc:SetText("|cffe6cfa0猎人收益：|r" .. (activeDungeon.hunterLoot or activeDungeon.summary or ""))
        coopCanvas.subTabBar:Show()

        local qCount = #(activeDungeon.quests or {})
        local sCount = #(activeDungeon.steps or {})
        local isQ = (currentSubMode == "quests")

        coopCanvas.tabQuests.txt:SetText(string.format("1. 战前任务对齐 (%d)", qCount))
        coopCanvas.tabSteps.txt:SetText(string.format("2. 闭环跑图顺序 (%d步)", sCount))
        coopCanvas.tabQuests.underline:SetShown(isQ)
        coopCanvas.tabQuests.activeBg:SetShown(isQ)
        coopCanvas.tabQuests.txt:SetTextColor(isQ and 1 or 0.72, isQ and 0.85 or 0.72, isQ and 0.15 or 0.78)

        coopCanvas.tabSteps.underline:SetShown(not isQ)
        coopCanvas.tabSteps.activeBg:SetShown(not isQ)
        coopCanvas.tabSteps.txt:SetTextColor((not isQ) and 1 or 0.72, (not isQ) and 0.85 or 0.72, (not isQ) and 0.15 or 0.78)
    elseif currentNav == "zonequests" then
        coopCanvas.sectionTitle:SetText("当前任务日志对齐")
        coopCanvas.subDesc:SetText("实时对比你与队友身上的全部普通任务与副本任务进度，漏接不一致项自动置顶高亮")
        coopCanvas.subTabBar:Hide()
    elseif currentNav == "outdoor" then
        coopCanvas.sectionTitle:SetText("野外精选双人挑战")
        coopCanvas.subDesc:SetText("跳过枯燥凑数任务，精选适合双猎人配合的精英首领、《无限》新Boss与名宠路线")
        coopCanvas.subTabBar:Hide()
    else
        coopCanvas.sectionTitle:SetText("双猎首领挑战榜")
        coopCanvas.subDesc:SetText("记录每次首领击破的真实战斗时长、连环控场次数与双猎趣味高光头衔")
        coopCanvas.subTabBar:Hide()
    end

    coopCanvas.listPane:ClearAllPoints()
    if activeDungeon then
        coopCanvas.listPane:SetPoint("TOPLEFT", coopCanvas.subTabBar, "BOTTOMLEFT", 0, -8)
    else
        coopCanvas.listPane:SetPoint("TOPLEFT", coopCanvas.headerBlock, "BOTTOMLEFT", 0, -8)
    end
    coopCanvas.listPane:SetPoint("BOTTOMRIGHT", coopCanvas, "BOTTOMRIGHT", -4, 4)

    local isStepView = (activeDungeon ~= nil and currentSubMode == "steps")
    if isStepView then
        rowH = fs * 3 + 34
    end

    local items = BuildDisplayRows()
    local usedVertical = 63 + 45 + 56 + (activeDungeon and 34 or 0) + 16
    local listH = math.max(120, panelH - usedVertical)
    local visibleRows = math.max(2, math.floor(listH / rowH))
    currentMaxOffset = math.max(0, #items - visibleRows)
    if scrollOffset > currentMaxOffset then
        scrollOffset = currentMaxOffset
    end

    local listContainer = coopCanvas.listContainer
    isSyncingSlider = true
    coopCanvas.scrollBar:SetMinMaxValues(0, currentMaxOffset)
    coopCanvas.scrollBar:SetValue(scrollOffset)
    isSyncingSlider = false

    listContainer:ClearAllPoints()
    listContainer:SetPoint("TOPLEFT", coopCanvas.listPane, "TOPLEFT", 0, 0)
    if currentMaxOffset > 0 then
        listContainer:SetPoint("BOTTOMRIGHT", coopCanvas.listPane, "BOTTOMRIGHT", -20, 0)
        coopCanvas.scrollBar:Show()
        coopCanvas.scrollUpBtn:Show()
        coopCanvas.scrollDownBtn:Show()
    else
        listContainer:SetPoint("BOTTOMRIGHT", coopCanvas.listPane, "BOTTOMRIGHT", -2, 0)
        coopCanvas.scrollBar:Hide()
        coopCanvas.scrollUpBtn:Hide()
        coopCanvas.scrollDownBtn:Hide()
    end

    for _, r in ipairs(rowPool) do
        r:Hide()
    end

    if #items == 0 then
        if currentNav == "records" then
            coopCanvas.emptyText:SetText("暂无首领击破记录，快去双刷第一个副本吧")
        elseif currentNav == "zonequests" then
            coopCanvas.emptyText:SetText("当前任务日志为空")
        else
            coopCanvas.emptyText:SetText("暂无条目")
        end
        coopCanvas.emptyText:Show()
    else
        coopCanvas.emptyText:Hide()
    end

    for slot = 1, visibleRows do
        local idx = scrollOffset + slot
        local item = items[idx]
        if not item then
            break
        end

        local row = rowPool[slot]
        if not row then
            row = CreateFrame("Button", nil, listContainer)
            row:RegisterForClicks("LeftButtonUp")
            row:EnableMouseWheel(true)
            row:SetScript("OnMouseWheel", OnWheel)

            local bg = row:CreateTexture(nil, "BACKGROUND")
            bg:SetAllPoints(row)
            row.bg = bg

            local hl = row:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints(row)
            hl:SetColorTexture(1.0, 0.92, 0.65, 0.08)

            local pCol = row:CreateFontString(nil, "OVERLAY")
            pCol:SetWidth(128)
            pCol:SetPoint("TOPRIGHT", row, "TOPRIGHT", -10, -7)
            pCol:SetJustifyH("LEFT")
            pCol:SetWordWrap(false)
            ns.ApplySoftShadow(pCol)
            row.pCol = pCol

            local myCol = row:CreateFontString(nil, "OVERLAY")
            myCol:SetWidth(108)
            myCol:SetPoint("RIGHT", pCol, "LEFT", -8, 0)
            myCol:SetJustifyH("LEFT")
            myCol:SetWordWrap(false)
            ns.ApplySoftShadow(myCol)
            row.myCol = myCol

            local line1Left = row:CreateFontString(nil, "OVERLAY")
            line1Left:SetPoint("TOPLEFT", row, "TOPLEFT", 12, -7)
            line1Left:SetJustifyH("LEFT")
            line1Left:SetWordWrap(false)
            ns.ApplySoftShadow(line1Left)
            row.line1Left = line1Left

            local midLine = row:CreateFontString(nil, "OVERLAY")
            midLine:SetPoint("TOPLEFT", line1Left, "BOTTOMLEFT", 0, -4)
            midLine:SetPoint("RIGHT", row, "RIGHT", -12, 0)
            midLine:SetJustifyH("LEFT")
            midLine:SetWordWrap(true)
            ns.ApplySoftShadow(midLine)
            row.midLine = midLine

            local line2 = row:CreateFontString(nil, "OVERLAY")
            line2:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 12, 7)
            line2:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -12, 7)
            line2:SetJustifyH("LEFT")
            line2:SetWordWrap(false)
            ns.ApplySoftShadow(line2)
            row.line2 = line2

            row:SetScript("OnEnter", function(self)
                if not self.itemData then return end
                local d = self.itemData
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                if d.kind == "quest" then
                    local q = d.quest
                    GameTooltip:AddLine("|cffffd100" .. q.name .. "|r")
                    GameTooltip:AddLine(string.format("接取NPC：%s (%s %.1f, %.1f)", q.giver or "?", q.loc or "", q.x or 0, q.y or 0), 0.9, 0.9, 0.95)
                    if q.tip then
                        GameTooltip:AddLine("攻略：" .. q.tip, 0.72, 0.90, 1.0, true)
                    end
                    GameTooltip:AddLine(" ")
                    GameTooltip:AddLine("左键：开启 3D 菱形导航找 NPC 接任务", 0.45, 0.95, 0.62)
                    GameTooltip:AddLine("Shift+左键：双人同步 3D 导航一起去接", 0.65, 0.85, 1.0)
                elseif d.kind == "zonequest" then
                    GameTooltip:AddLine("|cffffd100" .. tostring(d.title) .. "|r")
                    GameTooltip:AddLine("所属分类：" .. tostring(d.zone or "任务"), 0.85, 0.88, 0.94)
                    GameTooltip:AddLine(" ")
                    if d.myEntry and not d.pEntry and ns.partnerName then
                        GameTooltip:AddLine("左键：直接向身旁队友发起【共享任务】", 0.45, 0.95, 0.62)
                    elseif not d.myEntry and d.pEntry then
                        GameTooltip:AddLine("左键：在小队提醒队友共享，或导航去刚接取的位置", 0.65, 0.85, 1.0)
                    else
                        GameTooltip:AddLine("左键：尝试向小队共享该任务", 0.45, 0.95, 0.62)
                    end
                elseif d.kind == "step" then
                    GameTooltip:AddLine(string.format("|cffffd100第 %d 步：%s|r", d.stepIdx, d.step.title or ""))
                    GameTooltip:AddLine("走法：" .. (d.step.walk or ""), 0.92, 0.86, 0.72, true)
                    GameTooltip:AddLine("要点：" .. (d.step.todo or ""), 0.72, 0.90, 1.0, true)
                    if d.step.loot then
                        GameTooltip:AddLine("掉落心愿：" .. d.step.loot, 1.0, 0.74, 0.28, true)
                    end
                    GameTooltip:AddLine(" ")
                    GameTooltip:AddLine("左键：将双机侧边路牌同步切换到此步骤", 0.45, 0.95, 0.62)
                end
                GameTooltip:Show()
            end)
            row:SetScript("OnLeave", function() GameTooltip:Hide() end)

            row:SetScript("OnClick", function(self)
                local d = self.itemData
                if not d then return end
                if d.kind == "quest" and d.quest.mapID and d.quest.x and d.quest.y then
                    ns:SetCoopWaypoint(d.quest.mapID, d.quest.x, d.quest.y, d.quest.name .. " (" .. (d.quest.giver or "NPC") .. ")", IsShiftKeyDown(), nil)
                elseif d.kind == "zonequest" then
                    if d.myEntry then
                        if C_QuestLog and C_QuestLog.SetSelectedQuest and QuestLogPushQuest then
                            pcall(C_QuestLog.SetSelectedQuest, d.qid)
                            local okPush = pcall(QuestLogPushQuest)
                            if okPush then
                                ns:Print("已尝试向队友推送共享任务：《" .. tostring(d.title) .. "》")
                            end
                        end
                    elseif ns.lastMissedQuest and ns.lastMissedQuest.qid == d.qid then
                        ns:NavigateToMissedQuest()
                    elseif IsInGroup() then
                        local sendFn = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
                        if sendFn then
                            pcall(sendFn, "[双猎助手] 请在任务日志把《" .. tostring(d.title) .. "》点一下共享任务给我！", "PARTY")
                        end
                    end
                elseif d.kind == "step" then
                    ns:SetDungeonStep(d.dungeonKey, d.stepIdx, true)
                    ns:ToggleRouteTrackerManual(d.dungeonKey)
                end
            end)
            rowPool[slot] = row
        end

        row.itemData = item
        row:SetHeight(rowH - 4)
        row.line1Left:SetFont(STANDARD_TEXT_FONT, fs, "")
        row.myCol:SetFont(STANDARD_TEXT_FONT, math.max(11, fs - 1), "")
        row.pCol:SetFont(STANDARD_TEXT_FONT, math.max(11, fs - 1), "")
        row.midLine:SetFont(STANDARD_TEXT_FONT, math.max(11, fs - 2), "")
        row.line2:SetFont(STANDARD_TEXT_FONT, math.max(11, fs - 2), "")

        local dynMyW = math.max(112, math.ceil(fs * 7.6))
        local dynPW = math.max(138, math.ceil(fs * 9.2))
        row.myCol:SetWidth(dynMyW)
        row.pCol:SetWidth(dynPW)

        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", listContainer, "TOPLEFT", 0, -((slot - 1) * rowH))
        row:SetPoint("TOPRIGHT", listContainer, "TOPRIGHT", 0, -((slot - 1) * rowH))

        if item.kind == "quest" then
            local q = item.quest
            local mySt = self:GetLocalQuestState(q.id)
            local pSt = self:GetPartnerQuestState(q.id)
            local pLabel = self.partnerName or "队友"
            local mismatch = (pSt ~= nil) and ((mySt == "missing" and pSt ~= "missing") or (mySt ~= "missing" and pSt == "missing"))

            if mismatch then
                row.bg:SetColorTexture(0.42, 0.22, 0.05, 0.30)
            else
                row.bg:SetColorTexture(1, 1, 1, (idx % 2 == 0) and 0.035 or 0.012)
            end

            row.myCol:Show()
            row.midLine:Hide()
            row.line1Left:ClearAllPoints()
            row.line1Left:SetPoint("TOPLEFT", row, "TOPLEFT", 12, -7)
            row.line1Left:SetPoint("RIGHT", row.myCol, "LEFT", -10, 0)
            row.line2:ClearAllPoints()
            row.line2:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 12, 7)
            row.line2:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -12, 7)
            row.line2:SetWordWrap(false)

            local zPrefix = item.zoneBadge and ("|cff8e8e96[" .. item.zoneBadge:gsub("%s.*","") .. "]|r ") or ""
            row.line1Left:SetText(string.format("%s|cffffd100%s|r  |cff9a9aa4— %s (%s)|r", zPrefix, q.name, q.giver or "", q.loc or ""))
            row.myCol:SetText(FormatQuestStatusPill("我", mySt))
            row.pCol:SetText(FormatQuestStatusPill(pLabel, pSt))
            row.line2:SetText("|cffb8b8c2" .. (q.tip or "") .. "|r")

        elseif item.kind == "zonequest" then
            local pLabel = self.partnerName or "队友"
            if item.mismatch then
                row.bg:SetColorTexture(0.42, 0.22, 0.05, 0.32)
            else
                row.bg:SetColorTexture(1, 1, 1, (idx % 2 == 0) and 0.035 or 0.012)
            end

            row.myCol:Show()
            row.midLine:Hide()
            row.line1Left:ClearAllPoints()
            row.line1Left:SetPoint("TOPLEFT", row, "TOPLEFT", 12, -7)
            row.line1Left:SetPoint("RIGHT", row.myCol, "LEFT", -10, 0)
            row.line2:ClearAllPoints()
            row.line2:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 12, 7)
            row.line2:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -12, 7)
            row.line2:SetWordWrap(false)

            row.line1Left:SetText(string.format("|cff8e8e96[%s]|r  |cffffd100%s|r", item.zone or "区域", item.title or "任务"))
            row.myCol:SetText(FormatLiveProgPill("我", item.myEntry, true))
            row.pCol:SetText(FormatLiveProgPill(pLabel, item.pEntry, self.partnerName ~= nil))

            if item.mismatch then
                if item.myEntry and not item.pEntry then
                    row.line2:SetText("|cffffb84d队友尚未接取此任务 · 左键直接向队友发起【共享任务】|r")
                else
                    row.line2:SetText("|cffffb84d你尚未接取此任务 · 左键一键请求队友共享或导航前往接取点|r")
                end
            else
                row.line2:SetText("|cff9aa8b8双人进度实时对齐中 · 左键可尝试向小队共享该任务|r")
            end

        elseif item.kind == "step" then
            local st = item.step
            row.myCol:SetText("")
            row.myCol:Hide()
            row.midLine:Show()
            row.line1Left:ClearAllPoints()
            row.line1Left:SetPoint("TOPLEFT", row, "TOPLEFT", 12, -7)
            row.line1Left:SetPoint("RIGHT", row.pCol, "LEFT", -10, 0)

            if item.isCurrent then
                row.bg:SetColorTexture(0.42, 0.32, 0.08, 0.34)
                row.pCol:SetText(ns.ICONS.STAR .. " |cffffd100当前步骤|r")
            elseif item.isDone then
                row.bg:SetColorTexture(0.08, 0.28, 0.14, 0.22)
                row.pCol:SetText(ns.ICONS.READY .. " |cff5ce67e已完成|r")
            else
                row.bg:SetColorTexture(1, 1, 1, (idx % 2 == 0) and 0.035 or 0.012)
                row.pCol:SetText("|cff8e8e96待推进|r")
            end
            local lootInline = (st.loot and st.loot ~= "") and ("  |cffffb84d[" .. st.loot .. "]|r") or ""
            row.line1Left:SetText(string.format("|cffffd100第 %d 步 · %s|r", item.stepIdx, st.title or ""))
            row.midLine:SetText("|cffe6cfa0走法：|r|cffe8e8ec" .. (st.walk or "") .. "|r")
            row.line2:ClearAllPoints()
            row.line2:SetPoint("TOPLEFT", row.midLine, "BOTTOMLEFT", 0, -4)
            row.line2:SetPoint("RIGHT", row, "RIGHT", -12, 0)
            row.line2:SetWordWrap(true)
            row.line2:SetText("|cff9ec5e8要点：|r|cffc8c8d0" .. (st.todo or "") .. "|r" .. lootInline)

        elseif item.kind == "record" then
            local r = item.rec
            row.myCol:SetText("")
            row.myCol:Hide()
            row.midLine:Hide()
            row.line1Left:ClearAllPoints()
            row.line1Left:SetPoint("TOPLEFT", row, "TOPLEFT", 12, -7)
            row.line1Left:SetPoint("RIGHT", row.pCol, "LEFT", -10, 0)
            row.line2:ClearAllPoints()
            row.line2:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 12, 7)
            row.line2:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -12, 7)
            row.line2:SetWordWrap(false)

            row.bg:SetColorTexture(1, 1, 1, (idx % 2 == 0) and 0.035 or 0.012)
            local duoBadge = r.duo and (ns.ICONS.CROWN .. " |cffffd100[双猎双刷]|r ") or ""
            local tagBadge = r.tag and ("  |cff66ffbb[" .. r.tag .. "]|r") or ""
            row.line1Left:SetText(string.format("%s|cfff0e6d2%s|r%s", duoBadge, r.boss or "首领", tagBadge))
            row.pCol:SetText(string.format("|cff8e8e96%s|r", r.time or ""))
            row.line2:SetText(string.format("|cffb8b8c0战斗用时 %d秒  ·  队伍 %d人  ·  本场控场/陷阱 %d次|r", r.sec or 1, r.size or 2, r.traps or 0))
        end

        row:Show()
    end

    if suite and suite.SetFooterText then
        if activeDungeon and currentSubMode == "quests" then
            suite:SetFooterText("左键任务行：开启 3D 导航接任务    ·    Shift+左键：双人同步指路（黄底高亮表示两人接取状态不一致）")
        elseif activeDungeon then
            suite:SetFooterText("左键步骤行：双机同步切换侧边路牌进度    ·    副本内按 M 可查看闭环跑图路线")
        elseif currentNav == "zonequests" then
            suite:SetFooterText("左键不一致任务行：一键推送【共享任务】给身旁队友，或请求共享/开启导航")
        else
            suite:SetFooterText("左键条目开启 3D 导航    ·    Shift+左键同步路标给队友")
        end
    end
end

local function CreateCleanSubTab(parent, width, label)
    local btn = CreateFrame("Button", nil, parent)
    btn:SetSize(width, 26)

    local activeBg = btn:CreateTexture(nil, "BACKGROUND")
    activeBg:SetAllPoints(btn)
    activeBg:SetColorTexture(1.0, 0.82, 0.2, 0.10)
    activeBg:Hide()
    btn.activeBg = activeBg

    local hl = btn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(btn)
    hl:SetColorTexture(1.0, 0.88, 0.4, 0.08)

    local underline = btn:CreateTexture(nil, "ARTWORK")
    underline:SetHeight(2)
    underline:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 4, 0)
    underline:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -4, 0)
    underline:SetColorTexture(1.0, 0.82, 0.15, 0.95)
    underline:Hide()
    btn.underline = underline

    local txt = btn:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    txt:SetPoint("CENTER", btn, "CENTER", 0, 1)
    txt:SetText(label)
    ns.ApplySoftShadow(txt)
    btn.txt = txt

    return btn
end

local function BuildCoopCanvas(hostBody)
    local suite = _G.WowfHunterSuite
    coopCanvas = CreateFrame("Frame", nil, hostBody)
    coopCanvas:SetAllPoints(hostBody)
    coopCanvas:EnableMouseWheel(true)
    coopCanvas:SetScript("OnMouseWheel", OnWheel)

    -- 1. 统一 204px 左侧导航栏（纯业务章节，不含设置项）
    local navPane = suite:CreateStandardNavPane(coopCanvas)
    coopCanvas.navPane = navPane

    local function SelectNav(navKey, btn)
        currentNav = navKey
        if btn and btn.extra and btn.extra.key and ns.db then
            ns.db.activeDungeonKey = btn.extra.key
        end
        scrollOffset = 0
        ns:RefreshMainPanel()
    end

    navPane:AddHeader("副本章节", 1, 0)
    for _, d in ipairs(ns.DUNGEONS) do
        navPane:AddItem("dungeon:" .. d.key, d.navTitle or d.name, SelectNav, d)
    end

    navPane:AddHeader("同图与挑战", 2, 12)
    navPane:AddItem("zonequests", "当前任务对齐", SelectNav)
    navPane:AddItem("outdoor",    "精选双人挑战", SelectNav)
    navPane:AddItem("records",    "首领挑战榜",   SelectNav)

    -- 2. 右侧内容区头部（职责胶囊 + 副本动作按钮全部收纳在内容区内，不侵占顶栏！）
    local headerBlock = CreateFrame("Frame", nil, coopCanvas)
    headerBlock:SetHeight(48)
    headerBlock:SetPoint("TOPLEFT", navPane, "TOPRIGHT", 18, -6)
    headerBlock:SetPoint("TOPRIGHT", coopCanvas, "TOPRIGHT", -6, -6)
    coopCanvas.headerBlock = headerBlock

    local openTrackerBtn = suite.CreateNativeButton(headerBlock, 90, 22, "侧边路牌")
    openTrackerBtn:SetPoint("TOPRIGHT", headerBlock, "TOPRIGHT", 0, -1)
    openTrackerBtn:SetScript("OnClick", function()
        local dKey = currentNav:match("^dungeon:(.+)$")
        ns:ToggleRouteTrackerManual(dKey)
    end)
    coopCanvas.openTrackerBtn = openTrackerBtn

    local previewMapBtn = suite.CreateNativeButton(headerBlock, 90, 22, "副本地图")
    previewMapBtn:SetPoint("RIGHT", openTrackerBtn, "LEFT", -6, 0)
    previewMapBtn:SetScript("OnClick", function()
        local dKey = currentNav:match("^dungeon:(.+)$")
        if dKey and ns.OpenDungeonMapPreview then
            ns:OpenDungeonMapPreview(dKey)
        end
    end)
    previewMapBtn:SetScript("OnEnter", function(b)
        GameTooltip:SetOwner(b, "ANCHOR_TOP")
        GameTooltip:AddLine("查看副本高清平面图与闭环路线", 1, 0.82, 0)
        GameTooltip:AddLine("即使身处副本外也能提前预览每个首领房间与走法标点", 0.85, 0.92, 1.0, true)
        GameTooltip:Show()
    end)
    previewMapBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    coopCanvas.previewMapBtn = previewMapBtn

    local navEntranceBtn = suite.CreateNativeButton(headerBlock, 90, 22, "去副本门")
    navEntranceBtn:SetPoint("RIGHT", previewMapBtn, "LEFT", -6, 0)
    navEntranceBtn:SetScript("OnClick", function()
        local dKey = currentNav:match("^dungeon:(.+)$")
        local d = dKey and ns.DUNGEON_BY_KEY[dKey]
        if d and d.entrance then
            ns:SetCoopWaypoint(d.entrance.mapID, d.entrance.x, d.entrance.y, d.entrance.label, IsShiftKeyDown(), nil)
        end
    end)
    navEntranceBtn:SetScript("OnEnter", function(b)
        GameTooltip:SetOwner(b, "ANCHOR_TOP")
        GameTooltip:AddLine("开启前往副本入口的 3D 导航")
        GameTooltip:AddLine("Shift+左键：同步推送给身旁队友", 0.65, 0.85, 1.0)
        GameTooltip:Show()
    end)
    navEntranceBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    coopCanvas.navEntranceBtn = navEntranceBtn

    local clearRecBtn = suite.CreateNativeButton(headerBlock, 92, 22, "清空战绩")
    clearRecBtn:SetPoint("TOPRIGHT", headerBlock, "TOPRIGHT", 0, -1)
    clearRecBtn:SetScript("OnClick", function()
        if ns.db and ns.db.clearRecords then
            wipe(ns.db.clearRecords)
            PlaySound(856, "Master")
            ns:RefreshMainPanel()
            ns:Print("首领挑战榜记录已清空。")
        end
    end)
    coopCanvas.clearRecBtn = clearRecBtn

    local rolePillBtn = suite.CreateNativeButton(headerBlock, 146, 22, "我的职责")
    rolePillBtn:SetScript("OnClick", function()
        if not ns.db then return end
        local order = { auto = "tank", tank = "sniper", sniper = "auto" }
        ns.db.role = order[ns.db.role or "auto"] or "auto"
        PlaySound(856, "Master")
        if ns.SendFullCoopSync then ns:SendFullCoopSync() end
        if ns.RefreshSynergyHUD then ns:RefreshSynergyHUD() end
        if suite and suite.RefreshPeerStatusBanner then suite:RefreshPeerStatusBanner() end
        ns:RefreshMainPanel()
    end)
    rolePillBtn:SetScript("OnEnter", function(b)
        GameTooltip:SetOwner(b, "ANCHOR_TOP")
        GameTooltip:AddLine("切换我的双人职责位", 1, 0.82, 0)
        GameTooltip:AddLine("左键点击在【主坦控场位 / 重炮策应位 / 自动识别】之间切换，并实时同步给队友", 0.85, 0.92, 1.0, true)
        GameTooltip:Show()
    end)
    rolePillBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    coopCanvas.rolePillBtn = rolePillBtn

    local sectionTitle = headerBlock:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    sectionTitle:SetPoint("TOPLEFT", headerBlock, "TOPLEFT", 2, -1)
    sectionTitle:SetPoint("RIGHT", rolePillBtn, "LEFT", -10, 0)
    sectionTitle:SetJustifyH("LEFT")
    sectionTitle:SetWordWrap(false)
    ns.ApplySoftShadow(sectionTitle)
    coopCanvas.sectionTitle = sectionTitle

    local subDesc = headerBlock:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    subDesc:SetPoint("BOTTOMLEFT", headerBlock, "BOTTOMLEFT", 2, 2)
    subDesc:SetPoint("BOTTOMRIGHT", headerBlock, "BOTTOMRIGHT", -4, 2)
    subDesc:SetJustifyH("LEFT")
    subDesc:SetWordWrap(false)
    subDesc:SetTextColor(0.76, 0.78, 0.84)
    ns.ApplySoftShadow(subDesc)
    coopCanvas.subDesc = subDesc

    -- 3. 副本章节二级标签栏
    local subTabBar = CreateFrame("Frame", nil, coopCanvas)
    subTabBar:SetHeight(28)
    subTabBar:SetPoint("TOPLEFT", headerBlock, "BOTTOMLEFT", 0, -4)
    subTabBar:SetPoint("TOPRIGHT", headerBlock, "BOTTOMRIGHT", 0, -4)
    coopCanvas.subTabBar = subTabBar

    local stLine = subTabBar:CreateTexture(nil, "BORDER")
    stLine:SetHeight(1)
    stLine:SetPoint("BOTTOMLEFT", subTabBar, "BOTTOMLEFT", 0, 0)
    stLine:SetPoint("BOTTOMRIGHT", subTabBar, "BOTTOMRIGHT", 0, 0)
    stLine:SetColorTexture(0.35, 0.30, 0.20, 0.6)

    local tabQuests = CreateCleanSubTab(subTabBar, 170, "1. 战前任务对齐")
    tabQuests:SetPoint("BOTTOMLEFT", subTabBar, "BOTTOMLEFT", 0, 1)
    tabQuests:SetScript("OnClick", function()
        currentSubMode = "quests"
        scrollOffset = 0
        PlaySound(856, "Master")
        ns:RefreshMainPanel()
    end)
    coopCanvas.tabQuests = tabQuests

    local tabSteps = CreateCleanSubTab(subTabBar, 170, "2. 闭环跑图顺序")
    tabSteps:SetPoint("LEFT", tabQuests, "RIGHT", 8, 0)
    tabSteps:SetScript("OnClick", function()
        currentSubMode = "steps"
        scrollOffset = 0
        PlaySound(856, "Master")
        ns:RefreshMainPanel()
    end)
    coopCanvas.tabSteps = tabSteps

    -- 4. 虚拟滚动列表
    local listPane = CreateFrame("Frame", nil, coopCanvas)
    listPane:EnableMouse(true)
    listPane:EnableMouseWheel(true)
    listPane:SetScript("OnMouseWheel", OnWheel)
    coopCanvas.listPane = listPane

    local listContainer = CreateFrame("Frame", nil, listPane)
    listContainer:EnableMouse(true)
    listContainer:EnableMouseWheel(true)
    listContainer:SetScript("OnMouseWheel", OnWheel)
    coopCanvas.listContainer = listContainer

    local upBtn = CreateFrame("Button", nil, listPane)
    upBtn:SetSize(12, 10)
    upBtn:SetPoint("TOPRIGHT", listPane, "TOPRIGHT", -2, -2)
    local upTex = upBtn:CreateTexture(nil, "ARTWORK")
    upTex:SetAllPoints(upBtn)
    if ns.HasAtlas("minimal-scrollbar-small-arrow-top") then
        upTex:SetAtlas("minimal-scrollbar-small-arrow-top", false)
    else
        upTex:SetTexture("Interface\\Buttons\\UI-ScrollBar-ScrollUpButton-Up")
    end
    upBtn:SetScript("OnClick", function() SetScroll(scrollOffset - 1) end)
    coopCanvas.scrollUpBtn = upBtn

    local downBtn = CreateFrame("Button", nil, listPane)
    downBtn:SetSize(12, 10)
    downBtn:SetPoint("BOTTOMRIGHT", listPane, "BOTTOMRIGHT", -2, 2)
    local downTex = downBtn:CreateTexture(nil, "ARTWORK")
    downTex:SetAllPoints(downBtn)
    if ns.HasAtlas("minimal-scrollbar-small-arrow-bottom") then
        downTex:SetAtlas("minimal-scrollbar-small-arrow-bottom", false)
    else
        downTex:SetTexture("Interface\\Buttons\\UI-ScrollBar-ScrollDownButton-Up")
    end
    downBtn:SetScript("OnClick", function() SetScroll(scrollOffset + 1) end)
    coopCanvas.scrollDownBtn = downBtn

    local scrollBar = CreateFrame("Slider", "HunterCoopMainScrollBar", listPane)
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
    if ns.HasAtlas("minimal-scrollbar-small-thumb-middle") then
        thumb:SetAtlas("minimal-scrollbar-small-thumb-middle", false)
    else
        thumb:SetColorTexture(0.68, 0.54, 0.28, 0.92)
    end
    scrollBar:SetThumbTexture(thumb)
    scrollBar:SetScript("OnMouseWheel", OnWheel)
    scrollBar:SetScript("OnValueChanged", function(_, v)
        if not isSyncingSlider then SetScroll(v) end
    end)
    coopCanvas.scrollBar = scrollBar

    local emptyText = listContainer:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    emptyText:SetPoint("CENTER", listContainer, "CENTER", 0, 0)
    ns.ApplySoftShadow(emptyText)
    coopCanvas.emptyText = emptyText

    coopCanvas:HookScript("OnShow", function()
        if ns.SendFullCoopSync then ns:SendFullCoopSync() end
    end)

    return coopCanvas
end

function ns:InitCoopCanvas()
    local suite = _G.WowfHunterSuite
    if not suite or not suite.RegisterCanvas then
        return
    end
    suite:RegisterCanvas("coop", BuildCoopCanvas, function()
        ns:RefreshMainPanel()
    end)
end

function ns:ToggleMainPanel(navOverride)
    local suite = _G.WowfHunterSuite
    if not suite or not suite.SwitchTab then
        return
    end
    if navOverride == "settings" then
        suite:SwitchTab("settings", "coop")
        return
    end
    if navOverride then
        currentNav = navOverride
        scrollOffset = 0
        suite:SwitchTab("coop")
        return
    end
    if self:IsCoopCanvasVisible() then
        if _G.WowfHunterFrame then _G.WowfHunterFrame:Hide() end
    else
        self:FocusActiveDungeonStep()
        suite:SwitchTab("coop")
    end
end
