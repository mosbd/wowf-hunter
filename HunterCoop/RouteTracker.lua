local _, ns = ...

local trackerFrame
local manualForceShow = false
local lastEnteredInstanceID = nil

local mapBoard
local mapSwitchBtn
local tilePool = {}
local floorBtnPool = {}
local stepPinPool = {}
local poiPinPool = {}
local dotPool = {}
local activeMapPing = nil -- { dKey, floor, x, y, sender, expires }
local previewDungeonKey = nil
local bypassToWorldMap = false
local viewingFloor = nil
local lastCanvasW, lastCanvasH = 0, 0
local lastMapID = nil

function ns:GetActiveDungeon()
    local _, instType, _, _, _, _, _, instanceID = GetInstanceInfo()
    if instType == "party" and instanceID and self.DUNGEON_BY_INSTANCE_ID[instanceID] then
        return self.DUNGEON_BY_INSTANCE_ID[instanceID], true
    end
    local key = (self.db and self.db.activeDungeonKey) or "wc"
    return self.DUNGEON_BY_KEY[key] or self.DUNGEONS[1], false
end

function ns:GetCurrentStepIndex(dungeon)
    if not dungeon or not self.db then
        return 1
    end
    local total = #(dungeon.steps or {})
    local idx = self.db.stepProgress[dungeon.key] or 1
    return math.max(1, math.min(math.max(1, total), idx))
end

function ns:SetDungeonStep(dungeonKey, newIdx, broadcast)
    local d = self.DUNGEON_BY_KEY[dungeonKey]
    if not d or not self.db then
        return
    end
    local total = #(d.steps or {})
    local clamped = math.max(1, math.min(math.max(1, total), newIdx))
    self.db.stepProgress[dungeonKey] = clamped
    self.db.activeDungeonKey = dungeonKey
    local st = d.steps and d.steps[clamped]
    if st and st.floor then
        viewingFloor = st.floor
    end
    self:RefreshRouteTracker()
    self:RefreshDungeonMapPins(true)
    if self.RefreshMainPanel then
        self:RefreshMainPanel()
    end
    if broadcast and self.SendStepSync then
        self:SendStepSync(dungeonKey, clamped)
    end
end

function ns:AdvanceStepOnBossKill(npcID)
    local hit = npcID and self.BOSS_TO_STEP[npcID]
    if not hit or not self.db then
        return
    end
    local d = self.DUNGEON_BY_KEY[hit.dungeonKey]
    if not d then
        return
    end
    local cur = self:GetCurrentStepIndex(d)
    if hit.stepIdx >= cur and hit.stepIdx < #(d.steps or {}) then
        self:SetDungeonStep(d.key, hit.stepIdx + 1, true)
        PlaySound((SOUNDKIT and SOUNDKIT.UI_SCENARIO_STAGE_END) or 856, "Master")
    end
end

function ns:OnBossDefeatedByName(bossName)
    if not bossName or ns.IsUnknownName(bossName) then
        return
    end
    local d = self:GetActiveDungeon()
    if not d then
        return
    end
    for idx, st in ipairs(d.steps or {}) do
        if st.title:find(bossName, 1, true) or (st.todo and st.todo:find(bossName, 1, true)) then
            if idx < #(d.steps or {}) then
                self:SetDungeonStep(d.key, idx + 1, true)
            end
            break
        end
    end
end

