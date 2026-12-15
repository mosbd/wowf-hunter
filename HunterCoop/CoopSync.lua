local _, ns = ...

-- ============================================================================
-- [协议契约] HunterCoop 双机插件信道同步协议 (Prefix: "HunterCoop")
-- 帧格式: "<PROTO_VER>\t<MSG_TYPE>\t<PAYLOAD>"
-- 硬限制: C_ChatInfo.SendAddonMessage 单包上限 255 字节。SendMsg 统一拒发超限帧并返回 false；
--          任何随列表增长的报文仍必须按 <=200 字节分片，变长字段用 FitValue 按字节预算截断。
-- 报文表:
--   HELLO / ACK : "<addonVer>;<role>"                  握手与职责同步
--   GEAR        : "<slot>:<score>:<dps>,..."           全身槽位猎人属性评分摘要
--   QSYNC(_ADD) : "<questID>:<C|R|A|M>,..."             收录副本/挑战任务的完成态分片
--   QLOG_CLR/ADD: "<qid>^<prog>^<zone>^<title>|..."    当前任务日志实时进度分片
--   QNEW        : "<qid>;<mapID>;<x>;<y>;<title>"      新接任务广播(接收端延迟2.5s判定防漏接)
--   PETHP       : "<hasPet>;<isDead>;<pct>"            宠物实时存活与血量百分比(节流发送)
--   FD / TRAP / CTRL : 假死卸仇 / 陷阱倒计时 / 蛛网震荡控场联动
--   WP / STEP / MPING / ALERT : 3D路标 / 副本步骤推进 / 副本地图Alt打点 / 猎豹与救宠急报
-- ============================================================================

local PREFIX = "HunterCoop"
local PROTO_VER = "1"
local ADDON_VER = "0.5.0" -- 必须与 HunterCoop.toc 的 Version 一致（validate.py 强制）
local MAX_ADDON_MESSAGE_BYTES = 255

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
ns.partnerActiveQuests = {} -- [questID] = { id, title, prog, zone }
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
    if LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) and IsInInstance() then
        return "INSTANCE_CHAT"
    elseif IsInRaid() then
        return "RAID"
    elseif IsInGroup() then
        return "PARTY"
    end
    return nil
end

local function SendMsg(msgType, payload)
    if not (C_ChatInfo and C_ChatInfo.SendAddonMessage) then
        return false
    end
    local ch = GetCommChannel()
    if not ch then
        return false
    end
    local pkt = PROTO_VER .. "\t" .. msgType .. "\t" .. tostring(payload or "")
    if #pkt > MAX_ADDON_MESSAGE_BYTES then
        return false
    end
    local ok, sent = pcall(C_ChatInfo.SendAddonMessage, PREFIX, pkt, ch)
    return ok and IsAddonSendSuccess(sent)
end

local STATE_TO_CODE = { completed = "C", ready = "R", active = "A", missing = "M" }
local CODE_TO_STATE = { C = "completed", R = "ready", A = "active", M = "missing" }

local function NotifyQuestViewsChanged()
    if ns.RefreshMainPanel then ns:RefreshMainPanel() end
    if ns.RefreshQuestPanel then ns:RefreshQuestPanel() end
    if _G.WowfHunterSuite and _G.WowfHunterSuite.RefreshTopTabs then
        _G.WowfHunterSuite:RefreshTopTabs()
    end
end

