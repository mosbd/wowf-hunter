local addonName, ns = ...

_G.WowfHunterSuite = _G.WowfHunterSuite or {}
_G.WowfHunterSuite.rareNS = ns

local issecretvalue = _G.issecretvalue

function ns.IsSecret(val)
    if issecretvalue == nil then
        return false
    end
    local ok, res = pcall(issecretvalue, val)
    if not ok then
        return true
    end
    return res == true
end

function ns.IsUnknownName(name)
    if not name or ns.IsSecret(name) or type(name) ~= "string" then
        return true
    end
    local s = strtrim(name)
    if s == "" then
        return true
    end
    if UNKNOWNOBJECT and s == UNKNOWNOBJECT then
        return true
    end
    if UNKNOWN and s == UNKNOWN then
        return true
    end
    return s == "未知目标" or s == "未知" or s == "Unknown"
end

function ns.ShortPlayerName(name)
    if not name or ns.IsSecret(name) or type(name) ~= "string" then
        return name
    end
    local s = strtrim(name)
    return s:match("^([^-%s]+)") or s
end

function ns.ParseNpcID(guid)
    if not guid or ns.IsSecret(guid) or type(guid) ~= "string" then
        return nil
    end
    local unitType, _, _, _, _, npcID = strsplit("-", guid)
    if unitType == "Creature" or unitType == "Vehicle" then
        return tonumber(npcID)
    end
    return nil
end

local DEFAULTS = {
    enabled = true,
    sound = true,
    partyAnnounce = true,
    minimapRadar = true,
    dangerAlert = true,
    worldMapPins = true,
    minimapBtnAngle = 208,
    fontSize = 14,
    bannerScale = 1.0,
    uiSchemaVer = 2,
    raidMarker = 8, -- 8 = 骷髅
    cooldown = 180, -- 同一稀有防刷屏冷却（秒）
    point = "TOP",
    relPoint = "TOP",
    x = 0,
    y = -130,
    learnedRares = {},
    history = {},
}

ns.seenGUIDs = {}
ns.seenNames = {}
ns.seenDeadGUIDs = {}

local function ApplyDefaults(db, defaults)
    for k, v in pairs(defaults) do
        if db[k] == nil then
            db[k] = v
        end
    end
end

local function PruneCache(tbl, ttl)
    local now = GetTime()
    for guid, ts in pairs(tbl) do
        if now - ts > ttl then
            tbl[guid] = nil
        end
    end
end

function ns:Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff00ff96[RareHunter]|r " .. tostring(msg))
end

function ns:GetPlayerLocationText()
    local zone = GetRealZoneText() or GetZoneText() or "未知区域"
    if C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition then
        local mapID = C_Map.GetBestMapForUnit("player")
        if mapID then
            local pos = C_Map.GetPlayerMapPosition(mapID, "player")
            if pos and pos.GetXY then
                local x, y = pos:GetXY()
                if x and y and (x > 0 or y > 0) then
                    return string.format("%s (%.1f, %.1f)", zone, x * 100, y * 100)
                end
            end
        end
    end
    return zone
end

function ns:FormatRareLabel(info)
    local classText
    if info.alertKind == "danger" then
        classText = "高危巡逻精英"
    elseif info.alertKind == "tame" then
        classText = "特殊名宠"
    elseif info.classification == "rareelite" then
        classText = "稀有精英"
    else
        classText = "稀有"
    end
    local lvlText = (info.level and info.level > 0) and (tostring(info.level) .. "级 ") or ""
    local famInfo = self.GetPetFamilyInfo and self:GetPetFamilyInfo(info) or nil
    local typeStr = (famInfo and famInfo.name) or info.creatureType or ""
    local typeText = (typeStr ~= "") and ("·" .. typeStr) or ""
    return classText, string.format("%s%s%s", lvlText, classText, typeText)
end

function ns:AnnounceToParty(info, locText, forcePreview)
    local classText, detailText = self:FormatRareLabel(info)
    local dirPart = info.radarDirection and (" [" .. info.radarDirection .. "]") or ""
    local prefix = (info.alertKind == "danger") and "[RareHunter·高危预警]" or "[RareHunter]"
    local msg = string.format("%s 发现%s：<%s> (%s) @ %s%s", prefix, classText, info.name, detailText, locText, dirPart)

    if IsInGroup() then
        local chatType = (LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE)) and "INSTANCE_CHAT" or "PARTY"
        local sendFn = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
        if sendFn then
            pcall(sendFn, msg, chatType)
        end
    elseif forcePreview then
        self:Print("当前未组队，小队通报预览：|cffaaaaff" .. msg .. "|r")
    end
end

