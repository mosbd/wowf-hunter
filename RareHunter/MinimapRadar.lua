local _, ns = ...

-- 猎人/德鲁伊生物追踪技能 ID（外加“追踪*”名称前缀兜底，兼容《无限》新追踪天赋）
local CREATURE_TRACKING_SPELLS = {
    [1494]  = "追踪野兽",
    [19883] = "追踪人型生物",
    [19885] = "追踪隐藏生物",
    [19884] = "追踪亡灵",
    [19878] = "追踪恶魔",
    [19879] = "追踪龙类",
    [19880] = "追踪元素生物",
    [19882] = "追踪巨人",
    [5225]  = "追踪人型生物",
}

local EXCLUDED_TRACKING_NAMES = {
    ["寻找草药"] = true,
    ["寻找矿物"] = true,
    ["寻找财宝"] = true,
    ["追踪草药"] = true,
    ["追踪矿物"] = true,
    ["追踪财宝"] = true,
}

local CELL_SIZE = 14
local SCAN_INTERVAL = 0.30
local CELLS_PER_TICK = 32
local MAX_SLICE_MS = 1.2

local activeTrackingName = nil
local gridPoints = {}
local cachedWidth, cachedHeight = 0, 0
local scanCursor = 1
local radarTicker = nil

local COMPASS_DIRS = {
    "↑正北",
    "↗东北",
    "→正东",
    "↘东南",
    "↓正南",
    "↙西南",
    "←正西",
    "↖西北",
}

local function CleanTooltipLine(raw)
    if not raw or ns.IsSecret(raw) then
        return nil
    end
    local s = raw
    if C_StringUtil and C_StringUtil.StripHyperlinks then
        s = C_StringUtil.StripHyperlinks(s)
    end
    s = s:gsub("|T.-|t", "")
    s = s:gsub("|A.-|a", "")
    s = s:gsub("|c%x%x%x%x%x%x%x%x", "")
    s = s:gsub("|r", "")
    s = strtrim(s)
    if s == "" then
        return nil
    end
    return s
end

local function CalcDirectionAndYards(nx, ny)
    local wx, wy = nx, ny
    local rotate = false
    if C_CVar and C_CVar.GetCVarBool then
        rotate = C_CVar.GetCVarBool("rotateMinimap")
    elseif GetCVarBool then
        rotate = GetCVarBool("rotateMinimap")
    end

    if rotate and GetPlayerFacing then
        local facing = GetPlayerFacing()
        if facing and not ns.IsSecret(facing) then
            local c, s = math.cos(facing), math.sin(facing)
            wx = nx * c - ny * s
            wy = nx * s + ny * c
        end
    end

    local distNorm = math.sqrt(wx * wx + wy * wy)
    if distNorm < 0.03 then
        return "脚下附近"
    end

    -- atan2(wx, wy): 0=正北, 90=正东, +-180=正南, -90=正西
    local deg = math.deg(math.atan2(wx, wy))
    if deg < 0 then
        deg = deg + 360
    end
    local dirIdx = (math.floor((deg + 22.5) / 45) % 8) + 1
    local dirLabel = COMPASS_DIRS[dirIdx] or "附近"

    local viewRadius = (C_Minimap and C_Minimap.GetViewRadius and C_Minimap.GetViewRadius()) or 90
    if ns.IsSecret(viewRadius) or type(viewRadius) ~= "number" or viewRadius <= 0 then
        viewRadius = 90
    end
    local yards = math.max(8, math.floor(distNorm * 2 * viewRadius + 0.5))
    return string.format("%s 约%d码", dirLabel, yards)
end

