local _, ns = ...

local questCanvas
local rowPool = {}
local currentCategory = "curzone" -- "curzone" | "mismatch" | "turnin" | "dungeon" | "all" | "zone:<name>"
local scrollOffset = 0
local currentMaxOffset = 0
local isSyncingSlider = false
local questContextMenu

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
        return "正在同步队友任务日志，完成后会显示真实全局对齐结果"
    end
    return "太棒了！你们两人的任务接取与完成状态 100% 同步！"
end
ns.FormatMismatchEmptyText = FormatMismatchEmptyText

local function FitButtonWidth(btn, minW)
    if not btn then
        return
    end
    local fsObj = btn.GetFontString and btn:GetFontString() or btn.Text
    local textW = (fsObj and fsObj.GetStringWidth and fsObj:GetStringWidth()) or 0
    local width = math.max(minW or 88, math.ceil((textW or 0) + 26))
    if btn.SetWidth then
        btn:SetWidth(width)
    elseif btn.SetSize then
        btn:SetSize(width, 22)
    end
end

local function FitSyncNowBtnWidth(btn, label)
    local minW = (label == "刷新同步") and 88 or 120
    FitButtonWidth(btn, minW)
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

function ns.FormatQuestTypeTag(item)
    if item and item.isDungeon then
        return "|cff7ec8ff[副本]|r "
    end
    if item and item.isElite then
        return "|cffffb84d[精英]|r "
    end
    return ""
end

local function EntryReady(entry)
    return entry and (entry.ready or entry.prog == "可交!") or false
end

local function FormatAlignBadge(mismatchCnt, total)
    total = total or 0
    mismatchCnt = mismatchCnt or 0
    if mismatchCnt > 0 then
        return string.format("|cffffb84d!%d|r/%d", mismatchCnt, total)
    end
    return tostring(total)
end
ns.FormatAlignBadge = FormatAlignBadge

local function FormatQuestCapText(myCount, partnerCount, partnerSynced)
    local text = string.format("我 %d/40", myCount or 0)
    if partnerSynced then
        text = text .. string.format(" · 队友 %d/40", partnerCount or 0)
    end
    return text
end
ns.FormatQuestCapText = FormatQuestCapText

local function IntraZoneRank(item)
    if item.ignored then
        return 50
    end
    if item.mismatch then
        if item.pushableMiss then
            return 10
        end
        return 20
    end
    if item.bothReady then
        return 30
    end
    if item.oneReady then
        return 40
    end
    return 45
end

local function SortIntraZoneItems(list)
    table.sort(list, function(a, b)
        local ra, rb = IntraZoneRank(a), IntraZoneRank(b)
        if ra ~= rb then
            return ra < rb
        end
        if a.title ~= b.title then
            return tostring(a.title or "") < tostring(b.title or "")
        end
        return (a.qid or 0) < (b.qid or 0)
    end)
end

local function ZoneQuestCount(analysis, zoneName)
    local zg = analysis.byZone and analysis.byZone[zoneName]
    return zg and #zg.items or 0
end

local function ZoneMismatchCount(analysis, zoneName)
    local zg = analysis.byZone and analysis.byZone[zoneName]
    return zg and zg.mismatchCnt or 0
end

local function SortCrossZoneItems(list, analysis, rankFn, zoneCountFn)
    table.sort(list, function(a, b)
        local ra, rb = rankFn(a), rankFn(b)
        if ra ~= rb then
            return ra < rb
        end
        if a.inCurZone ~= b.inCurZone then
            return a.inCurZone
        end
        local ca, cb = zoneCountFn(analysis, a.zone), zoneCountFn(analysis, b.zone)
        if ca ~= cb then
            return ca > cb
        end
        local ma, mb = ZoneMismatchCount(analysis, a.zone), ZoneMismatchCount(analysis, b.zone)
        if ma ~= mb then
            return ma > mb
        end
        if a.zone ~= b.zone then
            return tostring(a.zone or "") < tostring(b.zone or "")
        end
        return (a.qid or 0) < (b.qid or 0)
    end)
end

local function MismatchRank(item)
    if item.mismatch then
        if item.myEntry and not item.pEntry and item.pushableMiss then
            return 11
        end
        if item.pEntry and not item.myEntry and item.partnerPushableMiss then
            return 12
        end
        return 20
    end
    return 30
end

local function TurninRank(item)
    if item.bothReady then
        return 10
    end
    if item.turninCleanup then
        return 20
    end
    return 30
end

