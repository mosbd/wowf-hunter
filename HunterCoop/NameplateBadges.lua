local _, ns = ...

local BADGE_STYLES = {
    heal = {
        label = "断奶",
        icon  = "Interface\\Icons\\Spell_Nature_MagicImmunity",
        bg    = { 0.42, 0.06, 0.06, 0.92 },
        edge  = { 1.0,  0.30, 0.30, 0.95 },
        text  = { 1.0,  0.85, 0.85 },
    },
    flee = {
        label = "防逃",
        icon  = "Interface\\Icons\\Spell_Nature_Web",
        bg    = { 0.38, 0.20, 0.04, 0.92 },
        edge  = { 1.0,  0.68, 0.18, 0.95 },
        text  = { 1.0,  0.90, 0.65 },
    },
    tame = {
        label = "可抓",
        icon  = "Interface\\Icons\\Ability_Hunter_BeastTaming",
        bg    = { 0.06, 0.30, 0.14, 0.92 },
        edge  = { 0.25, 0.95, 0.52, 0.95 },
        text  = { 0.75, 1.0,  0.82 },
    },
    boss = {
        label = "首领",
        icon  = "Interface\\Icons\\Ability_Hunter_SniperShot",
        bg    = { 0.28, 0.22, 0.06, 0.92 },
        edge  = { 1.0,  0.82, 0.20, 0.95 },
        text  = { 1.0,  0.92, 0.55 },
    },
    casting = {
        label = "快断条!",
        icon  = "Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew",
        bg    = { 0.55, 0.05, 0.05, 0.96 },
        edge  = { 1.0,  0.20, 0.20, 1.0  },
        text  = { 1.0,  0.95, 0.95 },
    },
}

