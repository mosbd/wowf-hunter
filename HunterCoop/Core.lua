local addonName, ns = ...

_G.WowfHunterSuite = _G.WowfHunterSuite or {}
_G.WowfHunterSuite.coopNS = ns

_G.BINDING_HEADER_HUNTERCOOP = "双猎助手 · 协同与标怪"
_G["BINDING_NAME_CLICK HunterCoopQuickMarkBtn:LeftButton"]   = "一键轮换标怪 (优先鼠标指向: 骷髅集火 / 红叉控场)"
_G["BINDING_NAME_CLICK HunterCoopKillMarkBtn:LeftButton"]    = "直接标记：骷髅集火 (优先鼠标指向)"
_G["BINDING_NAME_CLICK HunterCoopCCMarkBtn:LeftButton"]      = "直接标记：红叉控场 (优先鼠标指向)"
_G["BINDING_NAME_CLICK HunterCoopTogglePanelBtn:LeftButton"] = "打开/关闭双猎闯关导游面板"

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
        return nil
    end
    local s = strtrim(name)
    return s:match("^([^-%s]+)") or s
end

-- Enum.QuestTag: Group=1 是精英/组队，不是副本。仅地下城/英雄/团队标签算副本任务。
local DUNGEON_QUEST_TAG_IDS = {
    [81] = true, -- Dungeon
    [85] = true, -- Heroic
    [62] = true, -- Raid
    [88] = true, -- Raid10
    [89] = true, -- Raid25
}

function ns.IsDungeonQuestTag(tagID, tagName)
    local numericID = nil
    if tagID ~= nil and not ns.IsSecret(tagID) then
        numericID = tonumber(tagID)
    end
    if numericID == 1 then
        return false
    end
    local questTag = _G.Enum and _G.Enum.QuestTag
    if type(questTag) == "table" then
        if questTag.Group ~= nil and numericID == questTag.Group then
            return false
        end
        if numericID ~= nil and (
            (questTag.Dungeon ~= nil and numericID == questTag.Dungeon)
            or (questTag.Heroic ~= nil and numericID == questTag.Heroic)
            or (questTag.Raid ~= nil and numericID == questTag.Raid)
            or (questTag.Raid10 ~= nil and numericID == questTag.Raid10)
            or (questTag.Raid25 ~= nil and numericID == questTag.Raid25)
        ) then
            return true
        end
    end
    if numericID ~= nil and DUNGEON_QUEST_TAG_IDS[numericID] then
        return true
    end
    if type(tagName) == "string" and not ns.IsSecret(tagName) and tagName ~= "" then
        if tagName == "精英" or tagName == "组队" or tagName == "Elite" or tagName == "Group" then
            return false
        end
        if tagName:find("地下城", 1, true)
            or tagName:find("团队", 1, true)
            or tagName:find("Dungeon", 1, true)
            or tagName:find("Raid", 1, true) then
            return true
        end
    end
    return false
end

function ns.IsEliteQuestTag(tagID, tagName)
    if ns.IsDungeonQuestTag(tagID, tagName) then
        return false
    end
    local numericID = nil
    if tagID ~= nil and not ns.IsSecret(tagID) then
        numericID = tonumber(tagID)
    end
    if numericID == 1 then
        return true
    end
    local questTag = _G.Enum and _G.Enum.QuestTag
    if type(questTag) == "table" and questTag.Group ~= nil and numericID == questTag.Group then
        return true
    end
    if type(tagName) == "string" and not ns.IsSecret(tagName) and tagName ~= "" then
        if tagName:find("精英", 1, true)
            or tagName:find("组队", 1, true)
            or tagName:find("Elite", 1, true)
            or tagName:find("Group", 1, true) then
            return true
        end
    end
    return false
end

function ns.ReadQuestTagFlags(qid)
    if not qid or not (C_QuestLog and C_QuestLog.GetQuestTagInfo) then
        return nil, nil
    end
    local okTag, tagInfo = pcall(C_QuestLog.GetQuestTagInfo, qid)
    if not okTag then
        return nil, nil
    end
    if tagInfo == nil then
        return false, false
    end
    if type(tagInfo) ~= "table" or ns.IsSecret(tagInfo) then
        return nil, nil
    end
    local isDungeon = ns.IsDungeonQuestTag(tagInfo.tagID, tagInfo.tagName) == true
    local isElite = (not isDungeon) and ns.IsEliteQuestTag(tagInfo.tagID, tagInfo.tagName) == true
    return isDungeon, isElite
end

function ns.ReadQuestTagDungeonFlag(qid)
    local isDungeon = ns.ReadQuestTagFlags(qid)
    return isDungeon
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

function ns.ApplySoftShadow(fontStr)
    if not fontStr then
        return
    end
    fontStr:SetShadowColor(0, 0, 0, 0.9)
    fontStr:SetShadowOffset(1, -1)
end

ns.ICONS = {
    SKULL    = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_8:15:15:0:0|t",
    CROSS    = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_7:15:15:0:0|t",
    STAR     = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_1:15:15:0:0|t",
    BEAR     = "|TInterface\\Icons\\Ability_Hunter_Pet_Bear:15:15:0:0:64:64:5:59:5:59|t",
    SPIDER   = "|TInterface\\Icons\\Ability_Hunter_Pet_Spider:15:15:0:0:64:64:5:59:5:59|t",
    TRAP     = "|TInterface\\Icons\\Spell_Frost_ChainsOfIce:15:15:0:0:64:64:5:59:5:59|t",
    TAME     = "|TInterface\\Icons\\Ability_Hunter_BeastTaming:15:15:0:0:64:64:5:59:5:59|t",
    CROWN    = "|TInterface\\GroupFrame\\UI-Group-LeaderIcon:15:15:0:0|t",
    WARN     = "|TInterface\\DialogFrame\\UI-Dialog-Icon-AlertNew:15:15:0:0|t",
    READY    = "|TInterface\\RaidFrame\\ReadyCheck-Ready:14:14:0:0|t",
    NOTREADY = "|TInterface\\RaidFrame\\ReadyCheck-NotReady:14:14:0:0|t",
    WAITING  = "|TInterface\\RaidFrame\\ReadyCheck-Waiting:14:14:0:0|t",
}