function ns:SendQuestDigestChunks()
    if not IsInGroup() then
        return
    end
    local parts = {}
    local curLen = 0
    local firstSent = false
    for _, qid in ipairs(self:GetTrackedQuestIDs()) do
        local st = self:GetLocalQuestState(qid)
        if st ~= "missing" then
            local tok = tostring(qid) .. ":" .. (STATE_TO_CODE[st] or "A")
            if curLen + #tok + 1 > 195 and #parts > 0 then
                SendMsg(firstSent and "QSYNC_ADD" or "QSYNC", table.concat(parts, ","))
                firstSent = true
                wipe(parts)
                curLen = 0
            end
            parts[#parts + 1] = tok
            curLen = curLen + #tok + 1
        end
    end
    SendMsg(firstSent and "QSYNC_ADD" or "QSYNC", table.concat(parts, ","))
end

function ns:SendDungeonMapPing(dungeonKey, floorIdx, xPct, yPct)
    if not IsInGroup() then
        return false
    end
    return SendMsg("MPING", string.format("%s;%d;%.1f;%.1f", tostring(dungeonKey), floorIdx or 1, xPct or 50, yPct or 50))
end

function ns:SendGearSync()
    if not IsInGroup() or not self.SerializeMyGearDigest then
        return
    end
    SendMsg("GEAR", self:SerializeMyGearDigest())
end

function ns:SendActiveQuestLogSync()
    if not IsInGroup() or not self.ScanActiveQuestLogEntries then
        return
    end
    SendMsg("QLOG_CLR", "")
    local entries = self:ScanActiveQuestLogEntries()
    local batch = {}
    local curLen = 0
    for _, e in ipairs(entries) do
        local cleanZone = tostring(e.zone or "任务"):gsub("[\t\r\n|^]", " ")
        local cleanTitle = tostring(e.title or "任务"):gsub("[\t\r\n|^]", " ")
        local cleanProg = tostring(e.prog or "进行中"):gsub("[\t\r\n|^]", " ")
        local token = string.format("%d^%s^%s^%s", e.id, cleanProg, cleanZone, cleanTitle)
        token = TruncateUtf8(token, 180)
        if curLen + #token + 1 > 195 and #batch > 0 then
            SendMsg("QLOG_ADD", table.concat(batch, "|"))
            wipe(batch)
            curLen = 0
        end
        batch[#batch + 1] = token
        curLen = curLen + #token + 1
    end
    if #batch > 0 then
        SendMsg("QLOG_ADD", table.concat(batch, "|"))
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
    SendMsg("PETHP", string.format("%d;%d;%d", hasPet, isDead, pct))
end

function ns:SendFullCoopSync()
    if not IsInGroup() then
        self.partnerName = nil
        wipe(self.partnerQuests)
        wipe(self.partnerActiveQuests)
        if self.partnerGearScores then wipe(self.partnerGearScores) end
        if _G.WowfHunterSuite and _G.WowfHunterSuite.RefreshPeerStatusBanner then
            _G.WowfHunterSuite:RefreshPeerStatusBanner()
        end
        return
    end
    local role = self:GetMyRole()
    SendMsg("HELLO", ADDON_VER .. ";" .. role)
    self:SendQuestDigestChunks()
    self:SendActiveQuestLogSync()
    self:SendGearSync()
    self:SendMyPetState(true)
end

function ns:SendPartnerWaypoint(uiMapID, x, y, label)
    local cleanLabel = tostring(label or "目标"):gsub("[;\t\r\n]", " ")
    local prefix = string.format("%d;%.1f;%.1f;", uiMapID, x, y)
    SendMsg("WP", prefix .. FitValue("WP", prefix, cleanLabel))
end

function ns:SendStepSync(dungeonKey, stepIdx)
    SendMsg("STEP", tostring(dungeonKey) .. ";" .. tostring(stepIdx))
end

function ns:SendTrapTriggered(trapName, durationSec)
    local dur = durationSec or 30
    self.myTrapEnd = GetTime() + dur
    self.myTrapName = trapName or "陷阱"
    if self.encounterStats.active then
        self.encounterStats.myTraps = self.encounterStats.myTraps + 1
    end
    SendMsg("TRAP", self.myTrapName .. ";" .. tostring(dur))
    if self.RefreshSynergyHUD then
        self:RefreshSynergyHUD()
    end
end

function ns:SendCoopAlert(kind, extra)
    local cleanKind = tostring(kind or ""):gsub("[;\t\r\n]", " ")
    local cleanExtra = tostring(extra or ""):gsub("[;\t\r\n]", " ")
    local prefix = cleanKind .. ";"
    SendMsg("ALERT", prefix .. FitValue("ALERT", prefix, cleanExtra))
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

local function HandleIncoming(prefix, msg, _, sender)
    if prefix ~= PREFIX or not msg or not sender or ns.IsSecret(msg) or ns.IsSecret(sender) then
        return
    end
    local shortSender = ns.ShortPlayerName(sender)
    local myName = ns.ShortPlayerName(UnitName("player"))
    if shortSender == myName then
        return
    end

    local ver, msgType, body = strsplit("\t", msg, 3)
    if ver ~= PROTO_VER or not msgType then
        return
    end
    ns.partnerName = shortSender

    if msgType == "HELLO" then
        local pVer, pRole = strsplit(";", body or "")
        ns.partnerVer = pVer or ADDON_VER
        ns.partnerRole = pRole or "sniper"
        SendMsg("ACK", ADDON_VER .. ";" .. ns:GetMyRole())
        ns:SendQuestDigestChunks()
        ns:SendActiveQuestLogSync()
        ns:SendGearSync()
        ns:SendMyPetState(true)
        if _G.WowfHunterSuite and _G.WowfHunterSuite.RefreshPeerStatusBanner then _G.WowfHunterSuite:RefreshPeerStatusBanner() end
        NotifyQuestViewsChanged()
    elseif msgType == "ACK" then
        local pVer, pRole = strsplit(";", body or "")
        ns.partnerVer = pVer or ADDON_VER
        ns.partnerRole = pRole or "sniper"
        if _G.WowfHunterSuite and _G.WowfHunterSuite.RefreshPeerStatusBanner then _G.WowfHunterSuite:RefreshPeerStatusBanner() end
        NotifyQuestViewsChanged()
    elseif msgType == "GEAR" then
        if ns.ApplyPartnerGearDigest then
            ns:ApplyPartnerGearDigest(body)
        end
    elseif msgType == "QSYNC" or msgType == "QSYNC_ADD" then
        if msgType == "QSYNC" then
            wipe(ns.partnerQuests)
        end
        if body and body ~= "" then
            for token in body:gmatch("([^,]+)") do
                local qStr, code = strsplit(":", token)
                local qid = tonumber(qStr)
                if qid and CODE_TO_STATE[code] then
                    ns.partnerQuests[qid] = CODE_TO_STATE[code]
                end
            end
        end
        NotifyQuestViewsChanged()
    elseif msgType == "MPING" then
        local dKey, fStr, xStr, yStr = strsplit(";", body or "", 4)
        local fIdx, x, y = tonumber(fStr), tonumber(xStr), tonumber(yStr)
        if dKey and x and y and ns.ReceiveDungeonMapPing then
            ns:ReceiveDungeonMapPing(dKey, fIdx or 1, x, y, shortSender)
        end
    elseif msgType == "QLOG_CLR" then
        wipe(ns.partnerActiveQuests)
    elseif msgType == "QLOG_ADD" then
        if body and body ~= "" then
            for item in body:gmatch("([^|]+)") do
                local qStr, prog, zone, title = strsplit("^", item, 4)
                local qid = tonumber(qStr)
                if qid and title then
                    ns.partnerActiveQuests[qid] = {
                        id = qid,
                        prog = prog or "进行中",
                        zone = zone or "任务",
                        title = title,
                    }
                end
            end
        end
        NotifyQuestViewsChanged()
    elseif msgType == "QNEW" then
        local qStr, mStr, xStr, yStr, qTitle = strsplit(";", body or "", 5)
        local qid = tonumber(qStr)
        local mID, x, y = tonumber(mStr), tonumber(xStr), tonumber(yStr)
        if qid and qTitle and ns.db and ns.db.questMissAlert ~= false then
            -- 延迟 2.5 秒判定：若两人正在同一 NPC 面前先后点击接任务，不打扰！
            C_Timer.After(2.5, function()
                if ns:GetLocalQuestState(qid) == "missing" then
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
    elseif event == "GROUP_ROSTER_UPDATE" then
        if not IsInGroup() then
            ns.partnerName = nil
            wipe(ns.partnerQuests)
            wipe(ns.partnerActiveQuests)
            ns.partnerPetPct = nil
            ns.partnerHasPet = nil
            if _G.WowfHunterSuite and _G.WowfHunterSuite.RefreshPeerStatusBanner then
                _G.WowfHunterSuite:RefreshPeerStatusBanner()
            end
            NotifyQuestViewsChanged()
        else
            C_Timer.After(1.5, function() ns:SendFullCoopSync() end)
        end
    elseif event == "QUEST_ACCEPTED" then
        if IsInGroup() then
            local qid = (type(arg2) == "number" and not ns.IsSecret(arg2) and arg2)
                or (type(arg1) == "number" and not ns.IsSecret(arg1) and arg1)
                or nil
            if qid and C_QuestLog and C_QuestLog.GetTitleForQuestID then
                local okT, qTitle = pcall(C_QuestLog.GetTitleForQuestID, qid)
                if okT and qTitle and not ns.IsSecret(qTitle) and qTitle ~= "" then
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
                    SendMsg("QNEW", prefix .. FitValue("QNEW", prefix, cleanTitle))
                end
            end
        end
    elseif event == "QUEST_LOG_UPDATE" then
        if not questSyncPending then
            questSyncPending = true
            C_Timer.After(1.2, function()
                questSyncPending = false
                if IsInGroup() then
                    ns:SendQuestDigestChunks()
                    ns:SendActiveQuestLogSync()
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
                SendMsg("FD", "5")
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
                SendMsg("CTRL", sName .. ";" .. tostring(dur))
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
