local _, ns = ...

local BANNER_WIDTH = 390
local BANNER_HEIGHT = 102
local AUTO_HIDE_SECONDS = 16

local bannerFrame
local secureBtn
local flashFrame
local hideTimer

ns.currentAlertName = nil
local pendingTargetName = nil
local pendingHideSecure = false

local function IsMatchingClickPhase(down)
    local useKeyDown = true
    if C_CVar and C_CVar.GetCVarBool then
        useKeyDown = C_CVar.GetCVarBool("ActionButtonUseKeyDown")
    elseif GetCVarBool then
        useKeyDown = GetCVarBool("ActionButtonUseKeyDown")
    end
    if useKeyDown then
        return down == true
    else
        return down == false
    end
end

function ns:ApplyAlertPosition()
    if not bannerFrame or not self.db then
        return
    end
    local scale = self.db.bannerScale or 1.0
    bannerFrame:SetScale(scale)

    local pt = self.db.point or "TOP"
    local rpt = self.db.relPoint or "TOP"
    local x = self.db.x or 0
    local y = self.db.y or -130

    bannerFrame:ClearAllPoints()
    bannerFrame:SetPoint(pt, UIParent, rpt, x, y)

    if secureBtn and not InCombatLockdown() then
        secureBtn:SetScale(scale)
        secureBtn:ClearAllPoints()
        secureBtn:SetPoint(pt, UIParent, rpt, x, y)
    end
end

local function SaveBannerPosition(frame)
    local pt, _, rpt, x, y = frame:GetPoint(1)
    if pt and rpt and ns.db then
        ns.db.point = pt
        ns.db.relPoint = rpt
        ns.db.x = math.floor((x or 0) + 0.5)
        ns.db.y = math.floor((y or -130) + 0.5)
        ns:ApplyAlertPosition()
    end
end

local function BindSecureTarget(mobName)
    if not secureBtn or InCombatLockdown() or not mobName or mobName == "" then
        return false
    end
    ns:ApplyAlertPosition()
    secureBtn:SetAttribute("type1", "macro")
    secureBtn:SetAttribute("macrotext1", "/targetexact " .. mobName)
    secureBtn:Show()
    pendingTargetName = nil
    pendingHideSecure = false
    if bannerFrame and bannerFrame.hintText then
        bannerFrame.hintText:SetText("|cff00ff96左键选中并标骷髅|r  |cffaaaaaa·  右键关闭  ·  Shift拖拽移动|r")
    end
    return true
end

function ns:HideAlert()
    if hideTimer then
        hideTimer:Cancel()
        hideTimer = nil
    end
    pendingTargetName = nil
    if bannerFrame then
        bannerFrame:Hide()
    end
    if secureBtn then
        if not InCombatLockdown() then
            secureBtn:Hide()
            pendingHideSecure = false
        else
            pendingHideSecure = true
        end
    end
end

local function PlayScreenFlash(isDanger)
    if not flashFrame then
        return
    end
    if flashFrame.tex then
        if isDanger then
            flashFrame.tex:SetVertexColor(1.0, 0.12, 0.12, 0.65)
        else
            flashFrame.tex:SetVertexColor(1.0, 0.72, 0.15, 0.55)
        end
    end
    flashFrame.animGroup:Stop()
    flashFrame:Show()
    flashFrame.animGroup:Play()
end

