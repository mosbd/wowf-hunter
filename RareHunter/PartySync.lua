local _, ns = ...

local PREFIX = "RareHunter"
local PROTO_VER = "1"
local ADDON_VER = "0.9.0" -- 必须与 RareHunter.toc 的 Version 一致（validate.py 强制）
local MAX_ADDON_MESSAGE_BYTES = 255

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

ns.syncedPeers = {}

if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
    C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
end

local function GetSyncChannel()
    if LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) and IsInInstance() then
        return "INSTANCE_CHAT"
    elseif IsInRaid() then
        return "RAID"
    elseif IsInGroup() then
        return "PARTY"
    end
    return nil
end

local function SafeField(v)
    if v == nil or v == "" then
        return "-"
    end
    return tostring(v):gsub("[\t\r\n]", " ")
end

local function UnpackField(v)
    if not v or v == "-" or v == "" then
        return nil
    end
    return v
end

local function SendPacket(msgType, ...)
    if not (C_ChatInfo and C_ChatInfo.SendAddonMessage) then
        return false
    end
    local channel = GetSyncChannel()
    if not channel then
        return false
    end
    local parts = { PROTO_VER, msgType }
    for i = 1, select("#", ...) do
        parts[#parts + 1] = SafeField(select(i, ...))
    end
    local payload = table.concat(parts, "\t")
    if #payload > MAX_ADDON_MESSAGE_BYTES then
        return false
    end
    local ok, sent = pcall(C_ChatInfo.SendAddonMessage, PREFIX, payload, channel)
    return ok and IsAddonSendSuccess(sent)
end

function ns:SendSyncPing()
    if not IsInGroup() then
        wipe(self.syncedPeers)
        return
    end
    SendPacket("PING", ADDON_VER)
end

function ns:BroadcastRareToPeers(info, locText, isSyncTest)
    if not info or info.fromPeer then
        return false
    end
    return SendPacket(
        isSyncTest and "TEST" or "FOUND",
        info.npcID or 0,
        info.name,
        info.level or -1,
        info.classification or "rare",
        info.creatureType,
        info.creatureFamily,
        info.alertKind or "rare",
        locText,
        info.radarDirection
    )
end

function ns:BroadcastWaypointToPeers(uiMapID, x, y, name)
    if not uiMapID or not x or not y then
        return false
    end
    return SendPacket("WAYPOINT", uiMapID, string.format("%.1f", x), string.format("%.1f", y), name or "稀有目标")
end

function ns:GetSyncStatusText()
    local names = {}
    for peer, ver in pairs(self.syncedPeers) do
        names[#names + 1] = peer .. "(v" .. ver .. ")"
    end
    if #names > 0 then
        return "|cff00ff00已互联:" .. table.concat(names, ",") .. "|r"
    elseif IsInGroup() then
        return "|cffffaa00组队中(等待队友加载插件)|r"
    else
        return "|cffaaaaaa未组队|r"
    end
end

local function OnAddonMessage(prefix, msg, channel, sender)
    if prefix ~= PREFIX then
        return
    end
    if not msg or not sender or ns.IsSecret(msg) or ns.IsSecret(sender) then
        return
    end

    local shortSender = ns.ShortPlayerName(sender)
    local myName = ns.ShortPlayerName(UnitName("player"))
    if shortSender == myName then
        return
    end

    local ver, msgType, a1, a2, a3, a4, a5, a6, a7, a8, a9 = strsplit("\t", msg)
    if ver ~= PROTO_VER then
        return
    end

    if msgType == "PING" then
        ns.syncedPeers[shortSender] = UnpackField(a1) or ADDON_VER
        SendPacket("PONG", ADDON_VER)
        if _G.WowfHunterSuite and _G.WowfHunterSuite.RefreshPeerStatusBanner then _G.WowfHunterSuite:RefreshPeerStatusBanner() end
    elseif msgType == "PONG" then
        ns.syncedPeers[shortSender] = UnpackField(a1) or ADDON_VER
        if _G.WowfHunterSuite and _G.WowfHunterSuite.RefreshPeerStatusBanner then _G.WowfHunterSuite:RefreshPeerStatusBanner() end
    elseif msgType == "WAYPOINT" then
        ns.syncedPeers[shortSender] = ns.syncedPeers[shortSender] or ADDON_VER
        local mapID = tonumber(UnpackField(a1) or "0")
        local x = tonumber(UnpackField(a2) or "")
        local y = tonumber(UnpackField(a3) or "")
        local name = UnpackField(a4) or "稀有目标"
        if mapID and mapID > 0 and x and y and ns.SetRareWaypoint then
            ns:SetRareWaypoint(mapID, x, y, name, false, shortSender)
        end
    elseif msgType == "FOUND" or msgType == "TEST" then
        ns.syncedPeers[shortSender] = ns.syncedPeers[shortSender] or ADDON_VER
        local npcID = tonumber(UnpackField(a1) or "0") or 0
        local name = UnpackField(a2)
        if ns.IsUnknownName(name) then
            return
        end
        local level = tonumber(UnpackField(a3) or "-1") or -1
        local classification = UnpackField(a4) or "rare"
        local creatureType = UnpackField(a5)
        local creatureFamily = UnpackField(a6)
        local alertKind = UnpackField(a7) or "rare"
        local peerLoc = UnpackField(a8)
        local radarDir = UnpackField(a9)

        ns:TriggerRareFound({
            guid = (msgType == "TEST" and ("SyncTest-" .. tostring(GetTime()))) or ("Peer-" .. tostring(npcID) .. "-" .. name),
            npcID = (npcID > 0) and npcID or nil,
            name = name,
            level = level,
            classification = classification,
            creatureType = creatureType,
            creatureFamily = creatureFamily,
            alertKind = alertKind,
            radarDirection = radarDir,
            peerLoc = peerLoc,
            fromPeer = shortSender,
            source = "队友[" .. shortSender .. "]共享",
        }, {
            isTest = (msgType == "TEST"),
            announceParty = false, -- 发现者已发过小队消息，接收端绝不重复刷屏
        })
    end
end

local syncFrame = CreateFrame("Frame")
syncFrame:RegisterEvent("CHAT_MSG_ADDON")
syncFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
syncFrame:RegisterEvent("GROUP_ROSTER_UPDATE")
syncFrame:SetScript("OnEvent", function(_, event, ...)
    if event == "CHAT_MSG_ADDON" then
        OnAddonMessage(...)
    elseif event == "PLAYER_ENTERING_WORLD" or event == "GROUP_ROSTER_UPDATE" then
        if not IsInGroup() then
            wipe(ns.syncedPeers)
        else
            C_Timer.After(1.5, function()
                ns:SendSyncPing()
            end)
        end
    end
end)
