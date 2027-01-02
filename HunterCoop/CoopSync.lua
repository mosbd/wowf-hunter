local _, ns = ...

-- ============================================================================
-- [协议契约] HunterCoop 双机插件信道同步协议 (Prefix: "HunterCoop")
-- 帧格式: "<PROTO_VER>\t<MSG_TYPE>\t<PAYLOAD>"
-- 硬限制:
--   1) 单包上限 255 字节（QLOG_DAT / QSYNC_DAT 分片正文目标 <=215 字节，且 PROTO_VER+TAB+MSG+TAB+seqPrefix+payload 必须 <=255；
--      其余可变列表分片仍控制在 <=190 字节；变长字段由 FitValue / TruncateUtf8 按 UTF-8 字符边界截断）；
--   2) 客户端全局令牌桶突发上限 10 包、每秒恢复 1 包：战斗实时包走高优直发通道，状态批量包走
--      0.22s/包节流后台队列 + 同类快照覆盖(Supersede) + AddonMessageThrottle(3) 退避重试。
--      全量握手优先排队 QLOG_SNAP，再发 GEAR，让任务对齐先吃到突发额度。
--   3) QLOG / QSYNC 暂存表按空闲超时回收：每收到匹配 DAT 刷新 lastAt；连续 10 秒无分片，或从 BGN 起满 45 秒，才丢弃并 QASK。
--      对端 QASK 到达时，若本机 bulkQueue 仍在排空 QLOG_SNAP / QSYNC，不得清队列重开快照。QASK 自愈冷却 12 秒。
-- 报文表:
--   HELLO / ACK       : "<addonVer>;<role>"                  握手与职责同步
--   QASK              : ""                                   请求对端重传完整任务快照(丢包自愈/手动对账)
--   GEAR / GEAR_ADD   : "<slot>:<score>:<dps>,..."           全身槽位猎人属性评分摘要分片
--   QSYNC_BGN/DAT/END : "<seq>;<total>" / "<seq>;<id>:<C|R|A|M>,..." 收录副本/挑战任务原子事务同步
--   QLOG_BGN/DAT/END  : "<seq>;<total>" / "<seq>;<qid>^<prog>^<zone>^<title>^<P|N>|..." 全量任务日志三段原子事务
--                      第5段 P=可共享 / N=不可共享（C_QuestLog.IsPushableQuest）；旧端缺省该段时按可共享兼容
--   QLOG_UPD / DEL    : "<qid>^<prog>^<zone>^<title>^<P|N>|..." / "<qid>,..." 日常任务进度单包增量更新/移除
--   QHINT / QHINT_ADD : "<qid>^<hint>|..."  同名多阶段任务的第一条目标短词（TruncateUtf8 <=24 字节）；旧端忽略未知报文
--                      仅发送本机标题重复、或与 ns.partnerActiveQuests 标题撞车的任务短词；独有标题不占令牌桶
--                      首包 QHINT 整表替换，超长时后续 QHINT_ADD 追加；空 QHINT 表示当前没有目标短词
--   QDONE / QDONE_ADD : "<qid>,..."  回告：对端当前已接任务中，我已 IsQuestFlaggedCompleted 的任意 questID
--                      首包 QDONE 整表替换，超长时后续 QDONE_ADD 追加；空 QDONE 表示我对对端当前任务均未交过
--   QNEW              : "<qid>;<mapID>;<x>;<y>;<title>"      新接任务广播(接收端延迟2.5s判定防漏接)
--   QREQ              : "<qid>^<title>"                      请求队友共享其已接、我尚未接的可共享任务（插件信道，不发小队公开喊话）
--   PETHP             : "<hasPet>;<isDead>;<pct>"            宠物实时存活与血量百分比(节流覆盖发送)
--   FD / TRAP / CTRL  : 假死卸仇 / 陷阱倒计时 / 蛛网震荡控场联动(高优即时通道)
--   WP / STEP / MPING / ALERT : 3D路标 / 副本步骤推进 / 副本地图Alt打点 / 猎豹与救宠急报(高优即时通道)
-- ============================================================================

local PREFIX = "HunterCoop"
local PROTO_VER = "1"
local ADDON_VER = "0.6.1" -- 必须与 HunterCoop.toc 的 Version 一致（validate.py 强制）
local MAX_ADDON_MESSAGE_BYTES = 255

local DUO_PARTNERS = {
    ["郝漂亮"] = "郝无聊",
    ["郝无聊"] = "郝漂亮",
}

local function TruncateUtf8(text, maxBytes)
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

local function FitValue(msgType, prefix, value)
    local overhead = #PROTO_VER + 2 + #msgType + #prefix
    return TruncateUtf8(value, math.max(0, MAX_ADDON_MESSAGE_BYTES - overhead))
end

local function IsAddonSendSuccess(sent)
    if sent == nil then
        return true
    end
    if sent == true or sent == false then
        return sent
    end
    local resultEnum = Enum and Enum.SendAddonMessageResult
    if resultEnum and resultEnum.Success ~= nil then
        return sent == resultEnum.Success
    end
    return sent == 0
end
ns.IsAddonSendSuccess = IsAddonSendSuccess

ns.partnerName = nil
ns.partnerRole = nil
ns.partnerVer = nil
ns.partnerQuests = {}       -- [questID] = "completed" | "ready" | "active" | "missing"
ns.partnerActiveQuests = {} -- [questID] = { id, title, prog, zone, hint }
ns.partnerTurnedInQuests = {} -- [questID] = true  队友已交、且出现在我当前任务日志中的任意 questID
ns.partnerQuestHints = {} -- [questID] = hint  队友任务第一条目标短词（QHINT）
ns.lastPartnerQuestSyncAt = nil
ns.partnerTrapEnd = 0
ns.myTrapEnd = 0
ns.myTrapName = "陷阱"
ns.partnerTrapName = "陷阱"
ns.myControlName = nil
ns.myControlEnd = 0
ns.partnerControlName = nil
ns.partnerControlEnd = 0
ns.myFeignEnd = 0
ns.partnerFeignEnd = 0
ns.partnerPetPct = nil
ns.partnerPetDead = false
ns.partnerHasPet = nil
ns.lastMissedQuest = nil

-- 战斗统计（每次 Boss 战真实计数，零脑补）
ns.encounterStats = {
    active = false,
    name = nil,
    startTime = 0,
    myTraps = 0,
    partnerTraps = 0,
    myInterrupts = 0,
    partnerInterrupts = 0,
    myControls = 0,
    partnerControls = 0,
    petSaves = 0,
    petDeaths = 0,
    petWasDead = false,
}

if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
    C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
end

local function GetCommChannel()
    if LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then
        return "INSTANCE_CHAT"
    elseif IsInRaid() then
        return "RAID"
    elseif IsInGroup() then
        return "PARTY"
    end
    return nil
end

-- ============================================================================
-- 双优先级可靠发送队列（隔离战斗高优信号，规避 10 包突发令牌桶静默丢包）
-- ============================================================================
local highQueue = {}
local bulkQueue = {}
local pumpScheduled = false

local function DispatchRawPacket(pkt, ch)
    if #pkt > MAX_ADDON_MESSAGE_BYTES then
        return false, nil
    end
    local ok, sent = pcall(C_ChatInfo.SendAddonMessage, PREFIX, pkt, ch)
    return ok and IsAddonSendSuccess(sent), sent
end

local function TryRawSend(pkt)
    if not (C_ChatInfo and C_ChatInfo.SendAddonMessage) then
        return "drop"
    end
    local ch = GetCommChannel()
    if not ch or #pkt > MAX_ADDON_MESSAGE_BYTES then
        return "drop"
    end
    local delivered, sent = DispatchRawPacket(pkt, ch)
    if delivered then
        return "ok"
    end
    -- 16001(12.x): Enum.SendAddonMessageResult.AddonMessageThrottle=3, ChannelThrottle=8
    local resultEnum = Enum and Enum.SendAddonMessageResult
    local throttleCode = (resultEnum and resultEnum.AddonMessageThrottle) or 3
    local chThrottleCode = (resultEnum and resultEnum.ChannelThrottle) or 8
    if sent == throttleCode or sent == chThrottleCode or sent == false then
        return "throttle"
    end
    return "drop"