function ns:InitAlertFrame()
    if bannerFrame then
        return
    end

    -- 1. 全屏边缘微闪提示层（不拦截任何鼠标点击）
    flashFrame = CreateFrame("Frame", nil, UIParent)
    flashFrame:SetAllPoints(UIParent)
    flashFrame:SetFrameStrata("FULLSCREEN_DIALOG")
    flashFrame:EnableMouse(false)
    flashFrame:Hide()

    local flashTex = flashFrame:CreateTexture(nil, "BACKGROUND")
    flashTex:SetAllPoints(flashFrame)
    flashTex:SetTexture("Interface\\FullScreenTextures\\LowHealth")
    flashTex:SetBlendMode("ADD")
    flashTex:SetVertexColor(1.0, 0.72, 0.15, 0.55)
    flashFrame.tex = flashTex

    local ag = flashFrame:CreateAnimationGroup()
    local fadeIn = ag:CreateAnimation("Alpha")
    fadeIn:SetFromAlpha(0)
    fadeIn:SetToAlpha(0.75)
    fadeIn:SetDuration(0.2)
    fadeIn:SetOrder(1)
    local fadeOut = ag:CreateAnimation("Alpha")
    fadeOut:SetFromAlpha(0.75)
    fadeOut:SetToAlpha(0)
    fadeOut:SetDuration(0.85)
    fadeOut:SetOrder(2)
    ag:SetScript("OnFinished", function()
        flashFrame:Hide()
    end)
    flashFrame.animGroup = ag

    -- 2. 底层视觉横幅（普通 Frame，战斗内外均可自由显示/隐藏，零污染）
    bannerFrame = CreateFrame("Frame", "RareHunterBannerFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    bannerFrame:SetSize(BANNER_WIDTH, BANNER_HEIGHT)
    bannerFrame:SetFrameStrata("HIGH")
    bannerFrame:SetFrameLevel(20)
    bannerFrame:SetClampedToScreen(true)
    bannerFrame:SetMovable(true)
    bannerFrame:EnableMouse(true)
    bannerFrame:RegisterForDrag("LeftButton")

    if bannerFrame.SetBackdrop then
        bannerFrame:SetBackdrop({
            bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border",
            tile = true,
            tileSize = 32,
            edgeSize = 24,
            insets = { left = 6, right = 6, top = 6, bottom = 6 },
        })
        bannerFrame:SetBackdropColor(0.06, 0.08, 0.12, 0.94)
    end

    local icon = bannerFrame:CreateTexture(nil, "ARTWORK")
    icon:SetSize(44, 44)
    icon:SetPoint("TOPLEFT", bannerFrame, "TOPLEFT", 14, -14)
    icon:SetTexture("Interface\\Icons\\Ability_Hunter_SniperShot")
    bannerFrame.icon = icon

    local headerText = bannerFrame:CreateFontString(nil, "OVERLAY")
    headerText:SetFont(STANDARD_TEXT_FONT, 12, "OUTLINE")
    headerText:SetPoint("TOPLEFT", icon, "TOPRIGHT", 10, 1)
    headerText:SetText("|cffffd100★ 发现稀有目标 ★|r")
    bannerFrame.headerText = headerText

    local nameText = bannerFrame:CreateFontString(nil, "OVERLAY")
    nameText:SetFont(STANDARD_TEXT_FONT, 17, "OUTLINE")
    nameText:SetPoint("TOPLEFT", headerText, "BOTTOMLEFT", 0, -3)
    nameText:SetWidth(BANNER_WIDTH - 80)
    nameText:SetJustifyH("LEFT")
    nameText:SetWordWrap(false)
    nameText:SetTextColor(1.0, 0.55, 0.1)
    bannerFrame.nameText = nameText

    local subText = bannerFrame:CreateFontString(nil, "OVERLAY")
    subText:SetFont(STANDARD_TEXT_FONT, 11, "OUTLINE")
    subText:SetPoint("TOPRIGHT", bannerFrame, "TOPRIGHT", -14, -13)
    subText:SetTextColor(0.85, 0.9, 1.0)
    bannerFrame.subText = subText

    local hunterText = bannerFrame:CreateFontString(nil, "OVERLAY")
    hunterText:SetFont(STANDARD_TEXT_FONT, 11, "OUTLINE")
    hunterText:SetPoint("BOTTOMLEFT", bannerFrame, "BOTTOMLEFT", 14, 25)
    hunterText:SetWidth(BANNER_WIDTH - 28)
    hunterText:SetJustifyH("LEFT")
    hunterText:SetWordWrap(false)
    hunterText:SetTextColor(0.9, 0.95, 1.0)
    bannerFrame.hunterText = hunterText

    local hintText = bannerFrame:CreateFontString(nil, "OVERLAY")
    hintText:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
    hintText:SetPoint("BOTTOM", bannerFrame, "BOTTOM", 0, 8)
    bannerFrame.hintText = hintText

    -- 当处于战斗中（顶层安全按钮未覆盖）时，右键视觉框依然可随时关闭
    bannerFrame:SetScript("OnMouseUp", function(_, button)
        if button == "RightButton" then
            ns:HideAlert()
        end
    end)
    bannerFrame:SetScript("OnDragStart", function(self)
        if IsShiftKeyDown() and not InCombatLockdown() then
            self:StartMoving()
        end
    end)
    bannerFrame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SaveBannerPosition(self)
    end)

    bannerFrame:Hide()

    -- 3. 顶层透明安全选怪按钮（独立锚点至 UIParent，避免污染移动锁）
    secureBtn = CreateFrame("Button", "RareHunterSecureTargetButton", UIParent, "SecureActionButtonTemplate")
    secureBtn:SetSize(BANNER_WIDTH, BANNER_HEIGHT)
    secureBtn:SetFrameStrata("HIGH")
    secureBtn:SetFrameLevel(25)
    secureBtn:RegisterForClicks("AnyDown", "AnyUp")
    secureBtn:RegisterForDrag("LeftButton")

    local hl = secureBtn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(secureBtn)
    hl:SetColorTexture(1.0, 0.85, 0.3, 0.14)

    secureBtn:SetScript("PostClick", function(_, button, down)
        if not IsMatchingClickPhase(down) then
            return
        end
        if button == "RightButton" then
            ns:HideAlert()
            return
        end
        if button == "LeftButton" and not IsShiftKeyDown() and ns.currentAlertName then
            local tName = UnitExists("target") and UnitName("target") or nil
            if tName and not ns.IsSecret(tName) and tName == ns.currentAlertName then
                local marker = (ns.db and ns.db.raidMarker) or 8
                if marker > 0 and GetRaidTargetIndex("target") ~= marker then
                    pcall(SetRaidTarget, "target", marker)
                end
                UIErrorsFrame:AddMessage("已锁定目标：" .. ns.currentAlertName, 0.1, 1.0, 0.5)
            else
                UIErrorsFrame:AddMessage("尚未选中 <" .. ns.currentAlertName .. ">（可能超出50码距离，靠近后再点）", 1.0, 0.82, 0.2)
            end
        end
    end)

    secureBtn:SetScript("OnDragStart", function()
        if IsShiftKeyDown() and not InCombatLockdown() and bannerFrame then
            bannerFrame:StartMoving()
        end
    end)
    secureBtn:SetScript("OnDragStop", function()
        if bannerFrame then
            bannerFrame:StopMovingOrSizing()
            SaveBannerPosition(bannerFrame)
        end
    end)

    secureBtn:Hide()

    -- 4. 监听战斗状态切换：脱战自动补绑宏或清理残留安全按钮
    local combatWatcher = CreateFrame("Frame")
    combatWatcher:RegisterEvent("PLAYER_REGEN_ENABLED")
    combatWatcher:SetScript("OnEvent", function()
        if pendingHideSecure and secureBtn then
            secureBtn:Hide()
            pendingHideSecure = false
        elseif pendingTargetName and bannerFrame and bannerFrame:IsShown() then
            BindSecureTarget(pendingTargetName)
        end
    end)

    self:ApplyAlertPosition()