local function EnsureMinimapGrid()
    if not Minimap then
        return false
    end
    local w, h = Minimap:GetSize()
    if not w or not h or w <= 20 or h <= 20 then
        return false
    end
    if w == cachedWidth and h == cachedHeight and #gridPoints > 0 then
        return true
    end

    cachedWidth, cachedHeight = w, h
    wipe(gridPoints)
    local cols = math.ceil(w / CELL_SIZE)
    local rows = math.ceil(h / CELL_SIZE)
    for r = 0, rows - 1 do
        for c = 0, cols - 1 do
            local px = (c + 0.5) * CELL_SIZE
            local py = (r + 0.5) * CELL_SIZE
            local nx = (px / w) - 0.5
            local ny = (py / h) - 0.5
            -- 只扫描小地图内切圆区域，跳过四角无效像素
            if (nx * nx + ny * ny) <= (0.48 * 0.48) then
                gridPoints[#gridPoints + 1] = { px = px, py = py, nx = nx, ny = ny }
            end
        end
    end
    scanCursor = 1
    return #gridPoints > 0
end

function ns:GetActiveHunterTracking()
    if not (C_Minimap and C_Minimap.GetNumTrackingTypes and C_Minimap.GetTrackingInfo) then
        return nil
    end
    local num = C_Minimap.GetNumTrackingTypes()
    for i = 1, (num or 0) do
        local a, b, c, _, _, f = C_Minimap.GetTrackingInfo(i)
        local name, active, spellID
        if type(a) == "table" then
            name = a.name
            active = a.active
            spellID = a.spellID
        else
            name = a
            active = c
            spellID = f
        end
        if active and not ns.IsSecret(name) then
            if spellID and CREATURE_TRACKING_SPELLS[spellID] then
                return name or CREATURE_TRACKING_SPELLS[spellID]
            end
            if type(name) == "string" and not EXCLUDED_TRACKING_NAMES[name] and name:find("追踪") then
                return name
            end
        end
    end
    return nil
end

local function HandleTooltipLines(lines, nx, ny, sourceTag)
    if not lines or ns.IsSecret(lines) then
        return
    end
    local uiMapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") or nil
    for _, line in ipairs(lines) do
        local leftText = line and line.leftText
        if leftText and not ns.IsSecret(leftText) and leftText ~= "" then
            for subLine in leftText:gmatch("([^\n]+)") do
                local cleanName = CleanTooltipLine(subLine)
                if cleanName then
                    local matched = ns:MatchMobByName(cleanName, uiMapID)
                    local effKind = matched and ns:GetEffectiveKind(matched, matched.lvl) or nil
                    if matched and effKind then
                        local dirText = CalcDirectionAndYards(nx, ny)
                        local famInfo = (matched.fam and matched.fam > 0) and ns.PET_FAMILIES_BY_ID[matched.fam] or nil
                        ns:TriggerRareFound({
                            guid = "Radar-" .. tostring(matched.id or cleanName),
                            npcID = (matched.id and matched.id > 0) and matched.id or nil,
                            name = cleanName,
                            level = matched.lvl or -1,
                            classification = (effKind == "danger") and "elite" or "rare",
                            creatureType = famInfo and "野兽" or nil,
                            creatureFamily = famInfo and famInfo.name or nil,
                            alertKind = effKind,
                            radarDirection = dirText,
                            source = sourceTag or ("小地图雷达·" .. (activeTrackingName or "追踪")),
                        })
                    end
                end
            end
        end
    end
end

local function IsSoftCursorAPIAvailable()
    return Minimap
        and Minimap.SetUsingSoftCursor
        and Minimap.UpdateMouseoverAtPoint
        and C_TooltipInfo
        and C_TooltipInfo.GetMinimapMouseover
end

local function RadarScanTick()
    if not ns.db or not ns.db.enabled or not ns.db.minimapRadar then
        return
    end
    if not activeTrackingName then
        return
    end
    if InCombatLockdown() or IsInInstance() then
        return
    end
    if not Minimap:IsVisible() or not Minimap:GetLeft() or Minimap:IsMouseOver() then
        return
    end
    if GetCursorInfo and GetCursorInfo() ~= nil then
        return
    end
    if not EnsureMinimapGrid() then
        return
    end

    local total = #gridPoints
    local left, bottom = Minimap:GetLeft(), Minimap:GetBottom()
    local scale = Minimap:GetEffectiveScale()
    local deadline = debugprofilestop() + MAX_SLICE_MS
    local checked = 0

    Minimap:SetUsingSoftCursor(true)
    pcall(function()
        while checked < CELLS_PER_TICK and debugprofilestop() < deadline do
            if scanCursor > total then
                scanCursor = 1
            end
            local pt = gridPoints[scanCursor]
            scanCursor = scanCursor + 1
            checked = checked + 1

            Minimap:UpdateMouseoverAtPoint((left + pt.px) * scale, (bottom + pt.py) * scale)
            local data = C_TooltipInfo.GetMinimapMouseover()
            if data and not ns.IsSecret(data) and data.lines and data.lines[1] then
                HandleTooltipLines(data.lines, pt.nx, pt.ny, "小地图雷达")
            end
        end
    end)
    Minimap:SetUsingSoftCursor(false)
end

local function RefreshRadarState()
    activeTrackingName = ns:GetActiveHunterTracking()
    if IsSoftCursorAPIAvailable() and ns.db and ns.db.enabled and ns.db.minimapRadar and activeTrackingName then
        if not radarTicker then
            radarTicker = C_Timer.NewTicker(SCAN_INTERVAL, RadarScanTick)
        end
    else
        if radarTicker then
            radarTicker:Cancel()
            radarTicker = nil
        end
    end
end

function ns:GetRadarStatusText()
    if not IsSoftCursorAPIAvailable() then
        return "|cffffaa00仅手动悬停(软光标API不可用)|r"
    end
    if not (self.db and self.db.minimapRadar) then
        return "|cffff4444已关闭|r"
    end
    local trk = self:GetActiveHunterTracking()
    if trk then
        return "|cff00ff00运行中(" .. trk .. ")|r"
    end
    return "|cffffaa00待机(未开启猎人追踪技能)|r"
end

function ns:RefreshMinimapRadar()
    RefreshRadarState()
end

-- 被动兜底：当玩家自己把鼠标移到小地图红点上时（此时软光标自动避让），依然实时识别并算方位
if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType and Enum.TooltipDataType.MinimapMouseover then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.MinimapMouseover, function(_, data)
        if not ns.db or not ns.db.enabled or not data or ns.IsSecret(data) then
            return
        end
        local nx, ny = 0, 0
        if Minimap and Minimap:GetLeft() and GetCursorPosition then
            local cx, cy = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale()
            cx, cy = cx / scale, cy / scale
            local w, h = Minimap:GetSize()
            if w and h and w > 0 and h > 0 then
                nx = ((cx - Minimap:GetLeft()) / w) - 0.5
                ny = ((cy - Minimap:GetBottom()) / h) - 0.5
            end
        end
        HandleTooltipLines(data.lines, nx, ny, "小地图悬停")
    end)
end

local radarEventFrame = CreateFrame("Frame")
radarEventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
radarEventFrame:RegisterEvent("MINIMAP_UPDATE_TRACKING")
radarEventFrame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
radarEventFrame:SetScript("OnEvent", function()
    RefreshRadarState()
end)