function ns:LearnRareIfNeeded(info)
    if not self.db or not info or info.radarDirection or ns.IsUnknownName(info.name) or not info.npcID then
        return
    end
    if info.alertKind == "danger" or (self.MOB_DB and self.MOB_DB[info.npcID]) then
        return
    end
    self.db.learnedRares = self.db.learnedRares or {}
    if not self.db.learnedRares[info.name] then
        local famID = 0
        if info.creatureFamily and self.PET_FAMILIES_BY_NAME then
            for id, f in pairs(self.PET_FAMILIES_BY_ID or {}) do
                if f.name == info.creatureFamily then
                    famID = id
                    break
                end
            end
        end
        local learned = {
            id = info.npcID,
            name = info.name,
            kind = "rare",
            lvl = (info.level and info.level > 0) and info.level or 0,
            fam = famID,
        }
        self.db.learnedRares[info.name] = learned
        if self.NAME_TO_MOBS and not self.NAME_TO_MOBS[info.name] then
            self.NAME_TO_MOBS[info.name] = { learned }
        end
    end
end

function ns:TriggerRareFound(info, opts)
    opts = opts or {}
    if not info then
        return
    end
    if ns.IsUnknownName(info.name) then
        local fallback = (info.npcID and self.MOB_DB) and self.MOB_DB[info.npcID] or nil
        if fallback and not ns.IsUnknownName(fallback.name) then
            info.name = fallback.name
        else
            return
        end
    end
    local silentUpgrade = false

    if not opts.isTest then
        if not self.db or not self.db.enabled then
            return
        end
        if info.alertKind == "danger" and not self.db.dangerAlert then
            return
        end

        local cd = self.db.cooldown or 180
        local now = GetTime()

        -- 若已经是同一个实体 GUID 冷却中，直接跳过
        if info.guid then
            local lastGuidSeen = self.seenGUIDs[info.guid]
            if lastGuidSeen and (now - lastGuidSeen) < cd then
                return
            end
        end

        local lastNameSeen = info.name and self.seenNames[info.name] or nil
        if info.radarDirection then
            -- 小地图雷达扫到：若近期已被姓名板或雷达报过同名怪，跳过不重复打扰
            if lastNameSeen and (now - lastNameSeen) < cd then
                return
            end
        else
            -- 真实视野单位扫到：若刚被100码雷达报过，做静默升级（刷新精确等级与选怪状态，不二次炸喇叭/刷小队）
            if lastNameSeen and (now - lastNameSeen) < cd then
                silentUpgrade = true
            end
            self:LearnRareIfNeeded(info)
        end

        if info.guid then
            self.seenGUIDs[info.guid] = now
        end
        if info.name then
            self.seenNames[info.name] = now
        end
    end

    local locText = info.peerLoc or self:GetPlayerLocationText()
    local _, detailText = self:FormatRareLabel(info)
    local srcText = info.source and (" [" .. info.source .. "]") or ""
    local dirText = info.radarDirection and (" |cff55eeff(" .. info.radarDirection .. ")|r") or ""

    if not silentUpgrade then
        local nameColor = (info.alertKind == "danger") and "|cffff3333" or "|cffff8000"
        self:Print(string.format(
            "发现 %s<%s>|r (%s)%s%s — |cffffd100%s|r",
            nameColor,
            info.name,
            detailText,
            dirText,
            srcText,
            locText
        ))

        if not opts.isTest and self.db and info.alertKind ~= "danger" then
            self.db.history = self.db.history or {}
            table.insert(self.db.history, 1, {
                time = date("%m-%d %H:%M"),
                name = info.name,
                detail = detailText,
                loc = locText,
                finder = ns.ShortPlayerName(info.fromPeer or UnitName("player") or "我"),
            })
            while #self.db.history > 50 do
                table.remove(self.db.history)
            end
            if self.RefreshZoneGuide then
                self:RefreshZoneGuide()
            end
            if self.RefreshWorldMapPins then
                self:RefreshWorldMapPins(true)
            end
        end
    end

    if self.ShowAlert then
        self:ShowAlert(info, locText, silentUpgrade)
    end

    if not silentUpgrade and not info.fromPeer then
        if self.BroadcastRareToPeers then
            if not opts.isTest then
                self:BroadcastRareToPeers(info, locText, false)
            elseif opts.syncTest then
                self:BroadcastRareToPeers(info, locText, true)
            end
        end

        if opts.isTest then
            if opts.announceParty then
                self:AnnounceToParty(info, locText, true)
            end
        elseif self.db.partyAnnounce then
            self:AnnounceToParty(info, locText, false)
        end
    end
end

