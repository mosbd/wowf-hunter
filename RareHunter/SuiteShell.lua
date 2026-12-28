local _, _ = ...

_G.WowfHunterSuite = _G.WowfHunterSuite or {}
local suite = _G.WowfHunterSuite

if suite._shellVer and suite._shellVer >= 2 then
    return
end
suite._shellVer = 2

suite.NAV_W = 204
suite.MIN_W, suite.MAX_W = 780, 1280
suite.MIN_H, suite.MAX_H = 520, 960

suite.canvases = suite.canvases or {}
suite.activeTab = suite.activeTab or nil
suite.settingsCategory = suite.settingsCategory or "general"

local shellFrame
local minimapBtn
local isResizing = false
local isRefreshingSettings = false

local SHARED_DEFAULTS = {
    fontSize = 14,
    sound = true,
    bannerScale = 1.0,
    minimapBtnAngle = 208,
    debugMode = false,
}

local function HasAtlas(atlasName)
    return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlasName) ~= nil
end

function suite.ApplySoftShadow(fontStr)
    if not fontStr then
        return
    end
    fontStr:SetShadowColor(0, 0, 0, 0.9)
    fontStr:SetShadowOffset(1, -1)
end

function suite.CreateNativeButton(parent, minW, height, text)
    local ok, btn = pcall(CreateFrame, "Button", nil, parent, "SharedButtonSmallTemplate")
    if not ok or not btn then
        btn = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    end
    if text then
        btn:SetText(text)
    end
    local fsObj = btn.GetFontString and btn:GetFontString() or btn.Text
    local textW = (fsObj and fsObj.GetStringWidth and fsObj:GetStringWidth()) or 0
    btn:SetSize(math.max(minW or 88, math.ceil(textW + 26)), height or 22)
    return btn
end

function suite:Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cffffd100[双猎助手]|r " .. tostring(msg))
end

-- ============================================================================
-- 1. 跨插件共享配置读写（窗口位置、尺寸、字号、音效、横幅缩放、调试模式统一存储）
-- ============================================================================
local function GetPrimaryDB()
    if suite.rareNS and suite.rareNS.db then
        return suite.rareNS.db
    end
    if suite.coopNS and suite.coopNS.db then
        return suite.coopNS.db
    end
    return _G.RareHunterDB or _G.HunterCoopDB
end

function suite:SyncSharedDefaults()
    local rdb = (self.rareNS and self.rareNS.db) or _G.RareHunterDB
    local cdb = (self.coopNS and self.coopNS.db) or _G.HunterCoopDB

    -- 兼容迁移旧版窗口坐标与尺寸
    if rdb and not rdb.suitePoint and rdb.guidePoint then
        rdb.suitePoint = rdb.guidePoint
        rdb.suiteRelPoint = rdb.guideRelPoint
        rdb.suiteX = rdb.guideX
        rdb.suiteY = rdb.guideY
    end
    if rdb and not rdb.suiteW and rdb.panelWidth and rdb.panelWidth >= self.MIN_W then
        rdb.suiteW = rdb.panelWidth
        rdb.suiteH = rdb.panelHeight
    end
    if cdb and not cdb.suiteW and cdb.panelW and cdb.panelW >= self.MIN_W then
        cdb.suiteW = cdb.panelW
        cdb.suiteH = cdb.panelH
    end

    local src = rdb or cdb
    if not src then
        return
    end
    for k, defVal in pairs(SHARED_DEFAULTS) do
        local val = src[k]
        if val == nil and cdb and cdb[k] ~= nil then
            val = cdb[k]
        end
        if val == nil then
            val = defVal
        end
        if rdb then rdb[k] = val end
        if cdb then cdb[k] = val end
    end

    local geoKeys = { "suitePoint", "suiteRelPoint", "suiteX", "suiteY", "suiteW", "suiteH" }
    for _, gk in ipairs(geoKeys) do
        local gv = (rdb and rdb[gk]) or (cdb and cdb[gk])
        if gv ~= nil then
            if rdb then rdb[gk] = gv end
            if cdb then cdb[gk] = gv end
        end
    end
end

function suite:GetShared(key, fallback)
    local db = GetPrimaryDB()
    if db and db[key] ~= nil then
        return db[key]
    end
    if SHARED_DEFAULTS[key] ~= nil then
        return SHARED_DEFAULTS[key]
    end
    return fallback
end

function suite:SetShared(key, val)
    local rdb = (self.rareNS and self.rareNS.db) or _G.RareHunterDB
    local cdb = (self.coopNS and self.coopNS.db) or _G.HunterCoopDB
    if rdb then rdb[key] = val end
    if cdb then cdb[key] = val end
end

function suite:GetShellMetrics()
    local fs = tonumber(self:GetShared("fontSize", 14)) or 14
    fs = math.max(10, math.min(20, math.floor(fs + 0.5)))
    local scale = fs / 12
    local autoW = math.max(860, math.floor(780 * scale))
    local autoH = math.max(560, math.floor(530 + (fs - 12) * 14))
    local w = tonumber(self:GetShared("suiteW", nil)) or autoW
    local h = tonumber(self:GetShared("suiteH", nil)) or autoH
    w = math.max(self.MIN_W, math.min(self.MAX_W, math.floor(w + 0.5)))
    h = math.max(self.MIN_H, math.min(self.MAX_H, math.floor(h + 0.5)))
    return fs, w, h
end

local function SaveShellAnchor(frame)
    if not frame then
        return
    end
    local pt, _, rpt, x, y = frame:GetPoint(1)
    if pt and rpt then
        suite:SetShared("suitePoint", pt)
        suite:SetShared("suiteRelPoint", rpt)
        suite:SetShared("suiteX", math.floor((x or 0) + 0.5))
        suite:SetShared("suiteY", math.floor((y or 0) + 0.5))
    end
end

