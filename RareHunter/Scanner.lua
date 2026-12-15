local _, ns = ...

local WATCHED_TARGET_UNITS = {
    party1 = "队友目标",
    party2 = "队友目标",
    party3 = "队友目标",
    party4 = "队友目标",
    pet = "宠物目标",
    party1pet = "队友宠目标",
}

local function CheckUnit(unit, source, retryCount)
    if not ns.db or not ns.db.enabled then
        return
    end
    if not unit or not UnitExists(unit) then
        return
    end

    local guid = UnitGUID(unit)
    local name = UnitName(unit)
    if not guid or ns.IsSecret(guid) or ns.IsSecret(name) then
        return
    end

    if UnitIsPlayer(unit) or UnitPlayerControlled(unit) then
        return
    end

    local npcID = ns.ParseNpcID(guid)
    local dbEntry = (npcID and ns.MOB_DB) and ns.MOB_DB[npcID] or nil

    -- 若客户端首次遇怪暂返回“未知目标”(UNKNOWNOBJECT)，优先用内置词库真名，否则延迟 0.25s 重试而绝不提前锁死 GUID
    if ns.IsUnknownName(name) then
        if dbEntry and not ns.IsUnknownName(dbEntry.name) then
            name = dbEntry.name
        else
            local tries = (retryCount or 0) + 1
            if tries <= 5 then
                C_Timer.After(0.25, function()
                    CheckUnit(unit, source, tries)
                end)
            end
            return
        end
    elseif dbEntry and dbEntry.name ~= name then
        -- 严格校验实名一致，杜绝任何 ID 重用或映射串名导致低级怪误报
        dbEntry = nil
    end

    local classification = UnitClassification(unit)
    if ns.IsSecret(classification) then
        classification = nil
    end

    local level = UnitLevel(unit)
    if ns.IsSecret(level) then
        level = -1
    end

    local isRareClass = (classification == "rare" or classification == "rareelite")
    local alertKind = nil

    if dbEntry then
        alertKind = ns:GetEffectiveKind(dbEntry, level)
    end
    if not alertKind and isRareClass then
        alertKind = "rare"
    end

    -- 动态野外骷髅/红名越级精英预警：野外非副本中，主动攻击的红名精英且高出玩家 >=5 级（或 ?? 骷髅级）才报高危
    if not alertKind and not IsInInstance() and (classification == "elite" or classification == "worldboss") then
        local canAtk = UnitCanAttack and UnitCanAttack("player", unit)
        local react = UnitReaction and UnitReaction("player", unit) or 4
        if not ns.IsSecret(canAtk) and not ns.IsSecret(react) and canAtk and react <= 3 then
            local myLvl = UnitLevel("player") or 16
            if level == -1 or (level > 0 and level >= myLvl + 5) then
                alertKind = "danger"
            end
        end
    end

    if not alertKind then
        return
    end

    if UnitIsDead(unit) then
        if isRareClass or alertKind == "tame" then
            ns:NotifyDeadRare(guid, name)
        end
        return
    end

    local creatureType = UnitCreatureType(unit)
    if ns.IsSecret(creatureType) then
        creatureType = nil
    end

    local creatureFamily = UnitCreatureFamily and UnitCreatureFamily(unit) or nil
    if ns.IsSecret(creatureFamily) then
        creatureFamily = nil
    end

    ns:TriggerRareFound({
        guid = guid,
        npcID = npcID,
        name = name,
        level = level,
        classification = classification or "rare",
        creatureType = creatureType,
        creatureFamily = creatureFamily,
        alertKind = alertKind,
        source = source,
    })
end

local function CheckVignette(vignetteGUID, onMinimap)
    if not ns.db or not ns.db.enabled then
        return
    end
    if not onMinimap or not vignetteGUID or ns.IsSecret(vignetteGUID) then
        return
    end
    if not (C_VignetteInfo and C_VignetteInfo.GetVignetteInfo) then
        return
    end

    local vInfo = C_VignetteInfo.GetVignetteInfo(vignetteGUID)
    if not vInfo or ns.IsSecret(vInfo) then
        return
    end

    local objGUID = vInfo.objectGUID
    local name = vInfo.name
    if not objGUID or ns.IsSecret(objGUID) or ns.IsSecret(name) then
        return
    end

    local npcID = ns.ParseNpcID(objGUID)
    if not npcID then
        return
    end

    if ns.IsUnknownName(name) then
        local dbEntry = ns.MOB_DB and ns.MOB_DB[npcID] or nil
        if dbEntry and not ns.IsUnknownName(dbEntry.name) then
            name = dbEntry.name
        else
            return
        end
    end

    ns:TriggerRareFound({
        guid = objGUID,
        npcID = npcID,
        name = name,
        level = -1,
        classification = "rare",
        creatureType = nil,
        source = "小地图星标",
    })
end

local scannerFrame = CreateFrame("Frame")
scannerFrame:RegisterEvent("NAME_PLATE_UNIT_ADDED")
scannerFrame:RegisterEvent("UNIT_NAME_UPDATE")
scannerFrame:RegisterEvent("UPDATE_MOUSEOVER_UNIT")
scannerFrame:RegisterEvent("PLAYER_TARGET_CHANGED")
scannerFrame:RegisterEvent("UNIT_TARGET")
scannerFrame:RegisterEvent("VIGNETTE_MINIMAP_UPDATED")

scannerFrame:SetScript("OnEvent", function(_, event, arg1, arg2)
    if event == "NAME_PLATE_UNIT_ADDED" then
        CheckUnit(arg1, "姓名板")
    elseif event == "UNIT_NAME_UPDATE" then
        if arg1 and not ns.IsSecret(arg1) and type(arg1) == "string" and (arg1:find("^nameplate") or arg1 == "target" or arg1 == "mouseover") then
            CheckUnit(arg1, "姓名板")
        end
    elseif event == "UPDATE_MOUSEOVER_UNIT" then
        CheckUnit("mouseover", "鼠标悬停")
    elseif event == "PLAYER_TARGET_CHANGED" then
        CheckUnit("target", "当前目标")
    elseif event == "UNIT_TARGET" then
        local srcLabel = arg1 and WATCHED_TARGET_UNITS[arg1]
        if srcLabel then
            CheckUnit(arg1 .. "target", srcLabel)
        end
    elseif event == "VIGNETTE_MINIMAP_UPDATED" then
        CheckVignette(arg1, arg2)
    end
end)