function ns:NotifyDeadRare(guid, name)
    if not self.db or not self.db.enabled then
        return
    end
    local now = GetTime()
    local lastSeen = self.seenDeadGUIDs[guid]
    if lastSeen and (now - lastSeen) < 300 then
        return
    end
    self.seenDeadGUIDs[guid] = now
    DEFAULT_CHAT_FRAME:AddMessage(string.format(
        "|cff888888[RareHunter] 发现稀有尸体：<%s>（已被击杀）|r",
        tostring(name)
    ))
end

function ns:ResetAlertPosition()
    if not self.db then
        return
    end
    self.db.point, self.db.relPoint, self.db.x, self.db.y = DEFAULTS.point, DEFAULTS.relPoint, DEFAULTS.x, DEFAULTS.y
    if self.ApplyAlertPosition then
        self:ApplyAlertPosition()
    end
end

function ns:RunDebugAction(kind)
    if kind == "rare" or kind == "party" then
        local myName = UnitName("player") or "维斯迦尔"
        local myLevel = UnitLevel("player") or 16
        self:TriggerRareFound({
            guid = "Test-" .. tostring(GetTime()),
            npcID = 12432,
            name = myName,
            level = myLevel,
            classification = "rare",
            creatureType = "野兽",
            creatureFamily = "熊",
            alertKind = "rare",
            source = "调试模拟",
        }, {
            isTest = true,
            announceParty = (kind == "party"),
        })
    elseif kind == "radar" then
        self:TriggerRareFound({
            guid = "TestRadar-" .. tostring(GetTime()),
            npcID = 12433,
            name = "克雷希斯",
            level = 15,
            classification = "rare",
            creatureType = "野兽",
            creatureFamily = "蜘蛛",
            alertKind = "rare",
            radarDirection = "东北 约78码",
            source = "小地图雷达模拟",
        }, { isTest = true })
    elseif kind == "danger" then
        self:TriggerRareFound({
            guid = "TestDanger-" .. tostring(GetTime()),
            npcID = 2529,
            name = "阿鲁高之子",
            level = 25,
            classification = "elite",
            creatureType = "人型生物",
            alertKind = "danger",
            radarDirection = "西北 约65码",
            source = "高危预警模拟",
        }, { isTest = true })
    elseif kind == "sync" then
        local myName = UnitName("player") or "狮王休玛"
        self:TriggerRareFound({
            guid = "TestSync-" .. tostring(GetTime()),
            npcID = 5828,
            name = myName,
            level = 23,
            classification = "rare",
            creatureType = "野兽",
            creatureFamily = "猫科",
            alertKind = "rare",
            radarDirection = "东北 约60码",
            source = "双机同步模拟",
        }, { isTest = true, syncTest = true })
        self:Print("已向队友发送双机同屏模拟包。")
    elseif kind == "clear" then
        wipe(self.seenGUIDs)
        wipe(self.seenNames)
        wipe(self.seenDeadGUIDs)
        self:Print("已清空 3 分钟防重复冷却缓存。")
    end
end