end

function ns:ShowAlert(info, locText, silentUpgrade)
    if not bannerFrame then
        self:InitAlertFrame()
    end

    self.currentAlertName = info.name
    local isDanger = (info.alertKind == "danger")
    local classLabel, detailText = self:FormatRareLabel(info)

    if bannerFrame.SetBackdropColor then
        if isDanger then
            bannerFrame:SetBackdropColor(0.24, 0.03, 0.03, 0.95)
        else
            bannerFrame:SetBackdropColor(0.06, 0.08, 0.12, 0.94)
        end
    end

    if isDanger then
        local peerTag = info.fromPeer and ("(" .. info.fromPeer .. "共享)") or ""
        bannerFrame.headerText:SetText("|cffff3333▲ 高危巡逻预警" .. peerTag .. " ▲|r")
        bannerFrame.nameText:SetTextColor(1.0, 0.25, 0.25)
        bannerFrame.icon:SetTexture("Interface\\Icons\\Ability_Creature_Cursed_02")
    elseif info.fromPeer then
        bannerFrame.headerText:SetText("|cff66ffbb★ 队友[" .. info.fromPeer .. "]共享发现 ★|r")
        bannerFrame.nameText:SetTextColor(1.0, 0.72, 0.15)
        bannerFrame.icon:SetTexture("Interface\\Icons\\Ability_Hunter_BeastCall")
    elseif info.radarDirection then
        bannerFrame.headerText:SetText("|cff55eeff★ 100码小地图雷达发现 ★|r")
        bannerFrame.nameText:SetTextColor(1.0, 0.72, 0.15)
        bannerFrame.icon:SetTexture("Interface\\Icons\\Ability_Hunter_EagleEye")
    elseif info.alertKind == "tame" or info.creatureType == "野兽" or (self.GetPetFamilyInfo and self:GetPetFamilyInfo(info)) then
        bannerFrame.headerText:SetText(string.format("|cff00ff96★ 发现%s ★|r", classLabel))
        bannerFrame.nameText:SetTextColor(1.0, 0.62, 0.12)
        bannerFrame.icon:SetTexture("Interface\\Icons\\Ability_Hunter_BeastTaming")
    else
        bannerFrame.headerText:SetText(string.format("|cffffd100★ 发现%s ★|r", classLabel))
        bannerFrame.nameText:SetTextColor(1.0, 0.55, 0.1)
        bannerFrame.icon:SetTexture("Interface\\Icons\\Ability_Hunter_SniperShot")
    end

    if info.radarDirection then
        bannerFrame.nameText:SetText(string.format("%s  |cffcccccc(%s)|r", info.name or "未知稀有", detailText))
        bannerFrame.subText:SetText("|cff55eeff" .. info.radarDirection .. "|r")
    else
        bannerFrame.nameText:SetText(info.name or "未知稀有")
        bannerFrame.subText:SetText(detailText)
    end

    local advice = self.FormatHunterAdvice and self:FormatHunterAdvice(info) or nil
    bannerFrame.hunterText:SetText(advice or ("|cffaaaaaa位置：" .. tostring(locText or "") .. "|r"))

    self:ApplyAlertPosition()
    bannerFrame:Show()

    if not InCombatLockdown() then
        BindSecureTarget(info.name)
        if info.radarDirection then
            bannerFrame.hintText:SetText("|cff55eeff顺方位靠近后左键选中标骷髅|r  |cffaaaaaa·  右键关闭  ·  Shift拖拽|r")
        end
    else
        pendingTargetName = info.name
        bannerFrame.hintText:SetText("|cffff6644战斗中：脱战瞬间自动激活左键选怪|r  |cffaaaaaa·  右键关闭|r")
    end

    if not silentUpgrade then
        if self.db and self.db.sound then
            local soundID = isDanger and ((SOUNDKIT and SOUNDKIT.PVP_THROUGH_QUEUE) or 8459) or ((SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959)
            PlaySound(soundID, "Master")
        end
        PlayScreenFlash(isDanger)
    end

    if hideTimer then
        hideTimer:Cancel()
    end
    hideTimer = C_Timer.NewTimer(AUTO_HIDE_SECONDS, function()
        hideTimer = nil
        ns:HideAlert()
    end)
end