local function TurninZoneCount(analysis, zoneName)
    return analysis.turninZoneCount and analysis.turninZoneCount[zoneName] or 0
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
    local partnerSynced = connected and syncSt.synced

    local allItems = {}
    local byZone = {}
    local zoneOrder = {}
    local curZoneItems = {}
    local missedItems = {}
    local diffItems = {}
    local mismatchItems = {}
    local dungeonItems = {}
    local turninItems = {}
    local pushableMissed = {}
    local turninZoneCount = {}
    local curZoneMismatchCnt = 0

    for _, qid in ipairs(unionIds) do
        local me = myById[qid]
        local pe = ns.partnerActiveQuests and ns.partnerActiveQuests[qid] or nil
        if not me and ns.EvaluateActiveQuestByID then
            me = ns:EvaluateActiveQuestByID(qid, pe and pe.title, pe and pe.zone, nil)
            if me then
                myById[qid] = me
                if ns.RememberMyQuestMeta then
                    ns:RememberMyQuestMeta(qid, me.title, me.zone, me.isDungeon, me.isElite)
                end
            end
        end
        local zone = (me and me.zone) or (pe and pe.zone) or "其他任务"
        local title = (me and me.title) or (pe and pe.title) or ("任务#" .. tostring(qid))
        local hint = (me and me.hint) or (pe and pe.hint) or nil
        if (not hint or hint == "") and ns.GetQuestObjectiveHint then
            hint = ns:GetQuestObjectiveHint(qid)
        end
        local pReady = EntryReady(pe)
        local mReady = EntryReady(me)

        local isMissingOne = connected and (not partnerSyncPending) and ((me == nil and pe ~= nil) or (me ~= nil and pe == nil))
        local isProgGap = connected and (not partnerSyncPending) and (me ~= nil and pe ~= nil) and (mReady ~= pReady)
        local inCurZone = ZoneMatchesCurrent(zone, curZone)
        local isDungeon = IsDungeonCategoryZone(zone, qid, me)
        local liveDungeon, liveElite = nil, nil
        if ns.ReadQuestTagFlags then
            liveDungeon, liveElite = ns.ReadQuestTagFlags(qid)
        end
        if liveDungeon == true then
            isDungeon = true
        end
        local isElite = false
        if not isDungeon then
            if liveElite == true or (me and me.isElite) or (pe and pe.isElite) then
                isElite = true
            end
        end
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
        local prereqBlocked = (shareFail and (shareFail.prereqBlocked or shareFail.kind == "ineligible")) or false
        local missingSideDone = (me == nil and myDone) or (pe == nil and partnerDone)
        local unaligned = isMissingOne and (not ignored) and (not missingSideDone)
        local pushableMiss = unaligned and me ~= nil and pe == nil and myPushable ~= false and (not prereqBlocked) and (not unshareable)
        local partnerPushableMiss = unaligned and pe ~= nil and me == nil and partnerPushable ~= false and (not prereqBlocked) and (not unshareable)
        local bothReady = (me ~= nil and pe ~= nil and mReady and pReady)
        local oneReady = (mReady ~= pReady) and (
            (me ~= nil and pe ~= nil)
            or (mReady and partnerDone)
            or (pReady and myDone)
            or (mReady and pe == nil)
            or (pReady and me == nil)
        )
        local turninCleanup = (mReady and partnerDone and not pReady) or (pReady and myDone and not mReady)
        local treatAsMissed = unaligned and (not unshareable) and (not prereqBlocked)
            and not (shareFail and shareFail.permanent)
            and not (ns.ShouldSuppressMissedQuest and ns:ShouldSuppressMissedQuest(qid, pe) and not unaligned)

        local item = {
            kind = "livequest",
            qid = qid,
            title = title,
            hint = hint,
            displayTitle = title,
            zone = zone,
            myEntry = me,
            pEntry = pe,
            mismatch = unaligned,
            rawMissing = isMissingOne,
            progGap = isProgGap and not ignored,
            inCurZone = inCurZone,
            isDungeon = isDungeon,
            isElite = isElite,
            ignored = ignored,
            unshareable = unshareable,
            prereqBlocked = prereqBlocked,
            myDone = myDone,
            partnerDone = partnerDone,
            shareFail = shareFail,
            pushableMiss = pushableMiss,
            partnerPushableMiss = partnerPushableMiss,
            bothReady = bothReady,
            oneReady = oneReady,
            turninCleanup = turninCleanup,
            mReady = mReady,
            pReady = pReady,
            treatAsMissed = treatAsMissed,
        }

        allItems[#allItems + 1] = item
        if not byZone[zone] then
            byZone[zone] = { name = zone, items = {}, mismatchCnt = 0, inCur = inCurZone }
            zoneOrder[#zoneOrder + 1] = zone
        end
        byZone[zone].items[#byZone[zone].items + 1] = item
        if unaligned then
            byZone[zone].mismatchCnt = byZone[zone].mismatchCnt + 1
            mismatchItems[#mismatchItems + 1] = item
            missedItems[#missedItems + 1] = item
            if inCurZone then
                curZoneMismatchCnt = curZoneMismatchCnt + 1
            end
            if pushableMiss then
                local fail = shareFail
                if not fail or not fail.permanent then
                    pushableMissed[#pushableMissed + 1] = item
                end
            end
        end
        if unaligned or (isProgGap and not ignored) then
            diffItems[#diffItems + 1] = item
            if not unaligned then
                mismatchItems[#mismatchItems + 1] = item
            end
        end
        if inCurZone then
            curZoneItems[#curZoneItems + 1] = item
        end
        if isDungeon then
            dungeonItems[#dungeonItems + 1] = item
        end
        if mReady or pReady then
            turninItems[#turninItems + 1] = item
            turninZoneCount[zone] = (turninZoneCount[zone] or 0) + 1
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

    local analysis = {
        curZone = curZone,
        allItems = allItems,
        byZone = byZone,
        zoneOrder = zoneOrder,
        curZoneItems = curZoneItems,
        missedItems = missedItems,
        diffItems = diffItems,
        mismatchItems = mismatchItems,
        dungeonItems = dungeonItems,
        turninItems = turninItems,
        pushableMissed = pushableMissed,
        turninZoneCount = turninZoneCount,
        curZoneMismatchCnt = curZoneMismatchCnt,
        myQuestCount = #myList,
        partnerQuestCount = 0,
        partnerSynced = partnerSynced,
    }
    local partnerCount = 0
    for _ in pairs(ns.partnerActiveQuests or {}) do
        partnerCount = partnerCount + 1
    end
    analysis.partnerQuestCount = partnerCount

    if ns.FindSuspectedPrereqQuests then
        for _, item in ipairs(allItems) do
            if item.mismatch or item.prereqBlocked then
                item.prereqSuspects = ns:FindSuspectedPrereqQuests(item, analysis)
            end
        end
    end

    SortIntraZoneItems(allItems)
    SortIntraZoneItems(curZoneItems)
    SortIntraZoneItems(missedItems)
    SortIntraZoneItems(dungeonItems)
    for _, zGroup in pairs(byZone) do
        SortIntraZoneItems(zGroup.items)
    end
    SortCrossZoneItems(mismatchItems, analysis, MismatchRank, ZoneQuestCount)
    SortCrossZoneItems(diffItems, analysis, MismatchRank, ZoneQuestCount)
    SortCrossZoneItems(turninItems, analysis, TurninRank, TurninZoneCount)
    SortIntraZoneItems(pushableMissed)

    table.sort(zoneOrder, function(za, zb)
        local ga, gb = byZone[za], byZone[zb]
        if ga.inCur ~= gb.inCur then
            return ga.inCur
        end
        local ca, cb = #ga.items, #gb.items
        if ca ~= cb then
            return ca > cb
        end
        if ga.mismatchCnt ~= gb.mismatchCnt then
            return ga.mismatchCnt > gb.mismatchCnt
        end
        return za < zb
    end)

    analysis.curZoneBadge = FormatAlignBadge(curZoneMismatchCnt, #curZoneItems)
    analysis.mismatchBadge = (#mismatchItems > 0) and ("|cffffb84d" .. tostring(#mismatchItems) .. "|r") or "0"
    analysis.turninBadge = (#turninItems > 0) and ("|cffffb84d" .. tostring(#turninItems) .. "|r") or "0"
    return analysis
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

function ns.BuildQuestDisplayRows(analysis, category)
    local rows = {}
    category = category or currentCategory
    local targetZone = category:match("^zone:(.+)$")

    if targetZone then
        local zg = analysis.byZone[targetZone]
        if zg then
            for _, it in ipairs(zg.items) do
                rows[#rows + 1] = it
            end
        end
        return rows
    end

    if category == "curzone" then
        for _, it in ipairs(analysis.curZoneItems or {}) do
            rows[#rows + 1] = it
        end
    elseif category == "mismatch" then
        for _, it in ipairs(analysis.mismatchItems or analysis.diffItems or {}) do
            rows[#rows + 1] = it
        end
    elseif category == "turnin" then
        for _, it in ipairs(analysis.turninItems or {}) do
            rows[#rows + 1] = it
        end
    elseif category == "dungeon" then
        local grouped = {}
        local order = {}
        for _, it in ipairs(analysis.dungeonItems or {}) do
            local zName = it.zone or "副本任务"
            if not grouped[zName] then
                grouped[zName] = {}
                order[#order + 1] = zName
            end
            grouped[zName][#grouped[zName] + 1] = it
        end
        table.sort(order, function(za, zb)
            local ga, gb = analysis.byZone[za], analysis.byZone[zb]
            local inA = ga and ga.inCur
            local inB = gb and gb.inCur
            if inA ~= inB then
                return inA
            end
            return za < zb
        end)
        for _, zName in ipairs(order) do
            SortIntraZoneItems(grouped[zName])
            AppendGroupWithCollapse(rows, "dungeon_zone:" .. zName, zName, grouped[zName], false)
        end
    elseif category == "all" then
        for _, zName in ipairs(analysis.zoneOrder) do
            local zg = analysis.byZone[zName]
            if zg and #zg.items > 0 then
                local defFold = (not zg.inCur) and (zg.mismatchCnt == 0)
                AppendGroupWithCollapse(rows, "all_zone:" .. zName, zName, zg.items, defFold)
            end
        end
    end

    return rows
end

local function SafeQuestCall(fn, ...)
    if type(fn) ~= "function" then
        return nil
    end
    local ok, a, b, c = pcall(fn, ...)
    if not ok then
        return nil
    end
    if a ~= nil and ns.IsSecret(a) then
        return nil
    end
    return a, b, c
end

function ns:OpenQuestDetails(qid)
    qid = tonumber(qid)
    if not qid then
        return false
    end
    -- 禁止从插件调用 QuestMapFrame_OpenToQuestDetails / ShowUIPanel：
    -- 这两条路径会打开并污染 WorldMapFrame，导致随后 Shift+点击原生地图标记被拦截。
    if C_QuestLog and C_QuestLog.SetSelectedQuest then
        pcall(C_QuestLog.SetSelectedQuest, qid)
    end
    local title = nil
    if C_QuestLog and C_QuestLog.GetTitleForQuestID then
        local okT, tVal = pcall(C_QuestLog.GetTitleForQuestID, qid)
        if okT and tVal and not ns.IsSecret(tVal) and tVal ~= "" then
            title = tVal
        end
    end
    title = title or ("任务#" .. tostring(qid))
    local hint = nil
    if self.GetQuestObjectiveHint then
        hint = self:GetQuestObjectiveHint(qid)
    end
    if self.Print then
        if hint and hint ~= "" then
            self:Print(string.format("任务详情：《%s》 · %s  （按 L 打开任务日志）", title, hint))
        else
            self:Print(string.format("任务详情：《%s》  （按 L 打开任务日志）", title))
        end
    end
    return true
end

local function IsQuestWatchedSafe(qid)
    if C_QuestLog and C_QuestLog.GetQuestWatchType then
        local watchType = SafeQuestCall(C_QuestLog.GetQuestWatchType, qid)
        return watchType ~= nil
    end
    if C_QuestLog and C_QuestLog.IsQuestWatched then
        local watched = SafeQuestCall(C_QuestLog.IsQuestWatched, qid)
        if watched ~= nil then
            return watched == true
        end
    end
    if IsQuestWatched then
        local idx = nil
        if GetQuestLogIndexByID then
            idx = SafeQuestCall(GetQuestLogIndexByID, qid)
        end
        if idx then
            local watched = SafeQuestCall(IsQuestWatched, idx)
            return watched == true
        end
    end
    return false
end

function ns:ToggleQuestWatchByID(qid)
    qid = tonumber(qid)
    if not qid then
        return false
    end
    local onQuest = false
    if C_QuestLog and C_QuestLog.IsOnQuest then
        onQuest = SafeQuestCall(C_QuestLog.IsOnQuest, qid) == true
    end
    if not onQuest then
        return false
    end
    local watched = IsQuestWatchedSafe(qid)
    if watched then
        if C_QuestLog and C_QuestLog.RemoveQuestWatch then
            pcall(C_QuestLog.RemoveQuestWatch, qid)
        elseif RemoveQuestWatch then
            local idx = GetQuestLogIndexByID and SafeQuestCall(GetQuestLogIndexByID, qid)
            if idx then
                pcall(RemoveQuestWatch, idx)
            end
        end
    else
        if C_QuestLog and C_QuestLog.AddQuestWatch then
            pcall(C_QuestLog.AddQuestWatch, qid)
        elseif AddQuestWatch then
            local idx = GetQuestLogIndexByID and SafeQuestCall(GetQuestLogIndexByID, qid)
            if idx then
                pcall(AddQuestWatch, idx)
            end
        end
    end
    if QuestWatch_Update then
        pcall(QuestWatch_Update)
    end
    return true
end

function ns:ConfirmAbandonQuest(qid, title)
    qid = tonumber(qid)
    if not qid then
        return false
    end
    if C_QuestLog and C_QuestLog.SetSelectedQuest then
        pcall(C_QuestLog.SetSelectedQuest, qid)
    end
    if C_QuestLog and C_QuestLog.SetAbandonQuest then
        pcall(C_QuestLog.SetAbandonQuest)
    elseif SetAbandonQuest then
        pcall(SetAbandonQuest)
    end
    if StaticPopup_Show then
        local shown = StaticPopup_Show("ABANDON_QUEST", title or "")
        return shown ~= nil or true
    end
    return false
end

function ns:CollectZoneTrackQuestIDs(targetZoneName, analysis)
    analysis = analysis or AnalyzeUnionQuests()
    local sharedProgress, sharedReady, myOnly = {}, {}, {}
    for _, item in ipairs(analysis.allItems or {}) do
        if item.myEntry and ZoneMatchesCurrent(item.zone, targetZoneName) then
            local mReady = item.mReady
            local pReady = item.pReady
            if item.pEntry then
                if mReady and pReady then
                    sharedReady[#sharedReady + 1] = item.qid
                else
                    sharedProgress[#sharedProgress + 1] = item.qid
                end
            else
                myOnly[#myOnly + 1] = item.qid
            end
        end
    end
    local function byId(a, b)
        return a < b
    end
    table.sort(sharedProgress, byId)
    table.sort(sharedReady, byId)
    table.sort(myOnly, byId)
    local ordered = {}
    for _, qid in ipairs(sharedProgress) do
        ordered[#ordered + 1] = qid
    end
    for _, qid in ipairs(sharedReady) do
        ordered[#ordered + 1] = qid
    end
    for _, qid in ipairs(myOnly) do
        ordered[#ordered + 1] = qid
    end
    return ordered
end

local function ClearAllQuestWatches()
    if C_QuestLog and C_QuestLog.GetNumQuestWatches and C_QuestLog.GetQuestIDForQuestWatchIndex and C_QuestLog.RemoveQuestWatch then
        local guard = 0
        while guard < 80 do
            guard = guard + 1
            local n = SafeQuestCall(C_QuestLog.GetNumQuestWatches)
            if type(n) ~= "number" or n <= 0 then
                break
            end
            local qid = SafeQuestCall(C_QuestLog.GetQuestIDForQuestWatchIndex, 1)
            if not qid then
                break
            end
            pcall(C_QuestLog.RemoveQuestWatch, qid)
        end
        return
    end
    if GetNumQuestWatches and GetQuestIndexForWatch and RemoveQuestWatch then
        local guard = 0
        while guard < 80 do
            guard = guard + 1
            local n = SafeQuestCall(GetNumQuestWatches)
            if type(n) ~= "number" or n <= 0 then
                break
            end
            local idx = SafeQuestCall(GetQuestIndexForWatch, 1)
            if not idx then
                break
            end
            pcall(RemoveQuestWatch, idx)
        end
    end
end

function ns:TrackOnlyZoneQuests(targetZoneName, analysis)
    if not targetZoneName or targetZoneName == "" then
        return {}
    end
    analysis = analysis or AnalyzeUnionQuests()
    ClearAllQuestWatches()
    local ordered = self:CollectZoneTrackQuestIDs(targetZoneName, analysis)
    for _, qid in ipairs(ordered) do
        if C_QuestLog and C_QuestLog.AddQuestWatch then
            pcall(C_QuestLog.AddQuestWatch, qid)
        elseif AddQuestWatch and GetQuestLogIndexByID then
            local idx = SafeQuestCall(GetQuestLogIndexByID, qid)
            if idx then
                pcall(AddQuestWatch, idx)
            end
        end
    end
    if QuestWatch_Update then
        pcall(QuestWatch_Update)
    end
    return ordered
end

local function HideQuestContextMenu()
    if questContextMenu then
        questContextMenu:Hide()
    end
end

local function EnsureQuestContextMenu()
    if questContextMenu then
        return questContextMenu
    end
    local menu = CreateFrame("Frame", "HunterCoopQuestContextMenu", UIParent)
    menu:SetFrameStrata("DIALOG")
    menu:SetClampedToScreen(true)
    menu:SetSize(148, 28)
    menu:Hide()
    menu:EnableMouse(true)
    local bg = menu:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(menu)
    bg:SetColorTexture(0.07, 0.07, 0.09, 0.96)
    menu.bg = bg
    local border = menu:CreateTexture(nil, "BORDER")
    border:SetPoint("TOPLEFT", menu, "TOPLEFT", 0, 0)
    border:SetPoint("BOTTOMRIGHT", menu, "BOTTOMRIGHT", 0, 0)
    border:SetColorTexture(0.42, 0.34, 0.18, 0.55)
    menu.buttons = {}
    menu:SetScript("OnHide", function()
        menu.itemData = nil
    end)
    questContextMenu = menu
    return menu
end

local function ShowQuestContextMenu(item, anchor)
    if not item or item.kind ~= "livequest" then
        return
    end
    local menu = EnsureQuestContextMenu()
    menu.itemData = item
    local actions = {}
    if item.myEntry then
        actions[#actions + 1] = { key = "details", label = "打开任务详情" }
        if IsQuestWatchedSafe(item.qid) then
            actions[#actions + 1] = { key = "unwatch", label = "取消追踪" }
        else
            actions[#actions + 1] = { key = "watch", label = "追踪任务" }
        end
    end
    if item.ignored then
        actions[#actions + 1] = { key = "unignore", label = "恢复提醒" }
    else
        actions[#actions + 1] = { key = "ignore", label = "忽略提醒" }
    end
    if item.myEntry then
        actions[#actions + 1] = { key = "abandon", label = "放弃任务" }
    end

    for _, btn in ipairs(menu.buttons) do
        btn:Hide()
    end
    local rowH = 22
    for i, act in ipairs(actions) do
        local btn = menu.buttons[i]
        if not btn then
            btn = CreateFrame("Button", nil, menu)
            btn:SetHeight(rowH)
            local fs = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            fs:SetPoint("LEFT", btn, "LEFT", 10, 0)
            fs:SetJustifyH("LEFT")
            btn.label = fs
            local hl = btn:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints(btn)
            hl:SetColorTexture(1.0, 0.92, 0.65, 0.10)
            btn:SetScript("OnClick", function(selfBtn)
                local d = menu.itemData
                local key = selfBtn.actionKey
                HideQuestContextMenu()
                if not d then
                    return
                end
                if key == "details" then
                    ns:OpenQuestDetails(d.qid)
                elseif key == "watch" or key == "unwatch" then
                    ns:ToggleQuestWatchByID(d.qid)
                elseif key == "ignore" or key == "unignore" then
                    if ns.ToggleQuestIgnored then
                        ns:ToggleQuestIgnored(d.qid)
                    end
                    ns:RefreshQuestPanel()
                    if _G.WowfHunterSuite and _G.WowfHunterSuite.RefreshTopTabs then
                        _G.WowfHunterSuite:RefreshTopTabs()
                    end
                elseif key == "abandon" then
                    ns:ConfirmAbandonQuest(d.qid, d.title)
                end
            end)
            menu.buttons[i] = btn
        end
        btn.actionKey = act.key
        btn.label:SetText(act.label)
        btn:ClearAllPoints()
        btn:SetPoint("TOPLEFT", menu, "TOPLEFT", 2, -2 - ((i - 1) * rowH))
        btn:SetPoint("TOPRIGHT", menu, "TOPRIGHT", -2, -2 - ((i - 1) * rowH))
        btn:Show()
    end
    menu:SetHeight(math.max(26, 4 + (#actions * rowH)))
    menu:ClearAllPoints()
    if anchor then
        menu:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 8, -2)
    else
        menu:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    end
    menu:Show()
end

local function HandleLiveQuestLeftClick(d)
    local me = d.myEntry
    local pe = d.pEntry
    local pushable = (not d.unshareable) and (not d.prereqBlocked)
    if me and not pe and (not d.partnerDone) and pushable then
        if ns.ShareQuestByID then
            ns:ShareQuestByID(d.qid, d.title)
        elseif ns.TryPushQuestToPartner then
            ns:TryPushQuestToPartner(d.qid, d.title)
        end
        return
    end
    if (not me) and pe and (not d.myDone) and pushable then
        if ns.SendQuestShareRequest then
            ns:SendQuestShareRequest(d.qid, d.title)
        end
        if ns.Print then
            ns:Print(string.format("已请求队友共享《%s》", tostring(d.title or "任务")))
        end
        return
    end
    ns:OpenQuestDetails(d.qid)
end

function ns:RefreshQuestPanel()
    if not questCanvas or not self:IsQuestCanvasVisible() then
        return
    end

    HideQuestContextMenu()

    local suite = _G.WowfHunterSuite
    local fs, _, panelH, rowH = GetQuestCanvasMetrics()
    local analysis = AnalyzeUnionQuests()

    local selZone = currentCategory:match("^zone:(.+)$")
    if selZone and not analysis.byZone[selZone] then
        currentCategory = "curzone"
        scrollOffset = 0
    end

    local smartItems = {
        { key = "curzone",  title = "当前区域", badge = analysis.curZoneBadge },
        { key = "mismatch", title = "全局对齐", badge = analysis.mismatchBadge },
        { key = "turnin",   title = "可交任务", badge = analysis.turninBadge },
        { key = "dungeon",  title = "副本任务", badge = tostring(#analysis.dungeonItems) },
        { key = "all",      title = "全部任务", badge = tostring(#analysis.allItems) },
    }

    local zoneItems = {}
    for _, zName in ipairs(analysis.zoneOrder) do
        local zg = analysis.byZone[zName]
        zoneItems[#zoneItems + 1] = {
            key = "zone:" .. zName,
            title = zName,
            badge = FormatAlignBadge(zg.mismatchCnt, #zg.items),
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

    local syncLabel = FormatQuestSyncButtonLabel()
    questCanvas.syncNowBtn:SetText(syncLabel)
    FitSyncNowBtnWidth(questCanvas.syncNowBtn, syncLabel)

    local pushList = analysis.pushableMissed
    if #pushList > 0 then
        questCanvas.pushMissedBtn:SetText(string.format("推送漏接(%d)", #pushList))
        questCanvas.pushMissedBtn._pushItem = pushList[1]
        questCanvas.pushMissedBtn:Show()
        FitButtonWidth(questCanvas.pushMissedBtn, 112)
        questCanvas.syncNowBtn:ClearAllPoints()
        questCanvas.syncNowBtn:SetPoint("RIGHT", questCanvas.pushMissedBtn, "LEFT", -6, 0)
    else
        questCanvas.pushMissedBtn._pushItem = nil
        questCanvas.pushMissedBtn:Hide()
        questCanvas.syncNowBtn:ClearAllPoints()
        questCanvas.syncNowBtn:SetPoint("TOPRIGHT", questCanvas.headerBlock, "TOPRIGHT", 0, -1)
    end

    local zPicked = currentCategory:match("^zone:(.+)$")
    local showTrack = (currentCategory == "curzone") or (zPicked ~= nil)
    if showTrack then
        local trackLabel = (currentCategory == "curzone") and "仅追踪本区" or "仅追踪此区"
        questCanvas.trackZoneBtn:SetText(trackLabel)
        FitButtonWidth(questCanvas.trackZoneBtn, 96)
        questCanvas.trackZoneBtn._zoneName = (currentCategory == "curzone") and analysis.curZone or zPicked
        questCanvas.trackZoneBtn:Show()
        questCanvas.trackZoneBtn:ClearAllPoints()
        questCanvas.trackZoneBtn:SetPoint("RIGHT", questCanvas.syncNowBtn, "LEFT", -6, 0)
        questCanvas.sectionTitle:ClearAllPoints()
        questCanvas.sectionTitle:SetPoint("TOPLEFT", questCanvas.headerBlock, "TOPLEFT", 2, -1)
        questCanvas.sectionTitle:SetPoint("RIGHT", questCanvas.trackZoneBtn, "LEFT", -10, 0)
    else
        questCanvas.trackZoneBtn:Hide()
        questCanvas.sectionTitle:ClearAllPoints()
        questCanvas.sectionTitle:SetPoint("TOPLEFT", questCanvas.headerBlock, "TOPLEFT", 2, -1)
        questCanvas.sectionTitle:SetPoint("RIGHT", questCanvas.syncNowBtn, "LEFT", -10, 0)
    end

    local capText = FormatQuestCapText(analysis.myQuestCount, analysis.partnerQuestCount, analysis.partnerSynced)
    if zPicked then
        questCanvas.sectionTitle:SetText(zPicked .. "  |cffb8b8c4" .. capText .. "|r")
    elseif currentCategory == "curzone" then
        local cz = (analysis.curZone ~= "" and analysis.curZone) or "当前区域"
        questCanvas.sectionTitle:SetText(cz .. "  |cffb8b8c4" .. capText .. "|r")
    elseif currentCategory == "mismatch" then
        questCanvas.sectionTitle:SetText("全局对齐  |cffb8b8c4" .. capText .. "|r")
    elseif currentCategory == "turnin" then
        questCanvas.sectionTitle:SetText("可交任务  |cffb8b8c4" .. capText .. "|r")
    elseif currentCategory == "dungeon" then
        questCanvas.sectionTitle:SetText("副本任务  |cffb8b8c4" .. capText .. "|r")
    else
        questCanvas.sectionTitle:SetText("全部任务  |cffb8b8c4" .. capText .. "|r")
    end

    local items = ns.BuildQuestDisplayRows(analysis, currentCategory)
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
            questCanvas.emptyText:SetText("当前区域暂无已接任务（可在左侧点选具体地图区域或【全部任务】查看）")
        elseif currentCategory == "mismatch" then
            questCanvas.emptyText:SetText(FormatMismatchEmptyText())
        elseif currentCategory == "turnin" then
            questCanvas.emptyText:SetText("当前没有可交任务")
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
                    if d.prereqBlocked then
                        GameTooltip:AddLine("[卡前置] 对方尚未满足接取条件", 0.95, 0.72, 0.35, true)
                    elseif d.unshareable then
                        GameTooltip:AddLine("[不可共享] 需各自找 NPC 接取", 0.72, 0.72, 0.76, true)
                    elseif d.myDone then
                        GameTooltip:AddLine("你已交过此阶段", 0.45, 0.95, 0.62)
                    elseif d.partnerDone then
                        GameTooltip:AddLine("对方已交过此阶段", 0.45, 0.95, 0.62)
                    elseif d.shareFail and d.shareFail.reason then
                        GameTooltip:AddLine(tostring(d.shareFail.reason), 0.95, 0.72, 0.35)
                    end
                    local suspects = d.prereqSuspects
                    if suspects then
                        for i = 1, math.min(3, #suspects) do
                            local s = suspects[i]
                            GameTooltip:AddLine(
                                string.format("疑似前置: 《%s》(#%s)", tostring(s.title or "任务"), tostring(s.qid or "?")),
                                0.95, 0.82, 0.45,
                                true
                            )
                        end
                    end
                    if ns.GetQuestPrereqInfo then
                        local info = ns:GetQuestPrereqInfo(d.qid)
                        if info then
                            local preLabel = info.prereqTitle or (info.prereqId and ("#" .. tostring(info.prereqId))) or "前置任务"
                            GameTooltip:AddLine("已知前置：" .. tostring(preLabel), 0.78, 0.90, 1.0, true)
                            if info.giverNpc then
                                GameTooltip:AddLine("接取：" .. tostring(info.giverNpc) .. " · " .. tostring(info.zone or ""), 0.85, 0.88, 0.94)
                            end
                        end
                    end
                    if d.ignored then
                        GameTooltip:AddLine("已忽略漏接提醒", 0.62, 0.62, 0.68)
                    end
                    GameTooltip:AddLine("左键 主操作  Shift+左键 追踪  右键 菜单", 0.62, 0.62, 0.68)
                end
                GameTooltip:Show()
            end)
            row:SetScript("OnLeave", function() GameTooltip:Hide() end)

            row:SetScript("OnClick", function(rSelf, button)
                local d = rSelf.itemData
                if not d then return end
                HideQuestContextMenu()
                if d.kind == "group_hdr" then
                    inlineCollapsed[d.groupId] = not d.collapsed
                    PlaySound(856, "Master")
                    ns:RefreshQuestPanel()
                elseif d.kind == "livequest" then
                    if button == "RightButton" then
                        ShowQuestContextMenu(d, rSelf)
                        return
                    end
                    if IsShiftKeyDown and IsShiftKeyDown() then
                        ns:ToggleQuestWatchByID(d.qid)
                        return
                    end
                    HandleLiveQuestLeftClick(d)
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

            row.line1Left:SetFont(STANDARD_TEXT_FONT, fs, "")
            row.myCol:SetFont(STANDARD_TEXT_FONT, math.max(11, fs - 1), "")
            row.pCol:SetFont(STANDARD_TEXT_FONT, math.max(11, fs - 1), "")
            row.line2:SetFont(STANDARD_TEXT_FONT, math.max(11, fs - 2), "")

            local suspectLine = nil
            if ns.FormatSuspectedPrereqLine then
                suspectLine = ns:FormatSuspectedPrereqLine(item.prereqSuspects)
            end
            if (not suspectLine) and item.prereqBlocked and ns.GetQuestPrereqInfo then
                local info = ns:GetQuestPrereqInfo(item.qid)
                if info then
                    local preLabel = info.prereqTitle or (info.prereqId and ("#" .. tostring(info.prereqId))) or nil
                    if preLabel then
                        suspectLine = "前置: " .. tostring(preLabel)
                    end
                end
            end

            row.line1Left:ClearAllPoints()
            row.myCol:ClearAllPoints()
            row.pCol:ClearAllPoints()
            if suspectLine then
                row.line1Left:SetPoint("TOPLEFT", row, "TOPLEFT", 12, -6)
                row.line1Left:SetPoint("RIGHT", row.myCol, "LEFT", -10, 0)
                row.myCol:SetPoint("TOPRIGHT", row.pCol, "TOPLEFT", -8, 0)
                row.pCol:SetPoint("TOPRIGHT", row, "TOPRIGHT", -10, -7)
                row.line2:Show()
                row.line2:SetText("|cffffb84d" .. suspectLine .. "|r")
            else
                row.line1Left:SetPoint("LEFT", row, "LEFT", 12, 0)
                row.line1Left:SetPoint("RIGHT", row.myCol, "LEFT", -10, 0)
                row.myCol:SetPoint("RIGHT", row.pCol, "LEFT", -8, 0)
                row.pCol:SetPoint("RIGHT", row, "RIGHT", -10, 0)
                row.line2:Hide()
            end

            if item.ignored or item.unshareable or item.prereqBlocked or item.partnerDone or item.myDone then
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

            local showZonePrefix = (currentCategory == "mismatch" or currentCategory == "dungeon" or currentCategory == "turnin")
            local dTag = ns.FormatQuestTypeTag(item)
            local zTag = showZonePrefix and ("|cff8e8e96[" .. tostring(item.zone or "区域") .. "]|r ") or ""
            local extraTag = ""
            local titleColor = "|cffffd100"
            if item.ignored then
                extraTag = "|cff8e8e96[已忽略]|r "
                titleColor = "|cff9a9aa4"
            elseif item.prereqBlocked then
                extraTag = "|cffc8a060[卡前置]|r "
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

    local navPane = suite:CreateStandardNavPane(questCanvas)
    questCanvas.navPane = navPane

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

    local trackZoneBtn = suite.CreateNativeButton(headerBlock, 96, 22, "仅追踪本区")
    trackZoneBtn:SetPoint("RIGHT", syncNowBtn, "LEFT", -6, 0)
    trackZoneBtn:SetScript("OnClick", function(btn)
        PlaySound(856, "Master")
        local analysis = AnalyzeUnionQuests()
        local zoneName = btn._zoneName or analysis.curZone
        ns:TrackOnlyZoneQuests(zoneName, analysis)
        if ns.Print then
            ns:Print("已按本区任务重排追踪列表")
        end
    end)
    trackZoneBtn:Hide()
    questCanvas.trackZoneBtn = trackZoneBtn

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
    questCanvas:HookScript("OnHide", function()
        HideQuestContextMenu()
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