function ns.HasAtlas(atlasName)
    return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlasName) ~= nil
end

function ns.GetSpellNameSafe(spellID)
    if not spellID or ns.IsSecret(spellID) then
        return nil
    end
    if C_Spell and C_Spell.GetSpellName then
        local ok, n = pcall(C_Spell.GetSpellName, spellID)
        if ok and n and not ns.IsSecret(n) then
            return n
        end
    end
    if C_Spell and C_Spell.GetSpellInfo then
        local ok, info = pcall(C_Spell.GetSpellInfo, spellID)
        if ok and info and not ns.IsSecret(info) and info.name and not ns.IsSecret(info.name) then
            return info.name
        end
    end
    if GetSpellInfo then
        local ok, n = pcall(GetSpellInfo, spellID)
        if ok and n and not ns.IsSecret(n) then
            return n
        end
    end
    return nil
end

local DEFAULTS = {
    enabled = true,
    role = "auto",           -- "auto" | "tank" (主坦控场位) | "sniper" (重炮策应位)
    showRouteTracker = true, -- 副本内侧边分步闯关路牌
    showTargetBrief = true,  -- 选中Boss/危险怪自动弹白话小抄
    showSynergyHUD = true,   -- 双人陷阱接力 & 一键拍肩分怪条
    nameplateBadges = true,  -- 阴人怪/可抓宠头顶姓名板微标
    lootCompare = true,      -- 双猎装备掉落提升实时比对与Roll点建议
    questMissAlert = true,   -- 队友新接任务防漏接提醒
    dungeonMapPins = true,   -- 大地图(M)副本闭环动线标点
    prepCheck = true,        -- 进本战备四件套 & 猎豹防呆提醒
    sound = true,
    fontSize = 14,
    minimapBtnAngle = 208,
    activeDungeonKey = "wc", -- 默认聚焦副本章节
    stepProgress = {},       -- [dungeonKey] = currentStepIndex
    clearRecords = {},       -- 通关与Boss击杀纪念记录
    hudPos = {},             -- 三大协同浮窗拖拽记忆坐标
    knownQuests = {},        -- [playerShortName] = { [qid] = { title, zone, isDungeon, isElite } } 穿透原生任务栏折叠
    ignoredQuests = {},      -- [questID] = true  玩家手动忽略的漏接提醒（可右键恢复）
}

ns.registeredHuds = {}

function ns:SaveHudAnchor(key, frame)
    if not frame or not self.db then
        return
    end
    self.db.hudPos = self.db.hudPos or {}
    local pt, _, rpt, x, y = frame:GetPoint(1)
    if pt and rpt then
        self.db.hudPos[key] = {
            pt = pt,
            rpt = rpt,
            x = math.floor((x or 0) + 0.5),
            y = math.floor((y or 0) + 0.5),
        }
    end
end

function ns:RegisterHudFrame(key, frame, defPt, defRelPt, defX, defY)
    if not frame then
        return
    end
    self.registeredHuds[key] = { frame = frame, pt = defPt, rpt = defRelPt, x = defX, y = defY }
    frame:ClearAllPoints()
    local saved = self.db and self.db.hudPos and self.db.hudPos[key]
    if type(saved) == "table" and saved.pt and saved.rpt then
        frame:SetPoint(saved.pt, UIParent, saved.rpt, saved.x or defX, saved.y or defY)
    else
        frame:SetPoint(defPt, UIParent, defRelPt, defX, defY)
    end
end

function ns:ResetHudPositions()
    if self.db then
        self.db.hudPos = {}
    end
    for _, h in pairs(self.registeredHuds) do
        if h.frame then
            h.frame:ClearAllPoints()
            h.frame:SetPoint(h.pt, UIParent, h.rpt, h.x, h.y)
        end
    end
end

local function GetMyQuestMetaCache()
    if not ns.db then
        return nil
    end
    local myShort = ns.ShortPlayerName(UnitName("player") or "")
    if not myShort or myShort == "" or ns.IsUnknownName(myShort) then
        return nil
    end
    ns.db.knownQuests = ns.db.knownQuests or {}
    if type(ns.db.knownQuests[myShort]) ~= "table" then
        ns.db.knownQuests[myShort] = {}
    end
    return ns.db.knownQuests[myShort]
end

function ns:RememberMyQuestMeta(qid, title, zone, isDungeon, isElite)
    local cache = GetMyQuestMetaCache()
    if not cache or not qid then
        return
    end
    local prev = cache[qid]
    local cleanTitle = (title and not ns.IsSecret(title) and title ~= "" and not title:find("^任务#%d+$"))
        and title or (prev and prev.title) or nil
    local cleanZone = (zone and not ns.IsSecret(zone) and zone ~= "" and zone ~= "任务" and zone ~= "其他任务")
        and zone or (prev and prev.zone) or (self.DUNGEON_QUEST_MAP and self.DUNGEON_QUEST_MAP[qid]) or "任务"
    local dungeonFlag
    if isDungeon ~= nil then
        dungeonFlag = (isDungeon == true)
    else
        dungeonFlag = (prev and prev.isDungeon == true) or false
    end
    local eliteFlag
    if isElite ~= nil then
        eliteFlag = (isElite == true) and (not dungeonFlag)
    else
        eliteFlag = (prev and prev.isElite == true) and (not dungeonFlag) or false
    end
    cache[qid] = {
        title = cleanTitle,
        zone = cleanZone,
        isDungeon = dungeonFlag,
        isElite = eliteFlag,
    }