-- ============================================================================
-- 2. 统一左栏导航构建器（所有画布共用 204px 同构左栏，切 Tab 分割线零跳动）
-- ============================================================================
function suite:CreateStandardNavPane(parentCanvas)
    local navPane = CreateFrame("Frame", nil, parentCanvas)
    navPane:SetWidth(self.NAV_W)
    navPane:SetPoint("TOPLEFT", parentCanvas, "TOPLEFT", 0, 0)
    navPane:SetPoint("BOTTOMLEFT", parentCanvas, "BOTTOMLEFT", 0, 0)
    if navPane.SetClipsChildren then
        navPane:SetClipsChildren(true)
    end
    navPane:EnableMouse(true)
    navPane:EnableMouseWheel(true)

    local navBg = navPane:CreateTexture(nil, "BACKGROUND")
    navBg:SetAllPoints(navPane)
    navBg:SetColorTexture(0.05, 0.05, 0.06, 0.45)

    local navBorder = navPane:CreateTexture(nil, "BORDER")
    navBorder:SetWidth(1)
    navBorder:SetPoint("TOPRIGHT", navPane, "TOPRIGHT", 0, 0)
    navBorder:SetPoint("BOTTOMRIGHT", navPane, "BOTTOMRIGHT", 0, 0)
    navBorder:SetColorTexture(0.32, 0.28, 0.20, 0.65)

    local scrollChild = CreateFrame("Frame", nil, navPane)
    scrollChild:SetPoint("TOPLEFT", navPane, "TOPLEFT", 0, 0)
    scrollChild:SetPoint("TOPRIGHT", navPane, "TOPRIGHT", 0, 0)
    scrollChild:SetHeight(400)
    navPane.scrollChild = scrollChild

    navPane._cursorY = -10
    navPane._contentH = 0
    navPane._scrollY = 0
    navPane.buttons = {}
    navPane._hdrPool = {}
    navPane._itemPool = {}

    local function ApplyNavScroll(newY)
        local viewH = navPane:GetHeight() or 420
        local maxScroll = math.max(0, (navPane._contentH or 0) - viewH)
        local clamped = math.max(0, math.min(maxScroll, newY or 0))
        navPane._scrollY = clamped
        scrollChild:ClearAllPoints()
        scrollChild:SetPoint("TOPLEFT", navPane, "TOPLEFT", 0, clamped)
        scrollChild:SetPoint("TOPRIGHT", navPane, "TOPRIGHT", 0, clamped)
    end

    local function OnNavWheel(_, delta)
        ApplyNavScroll((navPane._scrollY or 0) - delta * 28)
    end
    navPane:SetScript("OnMouseWheel", OnNavWheel)

    local function StyleHeaderButton(hdr, headerIdx)
        local atlasName = "Options_CategoryHeader_" .. tostring(headerIdx or 1)
        if HasAtlas(atlasName) then
            hdr.hBg:SetAtlas(atlasName, false)
            if hdr.hLine then hdr.hLine:Hide() end
        else
            hdr.hBg:SetColorTexture(0.22, 0.17, 0.10, 0.72)
            if hdr.hLine then hdr.hLine:Show() end
        end
    end

    local function CreateHeaderWidget()
        local hdr = CreateFrame("Button", nil, scrollChild)
        hdr:SetHeight(28)
        hdr:EnableMouseWheel(true)
        hdr:SetScript("OnMouseWheel", OnNavWheel)

        local hBg = hdr:CreateTexture(nil, "BACKGROUND")
        hBg:SetAllPoints(hdr)
        hdr.hBg = hBg

        local hLine = hdr:CreateTexture(nil, "BORDER")
        hLine:SetHeight(1)
        hLine:SetPoint("BOTTOMLEFT", hdr, "BOTTOMLEFT", 0, 0)
        hLine:SetPoint("BOTTOMRIGHT", hdr, "BOTTOMRIGHT", 0, 0)
        hLine:SetColorTexture(0.45, 0.36, 0.22, 0.6)
        hdr.hLine = hLine

        local hl = hdr:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints(hdr)
        hl:SetColorTexture(1.0, 0.88, 0.45, 0.08)
        hdr.hl = hl

        local rightTxt = hdr:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        rightTxt:SetPoint("RIGHT", hdr, "RIGHT", -8, 0)
        rightTxt:SetJustifyH("RIGHT")
        rightTxt:SetTextColor(0.85, 0.78, 0.55)
        suite.ApplySoftShadow(rightTxt)
        hdr.rightTxt = rightTxt

        local lbl = hdr:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        lbl:SetPoint("LEFT", hdr, "LEFT", 10, 0)
        lbl:SetPoint("RIGHT", rightTxt, "LEFT", -4, 0)
        lbl:SetJustifyH("LEFT")
        lbl:SetWordWrap(false)
        suite.ApplySoftShadow(lbl)
        hdr.lbl = lbl

        return hdr
    end

    local function CreateItemWidget()
        local btn = CreateFrame("Button", nil, scrollChild)
        btn:SetHeight(23)
        btn:EnableMouseWheel(true)
        btn:SetScript("OnMouseWheel", OnNavWheel)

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

        local badge = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        badge:SetPoint("RIGHT", btn, "RIGHT", -8, 0)
        badge:SetJustifyH("RIGHT")
        suite.ApplySoftShadow(badge)
        btn.badge = badge

        local lbl = btn:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        lbl:SetPoint("LEFT", btn, "LEFT", 14, 0)
        lbl:SetPoint("RIGHT", badge, "LEFT", -6, 0)
        lbl:SetJustifyH("LEFT")
        lbl:SetWordWrap(false)
        suite.ApplySoftShadow(lbl)
        btn.label = lbl

        btn:SetScript("OnEnter", function(b)
            if not b.isSelected then
                b.hoverTex:Show()
                b.label:SetTextColor(1.0, 0.94, 0.65)
            end
        end)
        btn:SetScript("OnLeave", function(b)
            b.hoverTex:Hide()
            if not b.isSelected then
                b.label:SetTextColor(1.0, 0.82, 0.0)
            end
        end)

        return btn
    end

    function navPane:AddHeader(title, headerIdx, gapBefore)
        if gapBefore and gapBefore > 0 then
            self._cursorY = self._cursorY - gapBefore
        end
        local hdr = CreateHeaderWidget()
        StyleHeaderButton(hdr, headerIdx)
        hdr:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 6, self._cursorY)
        hdr:SetPoint("TOPRIGHT", scrollChild, "TOPRIGHT", -7, self._cursorY)
        hdr.lbl:SetText(title)
        hdr.rightTxt:SetText("")
        hdr.hl:Hide()
        hdr:EnableMouse(false)

        self._cursorY = self._cursorY - 32
        self._contentH = math.abs(self._cursorY) + 10
        scrollChild:SetHeight(self._contentH)
        return hdr
    end

    function navPane:AddItem(key, title, onClickFn, extra)
        local btn = CreateItemWidget()
        btn:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 8, self._cursorY)
        btn:SetPoint("TOPRIGHT", scrollChild, "TOPRIGHT", -9, self._cursorY)
        btn.key = key
        btn.extra = extra
        btn.label:SetText(title)
        btn:SetScript("OnClick", function(b)
            PlaySound((SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON) or 856, "Master")
            if onClickFn then
                onClickFn(b.key, b)
            end
        end)

        self.buttons[#self.buttons + 1] = btn
        self._cursorY = self._cursorY - 24
        self._contentH = math.abs(self._cursorY) + 10
        scrollChild:SetHeight(self._contentH)
        return btn
    end

    function navPane:UpdateSelection(selectedKey, badgeProvider)
        for _, btn in ipairs(self.buttons) do
            local isSel = (btn.key == selectedKey)
            btn.isSelected = isSel
            if isSel then
                btn.label:SetTextColor(1, 1, 1)
                btn.badge:SetTextColor(1, 1, 1)
                btn.activeTex:Show()
                btn.hoverTex:Hide()
            else
                btn.label:SetTextColor(1.0, 0.82, 0.0)
                btn.badge:SetTextColor(0.62, 0.62, 0.68)
                btn.activeTex:Hide()
            end
            if badgeProvider then
                local bTxt = badgeProvider(btn.key, btn)
                btn.badge:SetText(bTxt ~= nil and tostring(bTxt) or "")
            end
        end
    end

    -- 动态可折叠分类树渲染器（池化复用组件，支持分组折叠/展开与滚轮滚动）
    function navPane:RenderTree(sections, selectedKey, onSelectFn, onToggleGroupFn)
        for _, h in ipairs(self._hdrPool) do h:Hide() end
        for _, b in ipairs(self._itemPool) do b:Hide() end

        local hIdx, bIdx = 0, 0
        local y = -10

        for sOrder, sec in ipairs(sections or {}) do
            if sOrder > 1 then
                y = y - 10
            end
            hIdx = hIdx + 1
            local hdr = self._hdrPool[hIdx]
            if not hdr then
                hdr = CreateHeaderWidget()
                self._hdrPool[hIdx] = hdr
            end
            StyleHeaderButton(hdr, sec.headerIdx or ((sOrder - 1) % 3 + 1))
            hdr:ClearAllPoints()
            hdr:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 6, y)
            hdr:SetPoint("TOPRIGHT", scrollChild, "TOPRIGHT", -7, y)
            hdr.lbl:SetText(sec.title or "")

            if sec.collapsible then
                hdr:EnableMouse(true)
                hdr.hl:Show()
                local sign = sec.collapsed and "[+]" or "[-]"
                if sec.badge and sec.badge ~= "" then
                    hdr.rightTxt:SetText(sec.badge .. " " .. sign)
                else
                    hdr.rightTxt:SetText(sign)
                end
                local secId = sec.id
                local nextCol = not sec.collapsed
                hdr:SetScript("OnClick", function()
                    PlaySound(856, "Master")
                    if onToggleGroupFn then
                        onToggleGroupFn(secId, nextCol)
                    end
                end)
            else
                hdr:EnableMouse(false)
                hdr.hl:Hide()
                hdr.rightTxt:SetText(sec.badge or "")
                hdr:SetScript("OnClick", nil)
            end
            hdr:Show()
            y = y - 31

            if not sec.collapsed then
                for _, item in ipairs(sec.items or {}) do
                    bIdx = bIdx + 1
                    local btn = self._itemPool[bIdx]
                    if not btn then
                        btn = CreateItemWidget()
                        self._itemPool[bIdx] = btn
                    end
                    btn:ClearAllPoints()
                    btn:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 8, y)
                    btn:SetPoint("TOPRIGHT", scrollChild, "TOPRIGHT", -9, y)
                    btn.key = item.key
                    btn.extra = item.extra
                    btn.label:SetText(item.title or "")
                    btn.badge:SetText(item.badge ~= nil and tostring(item.badge) or "")

                    local isSel = (item.key == selectedKey)
                    btn.isSelected = isSel
                    if isSel then
                        btn.label:SetTextColor(1, 1, 1)
                        btn.badge:SetTextColor(1, 1, 1)
                        btn.activeTex:Show()
                        btn.hoverTex:Hide()
                    else
                        btn.label:SetTextColor(1.0, 0.82, 0.0)
                        btn.badge:SetTextColor(0.68, 0.68, 0.74)
                        btn.activeTex:Hide()
                    end

                    btn:SetScript("OnClick", function(clickedBtn)
                        PlaySound((SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON) or 856, "Master")
                        if onSelectFn then
                            onSelectFn(clickedBtn.key, item)
                        end
                    end)
                    btn:Show()
                    y = y - 24
                end
            end
        end

        self._contentH = math.abs(y) + 10
        scrollChild:SetHeight(self._contentH)
        ApplyNavScroll(self._scrollY or 0)
    end

    return navPane
