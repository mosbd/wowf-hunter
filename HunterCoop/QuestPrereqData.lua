local _, ns = ...

-- ============================================================================
-- [契约] 任务前置提示（只读、零依赖）
-- ns.QUEST_PREREQ_HINTS[questID] = {
--   prereqId, prereqTitle, giverNpc, zone, coords = { mapID, x, y }
-- }
-- 仅收录 CoopData.lua 已核实的副本任务链 / 前置说明；禁止编造 questID 或 NPC 坐标。
-- 若客户端日后安装 Questie，GetQuestPrereqInfo 可只读查询 _G.QuestieDB，失败则回退内置表。
-- ============================================================================

ns.QUEST_PREREQ_HINTS = ns.QUEST_PREREQ_HINTS or {}

local function CopyHint(src)
    if type(src) ~= "table" then
        return nil
    end
    local coords = nil
    if type(src.coords) == "table" then
        coords = { mapID = src.coords.mapID, x = src.coords.x, y = src.coords.y }
    end
    return {
        prereqTitle = src.prereqTitle,
        prereqId = src.prereqId,
        giverNpc = src.giverNpc,
        zone = src.zone,
        coords = coords,
    }
end

local function RememberHint(qid, hint)
    if not qid or type(hint) ~= "table" then
        return
    end
    ns.QUEST_PREREQ_HINTS[qid] = hint
end

local function LookupDungeonQuest(qid)
    if not qid or not ns.DUNGEONS then
        return nil, nil
    end
    for _, d in ipairs(ns.DUNGEONS) do
        for _, q in ipairs(d.quests or {}) do
            if q.id == qid then
                return q, d
            end
        end
    end
    return nil, nil
end