end

local function ClearBulkByTags(tagA, tagB)
    for i = #bulkQueue, 1, -1 do
        local t = bulkQueue[i].tag
        if t == tagA or (tagB and t == tagB) then
            table.remove(bulkQueue, i)
        end
    end
end

local function HasBulkTag(tag)
    for i = 1, #bulkQueue do
        if bulkQueue[i].tag == tag then
            return true
        end
    end
    return false
end

local NotifyQuestViewsChanged
local PumpSendQueue
local function SchedulePump(delaySec)
    if pumpScheduled then
        return
    end
    pumpScheduled = true
    C_Timer.After(delaySec or 0.22, function()
        pumpScheduled = false
        PumpSendQueue()
    end)
end

PumpSendQueue = function()
    if not IsInGroup() then
        wipe(highQueue)
        wipe(bulkQueue)
        return
    end
    local q = (#highQueue > 0) and highQueue or ((#bulkQueue > 0) and bulkQueue or nil)
    if not q then
        return
    end
    local head = q[1]
    local status = TryRawSend(head.pkt)
    if status == "throttle" then
        SchedulePump(0.95)
        return
    end
    local poppedTag = head.tag
    table.remove(q, 1)
    if poppedTag == "QLOG_SNAP" and not HasBulkTag("QLOG_SNAP") then
        NotifyQuestViewsChanged()
    end
    if #highQueue > 0 then
        SchedulePump(0.08)
    elseif #bulkQueue > 0 then
        SchedulePump(0.22)
    end
end

local function SendUrgent(msgType, payload)
    local ch = GetCommChannel()
    if not ch then
        return false
    end
    local pkt = PROTO_VER .. "\t" .. msgType .. "\t" .. tostring(payload or "")
    if #pkt > MAX_ADDON_MESSAGE_BYTES then
        return false
    end
    if #highQueue == 0 then
        local st = TryRawSend(pkt)
        if st == "ok" then
            return true
        elseif st == "drop" then
            return false
        end
    end
    highQueue[#highQueue + 1] = { pkt = pkt }
    SchedulePump(0.55)
    return true
end

local function EnqueueBulk(tag, msgType, payload)
    if not GetCommChannel() then
        return false
    end
    local pkt = PROTO_VER .. "\t" .. msgType .. "\t" .. tostring(payload or "")
    if #pkt > MAX_ADDON_MESSAGE_BYTES then
        return false
    end
    bulkQueue[#bulkQueue + 1] = { tag = tag, pkt = pkt }
    SchedulePump(0.05)
    return true
end

local STATE_TO_CODE = { completed = "C", ready = "R", active = "A", missing = "M" }
local CODE_TO_STATE = { C = "completed", R = "ready", A = "active", M = "missing" }

local PROG_TO_CODE = { ["进行中"] = "A", ["可交!"] = "R", ["已达成"] = "D" }
local CODE_TO_PROG = { A = "进行中", R = "可交!", D = "已达成" }

local function EncodeProg(prog)
    local s = tostring(prog or "进行中"):gsub("[\t\r\n|^]", " ")
    return PROG_TO_CODE[s] or s
end

local function DecodeProg(code)
    if not code or code == "" then
        return "进行中"
    end
    return CODE_TO_PROG[code] or code
end

local function FormatQlogToken(e)
    local cleanZone = TruncateUtf8(tostring(e.zone or "任务"):gsub("[\t\r\n|^]", " "), 48)
    local cleanTitle = TruncateUtf8(tostring(e.title or "任务"):gsub("[\t\r\n|^]", " "), 96)
    local progCode = TruncateUtf8(EncodeProg(e.prog), 24)
    local pushFlag = (e.pushable == false) and "N" or "P"
    local token = string.format("%d^%s^%s^%s^%s", e.id, progCode, cleanZone, cleanTitle, pushFlag)
    token = TruncateUtf8(token, 180)
    return token
end

NotifyQuestViewsChanged = function()
    if ns.RefreshMainPanel then ns:RefreshMainPanel() end
    if ns.RefreshQuestPanel then ns:RefreshQuestPanel() end
    if _G.WowfHunterSuite and _G.WowfHunterSuite.RefreshTopTabs then
        _G.WowfHunterSuite:RefreshTopTabs()
    end
end

-- ============================================================================
-- 任务摘要与活跃任务日志的事务发送、单包增量 Diff 与自愈状态机
-- ============================================================================
local myQsyncSeq = 0
local myQlogSeq = 0
local hasSentFullQlog = false
local lastSentTrackedSig = nil
local lastSentActiveMap = {} -- [qid] = { prog, zone, title, pushable, hint }
local lastSentTurnedInSig = nil
local lastSentHintSig = nil
local qsyncStaging = {}      -- [sender] = { seq, total, map, count, startedAt, lastAt }
local qlogStaging = {}       -- [sender] = { seq, total, map, count, startedAt, lastAt }
local STAGING_POLL_SEC = 4.0
local STAGING_IDLE_SEC = 10.0
local STAGING_MAX_SEC = 45.0
local QASK_COOLDOWN_SEC = 12.0
local BULK_CHUNK_PAYLOAD_BYTES = 215

local lastHelloSentAt = 0
local lastQaskSentAt = 0
local lastQaskHandledAt = 0
local lastManualSyncAt = 0
local selfHealPending = false

local function IsShortNameInGroup(shortName, strictMatchOnly)
    if not shortName or not IsInGroup() then
        return false
    end
    local prefix = IsInRaid() and "raid" or "party"
    local maxN = IsInRaid() and 40 or 4
    local hasUnresolved = false
    for i = 1, maxN do
        local u = prefix .. i
        if UnitExists(u) then
            local rawName = UnitName(u)
            if ns.IsUnknownName(rawName) then
                hasUnresolved = true
            else
                local uShort = ns.ShortPlayerName(rawName)
                if uShort and uShort == shortName then
                    return true
                end
            end
        end
    end
    if not strictMatchOnly and hasUnresolved then
        return true
    end
    return false
end

local function ResolvePartnerSender(shortSender)
    local myShort = ns.ShortPlayerName(UnitName("player") or "")
    local preferred = myShort and DUO_PARTNERS[myShort] or nil
    if preferred then
        if shortSender == preferred then
            ns.partnerName = shortSender
            return true
        end
        if ns.partnerName == preferred and IsShortNameInGroup(preferred, false) then
            return false
        end
    end
    if not ns.partnerName or ns.partnerName == shortSender or not IsShortNameInGroup(ns.partnerName, false) then
        ns.partnerName = shortSender
        return true
    end
    return false
end

local function ResetPartnerSyncState()
    ns.partnerName = nil
    ns.lastPartnerQuestSyncAt = nil
    hasSentFullQlog = false
    lastSentTrackedSig = nil
    wipe(lastSentActiveMap)
    wipe(qsyncStaging)
    wipe(qlogStaging)
    wipe(highQueue)
    wipe(bulkQueue)
    wipe(ns.partnerQuests)
    wipe(ns.partnerActiveQuests)
    wipe(ns.partnerTurnedInQuests)
    wipe(ns.partnerQuestHints)
    lastSentTurnedInSig = nil
    lastSentHintSig = nil
    ns.partnerPetPct = nil
    ns.partnerHasPet = nil
    if ns.partnerGearScores then wipe(ns.partnerGearScores) end
end

local function ScheduleSelfHealAsk()
    if selfHealPending or not IsInGroup() then
        return
    end
    local now = GetTime()
    if (now - lastQaskSentAt) < QASK_COOLDOWN_SEC then
        return
    end
    selfHealPending = true
    C_Timer.After(2.0, function()
        selfHealPending = false
        if not IsInGroup() then
            return
        end
        local t = GetTime()
        if (t - lastQaskSentAt) >= QASK_COOLDOWN_SEC then
            lastQaskSentAt = t
            ClearBulkByTags("QASK")
            EnqueueBulk("QASK", "QASK", "")
        end
    end)
end

local function MaxBulkChunkBytes(msgType, seqPrefix)
    local overhead = #PROTO_VER + 2 + #msgType + #(seqPrefix or "")
    local room = MAX_ADDON_MESSAGE_BYTES - overhead
    if room < 1 then
        return 1
    end
    if room < BULK_CHUNK_PAYLOAD_BYTES then
        return room
    end
    return BULK_CHUNK_PAYLOAD_BYTES
end

local function ScheduleStagingWatch(stagingTable, shortSender, seq, isPrimaryPartner)
    C_Timer.After(STAGING_POLL_SEC, function()
        local cur = stagingTable[shortSender]
        if not cur or cur.seq ~= seq then
            return
        end
        local now = GetTime()
        local lastAt = cur.lastAt or cur.startedAt or now
        local startedAt = cur.startedAt or now
        if (now - lastAt) >= STAGING_IDLE_SEC or (now - startedAt) >= STAGING_MAX_SEC then
            stagingTable[shortSender] = nil
            if isPrimaryPartner then
                ScheduleSelfHealAsk()
            end
            if stagingTable == qlogStaging then
                NotifyQuestViewsChanged()
            end
        else
            ScheduleStagingWatch(stagingTable, shortSender, seq, isPrimaryPartner)
        end
    end)
end

function ns:SendQuestDigestChunks(forceFull)
    if not IsInGroup() then
        return
    end
    local tokens = {}
    for _, qid in ipairs(self:GetTrackedQuestIDs()) do
        local st = self:GetLocalQuestState(qid)
        if st ~= "missing" then
            tokens[#tokens + 1] = tostring(qid) .. ":" .. (STATE_TO_CODE[st] or "A")
        end
    end
    local sig = table.concat(tokens, ",")
    if not forceFull and sig == lastSentTrackedSig then
        return
    end
    lastSentTrackedSig = sig

    myQsyncSeq = myQsyncSeq + 1
    local seq = myQsyncSeq
    local total = #tokens
    local seqPrefix = tostring(seq) .. ";"

    ClearBulkByTags("QSYNC")
    EnqueueBulk("QSYNC", "QSYNC_BGN", seqPrefix .. tostring(total))

    local parts = {}
    local curLen = 0
    local chunkLimit = MaxBulkChunkBytes("QSYNC_DAT", seqPrefix)
    for _, tok in ipairs(tokens) do
        if curLen + #tok + 1 > chunkLimit and #parts > 0 then
            EnqueueBulk("QSYNC", "QSYNC_DAT", seqPrefix .. table.concat(parts, ","))
            wipe(parts)
            curLen = 0
        end
        parts[#parts + 1] = tok
        curLen = curLen + #tok + 1
    end
    if #parts > 0 then
        EnqueueBulk("QSYNC", "QSYNC_DAT", seqPrefix .. table.concat(parts, ","))
    end
    EnqueueBulk("QSYNC", "QSYNC_END", seqPrefix .. tostring(total))
end

function ns:SendDungeonMapPing(dungeonKey, floorIdx, xPct, yPct)
    if not IsInGroup() then
        return false
    end
    return SendUrgent("MPING", string.format("%s;%d;%.1f;%.1f", tostring(dungeonKey), floorIdx or 1, xPct or 50, yPct or 50))
end

function ns:SendGearSync()
    if not IsInGroup() or not self.SerializeMyGearDigest then
        return
    end
    local digest = self:SerializeMyGearDigest()
    ClearBulkByTags("GEAR")
    if #digest <= 190 then
        EnqueueBulk("GEAR", "GEAR", digest)
        return
    end
    local batch = {}
    local curLen = 0
    local firstSent = false
    for tok in digest:gmatch("([^,]+)") do
        if curLen + #tok + 1 > 185 and #batch > 0 then
            EnqueueBulk("GEAR", firstSent and "GEAR_ADD" or "GEAR", table.concat(batch, ","))
            firstSent = true
            wipe(batch)
            curLen = 0
        end
        batch[#batch + 1] = tok
        curLen = curLen + #tok + 1
    end
    if #batch > 0 then
        EnqueueBulk("GEAR", firstSent and "GEAR_ADD" or "GEAR", table.concat(batch, ","))
    end
end

function ns:SendActiveQuestLogSync(forceFull)
    if not IsInGroup() or not self.ScanActiveQuestLogEntries then
        return
    end
    local entries = self:ScanActiveQuestLogEntries()
    -- 冷启动未就绪且扫出 0 条时暂缓发送空快照，等待 QUEST_LOG_UPDATE 就绪后再发真实快照
    if #entries == 0 and not self._questLogReady then
        return
    end

    if not forceFull and hasSentFullQlog then
        local curMap = {}
        local changed = {}
        local removed = {}

        for _, e in ipairs(entries) do
            curMap[e.id] = e
            local prev = lastSentActiveMap[e.id]
            if not prev or prev.prog ~= e.prog or prev.title ~= e.title or prev.zone ~= e.zone or prev.pushable ~= e.pushable or prev.hint ~= e.hint then
                changed[#changed + 1] = e
            end
        end
        for oldQid, _ in pairs(lastSentActiveMap) do
            if not curMap[oldQid] then
                removed[#removed + 1] = tostring(oldQid)
            end
        end

        if #changed == 0 and #removed == 0 then
            self:SendQuestHintSync(false)
            return
        end

        if #changed <= 4 and #removed <= 15 then
            wipe(lastSentActiveMap)
            for qid, e in pairs(curMap) do
                lastSentActiveMap[qid] = { prog = e.prog, title = e.title, zone = e.zone, pushable = e.pushable, hint = e.hint }
            end
            if #removed > 0 then
                EnqueueBulk("QLOG_DELTA", "QLOG_DEL", table.concat(removed, ","))
            end
            if #changed > 0 then
                local batch = {}
                local curLen = 0
                for _, e in ipairs(changed) do
                    local token = FormatQlogToken(e)
                    if curLen + #token + 1 > 185 and #batch > 0 then
                        EnqueueBulk("QLOG_DELTA", "QLOG_UPD", table.concat(batch, "|"))
                        wipe(batch)
                        curLen = 0
                    end
                    batch[#batch + 1] = token
                    curLen = curLen + #token + 1
                end
                if #batch > 0 then
                    EnqueueBulk("QLOG_DELTA", "QLOG_UPD", table.concat(batch, "|"))
                end
            end
            self:SendQuestHintSync(false)
            return
        end
    end

    -- 全量三段式原子事务：同类覆盖未发出的旧快照与增量包
    hasSentFullQlog = true
    wipe(lastSentActiveMap)
    for _, e in ipairs(entries) do
        lastSentActiveMap[e.id] = { prog = e.prog, title = e.title, zone = e.zone, pushable = e.pushable, hint = e.hint }
    end

    myQlogSeq = myQlogSeq + 1
    local seq = myQlogSeq
    local total = #entries
    local seqPrefix = tostring(seq) .. ";"

    ClearBulkByTags("QLOG_SNAP", "QLOG_DELTA")
    EnqueueBulk("QLOG_SNAP", "QLOG_BGN", seqPrefix .. tostring(total))

    local batch = {}
    local curLen = 0
    local chunkLimit = MaxBulkChunkBytes("QLOG_DAT", seqPrefix)
    for _, e in ipairs(entries) do
        local token = FormatQlogToken(e)
        if curLen + #token + 1 > chunkLimit and #batch > 0 then
            EnqueueBulk("QLOG_SNAP", "QLOG_DAT", seqPrefix .. table.concat(batch, "|"))
            wipe(batch)
            curLen = 0
        end
        batch[#batch + 1] = token
        curLen = curLen + #token + 1
    end
    if #batch > 0 then
        EnqueueBulk("QLOG_SNAP", "QLOG_DAT", seqPrefix .. table.concat(batch, "|"))
    end
    EnqueueBulk("QLOG_SNAP", "QLOG_END", seqPrefix .. tostring(total))
    NotifyQuestViewsChanged()
    self:SendQuestHintSync(true)
end

local function ApplyPartnerQuestHints()
    for qid, entry in pairs(ns.partnerActiveQuests or {}) do
        if type(entry) == "table" then
            entry.hint = ns.partnerQuestHints[qid] or entry.hint
        end
    end
end

function ns:SendQuestHintSync(force)
    if not IsInGroup() or not self.ScanActiveQuestLogEntries then
        return
    end
    local entries = self:ScanActiveQuestLogEntries()
    local titleCounts = {}
    for _, e in ipairs(entries) do
        local title = tostring(e.title or "")
        if title ~= "" then
            titleCounts[title] = (titleCounts[title] or 0) + 1
        end
    end
    local partnerTitles = {}
    for _, pe in pairs(self.partnerActiveQuests or {}) do
        if type(pe) == "table" and pe.title and pe.title ~= "" then
            partnerTitles[tostring(pe.title)] = true
        end
    end
    local tokens = {}
    for _, e in ipairs(entries) do
        local hint = TruncateUtf8(tostring(e.hint or ""):gsub("[\t\r\n|^]", " "), 24)
        local title = tostring(e.title or "")
        local collides = (titleCounts[title] or 0) > 1 or partnerTitles[title] == true
        if hint ~= "" and collides then
            tokens[#tokens + 1] = tostring(e.id) .. "^" .. hint
        end
    end
    table.sort(tokens)
    local sig = table.concat(tokens, "|")
    if not force and sig == lastSentHintSig then
        return
    end
    lastSentHintSig = sig
    ClearBulkByTags("QHINT")
    if sig == "" then
        EnqueueBulk("QHINT", "QHINT", "")
        return
    end
    local first = true
    local batch = {}
    local curLen = 0
    for _, tok in ipairs(tokens) do
        if curLen + #tok + 1 > 180 and #batch > 0 then
            EnqueueBulk("QHINT", first and "QHINT" or "QHINT_ADD", table.concat(batch, "|"))
            first = false
            wipe(batch)
            curLen = 0
        end
        batch[#batch + 1] = tok
        curLen = curLen + #tok + 1
    end
    if #batch > 0 then
        EnqueueBulk("QHINT", first and "QHINT" or "QHINT_ADD", table.concat(batch, "|"))
    end
end

-- 对端当前已接任务里，回告我已经交过的任意 questID（不限于副本追踪表）
function ns:SendTurnedInQuestAck(force)
    if not IsInGroup() then
        return
    end
    local ids = {}
    for qid, _ in pairs(self.partnerActiveQuests or {}) do
        local numId = tonumber(qid)
        if numId then
            local done = false
            if self.IsLocalQuestCompleted then
                done = self:IsLocalQuestCompleted(numId)
            elseif C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted then
                local ok, flagged = pcall(C_QuestLog.IsQuestFlaggedCompleted, numId)
                done = ok and flagged ~= nil and not ns.IsSecret(flagged) and flagged == true
            end
            if done then
                ids[#ids + 1] = numId
            end
        end
    end
    table.sort(ids)
    local tokens = {}
    for _, qid in ipairs(ids) do
        tokens[#tokens + 1] = tostring(qid)
    end
    local sig = table.concat(tokens, ",")
    if not force and sig == lastSentTurnedInSig then
        return
    end
    lastSentTurnedInSig = sig

    ClearBulkByTags("QDONE")
    if sig == "" then
        EnqueueBulk("QDONE", "QDONE", "")
        return
    end

    local first = true
    local batch = {}
    local curLen = 0
    for _, tok in ipairs(tokens) do
        if curLen + #tok + 1 > 180 and #batch > 0 then
            EnqueueBulk("QDONE", first and "QDONE" or "QDONE_ADD", table.concat(batch, ","))
            first = false
            wipe(batch)
            curLen = 0
        end
        batch[#batch + 1] = tok
        curLen = curLen + #tok + 1
    end
    if #batch > 0 then
        EnqueueBulk("QDONE", first and "QDONE" or "QDONE_ADD", table.concat(batch, ","))
    end
end

local function ApplyTurnedInQuestIDs(body, append)
    if not append then
        wipe(ns.partnerTurnedInQuests)
    end
    if body and body ~= "" then
        for qStr in body:gmatch("([^,]+)") do
            local qid = tonumber(qStr)
            if qid then
                ns.partnerTurnedInQuests[qid] = true
            end
        end
    end
end

local lastPetSyncTime = 0
local lastPetSyncSig = ""

function ns:SendMyPetState(force)
    if not IsInGroup() then
        return
    end
    local now = GetTime()
    if not force and (now - lastPetSyncTime) < 0.6 then
        return
    end
    local hasPet = UnitExists("pet") and 1 or 0
    local isDead = (hasPet == 1 and UnitIsDeadOrGhost("pet")) and 1 or 0
    local pct = 100
    if hasPet == 1 and isDead == 0 then
        local hp, maxHp = UnitHealth("pet"), UnitHealthMax("pet")
        if hp and maxHp and not ns.IsSecret(hp) and not ns.IsSecret(maxHp) and maxHp > 0 then
            pct = math.floor((hp / maxHp) * 100 + 0.5)
        end
    elseif isDead == 1 then
        pct = 0
    end
    local bucket = math.floor(pct / 4)
    local sig = string.format("%d:%d:%d", hasPet, isDead, bucket)
    if not force and sig == lastPetSyncSig then
        return
    end
    lastPetSyncTime = now
    lastPetSyncSig = sig
    ClearBulkByTags("PETHP")
    EnqueueBulk("PETHP", "PETHP", string.format("%d;%d;%d", hasPet, isDead, pct))
end

function ns:SendFullCoopSync()
    if not IsInGroup() then
        ResetPartnerSyncState()
        if _G.WowfHunterSuite and _G.WowfHunterSuite.RefreshPeerStatusBanner then
            _G.WowfHunterSuite:RefreshPeerStatusBanner()
        end
        return
    end
    lastHelloSentAt = GetTime()
    local role = self:GetMyRole()
    ClearBulkByTags("HELLO")
    EnqueueBulk("HELLO", "HELLO", ADDON_VER .. ";" .. role)
    self:SendActiveQuestLogSync(true)
    self:SendQuestDigestChunks(true)
    self:SendTurnedInQuestAck(true)
    self:SendGearSync()
    self:SendMyPetState(true)
end

-- 面板打开时的按需轻询：已连线且快照新鲜时零发包，避免关开窗口造成限流风暴
function ns:RequestQuestSyncIfNeeded()
    if not IsInGroup() then
        if self.partnerName then
            ResetPartnerSyncState()
            if _G.WowfHunterSuite and _G.WowfHunterSuite.RefreshPeerStatusBanner then
                _G.WowfHunterSuite:RefreshPeerStatusBanner()
            end
        end
        return
    end
    local now = GetTime()
    if not self.partnerName or not IsShortNameInGroup(self.partnerName) then
        if (now - lastHelloSentAt) >= 5.0 then
            self:SendFullCoopSync()
        end
        return
    end
    if not self.lastPartnerQuestSyncAt or (now - self.lastPartnerQuestSyncAt) >= 45.0 then
        if (now - lastQaskSentAt) >= 8.0 then
            lastQaskSentAt = now
            ClearBulkByTags("QASK")
            EnqueueBulk("QASK", "QASK", "")
        end
    end
end

-- 用户点击【刷新同步】按钮（3s 防抖冷却，双向对账）
function ns:TriggerManualQuestSync()
    if not IsInGroup() then
        self:RequestQuestSyncIfNeeded()
        NotifyQuestViewsChanged()
        return
    end
    local now = GetTime()
    if (now - lastManualSyncAt) < 3.0 then
        NotifyQuestViewsChanged()
        return
    end
    lastManualSyncAt = now
    if not self.partnerName or not IsShortNameInGroup(self.partnerName) then
        self:SendFullCoopSync()
        NotifyQuestViewsChanged()
        return
    end
    self:SendActiveQuestLogSync(true)
    self:SendQuestDigestChunks(true)
    self:SendTurnedInQuestAck(true)
    lastQaskSentAt = now
    ClearBulkByTags("QASK")
    EnqueueBulk("QASK", "QASK", "")
    NotifyQuestViewsChanged()
end

function ns:SendQuestShareRequest(questID, title)
    local qid = tonumber(questID)
    if not qid then
        return false
    end
    local cleanTitle = TruncateUtf8(tostring(title or ("任务#" .. tostring(qid))):gsub("[\t\r\n^]", " "), 96)
    local payload = tostring(qid) .. "^" .. FitValue("QREQ", tostring(qid) .. "^", cleanTitle)
    return SendUrgent("QREQ", payload)
end

function ns:SendPartnerWaypoint(uiMapID, x, y, label)
    local cleanLabel = tostring(label or "目标"):gsub("[;\t\r\n]", " ")
    local prefix = string.format("%d;%.1f;%.1f;", uiMapID, x, y)
    SendUrgent("WP", prefix .. FitValue("WP", prefix, cleanLabel))
end

function ns:SendStepSync(dungeonKey, stepIdx)
    SendUrgent("STEP", tostring(dungeonKey) .. ";" .. tostring(stepIdx))
end

function ns:SendTrapTriggered(trapName, durationSec)
    local dur = durationSec or 30
    self.myTrapEnd = GetTime() + dur
    self.myTrapName = trapName or "陷阱"
    if self.encounterStats.active then
        self.encounterStats.myTraps = self.encounterStats.myTraps + 1
    end
    SendUrgent("TRAP", self.myTrapName .. ";" .. tostring(dur))
    if self.RefreshSynergyHUD then
        self:RefreshSynergyHUD()
    end
end

function ns:SendCoopAlert(kind, extra)
    local cleanKind = tostring(kind or ""):gsub("[;\t\r\n]", " ")
    local cleanExtra = tostring(extra or ""):gsub("[;\t\r\n]", " ")
    local prefix = cleanKind .. ";"
    SendUrgent("ALERT", prefix .. FitValue("ALERT", prefix, cleanExtra))
end

function ns:GetPartnerSyncLabel()
    if self.partnerName then
        return string.format("|cff5ce67e已连接 %s (%s)|r", self.partnerName, self:GetRoleLabel(self.partnerRole))
    elseif IsInGroup() then
        return "|cffffaa44组队中 (等待队友加载)|r"
    end
    return "|cff8e8e96单人模式|r"
end

function ns:GetPartnerQuestState(questID)
    if not self.partnerName then
        return nil
    end
    return self.partnerQuests[questID] or "missing"
end

function ns:GetQuestSyncStatus()
    local recvStage = self.partnerName and qlogStaging[self.partnerName] or nil
    return {
        connected = (self.partnerName ~= nil),
        synced = (self.lastPartnerQuestSyncAt ~= nil),
        receiving = (recvStage ~= nil),
        received = recvStage and recvStage.count or 0,
        total = recvStage and recvStage.total or 0,
        sending = HasBulkTag("QLOG_SNAP"),
    }
end

local function ApplyQlogBatchItems(targetMap, rawItems)
    local addedNew = 0
    if not rawItems or rawItems == "" then
        return addedNew
    end
    for item in rawItems:gmatch("([^|]+)") do
        local qStr, progCode, zone, title, pushFlag = strsplit("^", item, 5)
        local qid = tonumber(qStr)
        if qid and title then
            if not targetMap[qid] then
                addedNew = addedNew + 1
            end
            local decodedProg = DecodeProg(progCode)
            -- 兼容误把 hint 拼进第 5 段的旧试验包：只要以 N 开头即视为不可共享
            local unshareable = type(pushFlag) == "string" and pushFlag:sub(1, 1) == "N"
            targetMap[qid] = {
                id = qid,
                prog = decodedProg,
                ready = (decodedProg == "可交!"),
                zone = (zone and zone ~= "") and zone or "任务",
                title = title,
                pushable = not unshareable,
                hint = ns.partnerQuestHints and ns.partnerQuestHints[qid] or nil,
            }
        end
    end
    return addedNew
end

local function HandleIncoming(prefix, msg, _, sender)
    if prefix ~= PREFIX or not msg or not sender or ns.IsSecret(msg) or ns.IsSecret(sender) then
        return
    end
    local shortSender = ns.ShortPlayerName(sender)
    local myName = ns.ShortPlayerName(UnitName("player"))
    if not shortSender or shortSender == "" or shortSender == myName then
        return
    end

    local ver, msgType, body = strsplit("\t", msg, 3)
    if ver ~= PROTO_VER or not msgType then
        return
    end
    local isPrimaryPartner = ResolvePartnerSender(shortSender)

    if msgType == "HELLO" then
        if isPrimaryPartner then
            local pVer, pRole = strsplit(";", body or "")
            ns.partnerVer = pVer or ADDON_VER
            ns.partnerRole = pRole or "sniper"
            ClearBulkByTags("ACK")
            EnqueueBulk("ACK", "ACK", ADDON_VER .. ";" .. ns:GetMyRole())
            ns:SendActiveQuestLogSync(true)
            ns:SendQuestDigestChunks(true)
            ns:SendTurnedInQuestAck(true)
            ns:SendGearSync()
            ns:SendMyPetState(true)
            if _G.WowfHunterSuite and _G.WowfHunterSuite.RefreshPeerStatusBanner then _G.WowfHunterSuite:RefreshPeerStatusBanner() end
            NotifyQuestViewsChanged()
        end
    elseif msgType == "ACK" then
        if isPrimaryPartner then
            local pVer, pRole = strsplit(";", body or "")
            ns.partnerVer = pVer or ADDON_VER
            ns.partnerRole = pRole or "sniper"
            if _G.WowfHunterSuite and _G.WowfHunterSuite.RefreshPeerStatusBanner then _G.WowfHunterSuite:RefreshPeerStatusBanner() end
            NotifyQuestViewsChanged()
        end
    elseif msgType == "QASK" then
        if isPrimaryPartner then
            local now = GetTime()
            if (now - lastQaskHandledAt) >= 2.0 then
                lastQaskHandledAt = now
                if not HasBulkTag("QLOG_SNAP") then
                    ns:SendActiveQuestLogSync(true)
                end
                if not HasBulkTag("QSYNC") then
                    ns:SendQuestDigestChunks(true)
                end
                ns:SendTurnedInQuestAck(true)
            end
        end
    elseif msgType == "GEAR" or msgType == "GEAR_ADD" then
        if isPrimaryPartner and ns.ApplyPartnerGearDigest then
            ns:ApplyPartnerGearDigest(body, msgType == "GEAR_ADD")
        end
    elseif msgType == "QSYNC_BGN" then
        local seqStr, totStr = strsplit(";", body or "")
        local seq, tot = tonumber(seqStr), tonumber(totStr)
        if seq and tot then
            local now = GetTime()
            qsyncStaging[shortSender] = { seq = seq, total = tot, map = {}, count = 0, startedAt = now, lastAt = now }
            ScheduleStagingWatch(qsyncStaging, shortSender, seq, isPrimaryPartner)
        end
    elseif msgType == "QSYNC_DAT" then
        local seqStr, rest = (body or ""):match("^(%d+);(.*)$")
        local seq = tonumber(seqStr)
        local st = qsyncStaging[shortSender]
        if st and seq == st.seq then
            st.lastAt = GetTime()
        end
        if st and seq == st.seq and rest and rest ~= "" then
            for token in rest:gmatch("([^,]+)") do
                local qStr, code = strsplit(":", token)
                local qid = tonumber(qStr)
                if qid and CODE_TO_STATE[code] then
                    if not st.map[qid] then
                        st.count = st.count + 1
                    end
                    st.map[qid] = CODE_TO_STATE[code]
                end
            end
        end
    elseif msgType == "QSYNC_END" then
        local seqStr, totStr = strsplit(";", body or "")
        local seq, tot = tonumber(seqStr), tonumber(totStr)
        local st = qsyncStaging[shortSender]
        if st and seq == st.seq then
            qsyncStaging[shortSender] = nil
            if isPrimaryPartner then
                if tot and st.count == tot then
                    ns.partnerQuests = st.map
                    NotifyQuestViewsChanged()
                else
                    ScheduleSelfHealAsk()
                end
            end
        end
    elseif msgType == "MPING" then
        local dKey, fStr, xStr, yStr = strsplit(";", body or "", 4)
        local fIdx, x, y = tonumber(fStr), tonumber(xStr), tonumber(yStr)
        if dKey and x and y and ns.ReceiveDungeonMapPing then
            ns:ReceiveDungeonMapPing(dKey, fIdx or 1, x, y, shortSender)
        end
    elseif msgType == "QLOG_BGN" then
        local seqStr, totStr = strsplit(";", body or "")
        local seq, tot = tonumber(seqStr), tonumber(totStr)
        if seq and tot then
            local now = GetTime()
            qlogStaging[shortSender] = { seq = seq, total = tot, map = {}, count = 0, startedAt = now, lastAt = now }
            ScheduleStagingWatch(qlogStaging, shortSender, seq, isPrimaryPartner)
            if isPrimaryPartner then
                NotifyQuestViewsChanged()
            end
        end
    elseif msgType == "QLOG_DAT" then
        local seqStr, rest = (body or ""):match("^(%d+);(.*)$")
        local seq = tonumber(seqStr)
        local st = qlogStaging[shortSender]
        if st and seq == st.seq then
            st.lastAt = GetTime()
            st.count = st.count + ApplyQlogBatchItems(st.map, rest)
            if isPrimaryPartner then
                NotifyQuestViewsChanged()
            end
        end
    elseif msgType == "QLOG_END" then
        local seqStr, totStr = strsplit(";", body or "")
        local seq, tot = tonumber(seqStr), tonumber(totStr)
        local st = qlogStaging[shortSender]
        if st and seq == st.seq then
            qlogStaging[shortSender] = nil
            if isPrimaryPartner then
                if tot and st.count == tot then
                    ns.partnerActiveQuests = st.map
                    ApplyPartnerQuestHints()
                    ns.lastPartnerQuestSyncAt = GetTime()
                    ns:SendTurnedInQuestAck(true)
                    ns:SendQuestHintSync(false)
                    NotifyQuestViewsChanged()
                else
                    ScheduleSelfHealAsk()
                    NotifyQuestViewsChanged()
                end
            end
        end
    elseif msgType == "QLOG_UPD" then
        if isPrimaryPartner then
            ApplyQlogBatchItems(ns.partnerActiveQuests, body)
            ApplyPartnerQuestHints()
            if not ns.lastPartnerQuestSyncAt then
                ScheduleSelfHealAsk()
            else
                ns.lastPartnerQuestSyncAt = GetTime()
            end
            ns:SendTurnedInQuestAck(false)
            NotifyQuestViewsChanged()
        end
    elseif msgType == "QHINT" or msgType == "QHINT_ADD" then
        if isPrimaryPartner then
            if msgType == "QHINT" then
                wipe(ns.partnerQuestHints)
            end
            if body and body ~= "" then
                for item in body:gmatch("([^|]+)") do
                    local qStr, hint = strsplit("^", item, 2)
                    local qid = tonumber(qStr)
                    if qid and hint and hint ~= "" then
                        ns.partnerQuestHints[qid] = hint
                    end
                end
            end
            ApplyPartnerQuestHints()
            NotifyQuestViewsChanged()
        end
    elseif msgType == "QDONE" then
        if isPrimaryPartner then
            ApplyTurnedInQuestIDs(body, false)
            NotifyQuestViewsChanged()
        end
    elseif msgType == "QDONE_ADD" then
        if isPrimaryPartner then
            ApplyTurnedInQuestIDs(body, true)
            NotifyQuestViewsChanged()
        end
    elseif msgType == "QLOG_DEL" then
        if isPrimaryPartner then
            if body and body ~= "" then
                for qStr in body:gmatch("([^,]+)") do
                    local qid = tonumber(qStr)
                    if qid then
                        ns.partnerActiveQuests[qid] = nil
                        ns.partnerQuestHints[qid] = nil
                    end
                end
            end
            if not ns.lastPartnerQuestSyncAt then
                ScheduleSelfHealAsk()
            else
                ns.lastPartnerQuestSyncAt = GetTime()
            end
            ns:SendTurnedInQuestAck(false)
            NotifyQuestViewsChanged()
        end
    elseif msgType == "QREQ" then
        if isPrimaryPartner then
            local qStr, qTitle = strsplit("^", body or "", 2)
            local qid = tonumber(qStr)
            if qid then
                local title = (qTitle and qTitle ~= "") and qTitle or ("任务#" .. tostring(qid))
                if ns.IsSecret(title) then
                    title = "任务#" .. tostring(qid)
                end
                if ns.Print then
                    ns:Print(string.format("|cffffd100[队友请求共享]|r 《%s》  请在任务对齐面板左键共享给对方", tostring(title)))
                end
                NotifyQuestViewsChanged()
            end
        end
    elseif msgType == "QNEW" then
        local qStr, mStr, xStr, yStr, qTitle = strsplit(";", body or "", 5)
        local qid = tonumber(qStr)
        local mID, x, y = tonumber(mStr), tonumber(xStr), tonumber(yStr)
        if qid and qTitle and ns.db and ns.db.questMissAlert ~= false then
            -- 延迟 2.5 秒判定：若两人正在同一 NPC 面前先后点击接任务，不打扰！
            C_Timer.After(2.5, function()
                local canAlert
                if ns.ShouldAlertMissedQuest then
                    canAlert = ns:ShouldAlertMissedQuest(qid)
                else
                    canAlert = (ns:GetLocalQuestState(qid) == "missing")
                end
                if canAlert then
                    ns.lastMissedQuest = {
                        qid = qid,
                        title = qTitle,
                        sender = shortSender,
                        mapID = mID,
                        x = x,
                        y = y,
                    }
                    if ns.ShowActionToast then
                        local hasCoord = (mID and x and y and (x > 0 or y > 0))
                        local subHint = hasCoord
                            and "你还差此任务！点击本提示或输入 /wh go 立即开启 3D 导航过去接"
                            or ("你还差此任务！可让身旁的 " .. shortSender .. " 在任务日志点击【共享任务】")
                        ns:ShowActionToast(
                            string.format("防漏接提醒：%s 刚接了《%s》", shortSender, qTitle),
                            subHint,
                            "Interface\\GossipFrame\\AvailableQuestIcon",
                            "warn",
                            8.0,
                            function() ns:NavigateToMissedQuest() end
                        )
                    end
                end
            end)
        end
    elseif msgType == "PETHP" then
        local hasStr, deadStr, pctStr = strsplit(";", body or "")
        ns.partnerHasPet = (tonumber(hasStr) == 1)
        ns.partnerPetDead = (tonumber(deadStr) == 1)
        ns.partnerPetPct = tonumber(pctStr) or 0
    elseif msgType == "FD" then
        local dur = tonumber(body) or 5
        ns.partnerFeignEnd = GetTime() + dur
        if ns.RefreshSynergyHUD then ns:RefreshSynergyHUD() end
        if InCombatLockdown() and (not UnitExists("pet") or UnitIsDeadOrGhost("pet")) and ns.ShowBannerNotice then
            ns:ShowBannerNotice(string.format("注意！%s 已假死卸仇，你当前无宠物抗怪，小心仇恨转向！", shortSender), "warn", 4.0, "Interface\\Icons\\Ability_Rogue_FeignDeath")
        end
    elseif msgType == "CTRL" then
        local cName, durStr = strsplit(";", body or "")
        local dur = tonumber(durStr) or 5
        ns.partnerControlName = cName or "控场"
        ns.partnerControlEnd = GetTime() + dur
        if ns.encounterStats.active then
            ns.encounterStats.partnerControls = ns.encounterStats.partnerControls + 1
        end
        if ns.RefreshSynergyHUD then ns:RefreshSynergyHUD() end
    elseif msgType == "WP" then
        local mStr, xStr, yStr, lbl = strsplit(";", body or "", 4)
        local mID, x, y = tonumber(mStr), tonumber(xStr), tonumber(yStr)
        if mID and x and y then
            ns:SetCoopWaypoint(mID, x, y, lbl or "集合点", false, shortSender)
        end
    elseif msgType == "STEP" then
        local dKey, sStr = strsplit(";", body or "")
        local sIdx = tonumber(sStr)
        if dKey and sIdx and ns.db then
            ns.db.stepProgress[dKey] = sIdx
            ns.db.activeDungeonKey = dKey
            if ns.RefreshRouteTracker then ns:RefreshRouteTracker() end
            if ns.RefreshMainPanel then ns:RefreshMainPanel() end
        end
    elseif msgType == "TRAP" then
        local tName, durStr = strsplit(";", body or "")
        local dur = tonumber(durStr) or 30
        ns.partnerTrapName = tName or "陷阱"
        ns.partnerTrapEnd = GetTime() + dur
        if ns.encounterStats.active then
            ns.encounterStats.partnerTraps = ns.encounterStats.partnerTraps + 1
        end
        if ns.RefreshSynergyHUD then ns:RefreshSynergyHUD() end
    elseif msgType == "ALERT" then
        local kind, extra = strsplit(";", body or "", 2)
        if kind == "SAVE_PET" and ns.ShowBannerNotice then
            if ns.encounterStats.active then
                ns.encounterStats.petSaves = ns.encounterStats.petSaves + 1
            end
            ns:ShowBannerNotice(string.format("救场！%s 的宠物残血，快甩【蛛网/冰冻】接力！", shortSender), "danger", 5, "Interface\\Icons\\Spell_Nature_Web")
        elseif kind == "CHEETAH" and ns.ShowBannerNotice then
            ns:ShowBannerNotice(string.format("快转头吼 %s 关掉【%s】防眩晕！", shortSender, extra or "猎豹守护"), "warn", 6, "Interface\\Icons\\Ability_Mount_JungleTiger")
        elseif kind == "MARK_KILL" and ns.ShowBannerNotice then
            ns:ShowBannerNotice(string.format("%s 发起了集火：%s", shortSender, extra or "骷髅目标"), "info", 4, "Interface\\TargetingFrame\\UI-RaidTargetingIcon_8")
        elseif kind == "MARK_CC" and ns.ShowBannerNotice then
            ns:ShowBannerNotice(string.format("%s 标记了控场：%s（冰冻/蛛网）", shortSender, extra or "红叉目标"), "info", 4, "Interface\\TargetingFrame\\UI-RaidTargetingIcon_7")
        elseif kind == "INTERRUPT" and ns.encounterStats.active then
            ns.encounterStats.partnerInterrupts = ns.encounterStats.partnerInterrupts + 1
        end
    end
end

-- ============================================================================
-- 监听猎人自身施法、守护状态与熊宠危急血线（16001 合规信号）
-- ============================================================================
local TRAP_SPELLS = {
    ["冰冻陷阱"] = 30,
    ["冰霜陷阱"] = 30,
    ["爆炸陷阱"] = 30,
    ["献祭陷阱"] = 30,
}

local ASPECT_CHEETAH_NAMES = {
    ["猎豹守护"] = true,
    ["豹群守护"] = true,
}
local OTHER_ASPECT_PREFIX = "守护"

local myCurrentAspect = nil
local lastPetSaveAlert = 0
local lastCheetahAlert = 0
local questSyncPending = false
local rosterSyncPending = false

local function ScanMyAspectOutOfCombat()
    if InCombatLockdown() or not (C_UnitAuras and C_UnitAuras.GetAuraDataByIndex) then
        return
    end
    local foundCheetah = nil
    for i = 1, 40 do
        local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, "player", i, "HELPFUL")
        if not ok or not aura or ns.IsSecret(aura) then
            break
        end
        local name = aura.name
        if name and not ns.IsSecret(name) and ASPECT_CHEETAH_NAMES[name] then
            foundCheetah = name
            break
        end
    end
    myCurrentAspect = foundCheetah
end

local function CheckCheetahInDungeonCombat()
    if not ns.db or not ns.db.prepCheck then
        return
    end
    if not IsInInstance() or not myCurrentAspect then
        return
    end
    local now = GetTime()
    if now - lastCheetahAlert < 15 then
        return
    end
    lastCheetahAlert = now
    if ns.ShowBannerNotice then
        ns:ShowBannerNotice("危险！副本战斗中未关【" .. myCurrentAspect .. "】，挨打必眩晕！", "danger", 6)
    end
    ns:SendCoopAlert("CHEETAH", myCurrentAspect)
end

local CONTROL_SPELLS = {
    ["蛛网"]     = 8,
    ["震荡射击"] = 4,
    ["驱散射击"] = 4,
    ["胁迫"]     = 3,
}

local syncFrame = CreateFrame("Frame")
syncFrame:RegisterEvent("CHAT_MSG_ADDON")
syncFrame:RegisterEvent("GROUP_ROSTER_UPDATE")
syncFrame:RegisterEvent("QUEST_LOG_UPDATE")
syncFrame:RegisterEvent("QUEST_ACCEPTED")
syncFrame:RegisterEvent("QUEST_REMOVED")
syncFrame:RegisterEvent("UI_INFO_MESSAGE")
syncFrame:RegisterEvent("UI_ERROR_MESSAGE")
syncFrame:RegisterEvent("CHAT_MSG_SYSTEM")
syncFrame:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
syncFrame:RegisterEvent("UNIT_AURA")
syncFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
syncFrame:RegisterEvent("UNIT_HEALTH")
syncFrame:RegisterEvent("UNIT_PET")
syncFrame:RegisterEvent("ENCOUNTER_START")
syncFrame:RegisterEvent("ENCOUNTER_END")

syncFrame:SetScript("OnEvent", function(_, event, arg1, arg2, arg3, arg4, arg5)
    if event == "CHAT_MSG_ADDON" then
        HandleIncoming(arg1, arg2, arg3, arg4)
    elseif event == "UI_INFO_MESSAGE" or event == "UI_ERROR_MESSAGE" or event == "CHAT_MSG_SYSTEM" then
        -- 16001(12.x): UI_*_MESSAGE 可能是 (message) 或 (errorType, message)；系统聊天为 (message)
        local msg = arg1
        if type(arg2) == "string" and not ns.IsSecret(arg2) then
            msg = arg2
        end
        if ns.HandleQuestShareSystemMessage then
            ns:HandleQuestShareSystemMessage(msg)
        end
    elseif event == "GROUP_ROSTER_UPDATE" then
        if not IsInGroup() then
            ResetPartnerSyncState()
            if _G.WowfHunterSuite and _G.WowfHunterSuite.RefreshPeerStatusBanner then
                _G.WowfHunterSuite:RefreshPeerStatusBanner()
            end
            NotifyQuestViewsChanged()
        else
            local myShort = ns.ShortPlayerName(UnitName("player") or "")
            local preferred = myShort and DUO_PARTNERS[myShort] or nil
            local needHandshake = (not ns.partnerName)
                or (not IsShortNameInGroup(ns.partnerName, false))
                or (preferred and ns.partnerName ~= preferred and IsShortNameInGroup(preferred, true))
            if needHandshake and not rosterSyncPending then
                if ns.partnerName and not IsShortNameInGroup(ns.partnerName, false) then
                    ResetPartnerSyncState()
                end
                rosterSyncPending = true
                C_Timer.After(1.5, function()
                    rosterSyncPending = false
                    if IsInGroup() then
                        ns:SendFullCoopSync()
                    end
                end)
            end
        end
    elseif event == "QUEST_ACCEPTED" then
        local qid = (type(arg2) == "number" and not ns.IsSecret(arg2) and arg2)
            or (type(arg1) == "number" and not ns.IsSecret(arg1) and arg1)
            or nil
        if qid and C_QuestLog and C_QuestLog.GetTitleForQuestID then
            local okT, qTitle = pcall(C_QuestLog.GetTitleForQuestID, qid)
            if okT and qTitle and not ns.IsSecret(qTitle) and qTitle ~= "" then
                if ns.RememberMyQuestMeta then
                    ns:RememberMyQuestMeta(qid, qTitle, GetRealZoneText() or GetZoneText(), nil)
                end
                if IsInGroup() then
                    local mID, px, py = 0, 0, 0
                    if C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition then
                        mID = C_Map.GetBestMapForUnit("player") or 0
                        if mID > 0 then
                            local pos = C_Map.GetPlayerMapPosition(mID, "player")
                            if pos and pos.GetXY then
                                local rx, ry = pos:GetXY()
                                if rx and ry then
                                    px, py = rx * 100, ry * 100
                                end
                            end
                        end
                    end
                    local cleanTitle = tostring(qTitle):gsub("[;\t\r\n]", " ")
                    local prefix = string.format("%d;%d;%.1f;%.1f;", qid, mID, px, py)
                    SendUrgent("QNEW", prefix .. FitValue("QNEW", prefix, cleanTitle))
                end
            end
        end
    elseif event == "QUEST_REMOVED" then
        local qid = (type(arg1) == "number" and not ns.IsSecret(arg1)) and arg1 or nil
        if qid and ns.ForgetMyQuestMeta then
            ns:ForgetMyQuestMeta(qid)
        end
    elseif event == "QUEST_LOG_UPDATE" then
        ns._questLogReady = true
        if not questSyncPending then
            questSyncPending = true
            C_Timer.After(1.2, function()
                questSyncPending = false
                if IsInGroup() then
                    ns:SendQuestDigestChunks(false)
                    ns:SendActiveQuestLogSync(false)
                    ns:SendTurnedInQuestAck(false)
                end
                NotifyQuestViewsChanged()
            end)
        end
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" and (arg1 == "player" or arg1 == "pet") then
        local sName = ns.GetSpellNameSafe(arg3)
        if sName then
            if arg1 == "player" and TRAP_SPELLS[sName] then
                ns:SendTrapTriggered(sName, TRAP_SPELLS[sName])
            elseif arg1 == "player" and sName == "假死" then
                ns.myFeignEnd = GetTime() + 5
                SendUrgent("FD", "5")
                if ns.RefreshSynergyHUD then ns:RefreshSynergyHUD() end
            elseif CONTROL_SPELLS[sName] then
                local dur = CONTROL_SPELLS[sName]
                ns.myControlName = sName
                ns.myControlEnd = GetTime() + dur
                if ns.encounterStats.active then
                    ns.encounterStats.myControls = ns.encounterStats.myControls + 1
                    if sName == "胁迫" then
                        ns.encounterStats.myInterrupts = ns.encounterStats.myInterrupts + 1
                    end
                end
                SendUrgent("CTRL", sName .. ";" .. tostring(dur))
                if sName == "胁迫" then
                    ns:SendCoopAlert("INTERRUPT", sName)
                end
                if ns.RefreshSynergyHUD then ns:RefreshSynergyHUD() end
            elseif arg1 == "player" and ASPECT_CHEETAH_NAMES[sName] then
                myCurrentAspect = sName
                if InCombatLockdown() then
                    CheckCheetahInDungeonCombat()
                end
            elseif arg1 == "player" and sName:find(OTHER_ASPECT_PREFIX) then
                myCurrentAspect = nil
            end
        end
    elseif event == "UNIT_AURA" and arg1 == "player" then
        ScanMyAspectOutOfCombat()
    elseif event == "PLAYER_REGEN_DISABLED" then
        ScanMyAspectOutOfCombat()
        CheckCheetahInDungeonCombat()
    elseif event == "UNIT_PET" and arg1 == "player" then
        ns:SendMyPetState(true)
    elseif event == "UNIT_HEALTH" and arg1 == "pet" then
        ns:SendMyPetState(false)
        local isDead = UnitIsDeadOrGhost("pet")
        if ns.encounterStats.active then
            if isDead and not ns.encounterStats.petWasDead then
                ns.encounterStats.petWasDead = true
                ns.encounterStats.petDeaths = ns.encounterStats.petDeaths + 1
            elseif not isDead then
                ns.encounterStats.petWasDead = false
            end
        end
        if InCombatLockdown() and IsInGroup() and ns:GetMyRole() == "tank" then
            local hp = UnitHealth("pet")
            local maxHp = UnitHealthMax("pet")
            if hp and maxHp and not ns.IsSecret(hp) and not ns.IsSecret(maxHp) and maxHp > 0 and hp > 0 then
                if (hp / maxHp) <= 0.28 and (GetTime() - lastPetSaveAlert) > 20 then
                    lastPetSaveAlert = GetTime()
                    if ns.encounterStats.active then
                        ns.encounterStats.petSaves = ns.encounterStats.petSaves + 1
                    end
                    ns:SendCoopAlert("SAVE_PET", "")
                end
            end
        end
    elseif event == "ENCOUNTER_START" then
        local eName = (not ns.IsSecret(arg2)) and arg2 or "首领战"
        ns.encounterStats.active = true
        ns.encounterStats.name = eName
        ns.encounterStats.startTime = GetTime()
        ns.encounterStats.myTraps = 0
        ns.encounterStats.partnerTraps = 0
        ns.encounterStats.myInterrupts = 0
        ns.encounterStats.partnerInterrupts = 0
        ns.encounterStats.myControls = 0
        ns.encounterStats.partnerControls = 0
        ns.encounterStats.petSaves = 0
        ns.encounterStats.petDeaths = 0
        ns.encounterStats.petWasDead = UnitExists("pet") and UnitIsDeadOrGhost("pet") or false
    elseif event == "ENCOUNTER_END" then
        local eName = (not ns.IsSecret(arg2)) and arg2 or ns.encounterStats.name or "首领"
        local groupSize = (not ns.IsSecret(arg4) and tonumber(arg4)) or GetNumGroupMembers() or 2
        local success = (not ns.IsSecret(arg5)) and (tonumber(arg5) == 1)
        local elapsed = math.max(1, math.floor(GetTime() - (ns.encounterStats.startTime or GetTime()) + 0.5))
        ns.encounterStats.active = false

        if success then
            if ns.OnBossDefeatedByName then
                ns:OnBossDefeatedByName(eName)
            end
            if ns.ShowVictoryCard then
                ns:ShowVictoryCard(eName, elapsed, groupSize, ns.encounterStats)
            end
        end
    end
end)