end

-- ============================================================================
-- 3. 原生风格设置行构建器（复刻 16001 SettingsPanel 勾选框与步进滑条）
-- ============================================================================
local function CreateCheckRow(parent, yOffset, labelText, descText, getter, setter)
    local row = CreateFrame("Button", nil, parent)
    row:SetHeight(30)
    row:SetPoint("TOPLEFT", parent, "TOPLEFT", 6, yOffset)
    row:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -12, yOffset)

    local hover = row:CreateTexture(nil, "BACKGROUND")
    hover:SetAllPoints(row)
    hover:SetColorTexture(1, 1, 1, 0.06)
    hover:Hide()

    local label = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    label:SetPoint("LEFT", row, "LEFT", 18, 0)
    label:SetWidth(238)
    label:SetJustifyH("LEFT")
    label:SetWordWrap(false)
    label:SetText(labelText)
    suite.ApplySoftShadow(label)

    local cb = CreateFrame("CheckButton", nil, row)
    cb:SetSize(26, 25)
    cb:SetPoint("LEFT", row, "LEFT", 268, 0)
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
    statusText:SetPoint("RIGHT", row, "RIGHT", -6, 0)
    statusText:SetJustifyH("LEFT")
    statusText:SetWordWrap(false)
    statusText:SetTextColor(0.68, 0.68, 0.74)
    suite.ApplySoftShadow(statusText)
    row.statusText = statusText

    local function DoToggle()
        local nextVal = not getter()
        setter(nextVal)
        cb:SetChecked(nextVal)
        PlaySound(nextVal and 856 or 857, "Master")
        suite:RefreshSettingsCanvas()
    end

    local function ShowTip(owner)
        hover:Show()
        GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
        GameTooltip:AddLine(labelText, 1, 0.82, 0)
        if descText and descText ~= "" then
            GameTooltip:AddLine(descText, 0.88, 0.88, 0.92, true)
        end
        GameTooltip:Show()
    end
    local function HideTip()
        hover:Hide()
        GameTooltip:Hide()
    end

    row:SetScript("OnEnter", ShowTip)
    row:SetScript("OnLeave", HideTip)
    row:SetScript("OnClick", DoToggle)
    cb:SetScript("OnEnter", function() ShowTip(row) end)
    cb:SetScript("OnLeave", HideTip)
    cb:SetScript("OnClick", function()
        if not isRefreshingSettings then
            DoToggle()
        end
    end)

    function row:SyncValue(extraStatus)
        cb:SetChecked(not not getter())
        statusText:SetText(extraStatus or "")
    end

    return row
end

