local _, ns = ...

local toastFrame
local toastTimer
local duoDock
local briefCard

local quickMarkToggle = 1 -- 1 = 骷髅集火, 2 = 红叉控场

local CRITICAL_CAST_KEYWORDS = {
    "治疗之触",
    "治疗波",
    "强效治疗",
    "圣光术",
    "德鲁伊的睡眠",
    "催眠",
    "妖术",
    "暗影箭雨",
    "召唤",
}

local function IsCriticalSpellName(spellName)
    if not spellName or ns.IsSecret(spellName) or type(spellName) ~= "string" then
        return false
    end
    for _, kw in ipairs(CRITICAL_CAST_KEYWORDS) do
        if spellName:find(kw, 1, true) then
            return true
        end
    end
    return false
end

-- ============================================================================
-- 1. 单队列自适应宽度原生顶部通知卡（绝不叠罗汉、绝不文字超框！）
-- ============================================================================
local function ShowUnifiedToast(titleText, subText, iconPath, accentKind, duration, onClickFn)
    if not toastFrame or not ns.db or not ns.db.enabled then
        return
    end

    toastFrame.icon:SetTexture(iconPath or "Interface\\Icons\\Ability_Hunter_SniperShot")
    toastFrame.titleTxt:SetText(titleText or "")
    if subText and subText ~= "" then
        toastFrame.subTxt:SetText(subText)
        toastFrame.subTxt:Show()
        toastFrame.titleTxt:ClearAllPoints()
        toastFrame.titleTxt:SetPoint("TOPLEFT", toastFrame.icon, "TOPRIGHT", 12, -1)
    else
        toastFrame.subTxt:SetText("")
        toastFrame.subTxt:Hide()
        toastFrame.titleTxt:ClearAllPoints()
        toastFrame.titleTxt:SetPoint("LEFT", toastFrame.icon, "RIGHT", 12, 0)
    end

    toastFrame._actionFn = onClickFn
    toastFrame:EnableMouse(onClickFn ~= nil)

    if accentKind == "danger" then
        toastFrame.bg:SetColorTexture(0.28, 0.04, 0.04, 0.94)
        toastFrame.topAccent:SetColorTexture(1.0, 0.25, 0.25, 0.90)
        if ns.db.sound then PlaySound((SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959, "Master") end
    elseif accentKind == "warn" or accentKind == "victory" then
        toastFrame.bg:SetColorTexture(0.11, 0.09, 0.05, 0.94)
        toastFrame.topAccent:SetColorTexture(1.0, 0.80, 0.20, 0.92)
        if ns.db.sound then
            local snd = (accentKind == "victory" and SOUNDKIT and SOUNDKIT.UI_SCENARIO_STAGE_END) or 8959
            PlaySound(snd, "Master")
        end
    else
        toastFrame.bg:SetColorTexture(0.07, 0.09, 0.12, 0.93)
        toastFrame.topAccent:SetColorTexture(0.45, 0.78, 1.0, 0.85)
        if ns.db.sound then PlaySound(856, "Master") end
    end

    local w1 = toastFrame.titleTxt:GetStringWidth() or 200
    local w2 = (subText and subText ~= "") and (toastFrame.subTxt:GetStringWidth() or 0) or 0
    local neededW = math.max(340, math.min(680, math.ceil(math.max(w1, w2) + 84)))
    local neededH = (subText and subText ~= "") and 54 or 44
    toastFrame:SetSize(neededW, neededH)
    toastFrame:Show()

    if toastTimer then
        toastTimer:Cancel()
    end
    toastTimer = C_Timer.NewTimer(duration or 4.5, function()
        toastTimer = nil
        toastFrame._actionFn = nil
        toastFrame:EnableMouse(false)
        toastFrame:Hide()
    end)
end

function ns:ShowActionToast(titleText, subText, iconPath, accentKind, duration, onClickFn)
    ShowUnifiedToast(titleText, subText, iconPath, accentKind, duration, onClickFn)
end

function ns:ShowBannerNotice(text, level, duration, iconPath)
    local defaultIcon = (level == "danger" and "Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew")
        or (level == "warn" and "Interface\\Icons\\Ability_Mount_JungleTiger")
        or "Interface\\TargetingFrame\\UI-RaidTargetingIcon_8"
    ShowUnifiedToast(text, nil, iconPath or defaultIcon, level, duration, nil)
end

local function ComputeFunVictoryTag(durationSec, groupSize, stats)
    local s = stats or {}
    local saves = s.petSaves or 0
    local deaths = s.petDeaths or 0
    local totalCC = (s.myTraps or 0) + (s.partnerTraps or 0) + (s.myControls or 0) + (s.partnerControls or 0)
    if saves > 0 and deaths == 0 then
        return "生死救场·残血保宠成功"
    elseif deaths == 0 and (groupSize or 2) <= 2 then
        return "零倒坦·金牌训兽搭档"
    elseif totalCC >= 3 then
        return "天罗地网·连环控场王"
    elseif (durationSec or 99) <= 28 then
        return "火力倾泻·闪电速通"
    end
    return "双猎同心·稳健拿下"
end

function ns:ShowVictoryCard(bossName, durationSec, groupSize, stats, isSimulated)
    if not self.db or not self.db.enabled then
        return
    end
    local isDuo = (groupSize and groupSize <= 2)
    local badge = isDuo and (ns.ICONS.CROWN .. " 双猎越级双刷达成！") or "首领击破！"
    local totalTraps = (stats and ((stats.myTraps or 0) + (stats.partnerTraps or 0))) or 0
    local totalCC = totalTraps + ((stats and ((stats.myControls or 0) + (stats.partnerControls or 0))) or 0)
    local totalInts = (stats and ((stats.myInterrupts or 0) + (stats.partnerInterrupts or 0))) or 0
    local funTag = ComputeFunVictoryTag(durationSec, groupSize, stats)

    local title = string.format("|cffffd100%s  <%s>|r   |cff66ffbb[%s]|r", badge, tostring(bossName), funTag)
    local sub = string.format(
        "用时 |cffffffff%d秒|r  ·  队伍 |cffffffff%d人|r  ·  控场/陷阱 |cffffd100%d次|r  ·  胁迫断条 |cff66ffbb%d次|r",
        durationSec or 1, groupSize or 2, totalCC, totalInts
    )
    ShowUnifiedToast(title, sub, "Interface\\Icons\\Ability_Hunter_SniperShot", "victory", 6.5, nil)

    if not isSimulated and self.db.clearRecords then
        table.insert(self.db.clearRecords, 1, {
            time = date("%m-%d %H:%M"),
            boss = bossName,
            sec = durationSec or 1,
            size = groupSize or 2,
            duo = isDuo,
            traps = totalCC,
            tag = funTag,
        })
        while #self.db.clearRecords > 40 do
            table.remove(self.db.clearRecords)
        end
    end
end

-- ============================================================================
-- 2. 一键“拍肩分怪”（优先鼠标悬停敌方单位 mouseover，其次当前 target！）
-- ============================================================================
local function ResolveMarkableUnit()
    if UnitExists("mouseover") and not UnitIsPlayer("mouseover") and not UnitPlayerControlled("mouseover") and not UnitIsDead("mouseover") then
        return "mouseover"
    end
    if UnitExists("target") and not UnitIsPlayer("target") and not UnitPlayerControlled("target") and not UnitIsDead("target") then
        return "target"
    end
    return nil
end

function ns:AssignTargetMark(markIndex)
    local unit = ResolveMarkableUnit()
    if not unit then
        UIErrorsFrame:AddMessage("请将鼠标指向或选中一个敌方目标再标记", 1.0, 0.82, 0.2)
        return
    end
    local tName = UnitName(unit)
    local cleanName = (tName and not ns.IsSecret(tName) and not ns.IsUnknownName(tName)) and tName or "目标"
    pcall(SetRaidTarget, unit, markIndex)

    if markIndex == 8 then
        ShowUnifiedToast("双人集火目标：|cffffd100" .. cleanName .. "|r", "已标骷髅，优先秒杀该目标", "Interface\\TargetingFrame\\UI-RaidTargetingIcon_8", "info", 3.5)
        self:SendCoopAlert("MARK_KILL", cleanName)
    elseif markIndex == 7 then
        ShowUnifiedToast("交由控场目标：|cffff8080" .. cleanName .. "|r", "已标红叉，用冰冻陷阱或蜘蛛网定身", "Interface\\TargetingFrame\\UI-RaidTargetingIcon_7", "info", 3.5)
        self:SendCoopAlert("MARK_CC", cleanName)
    end
end

function ns:TriggerQuickCoopMark()
    if quickMarkToggle == 1 then
        self:AssignTargetMark(8)
        quickMarkToggle = 2
    else
        self:AssignTargetMark(7)
        quickMarkToggle = 1
    end
end

-- ============================================================================
-- 3. 双人对照“指哪讲哪”卡片（同时看清自己与身旁队友的配合动作！）
-- ============================================================================
local function RefreshTargetBrief(castOverrideSpell)
    if not briefCard or not ns.db or not ns.db.enabled or not ns.db.showTargetBrief then
        if briefCard then briefCard:Hide() end
        return
    end

    local unit = UnitExists("target") and "target"
        or (UnitExists("party1target") and "party1target")
        or nil

    if not unit or UnitIsPlayer(unit) or UnitIsDead(unit) then
        briefCard:Hide()
        return
    end

    local guid = UnitGUID(unit)
    local name = UnitName(unit)
    if not guid or ns.IsSecret(guid) or ns.IsUnknownName(name) then
        briefCard:Hide()
        return
    end

    local npcID = ns.ParseNpcID(guid)
    local brief = ns:GetMobBrief(npcID, name)
    if not brief and not castOverrideSpell then
        briefCard:Hide()
        return
    end

    local myRole = ns:GetMyRole()
    local pName = ns.partnerName or (myRole == "tank" and "郝无聊" or "郝漂亮")

    briefCard.mobName:SetText(name)
    if castOverrideSpell then
        briefCard.icon:SetTexture("Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew")
        briefCard.warnLine:SetText("|cffff5555正在读条【" .. castOverrideSpell .. "】— 立即胁迫/冰冻打断！|r")
        briefCard.topAccent:SetColorTexture(1.0, 0.25, 0.25, 0.92)
    else
        briefCard.icon:SetTexture(brief and brief.isTame and "Interface\\Icons\\Ability_Hunter_BeastTaming" or "Interface\\Icons\\Ability_Hunter_SniperShot")
        briefCard.warnLine:SetText("|cffffd100" .. (brief and brief.warn or "") .. "|r")
        briefCard.topAccent:SetColorTexture(0.85, 0.68, 0.22, 0.85)
    end

    if brief then
        local myDuty = (myRole == "sniper") and brief.sniper or brief.tank
        local pDuty  = (myRole == "sniper") and brief.tank or brief.sniper
        local myIcon = (myRole == "sniper") and ns.ICONS.SPIDER or ns.ICONS.BEAR
        local pIcon  = (myRole == "sniper") and ns.ICONS.BEAR or ns.ICONS.SPIDER

        briefCard.myLine:SetText(string.format("%s |cffffd100你：|r|cffffffff%s|r", myIcon, myDuty or ""))
        briefCard.partnerLine:SetText(string.format("%s |cff9ec5e8%s：|r|cffc8c8d2%s|r", pIcon, pName, pDuty or ""))
        briefCard.partnerLine:Show()
    else
        local myIcon = (myRole == "sniper") and ns.ICONS.SPIDER or ns.ICONS.BEAR
        briefCard.myLine:SetText(myIcon .. " |cffffd100你：|r|cffffffff优先打断或控制该施法目标|r")
        briefCard.partnerLine:SetText("")
        briefCard.partnerLine:Hide()
    end

    local wWarn = (briefCard.warnLine:GetStringWidth() or 180) + 46
    local wMy = (briefCard.myLine:GetStringWidth() or 180) + 24
    local wP = brief and ((briefCard.partnerLine:GetStringWidth() or 0) + 24) or 0
    briefCard:SetSize(math.max(360, math.min(620, math.ceil(math.max(wWarn, wMy, wP)))), brief and 80 or 60)
    briefCard:Show()
end

-- ============================================================================
-- 4. 【双猎同屏战术坞（Duo Tactical Dock）】—— 左右图形化充能条 + 快捷标怪双钮
-- ============================================================================
local manualDockPreviewUntil = 0

function ns:RefreshSynergyHUD()
    if not duoDock or not self.db then
        return
    end
    if not self.db.enabled or not self.db.showSynergyHUD then
        duoDock:Hide()
        return
    end
    local now = GetTime()
    local activeTrap = ((self.myTrapEnd or 0) > now) or ((self.partnerTrapEnd or 0) > now)
    local shouldShow = IsInInstance() or IsInGroup() or activeTrap or (now < manualDockPreviewUntil)
    if shouldShow then
        duoDock:Show()
    else
        duoDock:Hide()
    end
end

function ns:RunCoopDemoTest()
    manualDockPreviewUntil = GetTime() + 25
    if not self.partnerName then
        self.demoPartnerName = (ns:GetMyRole() == "tank") and "郝无聊" or "郝漂亮"
    end
    self.myTrapName = "冰冻陷阱"
    self.myTrapEnd = GetTime() + 18
    self.partnerControlName = "蛛网"
    self.partnerControlEnd = GetTime() + 7
    self:RefreshSynergyHUD()
    self:ShowVictoryCard("考布莱恩 (调试模拟)", 38, 2, {
        myTraps = 2, partnerTraps = 1, myControls = 1, partnerControls = 2, myInterrupts = 1, partnerInterrupts = 0, petDeaths = 0, petSaves = 1
    }, true)
end

function ns:RunDebugFeignTest()
    manualDockPreviewUntil = GetTime() + 12
    if not self.partnerName then
        self.demoPartnerName = (ns:GetMyRole() == "tank") and "郝无聊" or "郝漂亮"
    end
    self.partnerFeignEnd = GetTime() + 5
    self:RefreshSynergyHUD()
    self:ShowBannerNotice("模拟：队友已释放【假死】卸除仇恨，战术坞已高亮提醒接怪！", "warn", 4.5, "Interface\\Icons\\Ability_Rogue_FeignDeath")
end

local function ResolvePartnerPetState()
    if IsInGroup() then
        for i = 1, 4 do
            local u = "party" .. i
            if UnitExists(u) then
                local uName = ns.ShortPlayerName(UnitName(u))
                if not ns.partnerName or uName == ns.partnerName then
                    local pu = "partypet" .. i
                    if UnitExists(pu) then
                        if UnitIsDeadOrGhost(pu) then
                            return true, true, 0
                        end
                        local hp, maxHp = UnitHealth(pu), UnitHealthMax(pu)
                        if hp and maxHp and not ns.IsSecret(hp) and not ns.IsSecret(maxHp) and maxHp > 0 then
                            return true, false, math.floor((hp / maxHp) * 100 + 0.5)
                        end
                    end
                    break
                end
            end
        end
    end
    if ns.partnerHasPet ~= nil then
        return ns.partnerHasPet, ns.partnerPetDead, ns.partnerPetPct or 0
    end
    return nil, false, 0
end

local function UpdatePetMicroBar(slot, hasPet, isDead, pct, isConnected)
    if not isConnected then
        slot.petBar:SetValue(0)
        slot.petTxt:SetText("|cff787882宠物 待连线|r")
        return
    end
    if not hasPet then
        slot.petBar:SetValue(0)
        slot.petTxt:SetText("|cff888892未召宠物|r")
        return
    end
    if isDead then
        slot.petBar:SetValue(100)
        slot.petBar:SetStatusBarColor(0.55, 0.10, 0.10, 0.95)
        slot.petTxt:SetText("|cffff5555宠物阵亡!|r")
        return
    end
    local clamped = math.max(0, math.min(100, pct or 100))
    slot.petBar:SetValue(clamped)
    if clamped <= 35 then
        slot.petBar:SetStatusBarColor(0.95, 0.20, 0.20, 0.95)
        slot.petTxt:SetText(string.format("|cffff6666宠危 %d%%!|r", clamped))
    elseif clamped <= 65 then
        slot.petBar:SetStatusBarColor(0.92, 0.68, 0.18, 0.92)
        slot.petTxt:SetText(string.format("宠物 %d%%", clamped))
    else
        slot.petBar:SetStatusBarColor(0.22, 0.76, 0.40, 0.90)
        slot.petTxt:SetText(string.format("宠物 %d%%", clamped))
    end
end

local function CreateDuoSlotBar(parent)
    local slot = CreateFrame("Frame", nil, parent)
    slot:SetSize(154, 54)

    local fdGlow = slot:CreateTexture(nil, "BACKGROUND")
    fdGlow:SetAllPoints(slot)
    fdGlow:SetColorTexture(1.0, 0.78, 0.12, 0.75)
    fdGlow:Hide()
    slot.fdGlow = fdGlow

    local bg = slot:CreateTexture(nil, "BORDER")
    bg:SetPoint("TOPLEFT", slot, "TOPLEFT", 1, -1)
    bg:SetPoint("BOTTOMRIGHT", slot, "BOTTOMRIGHT", -1, 1)
    bg:SetColorTexture(0.04, 0.05, 0.06, 0.90)

    local roleIcon = slot:CreateTexture(nil, "ARTWORK")
    roleIcon:SetSize(30, 30)
    roleIcon:SetPoint("LEFT", slot, "LEFT", 6, 0)
    roleIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    slot.roleIcon = roleIcon

    local stateTag = slot:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    stateTag:SetFont(STANDARD_TEXT_FONT, 10, "")
    stateTag:SetPoint("TOPRIGHT", slot, "TOPRIGHT", -5, -3)
    stateTag:SetJustifyH("RIGHT")
    ns.ApplySoftShadow(stateTag)
    slot.stateTag = stateTag

    local nameTxt = slot:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    nameTxt:SetPoint("TOPLEFT", roleIcon, "TOPRIGHT", 6, 6)
    nameTxt:SetPoint("RIGHT", stateTag, "LEFT", -2, 0)
    nameTxt:SetJustifyH("LEFT")
    nameTxt:SetWordWrap(false)
    ns.ApplySoftShadow(nameTxt)
    slot.nameTxt = nameTxt

    -- 上微条：实时宠物血线
    local petBar = CreateFrame("StatusBar", nil, slot)
    petBar:SetSize(108, 12)
    petBar:SetPoint("TOPLEFT", nameTxt, "BOTTOMLEFT", 0, -2)
    petBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    petBar:SetMinMaxValues(0, 100)
    petBar:SetValue(100)
    slot.petBar = petBar

    local petBg = petBar:CreateTexture(nil, "BACKGROUND")
    petBg:SetAllPoints(petBar)
    petBg:SetColorTexture(0.11, 0.12, 0.15, 0.92)

    local petTxt = petBar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    petTxt:SetFont(STANDARD_TEXT_FONT, 10, "")
    petTxt:SetPoint("CENTER", petBar, "CENTER", 0, 0)
    ns.ApplySoftShadow(petTxt)
    slot.petTxt = petTxt

    -- 下微条：假死卸仇 / 陷阱 / 蛛网控场联动
    local bar = CreateFrame("StatusBar", nil, slot)
    bar:SetSize(108, 12)
    bar:SetPoint("TOPLEFT", petBar, "BOTTOMLEFT", 0, -2)
    bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    bar:SetMinMaxValues(0, 30)
    bar:SetValue(30)
    slot.bar = bar

    local barBg = bar:CreateTexture(nil, "BACKGROUND")
    barBg:SetAllPoints(bar)
    barBg:SetColorTexture(0.11, 0.13, 0.17, 0.92)

    local barTxt = bar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    barTxt:SetFont(STANDARD_TEXT_FONT, 10, "")
    barTxt:SetPoint("CENTER", bar, "CENTER", 0, 0)
    ns.ApplySoftShadow(barTxt)
    slot.barTxt = barTxt

    return slot
end

function ns:InitTacticalHUD()
    if toastFrame then
        return
    end

    -- A. 统一自适应宽度顶部通知卡（支持可选点击回调，如一键导航漏接任务）
    toastFrame = CreateFrame("Button", "HunterCoopToastFrame", UIParent)
    toastFrame:SetSize(420, 52)
    toastFrame:SetPoint("TOP", UIParent, "TOP", 0, -86)
    toastFrame:SetFrameStrata("HIGH")
    toastFrame:EnableMouse(false)
    toastFrame:RegisterForClicks("LeftButtonUp")
    toastFrame:SetScript("OnClick", function(f)
        local fn = f._actionFn
        f._actionFn = nil
        f:EnableMouse(false)
        f:Hide()
        if fn then fn() end
    end)

    local tBorder = toastFrame:CreateTexture(nil, "BACKGROUND")
    tBorder:SetAllPoints(toastFrame)
    tBorder:SetColorTexture(0.42, 0.35, 0.20, 0.85)

    local tBg = toastFrame:CreateTexture(nil, "BORDER")
    tBg:SetPoint("TOPLEFT", toastFrame, "TOPLEFT", 1, -1)
    tBg:SetPoint("BOTTOMRIGHT", toastFrame, "BOTTOMRIGHT", -1, 1)
    tBg:SetColorTexture(0.08, 0.08, 0.10, 0.94)
    toastFrame.bg = tBg

    local topAccent = toastFrame:CreateTexture(nil, "ARTWORK")
    topAccent:SetHeight(2)
    topAccent:SetPoint("TOPLEFT", toastFrame, "TOPLEFT", 1, -1)
    topAccent:SetPoint("TOPRIGHT", toastFrame, "TOPRIGHT", -1, -1)
    toastFrame.topAccent = topAccent

    local tIcon = toastFrame:CreateTexture(nil, "ARTWORK")
    tIcon:SetSize(34, 34)
    tIcon:SetPoint("LEFT", toastFrame, "LEFT", 12, 0)
    tIcon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    toastFrame.icon = tIcon

    local titleTxt = toastFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightMedium")
    titleTxt:SetJustifyH("LEFT")
    titleTxt:SetWordWrap(false)
    ns.ApplySoftShadow(titleTxt)
    toastFrame.titleTxt = titleTxt

    local subTxt = toastFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    subTxt:SetPoint("TOPLEFT", titleTxt, "BOTTOMLEFT", 0, -4)
    subTxt:SetJustifyH("LEFT")
    subTxt:SetWordWrap(false)
    subTxt:SetTextColor(0.82, 0.84, 0.88)
    ns.ApplySoftShadow(subTxt)
    toastFrame.subTxt = subTxt

    toastFrame:Hide()

    -- B. 双人对照“指哪讲哪”小卡片（支持拖拽位置记忆）
    briefCard = CreateFrame("Frame", "HunterCoopTargetBrief", UIParent)
    briefCard:SetSize(376, 76)
    ns:RegisterHudFrame("brief", briefCard, "TOP", "TOP", 0, -150)
    briefCard:SetFrameStrata("MEDIUM")
    briefCard:SetClampedToScreen(true)
    briefCard:SetMovable(true)
    briefCard:EnableMouse(true)
    briefCard:RegisterForDrag("LeftButton")
    briefCard:SetScript("OnDragStart", briefCard.StartMoving)
    briefCard:SetScript("OnDragStop", function(f)
        f:StopMovingOrSizing()
        ns:SaveHudAnchor("brief", f)
    end)

    local bcBorder = briefCard:CreateTexture(nil, "BACKGROUND")
    bcBorder:SetAllPoints(briefCard)
    bcBorder:SetColorTexture(0.38, 0.32, 0.20, 0.85)

    local bcBg = briefCard:CreateTexture(nil, "BORDER")
    bcBg:SetPoint("TOPLEFT", briefCard, "TOPLEFT", 1, -1)
    bcBg:SetPoint("BOTTOMRIGHT", briefCard, "BOTTOMRIGHT", -1, 1)
    bcBg:SetColorTexture(0.07, 0.07, 0.09, 0.91)

    local bcAccent = briefCard:CreateTexture(nil, "ARTWORK")
    bcAccent:SetHeight(2)
    bcAccent:SetPoint("TOPLEFT", briefCard, "TOPLEFT", 1, -1)
    bcAccent:SetPoint("TOPRIGHT", briefCard, "TOPRIGHT", -1, -1)
    briefCard.topAccent = bcAccent

    local bIcon = briefCard:CreateTexture(nil, "ARTWORK")
    bIcon:SetSize(28, 28)
    bIcon:SetPoint("TOPLEFT", briefCard, "TOPLEFT", 10, -8)
    bIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    briefCard.icon = bIcon

    local mobName = briefCard:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    mobName:SetPoint("TOPLEFT", bIcon, "TOPRIGHT", 8, 1)
    mobName:SetTextColor(1.0, 0.82, 0.0)
    ns.ApplySoftShadow(mobName)
    briefCard.mobName = mobName

    local warnLine = briefCard:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    warnLine:SetPoint("TOPLEFT", mobName, "BOTTOMLEFT", 0, -2)
    warnLine:SetJustifyH("LEFT")
    warnLine:SetWordWrap(false)
    ns.ApplySoftShadow(warnLine)
    briefCard.warnLine = warnLine

    local myLine = briefCard:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    myLine:SetPoint("TOPLEFT", briefCard, "TOPLEFT", 10, -42)
    myLine:SetJustifyH("LEFT")
    myLine:SetWordWrap(false)
    ns.ApplySoftShadow(myLine)
    briefCard.myLine = myLine

    local partnerLine = briefCard:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    partnerLine:SetPoint("TOPLEFT", myLine, "BOTTOMLEFT", 0, -4)
    partnerLine:SetJustifyH("LEFT")
    partnerLine:SetWordWrap(false)
    ns.ApplySoftShadow(partnerLine)
    briefCard.partnerLine = partnerLine

    briefCard:Hide()

    -- C. 【双猎同屏战术坞（Duo Tactical Dock）】—— 双宠血条 + 假死/蛛网/陷阱 + 一键标怪
    duoDock = CreateFrame("Frame", "HunterCoopDuoDock", UIParent)
    duoDock:SetSize(324, 90)
    ns:RegisterHudFrame("dock", duoDock, "BOTTOMRIGHT", "BOTTOMRIGHT", -310, 175)
    duoDock:SetFrameStrata("LOW")
    duoDock:SetClampedToScreen(true)
    duoDock:SetMovable(true)
    duoDock:EnableMouse(true)
    duoDock:RegisterForDrag("LeftButton")
    duoDock:SetScript("OnDragStart", duoDock.StartMoving)
    duoDock:SetScript("OnDragStop", function(f)
        f:StopMovingOrSizing()
        ns:SaveHudAnchor("dock", f)
    end)

    local dBorder = duoDock:CreateTexture(nil, "BACKGROUND")
    dBorder:SetAllPoints(duoDock)
    dBorder:SetColorTexture(0.36, 0.30, 0.18, 0.85)

    local dBg = duoDock:CreateTexture(nil, "BORDER")
    dBg:SetPoint("TOPLEFT", duoDock, "TOPLEFT", 1, -1)
    dBg:SetPoint("BOTTOMRIGHT", duoDock, "BOTTOMRIGHT", -1, 1)
    dBg:SetColorTexture(0.08, 0.08, 0.10, 0.88)

    local mySlot = CreateDuoSlotBar(duoDock)
    mySlot:SetPoint("TOPLEFT", duoDock, "TOPLEFT", 6, -5)
    duoDock.mySlot = mySlot

    local partnerSlot = CreateDuoSlotBar(duoDock)
    partnerSlot:SetPoint("TOPRIGHT", duoDock, "TOPRIGHT", -6, -5)
    duoDock.partnerSlot = partnerSlot

    local function CreateDockMarkBtn(label, iconTex, markIdx, xOffset)
        local btn = CreateFrame("Button", nil, duoDock)
        btn:SetSize(154, 24)
        btn:SetPoint("BOTTOMLEFT", duoDock, "BOTTOMLEFT", xOffset, 5)

        local bg = btn:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints(btn)
        bg:SetColorTexture(0.16, 0.14, 0.10, 0.92)

        local hl = btn:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints(btn)
        hl:SetColorTexture(1.0, 0.85, 0.35, 0.18)

        local ic = btn:CreateTexture(nil, "ARTWORK")
        ic:SetSize(14, 14)
        ic:SetPoint("LEFT", btn, "LEFT", 24, 0)
        ic:SetTexture(iconTex)

        local txt = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        txt:SetPoint("LEFT", ic, "RIGHT", 6, 0)
        txt:SetText(label)
        txt:SetTextColor(0.95, 0.88, 0.68)
        ns.ApplySoftShadow(txt)

        btn:RegisterForDrag("LeftButton")
        btn:SetScript("OnDragStart", function() duoDock:StartMoving() end)
        btn:SetScript("OnDragStop", function()
            duoDock:StopMovingOrSizing()
            ns:SaveHudAnchor("dock", duoDock)
        end)
        btn:SetScript("OnClick", function() ns:AssignTargetMark(markIdx) end)
        return btn
    end

    CreateDockMarkBtn("集火目标", "Interface\\TargetingFrame\\UI-RaidTargetingIcon_8", 8, 6)
    CreateDockMarkBtn("交由控场", "Interface\\TargetingFrame\\UI-RaidTargetingIcon_7", 7, 164)

    local function CreateBindingProxy(btnName, onClickFn)
        local b = CreateFrame("Button", btnName, UIParent)
        b:RegisterForClicks("AnyDown", "AnyUp")
        b:SetScript("OnClick", function(_, _, down)
            local useDown = true
            if C_CVar and C_CVar.GetCVarBool then
                useDown = C_CVar.GetCVarBool("ActionButtonUseKeyDown")
            end
            if (useDown and down) or (not useDown and not down) then
                onClickFn()
            end
        end)
    end
    CreateBindingProxy("HunterCoopQuickMarkBtn",   function() ns:TriggerQuickCoopMark() end)
    CreateBindingProxy("HunterCoopKillMarkBtn",    function() ns:AssignTargetMark(8) end)
    CreateBindingProxy("HunterCoopCCMarkBtn",      function() ns:AssignTargetMark(7) end)
    CreateBindingProxy("HunterCoopTogglePanelBtn", function()
        if _G.WowfHunterSuite and _G.WowfHunterSuite.OpenSmartDefault then
            _G.WowfHunterSuite:OpenSmartDefault()
        elseif ns.ToggleMainPanel then
            ns:ToggleMainPanel()
        end
    end)

    local relayNotified = false
    local hudAcc = 0
    duoDock:SetScript("OnUpdate", function(self, elapsed)
        hudAcc = hudAcc + elapsed
        if hudAcc < 0.1 then
            return
        end
        hudAcc = 0

        local now = GetTime()
        local myRole = ns:GetMyRole()
        local pRole = ns.partnerRole or (myRole == "tank" and "sniper" or "tank")
        local myShort = ns.ShortPlayerName(UnitName("player")) or "我"
        local pShort = ns.partnerName or ns.demoPartnerName or (myRole == "tank" and "郝无聊" or "郝漂亮")
        local isPreview = (now < manualDockPreviewUntil)
        local pConnected = (ns.partnerName ~= nil) or IsInGroup() or isPreview

        self.mySlot.roleIcon:SetTexture(ns:GetRoleTexture(myRole))
        self.mySlot.nameTxt:SetText(myShort)
        self.partnerSlot.roleIcon:SetTexture(ns:GetRoleTexture(pRole))
        self.partnerSlot.nameTxt:SetText(pShort)

        -- 1. 刷新双方宠物实时血条
        local myHasPet = UnitExists("pet")
        local myPetDead = myHasPet and UnitIsDeadOrGhost("pet")
        local myPetPct = 100
        if myHasPet and not myPetDead then
            local hp, maxHp = UnitHealth("pet"), UnitHealthMax("pet")
            if hp and maxHp and not ns.IsSecret(hp) and not ns.IsSecret(maxHp) and maxHp > 0 then
                myPetPct = math.floor((hp / maxHp) * 100 + 0.5)
            end
        end
        UpdatePetMicroBar(self.mySlot, myHasPet, myPetDead, myPetPct, true)

        local pHasPet, pPetDead, pPetPct = ResolvePartnerPetState()
        if isPreview and pHasPet == nil then
            pHasPet, pPetDead, pPetPct = true, false, 82
        end
        UpdatePetMicroBar(self.partnerSlot, pHasPet, pPetDead, pPetPct, pConnected and (pHasPet ~= nil))

        -- 2. 刷新我方假死 / 陷阱 / 控场下微条
        local myFdRem = math.max(0, (ns.myFeignEnd or 0) - now)
        local myTrapRem = math.max(0, (ns.myTrapEnd or 0) - now)
        local myCtrlRem = math.max(0, (ns.myControlEnd or 0) - now)
        self.mySlot.fdGlow:SetShown(myFdRem > 0)
        self.mySlot.stateTag:SetText(myFdRem > 0 and "|cffffd100假死!|r" or "")

        if myFdRem > 0 then
            self.mySlot.bar:SetMinMaxValues(0, 5)
            self.mySlot.bar:SetValue(myFdRem)
            self.mySlot.bar:SetStatusBarColor(0.95, 0.76, 0.15, 0.95)
            self.mySlot.barTxt:SetText(string.format("假死卸仇 %.0fs", myFdRem))
        elseif myTrapRem > 0 then
            self.mySlot.bar:SetMinMaxValues(0, 30)
            self.mySlot.bar:SetValue(math.min(30, myTrapRem))
            self.mySlot.bar:SetStatusBarColor(0.25, 0.68, 0.95, 0.95)
            self.mySlot.barTxt:SetText(string.format("%s %.0fs", (ns.myTrapName or "陷阱"):gsub("陷阱",""), myTrapRem))
        elseif myCtrlRem > 0 then
            self.mySlot.bar:SetMinMaxValues(0, 8)
            self.mySlot.bar:SetValue(math.min(8, myCtrlRem))
            self.mySlot.bar:SetStatusBarColor(0.55, 0.45, 0.95, 0.95)
            self.mySlot.barTxt:SetText(string.format("%s %.0fs", ns.myControlName or "控场", myCtrlRem))
        else
            self.mySlot.bar:SetMinMaxValues(0, 30)
            self.mySlot.bar:SetValue(30)
            self.mySlot.bar:SetStatusBarColor(0.20, 0.66, 0.38, 0.85)
            self.mySlot.barTxt:SetText("控场就绪")
        end

        -- 3. 刷新队友假死 / 陷阱 / 控场下微条
        local pFdRem = math.max(0, (ns.partnerFeignEnd or 0) - now)
        local pTrapRem = math.max(0, (ns.partnerTrapEnd or 0) - now)
        local pCtrlRem = math.max(0, (ns.partnerControlEnd or 0) - now)
        self.partnerSlot.fdGlow:SetShown(pFdRem > 0)
        self.partnerSlot.stateTag:SetText(pFdRem > 0 and "|cffffd100假死!|r" or "")

        if pFdRem > 0 then
            self.partnerSlot.bar:SetMinMaxValues(0, 5)
            self.partnerSlot.bar:SetValue(pFdRem)
            self.partnerSlot.bar:SetStatusBarColor(0.98, 0.72, 0.12, 0.96)
            self.partnerSlot.barTxt:SetText(string.format("假死卸仇 %.0fs", pFdRem))
        elseif pTrapRem > 0 then
            self.partnerSlot.bar:SetMinMaxValues(0, 30)
            self.partnerSlot.bar:SetValue(math.min(30, pTrapRem))
            self.partnerSlot.bar:SetStatusBarColor(0.92, 0.58, 0.18, 0.95)
            self.partnerSlot.barTxt:SetText(string.format("%s %.0fs", (ns.partnerTrapName or "陷阱"):gsub("陷阱",""), pTrapRem))
            if pTrapRem <= 3.2 and pTrapRem >= 2.4 and myTrapRem <= 0 and not relayNotified then
                relayNotified = true
                ShowUnifiedToast("队友陷阱 3 秒结束，你的陷阱已就绪可接力！", nil, "Interface\\Icons\\Spell_Frost_ChainsOfIce", "info", 3.2, nil)
            end
        elseif pCtrlRem > 0 then
            self.partnerSlot.bar:SetMinMaxValues(0, 8)
            self.partnerSlot.bar:SetValue(math.min(8, pCtrlRem))
            self.partnerSlot.bar:SetStatusBarColor(0.62, 0.45, 0.95, 0.95)
            self.partnerSlot.barTxt:SetText(string.format("%s %.0fs", ns.partnerControlName or "控场", pCtrlRem))
        else
            relayNotified = false
            self.partnerSlot.bar:SetMinMaxValues(0, 30)
            if ns.partnerName or isPreview then
                self.partnerSlot.bar:SetValue(30)
                self.partnerSlot.bar:SetStatusBarColor(0.20, 0.66, 0.38, 0.85)
                self.partnerSlot.barTxt:SetText("控场就绪")
            else
                self.partnerSlot.bar:SetValue(0)
                self.partnerSlot.barTxt:SetText("|cff888890待组队|r")
            end
        end

        if not IsInInstance() and not IsInGroup() and myTrapRem <= 0 and pTrapRem <= 0 and myFdRem <= 0 and pFdRem <= 0 and not isPreview then
            self:Hide()
        end
    end)

    -- 监听进队/进本自动刷新战术坞显隐
    local hudEvents = CreateFrame("Frame")
    hudEvents:RegisterEvent("PLAYER_ENTERING_WORLD")
    hudEvents:RegisterEvent("GROUP_ROSTER_UPDATE")
    hudEvents:RegisterEvent("PLAYER_TARGET_CHANGED")
    hudEvents:RegisterEvent("UNIT_TARGET")
    hudEvents:RegisterEvent("UNIT_SPELLCAST_START")
    hudEvents:RegisterEvent("UNIT_SPELLCAST_STOP")
    hudEvents:RegisterEvent("UNIT_SPELLCAST_INTERRUPTED")
    hudEvents:SetScript("OnEvent", function(_, event, unit, _, spellID)
        if event == "PLAYER_ENTERING_WORLD" or event == "GROUP_ROSTER_UPDATE" then
            ns:RefreshSynergyHUD()
        elseif event == "PLAYER_TARGET_CHANGED" or (event == "UNIT_TARGET" and unit == "party1") then
            RefreshTargetBrief(nil)
        elseif event == "UNIT_SPELLCAST_START" and unit == "target" then
            local sName = ns.GetSpellNameSafe(spellID)
            if IsCriticalSpellName(sName) then
                if ns.db and ns.db.sound then PlaySound(8959, "Master") end
                RefreshTargetBrief(sName)
            end
        elseif (event == "UNIT_SPELLCAST_STOP" or event == "UNIT_SPELLCAST_INTERRUPTED") and unit == "target" then
            RefreshTargetBrief(nil)
        end
    end)

    self:RefreshSynergyHUD()
end