function ns:RebuildQuestPrereqHints()
    wipe(self.QUEST_PREREQ_HINTS)
    if not self.DUNGEONS then
        return
    end
    for _, d in ipairs(self.DUNGEONS) do
        for _, q in ipairs(d.quests or {}) do
            if q.id and type(q.preChain) == "table" and #q.preChain > 0 then
                local preId = q.preChain[#q.preChain]
                local preQuest = LookupDungeonQuest(preId)
                RememberHint(q.id, {
                    prereqId = preId,
                    prereqTitle = preQuest and preQuest.name or nil,
                    giverNpc = q.giver,
                    zone = d.name,
                    coords = (q.mapID and q.x and q.y) and { mapID = q.mapID, x = q.x, y = q.y } or nil,
                })
            end
        end
    end
    -- CoopData 哀嚎洞穴《智慧饮料》提示已写明需先完成《迅猛龙角(865)》
    local drink, drinkDungeon = LookupDungeonQuest(1491)
    if drink then
        RememberHint(1491, {
            prereqId = 865,
            prereqTitle = "迅猛龙角",
            giverNpc = drink.giver,
            zone = drinkDungeon and drinkDungeon.name or "哀嚎洞穴",
            coords = (drink.mapID and drink.x and drink.y) and { mapID = drink.mapID, x = drink.x, y = drink.y } or nil,
        })
    end
end

local function ReadQuestieField(entry, keys)
    if type(entry) ~= "table" then
        return nil
    end
    for i = 1, #keys do
        local v = entry[keys[i]]
        if v ~= nil and not ns.IsSecret(v) then
            return v
        end
    end
    return nil
end

local function TryQuestiePrereq(qid)
    local db = _G.QuestieDB
    if type(db) ~= "table" or not qid then
        return nil
    end
    local entry = nil
    if type(db.GetQuest) == "function" then
        local ok, res = pcall(db.GetQuest, db, qid)
        if ok and type(res) == "table" and not ns.IsSecret(res) then
            entry = res
        end
    end
    if not entry and type(db.QueryQuest) == "function" then
        local ok, res = pcall(db.QueryQuest, db, qid)
        if ok and type(res) == "table" and not ns.IsSecret(res) then
            entry = res
        end
    end
    if not entry then
        return nil
    end
    local pre = ReadQuestieField(entry, { "preQuestSingle", "preQuestGroup", "requiredQuests", "prerequisites" })
    local preId = nil
    if type(pre) == "number" then
        preId = pre
    elseif type(pre) == "table" then
        preId = tonumber(pre[1] or pre.id)
    end
    if not preId then
        return nil
    end
    local preTitle = nil
    if type(db.GetQuest) == "function" then
        local ok, preEntry = pcall(db.GetQuest, db, preId)
        if ok and type(preEntry) == "table" then
            preTitle = ReadQuestieField(preEntry, { "name", "title" })
        end
    end
    return {
        prereqId = preId,
        prereqTitle = (type(preTitle) == "string" and preTitle ~= "") and preTitle or nil,
        giverNpc = nil,
        zone = nil,
        coords = nil,
    }
end

function ns:GetQuestPrereqInfo(qid)
    qid = tonumber(qid)
    if not qid then
        return nil
    end
    if not self.QUEST_PREREQ_HINTS[qid] and self.DUNGEONS then
        self:RebuildQuestPrereqHints()
    end
    local builtIn = CopyHint(self.QUEST_PREREQ_HINTS[qid])
    if builtIn then
        return builtIn
    end
    return TryQuestiePrereq(qid)
end

local function CollectActiveList(fromPartner, analysis)
    local list = {}
    if fromPartner then
        for qid, pe in pairs(ns.partnerActiveQuests or {}) do
            list[#list + 1] = {
                qid = tonumber(qid) or (pe and pe.id),
                title = pe and pe.title,
                zone = pe and pe.zone,
            }
        end
        return list
    end
    if analysis and analysis.allItems then
        for _, item in ipairs(analysis.allItems) do
            if item.myEntry then
                list[#list + 1] = {
                    qid = item.qid,
                    title = item.title,
                    zone = item.zone,
                }
            end
        end
        return list
    end
    if ns.ScanActiveQuestLogEntries then
        for _, e in ipairs(ns:ScanActiveQuestLogEntries() or {}) do
            list[#list + 1] = { qid = e.id, title = e.title, zone = e.zone }
        end
    end
    return list
end

local function ZoneEquals(a, b)
    if not a or not b or a == "" or b == "" then
        return false
    end
    return a == b
        or a:find(b, 1, true) ~= nil
        or b:find(a, 1, true) ~= nil
end

function ns:FindSuspectedPrereqQuests(item, analysis)
    local out = {}
    if type(item) ~= "table" or not item.qid then
        return out
    end
    local meHas = item.myEntry ~= nil
    local peHas = item.pEntry ~= nil
    if meHas == peHas then
        return out
    end

    local others = CollectActiveList(meHas, analysis)
    local seen = {}
    local function consider(other, rank)
        if not other or not other.qid or other.qid == item.qid or seen[other.qid] then
            return
        end
        seen[other.qid] = true
        out[#out + 1] = {
            qid = other.qid,
            title = other.title or ("任务#" .. tostring(other.qid)),
            zone = other.zone,
            rank = rank,
        }
    end

    for _, other in ipairs(others) do
        if other.title and item.title and other.title == item.title and other.qid ~= item.qid then
            consider(other, 1)
        end
    end
    for _, other in ipairs(others) do
        if ZoneEquals(other.zone, item.zone) then
            local completed = false
            if meHas then
                completed = ns.IsLocalQuestCompleted and ns:IsLocalQuestCompleted(other.qid) or false
            else
                completed = ns.IsPartnerQuestCompleted and ns:IsPartnerQuestCompleted(other.qid) or false
            end
            if completed then
                consider(other, 2)
            end
        end
    end

    table.sort(out, function(a, b)
        if a.rank ~= b.rank then
            return a.rank < b.rank
        end
        return (a.qid or 0) < (b.qid or 0)
    end)
    while #out > 3 do
        table.remove(out)
    end
    return out
end

function ns:FormatSuspectedPrereqLine(candidates)
    local top = candidates and candidates[1]
    if not top then
        return nil
    end
    return string.format("疑似前置: 《%s》(#%s)", tostring(top.title or "任务"), tostring(top.qid or "?"))
end