local CRITICAL_CASTS = {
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

local function IsCriticalCast(sName)
    if not sName or ns.IsSecret(sName) or type(sName) ~= "string" then
        return false
    end
    for _, kw in ipairs(CRITICAL_CASTS) do
        if sName:find(kw, 1, true) then
            return true
        end
    end
    return false
end

local function EnsurePlateBadge(plate)
    if plate.HunterCoopBadge then
        return plate.HunterCoopBadge
    end

    local badge = CreateFrame("Frame", nil, plate)
    badge:SetSize(58, 18)
    badge:SetPoint("BOTTOM", plate, "TOP", 0, 2)
    badge:SetFrameStrata("HIGH")
    badge:EnableMouse(false)

    local border = badge:CreateTexture(nil, "BACKGROUND")
    border:SetAllPoints(badge)
    badge.border = border

    local bg = badge:CreateTexture(nil, "BORDER")
    bg:SetPoint("TOPLEFT", badge, "TOPLEFT", 1, -1)
    bg:SetPoint("BOTTOMRIGHT", badge, "BOTTOMRIGHT", -1, 1)
    badge.bg = bg

    local icon = badge:CreateTexture(nil, "ARTWORK")
    icon:SetSize(14, 14)
    icon:SetPoint("LEFT", badge, "LEFT", 3, 0)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    badge.icon = icon

    local txt = badge:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    txt:SetFont(STANDARD_TEXT_FONT, 11, "")
    txt:SetPoint("LEFT", icon, "RIGHT", 4, 0)
    ns.ApplySoftShadow(txt)
    badge.txt = txt

    badge:Hide()
    plate.HunterCoopBadge = badge
    return badge
end

local function ApplyBadgeStyle(badge, styleKey, customText)
    local st = BADGE_STYLES[styleKey] or BADGE_STYLES.boss
    badge.icon:SetTexture(st.icon)
    badge.bg:SetColorTexture(st.bg[1], st.bg[2], st.bg[3], st.bg[4])
    badge.border:SetColorTexture(st.edge[1], st.edge[2], st.edge[3], st.edge[4])
    badge.txt:SetTextColor(st.text[1], st.text[2], st.text[3])
    badge.txt:SetText(customText or st.label)

    local tw = badge.txt:GetStringWidth() or 28
    badge:SetWidth(math.max(52, math.ceil(tw + 24)))
    badge:Show()
end

local function UpdateUnitNameplateBadge(unit, castSpellOverride)
    if not (C_NamePlate and C_NamePlate.GetNamePlateForUnit) or not unit then
        return
    end
    local plate = C_NamePlate.GetNamePlateForUnit(unit)
    if not plate or ns.IsSecret(plate) then
        return
    end

    if not (ns.db and ns.db.enabled and ns.db.nameplateBadges) then
        if plate.HunterCoopBadge then
            plate.HunterCoopBadge:Hide()
        end
        return
    end

    if not UnitExists(unit) or UnitIsPlayer(unit) or UnitPlayerControlled(unit) or UnitIsDead(unit) then
        if plate.HunterCoopBadge then
            plate.HunterCoopBadge:Hide()
        end
        return
    end

    if castSpellOverride then
        local badge = EnsurePlateBadge(plate)
        ApplyBadgeStyle(badge, "casting", "断:" .. castSpellOverride:sub(1, 6))
        return
    end

    local guid = UnitGUID(unit)
    local name = UnitName(unit)
    if not guid or ns.IsSecret(guid) or ns.IsUnknownName(name) then
        if plate.HunterCoopBadge then
            plate.HunterCoopBadge:Hide()
        end
        return
    end

    local npcID = ns.ParseNpcID(guid)
    local brief = ns:GetMobBrief(npcID, name)
    if not brief then
        if plate.HunterCoopBadge then
            plate.HunterCoopBadge:Hide()
        end
        return
    end

    local kind = brief.badge
        or (brief.isTame and "tame")
        or ((npcID and ns.BOSS_TO_STEP and ns.BOSS_TO_STEP[npcID]) and "boss")
        or nil

    if not kind then
        if plate.HunterCoopBadge then
            plate.HunterCoopBadge:Hide()
        end
        return
    end

    local badge = EnsurePlateBadge(plate)
    ApplyBadgeStyle(badge, kind, brief.badgeText)
end

function ns:RefreshAllNameplateBadges()
    if not (C_NamePlate and C_NamePlate.GetNamePlates) then
        return
    end
    local plates = C_NamePlate.GetNamePlates()
    for _, plate in ipairs(plates or {}) do
        local unit = plate and plate.namePlateUnitToken
        if unit and not ns.IsSecret(unit) then
            UpdateUnitNameplateBadge(unit, nil)
        elseif plate and plate.HunterCoopBadge then
            plate.HunterCoopBadge:Hide()
        end
    end
end

function ns:InitNameplateBadges()
    local f = CreateFrame("Frame")
    f:RegisterEvent("NAME_PLATE_UNIT_ADDED")
    f:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
    f:RegisterEvent("UNIT_NAME_UPDATE")
    f:RegisterEvent("UNIT_SPELLCAST_START")
    f:RegisterEvent("UNIT_SPELLCAST_STOP")
    f:RegisterEvent("UNIT_SPELLCAST_INTERRUPTED")

    f:SetScript("OnEvent", function(_, event, unit, _, spellID)
        if not unit or ns.IsSecret(unit) or type(unit) ~= "string" then
            return
        end
        if event == "NAME_PLATE_UNIT_ADDED" then
            UpdateUnitNameplateBadge(unit, nil)
        elseif event == "NAME_PLATE_UNIT_REMOVED" then
            if C_NamePlate and C_NamePlate.GetNamePlateForUnit then
                local plate = C_NamePlate.GetNamePlateForUnit(unit)
                if plate and plate.HunterCoopBadge then
                    plate.HunterCoopBadge:Hide()
                end
            end
        elseif event == "UNIT_NAME_UPDATE" and unit:find("^nameplate") then
            UpdateUnitNameplateBadge(unit, nil)
        elseif event == "UNIT_SPELLCAST_START" and unit:find("^nameplate") then
            local sName = ns.GetSpellNameSafe(spellID)
            if IsCriticalCast(sName) then
                UpdateUnitNameplateBadge(unit, sName)
            end
        elseif (event == "UNIT_SPELLCAST_STOP" or event == "UNIT_SPELLCAST_INTERRUPTED") and unit:find("^nameplate") then
            UpdateUnitNameplateBadge(unit, nil)
        end
    end)
end