local function CreateSliderRow(parent, yOffset, labelText, descText, minVal, maxVal, stepVal, formatFn, onChangeFn)
    local row = CreateFrame("Frame", nil, parent)
    row:SetHeight(36)
    row:SetPoint("TOPLEFT", parent, "TOPLEFT", 6, yOffset)
    row:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -12, yOffset)
    row:EnableMouse(true)

    local hover = row:CreateTexture(nil, "BACKGROUND")
    hover:SetAllPoints(row)
    hover:SetColorTexture(1, 1, 1, 0.06)
    hover:Hide()

    local label = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    label:SetPoint("LEFT", row, "LEFT", 18, 0)
    label:SetWidth(238)
    label:SetJustifyH("LEFT")
    label:SetText(labelText)
    suite.ApplySoftShadow(label)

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

    local steps = math.max(1, math.floor((maxVal - minVal) / stepVal + 0.5))
    local ok, nativeStepper = pcall(function()
        if not MinimalSliderWithSteppersMixin then
            error("no mixin")
        end
        local s = CreateFrame("Frame", nil, row, "MinimalSliderWithSteppersTemplate")
        s:SetWidth(240)
        s:SetPoint("LEFT", row, "LEFT", 268, 0)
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

    local slider = CreateFrame("Slider", nil, row)
    slider:SetOrientation("HORIZONTAL")
    slider:SetSize(190, 12)
    slider:SetPoint("LEFT", row, "LEFT", 268, 0)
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

    local valLabel = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    valLabel:SetPoint("LEFT", slider, "RIGHT", 10, 0)
    valLabel:SetTextColor(1.0, 0.82, 0.0)

    slider:SetScript("OnValueChanged", function(_, value)
        local snapped = math.floor((value - minVal) / stepVal + 0.5) * stepVal + minVal
        snapped = math.max(minVal, math.min(maxVal, snapped))
        valLabel:SetText(formatFn(snapped))
        if not isRefreshingSettings then
            onChangeFn(snapped)
        end
    end)

    function row:SetControlValue(v)
        slider:SetValue(v)
        valLabel:SetText(formatFn(v))
    end
    return row
end

-- ============================================================================
-- 4. 独立【设置选项】画布与隔离的【开发调试台】（仅在 /wh debug 开启时可见）
-- ============================================================================
local function BuildSettingsCanvas(hostBody)
    local canvas = CreateFrame("Frame", nil, hostBody)
    canvas:SetAllPoints(hostBody)
    canvas:Hide()

    local navPane = suite:CreateStandardNavPane(canvas)
    canvas.navPane = navPane

    local function SelectSettingsCat(catKey)
        suite.settingsCategory = catKey
        suite:RefreshSettingsCanvas()
    end

    navPane:AddHeader("系统设置", 1, 0)
    canvas.btnGeneral = navPane:AddItem("general", "通用外观与音效", SelectSettingsCat)
    canvas.btnRare    = navPane:AddItem("rare",    "野外稀有雷达",   SelectSettingsCat)
    canvas.btnCoop    = navPane:AddItem("coop",    "副本闯关协同",   SelectSettingsCat)

    canvas.hdrDebug = navPane:AddHeader("开发支持", 2, 14)
    canvas.btnDebug = navPane:AddItem("debug", "开发调试台", SelectSettingsCat)

    local rightHeader = CreateFrame("Frame", nil, canvas)
    rightHeader:SetHeight(42)
    rightHeader:SetPoint("TOPLEFT", navPane, "TOPRIGHT", 18, -6)
    rightHeader:SetPoint("TOPRIGHT", canvas, "TOPRIGHT", -6, -6)

    local sectionTitle = rightHeader:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    sectionTitle:SetPoint("LEFT", rightHeader, "LEFT", 4, 0)
    suite.ApplySoftShadow(sectionTitle)
    canvas.sectionTitle = sectionTitle

    local resetPageBtn = suite.CreateNativeButton(rightHeader, 108, 22, "恢复本页默认")
    resetPageBtn:SetPoint("RIGHT", rightHeader, "RIGHT", 0, 0)
    canvas.resetPageBtn = resetPageBtn

    local sectionLine = canvas:CreateTexture(nil, "BORDER")
    sectionLine:SetHeight(1)
    sectionLine:SetPoint("TOPLEFT", rightHeader, "BOTTOMLEFT", 0, -2)
    sectionLine:SetPoint("TOPRIGHT", rightHeader, "BOTTOMRIGHT", 0, -2)
    sectionLine:SetColorTexture(0.32, 0.28, 0.20, 0.42)

    local function NewSubPage()
        local p = CreateFrame("Frame", nil, canvas)
        p:SetPoint("TOPLEFT", sectionLine, "BOTTOMLEFT", 0, -8)
        p:SetPoint("BOTTOMRIGHT", canvas, "BOTTOMRIGHT", -6, 6)
        p:Hide()
        return p
    end

    -- A. 通用外观与音效页
    local pageGeneral = NewSubPage()
    canvas.pageGeneral = pageGeneral

    canvas.fontSlider = CreateSliderRow(
        pageGeneral, -10,
        "全局列表文字大小",
        "统一调整野外稀有图鉴与副本闯关导游的列表字号 (10 ~ 20)，切页保持一致。",
        10, 20, 1,
        function(v) return tostring(math.floor(v + 0.5)) end,
        function(v)
            suite:SetShared("fontSize", v)
            suite:RefreshShellLayout()
        end
    )

    canvas.bannerSlider = CreateSliderRow(
        pageGeneral, -52,
        "稀有发现横幅缩放",
        "调整屏幕上方发现野外稀有弹窗的整体缩放比例 (70% ~ 160%)。",
        70, 160, 10,
        function(v) return string.format("%d%%", math.floor(v + 0.5)) end,
        function(v)
            suite:SetShared("bannerScale", v / 100)
            if suite.rareNS and suite.rareNS.ApplyAlertPosition then
                suite.rareNS:ApplyAlertPosition()
            end
        end
    )

    canvas.soundCheck = CreateCheckRow(
        pageGeneral, -96,
        "播放报警与战术提示音效",
        "控制稀有发现号角、越级红警、关键加血怪读条打断及首领击破音效。",
        function() return suite:GetShared("sound", true) end,
        function(v) suite:SetShared("sound", v) end
    )

    local layoutLbl = pageGeneral:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    layoutLbl:SetPoint("TOPLEFT", pageGeneral, "TOPLEFT", 24, -146)
    layoutLbl:SetText("窗口与浮窗布局复位")
    suite.ApplySoftShadow(layoutLbl)

    local btnResetWin = suite.CreateNativeButton(pageGeneral, 132, 24, "恢复默认窗口尺寸")
    btnResetWin:SetPoint("LEFT", layoutLbl, "LEFT", 244, 0)
    btnResetWin:SetScript("OnClick", function()
        suite:ResetWindowGeometry()
    end)

    local btnResetHud = suite.CreateNativeButton(pageGeneral, 142, 24, "重置所有浮窗位置")
    btnResetHud:SetPoint("LEFT", btnResetWin, "RIGHT", 10, 0)
    btnResetHud:SetScript("OnClick", function()
        suite:ResetAllFloatingPositions()
    end)

    local bindTip = pageGeneral:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    bindTip:SetPoint("TOPLEFT", pageGeneral, "TOPLEFT", 24, -196)
    bindTip:SetPoint("RIGHT", pageGeneral, "RIGHT", -20, 0)
    bindTip:SetJustifyH("LEFT")
    bindTip:SetTextColor(0.72, 0.76, 0.84)
    bindTip:SetText("快捷键说明：可在游戏菜单 ESC -> 选项 -> 快捷键 -> 插件 中绑定【一键集火/控场标怪】与【打开/关闭双猎助手】。")
    suite.ApplySoftShadow(bindTip)

    -- B. 野外稀有雷达设置页（零调试按钮污染）
    local pageRare = NewSubPage()
    canvas.pageRare = pageRare
    local function RGet(k)
        return suite.rareNS and suite.rareNS.db and suite.rareNS.db[k]
    end
    local function RSet(k, v, afterFn)
        if suite.rareNS and suite.rareNS.db then
            suite.rareNS.db[k] = v
            if afterFn then afterFn(suite.rareNS) end
        end
    end

    canvas.rareChecks = {
        { row = CreateCheckRow(pageRare, -10,  "启用野外稀有扫描总开关",   "开启或暂停姓名板、鼠标指向、目标及小地图雷达的稀有精英侦测。", function() return RGet("enabled") end, function(v) RSet("enabled", v, function(r) if r.RefreshMinimapRadar then r:RefreshMinimapRadar() end end) end) },
        { row = CreateCheckRow(pageRare, -44,  "启用 100 码追踪红点雷达",   "开启猎人追踪野兽/人型生物等技能时，脱战自动探测小地图边缘红点名字与方位。", function() return RGet("minimapRadar") end, function(v) RSet("minimapRadar", v, function(r) if r.RefreshMinimapRadar then r:RefreshMinimapRadar() end end) end), statusFn = function() return suite.rareNS and suite.rareNS.GetRadarStatusText and suite.rareNS:GetRadarStatusText() or "" end },
        { row = CreateCheckRow(pageRare, -78,  "启用越级高危巡逻精英预警", "遭遇高出自身等级 3 级以上或骷髅级的野外游荡大怪时触发醒目红警。", function() return RGet("dangerAlert") end, function(v) RSet("dangerAlert", v) end) },
        { row = CreateCheckRow(pageRare, -112, "自动发送小队坐标与同屏共享", "发现稀有目标时自动播报精确坐标，并同步触发身旁队友的选怪弹窗。", function() return RGet("partyAnnounce") end, function(v) RSet("partyAnnounce", v) end), statusFn = function() return suite.rareNS and suite.rareNS.GetSyncStatusText and suite.rareNS:GetSyncStatusText() or "" end },
        { row = CreateCheckRow(pageRare, -146, "在大地图 (M) 显示刷新标点", "打开世界地图时在当前区域渲染全部稀有精英与特殊可抓野兽坐标点。", function() return RGet("worldMapPins") end, function(v) RSet("worldMapPins", v, function(r) if r.RefreshWorldMapPins then r:RefreshWorldMapPins(true) end end) end) },
    }

    -- C. 副本闯关协同设置页（零调试按钮污染）
    local pageCoop = NewSubPage()
    canvas.pageCoop = pageCoop
    local function CGet(k)
        return suite.coopNS and suite.coopNS.db and suite.coopNS.db[k]
    end
    local function CSet(k, v, afterFn)
        if suite.coopNS and suite.coopNS.db then
            suite.coopNS.db[k] = v
            if afterFn then afterFn(suite.coopNS) end
        end
    end

    local roleLbl = pageCoop:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    roleLbl:SetPoint("TOPLEFT", pageCoop, "TOPLEFT", 24, -14)
    roleLbl:SetText("我的双人协同职责位")
    suite.ApplySoftShadow(roleLbl)

    local roleBtn = suite.CreateNativeButton(pageCoop, 210, 24, "自动识别")
    roleBtn:SetPoint("LEFT", roleLbl, "LEFT", 244, 0)
    roleBtn:SetScript("OnClick", function()
        local c = suite.coopNS
        if not c or not c.db then return end
        local order = { auto = "tank", tank = "sniper", sniper = "auto" }
        c.db.role = order[c.db.role or "auto"] or "auto"
        PlaySound(856, "Master")
        if c.SendFullCoopSync then c:SendFullCoopSync() end
        if c.RefreshSynergyHUD then c:RefreshSynergyHUD() end
        suite:RefreshSettingsCanvas()
        suite:RefreshPeerStatusBanner()
    end)
    canvas.roleBtn = roleBtn

    canvas.coopChecks = {
        CreateCheckRow(pageCoop, -48,  "启用侧边副本闯关路牌",         "进入收录副本时在屏幕侧边显示当前步骤走法，任务目标完成自动推进。", function() return CGet("showRouteTracker") end, function(v) CSet("showRouteTracker", v, function(c) if c.RefreshRouteTracker then c:RefreshRouteTracker() end end) end),
        CreateCheckRow(pageCoop, -80,  "启用双猎同屏战术坞",           "实时监控双方宠物血条、假死卸仇预警、蛛网/陷阱充能与一键集火控场按钮。", function() return CGet("showSynergyHUD") end, function(v) CSet("showSynergyHUD", v, function(c) if c.RefreshSynergyHUD then c:RefreshSynergyHUD() end end) end),
        CreateCheckRow(pageCoop, -112, "启用“指哪讲哪”双人对照卡",     "选中副本首领或危险小怪时，同框展示你与身旁队友各自的配合动作。", function() return CGet("showTargetBrief") end, function(v) CSet("showTargetBrief", v) end),
        CreateCheckRow(pageCoop, -144, "启用阴人怪/可抓宠姓名板微标", "在加血怪、逃跑怪与可抓新宠血条上方挂载 [断奶/防逃/可抓] 战术标签。", function() return CGet("nameplateBadges") end, function(v) CSet("nameplateBadges", v, function(c) if c.RefreshAllNameplateBadges then c:RefreshAllNameplateBadges() end end) end),
        CreateCheckRow(pageCoop, -176, "启用双猎装备比对 & Roll点建议", "在物品提示与副本掉落需求框旁直接标出你与队友谁拿提升更大。", function() return CGet("lootCompare") end, function(v) CSet("lootCompare", v) end),
        CreateCheckRow(pageCoop, -208, "启用队友新接任务防漏提醒",     "队友刚接取任务而你未接时轻提示防漏，可一键导航到队友接任务位置。", function() return CGet("questMissAlert") end, function(v) CSet("questMissAlert", v) end),
        CreateCheckRow(pageCoop, -240, "在副本大地图 (M) 绘制闭环路线", "打开副本平面图时绘制不走回头路的编号节点与引导虚线。", function() return CGet("dungeonMapPins") end, function(v) CSet("dungeonMapPins", v, function(c) if c.RefreshDungeonMapPins then c:RefreshDungeonMapPins(true) end end) end),
        CreateCheckRow(pageCoop, -272, "进本战备四件套体检 & 猎豹防呆", "进本自动核查弹药/耐久/背包空格/宠物，副本战斗忘关猎豹守护时双机互醒。", function() return CGet("prepCheck") end, function(v) CSet("prepCheck", v) end),
    }

    -- D. 彻底隔离的【开发调试台】（仅 /wh debug 开启后才出现在左栏）
    local pageDebug = NewSubPage()
    canvas.pageDebug = pageDebug

    local dbgBanner = pageDebug:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    dbgBanner:SetPoint("TOPLEFT", pageDebug, "TOPLEFT", 18, -6)
    dbgBanner:SetTextColor(1.0, 0.78, 0.32)
    dbgBanner:SetText("开发者调试模式已启用（所有模拟操作均标记为测试态，不会写入正式狩猎纪念册或污染战绩数据）")
    suite.ApplySoftShadow(dbgBanner)

    local grp1 = pageDebug:CreateFontString(nil, "OVERLAY", "GameFontHighlightMedium")
    grp1:SetPoint("TOPLEFT", pageDebug, "TOPLEFT", 18, -36)
    grp1:SetText("1. 野外稀有雷达模拟与缓存")
    suite.ApplySoftShadow(grp1)

    local function MakeDbgBtn(x, y, w, label, fn)
        local b = suite.CreateNativeButton(pageDebug, w, 24, label)
        b:SetPoint("TOPLEFT", pageDebug, "TOPLEFT", x, y)
        b:SetScript("OnClick", fn)
        return b
    end

    MakeDbgBtn(18,  -64, 132, "模拟稀有弹窗", function()
        if suite.rareNS and suite.rareNS.RunDebugAction then suite.rareNS:RunDebugAction("rare") end
    end)
    MakeDbgBtn(158, -64, 132, "模拟100码雷达", function()
        if suite.rareNS and suite.rareNS.RunDebugAction then suite.rareNS:RunDebugAction("radar") end
    end)
    MakeDbgBtn(298, -64, 132, "模拟高危红警", function()
        if suite.rareNS and suite.rareNS.RunDebugAction then suite.rareNS:RunDebugAction("danger") end
    end)
    MakeDbgBtn(18,  -96, 132, "双机同屏弹窗发包", function()
        if suite.rareNS and suite.rareNS.RunDebugAction then suite.rareNS:RunDebugAction("sync") end
    end)
    MakeDbgBtn(158, -96, 132, "清空3分钟冷却缓存", function()
        if suite.rareNS and suite.rareNS.RunDebugAction then suite.rareNS:RunDebugAction("clear") end
    end)

    local grp2 = pageDebug:CreateFontString(nil, "OVERLAY", "GameFontHighlightMedium")
    grp2:SetPoint("TOPLEFT", pageDebug, "TOPLEFT", 18, -142)
    grp2:SetText("2. 副本双人协同与分装模拟")
    suite.ApplySoftShadow(grp2)

    MakeDbgBtn(18,  -170, 152, "模拟战术坞&首领击破", function()
        if suite.coopNS and suite.coopNS.RunCoopDemoTest then suite.coopNS:RunCoopDemoTest() end
    end)
    MakeDbgBtn(178, -170, 142, "模拟假死卸仇预警", function()
        if suite.coopNS and suite.coopNS.RunDebugFeignTest then suite.coopNS:RunDebugFeignTest() end
    end)
    MakeDbgBtn(328, -170, 142, "模拟分装结论提示", function()
        if suite.coopNS and suite.coopNS.RunDebugLootTest then suite.coopNS:RunDebugLootTest() end
    end)
    MakeDbgBtn(18,  -202, 152, "执行进本战备自检", function()
        if suite.coopNS and suite.coopNS.RunDungeonPrepCheck then suite.coopNS:RunDungeonPrepCheck("调试自检") end
    end)
    MakeDbgBtn(178, -202, 142, "打印双机通信快照", function()
        suite:PrintDiagnostics()
    end)
    MakeDbgBtn(328, -202, 142, "清空首领战绩", function()
        if suite.coopNS and suite.coopNS.db and suite.coopNS.db.clearRecords then
            wipe(suite.coopNS.db.clearRecords)
            if suite.coopNS.RefreshMainPanel then suite.coopNS:RefreshMainPanel() end
            suite:Print("首领挑战榜记录已清空。")
        end
    end)
    MakeDbgBtn(18, -234, 142, "清空狩猎纪念册", function()
        if suite.rareNS and suite.rareNS.db and suite.rareNS.db.history then
            wipe(suite.rareNS.db.history)
            if suite.rareNS.RefreshZoneGuide then suite.rareNS:RefreshZoneGuide() end
            if suite.rareNS.RefreshWorldMapPins then suite.rareNS:RefreshWorldMapPins(true) end
            suite:Print("狩猎纪念册记录已清空。")
        end
    end)

    resetPageBtn:SetScript("OnClick", function()
        local cat = suite.settingsCategory
        PlaySound(856, "Master")
        if cat == "debug" then
            suite:SetDebugMode(false)
            return
        elseif cat == "general" then
            suite:SetShared("fontSize", 14)
            suite:SetShared("bannerScale", 1.0)
            suite:SetShared("sound", true)
            suite:ResetWindowGeometry()
        elseif cat == "rare" and suite.rareNS and suite.rareNS.db then
            local db = suite.rareNS.db
            db.enabled = true
            db.minimapRadar = true
            db.dangerAlert = true
            db.partyAnnounce = true
            db.worldMapPins = true
            if suite.rareNS.RefreshMinimapRadar then suite.rareNS:RefreshMinimapRadar() end
            if suite.rareNS.RefreshWorldMapPins then suite.rareNS:RefreshWorldMapPins(true) end
        elseif cat == "coop" and suite.coopNS and suite.coopNS.db then
            local db = suite.coopNS.db
            db.role = "auto"
            db.showRouteTracker = true
            db.showSynergyHUD = true
            db.showTargetBrief = true
            db.nameplateBadges = true
            db.lootCompare = true
            db.questMissAlert = true
            db.dungeonMapPins = true
            db.prepCheck = true
            if suite.coopNS.RefreshRouteTracker then suite.coopNS:RefreshRouteTracker() end
            if suite.coopNS.RefreshSynergyHUD then suite.coopNS:RefreshSynergyHUD() end
            if suite.coopNS.RefreshAllNameplateBadges then suite.coopNS:RefreshAllNameplateBadges() end
            if suite.coopNS.RefreshDungeonMapPins then suite.coopNS:RefreshDungeonMapPins(true) end
        end
        suite:RefreshSettingsCanvas()
        suite:Print("已恢复当前分类默认设置。")
    end)

    return canvas
end

function suite:RefreshSettingsCanvas()
    if not shellFrame or not shellFrame.settingsCanvas then
        return
    end
    local c = shellFrame.settingsCanvas
    local dbgOn = (self:GetShared("debugMode", false) == true)

    c.btnRare:SetShown(self.rareNS ~= nil)
    c.btnCoop:SetShown(self.coopNS ~= nil)
    c.hdrDebug:SetShown(dbgOn)
    c.btnDebug:SetShown(dbgOn)

    if self.settingsCategory == "debug" and not dbgOn then
        self.settingsCategory = "general"
    elseif self.settingsCategory == "rare" and not self.rareNS then
        self.settingsCategory = "general"
    elseif self.settingsCategory == "coop" and not self.coopNS then
        self.settingsCategory = "general"
    end

    local cat = self.settingsCategory
    c.navPane:UpdateSelection(cat)

    c.pageGeneral:SetShown(cat == "general")
    c.pageRare:SetShown(cat == "rare")
    c.pageCoop:SetShown(cat == "coop")
    c.pageDebug:SetShown(cat == "debug")

    local titles = {
        general = "通用外观与音效",
        rare    = "野外稀有雷达设置",
        coop    = "副本闯关与双人协同设置",
        debug   = "开发者调试控制台",
    }
    c.sectionTitle:SetText(titles[cat] or "设置选项")
    c.resetPageBtn:SetText(cat == "debug" and "退出调试模式" or "恢复本页默认")

    isRefreshingSettings = true
    if cat == "general" then
        c.fontSlider:SetControlValue(self:GetShared("fontSize", 14))
        c.bannerSlider:SetControlValue(math.floor((self:GetShared("bannerScale", 1.0) * 100) + 0.5))
        c.soundCheck:SyncValue()
    elseif cat == "rare" then
        for _, item in ipairs(c.rareChecks) do
            item.row:SyncValue(item.statusFn and item.statusFn() or "")
        end
    elseif cat == "coop" then
        if self.coopNS then
            local rMode = (self.coopNS.db and self.coopNS.db.role) or "auto"
            local rTxt = (rMode == "tank" and "固定：主坦控场位 (熊)")
                or (rMode == "sniper" and "固定：重炮策应位 (蛛)")
                or ("自动识别 (" .. self.coopNS:GetRoleLabel(nil, false) .. ")")
            c.roleBtn:SetText(rTxt)
        end
        for _, row in ipairs(c.coopChecks) do
            row:SyncValue()
        end
    end
    isRefreshingSettings = false

    self:SetFooterText("")
end

-- ============================================================================
-- 5. 唯一宿主外壳窗体 WowfHunterFrame（纯净一级三页签，零私有控件入侵）
-- ============================================================================
function suite:EnsureShellFrame()
    if shellFrame then
        return shellFrame
    end
    self:SyncSharedDefaults()

    local _, initW, initH = self:GetShellMetrics()
    shellFrame = CreateFrame("Frame", "WowfHunterFrame", UIParent)
    -- 兼容旧版全局变量引用
    _G.RareHunterZoneGuideFrame = shellFrame
    _G.HunterCoopMainFrame = shellFrame

    shellFrame:SetSize(initW, initH)
    local pt = self:GetShared("suitePoint", nil)
    local rpt = self:GetShared("suiteRelPoint", nil)
    if pt and rpt then
        shellFrame:SetPoint(pt, UIParent, rpt, self:GetShared("suiteX", 0), self:GetShared("suiteY", 20))
    else
        shellFrame:SetPoint("CENTER", UIParent, "CENTER", 0, 20)
    end

    shellFrame:SetFrameStrata("HIGH")
    shellFrame:SetToplevel(true)
    shellFrame:SetClampedToScreen(true)
    if shellFrame.SetClampRectInsets then
        shellFrame:SetClampRectInsets(0, 0, 0, 0)
    end
    shellFrame:SetMovable(true)
    shellFrame:SetResizable(true)
    if shellFrame.SetResizeBounds then
        shellFrame:SetResizeBounds(self.MIN_W, self.MIN_H, self.MAX_W, self.MAX_H)
    elseif shellFrame.SetMinResize then
        shellFrame:SetMinResize(self.MIN_W, self.MIN_H)
    end
    shellFrame:EnableMouse(true)
    shellFrame:RegisterForDrag("LeftButton")
    shellFrame:SetScript("OnDragStart", shellFrame.StartMoving)
    shellFrame:SetScript("OnDragStop", function(f)
        f:StopMovingOrSizing()
        SaveShellAnchor(f)
    end)
    shellFrame:SetScript("OnSizeChanged", function()
        if isResizing then
            suite:RefreshActiveCanvas(true)
        end
    end)
    shellFrame:HookScript("OnShow", function()
        PlaySound((SOUNDKIT and SOUNDKIT.IG_CHARACTER_INFO_OPEN) or 839, "Master")
        suite:RefreshTopTabs()
        suite:RefreshPeerStatusBanner()
    end)
    shellFrame:HookScript("OnHide", function()
        PlaySound((SOUNDKIT and SOUNDKIT.IG_CHARACTER_INFO_CLOSE) or 840, "Master")
    end)

    tinsert(UISpecialFrames, "WowfHunterFrame")

    -- 外框背景与原生无头像金属边框
    local headerBarBg = shellFrame:CreateTexture(nil, "BACKGROUND")
    headerBarBg:SetPoint("TOPLEFT", shellFrame, "TOPLEFT", 4, -3)
    headerBarBg:SetPoint("BOTTOMRIGHT", shellFrame, "TOPRIGHT", -3, -23)
    headerBarBg:SetColorTexture(0.06, 0.06, 0.07, 0.96)

    local mainBg = shellFrame:CreateTexture(nil, "BACKGROUND")
    mainBg:SetPoint("TOPLEFT", shellFrame, "TOPLEFT", 5, -23)
    mainBg:SetPoint("BOTTOMRIGHT", shellFrame, "BOTTOMRIGHT", -3, 4)
    mainBg:SetColorTexture(0.09, 0.09, 0.10, 0.92)

    local okNS, nineSlice = pcall(CreateFrame, "Frame", nil, shellFrame, "NineSlicePanelTemplate")
    if okNS and nineSlice and NineSliceUtil and NineSliceUtil.GetLayout and NineSliceUtil.ApplyLayout then
        local layout = NineSliceUtil.GetLayout("ButtonFrameTemplateNoPortrait") or NineSliceUtil.GetLayout("Dialog")
        if layout then
            NineSliceUtil.ApplyLayout(nineSlice, layout)
        end
    end

    local titleHost = (okNS and nineSlice) or shellFrame
    local winTitle = titleHost:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    winTitle:SetPoint("TOP", shellFrame, "TOP", 0, -5)
    winTitle:SetText("双猎助手 · 无限")
    self.ApplySoftShadow(winTitle)
    shellFrame.winTitle = winTitle

    local okClose, topClose = pcall(CreateFrame, "Button", nil, shellFrame, "UIPanelCloseButtonDefaultAnchors")
    if not okClose or not topClose then
        topClose = CreateFrame("Button", nil, shellFrame, "UIPanelCloseButton")
        topClose:SetPoint("TOPRIGHT", shellFrame, "TOPRIGHT", -2, -2)
    end

    -- 一级顶栏（严格纯净：左侧仅放四个一级主 Tab，右侧仅放只读队友连接状态，零子模块控件！）
    shellFrame.topTabs = {}
    local TAB_DEFS = {
        { key = "rare",     label = "野外稀有" },
        { key = "quests",   label = "任务对齐" },
        { key = "coop",     label = "副本导游" },
        { key = "settings", label = "设置选项" },
    }
    for _, td in ipairs(TAB_DEFS) do
        local btn = CreateFrame("Button", nil, shellFrame)
        btn:SetSize(104, 26)
        btn.tabKey = td.key
        btn.baseLabel = td.label

        local activeBg = btn:CreateTexture(nil, "BACKGROUND")
        activeBg:SetAllPoints(btn)
        activeBg:SetColorTexture(1.0, 0.82, 0.18, 0.10)
        activeBg:Hide()
        btn.activeBg = activeBg

        local hl = btn:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints(btn)
        hl:SetColorTexture(1.0, 0.85, 0.35, 0.12)

        local line = btn:CreateTexture(nil, "ARTWORK")
        line:SetHeight(2)
        line:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 6, 0)
        line:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -6, 0)
        line:SetColorTexture(1.0, 0.82, 0.15, 0.95)
        line:Hide()
        btn.underline = line

        local txt = btn:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        txt:SetPoint("CENTER", btn, "CENTER", 0, 1)
        txt:SetText(td.label)
        self.ApplySoftShadow(txt)
        btn.txt = txt

        btn:SetScript("OnEnter", function(b)
            if suite.activeTab ~= b.tabKey then
                b.txt:SetTextColor(1.0, 0.92, 0.55)
            end
        end)
        btn:SetScript("OnLeave", function(b)
            if suite.activeTab ~= b.tabKey then
                b.txt:SetTextColor(0.76, 0.76, 0.82)
            end
        end)
        btn:SetScript("OnClick", function(b)
            PlaySound(856, "Master")
            suite:SwitchTab(b.tabKey)
        end)

        shellFrame.topTabs[td.key] = btn
    end

    local peerStatusTxt = shellFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    peerStatusTxt:SetPoint("TOPRIGHT", shellFrame, "TOPRIGHT", -24, -38)
    peerStatusTxt:SetJustifyH("RIGHT")
    self.ApplySoftShadow(peerStatusTxt)
    shellFrame.peerStatusTxt = peerStatusTxt

    local topDivider = shellFrame:CreateTexture(nil, "BORDER")
    topDivider:SetHeight(1)
    topDivider:SetPoint("TOPLEFT", shellFrame, "TOPLEFT", 16, -62)
    topDivider:SetPoint("TOPRIGHT", shellFrame, "TOPRIGHT", -16, -62)
    topDivider:SetColorTexture(0.32, 0.28, 0.20, 0.55)

    local bottomDivider = shellFrame:CreateTexture(nil, "BORDER")
    bottomDivider:SetHeight(1)
    bottomDivider:SetPoint("BOTTOMLEFT", shellFrame, "BOTTOMLEFT", 16, 44)
    bottomDivider:SetPoint("BOTTOMRIGHT", shellFrame, "BOTTOMRIGHT", -16, 44)
    bottomDivider:SetColorTexture(0.32, 0.28, 0.20, 0.55)

    -- 内部主画布挂载容器（所有主 Tab 画布共享此精确边界）
    local bodyHost = CreateFrame("Frame", nil, shellFrame)
    bodyHost:SetPoint("TOPLEFT", shellFrame, "TOPLEFT", 16, -63)
    bodyHost:SetPoint("BOTTOMRIGHT", shellFrame, "BOTTOMRIGHT", -16, 45)
    shellFrame.bodyHost = bodyHost

    -- 底栏：统一关闭按钮 + 左下柔和说明 + 右下缩放手柄
    local bottomCloseBtn = self.CreateNativeButton(shellFrame, 96, 22, "关闭")
    bottomCloseBtn:SetPoint("BOTTOMRIGHT", shellFrame, "BOTTOMRIGHT", -22, 12)
    bottomCloseBtn:SetScript("OnClick", function()
        shellFrame:Hide()
    end)

    local footerText = shellFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    footerText:SetPoint("LEFT", shellFrame, "BOTTOMLEFT", 22, 22)
    footerText:SetPoint("RIGHT", bottomCloseBtn, "LEFT", -16, 0)
    footerText:SetJustifyH("LEFT")
    footerText:SetWordWrap(false)
    footerText:SetTextColor(0.68, 0.68, 0.74)
    self.ApplySoftShadow(footerText)
    shellFrame.footerText = footerText

    local resizeGrip = CreateFrame("Button", nil, shellFrame)
    resizeGrip:SetSize(14, 14)
    resizeGrip:SetPoint("BOTTOMRIGHT", shellFrame, "BOTTOMRIGHT", -4, 4)
    resizeGrip:SetFrameLevel(shellFrame:GetFrameLevel() + 15)
    resizeGrip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    resizeGrip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    resizeGrip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    resizeGrip:SetAlpha(0.55)
    resizeGrip:RegisterForClicks("RightButtonUp")
    resizeGrip:SetScript("OnEnter", function(g)
        g:SetAlpha(1.0)
        GameTooltip:SetOwner(g, "ANCHOR_TOP")
        GameTooltip:AddLine("调整窗口大小", 1, 0.82, 0)
        GameTooltip:AddLine("左键拖拽：自由调整宽高（全模块共享）\n右键点击：恢复默认尺寸", 0.88, 0.88, 0.92, true)
        GameTooltip:Show()
    end)
    resizeGrip:SetScript("OnLeave", function(g)
        g:SetAlpha(0.55)
        GameTooltip:Hide()
    end)
    resizeGrip:SetScript("OnMouseDown", function(_, button)
        if button == "LeftButton" then
            isResizing = true
            shellFrame:StartSizing("BOTTOMRIGHT")
        end
    end)
    resizeGrip:SetScript("OnMouseUp", function(_, button)
        if button == "LeftButton" and isResizing then
            shellFrame:StopMovingOrSizing()
            isResizing = false
            suite:SetShared("suiteW", math.floor((shellFrame:GetWidth() or 860) + 0.5))
            suite:SetShared("suiteH", math.floor((shellFrame:GetHeight() or 560) + 0.5))
            SaveShellAnchor(shellFrame)
            suite:RefreshShellLayout()
        end
    end)
    resizeGrip:SetScript("OnClick", function(_, button)
        if button == "RightButton" then
            suite:ResetWindowGeometry()
        end
    end)

    -- 挂载独立【设置选项】画布
    shellFrame.settingsCanvas = BuildSettingsCanvas(bodyHost)
    self.canvases["settings"] = {
        frame = shellFrame.settingsCanvas,
        refresh = function() suite:RefreshSettingsCanvas() end,
    }

    -- 若子模块先注册了画布构建器，立即实例化
    for key, entry in pairs(self.canvases) do
        if key ~= "settings" and entry.builder and not entry.frame then
            entry.frame = entry.builder(bodyHost)
            if entry.frame then entry.frame:Hide() end
        end
    end

    shellFrame:Hide()
    return shellFrame
