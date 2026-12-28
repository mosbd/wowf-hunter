local _, ns = ...

local questCanvas
local rowPool = {}
local currentCategory = "curzone" -- "curzone" | "mismatch" | "dungeon" | "all" | "outdoor" | "zone:<name>"
local scrollOffset = 0
local currentMaxOffset = 0
local isSyncingSlider = false

-- 记录折叠状态：左栏“按区域分类”大组 + 右表内联分组头
local navZoneGroupCollapsed = false
local inlineCollapsed = {} -- [groupId] = bool (true=折叠, false=展开)

local function ReadQuestSyncStatus()
    if ns.GetQuestSyncStatus then
        return ns:GetQuestSyncStatus()
    end
    return {
        connected = (ns.partnerName ~= nil),
        synced = (ns.lastPartnerQuestSyncAt ~= nil),
        receiving = false,
        received = 0,
        total = 0,
        sending = false,
    }
end

local function FormatQuestSyncButtonLabel(st)
    st = st or ReadQuestSyncStatus()
    if st.receiving and (st.total or 0) > 0 then
        return "同步中(" .. tostring(st.received or 0) .. "/" .. tostring(st.total) .. ")"
    end
    if st.receiving or st.sending or (st.connected and not st.synced) then
        return "同步中..."
    end
    return "刷新同步"
end
ns.FormatQuestSyncButtonLabel = FormatQuestSyncButtonLabel

local function FormatMismatchEmptyText()
    local st = ReadQuestSyncStatus()
    if not st.connected then
        return "尚未连接到队友（组队后自动实时核对漏接任务）"
    end
    if not st.synced then
        return "正在同步队友任务日志，完成后会显示真实漏接与差异"
    end
    return "太棒了！你们两人的任务接取与完成状态 100% 同步！"
end
ns.FormatMismatchEmptyText = FormatMismatchEmptyText

local function FitSyncNowBtnWidth(btn, label)
    if not btn then
        return
    end
    local minW = (label == "刷新同步") and 88 or 120
    local fsObj = btn.GetFontString and btn:GetFontString() or btn.Text
    local textW = (fsObj and fsObj.GetStringWidth and fsObj:GetStringWidth()) or 0
    local width = math.max(minW, math.ceil((textW or 0) + 26))
    if btn.SetWidth then
        btn:SetWidth(width)
    elseif btn.SetSize then
        btn:SetSize(width, 22)
    end
end

local function FormatLiveProgPill(whoLabel, entry, isConnected, partnerSyncPending)
    if not isConnected then
        return string.format("%s |cff888892%s:待连线|r", ns.ICONS.WAITING, whoLabel)
    end
    if not entry then
        if partnerSyncPending then
            return ns.ICONS.WAITING .. " |cff888892" .. whoLabel .. ":同步中...|r"
        end
        return string.format("%s %s:|cffff6666未接|r", ns.ICONS.NOTREADY, whoLabel)
    end
    if entry.ready or entry.prog == "可交!" then
        return string.format("%s %s:|cff5ce67e可交!|r", ns.ICONS.READY, whoLabel)
    end
    return string.format("%s %s:|cffffd100%s|r", ns.ICONS.READY, whoLabel, entry.prog or "已接")
end
ns.FormatLiveProgPill = FormatLiveProgPill

local function FormatStaticQuestPill(whoLabel, st)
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

local function ZoneMatchesCurrent(questZone, curZone)
    if not questZone or not curZone or curZone == "" then
        return false
    end
    return questZone == curZone
        or questZone:find(curZone, 1, true) ~= nil
        or curZone:find(questZone, 1, true) ~= nil
end

local function IsDungeonCategoryZone(zoneName, qid, myEntry)
    if myEntry and myEntry.isDungeon then
        return true
    end
    if qid and ns.DUNGEON_QUEST_MAP and ns.DUNGEON_QUEST_MAP[qid] then
        return true
    end
    if zoneName and ns.DUNGEONS then
        for _, d in ipairs(ns.DUNGEONS) do
            if zoneName == d.name or zoneName:find(d.name, 1, true) then
                return true
            end
        end
    end
    return false
end