function ns:RefreshRouteTracker()
    if not trackerFrame or not self.db then
        return
    end
    local d, inThisDungeon = self:GetActiveDungeon()
    local shouldShow = self.db.enabled and self.db.showRouteTracker and d and (inThisDungeon or manualForceShow)
    if not shouldShow then
        trackerFrame:Hide()
        return
    end

    local steps = d.steps or {}
    local stepIdx = self:GetCurrentStepIndex(d)
    local step = steps[stepIdx]
    if not step then
        trackerFrame:Hide()
        return
    end

    trackerFrame.headerText:SetText(string.format("%s · 第 %d/%d 步", d.name, stepIdx, #steps))
    trackerFrame.stepTitle:SetText(step.title or "")
    trackerFrame.walkText:SetText("|cffe6cfa0走法：|r" .. (step.walk or ""))
    trackerFrame.todoText:SetText("|cff88ddff要点：|r" .. (step.todo or ""))

    local hLoot = 0
    if step.loot and step.loot ~= "" then
        trackerFrame.lootText:SetText("|cffffb84d心愿：|r" .. step.loot)
        trackerFrame.lootText:Show()
        hLoot = (trackerFrame.lootText:GetStringHeight() or 14) + 5
    else
        trackerFrame.lootText:SetText("")
        trackerFrame.lootText:Hide()
    end

    trackerFrame.prevBtn:SetAlpha(stepIdx > 1 and 1.0 or 0.35)
    trackerFrame.nextBtn:SetAlpha(stepIdx < #steps and 1.0 or 0.35)
    trackerFrame:Show()

    -- 根据多行折行后的真实像素高度动态伸缩路牌外框，彻底杜绝文字溢底！
    local h1 = trackerFrame.stepTitle:GetStringHeight() or 16
    local h2 = trackerFrame.walkText:GetStringHeight() or 16
    local h3 = trackerFrame.todoText:GetStringHeight() or 16
    local totalH = 24 + 8 + h1 + 6 + h2 + 5 + h3 + hLoot + 14
    trackerFrame:SetHeight(math.max(96, math.ceil(totalH)))
end

function ns:ToggleRouteTrackerManual(targetDungeonKey)
    if targetDungeonKey and self.db then
        self.db.activeDungeonKey = targetDungeonKey
        manualForceShow = true
    else
        manualForceShow = not manualForceShow
    end
    self:RefreshRouteTracker()
end

-- ============================================================================
-- 副本平面手绘地图画布 & 闭环动线标点（直接解码渲染客户端内置 BLP 切片！）
-- ============================================================================
local function SetSuiteDungeonMapFlag(flag)
    if _G.WowfHunterSuite then
        _G.WowfHunterSuite.isShowingCustomDungeonMap = (flag == true)
    end
end

local function HideDungeonBoardAll()
    SetSuiteDungeonMapFlag(false)
    if mapBoard then
        mapBoard:EnableMouse(false)
        mapBoard:Hide()
    end
    for _, p in ipairs(stepPinPool) do p:Hide() end
    for _, p in ipairs(poiPinPool) do p:Hide() end
    for _, dt in ipairs(dotPool) do dt:Hide() end
end

function ns:TriggerLocalDungeonPing(dungeonKey, floorIdx, xPct, yPct)
    local myShort = ns.ShortPlayerName(UnitName("player")) or "我"
    activeMapPing = {
        dKey = dungeonKey,
        floor = floorIdx or 1,
        x = math.max(2, math.min(98, xPct or 50)),
        y = math.max(2, math.min(98, yPct or 50)),
        sender = myShort,
        expires = GetTime() + 9.0,
    }
    if not self.db or self.db.sound ~= false then
        PlaySound((SOUNDKIT and SOUNDKIT.MAP_PING) or 3175, "Master")
    end
    if self.SendDungeonMapPing then
        self:SendDungeonMapPing(dungeonKey, activeMapPing.floor, activeMapPing.x, activeMapPing.y)
    end
    self:RefreshDungeonMapPins(true)
end

function ns:ReceiveDungeonMapPing(dungeonKey, floorIdx, xPct, yPct, senderName)
    local d = self.DUNGEON_BY_KEY[dungeonKey]
    if not d then
        return
    end
    activeMapPing = {
        dKey = dungeonKey,
        floor = floorIdx or 1,
        x = math.max(2, math.min(98, xPct or 50)),
        y = math.max(2, math.min(98, yPct or 50)),
        sender = senderName or "队友",
        expires = GetTime() + 10.0,
    }
    if not self.db or self.db.sound ~= false then
        PlaySound((SOUNDKIT and SOUNDKIT.MAP_PING) or 3175, "Master")
    end

    if WorldMapFrame and WorldMapFrame:IsShown() then
        viewingFloor = activeMapPing.floor
        self:RefreshDungeonMapPins(true)
    elseif self.ShowActionToast then
        self:ShowActionToast(
            string.format("%s 在《%s》地图打了集合信号", tostring(senderName or "队友"), d.name),
            "点击本提示或按 M 立即打开副本地图查看标记点",
            "Interface\\Minimap\\Ping\\ping5",
            "info",
            6.5,
            function()
                ns:OpenDungeonMapPreview(dungeonKey)
                viewingFloor = activeMapPing and activeMapPing.floor or 1
                ns:RefreshDungeonMapPins(true)
            end
        )
    end
end

local function ResolveDungeonForMap(uiMapID)
    if previewDungeonKey and ns.DUNGEON_BY_KEY[previewDungeonKey] then
        return ns.DUNGEON_BY_KEY[previewDungeonKey], true
    end
    local _, instType, _, _, _, _, _, instanceID = GetInstanceInfo()
    if instType == "party" and instanceID and ns.DUNGEON_BY_INSTANCE_ID[instanceID] then
        -- 1.60.1 副本内无原生 UiMap，按 M 默认落回 947 (艾泽拉斯世界图)
        if not uiMapID or uiMapID == 947 then
            return ns.DUNGEON_BY_INSTANCE_ID[instanceID], false
        end
    end
    return nil, false
end

local function EnsureDungeonMapBoard(canvas)
    if mapBoard then
        if mapBoard:GetParent() ~= canvas then
            mapBoard:SetParent(canvas)
            mapBoard:SetAllPoints(canvas)
        end
        mapBoard:SetFrameLevel(canvas:GetFrameLevel() + 140)
        return mapBoard
    end

    -- 独立覆盖层挂到 GetCanvas()，禁止 AddDataProvider / SetScript / 向暴雪地图框写字段。
    mapBoard = CreateFrame("Frame", "HunterCoopDungeonMapBoard", canvas)
    mapBoard:SetAllPoints(canvas)
    mapBoard:SetFrameLevel(canvas:GetFrameLevel() + 140)
    -- 仅在展示副本地图时拦截点击，并支持 Alt+左键向队友打信号点。
    mapBoard:EnableMouse(true)
    mapBoard:SetScript("OnMouseUp", function(boardSelf, button)
        if button == "LeftButton" and IsAltKeyDown() and boardSelf._dungeonKey then
            local scale = boardSelf:GetEffectiveScale()
            local cx, cy = GetCursorPosition()
            cx, cy = cx / scale, cy / scale
            local left, top = boardSelf:GetLeft(), boardSelf:GetTop()
            local bw, bh = boardSelf:GetWidth(), boardSelf:GetHeight()
            if left and top and bw and bh and bw > 10 and bh > 10 then
                local xPct = ((cx - left) / bw) * 100
                local yPct = ((top - cy) / bh) * 100
                ns:TriggerLocalDungeonPing(boardSelf._dungeonKey, viewingFloor or 1, xPct, yPct)
            end
        end
    end)

    local baseBg = mapBoard:CreateTexture(nil, "BACKGROUND", nil, -2)
    baseBg:SetAllPoints(mapBoard)
    baseBg:SetColorTexture(0.05, 0.04, 0.03, 0.98)

    for i = 1, 12 do
        local t = mapBoard:CreateTexture(nil, "BACKGROUND", nil, 0)
        tilePool[i] = t
    end

    local innerBorder = CreateFrame("Frame", nil, mapBoard)
    innerBorder:SetAllPoints(mapBoard)
    innerBorder:SetFrameLevel(mapBoard:GetFrameLevel() + 3)

    -- 顶部中文副本进度横幅（盖住英文卷轴名或浮于顶部）
    local topPlate = CreateFrame("Frame", nil, innerBorder)
    topPlate:SetSize(460, 30)
    topPlate:SetPoint("TOP", innerBorder, "TOP", 0, -10)
    local tpBorder = topPlate:CreateTexture(nil, "BACKGROUND")
    tpBorder:SetAllPoints(topPlate)
    tpBorder:SetColorTexture(0.55, 0.44, 0.22, 0.90)
    local tpBg = topPlate:CreateTexture(nil, "BORDER")
    tpBg:SetPoint("TOPLEFT", topPlate, "TOPLEFT", 1, -1)
    tpBg:SetPoint("BOTTOMRIGHT", topPlate, "BOTTOMRIGHT", -1, 1)
    tpBg:SetColorTexture(0.08, 0.07, 0.06, 0.94)
    local tpTxt = topPlate:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    tpTxt:SetPoint("CENTER", topPlate, "CENTER", 0, 0)
    ns.ApplySoftShadow(tpTxt)
    mapBoard.topPlate = topPlate
    mapBoard.topTxt = tpTxt

    -- 当前高亮步骤底部横条说明（打开大地图即刻看清本步走法与要点！）
    local botPlate = CreateFrame("Frame", nil, innerBorder)
    botPlate:SetHeight(46)
    botPlate:SetPoint("BOTTOMLEFT", innerBorder, "BOTTOMLEFT", 24, 14)
    botPlate:SetPoint("BOTTOMRIGHT", innerBorder, "BOTTOMRIGHT", -24, 14)
    local bpBorder = botPlate:CreateTexture(nil, "BACKGROUND")
    bpBorder:SetAllPoints(botPlate)
    bpBorder:SetColorTexture(0.45, 0.36, 0.18, 0.88)
    local bpBg = botPlate:CreateTexture(nil, "BORDER")
    bpBg:SetPoint("TOPLEFT", botPlate, "TOPLEFT", 1, -1)
    bpBg:SetPoint("BOTTOMRIGHT", botPlate, "BOTTOMRIGHT", -1, 1)
    bpBg:SetColorTexture(0.06, 0.06, 0.08, 0.92)

    local bpLine1 = botPlate:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    bpLine1:SetPoint("TOPLEFT", botPlate, "TOPLEFT", 12, -6)
    bpLine1:SetPoint("TOPRIGHT", botPlate, "TOPRIGHT", -12, -6)
    bpLine1:SetJustifyH("LEFT")
    bpLine1:SetWordWrap(false)
    ns.ApplySoftShadow(bpLine1)
    mapBoard.botLine1 = bpLine1

    local bpLine2 = botPlate:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    bpLine2:SetPoint("BOTTOMLEFT", botPlate, "BOTTOMLEFT", 12, 6)
    bpLine2:SetPoint("BOTTOMRIGHT", botPlate, "BOTTOMRIGHT", -12, 6)
    bpLine2:SetJustifyH("LEFT")
    bpLine2:SetWordWrap(false)
    ns.ApplySoftShadow(bpLine2)
    mapBoard.botLine2 = bpLine2

    -- 双人实时打点闪烁光标 (Alt+左键触发)
    local pingFrame = CreateFrame("Frame", nil, mapBoard)
    pingFrame:SetSize(44, 44)
    pingFrame:SetFrameLevel(mapBoard:GetFrameLevel() + 25)
    local pRing = pingFrame:CreateTexture(nil, "OVERLAY")
    pRing:SetPoint("CENTER", pingFrame, "CENTER", 0, 0)
    pRing:SetTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    pRing:SetBlendMode("ADD")
    pRing:SetVertexColor(0.35, 0.95, 1.0, 0.95)
    pingFrame.ring = pRing

    local pDot = pingFrame:CreateTexture(nil, "ARTWORK")
    pDot:SetSize(14, 14)
    pDot:SetPoint("CENTER", pingFrame, "CENTER", 0, 0)
    pDot:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcon_1")
    pingFrame.dot = pDot

    local pCapBg = pingFrame:CreateTexture(nil, "BACKGROUND")
    pCapBg:SetColorTexture(0.04, 0.08, 0.12, 0.92)
    pingFrame.capBg = pCapBg

    local pTxt = pingFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    pTxt:SetPoint("BOTTOM", pingFrame, "TOP", 0, 2)
    ns.ApplySoftShadow(pTxt)
    pingFrame.txt = pTxt

    pingFrame:SetScript("OnUpdate", function(pf)
        if not activeMapPing or GetTime() >= activeMapPing.expires then
            activeMapPing = nil
            pf:Hide()
            return
        end
        local phase = (GetTime() * 3.2) % 1
        local sz = 24 + phase * 30
        pf.ring:SetSize(sz, sz)
        pf.ring:SetAlpha(1.0 - phase * 0.7)
    end)
    pingFrame:Hide()
    mapBoard.pingFrame = pingFrame

    return mapBoard
end

local function EnsureMapSwitchButton(canvas)
    if mapSwitchBtn then
        if mapSwitchBtn:GetParent() ~= canvas then
            mapSwitchBtn:SetParent(canvas)
        end
        mapSwitchBtn:SetFrameLevel(canvas:GetFrameLevel() + 160)
        return mapSwitchBtn
    end
    local ok, btn = pcall(CreateFrame, "Button", nil, canvas, "SharedButtonSmallTemplate")
    if not ok or not btn then
        btn = CreateFrame("Button", nil, canvas, "UIPanelButtonTemplate")
    end
    btn:SetSize(118, 24)
    btn:SetPoint("TOPRIGHT", canvas, "TOPRIGHT", -18, -14)
    btn:SetFrameLevel(canvas:GetFrameLevel() + 160)
    btn:SetScript("OnClick", function()
        PlaySound(856, "Master")
        if previewDungeonKey then
            previewDungeonKey = nil
        else
            bypassToWorldMap = not bypassToWorldMap
        end
        ns:RefreshDungeonMapPins(true)
        if _G.WowfHunterSuite and _G.WowfHunterSuite.rareNS and _G.WowfHunterSuite.rareNS.RefreshWorldMapPins then
            _G.WowfHunterSuite.rareNS:RefreshWorldMapPins(true)
        end
    end)
    mapSwitchBtn = btn
    return btn
end

local function LayoutDungeonTiles(floorDef, w, h)
    for i = 1, 12 do
        tilePool[i]:Hide()
    end
    if not floorDef or not floorDef.tiles then
        return
    end

    if floorDef.grid == "3x2" then
        local cw = w / 3
        local rh = h / 2
        for idx = 1, 6 do
            local fid = floorDef.tiles[idx]
            local t = tilePool[idx]
            if fid and t then
                local col = (idx - 1) % 3
                local row = math.floor((idx - 1) / 3)
                t:ClearAllPoints()
                t:SetPoint("TOPLEFT", mapBoard, "TOPLEFT", col * cw, -(row * rh))
                t:SetSize(cw + 0.5, rh + 0.5)
                t:SetTexture(fid)
                t:SetTexCoord(0, 1, 0, 1)
                t:Show()
            end
        end
    else
        -- 标准暴雪 4x3 (1002x668) 副本手绘羊皮卷切片无缝拼接
        local colW = { (256 / 1002) * w, (256 / 1002) * w, (256 / 1002) * w, (234 / 1002) * w }
        local colX = { 0, colW[1], colW[1] + colW[2], colW[1] + colW[2] + colW[3] }
        local rowH = { (256 / 668) * h, (256 / 668) * h, (156 / 668) * h }
        local rowY = { 0, rowH[1], rowH[1] + rowH[2] }

        for idx = 1, 12 do
            local fid = floorDef.tiles[idx]
            local t = tilePool[idx]
            if fid and t then
                local col = ((idx - 1) % 4) + 1
                local row = math.floor((idx - 1) / 4) + 1
                local uMax = (col == 4) and (234 / 256) or 1.0
                local vMax = (row == 3) and (156 / 256) or 1.0
                t:ClearAllPoints()
                t:SetPoint("TOPLEFT", mapBoard, "TOPLEFT", colX[col], -rowY[row])
                t:SetSize(colW[col] + 0.5, rowH[row] + 0.5)
                t:SetTexture(fid)
                t:SetTexCoord(0, uMax, 0, vMax)
                t:Show()
            end
        end
    end
end

function ns:OpenDungeonMapPreview(dungeonKey)
    local d = dungeonKey and self.DUNGEON_BY_KEY[dungeonKey] or self:GetActiveDungeon()
    if not d then
        return
    end
    previewDungeonKey = d.key
    bypassToWorldMap = false
    local curIdx = self:GetCurrentStepIndex(d)
    local curSt = d.steps and d.steps[curIdx]
    viewingFloor = (curSt and curSt.floor) or 1

    -- 插件代码调用 ToggleWorldMap / ShowUIPanel(WorldMapFrame) 会污染大地图，
    -- 之后 Shift+点击原生标记就会触发 ADDON_ACTION_BLOCKED。只在玩家已打开地图时刷新覆盖层。
    if WorldMapFrame and WorldMapFrame:IsShown() then
        self:RefreshDungeonMapPins(true)
    elseif self.Print then
        self:Print("请按 M 打开大地图查看副本地图")
    end
end

function ns:RefreshDungeonMapPins(force)
    if not (WorldMapFrame and WorldMapFrame:IsShown() and WorldMapFrame.GetCanvas and WorldMapFrame.GetMapID) then
        HideDungeonBoardAll()
        if mapSwitchBtn then
            mapSwitchBtn:Hide()
        end
        return
    end

    local canvas = WorldMapFrame:GetCanvas()
    local mapID = WorldMapFrame:GetMapID()
    if not canvas then
        return
    end

    if not (self.db and self.db.enabled and self.db.dungeonMapPins) then
        HideDungeonBoardAll()
        if mapSwitchBtn then mapSwitchBtn:Hide() end
        return
    end

    local dungeon, isManualPreview = ResolveDungeonForMap(mapID)
    if not dungeon or not dungeon.floors or #dungeon.floors == 0 then
        HideDungeonBoardAll()
        if mapSwitchBtn then mapSwitchBtn:Hide() end
        return
    end

    local swBtn = EnsureMapSwitchButton(canvas)
    if not isManualPreview and bypassToWorldMap then
        -- 玩家主动切去看世界地图时：彻底隐藏副本地图与路线圆点，绝不画在海面上！
        HideDungeonBoardAll()
        swBtn:SetText("看" .. dungeon.name)
        swBtn:SetWidth(math.max(118, (swBtn:GetFontString() and swBtn:GetFontString():GetStringWidth() or 80) + 28))
        swBtn:Show()
        return
    end

    local w, h = canvas:GetWidth(), canvas:GetHeight()
    if not w or not h or w < 40 or h < 40 then
        return
    end

    SetSuiteDungeonMapFlag(true)
    if _G.WowfHunterSuite and _G.WowfHunterSuite.rareNS and _G.WowfHunterSuite.rareNS.RefreshWorldMapPins then
        _G.WowfHunterSuite.rareNS:RefreshWorldMapPins(true)
    end

    local board = EnsureDungeonMapBoard(canvas)
    board._dungeonKey = dungeon.key
    board:EnableMouse(true)
    board:Show()

    swBtn:SetText(isManualPreview and "返回区域地图" or "切换世界地图")
    swBtn:SetWidth(124)
    swBtn:Show()

    local steps = dungeon.steps or {}
    local curStepIdx = self:GetCurrentStepIndex(dungeon)
    local curStepObj = steps[curStepIdx]
    local maxFloor = #dungeon.floors
    if not viewingFloor or viewingFloor < 1 or viewingFloor > maxFloor then
        viewingFloor = (curStepObj and curStepObj.floor) or 1
    end

    LayoutDungeonTiles(dungeon.floors[viewingFloor], w, h)
    lastCanvasW, lastCanvasH = w, h
    lastMapID = mapID

    -- 顶部标题与底部当前步骤详情
    board.topTxt:SetText(string.format(
        "|cffffd100%s|r |cffc8c8d2(%s)|r   ·   当前进度：|cff5ce67e第 %d/%d 步|r",
        dungeon.name, dungeon.levelRange or "", curStepIdx, math.max(1, #steps)
    ))
    local tpW = math.max(360, (board.topTxt:GetStringWidth() or 300) + 40)
    board.topPlate:SetWidth(tpW)

    if curStepObj then
        local lootSuffix = (curStepObj.loot and curStepObj.loot ~= "") and ("   |cffffb84d[" .. curStepObj.loot .. "]|r") or ""
        board.botLine1:SetText(string.format(
            "|cffffd100第 %d 步：%s|r%s",
            curStepIdx, curStepObj.title or "", lootSuffix
        ))
        board.botLine2:SetText(string.format(
            "|cffe6cfa0走法：|r%s   |cff88ddff要点：|r%s",
            curStepObj.walk or "", curStepObj.todo or ""
        ))
    end

    -- 多楼层切换按钮组（如影牙城堡 1~3 层）
    for _, fb in ipairs(floorBtnPool) do fb:Hide() end
    if maxFloor > 1 then
        local prevFb = nil
        for fIdx = 1, maxFloor do
            local fb = floorBtnPool[fIdx]
            if not fb then
                local okF, b = pcall(CreateFrame, "Button", nil, board, "SharedButtonSmallTemplate")
                if not okF or not b then
                    b = CreateFrame("Button", nil, board, "UIPanelButtonTemplate")
                end
                b:SetHeight(22)
                b:SetFrameLevel(board:GetFrameLevel() + 12)
                b:SetScript("OnClick", function(selfBtn)
                    viewingFloor = selfBtn._floorIdx
                    PlaySound(856, "Master")
                    ns:RefreshDungeonMapPins(true)
                end)
                floorBtnPool[fIdx] = b
                fb = b
            end
            fb._floorIdx = fIdx
            local fTitle = dungeon.floors[fIdx].name or (fIdx .. "层")
            if viewingFloor == fIdx then
                fb:SetText("|cffffd100" .. fTitle .. "|r")
            else
                fb:SetText("|cffb8b8c2" .. fTitle .. "|r")
            end
            local fw = math.max(112, ((fb:GetFontString() and fb:GetFontString():GetStringWidth()) or 84) + 24)
            fb:SetWidth(fw)
            fb:ClearAllPoints()
            if not prevFb then
                fb:SetPoint("TOPLEFT", board, "TOPLEFT", 18, -14)
            else
                fb:SetPoint("LEFT", prevFb, "RIGHT", 6, 0)
            end
            fb:Show()
            prevFb = fb
        end
    end

    -- 绘制本楼层闭环路线虚线与编号圆标
    for _, p in ipairs(stepPinPool) do p:Hide() end
    for _, dt in ipairs(dotPool) do dt:Hide() end
    local dotIdx = 0

    for i, st in ipairs(steps) do
        local stFloor = st.floor or 1
        if stFloor == viewingFloor and st.mapX and st.mapY then
            local nextSt = steps[i + 1]
            if nextSt and (nextSt.floor or 1) == viewingFloor and nextSt.mapX and nextSt.mapY then
                for k = 1, 6 do
                    local t = k / 7
                    local dx = (st.mapX + (nextSt.mapX - st.mapX) * t) / 100 * w
                    local dy = -(st.mapY + (nextSt.mapY - st.mapY) * t) / 100 * h
                    dotIdx = dotIdx + 1
                    local dot = dotPool[dotIdx]
                    if not dot then
                        dot = board:CreateTexture(nil, "ARTWORK")
                        dot:SetSize(6, 6)
                        dot:SetColorTexture(1.0, 0.85, 0.22, 0.85)
                        dotPool[dotIdx] = dot
                    end
                    dot:ClearAllPoints()
                    dot:SetPoint("CENTER", board, "TOPLEFT", dx, dy)
                    dot:Show()
                end
            end

            local pin = stepPinPool[i]
            if not pin then
                pin = CreateFrame("Button", nil, board)
                pin:SetSize(28, 28)
                pin:SetFrameLevel(board:GetFrameLevel() + 10)
                pin:RegisterForClicks("LeftButtonUp")

                local bg = pin:CreateTexture(nil, "BACKGROUND")
                bg:SetAllPoints(pin)
                bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
                pin.bg = bg

                local ring = pin:CreateTexture(nil, "BORDER")
                ring:SetSize(34, 34)
                ring:SetPoint("CENTER", pin, "CENTER", 0, 0)
                ring:SetTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
                ring:SetBlendMode("ADD")
                pin.ring = ring

                local numTxt = pin:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
                numTxt:SetPoint("CENTER", pin, "CENTER", 0, 0)
                ns.ApplySoftShadow(numTxt)
                pin.numTxt = numTxt

                local captionBg = pin:CreateTexture(nil, "ARTWORK")
                captionBg:SetColorTexture(0.05, 0.05, 0.07, 0.88)
                pin.captionBg = captionBg

                local caption = pin:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
                caption:SetPoint("TOP", pin, "BOTTOM", 0, -2)
                ns.ApplySoftShadow(caption)
                pin.caption = caption

                pin:SetScript("OnEnter", function(selfPin)
                    if not selfPin.stepData then return end
                    GameTooltip:SetOwner(selfPin, "ANCHOR_RIGHT")
                    GameTooltip:AddLine(string.format("|cffffd100第 %d 步：%s|r", selfPin.stepIndex, selfPin.stepData.title or ""))
                    GameTooltip:AddLine("走法：" .. (selfPin.stepData.walk or ""), 0.92, 0.86, 0.72, true)
                    GameTooltip:AddLine("要点：" .. (selfPin.stepData.todo or ""), 0.65, 0.88, 1.0, true)
                    if selfPin.stepData.loot then
                        GameTooltip:AddLine("心愿：" .. selfPin.stepData.loot, 1.0, 0.74, 0.28, true)
                    end
                    GameTooltip:Show()
                end)
                pin:SetScript("OnLeave", function() GameTooltip:Hide() end)
                pin:SetScript("OnClick", function(selfPin)
                    if IsAltKeyDown() and selfPin.dungeonKey and selfPin.stepData then
                        ns:TriggerLocalDungeonPing(selfPin.dungeonKey, viewingFloor, selfPin.stepData.mapX, selfPin.stepData.mapY)
                        return
                    end
                    if selfPin.dungeonKey and selfPin.stepIndex then
                        ns:SetDungeonStep(selfPin.dungeonKey, selfPin.stepIndex, true)
                    end
                end)
                stepPinPool[i] = pin
            end

            pin:SetParent(board)
            pin:SetFrameLevel(board:GetFrameLevel() + 10)
            pin.dungeonKey = dungeon.key
            pin.stepIndex = i
            pin.stepData = st
            pin.numTxt:SetText(tostring(i))

            local shortName = (st.title or ""):match("：(.+)$") or st.title or ""
            shortName = shortName:gsub("（.-）", ""):gsub("%(.-%)", "")

            if i < curStepIdx then
                pin.ring:SetVertexColor(0.3, 0.95, 0.5, 0.80)
                pin.numTxt:SetTextColor(0.55, 1.0, 0.70)
                pin.caption:SetText("|cff7ee89a" .. shortName .. "|r")
            elseif i == curStepIdx then
                pin.ring:SetVertexColor(1.0, 0.84, 0.12, 1.0)
                pin.numTxt:SetTextColor(1.0, 0.95, 0.30)
                pin.caption:SetText("|cffffd100[当前] " .. shortName .. "|r")
            else
                pin.ring:SetVertexColor(0.65, 0.70, 0.80, 0.55)
                pin.numTxt:SetTextColor(0.92, 0.92, 0.96)
                pin.caption:SetText("|cffd0d0da" .. shortName .. "|r")
            end

            local cw = (pin.caption:GetStringWidth() or 60) + 10
            pin.captionBg:ClearAllPoints()
            pin.captionBg:SetPoint("CENTER", pin.caption, "CENTER", 0, 0)
            pin.captionBg:SetSize(cw, 16)

            pin:ClearAllPoints()
            pin:SetPoint("CENTER", board, "TOPLEFT", (st.mapX / 100) * w, -(st.mapY / 100) * h)
            pin:Show()
        end
    end

    -- 绘制本楼层寻宝/抓宠/捷径微标 (dungeon.pois)
    for _, pp in ipairs(poiPinPool) do pp:Hide() end
    local poiIdx = 0
    for _, poi in ipairs(dungeon.pois or {}) do
        if (poi.floor or 1) == viewingFloor and poi.x and poi.y then
            poiIdx = poiIdx + 1
            local pp = poiPinPool[poiIdx]
            if not pp then
                pp = CreateFrame("Button", nil, board)
                pp:SetSize(22, 22)
                pp:SetFrameLevel(board:GetFrameLevel() + 11)
                pp:RegisterForClicks("LeftButtonUp")

                local ring = pp:CreateTexture(nil, "BACKGROUND")
                ring:SetSize(26, 26)
                ring:SetPoint("CENTER", pp, "CENTER", 0, 0)
                ring:SetTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
                ring:SetBlendMode("ADD")
                pp.ring = ring

                local ic = pp:CreateTexture(nil, "ARTWORK")
                ic:SetSize(16, 16)
                ic:SetPoint("CENTER", pp, "CENTER", 0, 0)
                ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                pp.icon = ic

                pp:SetScript("OnEnter", function(selfPoi)
                    local dPoi = selfPoi.poiData
                    if not dPoi then return end
                    GameTooltip:SetOwner(selfPoi, "ANCHOR_RIGHT")
                    GameTooltip:AddLine("|cffffd100" .. tostring(dPoi.label or "要点") .. "|r")
                    if dPoi.tip then
                        GameTooltip:AddLine(dPoi.tip, 0.88, 0.92, 0.98, true)
                    end
                    GameTooltip:Show()
                end)
                pp:SetScript("OnLeave", function() GameTooltip:Hide() end)
                pp:SetScript("OnClick", function(selfPoi)
                    if IsAltKeyDown() and selfPoi.dungeonKey and selfPoi.poiData then
                        ns:TriggerLocalDungeonPing(selfPoi.dungeonKey, viewingFloor, selfPoi.poiData.x, selfPoi.poiData.y)
                    end
                end)
                poiPinPool[poiIdx] = pp
            end

            pp:SetParent(board)
            pp:SetFrameLevel(board:GetFrameLevel() + 11)
            pp.dungeonKey = dungeon.key
            pp.poiData = poi

            if poi.kind == "tame" then
                pp.icon:SetTexture("Interface\\Icons\\Ability_Hunter_BeastTaming")
                pp.ring:SetVertexColor(0.20, 1.0, 0.55, 0.85)
            elseif poi.kind == "jump" then
                pp.icon:SetTexture("Interface\\Icons\\Ability_Rogue_Sprint")
                pp.ring:SetVertexColor(0.35, 0.85, 1.0, 0.85)
            else
                pp.icon:SetTexture("Interface\\Icons\\INV_Misc_Book_09")
                pp.ring:SetVertexColor(1.0, 0.78, 0.20, 0.85)
            end

            pp:ClearAllPoints()
            pp:SetPoint("CENTER", board, "TOPLEFT", (poi.x / 100) * w, -(poi.y / 100) * h)
            pp:Show()
        end
    end

    -- 刷新双人实时地图打点闪烁环
    if board.pingFrame then
        if activeMapPing and activeMapPing.dKey == dungeon.key and activeMapPing.floor == viewingFloor and GetTime() < activeMapPing.expires then
            board.pingFrame.txt:SetText("|cff66eeff[" .. tostring(activeMapPing.sender or "集合") .. " 信号点]|r")
            local tw = (board.pingFrame.txt:GetStringWidth() or 72) + 10
            board.pingFrame.capBg:ClearAllPoints()
            board.pingFrame.capBg:SetPoint("CENTER", board.pingFrame.txt, "CENTER", 0, 0)
            board.pingFrame.capBg:SetSize(tw, 16)
            board.pingFrame:ClearAllPoints()
            board.pingFrame:SetPoint("CENTER", board, "TOPLEFT", (activeMapPing.x / 100) * w, -(activeMapPing.y / 100) * h)
            board.pingFrame:Show()
        else
            board.pingFrame:Hide()
        end
    end
end

function ns:InitRouteTracker()
    if trackerFrame then
        return
    end

    local TRACKER_W = 316
    trackerFrame = CreateFrame("Frame", "HunterCoopRouteTracker", UIParent)
    trackerFrame:SetSize(TRACKER_W, 112)
    ns:RegisterHudFrame("tracker", trackerFrame, "TOPRIGHT", "TOPRIGHT", -310, -180)
    trackerFrame:SetFrameStrata("MEDIUM")
    trackerFrame:SetClampedToScreen(true)
    trackerFrame:SetMovable(true)
    trackerFrame:EnableMouse(true)
    trackerFrame:RegisterForDrag("LeftButton")
    trackerFrame:SetScript("OnDragStart", trackerFrame.StartMoving)
    trackerFrame:SetScript("OnDragStop", function(f)
        f:StopMovingOrSizing()
        ns:SaveHudAnchor("tracker", f)
    end)

    local outerBorder = trackerFrame:CreateTexture(nil, "BACKGROUND")
    outerBorder:SetAllPoints(trackerFrame)
    outerBorder:SetColorTexture(0.38, 0.31, 0.18, 0.85)

    local bg = trackerFrame:CreateTexture(nil, "BORDER")
    bg:SetPoint("TOPLEFT", trackerFrame, "TOPLEFT", 1, -1)
    bg:SetPoint("BOTTOMRIGHT", trackerFrame, "BOTTOMRIGHT", -1, 1)
    bg:SetColorTexture(0.06, 0.06, 0.08, 0.90)

    local topBar = trackerFrame:CreateTexture(nil, "ARTWORK")
    topBar:SetHeight(24)
    topBar:SetPoint("TOPLEFT", trackerFrame, "TOPLEFT", 1, -1)
    topBar:SetPoint("TOPRIGHT", trackerFrame, "TOPRIGHT", -1, -1)
    topBar:SetColorTexture(0.20, 0.16, 0.09, 0.94)

    local line = trackerFrame:CreateTexture(nil, "ARTWORK")
    line:SetHeight(1)
    line:SetPoint("TOPLEFT", topBar, "BOTTOMLEFT", 0, 0)
    line:SetPoint("TOPRIGHT", topBar, "BOTTOMRIGHT", 0, 0)
    line:SetColorTexture(0.55, 0.44, 0.22, 0.7)

    local headerText = trackerFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    headerText:SetPoint("LEFT", topBar, "LEFT", 8, 0)
    headerText:SetTextColor(1.0, 0.82, 0.0)
    ns.ApplySoftShadow(headerText)
    trackerFrame.headerText = headerText

    local closeBtn = CreateFrame("Button", nil, trackerFrame)
    closeBtn:SetSize(16, 16)
    closeBtn:SetPoint("RIGHT", topBar, "RIGHT", -4, 0)
    local closeTxt = closeBtn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    closeTxt:SetPoint("CENTER")
    closeTxt:SetText("×")
    closeTxt:SetTextColor(0.75, 0.75, 0.8)
    closeBtn:SetScript("OnClick", function()
        manualForceShow = false
        trackerFrame:Hide()
    end)

    local nextBtn = CreateFrame("Button", nil, trackerFrame)
    nextBtn:SetSize(20, 18)
    nextBtn:SetPoint("RIGHT", closeBtn, "LEFT", -2, 0)
    local nextTxt = nextBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    nextTxt:SetPoint("CENTER")
    nextTxt:SetText(">")
    nextBtn:SetScript("OnClick", function()
        local d = ns:GetActiveDungeon()
        if d then
            ns:SetDungeonStep(d.key, ns:GetCurrentStepIndex(d) + 1, true)
        end
    end)
    trackerFrame.nextBtn = nextBtn

    local prevBtn = CreateFrame("Button", nil, trackerFrame)
    prevBtn:SetSize(20, 18)
    prevBtn:SetPoint("RIGHT", nextBtn, "LEFT", -2, 0)
    local prevTxt = prevBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    prevTxt:SetPoint("CENTER")
    prevTxt:SetText("<")
    prevBtn:SetScript("OnClick", function()
        local d = ns:GetActiveDungeon()
        if d then
            ns:SetDungeonStep(d.key, ns:GetCurrentStepIndex(d) - 1, true)
        end
    end)
    trackerFrame.prevBtn = prevBtn

    local mapQuickBtn = CreateFrame("Button", nil, trackerFrame)
    mapQuickBtn:SetSize(28, 18)
    mapQuickBtn:SetPoint("RIGHT", prevBtn, "LEFT", -4, 0)
    local mqTxt = mapQuickBtn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    mqTxt:SetPoint("CENTER")
    mqTxt:SetText("|cffffd100[图]|r")
    mapQuickBtn:SetScript("OnClick", function()
        local d = ns:GetActiveDungeon()
        if d and ns.OpenDungeonMapPreview then
            ns:OpenDungeonMapPreview(d.key)
        end
    end)

    headerText:SetPoint("RIGHT", mapQuickBtn, "LEFT", -4, 0)
    headerText:SetJustifyH("LEFT")
    headerText:SetWordWrap(false)

    local textSpanW = TRACKER_W - 20

    local stepTitle = trackerFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    stepTitle:SetWidth(textSpanW)
    stepTitle:SetPoint("TOPLEFT", topBar, "BOTTOMLEFT", 9, -8)
    stepTitle:SetJustifyH("LEFT")
    stepTitle:SetWordWrap(true)
    ns.ApplySoftShadow(stepTitle)
    trackerFrame.stepTitle = stepTitle

    local walkText = trackerFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    walkText:SetWidth(textSpanW)
    walkText:SetPoint("TOPLEFT", stepTitle, "BOTTOMLEFT", 0, -6)
    walkText:SetJustifyH("LEFT")
    walkText:SetWordWrap(true)
    walkText:SetSpacing(2)
    walkText:SetTextColor(0.90, 0.90, 0.94)
    ns.ApplySoftShadow(walkText)
    trackerFrame.walkText = walkText

    local todoText = trackerFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    todoText:SetWidth(textSpanW)
    todoText:SetPoint("TOPLEFT", walkText, "BOTTOMLEFT", 0, -5)
    todoText:SetJustifyH("LEFT")
    todoText:SetWordWrap(true)
    todoText:SetSpacing(2)
    todoText:SetTextColor(0.84, 0.92, 0.98)
    ns.ApplySoftShadow(todoText)
    trackerFrame.todoText = todoText

    local lootText = trackerFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    lootText:SetWidth(textSpanW)
    lootText:SetPoint("TOPLEFT", todoText, "BOTTOMLEFT", 0, -5)
    lootText:SetJustifyH("LEFT")
    lootText:SetWordWrap(true)
    lootText:SetSpacing(2)
    lootText:SetTextColor(0.96, 0.84, 0.58)
    ns.ApplySoftShadow(lootText)
    trackerFrame.lootText = lootText

    trackerFrame:Hide()

    local function CheckQuestStepAdvance(turnedInQuestID)
        local d, inThisDungeon = ns:GetActiveDungeon()
        if not d or (not inThisDungeon and not manualForceShow) then
            return
        end
        local curIdx = ns:GetCurrentStepIndex(d)
        local steps = d.steps or {}
        if curIdx >= #steps then
            return
        end
        local curStep = steps[curIdx]
        if not curStep then
            return
        end

        local hit = false
        if curStep.autoDoneQuest then
            if turnedInQuestID == curStep.autoDoneQuest or ns:GetLocalQuestState(curStep.autoDoneQuest) == "completed" then
                hit = true
            end
        end
        if not hit and curStep.autoReadyQuest then
            local st = ns:GetLocalQuestState(curStep.autoReadyQuest)
            if st == "ready" or st == "completed" then
                hit = true
            end
        end

        if hit then
            ns:SetDungeonStep(d.key, curIdx + 1, true)
            PlaySound((SOUNDKIT and SOUNDKIT.UI_SCENARIO_STAGE_END) or 856, "Master")
            if ns.ShowBannerNotice then
                ns:ShowBannerNotice("本步任务目标已达成，路牌已自动翻至下一步！", "info", 4, "Interface\\RaidFrame\\ReadyCheck-Ready")
            end
        end
    end

    -- 监听进出副本、任务达成跳步、击杀特定小Boss与大地图切换
    local evtFrame = CreateFrame("Frame")
    evtFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
    evtFrame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
    evtFrame:RegisterEvent("UNIT_HEALTH")
    evtFrame:RegisterEvent("QUEST_LOG_UPDATE")
    evtFrame:RegisterEvent("QUEST_TURNED_IN")
    evtFrame:SetScript("OnEvent", function(_, event, arg1)
        if event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA" then
            local instName, instType, _, _, _, _, _, instanceID = GetInstanceInfo()
            if instType == "party" and instanceID then
                if lastEnteredInstanceID ~= instanceID then
                    lastEnteredInstanceID = instanceID
                    local matched = ns.DUNGEON_BY_INSTANCE_ID[instanceID]
                    if matched and ns.db then
                        ns.db.activeDungeonKey = matched.key
                    end
                    C_Timer.After(2.0, function()
                        ns:RunDungeonPrepCheck(instName)
                    end)
                end
            else
                lastEnteredInstanceID = nil
            end
            ns:RefreshRouteTracker()
        elseif event == "QUEST_LOG_UPDATE" then
            CheckQuestStepAdvance(nil)
        elseif event == "QUEST_TURNED_IN" then
            CheckQuestStepAdvance(tonumber(arg1))
        elseif event == "UNIT_HEALTH" and arg1 and (arg1 == "target" or arg1:find("^nameplate")) then
            if UnitExists(arg1) and UnitIsDead(arg1) then
                local guid = UnitGUID(arg1)
                local npcID = ns.ParseNpcID(guid)
                if npcID and ns.BOSS_TO_STEP[npcID] then
                    ns:AdvanceStepOnBossKill(npcID)
                end
            end
        end
    end)

    if WorldMapFrame then
        WorldMapFrame:HookScript("OnShow", function()
            -- 每次在副本内重新按 M 打开地图，默认优先展示副本平面图
            bypassToWorldMap = false
            -- 排队预览或集合信号已选好楼层时保留，避免 OnShow 把 ping 楼层清掉
            if not previewDungeonKey then
                viewingFloor = nil
            end
            ns:RefreshDungeonMapPins(true)
        end)
        WorldMapFrame:HookScript("OnHide", function()
            previewDungeonKey = nil
            lastMapID = nil
            lastCanvasW, lastCanvasH = 0, 0
            SetSuiteDungeonMapFlag(false)
            HideDungeonBoardAll()
            if mapSwitchBtn then
                mapSwitchBtn:Hide()
            end
        end)
        if hooksecurefunc and type(WorldMapFrame.OnMapChanged) == "function" then
            hooksecurefunc(WorldMapFrame, "OnMapChanged", function()
                if previewDungeonKey and lastMapID and WorldMapFrame.GetMapID then
                    local curMap = WorldMapFrame:GetMapID()
                    if curMap and curMap ~= lastMapID then
                        -- 玩家在大地图主动切换了下拉区域时，自动退出副本预览
                        previewDungeonKey = nil
                    end
                end
                ns:RefreshDungeonMapPins(true)
            end)
        end
        -- 监视帧挂到 UIParent，禁止 CreateFrame(..., WorldMapFrame) 以免污染大地图子节点表。
        local mapWatcher = CreateFrame("Frame", nil, UIParent)
        local mapAcc = 0
        mapWatcher:SetScript("OnUpdate", function(_, elapsed)
            if not (WorldMapFrame and WorldMapFrame:IsShown()) then
                return
            end
            mapAcc = mapAcc + elapsed
            if mapAcc >= 0.20 then
                mapAcc = 0
                local canvas = WorldMapFrame.GetCanvas and WorldMapFrame:GetCanvas() or nil
                local curMap = WorldMapFrame.GetMapID and WorldMapFrame:GetMapID() or nil
                local cw = canvas and canvas:GetWidth() or 0
                local ch = canvas and canvas:GetHeight() or 0
                if curMap ~= lastMapID or math.abs(cw - lastCanvasW) > 1 or math.abs(ch - lastCanvasH) > 1 then
                    if previewDungeonKey and lastMapID and curMap ~= lastMapID then
                        previewDungeonKey = nil
                    end
                    ns:RefreshDungeonMapPins(true)
                end
            end
        end)
    end

    self:RefreshRouteTracker()
end