end

function suite:SetFooterText(text)
    if shellFrame and shellFrame.footerText then
        shellFrame.footerText:SetText(text or "")
    end
end

function suite:RefreshPeerStatusBanner()
    if not shellFrame or not shellFrame.peerStatusTxt then
        return
    end
    local c = self.coopNS
    local r = self.rareNS
    if c and c.partnerName then
        local pRole = c.partnerRole or (c:GetMyRole() == "tank" and "sniper" or "tank")
        shellFrame.peerStatusTxt:SetText(string.format(
            "|TInterface\\RaidFrame\\ReadyCheck-Ready:13:13:0:0|t |cff5ce67e双机已连线：%s (%s)|r",
            c.partnerName, c:GetRoleLabel(pRole, false)
        ))
    elseif r and r.syncedPeers and next(r.syncedPeers) then
        local peer = next(r.syncedPeers)
        shellFrame.peerStatusTxt:SetText("|TInterface\\RaidFrame\\ReadyCheck-Ready:13:13:0:0|t |cff5ce67e双机已连线：" .. tostring(peer) .. "|r")
    elseif IsInGroup() then
        shellFrame.peerStatusTxt:SetText("|TInterface\\RaidFrame\\ReadyCheck-Waiting:13:13:0:0|t |cffffaa44组队待连线|r")
    else
        shellFrame.peerStatusTxt:SetText("|cff888892单人未连线|r")
    end