-- 汇总并分类你与队友当前的全部已接任务
local function AnalyzeUnionQuests()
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
    local connected = (ns.partnerName ~= nil)
    local syncSt = ReadQuestSyncStatus()
    local partnerSyncPending = connected and not syncSt.synced

    local allItems = {}
    local byZone = {}
    local zoneOrder = {}
    local curZoneItems = {}
    local missedItems = {}
    local diffItems = {}
    local dungeonItems = {}
    local pushableMissed = {}

    for _, qid in ipairs(unionIds) do
        local me = myById[qid]
        local pe = ns.partnerActiveQuests and ns.partnerActiveQuests[qid] or nil
        if not me and ns.EvaluateActiveQuestByID then
            me = ns:EvaluateActiveQuestByID(qid, pe and pe.title, pe and pe.zone, nil)
            if me then
                myById[qid] = me
                if ns.RememberMyQuestMeta then
                    ns:RememberMyQuestMeta(qid, me.title, me.zone, me.isDungeon)
                end
            end
        end
        local zone = (me and me.zone) or (pe and pe.zone) or "其他任务"
        local title = (me and me.title) or (pe and pe.title) or ("任务#" .. tostring(qid))
        local hint = (me and me.hint) or (pe and pe.hint) or nil
        if (not hint or hint == "") and ns.GetQuestObjectiveHint then
            hint = ns:GetQuestObjectiveHint(qid)
        end
        local pReady = pe and (pe.ready or pe.prog == "可交!") or false
        local mReady = me and (me.ready or me.prog == "可交!") or false

        local isMissingOne = connected and (not partnerSyncPending) and ((me == nil and pe ~= nil) or (me ~= nil and pe == nil))
        local isProgGap = connected and (not partnerSyncPending) and (me ~= nil and pe ~= nil) and (mReady ~= pReady)
        local inCurZone = ZoneMatchesCurrent(zone, curZone)
        local isDungeon = IsDungeonCategoryZone(zone, qid, me)
        local ignored = ns.IsQuestIgnored and ns:IsQuestIgnored(qid) or false
        local myDone = ns.IsLocalQuestCompleted and ns:IsLocalQuestCompleted(qid) or false
        local partnerDone = ns.IsPartnerQuestCompleted and ns:IsPartnerQuestCompleted(qid) or false
        local myPushable = me and (me.pushable ~= false)
        if me and ns.IsQuestPushable then
            myPushable = ns:IsQuestPushable(qid)
            me.pushable = myPushable
        end
        local partnerPushable = (pe == nil) or (pe.pushable ~= false)
        local unshareable = (me ~= nil and myPushable == false) or (pe ~= nil and partnerPushable == false)
        local shareFail = ns.GetQuestShareFail and ns:GetQuestShareFail(qid) or nil
        local suppressMiss = ignored or myDone or partnerDone or unshareable
            or (shareFail and shareFail.permanent)
            or (ns.ShouldSuppressMissedQuest and ns:ShouldSuppressMissedQuest(qid, pe))
        local treatAsMissed = isMissingOne and not suppressMiss

        local item = {
            kind = "livequest",
            qid = qid,
            title = title,
            hint = hint,
            displayTitle = title,
            zone = zone,
            myEntry = me,
            pEntry = pe,
            mismatch = treatAsMissed,
            rawMissing = isMissingOne,
            progGap = isProgGap and not ignored,
            inCurZone = inCurZone,
            isDungeon = isDungeon,
            ignored = ignored,
            unshareable = unshareable,
            myDone = myDone,
            partnerDone = partnerDone,
            shareFail = shareFail,
        }

        allItems[#allItems + 1] = item
        if not byZone[zone] then
            byZone[zone] = { name = zone, items = {}, mismatchCnt = 0, inCur = inCurZone }
            zoneOrder[#zoneOrder + 1] = zone
        end
        byZone[zone].items[#byZone[zone].items + 1] = item
        if treatAsMissed then
            byZone[zone].mismatchCnt = byZone[zone].mismatchCnt + 1
            missedItems[#missedItems + 1] = item
            if me ~= nil and pe == nil and myPushable ~= false then
                local fail = shareFail
                if not fail or not fail.permanent then
                    pushableMissed[#pushableMissed + 1] = item
                end
            end
        end
        if treatAsMissed or (isProgGap and not ignored) then
            diffItems[#diffItems + 1] = item
        end
        if inCurZone then
            curZoneItems[#curZoneItems + 1] = item
        end
        if isDungeon then
            dungeonItems[#dungeonItems + 1] = item
        end
    end

    local titleCount = {}
    for _, item in ipairs(allItems) do
        titleCount[item.title] = (titleCount[item.title] or 0) + 1
    end
    for _, item in ipairs(allItems) do
        local duplicate = (titleCount[item.title] or 0) > 1
        item.duplicateTitle = duplicate
        if ns.FormatQuestDisplayTitle then
            item.displayTitle = ns:FormatQuestDisplayTitle(item.title, item.qid, item.hint, duplicate)
        elseif duplicate then
            item.displayTitle = tostring(item.title) .. "  #" .. tostring(item.qid)
        else
            item.displayTitle = item.title
        end
    end

    local function SortQuestItems(list)
        table.sort(list, function(a, b)
            if a.mismatch ~= b.mismatch then return a.mismatch end
            if a.progGap ~= b.progGap then return a.progGap end
            if a.title ~= b.title then return a.title < b.title end
            return a.qid < b.qid
        end)
    end

    SortQuestItems(allItems)
    SortQuestItems(curZoneItems)
    SortQuestItems(missedItems)
    SortQuestItems(diffItems)
    SortQuestItems(dungeonItems)
    for _, zGroup in pairs(byZone) do
        SortQuestItems(zGroup.items)
    end

    table.sort(zoneOrder, function(za, zb)
        local ga, gb = byZone[za], byZone[zb]
        if ga.inCur ~= gb.inCur then return ga.inCur end
        local ma, mb = (ga.mismatchCnt > 0), (gb.mismatchCnt > 0)
        if ma ~= mb then return ma end
        return za < zb
    end)

    return {
        curZone = curZone,
        allItems = allItems,
        byZone = byZone,
        zoneOrder = zoneOrder,
        curZoneItems = curZoneItems,
        missedItems = missedItems,
        diffItems = diffItems,
        dungeonItems = dungeonItems,
        pushableMissed = pushableMissed,
    }
end

ns.AnalyzeUnionQuests = AnalyzeUnionQuests

function ns:GetQuestMismatchCount()
    if not self.partnerName then
        return 0
    end
    local data = AnalyzeUnionQuests()
    return #(data.missedItems or {})
end

function ns:IsQuestCanvasVisible()
    local suite = _G.WowfHunterSuite
    return suite and suite.IsTabVisible and suite:IsTabVisible("quests")
end

local function GetQuestCanvasMetrics()
    local suite = _G.WowfHunterSuite
    local fs, panelW, panelH = 14, 860, 560
    if suite and suite.GetShellMetrics then
        fs, panelW, panelH = suite:GetShellMetrics()
    end
    if _G.WowfHunterFrame and _G.WowfHunterFrame:IsShown() then
        panelW = math.floor((_G.WowfHunterFrame:GetWidth() or panelW) + 0.5)
        panelH = math.floor((_G.WowfHunterFrame:GetHeight() or panelH) + 0.5)
    end
    local rowH = fs + 30
    return fs, panelW, panelH, rowH
end

local function SetQuestScroll(val)
    local clamped = math.max(0, math.min(math.floor((val or 0) + 0.5), currentMaxOffset))
    if clamped ~= scrollOffset then
        scrollOffset = clamped
        ns:RefreshQuestPanel()
    elseif questCanvas and questCanvas.scrollBar and not isSyncingSlider then
        isSyncingSlider = true
        questCanvas.scrollBar:SetValue(scrollOffset)
        isSyncingSlider = false
    end
end

local function OnQuestWheel(_, delta)
    SetQuestScroll(scrollOffset - (delta * 2))
end

local function AppendGroupWithCollapse(outRows, groupId, titleText, items, defaultCollapsed)
    if not items or #items == 0 then
        return
    end
    local isCol = inlineCollapsed[groupId]
    if isCol == nil then
        isCol = (defaultCollapsed == true)
    end
    outRows[#outRows + 1] = {
        kind = "group_hdr",
        groupId = groupId,
        title = titleText,
        count = #items,
        collapsed = isCol,
    }
    if not isCol then
        for _, it in ipairs(items) do
            outRows[#outRows + 1] = it
        end
    end
end

local function ParseBracketRange(zoneTitle)
    local lo, hi = tostring(zoneTitle or ""):match("(%d+)[^%d]+(%d+)级")
    return tonumber(lo) or 1, tonumber(hi) or 60
end

local function BuildQuestDisplayRows(analysis)
    local rows = {}
    local targetZone = currentCategory:match("^zone:(.+)$")

    if targetZone then
        local zg = analysis.byZone[targetZone]
        if zg then
            for _, it in ipairs(zg.items) do
                rows[#rows + 1] = it
            end
        end
        return rows
    end

    if currentCategory == "curzone" then
        -- 默认视角：若有漏接任务，自动在最顶部醒目置顶提醒！
        if #analysis.missedItems > 0 then
            AppendGroupWithCollapse(
                rows,
                "cur_pinned_miss",
                string.format("|cffffb84d漏接 %d|r", #analysis.missedItems),
                analysis.missedItems,
                false
            )
        end
        local czLabel = (analysis.curZone ~= "" and analysis.curZone) or "当前区域"
        if #analysis.curZoneItems > 0 then
            local nonDupCur = {}
            local missedSet = {}
            for _, m in ipairs(analysis.missedItems) do missedSet[m.qid] = true end
            for _, c in ipairs(analysis.curZoneItems) do
                if not missedSet[c.qid] then
                    nonDupCur[#nonDupCur + 1] = c
                end
            end
            if #nonDupCur > 0 then
                if #analysis.missedItems > 0 then
                    AppendGroupWithCollapse(rows, "cur_zone_list", "当前所在区域 · " .. czLabel, nonDupCur, false)
                else
                    for _, c in ipairs(nonDupCur) do
                        rows[#rows + 1] = c
                    end
                end
            end
        end
    elseif currentCategory == "mismatch" then
        for _, it in ipairs(analysis.diffItems) do
            rows[#rows + 1] = it
        end
    elseif currentCategory == "dungeon" then
        for _, it in ipairs(analysis.dungeonItems) do
            rows[#rows + 1] = it
        end
    elseif currentCategory == "all" then
        -- 全部任务视图：按区域可折叠分组，默认仅展开“当前区域”与“含漏接差异的区域”，远方旧任务自动折叠！
        for _, zName in ipairs(analysis.zoneOrder) do
            local zg = analysis.byZone[zName]
            if zg and #zg.items > 0 then
                local defFold = (not zg.inCur) and (zg.mismatchCnt == 0)
                local hdrLabel = zName
                AppendGroupWithCollapse(rows, "all_zone:" .. zName, hdrLabel, zg.items, defFold)
            end
        end
    elseif currentCategory == "outdoor" then
        local myLvl = UnitLevel("player") or 18
        for idx, z in ipairs(ns.FEATURED_OUTDOOR or {}) do
            local lo, hi = ParseBracketRange(z.zoneName)
            local inRange = (myLvl >= (lo - 3)) and (myLvl <= (hi + 5))
            local fItems = {}
            for _, q in ipairs(z.quests or {}) do
                fItems[#fItems + 1] = { kind = "featured", quest = q, zoneBadge = z.zoneName }
            end
            AppendGroupWithCollapse(rows, "outdoor:" .. tostring(idx), z.zoneName, fItems, not inRange)
        end
    end

    return rows
end

function ns:RefreshQuestPanel()
    if not questCanvas or not self:IsQuestCanvasVisible() then
        return
    end

    local suite = _G.WowfHunterSuite
    local fs, _, panelH, rowH = GetQuestCanvasMetrics()
    local analysis = AnalyzeUnionQuests()

    -- 若当前选中的具体区域在交完任务后已清空，平滑退回“当前所在区域”
    local selZone = currentCategory:match("^zone:(.+)$")
    if selZone and not analysis.byZone[selZone] then
        currentCategory = "curzone"
        scrollOffset = 0
    end

    -- 1. 构建左栏两段式分类导航树（智能视图 + 动态区域分类）
    local totalFeatured = 0
    for _, z in ipairs(ns.FEATURED_OUTDOOR or {}) do
        totalFeatured = totalFeatured + #(z.quests or {})
    end

    local diffCnt = #analysis.diffItems
    local diffBadge = (diffCnt > 0) and ("|cffffb84d" .. tostring(diffCnt) .. "|r") or "0"

    local smartItems = {
        { key = "curzone",  title = "当前所在区域", badge = tostring(#analysis.curZoneItems) },
        { key = "mismatch", title = "漏接与差异",   badge = diffBadge },
        { key = "dungeon",  title = "副本关联任务", badge = tostring(#analysis.dungeonItems) },
        { key = "all",      title = "全部已接任务", badge = tostring(#analysis.allItems) },
        { key = "outdoor",  title = "精选双人挑战", badge = tostring(totalFeatured) },
    }

    local zoneItems = {}
    for _, zName in ipairs(analysis.zoneOrder) do
        local zg = analysis.byZone[zName]
        local zBadge = (zg.mismatchCnt > 0)
            and string.format("|cffffb84d!%d|r/%d", zg.mismatchCnt, #zg.items)
            or tostring(#zg.items)
        zoneItems[#zoneItems + 1] = {
            key = "zone:" .. zName,
            title = zName,
            badge = zBadge,
        }
    end

    local treeSections = {
        { id = "smart", title = "智能筛选", headerIdx = 1, collapsible = false, items = smartItems },
    }
    if #zoneItems > 0 then
        treeSections[#treeSections + 1] = {
            id = "zones",
            title = "按区域分类",
            headerIdx = 2,
            collapsible = true,
            collapsed = navZoneGroupCollapsed,
            badge = tostring(#zoneItems) .. "区",
            items = zoneItems,
        }
    end

    questCanvas.navPane:RenderTree(
        treeSections,
        currentCategory,
        function(pickedKey)
            currentCategory = pickedKey
            scrollOffset = 0
            ns:RefreshQuestPanel()
        end,
        function(groupId, nextCol)
            if groupId == "zones" then
                navZoneGroupCollapsed = nextCol
                ns:RefreshQuestPanel()
            end
        end
    )

    -- 2. 刷新右侧头部标题、统计摘要与快捷推送按钮
    local syncLabel = FormatQuestSyncButtonLabel()
    questCanvas.syncNowBtn:SetText(syncLabel)
    FitSyncNowBtnWidth(questCanvas.syncNowBtn, syncLabel)

    local pushList = analysis.pushableMissed
    if #pushList > 0 then
        questCanvas.pushMissedBtn:SetText(string.format("推送漏接(%d)", #pushList))
        questCanvas.pushMissedBtn._pushItem = pushList[1]
        questCanvas.pushMissedBtn:Show()
        questCanvas.syncNowBtn:ClearAllPoints()
        questCanvas.syncNowBtn:SetPoint("RIGHT", questCanvas.pushMissedBtn, "LEFT", -6, 0)
    else
        questCanvas.pushMissedBtn._pushItem = nil
        questCanvas.pushMissedBtn:Hide()
        questCanvas.syncNowBtn:ClearAllPoints()
        questCanvas.syncNowBtn:SetPoint("TOPRIGHT", questCanvas.headerBlock, "TOPRIGHT", 0, -1)
    end

    if questCanvas.subDesc then
        questCanvas.subDesc:SetText("")
        questCanvas.subDesc:Hide()
    end

    local zPicked = currentCategory:match("^zone:(.+)$")
    if zPicked then
        questCanvas.sectionTitle:SetText(zPicked)
    elseif currentCategory == "curzone" then
        local cz = (analysis.curZone ~= "" and analysis.curZone) or "当前区域"
        questCanvas.sectionTitle:SetText(cz)
    elseif currentCategory == "mismatch" then
        questCanvas.sectionTitle:SetText("漏接与差异")
    elseif currentCategory == "dungeon" then
        questCanvas.sectionTitle:SetText("副本关联任务")
    elseif currentCategory == "outdoor" then
        questCanvas.sectionTitle:SetText("精选双人挑战")
    else
        questCanvas.sectionTitle:SetText("全部已接任务")
    end

    -- 3. 刷新右侧虚拟滚动列表
    local items = BuildQuestDisplayRows(analysis)
    local listH = math.max(120, panelH - 63 - 45 - 38 - 16)
    local visibleRows = math.max(3, math.floor(listH / rowH))
    currentMaxOffset = math.max(0, #items - visibleRows)
    if scrollOffset > currentMaxOffset then
        scrollOffset = currentMaxOffset
    end

    local listContainer = questCanvas.listContainer
    isSyncingSlider = true
    questCanvas.scrollBar:SetMinMaxValues(0, currentMaxOffset)
    questCanvas.scrollBar:SetValue(scrollOffset)
    isSyncingSlider = false

    listContainer:ClearAllPoints()
    listContainer:SetPoint("TOPLEFT", questCanvas.listPane, "TOPLEFT", 0, 0)
    if currentMaxOffset > 0 then
        listContainer:SetPoint("BOTTOMRIGHT", questCanvas.listPane, "BOTTOMRIGHT", -20, 0)
        questCanvas.scrollBar:Show()
        questCanvas.scrollUpBtn:Show()
        questCanvas.scrollDownBtn:Show()
    else
        listContainer:SetPoint("BOTTOMRIGHT", questCanvas.listPane, "BOTTOMRIGHT", -2, 0)
        questCanvas.scrollBar:Hide()
        questCanvas.scrollUpBtn:Hide()
        questCanvas.scrollDownBtn:Hide()
    end

    for _, r in ipairs(rowPool) do
        r:Hide()
    end

    if #items == 0 then
        if currentCategory == "curzone" then
            questCanvas.emptyText:SetText("当前所在区域暂无已接任务（可在左侧点选具体地图区域或【全部已接任务】查看）")
        elseif currentCategory == "mismatch" then
            questCanvas.emptyText:SetText(FormatMismatchEmptyText())
        elseif currentCategory == "dungeon" then
            questCanvas.emptyText:SetText("任务日志中暂无已接的副本任务（可切到顶部【副本导游】查看战前接任务清单）")
        else
            questCanvas.emptyText:SetText("暂无任务条目")
        end
        questCanvas.emptyText:Show()
    else
        questCanvas.emptyText:Hide()
    end

    local pLabel = self.partnerName or "队友"
    local partnerSyncPending = (self.partnerName ~= nil) and not ReadQuestSyncStatus().synced

    for slot = 1, visibleRows do
        local idx = scrollOffset + slot
        local item = items[idx]
        if not item then
            break
        end

        local row = rowPool[slot]
        if not row then
            row = CreateFrame("Button", nil, listContainer)
            row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
            row:EnableMouseWheel(true)
            row:SetScript("OnMouseWheel", OnQuestWheel)

            local bg = row:CreateTexture(nil, "BACKGROUND")
            bg:SetAllPoints(row)
            row.bg = bg

            local leftAccent = row:CreateTexture(nil, "BORDER")
            leftAccent:SetWidth(3)
            leftAccent:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
            leftAccent:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
            leftAccent:Hide()
            row.leftAccent = leftAccent

            local hl = row:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints(row)
            hl:SetColorTexture(1.0, 0.92, 0.65, 0.08)

            local pCol = row:CreateFontString(nil, "OVERLAY")
            pCol:SetPoint("TOPRIGHT", row, "TOPRIGHT", -10, -7)
            pCol:SetJustifyH("LEFT")
            pCol:SetWordWrap(false)
            ns.ApplySoftShadow(pCol)
            row.pCol = pCol

            local myCol = row:CreateFontString(nil, "OVERLAY")
            myCol:SetPoint("RIGHT", pCol, "LEFT", -8, 0)
            myCol:SetJustifyH("LEFT")
            myCol:SetWordWrap(false)
            ns.ApplySoftShadow(myCol)
            row.myCol = myCol

            local line1Left = row:CreateFontString(nil, "OVERLAY")
            line1Left:SetJustifyH("LEFT")
            line1Left:SetWordWrap(false)
            ns.ApplySoftShadow(line1Left)
            row.line1Left = line1Left

            local line2 = row:CreateFontString(nil, "OVERLAY")
            line2:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 12, 6)
            line2:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -12, 6)
            line2:SetJustifyH("LEFT")
            line2:SetWordWrap(false)
            ns.ApplySoftShadow(line2)
            row.line2 = line2

            local foldBadge = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            foldBadge:SetPoint("RIGHT", row, "RIGHT", -12, 0)
            foldBadge:SetJustifyH("RIGHT")
            ns.ApplySoftShadow(foldBadge)
            row.foldBadge = foldBadge

            row:SetScript("OnEnter", function(rSelf)
                local d = rSelf.itemData
                if not d or d.kind == "group_hdr" then return end
                GameTooltip:SetOwner(rSelf, "ANCHOR_RIGHT")
                if d.kind == "livequest" then
                    GameTooltip:AddLine("|cffffd100" .. tostring(d.displayTitle or d.title) .. "|r")
                    GameTooltip:AddLine("任务编号：#" .. tostring(d.qid or "?"), 0.85, 0.88, 0.94)
                    if d.hint and d.hint ~= "" then
                        GameTooltip:AddLine("目标：" .. tostring(d.hint), 0.78, 0.90, 1.0, true)
                    end
                    GameTooltip:AddLine("所属区域：" .. tostring(d.zone or "任务"), 0.85, 0.88, 0.94)
                    if d.unshareable then
                        GameTooltip:AddLine("[不可共享] 需各自找 NPC 接取", 0.72, 0.72, 0.76, true)
                    elseif d.myDone then
                        GameTooltip:AddLine("你已交过此阶段", 0.45, 0.95, 0.62)
                    elseif d.partnerDone then
                        GameTooltip:AddLine("对方已交过此阶段", 0.45, 0.95, 0.62)
                    elseif d.shareFail and d.shareFail.reason then
                        GameTooltip:AddLine(tostring(d.shareFail.reason), 0.95, 0.72, 0.35)
                    end
                    if d.ignored then
                        GameTooltip:AddLine("已忽略漏接提醒", 0.62, 0.62, 0.68)
                    end
                elseif d.kind == "featured" then
                    local q = d.quest
                    GameTooltip:AddLine("|cffffd100" .. tostring(q.name) .. "|r")
                    GameTooltip:AddLine(string.format("位置：%s (%s %.1f, %.1f)", q.giver or "?", q.loc or "", q.x or 0, q.y or 0), 0.9, 0.9, 0.95)
                    if q.tip then
                        GameTooltip:AddLine("要点：" .. q.tip, 0.72, 0.90, 1.0, true)
                    end
                end
                GameTooltip:Show()
            end)
            row:SetScript("OnLeave", function() GameTooltip:Hide() end)

            row:SetScript("OnClick", function(rSelf, button)
                local d = rSelf.itemData
                if not d then return end
                if d.kind == "group_hdr" then
                    inlineCollapsed[d.groupId] = not d.collapsed
                    PlaySound(856, "Master")
                    ns:RefreshQuestPanel()
                elseif d.kind == "livequest" then
                    if button == "RightButton" then
                        if ns.ToggleQuestIgnored then
                            ns:ToggleQuestIgnored(d.qid)
                            ns:RefreshQuestPanel()
                            if _G.WowfHunterSuite and _G.WowfHunterSuite.RefreshTopTabs then
                                _G.WowfHunterSuite:RefreshTopTabs()
                            end
                        end
                        return
                    end
                    if d.unshareable or d.ignored or d.partnerDone or d.myDone then
                        if (not d.myEntry) and ns.lastMissedQuest and ns.lastMissedQuest.qid == d.qid then
                            ns:NavigateToMissedQuest()
                        end
                        return
                    end
                    if d.myEntry then
                        if ns.TryPushQuestToPartner then
                            ns:TryPushQuestToPartner(d.qid, d.title)
                        end
                    elseif ns.lastMissedQuest and ns.lastMissedQuest.qid == d.qid then
                        ns:NavigateToMissedQuest()
                    end
                elseif d.kind == "featured" and d.quest and d.quest.mapID and d.quest.x and d.quest.y then
                    ns:SetCoopWaypoint(d.quest.mapID, d.quest.x, d.quest.y, d.quest.name, IsShiftKeyDown(), nil)
                end
            end)

            rowPool[slot] = row
        end

        row.itemData = item
        row:SetHeight(rowH - 4)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", listContainer, "TOPLEFT", 0, -((slot - 1) * rowH))
        row:SetPoint("TOPRIGHT", listContainer, "TOPRIGHT", 0, -((slot - 1) * rowH))

        local dynMyW = math.max(112, math.ceil(fs * 7.6))
        local dynPW = math.max(138, math.ceil(fs * 9.2))
        row.myCol:SetWidth(dynMyW)
        row.pCol:SetWidth(dynPW)

        if item.kind == "group_hdr" then
            row.bg:SetColorTexture(0.22, 0.18, 0.10, 0.72)
            row.leftAccent:SetColorTexture(0.95, 0.78, 0.25, 0.90)
            row.leftAccent:Show()
            row.myCol:Hide()
            row.pCol:Hide()
            row.line2:Hide()
            row.foldBadge:Show()

            row.line1Left:SetFont(STANDARD_TEXT_FONT, fs, "")
            row.line1Left:ClearAllPoints()
            row.line1Left:SetPoint("LEFT", row, "LEFT", 14, 0)
            row.line1Left:SetPoint("RIGHT", row.foldBadge, "LEFT", -10, 0)

            local sign = item.collapsed and "|cff9ec5e8[+]|r" or "|cffb8b8c4[-]|r"
            row.line1Left:SetText(string.format("|cffffd100%s|r  |cffc8c8d2(%d)|r", item.title or "分组", item.count or 0))
            row.foldBadge:SetText(sign)

        elseif item.kind == "livequest" then
            row.foldBadge:Hide()
            row.myCol:Show()
            row.pCol:Show()
            row.line2:Show()

            row.line1Left:SetFont(STANDARD_TEXT_FONT, fs, "")
            row.myCol:SetFont(STANDARD_TEXT_FONT, math.max(11, fs - 1), "")
            row.pCol:SetFont(STANDARD_TEXT_FONT, math.max(11, fs - 1), "")
            row.line2:SetFont(STANDARD_TEXT_FONT, math.max(11, fs - 2), "")

            row.line1Left:ClearAllPoints()
            row.line1Left:SetPoint("LEFT", row, "LEFT", 12, 0)
            row.line1Left:SetPoint("RIGHT", row.myCol, "LEFT", -10, 0)
            row.line2:Hide()
            row.myCol:ClearAllPoints()
            row.myCol:SetPoint("RIGHT", row.pCol, "LEFT", -8, 0)
            row.pCol:ClearAllPoints()
            row.pCol:SetPoint("RIGHT", row, "RIGHT", -10, 0)

            if item.ignored or item.unshareable or item.partnerDone or item.myDone then
                row.bg:SetColorTexture(0.18, 0.18, 0.20, 0.22)
                row.leftAccent:Hide()
            elseif item.mismatch then
                row.bg:SetColorTexture(0.42, 0.22, 0.05, 0.32)
                row.leftAccent:SetColorTexture(1.0, 0.68, 0.15, 0.95)
                row.leftAccent:Show()
            elseif item.progGap then
                row.bg:SetColorTexture(0.12, 0.24, 0.36, 0.26)
                row.leftAccent:SetColorTexture(0.45, 0.80, 1.0, 0.85)
                row.leftAccent:Show()
            else
                row.bg:SetColorTexture(1, 1, 1, (idx % 2 == 0) and 0.035 or 0.012)
                row.leftAccent:Hide()
            end

            local showZonePrefix = (currentCategory == "mismatch" or currentCategory == "dungeon")
            local dTag = item.isDungeon and "|cff7ec8ff[副本]|r " or ""
            local zTag = showZonePrefix and ("|cff8e8e96[" .. tostring(item.zone or "区域") .. "]|r ") or ""
            local extraTag = ""
            local titleColor = "|cffffd100"
            if item.ignored then
                extraTag = "|cff8e8e96[已忽略]|r "
                titleColor = "|cff9a9aa4"
            elseif item.unshareable then
                extraTag = "|cff8e8e96[不可共享]|r "
                titleColor = "|cff9a9aa4"
            elseif item.partnerDone then
                extraTag = "|cff8e8e96[对方已交]|r "
                titleColor = "|cff9a9aa4"
            elseif item.shareFail and item.shareFail.reason then
                extraTag = "|cffc8a060[" .. tostring(item.shareFail.reason) .. "]|r "
            end
            row.line1Left:SetText(string.format("%s%s%s%s%s|r", dTag, zTag, extraTag, titleColor, item.displayTitle or item.title or "任务"))
            if item.myDone then
                row.myCol:SetText(string.format("%s 我:|cff5ce67e已交|r", ns.ICONS.READY))
            else
                row.myCol:SetText(FormatLiveProgPill("我", item.myEntry, true))
            end
            if item.partnerDone then
                row.pCol:SetText(string.format("%s %s:|cff5ce67e已交|r", ns.ICONS.READY, pLabel))
            else
                row.pCol:SetText(FormatLiveProgPill(pLabel, item.pEntry, self.partnerName ~= nil, partnerSyncPending))
            end

        elseif item.kind == "featured" then
            local q = item.quest
            local mySt = self:GetLocalQuestState(q.id)
            local pSt = self:GetPartnerQuestState(q.id)
            local mismatch = (pSt ~= nil) and (mySt ~= "completed") and (pSt ~= "completed")
                and ((mySt == "missing" and pSt ~= "missing") or (mySt ~= "missing" and pSt == "missing"))

            row.foldBadge:Hide()
            row.myCol:Show()
            row.pCol:Show()
            row.line2:Show()

            row.line1Left:SetFont(STANDARD_TEXT_FONT, fs, "")
            row.myCol:SetFont(STANDARD_TEXT_FONT, math.max(11, fs - 1), "")
            row.pCol:SetFont(STANDARD_TEXT_FONT, math.max(11, fs - 1), "")
            row.line2:SetFont(STANDARD_TEXT_FONT, math.max(11, fs - 2), "")

            row.line1Left:ClearAllPoints()
            row.line1Left:SetPoint("TOPLEFT", row, "TOPLEFT", 12, -6)
            row.line1Left:SetPoint("RIGHT", row.myCol, "LEFT", -10, 0)
            row.myCol:ClearAllPoints()
            row.myCol:SetPoint("TOPRIGHT", row.pCol, "TOPLEFT", -8, 0)
            row.pCol:ClearAllPoints()
            row.pCol:SetPoint("TOPRIGHT", row, "TOPRIGHT", -10, -7)
            row.line2:Show()

            if mismatch then
                row.bg:SetColorTexture(0.42, 0.22, 0.05, 0.30)
                row.leftAccent:SetColorTexture(1.0, 0.68, 0.15, 0.95)
                row.leftAccent:Show()
            else
                row.bg:SetColorTexture(1, 1, 1, (idx % 2 == 0) and 0.035 or 0.012)
                row.leftAccent:Hide()
            end

            row.line1Left:SetText(string.format("|cffffd100%s|r  |cff9a9aa4— %s (%s)|r", q.name or "", q.giver or "", q.loc or ""))
            row.myCol:SetText(FormatStaticQuestPill("我", mySt))
            row.pCol:SetText(FormatStaticQuestPill(pLabel, pSt))
            row.line2:SetText("|cffb8b8c2" .. (q.tip or "") .. "|r")
        end

        row:Show()
    end

    if suite and suite.SetFooterText then
        suite:SetFooterText("")
    end
end

local function BuildQuestCanvas(hostBody)
    local suite = _G.WowfHunterSuite
    questCanvas = CreateFrame("Frame", nil, hostBody)
    questCanvas:SetAllPoints(hostBody)
    questCanvas:EnableMouseWheel(true)
    questCanvas:SetScript("OnMouseWheel", OnQuestWheel)

    -- 1. 统一 204px 左侧动态任务分类树
    local navPane = suite:CreateStandardNavPane(questCanvas)
    questCanvas.navPane = navPane

    -- 2. 右侧内容区头部
    local headerBlock = CreateFrame("Frame", nil, questCanvas)
    headerBlock:SetHeight(28)
    headerBlock:SetPoint("TOPLEFT", navPane, "TOPRIGHT", 18, -6)
    headerBlock:SetPoint("TOPRIGHT", questCanvas, "TOPRIGHT", -6, -6)
    questCanvas.headerBlock = headerBlock

    local pushMissedBtn = suite.CreateNativeButton(headerBlock, 112, 22, "推送漏接")
    pushMissedBtn:SetPoint("TOPRIGHT", headerBlock, "TOPRIGHT", 0, -1)
    pushMissedBtn:SetScript("OnClick", function(btn)
        local target = btn._pushItem
        if target and target.qid and ns.TryPushQuestToPartner then
            ns:TryPushQuestToPartner(target.qid, target.title)
        end
    end)
    pushMissedBtn:SetScript("OnEnter", function(btn)
        GameTooltip:SetOwner(btn, "ANCHOR_TOP")
        if btn._pushItem then
            GameTooltip:AddLine(tostring(btn._pushItem.title), 1, 0.82, 0)
        end
        GameTooltip:Show()
    end)
    pushMissedBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    questCanvas.pushMissedBtn = pushMissedBtn

    local syncNowBtn = suite.CreateNativeButton(headerBlock, 88, 22, "刷新同步")
    syncNowBtn:SetPoint("TOPRIGHT", headerBlock, "TOPRIGHT", 0, -1)
    syncNowBtn:SetScript("OnClick", function()
        PlaySound(856, "Master")
        if ns.TriggerManualQuestSync then
            ns:TriggerManualQuestSync()
        elseif ns.SendFullCoopSync then
            ns:SendFullCoopSync()
        end
        ns:RefreshQuestPanel()
    end)
    questCanvas.syncNowBtn = syncNowBtn

    local sectionTitle = headerBlock:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    sectionTitle:SetPoint("TOPLEFT", headerBlock, "TOPLEFT", 2, -1)
    sectionTitle:SetPoint("RIGHT", syncNowBtn, "LEFT", -10, 0)
    sectionTitle:SetJustifyH("LEFT")
    sectionTitle:SetWordWrap(false)
    ns.ApplySoftShadow(sectionTitle)
    questCanvas.sectionTitle = sectionTitle

    questCanvas.subDesc = nil

    local sectionLine = questCanvas:CreateTexture(nil, "BORDER")
    sectionLine:SetHeight(1)
    sectionLine:SetPoint("TOPLEFT", headerBlock, "BOTTOMLEFT", 0, -2)
    sectionLine:SetPoint("TOPRIGHT", headerBlock, "BOTTOMRIGHT", 0, -2)
    sectionLine:SetColorTexture(0.32, 0.28, 0.20, 0.42)

    -- 3. 虚拟滚动列表
    local listPane = CreateFrame("Frame", nil, questCanvas)
    listPane:SetPoint("TOPLEFT", sectionLine, "BOTTOMLEFT", 0, -6)
    listPane:SetPoint("BOTTOMRIGHT", questCanvas, "BOTTOMRIGHT", -4, 4)
    listPane:EnableMouse(true)
    listPane:EnableMouseWheel(true)
    listPane:SetScript("OnMouseWheel", OnQuestWheel)
    questCanvas.listPane = listPane

    local listContainer = CreateFrame("Frame", nil, listPane)
    listContainer:EnableMouse(true)
    listContainer:EnableMouseWheel(true)
    listContainer:SetScript("OnMouseWheel", OnQuestWheel)
    questCanvas.listContainer = listContainer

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
    upBtn:SetScript("OnClick", function() SetQuestScroll(scrollOffset - 1) end)
    questCanvas.scrollUpBtn = upBtn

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
    downBtn:SetScript("OnClick", function() SetQuestScroll(scrollOffset + 1) end)
    questCanvas.scrollDownBtn = downBtn

    local scrollBar = CreateFrame("Slider", "HunterCoopQuestScrollBar", listPane)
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
    scrollBar:SetScript("OnMouseWheel", OnQuestWheel)
    scrollBar:SetScript("OnValueChanged", function(_, v)
        if not isSyncingSlider then SetQuestScroll(v) end
    end)
    questCanvas.scrollBar = scrollBar

    local emptyText = listContainer:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    emptyText:SetPoint("CENTER", listContainer, "CENTER", 0, 0)
    ns.ApplySoftShadow(emptyText)
    questCanvas.emptyText = emptyText

    questCanvas:HookScript("OnShow", function()
        if ns.RequestQuestSyncIfNeeded then
            ns:RequestQuestSyncIfNeeded()
        end
    end)

    local zoneEvt = CreateFrame("Frame")
    zoneEvt:RegisterEvent("ZONE_CHANGED_NEW_AREA")
    zoneEvt:RegisterEvent("ZONE_CHANGED")
    zoneEvt:SetScript("OnEvent", function()
        if ns:IsQuestCanvasVisible() then
            ns:RefreshQuestPanel()
        end
    end)

    return questCanvas
end

function ns:InitQuestCanvas()
    local suite = _G.WowfHunterSuite
    if not suite or not suite.RegisterCanvas then
        return
    end
    suite:RegisterCanvas("quests", BuildQuestCanvas, function()
        ns:RefreshQuestPanel()
    end)
end