local function HandleSlashCommand(msg)
    local cmd = strtrim((msg or ""):lower())
    local suite = _G.WowfHunterSuite

    if cmd == "" or cmd == "map" or cmd == "zone" or cmd == "guide" then
        if ns.ToggleZoneGuide then
            ns:ToggleZoneGuide()
        end
    elseif cmd == "beasts" then
        if ns.ToggleZoneGuide then
            local mapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") or nil
            ns:ToggleZoneGuide(mapID, "beast")
        end
    elseif cmd == "settings" or cmd == "config" or cmd == "options" then
        if suite and suite.SwitchTab then
            suite:SwitchTab("settings", "rare")
        end
    elseif cmd == "list" or cmd == "history" then
        if ns.ToggleZoneGuide then
            local mapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") or nil
            ns:ToggleZoneGuide(mapID, "history")
        end
    elseif cmd == "radar" then
        ns.db.minimapRadar = not ns.db.minimapRadar
        if ns.RefreshMinimapRadar then
            ns:RefreshMinimapRadar()
        end
        ns:Print("100码小地图追踪红点雷达已" .. (ns.db.minimapRadar and "|cff00ff00开启|r" or "|cffff4444关闭|r"))
    elseif cmd == "danger" then
        ns.db.dangerAlert = not ns.db.dangerAlert
        ns:Print("越级高危巡逻预警已" .. (ns.db.dangerAlert and "|cff00ff00开启|r" or "|cffff4444关闭|r"))
    elseif cmd == "party" then
        ns.db.partyAnnounce = not ns.db.partyAnnounce
        ns:Print("小队坐标自动通报已" .. (ns.db.partyAnnounce and "|cff00ff00开启|r" or "|cffff4444关闭|r"))
    elseif cmd == "sound" then
        local nextSnd = not ns.db.sound
        if suite and suite.SetShared then
            suite:SetShared("sound", nextSnd)
        else
            ns.db.sound = nextSnd
        end
        ns:Print("报警音效已" .. (nextSnd and "|cff00ff00开启|r" or "|cffff4444关闭|r"))
    elseif cmd == "toggle" then
        ns.db.enabled = not ns.db.enabled
        if ns.RefreshMinimapRadar then
            ns:RefreshMinimapRadar()
        end
        ns:Print("稀有扫描总开关已" .. (ns.db.enabled and "|cff00ff00开启|r" or "|cffff4444暂停|r"))
    elseif cmd == "reset" then
        ns:ResetAlertPosition()
        ns:Print("报警横幅位置已重置。")
    elseif cmd == "debug" then
        if suite and suite.SetDebugMode then
            suite:SetDebugMode(not suite:GetShared("debugMode", false))
        end
    elseif cmd == "test" then
        ns:RunDebugAction("rare")
    elseif cmd == "test radar" then
        ns:RunDebugAction("radar")
    elseif cmd == "test danger" then
        ns:RunDebugAction("danger")
    elseif cmd == "test sync" then
        ns:RunDebugAction("sync")
    elseif cmd == "clear" then
        ns:RunDebugAction("clear")
    else
        ns:Print("指令：|cffffd100/rh|r 打开野外稀有图鉴 | |cffffd100/rh beasts|r 可抓野兽 | |cffffd100/rh list|r 纪念册 | |cffffd100/rh settings|r 设置页 | |cffffd100/wh|r 统一双猎面板")
    end
end

SLASH_RAREHUNTER1 = "/rh"
SLASH_RAREHUNTER2 = "/rarehunter"
SlashCmdList["RAREHUNTER"] = HandleSlashCommand

local function SanitizeSavedDB(db)
    if not db then
        return
    end
    if db.uiSchemaVer ~= 2 then
        db.panelWidth = nil
        db.panelHeight = nil
        db.uiSchemaVer = 2
    end
    if type(db.learnedRares) == "table" then
        for k, v in pairs(db.learnedRares) do
            if ns.IsUnknownName(k) or (type(v) == "table" and ns.IsUnknownName(v.name)) then
                db.learnedRares[k] = nil
            end
        end
    end
    if type(db.history) == "table" then
        for i = #db.history, 1, -1 do
            local h = db.history[i]
            if type(h) ~= "table" or ns.IsUnknownName(h.name) then
                table.remove(db.history, i)
            elseif h.finder then
                h.finder = ns.ShortPlayerName(h.finder)
            end
        end
    end
end

local coreFrame = CreateFrame("Frame")
coreFrame:RegisterEvent("ADDON_LOADED")
coreFrame:RegisterEvent("PLAYER_LOGIN")
coreFrame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
coreFrame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and arg1 == addonName then
        _G.RareHunterDB = _G.RareHunterDB or {}
        ApplyDefaults(_G.RareHunterDB, DEFAULTS)
        SanitizeSavedDB(_G.RareHunterDB)
        ns.db = _G.RareHunterDB
        if ns.RebuildNameIndex then
            ns:RebuildNameIndex()
        end
        if ns.InitAlertFrame then
            ns:InitAlertFrame()
        end
        if ns.RefreshMinimapRadar then
            ns:RefreshMinimapRadar()
        end
    elseif event == "ADDON_LOADED" and arg1 == "Blizzard_WorldMap" then
        if ns.InitWorldMapPins then
            ns:InitWorldMapPins()
        end
    elseif event == "PLAYER_LOGIN" then
        local suite = _G.WowfHunterSuite
        if suite then
            if suite.SyncSharedDefaults then suite:SyncSharedDefaults() end
            if suite.InitUnifiedMinimapButton then suite:InitUnifiedMinimapButton() end
            if suite.AnnounceReadyOnce then suite:AnnounceReadyOnce() end
        end
        if ns.InitZoneGuideCanvas then
            ns:InitZoneGuideCanvas()
        end
        if ns.InitWorldMapPins then
            ns:InitWorldMapPins()
        end
        if ns.SendSyncPing then
            ns:SendSyncPing()
        end
    elseif event == "ZONE_CHANGED_NEW_AREA" then
        PruneCache(ns.seenGUIDs, (ns.db and ns.db.cooldown) or 180)
        PruneCache(ns.seenNames, (ns.db and ns.db.cooldown) or 180)
        PruneCache(ns.seenDeadGUIDs, 300)
    end
end)