end

function suite:RefreshTopTabs()
    if not shellFrame or not shellFrame.topTabs then
        return
    end
    local order = {}
    if self.rareNS then order[#order + 1] = "rare" end
    if self.coopNS then
        order[#order + 1] = "quests"
        order[#order + 1] = "coop"
    end
    order[#order + 1] = "settings"

    for _, btn in pairs(shellFrame.topTabs) do
        btn:Hide()
    end

    local mismatchCnt = 0
    if self.coopNS and self.coopNS.GetQuestMismatchCount then
        local ok, cnt = pcall(self.coopNS.GetQuestMismatchCount, self.coopNS)
        if ok and type(cnt) == "number" then
            mismatchCnt = cnt
        end
    end

    local prevBtn = nil
    for _, key in ipairs(order) do
        local btn = shellFrame.topTabs[key]
        if btn then
            btn:ClearAllPoints()
            if not prevBtn then
                btn:SetPoint("TOPLEFT", shellFrame, "TOPLEFT", 18, -31)
            else
                btn:SetPoint("LEFT", prevBtn, "RIGHT", 6, 0)
            end
            if key == "quests" and mismatchCnt > 0 then
                btn.txt:SetText(string.format("%s |cffffb84d(%d)|r", btn.baseLabel, mismatchCnt))
            else
                btn.txt:SetText(btn.baseLabel)
            end
            local isActive = (self.activeTab == key)
            btn.underline:SetShown(isActive)
            btn.activeBg:SetShown(isActive)
            if isActive then
                btn.txt:SetFontObject("GameFontHighlight")
                btn.txt:SetTextColor(1.0, 0.95, 0.78)
            else
                btn.txt:SetFontObject("GameFontNormal")
                btn.txt:SetTextColor(0.76, 0.76, 0.82)
            end
            btn:Show()
            prevBtn = btn
        end
    end
end

function suite:RegisterCanvas(tabKey, builderFn, refreshFn)
    self.canvases[tabKey] = self.canvases[tabKey] or {}
    local entry = self.canvases[tabKey]
    entry.builder = builderFn
    entry.refresh = refreshFn
    if shellFrame and shellFrame.bodyHost and not entry.frame and builderFn then
        entry.frame = builderFn(shellFrame.bodyHost)
        if entry.frame then entry.frame:Hide() end
    end
end

function suite:RefreshActiveCanvas(fromLiveResize)
    if not shellFrame or not shellFrame:IsShown() then
        return
    end
    if not fromLiveResize then
        local _, w, h = self:GetShellMetrics()
        shellFrame:SetSize(w, h)
    end

    local tab = self.activeTab or (self.rareNS and "rare") or (self.coopNS and "coop") or "settings"
    self.activeTab = tab

    for k, entry in pairs(self.canvases) do
        if entry.frame then
            entry.frame:SetShown(k == tab)
        end
    end
    self:RefreshTopTabs()
    self:RefreshPeerStatusBanner()

    local activeEntry = self.canvases[tab]
    if activeEntry and activeEntry.refresh then
        activeEntry.refresh(fromLiveResize)
    end
end

function suite:RefreshShellLayout()
    if shellFrame and shellFrame:IsShown() then
        self:RefreshActiveCanvas(false)
    end
end

function suite:SwitchTab(tabKey, subArg)
    local f = self:EnsureShellFrame()
    if tabKey == "rare" and not self.rareNS then tabKey = "settings" end
    if (tabKey == "coop" or tabKey == "quests") and not self.coopNS then tabKey = "settings" end
    self.activeTab = tabKey
    if tabKey == "settings" and subArg then
        self.settingsCategory = subArg
    end
    if not f:IsShown() then
        f:Show()
    end
    self:RefreshActiveCanvas(false)
end

function suite:OpenSmartDefault()
    local f = self:EnsureShellFrame()
    if f:IsShown() then
        f:Hide()
        return
    end
    local targetTab = "rare"
    if IsInInstance() and self.coopNS then
        targetTab = "coop"
        if self.coopNS.FocusActiveDungeonStep then
            self.coopNS:FocusActiveDungeonStep()
        end
    elseif not self.rareNS and self.coopNS then
        targetTab = "coop"
    end
    self:SwitchTab(targetTab)
end

function suite:IsTabVisible(tabKey)
    return shellFrame ~= nil and shellFrame:IsShown() and self.activeTab == tabKey
end

function suite:ResetWindowGeometry()
    self:SetShared("suiteW", nil)
    self:SetShared("suiteH", nil)
    self:SetShared("suitePoint", nil)
    self:SetShared("suiteRelPoint", nil)
    self:SetShared("suiteX", nil)
    self:SetShared("suiteY", nil)
    if shellFrame then
        local _, w, h = self:GetShellMetrics()
        shellFrame:ClearAllPoints()
        shellFrame:SetPoint("CENTER", UIParent, "CENTER", 0, 20)
        shellFrame:SetSize(w, h)
        if shellFrame:IsShown() then
            self:RefreshActiveCanvas(false)
        end
    end
    PlaySound(856, "Master")
    self:Print("主窗口位置与默认尺寸已恢复。")
end

function suite:ResetAllFloatingPositions()
    if self.rareNS and self.rareNS.ResetAlertPosition then
        self.rareNS:ResetAlertPosition()
    end
    if self.coopNS and self.coopNS.ResetHudPositions then
        self.coopNS:ResetHudPositions()
    end
    PlaySound(856, "Master")
    self:Print("稀有横幅、侧边路牌、双猎战术坞与对照卡位置已全部重置。")
end

function suite:SetDebugMode(enabled)
    self:SetShared("debugMode", enabled and true or false)
    if enabled then
        self:Print("开发者调试模式已|cff5ce67e开启|r — 已在【设置选项】左栏解锁【开发调试台】。")
        self:SwitchTab("settings", "debug")
    else
        self:Print("开发者调试模式已|cff9a9aa4关闭|r — 调试控件已从界面隐藏。")
        if self.settingsCategory == "debug" then
            self.settingsCategory = "general"
        end
        if shellFrame and shellFrame:IsShown() then
            self:RefreshActiveCanvas(false)
        end
    end
end

function suite:PrintDiagnostics()
    local fs, w, h = self:GetShellMetrics()
    local rState = (self.rareNS and self.rareNS.GetRadarStatusText and self.rareNS:GetRadarStatusText()) or "未加载"
    local cPartner = (self.coopNS and self.coopNS.GetPartnerSyncLabel and self.coopNS:GetPartnerSyncLabel()) or "未加载"
    self:Print(string.format("诊断快照：窗口[%dx%d 字号%d] | 雷达[%s] | 协同[%s]", w, h, fs, rState, cPartner))
end

-- ============================================================================
-- 6. 唯一双合一小地图按钮 + 统一 /wh 指令体系 + 单行清爽登录问候
-- ============================================================================
local function UpdateMinimapBtnPos()
    if not minimapBtn or not Minimap then
        return
    end
    local angle = math.rad(tonumber(suite:GetShared("minimapBtnAngle", 208)) or 208)
    local rx = (Minimap:GetWidth() / 2) + 6
    local ry = (Minimap:GetHeight() / 2) + 6
    minimapBtn:ClearAllPoints()
    minimapBtn:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * rx, math.sin(angle) * ry)
end

function suite:InitUnifiedMinimapButton()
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

    minimapBtn:SetScript("OnEnter", function(btn)
        GameTooltip:SetOwner(btn, "ANCHOR_LEFT")
        local inInst = IsInInstance()
        GameTooltip:AddLine("|cffffd100双猎助手 · 无限|r")
        if suite.rareNS and not inInst then
            local mapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") or nil
            local zName = suite.rareNS:GetMapDisplayName(mapID)
            local total, beasts, _, seen = suite.rareNS:GetZoneSummaryCounts(mapID)
            GameTooltip:AddLine(string.format("当前区域：%s (稀有 %d · 可抓宠 %d · 已遇 %d)", zName, total, beasts, seen), 0.90, 0.92, 0.96)
            if suite.rareNS.GetRadarStatusText then
                GameTooltip:AddLine("追踪雷达：" .. suite.rareNS:GetRadarStatusText(), 0.82, 0.84, 0.88)
            end
        end
        if suite.coopNS then
            GameTooltip:AddLine("我的职责：" .. suite.coopNS:GetRoleLabel(), 0.90, 0.92, 0.96)
            if suite.coopNS.GetPartnerSyncLabel then
                GameTooltip:AddLine("双机协同：" .. suite.coopNS:GetPartnerSyncLabel(), 0.82, 0.88, 0.95)
            end
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("左键：打开/关闭主面板（野外进图鉴 / 副本进导游）", 0.45, 0.95, 0.62)
        GameTooltip:AddLine("Shift+左键：直接打开另一主功能页", 0.65, 0.85, 1.0)
        GameTooltip:AddLine("右键：直接打开【设置选项】页", 0.85, 0.85, 0.92)
        GameTooltip:AddLine("拖拽：调整按钮环绕角度", 0.62, 0.62, 0.66)
        GameTooltip:Show()
    end)
    minimapBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    minimapBtn:SetScript("OnClick", function(_, button)
        if button == "RightButton" then
            suite:SwitchTab("settings", IsInInstance() and "coop" or "general")
            return
        end
        if IsShiftKeyDown() then
            local altTab = IsInInstance() and "rare" or "coop"
            suite:SwitchTab(altTab)
        else
            suite:OpenSmartDefault()
        end
    end)

    minimapBtn:SetScript("OnDragStart", function(btn)
        btn:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local cx, cy = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale()
            cx, cy = cx / scale, cy / scale
            suite:SetShared("minimapBtnAngle", math.deg(math.atan2(cy - my, cx - mx)))
            UpdateMinimapBtnPos()
        end)
    end)
    minimapBtn:SetScript("OnDragStop", function(btn)
        btn:SetScript("OnUpdate", nil)
    end)

    UpdateMinimapBtnPos()
end

function suite:AnnounceReadyOnce()
    if self._readyAnnounced then
        return
    end
    self._readyAnnounced = true
    self:Print("双猎套件已就绪！点击小地图猎人图标或输入 |cffffd100/wh|r 打开主面板（右键直达设置）。")
end

local function HandleUnifiedSlash(msg)
    local cmd = strtrim((msg or ""):lower())
    if cmd == "" then
        suite:OpenSmartDefault()
    elseif cmd == "rare" or cmd == "map" then
        suite:SwitchTab("rare")
    elseif cmd == "quests" or cmd == "q" then
        suite:SwitchTab("quests")
    elseif cmd == "coop" or cmd == "dungeon" then
        suite:SwitchTab("coop")
    elseif cmd == "set" or cmd == "settings" or cmd == "config" then
        suite:SwitchTab("settings", "general")
    elseif cmd == "route" or cmd == "tracker" then
        if suite.coopNS and suite.coopNS.ToggleRouteTrackerManual then
            suite.coopNS:ToggleRouteTrackerManual()
        end
    elseif cmd == "mark" then
        if suite.coopNS and suite.coopNS.TriggerQuickCoopMark then
            suite.coopNS:TriggerQuickCoopMark()
        end
    elseif cmd == "go" or cmd == "quest" then
        if suite.coopNS and suite.coopNS.NavigateToMissedQuest then
            suite.coopNS:NavigateToMissedQuest()
        end
    elseif cmd == "reset" then
        suite:ResetWindowGeometry()
        suite:ResetAllFloatingPositions()
    elseif cmd == "debug" or cmd == "debug on" then
        local nextDbg = (cmd == "debug on") and true or (not suite:GetShared("debugMode", false))
        suite:SetDebugMode(nextDbg)
    elseif cmd == "debug off" then
        suite:SetDebugMode(false)
    else
        suite:Print("指令：|cffffd100/wh|r 打开面板 | |cffffd100/wh rare|r 野外稀有 | |cffffd100/wh coop|r 副本导游 | |cffffd100/wh set|r 设置选项 | |cffffd100/wh route|r 侧边路牌 | |cffffd100/wh go|r 导航漏接任务 | |cffffd100/wh reset|r 重置位置")
    end
end

SLASH_WOWFHUNTER1 = "/wh"
SLASH_WOWFHUNTER2 = "/wowfhunter"
SlashCmdList["WOWFHUNTER"] = HandleUnifiedSlash