end

function ns:ForgetMyQuestMeta(qid)
    local cache = GetMyQuestMetaCache()
    if cache and qid then
        cache[qid] = nil
    end
end

function ns:BuildQuestLogEntry(qid, rawTitle, zoneHeader, fallbackIsDungeon, fallbackIsElite)
    if not qid then
        return nil
    end
    local cleanTitle = (rawTitle and not ns.IsSecret(rawTitle) and rawTitle ~= "") and rawTitle or nil
    if not cleanTitle and C_QuestLog and C_QuestLog.GetTitleForQuestID then
        local okT, tVal = pcall(C_QuestLog.GetTitleForQuestID, qid)
        if okT and tVal and not ns.IsSecret(tVal) and tVal ~= "" then
            cleanTitle = tVal
        end
    end
    cleanTitle = cleanTitle or ("任务#" .. tostring(qid))

    local isComp = false
    if C_QuestLog and C_QuestLog.IsComplete then
        local okC, cVal = pcall(C_QuestLog.IsComplete, qid)
        isComp = (okC and cVal == true)
    end

    local progStr = isComp and "可交!" or "进行中"
    if not isComp and C_QuestLog and C_QuestLog.GetQuestObjectives then
        local okObj, objs = pcall(C_QuestLog.GetQuestObjectives, qid)
        if okObj and type(objs) == "table" and not ns.IsSecret(objs) and #objs > 0 then
            local parts = {}
            for _, ob in ipairs(objs) do
                if type(ob) == "table" and not ns.IsSecret(ob) then
                    local nf, nr = ob.numFulfilled, ob.numRequired
                    if type(nf) == "number" and type(nr) == "number" and not ns.IsSecret(nf) and not ns.IsSecret(nr) and nr > 0 then
                        parts[#parts + 1] = string.format("%d/%d", nf, nr)
                    elseif ob.finished == true then
                        parts[#parts + 1] = "已达成"
                    end
                end
            end
            if #parts > 0 then
                progStr = table.concat(parts, " ")
            end
        end
    end

    local hint = self:GetQuestObjectiveHint(qid)

    local zone = (zoneHeader and not ns.IsSecret(zoneHeader) and zoneHeader ~= "") and zoneHeader
        or (self.DUNGEON_QUEST_MAP and self.DUNGEON_QUEST_MAP[qid])
        or "任务"

    local isPushable = self:IsQuestPushable(qid)

    local liveDungeon, liveElite = ns.ReadQuestTagFlags(qid)
    local isDungeonQ
    if liveDungeon ~= nil then
        isDungeonQ = liveDungeon
    else
        isDungeonQ = (fallbackIsDungeon == true)
    end
    if not isDungeonQ and self.DUNGEON_QUEST_MAP and self.DUNGEON_QUEST_MAP[qid] ~= nil then
        isDungeonQ = true
    end
    if not isDungeonQ and self.DUNGEONS then
        for _, d in ipairs(self.DUNGEONS) do
            if zone == d.name then
                isDungeonQ = true
                break
            end
        end
    end
    local isEliteQ = false
    if not isDungeonQ then
        if liveElite ~= nil then
            isEliteQ = liveElite == true
        else
            isEliteQ = (fallbackIsElite == true)
        end
    end

    return {
        id = qid,
        title = cleanTitle,
        zone = zone,
        prog = progStr,
        ready = isComp,
        isDungeon = isDungeonQ,
        isElite = isEliteQ,
        pushable = isPushable,
        hint = hint,
    }
end

function ns:EvaluateActiveQuestByID(qid, fallbackTitle, fallbackZone, fallbackIsDungeon, fallbackIsElite)
    if not qid or not (C_QuestLog and C_QuestLog.IsOnQuest) then
        return nil
    end
    local okOn, onQ = pcall(C_QuestLog.IsOnQuest, qid)
    if not okOn or onQ ~= true then
        return nil
    end
    return self:BuildQuestLogEntry(qid, fallbackTitle, fallbackZone, fallbackIsDungeon, fallbackIsElite)
end

-- 扫描玩家当前任务日志中的普通与副本任务及精简进度（兼容原生任务栏折叠隐藏分组）
function ns:ScanActiveQuestLogEntries()
    local result = {}
    if not (C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo) then
        return result
    end
    local okNum, numEntries = pcall(C_QuestLog.GetNumQuestLogEntries)
    if not okNum or type(numEntries) ~= "number" or ns.IsSecret(numEntries) then
        return result
    end

    local seenIds = {}
    local hasCollapsedHeader = false
    local currentHeader = "任务"
    local charCache = GetMyQuestMetaCache()

    for i = 1, numEntries do
        local okInfo, info = pcall(C_QuestLog.GetInfo, i)
        if okInfo and type(info) == "table" and not ns.IsSecret(info) then
            local title = info.title
            if info.isHeader then
                if title and not ns.IsSecret(title) and title ~= "" then
                    currentHeader = title
                end
                if info.isCollapsed then
                    hasCollapsedHeader = true
                end
            elseif not info.isHidden and info.questID and not ns.IsSecret(info.questID) then
                local qid = tonumber(info.questID)
                if qid and not seenIds[qid] then
                    local cached = charCache and charCache[qid]
                    local fallbackD = type(cached) == "table" and cached.isDungeon or false
                    local fallbackE = type(cached) == "table" and cached.isElite or false
                    local entry = self:BuildQuestLogEntry(qid, title, currentHeader, fallbackD, fallbackE)
                    if entry then
                        seenIds[qid] = true
                        result[#result + 1] = entry
                        self:RememberMyQuestMeta(qid, entry.title, entry.zone, entry.isDungeon, entry.isElite)
                    end
                end
            end
        end
    end

    if #result > 0 then
        self._questLogReady = true
    end

    -- 补齐因原生任务面板(L)折叠区域分组而被 GetInfo 隐藏的已接任务
    if charCache then
        local staleIds = nil
        for qid, meta in pairs(charCache) do
            local numQid = tonumber(qid)
            if numQid and not seenIds[numQid] then
                local mTitle = type(meta) == "table" and meta.title or nil
                local mZone = type(meta) == "table" and meta.zone or nil
                local mDung = type(meta) == "table" and meta.isDungeon or false
                local mElite = type(meta) == "table" and meta.isElite or false
                local hiddenEntry = self:EvaluateActiveQuestByID(numQid, mTitle, mZone, mDung, mElite)
                if hiddenEntry then
                    seenIds[numQid] = true
                    result[#result + 1] = hiddenEntry
                    self:RememberMyQuestMeta(numQid, hiddenEntry.title, hiddenEntry.zone, hiddenEntry.isDungeon, hiddenEntry.isElite)
                elseif self._questLogReady then
                    staleIds = staleIds or {}
                    staleIds[#staleIds + 1] = qid
                end
            end
        end
        if staleIds then
            for _, k in ipairs(staleIds) do
                charCache[k] = nil
            end
        end
    end

    if hasCollapsedHeader and self.GetTrackedQuestIDs then
        for _, qid in ipairs(self:GetTrackedQuestIDs()) do
            if not seenIds[qid] then
                local cached = charCache and charCache[qid]
                local fallbackD = type(cached) == "table" and cached.isDungeon or nil
                local fallbackE = type(cached) == "table" and cached.isElite or nil
                local hiddenTracked = self:EvaluateActiveQuestByID(qid, nil, self.DUNGEON_QUEST_MAP and self.DUNGEON_QUEST_MAP[qid], fallbackD, fallbackE)
                if hiddenTracked then
                    seenIds[qid] = true
                    result[#result + 1] = hiddenTracked
                    self:RememberMyQuestMeta(qid, hiddenTracked.title, hiddenTracked.zone, hiddenTracked.isDungeon, hiddenTracked.isElite)
                end
            end
        end
    end

    return result
end

function ns:NavigateToMissedQuest()
    local m = self.lastMissedQuest
    if not m then
        self:Print("当前没有待追踪的队友新接任务。")
        return
    end
    if m.mapID and m.x and m.y and (m.x > 0 or m.y > 0) then
        self:SetCoopWaypoint(m.mapID, m.x, m.y, "接任务：" .. tostring(m.title), false, m.sender)
    else
        self:Print(string.format("请让身旁的 %s 在任务日志中点击【共享任务】共享《%s》。", tostring(m.sender or "队友"), tostring(m.title or "任务")))
    end
end

local function ApplyDefaults(db, defaults)
    for k, v in pairs(defaults) do
        if db[k] == nil then
            db[k] = v
        end
    end
end

function ns:Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cffffd100[HunterCoop]|r " .. tostring(msg))
end

-- 自动推断或读取当前玩家的《双人成行》分工位
function ns:GetMyRole()
    if self.db and (self.db.role == "tank" or self.db.role == "sniper") then
        return self.db.role
    end
    local myName = ns.ShortPlayerName(UnitName("player") or "")
    if myName == "郝无聊" then
        return "sniper"
    elseif myName == "郝漂亮" then
        return "tank"
    end
    local fam = UnitCreatureFamily and UnitCreatureFamily("pet") or nil
    if fam and not ns.IsSecret(fam) then
        if fam == "蜘蛛" or fam == "风蛇" or fam == "猫科" then
            return "sniper"
        elseif fam == "熊" or fam == "海龟" or fam == "龟" or fam == "野猪" then
            return "tank"
        end
    end
    return "tank"
end

function ns:GetRoleLabel(roleKey, withIcon)
    local r = roleKey or self:GetMyRole()
    if r == "sniper" then
        return (withIcon ~= false and (ns.ICONS.SPIDER .. " ") or "") .. "重炮策应位"
    end
    return (withIcon ~= false and (ns.ICONS.BEAR .. " ") or "") .. "主坦控场位"
end

local function TruncateUtf8Local(text, maxBytes)
    local s = tostring(text or "")
    if #s <= maxBytes then
        return s
    end
    local cut = math.max(0, maxBytes)
    while cut > 0 do
        local nextByte = s:byte(cut + 1)
        if not nextByte or nextByte < 128 or nextByte >= 192 then
            break
        end
        cut = cut - 1
    end
    return s:sub(1, cut)
end

-- 取任务第一条目标的短关键词，供同名多阶段任务区分（如「希尔斯布莱德之战」）
function ns:GetQuestObjectiveHint(questID)
    if not questID or not (C_QuestLog and C_QuestLog.GetQuestObjectives) then
        return nil
    end
    local ok, objs = pcall(C_QuestLog.GetQuestObjectives, questID)
    if not ok or type(objs) ~= "table" or ns.IsSecret(objs) then
        return nil
    end
    local first = objs[1]
    if type(first) ~= "table" or ns.IsSecret(first) then
        return nil
    end
    local text = first.text
    if type(text) ~= "string" or ns.IsSecret(text) or text == "" then
        return nil
    end
    -- Lua 模式按字节匹配，全角冒号必须整字面量匹配，不能写进 [] 字符类
    text = text:gsub("%s*:%s*%d+/%d+%s*$", "")
    text = text:gsub("%s*：%s*%d+/%d+%s*$", "")
    text = text:gsub("%s+%d+/%d+%s*$", "")
    text = strtrim and strtrim(text) or text:gsub("^%s+", ""):gsub("%s+$", "")
    if text == "" then
        return nil
    end
    return TruncateUtf8Local(text, 24)
end

function ns:FormatQuestDisplayTitle(title, questID, hint, duplicateTitle)
    local base = tostring(title or "任务")
    if not duplicateTitle then
        return base
    end
    local tag = "#" .. tostring(questID or "?")
    if hint and hint ~= "" and not ns.IsSecret(hint) then
        return base .. "  " .. tag .. " " .. tostring(hint)
    end
    return base .. "  " .. tag
end

function ns:GetRoleTexture(roleKey)
    local r = roleKey or self:GetMyRole()
    if r == "sniper" then
        return "Interface\\Icons\\Ability_Hunter_Pet_Spider"
    end
    return "Interface\\Icons\\Ability_Hunter_Pet_Bear"
end

-- 查询本地某任务状态："completed" | "ready" (已达标可交) | "active" (进行中) | "missing" (未接)
function ns:GetLocalQuestState(questID)
    if not questID then
        return "missing"
    end
    if C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted then
        local ok, done = pcall(C_QuestLog.IsQuestFlaggedCompleted, questID)
        if ok and done ~= nil and not ns.IsSecret(done) and done == true then
            return "completed"
        end
    end
    if C_QuestLog and C_QuestLog.IsOnQuest then
        local ok, onQ = pcall(C_QuestLog.IsOnQuest, questID)
        if ok and onQ == true then
            if C_QuestLog.IsComplete then
                local ok2, comp = pcall(C_QuestLog.IsComplete, questID)
                if ok2 and comp == true then
                    return "ready"
                end
            end
            return "active"
        end
    end
    return "missing"
end

-- ============================================================================
-- 任务共享资格 / 漏接判定 / 忽略列表（供任务对齐面板与防漏接提醒共用）
-- ============================================================================
ns.questShareFails = ns.questShareFails or {} -- [questID] = { kind, reason, permanent }
ns.pendingShareQuest = nil

local SHARE_FAIL_LABELS = {
    unshareable = "不可共享",
    ineligible = "卡前置",
    already_done = "对方已完成",
    onquest = "对方已接",
    busy = "对方忙碌",
    declined = "对方拒绝",
    log_full = "对方任务日志已满",
    dead = "对方已死亡",
    too_far = "距离过远",
}

local SHARE_FAIL_PERMANENT = {
    unshareable = true,
    ineligible = true,
    already_done = true,
    onquest = true,
}

-- 1.60.1 实机 GlobalStrings：不存在 ERR_QUEST_PUSH_NOT_ELIGIBLE_S；
-- “对方不满足条件”对应 ERR_QUEST_PUSH_INVALID_S（zhCN: 无法与%s共享任务）。
local SHARE_MSG_SPECS = {
    { key = "ERR_QUEST_PUSH_SUCCESS_S", kind = "success", fallback = "已与%s共享任务", fallbackEn = "Sharing quest with %s" },
    { key = "ERR_QUEST_PUSH_ACCEPTED_S", kind = "accepted", fallback = "%s接受了你的任务", fallbackEn = "%s has accepted your quest" },
    { key = "ERR_QUEST_PUSH_INVALID_S", kind = "ineligible", fallback = "无法与%s共享任务", fallbackEn = "%s is not eligible for that quest" },
    { key = "ERR_QUEST_PUSH_ALREADY_DONE_S", kind = "already_done", fallback = "%s已经完成这个任务了", fallbackEn = "%s has completed that quest" },
    { key = "ERR_QUEST_PUSH_ONQUEST_S", kind = "onquest", fallback = "%s已经有这个任务了", fallbackEn = "%s is already on that quest" },
    { key = "ERR_QUEST_PUSH_BUSY_S", kind = "busy", fallback = "%s很忙", fallbackEn = "%s is busy" },
    { key = "ERR_QUEST_PUSH_NOT_ALLOWED_S", kind = "unshareable", fallback = "无法共享该任务", fallbackEn = "That quest cannot be shared" },
    { key = "ERR_QUEST_PUSH_DECLINED_S", kind = "declined", fallback = "%s拒绝了你的任务", fallbackEn = "%s has declined your quest" },
    { key = "ERR_QUEST_PUSH_LOG_FULL_S", kind = "log_full", fallback = "%s的任务记录已满", fallbackEn = "%s's quest log is full" },
    { key = "ERR_QUEST_PUSH_DEAD_S", kind = "dead", fallback = "%s死了", fallbackEn = "%s is dead" },
    { key = "ERR_QUEST_PUSH_TIMER_EXPIRED_S", kind = "expired", fallback = "任务共享已过期", fallbackEn = "Quest sharing timer has expired" },
    { key = "ERR_QUEST_PUSH_NOT_IN_PARTY_S", kind = "not_in_party", fallback = "你不在一个小队中", fallbackEn = "You are not in a party" },
    { key = "ERR_QUEST_PUSH_TOO_FAR_S", kind = "too_far", fallback = "%s距离太远", fallbackEn = "%s is too far away" },
}

local function StripTrailingPunct(s)
    return (tostring(s or ""):gsub("[%s%.!。！]+$", ""))
end

local function MatchGlobalFormat(msg, fmt)
    if type(msg) ~= "string" or type(fmt) ~= "string" or fmt == "" then
        return false
    end
    local cleanMsg = StripTrailingPunct(msg)
    local cleanFmt = StripTrailingPunct(fmt)
    if not cleanFmt:find("%s", 1, true) then
        return cleanMsg == cleanFmt
    end
    local prefix, suffix = cleanFmt:match("^(.-)%%s(.*)$")
    if prefix == nil then
        return false
    end
    if prefix ~= "" and cleanMsg:sub(1, #prefix) ~= prefix then
        return false
    end
    if suffix ~= "" then
        if #cleanMsg < (#prefix + #suffix) then
            return false
        end
        if cleanMsg:sub(-#suffix) ~= suffix then
            return false
        end
    elseif #cleanMsg < #prefix then
        return false
    end
    return true
end

function ns.ClassifyQuestShareMessage(msg)
    if not msg or ns.IsSecret(msg) or type(msg) ~= "string" or msg == "" then
        return nil
    end
    for _, spec in ipairs(SHARE_MSG_SPECS) do
        local globalFmt = _G[spec.key]
        if type(globalFmt) == "string" and MatchGlobalFormat(msg, globalFmt) then
            return spec.kind, SHARE_FAIL_LABELS[spec.kind]
        end
        if MatchGlobalFormat(msg, spec.fallback) or MatchGlobalFormat(msg, spec.fallbackEn) then
            return spec.kind, SHARE_FAIL_LABELS[spec.kind]
        end
    end
    if msg:find("QUEST_PUSH_NOT_ELIGIBLE", 1, true) then
        return "ineligible", SHARE_FAIL_LABELS.ineligible
    end
    return nil
end

function ns:IsQuestPushable(questID)
    if not questID then
        return false
    end
    if C_QuestLog and C_QuestLog.IsPushableQuest then
        local ok, pushable = pcall(C_QuestLog.IsPushableQuest, questID)
        if ok and not ns.IsSecret(pushable) then
            return pushable == true
        end
    end
    return true
end

function ns:IsQuestIgnored(questID)
    if not questID or not self.db or type(self.db.ignoredQuests) ~= "table" then
        return false
    end
    return self.db.ignoredQuests[questID] == true or self.db.ignoredQuests[tostring(questID)] == true
end

function ns:SetQuestIgnored(questID, ignored)
    if not questID then
        return false
    end
    self.db = self.db or _G.HunterCoopDB or {}
    self.db.ignoredQuests = self.db.ignoredQuests or {}
    if ignored then
        self.db.ignoredQuests[questID] = true
        self.db.ignoredQuests[tostring(questID)] = nil
    else
        self.db.ignoredQuests[questID] = nil
        self.db.ignoredQuests[tostring(questID)] = nil
    end
    return true
end

function ns:ToggleQuestIgnored(questID)
    local nextVal = not self:IsQuestIgnored(questID)
    self:SetQuestIgnored(questID, nextVal)
    return nextVal
end

function ns:GetQuestShareFail(questID)
    if not questID then
        return nil
    end
    return self.questShareFails and self.questShareFails[questID] or nil
end

function ns:RecordQuestShareFail(questID, kind, reason)
    if not questID or not kind then
        return
    end
    self.questShareFails = self.questShareFails or {}
    self.questShareFails[questID] = {
        kind = kind,
        reason = reason or SHARE_FAIL_LABELS[kind] or kind,
        permanent = SHARE_FAIL_PERMANENT[kind] == true,
        prereqBlocked = (kind == "ineligible"),
    }
end

function ns:ClearQuestShareFail(questID)
    if self.questShareFails and questID then
        self.questShareFails[questID] = nil
    end
end

function ns:IsPartnerQuestCompleted(questID)
    if not questID then
        return false
    end
    if self.partnerTurnedInQuests and self.partnerTurnedInQuests[questID] then
        return true
    end
    local st = self.partnerQuests and self.partnerQuests[questID]
    return st == "completed"
end

function ns:IsLocalQuestCompleted(questID)
    return self:GetLocalQuestState(questID) == "completed"
end

function ns:GetQuestShareFailLabel(questID)
    local fail = self:GetQuestShareFail(questID)
    return fail and fail.reason or nil
end

function ns:ShouldSuppressMissedQuest(questID, partnerEntry)
    if not questID then
        return true
    end
    if self:IsQuestIgnored(questID) then
        return true
    end
    if self:IsLocalQuestCompleted(questID) or self:IsPartnerQuestCompleted(questID) then
        return true
    end
    local fail = self:GetQuestShareFail(questID)
    if fail and fail.permanent then
        return true
    end
    if partnerEntry and partnerEntry.pushable == false then
        return true
    end
    if C_QuestLog and C_QuestLog.IsOnQuest then
        local okOn, onQ = pcall(C_QuestLog.IsOnQuest, questID)
        if okOn and onQ == true and not self:IsQuestPushable(questID) then
            return true
        end
    end
    return false
end

function ns:ShouldAlertMissedQuest(questID)
    if not questID then
        return false
    end
    if self:GetLocalQuestState(questID) ~= "missing" then
        return false
    end
    local pe = self.partnerActiveQuests and self.partnerActiveQuests[questID] or nil
    if self:ShouldSuppressMissedQuest(questID, pe) then
        return false
    end
    return true
end

function ns:BeginPendingQuestShare(questID, title)
    self.pendingShareQuest = {
        qid = questID,
        title = title,
        at = (GetTime and GetTime()) or 0,
    }
end

function ns:HandleQuestShareSystemMessage(msg)
    local kind, reason = ns.ClassifyQuestShareMessage(msg)
    if not kind then
        return false
    end
    local pending = self.pendingShareQuest
    if kind == "success" or kind == "accepted" then
        if pending and pending.qid then
            self:ClearQuestShareFail(pending.qid)
        end
        self.pendingShareQuest = nil
        if self.RefreshQuestPanel then
            self:RefreshQuestPanel()
        end
        return true
    end
    if pending and pending.qid then
        if kind ~= "expired" and kind ~= "not_in_party" then
            self:RecordQuestShareFail(pending.qid, kind, reason)
        end
        self.pendingShareQuest = nil
        if self.RefreshQuestPanel then
            self:RefreshQuestPanel()
        end
        if self.RefreshMainPanel then
            self:RefreshMainPanel()
        end
        if _G.WowfHunterSuite and _G.WowfHunterSuite.RefreshTopTabs then
            _G.WowfHunterSuite:RefreshTopTabs()
        end
    end
    return true
end

function ns:ShareQuestByID(questID, title)
    return self:TryPushQuestToPartner(questID, title)
end

function ns:TryPushQuestToPartner(questID, title)
    if not questID then
        return false
    end
    if not self:IsQuestPushable(questID) then
        self:RecordQuestShareFail(questID, "unshareable", SHARE_FAIL_LABELS.unshareable)
        if self.RefreshQuestPanel then
            self:RefreshQuestPanel()
        end
        return false
    end
    local fail = self:GetQuestShareFail(questID)
    if fail and fail.permanent then
        return false
    end
    if not (C_QuestLog and C_QuestLog.SetSelectedQuest and QuestLogPushQuest) then
        return false
    end
    pcall(C_QuestLog.SetSelectedQuest, questID)
    self:BeginPendingQuestShare(questID, title)
    local okPush = pcall(QuestLogPushQuest)
    return okPush == true
end

function ns:IsSuiteDebugMode()
    local suite = _G.WowfHunterSuite
    return suite and suite.GetShared and suite:GetShared("debugMode", false) == true
end

-- 开启暴雪原生 3D 菱形导航（可选同步推给队友）
function ns:SetCoopWaypoint(uiMapID, x, y, label, shareToPartner, fromPeer)
    if not uiMapID or not x or not y then
        return false
    end

    local pinLink = nil
    if C_Map and C_Map.SetUserWaypoint and UiMapPoint then
        local ok, res = pcall(function()
            if C_Map.CanSetUserWaypointOnMap and not C_Map.CanSetUserWaypointOnMap(uiMapID) then
                return nil
            end
            local pt = UiMapPoint.CreateFromCoordinates(uiMapID, x / 100, y / 100)
            C_Map.SetUserWaypoint(pt)
            if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
                C_SuperTrack.SetSuperTrackedUserWaypoint(true)
            end
            return C_Map.GetUserWaypointHyperlink and C_Map.GetUserWaypointHyperlink() or nil
        end)
        if ok then
            pinLink = res
        end
    end

    local mapName = (C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(uiMapID) and C_Map.GetMapInfo(uiMapID).name) or "目标区域"
    PlaySound((SOUNDKIT and SOUNDKIT.UI_WORLDQUEST_MAP_SELECT) or 856, "Master")

    if fromPeer then
        self:Print(string.format(
            "|cff66ffbb[%s 共享导航]|r 前往 |cffffd100%s|r @ %s (%.1f, %.1f)",
            fromPeer, tostring(label), mapName, x, y
        ))
    else
        self:Print(string.format(
            "已开启 3D 导航：|cffffd100%s|r @ %s (%.1f, %.1f)%s",
            tostring(label), mapName, x, y,
            shareToPartner and " |cff66ffbb[已同步给队友]|r" or ""
        ))
    end

    if shareToPartner and not fromPeer then
        if self.SendPartnerWaypoint then
            self:SendPartnerWaypoint(uiMapID, x, y, label)
        end
        if IsInGroup() and pinLink then
            local chatType = (LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE)) and "INSTANCE_CHAT" or "PARTY"
            local sendFn = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
            if sendFn then
                pcall(sendFn, string.format("[HunterCoop] 集合前往：%s %s", tostring(label), pinLink), chatType)
            end
        end
    end
    return true
end

-- 进本战备四件套自检（弹药、装备耐久、背包空格、宠物在场）
function ns:RunDungeonPrepCheck(instanceName)
    if not self.db or not self.db.prepCheck then
        return
    end
    local warnings = {}

    -- 1. 远程弹药检查 (栏位 0 = Ammo)
    if GetInventoryItemCount then
        local ok, ammoCount = pcall(GetInventoryItemCount, "player", 0)
        if ok and type(ammoCount) == "number" and not ns.IsSecret(ammoCount) and ammoCount > 0 and ammoCount < 350 then
            warnings[#warnings + 1] = string.format("|cffff5555弹药仅剩 %d 支|r", ammoCount)
        end
    end

    -- 2. 最低装备耐久度检查
    if GetInventoryItemDurability then
        local minPct = 100
        for slot = 1, 18 do
            local ok, cur, max = pcall(GetInventoryItemDurability, slot)
            if ok and cur and max and not ns.IsSecret(cur) and not ns.IsSecret(max) and max > 0 then
                local pct = math.floor((cur / max) * 100)
                if pct < minPct then
                    minPct = pct
                end
            end
        end
        if minPct < 35 then
            warnings[#warnings + 1] = string.format("|cffff5555装备耐久仅 %d%%|r", minPct)
        end
    end

    -- 3. 背包剩余空格检查
    if C_Container and C_Container.GetContainerNumFreeSlots then
        local totalFree = 0
        for bag = 0, 4 do
            local ok, free, bagFamily = pcall(C_Container.GetContainerNumFreeSlots, bag)
            if ok and free and not ns.IsSecret(free) and (bagFamily == 0 or bagFamily == nil) then
                totalFree = totalFree + free
            end
        end
        if totalFree < 6 then
            warnings[#warnings + 1] = string.format("|cffffaa44背包仅剩 %d 格|r", totalFree)
        end
    end

    -- 4. 宠物召唤状态检查
    local _, playerClass = UnitClass("player")
    if playerClass == "HUNTER" and not UnitExists("pet") then
        warnings[#warnings + 1] = "|cffffaa44尚未召唤宠物|r"
    end

    if #warnings > 0 then
        local warnStr = table.concat(warnings, " · ")
        self:Print(string.format("进入【%s】战备提醒：%s", tostring(instanceName or "副本"), warnStr))
        if self.ShowBannerNotice then
            self:ShowBannerNotice("进本战备提醒：" .. warnStr, "warn", 7)
        end
    else
        self:Print(string.format("进入【%s】— 弹药/耐久/背包/宠物全部满状态就绪！", tostring(instanceName or "副本")))
    end
end

local function HandleSlash(msg)
    local cmd = strtrim((msg or ""):lower())
    local suite = _G.WowfHunterSuite

    if cmd == "" or cmd == "open" or cmd == "map" then
        if ns.ToggleMainPanel then
            ns:ToggleMainPanel()
        end
    elseif cmd == "tracker" or cmd == "route" then
        if ns.ToggleRouteTrackerManual then
            ns:ToggleRouteTrackerManual()
        end
    elseif cmd == "mark" or cmd == "ping" then
        if ns.TriggerQuickCoopMark then
            ns:TriggerQuickCoopMark()
        end
    elseif cmd == "go" or cmd == "quest" then
        ns:NavigateToMissedQuest()
    elseif cmd == "prep" then
        ns:RunDungeonPrepCheck("手动自检")
    elseif cmd == "reset" then
        ns:ResetHudPositions()
        ns:Print("所有协同浮窗位置已重置。")
    elseif cmd == "settings" or cmd == "config" then
        if suite and suite.SwitchTab then
            suite:SwitchTab("settings", "coop")
        end
    elseif cmd == "debug" then
        if suite and suite.SetDebugMode then
            suite:SetDebugMode(not suite:GetShared("debugMode", false))
        end
    elseif cmd == "test" then
        if ns.RunCoopDemoTest then
            ns:RunCoopDemoTest()
        end
    else
        ns:Print("指令：|cffffd100/hc|r 打开副本导游 | |cffffd100/hc route|r 侧边路牌 | |cffffd100/hc mark|r 一键标怪 | |cffffd100/hc go|r 导航漏接任务 | |cffffd100/hc settings|r 设置页 | |cffffd100/wh|r 统一双猎面板")
    end
end

SLASH_HUNTERCOOP1 = "/hc"
SLASH_HUNTERCOOP2 = "/huntercoop"
SlashCmdList["HUNTERCOOP"] = HandleSlash

function ns:SanitizeKnownQuestDungeonFlags(db)
    db = db or self.db
    if type(db) ~= "table" or type(db.knownQuests) ~= "table" then
        return
    end
    for _, charCache in pairs(db.knownQuests) do
        if type(charCache) == "table" then
            for qid, meta in pairs(charCache) do
                if type(meta) == "table" then
                    local numQid = tonumber(qid)
                    local liveDungeon, liveElite = nil, nil
                    if numQid then
                        liveDungeon, liveElite = ns.ReadQuestTagFlags(numQid)
                    end
                    local mapped = numQid and self.DUNGEON_QUEST_MAP and self.DUNGEON_QUEST_MAP[numQid] ~= nil
                    local zoneDungeon = false
                    if type(meta.zone) == "string" and not ns.IsSecret(meta.zone) and self.DUNGEONS then
                        for _, d in ipairs(self.DUNGEONS) do
                            if meta.zone == d.name then
                                zoneDungeon = true
                                break
                            end
                        end
                    end
                    if liveDungeon == true or mapped or zoneDungeon then
                        meta.isDungeon = true
                    elseif liveDungeon == false then
                        meta.isDungeon = false
                    else
                        meta.isDungeon = (meta.isDungeon == true)
                    end
                    if meta.isDungeon then
                        meta.isElite = false
                    elseif liveElite == true then
                        meta.isElite = true
                    elseif liveElite == false then
                        meta.isElite = false
                    else
                        meta.isElite = (meta.isElite == true)
                    end
                end
            end
        end
    end
end

function ns.SanitizeCoopDB(db)
    if not db then
        return
    end
    if type(db.ignoredQuests) ~= "table" then
        db.ignoredQuests = {}
    end
    ns:SanitizeKnownQuestDungeonFlags(db)
    if type(db.clearRecords) ~= "table" then
        return
    end
    for i = #db.clearRecords, 1, -1 do
        local r = db.clearRecords[i]
        local b = type(r) == "table" and tostring(r.boss or "") or ""
        if b == "" or b:find("预览", 1, true) or b:find("模拟", 1, true) then
            table.remove(db.clearRecords, i)
        end
    end
end

local coreFrame = CreateFrame("Frame")
coreFrame:RegisterEvent("ADDON_LOADED")
coreFrame:RegisterEvent("PLAYER_LOGIN")
coreFrame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and arg1 == addonName then
        _G.HunterCoopDB = _G.HunterCoopDB or {}
        ApplyDefaults(_G.HunterCoopDB, DEFAULTS)
        ns.SanitizeCoopDB(_G.HunterCoopDB)
        ns.db = _G.HunterCoopDB
        if ns.InitDataIndices then
            ns:InitDataIndices()
        end
        ns:SanitizeKnownQuestDungeonFlags(_G.HunterCoopDB)
    elseif event == "PLAYER_LOGIN" then
        local suite = _G.WowfHunterSuite
        if suite then
            suite.ToggleCoopPanel = function(nav)
                if ns.ToggleMainPanel then ns:ToggleMainPanel(nav) end
            end
            if suite.SyncSharedDefaults then suite:SyncSharedDefaults() end
            if suite.InitUnifiedMinimapButton then suite:InitUnifiedMinimapButton() end
            if suite.AnnounceReadyOnce then suite:AnnounceReadyOnce() end
        end

        if ns.InitQuestCanvas then
            ns:InitQuestCanvas()
        end
        if ns.InitCoopCanvas then
            ns:InitCoopCanvas()
        end
        if ns.InitLootCompare then
            ns:InitLootCompare()
        end
        if ns.InitRouteTracker then
            ns:InitRouteTracker()
        end
        if ns.InitNameplateBadges then
            ns:InitNameplateBadges()
        end
        if ns.InitTacticalHUD then
            ns:InitTacticalHUD()
        end
        if ns.SendFullCoopSync then
            C_Timer.After(2.0, function()
                ns:SendFullCoopSync()
            end)
        end
        C_Timer.After(4.0, function()
            ns._questLogReady = true
        end)
    end
end)
