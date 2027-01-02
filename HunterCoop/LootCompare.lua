local _, ns = ...

-- ============================================================================
-- [数据契约] 双猎分装比对
-- ns.myGearScores[cat] = { score, dps }  仅在该分类全部已装备物品的 GetItemInfo 已缓存后写入
-- 已装备但物品信息未缓存时，该分类保持缺席，严禁写入 { score = 0, dps = 0 }
-- EvaluateMyEquippedCategory(cat) 返回 { score, dps, itemIDs, incomplete }
-- GEAR 摘要只发送已完成扫描的分类；未完成分类由对端显示“等待同步装备数据”
-- 武器/护甲若无猎人有效属性，score 必须保持 0；禁止用装等给 classID 2/4 非饰品兜底
-- 仅 INVTYPE_TRINKET 且无纯法系/治疗词条时，才允许 modest 装等兜底（ilvl * 0.35）
-- 候选 score <= 0 时不得显示 [有提升!]，也不得推荐任一猎人需求
-- 1.60.1 的 C_Item.GetItemStats 返回等级值而非百分比：1% 暴击 = 14 rating，1% 命中 = 10 rating
-- STAT_WEIGHTS 里的 *_RATING_SHORT 必须按 rating 计分；Tooltip 百分比回退另用 PCT 权重，禁止混用
-- ============================================================================

-- 猎人升级与满级综合装备评分权重（适配《无限》1.60：精确瞄准转化智力为攻强、宠物继承装备属性与暴击）
-- GetItemStats 暴击/命中是 rating：14 rating * 1.0 = 14 分（即 1% 暴击），10 rating * 1.2 = 12 分（即 1% 命中）
local STAT_WEIGHTS = {
    ITEM_MOD_DAMAGE_PER_SECOND_SHORT   = 5.5,
    ITEM_MOD_AGILITY_SHORT             = 2.2,
    ITEM_MOD_RANGED_ATTACK_POWER_SHORT = 1.0,
    ITEM_MOD_ATTACK_POWER_SHORT        = 1.0,
    ITEM_MOD_CRIT_RATING_SHORT         = 1.0,
    ITEM_MOD_CRIT_RANGED_RATING_SHORT  = 1.0,
    ITEM_MOD_HIT_RATING_SHORT          = 1.2,
    ITEM_MOD_STAMINA_SHORT             = 0.85,
    ITEM_MOD_INTELLECT_SHORT           = 0.65,
    ITEM_MOD_SPIRIT_SHORT              = 0.20,
    ITEM_MOD_STRENGTH_SHORT            = 0.15,
}

-- Tooltip 中文行给的是百分比（致命一击的几率提高1%），与 GetItemStats 的 rating 不是同一量纲
local TOOLTIP_CRIT_PCT_WEIGHT = 14.0
local TOOLTIP_HIT_PCT_WEIGHT  = 12.0

-- 猎人可穿戴护甲与武器白名单（过滤布甲、板甲、盾牌、魔杖、锤类，避免污染无关物品Tooltip）
local HUNTER_ARMOR_SUBCLASS = {
    [0] = true, -- 杂项(戒指/项链/饰品)
    [1] = false, -- 布甲(不提示)
    [2] = true, -- 皮甲
    [3] = true, -- 锁甲(40级后猎人主甲)
}

local HUNTER_WEAPON_SUBCLASS = {
    [0]  = true, -- 单手斧
    [1]  = true, -- 双手斧
    [2]  = true, -- 弓
    [3]  = true, -- 枪械
    [6]  = true, -- 长柄武器
    [7]  = true, -- 单手剑
    [8]  = true, -- 双手剑
    [10] = true, -- 法杖
    [13] = true, -- 拳套
    [15] = true, -- 匕首
    [18] = true, -- 弩
}

-- 规范化分类 -> 固定槽位。禁止 pairs 遍历，避免 INVTYPE_WEAPON 被主手/副手别名抢先写成单槽。
local CANONICAL_CAT_ORDER = {
    "INVTYPE_HEAD",
    "INVTYPE_NECK",
    "INVTYPE_SHOULDER",
    "INVTYPE_CHEST",
    "INVTYPE_WAIST",
    "INVTYPE_LEGS",
    "INVTYPE_FEET",
    "INVTYPE_WRIST",
    "INVTYPE_HAND",
    "INVTYPE_FINGER",
    "INVTYPE_TRINKET",
    "INVTYPE_CLOAK",
    "INVTYPE_WEAPON",
    "INVTYPE_RANGED",
    "INVTYPE_2HWEAPON",
}

local CANONICAL_CAT_SLOTS = {}

local function ResolveSlotIDs()
    if next(CANONICAL_CAT_SLOTS) then
        return
    end
    local function sid(slotName)
        if GetInventorySlotInfo then
            local ok, id = pcall(GetInventorySlotInfo, slotName)
            if ok and id and not ns.IsSecret(id) then
                return id
            end
        end
        return nil
    end

    CANONICAL_CAT_SLOTS = {
        INVTYPE_HEAD      = { sid("HeadSlot") or 1 },
        INVTYPE_NECK      = { sid("NeckSlot") or 2 },
        INVTYPE_SHOULDER  = { sid("ShoulderSlot") or 3 },
        INVTYPE_CHEST     = { sid("ChestSlot") or 5 },
        INVTYPE_WAIST     = { sid("WaistSlot") or 6 },
        INVTYPE_LEGS      = { sid("LegsSlot") or 7 },
        INVTYPE_FEET      = { sid("FeetSlot") or 8 },
        INVTYPE_WRIST     = { sid("WristSlot") or 9 },
        INVTYPE_HAND      = { sid("HandsSlot") or 10 },
        INVTYPE_FINGER    = { sid("Finger0Slot") or 11, sid("Finger1Slot") or 12 },
        INVTYPE_TRINKET   = { sid("Trinket0Slot") or 13, sid("Trinket1Slot") or 14 },
        INVTYPE_CLOAK     = { sid("BackSlot") or 15 },
        INVTYPE_WEAPON    = { sid("MainHandSlot") or 16, sid("SecondaryHandSlot") or 17 },
        INVTYPE_RANGED    = { sid("RangedSlot") or 18 },
        INVTYPE_2HWEAPON  = { sid("MainHandSlot") or 16, sid("SecondaryHandSlot") or 17 },
    }
end

local function NormalizeSlotCategory(equipLoc)
    if equipLoc == "INVTYPE_ROBE" then
        return "INVTYPE_CHEST"
    elseif equipLoc == "INVTYPE_RANGEDRIGHT" then
        return "INVTYPE_RANGED"
    elseif equipLoc == "INVTYPE_WEAPONMAINHAND" or equipLoc == "INVTYPE_WEAPONOFFHAND" then
        return "INVTYPE_WEAPON"
    end
    return equipLoc
end

local function ExtractItemID(itemRef)
    if itemRef == nil or ns.IsSecret(itemRef) then
        return nil
    end
    if type(itemRef) == "number" then
        return itemRef
    end
    if type(itemRef) ~= "string" then
        return nil
    end
    local id = itemRef:match("item:(%d+)")
    return id and tonumber(id) or nil
end

local function QueryItemInfo(itemLink)
    if not itemLink or ns.IsSecret(itemLink) then
        return nil
    end
    local fn = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if not fn then
        return nil
    end
    local ok, itemName, _, quality, ilvl, _, _, _, _, equipLoc, _, _, classID, subClassID = pcall(fn, itemLink)
    if not ok or not itemName or ns.IsSecret(itemName) then
        return nil
    end
    if ns.IsSecret(quality) or ns.IsSecret(ilvl) or ns.IsSecret(equipLoc) or ns.IsSecret(classID) or ns.IsSecret(subClassID) then
        return nil
    end
    return itemName, quality, ilvl or 0, equipLoc, classID, subClassID
end

local function IsItemCached(itemLink)
    return QueryItemInfo(itemLink) ~= nil
end

local function GetItemBasicInfo(itemLink)
    local itemName, quality, ilvl, equipLoc, classID, subClassID = QueryItemInfo(itemLink)
    if not itemName or not equipLoc or equipLoc == "" then
        return nil
    end
    return quality, ilvl or 0, equipLoc, classID, subClassID
end

-- C_Item.GetItemStats 以 GlobalString 名为键；1.60.1 同时可能出现 Forever 短名与 Classic 学派名
local CASTER_HEALER_STAT_KEYS = {
    ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = true,
    ITEM_MOD_SPELL_HEALING_DONE_SHORT = true,
    ITEM_MOD_SPELL_POWER_SHORT = true,
    ITEM_MOD_SPELL_PENETRATION = true,
    ITEM_MOD_HIT_SPELL_RATING = true,
    ITEM_MOD_CRIT_SPELL_RATING = true,
    ITEM_MOD_MANA_REGENERATION = true,
    ITEM_MOD_HOLY_DAMAGE_DONE_SHORT = true,
    ITEM_MOD_FIRE_DAMAGE_DONE_SHORT = true,
    ITEM_MOD_NATURE_DAMAGE_DONE_SHORT = true,
    ITEM_MOD_FROST_DAMAGE_DONE_SHORT = true,
    ITEM_MOD_SHADOW_DAMAGE_DONE_SHORT = true,
    ITEM_MOD_ARCANE_DAMAGE_DONE_SHORT = true,
    ITEM_MOD_HOLY_SPELL_DAMAGE_DONE_SHORT = true,
    ITEM_MOD_FIRE_SPELL_DAMAGE_DONE_SHORT = true,
    ITEM_MOD_NATURE_SPELL_DAMAGE_DONE_SHORT = true,
    ITEM_MOD_FROST_SPELL_DAMAGE_DONE_SHORT = true,
    ITEM_MOD_SHADOW_SPELL_DAMAGE_DONE_SHORT = true,
    ITEM_MOD_ARCANE_SPELL_DAMAGE_DONE_SHORT = true,
}

local CASTER_HEALER_TOOLTIP_MARKERS = {
    "神圣法术",
    "暗影法术",
    "火焰法术",
    "冰霜法术",
    "自然法术",
    "奥术法术",
    "法术伤害",
    "法术强度",
    "治疗效果",
    "治疗法术",
    "法术和效果所造成的伤害",
    "法术和魔法效果",
}

local function StatsHaveCasterOrHealer(stats)
    if type(stats) ~= "table" or ns.IsSecret(stats) then
        return false
    end
    for k, v in pairs(stats) do
        if type(k) == "string" and not ns.IsSecret(k) and CASTER_HEALER_STAT_KEYS[k] then
            if type(v) == "number" and not ns.IsSecret(v) and v ~= 0 then
                return true
            end
        end
    end
    return false
end

local function TooltipHasCasterOrHealer(tooltipLines)
    if not tooltipLines or ns.IsSecret(tooltipLines) then
        return false
    end
    for _, ln in ipairs(tooltipLines) do
        local txt = ln and ln.leftText
        if txt and not ns.IsSecret(txt) and type(txt) == "string" then
            for i = 1, #CASTER_HEALER_TOOLTIP_MARKERS do
                if txt:find(CASTER_HEALER_TOOLTIP_MARKERS[i], 1, true) then
                    return true
                end
            end
        end
    end
    return false
end

local function ParseSituationalAttackPower(txt)
    if not txt or type(txt) ~= "string" then
        return nil
    end
    local sitAP = txt:match("%+(%d+)%s*对.-攻击强度")
        or txt:match("对.-攻击强度提高(%d+)")
    return sitAP and tonumber(sitAP) or nil
end

local function IsHunterRelevantGear(equipLoc, classID, subClassID)
    if equipLoc == "INVTYPE_CLOAK" or equipLoc == "INVTYPE_NECK" or equipLoc == "INVTYPE_FINGER" or equipLoc == "INVTYPE_TRINKET" then
        return true
    end
    if classID == 2 then -- Weapon
        return HUNTER_WEAPON_SUBCLASS[subClassID or -1] == true
    elseif classID == 4 then -- Armor
        return HUNTER_ARMOR_SUBCLASS[subClassID or -1] == true
    end
    return false
end

local function SafeInventoryLink(slotID)
    if not GetInventoryItemLink then
        return nil
    end
    local ok, link = pcall(GetInventoryItemLink, "player", slotID)
    if not ok or not link or ns.IsSecret(link) then
        return nil
    end
    return link
end

local function GetInventoryTooltipLines(slotID)
    if not (C_TooltipInfo and C_TooltipInfo.GetInventoryItem) then
        return nil
    end
    local ok, tipData = pcall(C_TooltipInfo.GetInventoryItem, "player", slotID)
    if not ok or not tipData or ns.IsSecret(tipData) then
        return nil
    end
    local lines = tipData.lines
    if not lines or ns.IsSecret(lines) then
        return nil
    end
    return lines
end

local function RequestItemCache(itemID)
    if not itemID or ns.IsSecret(itemID) then
        return
    end
    if C_Item and C_Item.RequestLoadItemDataByID then
        pcall(C_Item.RequestLoadItemDataByID, itemID)
    end
end

local function MarkPendingGearItem(itemID)
    if not itemID then
        return
    end
    ns._pendingGearItemIDs = ns._pendingGearItemIDs or {}
    ns._pendingGearItemIDs[itemID] = true
    RequestItemCache(itemID)
end

-- 双路属性提取：优先 GetItemStats，缺失时回退解析 Tooltip 中文属性行（兼容《无限》新增自定义词条）
local function EvaluateHunterItem(itemLink, tooltipLines)
    local quality, ilvl, equipLoc, classID, subClassID = GetItemBasicInfo(itemLink)
    if not equipLoc or not IsHunterRelevantGear(equipLoc, classID, subClassID) then
        return nil
    end
    if quality and quality < 2 then
        -- 普通白装/灰装不弹分装提示，保持清爽
        return nil
    end

    local isRanged = (equipLoc == "INVTYPE_RANGED" or equipLoc == "INVTYPE_RANGEDRIGHT")
    local isMeleeWeapon = (classID == 2 and not isRanged)
    local score = 0
    local dps = 0

    local itemStats = nil
    local getStatsFn = (C_Item and C_Item.GetItemStats) or GetItemStats
    if getStatsFn then
        local ok, stats = pcall(getStatsFn, itemLink)
        if ok and type(stats) == "table" and not ns.IsSecret(stats) then
            itemStats = stats
            for k, v in pairs(stats) do
                if type(k) == "string" and not ns.IsSecret(k) and type(v) == "number" and not ns.IsSecret(v) then
                    if k == "ITEM_MOD_DAMAGE_PER_SECOND_SHORT" then
                        dps = v
                        -- 猎人远程武器秒伤权重极高；近战武器主要做属性杖，不把近战秒伤算进核心分以防误导
                        if isRanged then
                            score = score + v * 6.5
                        end
                    elseif STAT_WEIGHTS[k] then
                        score = score + v * STAT_WEIGHTS[k]
                    end
                end
            end
        end
    end

    -- Tooltip 文本补充解析（针对绿字“装备：提高攻击强度 X 点”或《无限》新装备）
    if tooltipLines and not ns.IsSecret(tooltipLines) then
        local parsedFromStats = (score > 0)
        for _, ln in ipairs(tooltipLines) do
            local txt = ln and ln.leftText
            if txt and not ns.IsSecret(txt) and type(txt) == "string" then
                if dps == 0 then
                    local mDps = txt:match("每秒伤害%s*([%d%.]+)")
                    if mDps then
                        dps = tonumber(mDps) or 0
                        if isRanged then
                            score = score + dps * 6.5
                        end
                    end
                end
                if not parsedFromStats then
                    local agi = txt:match("%+(%d+)%s*敏捷")
                    if agi then score = score + tonumber(agi) * 2.2 end
                    local sta = txt:match("%+(%d+)%s*耐力")
                    if sta then score = score + tonumber(sta) * 0.85 end
                    local int = txt:match("%+(%d+)%s*智力")
                    if int then score = score + tonumber(int) * 0.65 end
                    -- 仅在 GetItemStats 未给出分数时解析 Tooltip 百分比，避免与 rating 权重叠算
                    local critPct = txt:match("致命一击的几率提高(%d+)%%")
                        or txt:match("%+(%d+)%%%s*暴击")
                    if critPct then
                        score = score + tonumber(critPct) * TOOLTIP_CRIT_PCT_WEIGHT
                    end
                    local hitPct = txt:match("击中目标的几率提高(%d+)%%")
                        or txt:match("%+(%d+)%%%s*命中")
                    if hitPct then
                        score = score + tonumber(hitPct) * TOOLTIP_HIT_PCT_WEIGHT
                    end
                end
                -- 条件攻强（对人形/野兽/亡灵/恶魔）只给情境权重，避免压过无条件攻强
                local sitAP = ParseSituationalAttackPower(txt)
                if sitAP then
                    score = score + sitAP * 0.25
                elseif not parsedFromStats then
                    local greenAP = txt:match("攻击强度提高(%d+)") or txt:match("%+(%d+)%s*远程攻击强度") or txt:match("%+(%d+)%s*攻击强度")
                    if greenAP then
                        score = score + tonumber(greenAP) * 1.0
                    end
                end
            end
        end
    end

    -- 装等兜底只给无常规绿白字、且无法系/治疗词条的主动饰品；武器与护甲零猎人属性必须保持 0
    if score <= 0.1 and ilvl > 0 and equipLoc == "INVTYPE_TRINKET" then
        if not StatsHaveCasterOrHealer(itemStats) and not TooltipHasCasterOrHealer(tooltipLines) then
            score = ilvl * 0.35
        end
    end

    if isMeleeWeapon and equipLoc == "INVTYPE_WEAPON" then
        -- 单手武器仅占双手属性一半槽位
        score = score
    end

    return {
        cat = NormalizeSlotCategory(equipLoc),
        equipLoc = equipLoc,
        itemID = ExtractItemID(itemLink),
        score = math.floor(score * 10 + 0.5) / 10,
        dps = math.floor(dps * 10 + 0.5) / 10,
        isRanged = isRanged,
    }
end

ns.myGearScores = {}      -- [cat] = { score, dps }
ns.partnerGearScores = {} -- [cat] = { score, dps }
ns._pendingGearItemIDs = {}
ns._gearScanIncomplete = false

function ns:EvaluateMyEquippedCategory(lookupCat)
    ResolveSlotIDs()
    local cat = NormalizeSlotCategory(lookupCat)
    if lookupCat == "INVTYPE_2HWEAPON" then
        cat = "INVTYPE_2HWEAPON"
    end
    local slots = CANONICAL_CAT_SLOTS[cat]
    if not slots then
        return nil
    end

    local itemIDs = {}
    local incomplete = false
    local slotScores = {}
    local slotDps = {}

    for i, slotID in ipairs(slots) do
        local link = SafeInventoryLink(slotID)
        if not link then
            slotScores[i] = 0
            slotDps[i] = 0
        else
            local itemID = ExtractItemID(link)
            if itemID then
                itemIDs[#itemIDs + 1] = itemID
            end
            if not IsItemCached(link) then
                incomplete = true
                MarkPendingGearItem(itemID)
            else
                local eval = EvaluateHunterItem(link, GetInventoryTooltipLines(slotID))
                slotScores[i] = eval and eval.score or 0
                slotDps[i] = eval and eval.dps or 0
            end
        end
    end

    if incomplete then
        self._gearScanIncomplete = true
        return {
            score = nil,
            dps = nil,
            itemIDs = itemIDs,
            incomplete = true,
            cat = cat,
        }
    end

    local score = 0
    local dps = 0
    if cat == "INVTYPE_2HWEAPON" then
        for i = 1, #slots do
            score = score + (slotScores[i] or 0)
        end
        dps = 0
    else
        local weakestScore = nil
        local weakestDps = 0
        for i = 1, #slots do
            local sc = slotScores[i] or 0
            local dp = slotDps[i] or 0
            if weakestScore == nil or sc < weakestScore then
                weakestScore = sc
                weakestDps = dp
            end
        end
        score = weakestScore or 0
        dps = weakestDps or 0
    end

    local result = {
        score = score,
        dps = dps,
        itemIDs = itemIDs,
        incomplete = false,
        cat = cat,
    }
    self.myGearScores[cat] = { score = score, dps = dps }
    return result
end

function ns:ScanMyEquippedGear()
    ResolveSlotIDs()
    wipe(self.myGearScores)
    wipe(self._pendingGearItemIDs)
    self._gearScanIncomplete = false

    for i = 1, #CANONICAL_CAT_ORDER do
        local cat = CANONICAL_CAT_ORDER[i]
        local result = self:EvaluateMyEquippedCategory(cat)
        if result and result.incomplete then
            self.myGearScores[cat] = nil
            self._gearScanIncomplete = true
        end
    end
end

function ns:SerializeMyGearDigest()
    self:ScanMyEquippedGear()
    local parts = {}
    for i = 1, #CANONICAL_CAT_ORDER do
        local cat = CANONICAL_CAT_ORDER[i]
        local v = self.myGearScores[cat]
        if v then
            local shortKey = cat:gsub("^INVTYPE_", "")
            parts[#parts + 1] = string.format("%s:%.1f:%.1f", shortKey, v.score or 0, v.dps or 0)
        end
    end
    return table.concat(parts, ",")
end

function ns:ApplyPartnerGearDigest(digest, append)
    if not append then
        wipe(self.partnerGearScores)
    end
    if not digest or digest == "" then
        return
    end
    for token in digest:gmatch("([^,]+)") do
        local shortKey, scStr, dpsStr = strsplit(":", token)
        if shortKey and scStr then
            self.partnerGearScores["INVTYPE_" .. shortKey] = {
                score = tonumber(scStr) or 0,
                dps = tonumber(dpsStr) or 0,
            }
        end
    end
end

local function ItemIDsContain(itemIDs, itemID)
    if not itemIDs or not itemID then
        return false
    end
    for i = 1, #itemIDs do
        if itemIDs[i] == itemID then
            return true
        end
    end
    return false
end

local function FormatUpgradeLine(whoName, roleIcon, itemEval, curEntry, opts)
    opts = opts or {}
    if opts.incomplete then
        return string.format("%s %s：|cff888892正在读取已装备物品|r", roleIcon, whoName)
    end
    if not curEntry then
        return string.format("%s %s：|cff888892等待同步装备数据|r", roleIcon, whoName)
    end
    local diffScore = itemEval.score - (curEntry.score or 0)
    local diffDps = (itemEval.dps or 0) - (curEntry.dps or 0)
    if opts.sameItem and math.abs(diffScore) < 0.5 and math.abs(diffDps) < 0.2 then
        return string.format("%s %s：|cffc8c8d0已装备同款 (%+.1f)|r", roleIcon, whoName, diffScore), diffScore
    end
    if (itemEval.score or 0) <= 0 then
        return string.format("%s %s：|cff8e8e96无猎人有效属性|r", roleIcon, whoName), 0
    end
    if itemEval.isRanged and itemEval.dps > 0 then
        if diffDps >= 0.4 or diffScore >= 2.5 then
            return string.format("%s %s：|cff5ce67e秒伤 %+.1f / 综合 %+.1f [优先拿!]|r", roleIcon, whoName, diffDps, diffScore), diffScore
        elseif math.abs(diffDps) < 0.4 and math.abs(diffScore) < 2.0 then
            return string.format("%s %s：|cffc8c8d0与当前弓枪相近 (%+.1f)|r", roleIcon, whoName, diffScore), diffScore
        else
            return string.format("%s %s：|cff8e8e96已穿更好 (秒伤 %.1f)|r", roleIcon, whoName, curEntry.dps or 0), diffScore
        end
    end

    if diffScore >= 2.0 then
        return string.format("%s %s：|cff5ce67e猎人评分 %+.1f [有提升!]|r", roleIcon, whoName, diffScore), diffScore
    elseif diffScore > -1.5 then
        return string.format("%s %s：|cffc8c8d0属性持平 (%+.1f)|r", roleIcon, whoName, diffScore), diffScore
    else
        return string.format("%s %s：|cff8e8e96已穿更好 (%+.1f)|r", roleIcon, whoName, diffScore), diffScore
    end
end

function ns:ComputeLootVerdict(itemLink, tooltipLines)
    local eval = EvaluateHunterItem(itemLink, tooltipLines)
    if not eval then
        return nil
    end

    local lookupCat = (eval.equipLoc == "INVTYPE_2HWEAPON") and "INVTYPE_2HWEAPON" or eval.cat
    local live = self:EvaluateMyEquippedCategory(lookupCat)
    local myIncomplete = live and live.incomplete
    local myCur = nil
    if live and not live.incomplete then
        myCur = live
    end
    local pCur = self.partnerName and self.partnerGearScores[lookupCat] or nil
    local sameItem = live and ItemIDsContain(live.itemIDs, eval.itemID or ExtractItemID(itemLink))

    local myRole = self:GetMyRole()
    local myIcon = (myRole == "sniper") and ns.ICONS.SPIDER or ns.ICONS.BEAR
    local pRole = self.partnerRole or (myRole == "tank" and "sniper" or "tank")
    local pIcon = (pRole == "sniper") and ns.ICONS.SPIDER or ns.ICONS.BEAR
    local myShort = ns.ShortPlayerName(UnitName("player")) or "我"
    local pShort = self.partnerName or (myRole == "tank" and "郝无聊" or "郝漂亮")

    local myText, myDiff = FormatUpgradeLine(myShort .. "(我)", myIcon, eval, myCur, {
        incomplete = myIncomplete,
        sameItem = sameItem,
    })
    local pText, pDiff = FormatUpgradeLine(pShort, pIcon, eval, pCur)
    if myIncomplete then
        myDiff = 0
    else
        myDiff = myDiff or 0
    end

    local recSuffix = ""
    local rollBadge = ""
    if myIncomplete then
        rollBadge = "|cff888892正在读取已装备物品|r"
    elseif (eval.score or 0) <= 0 then
        recSuffix = ""
        rollBadge = "|cff9a9aa4无猎人有效属性 · 贪婪卖店|r"
    elseif pCur and pDiff then
        if myDiff >= 2.0 and myDiff > pDiff + 2.0 then
            recSuffix = "  |cffffd100-> 推荐归你|r"
            rollBadge = string.format("|cff5ce67e推荐你需求 (%+.1f)|r  |cff9a9aa4(%s %+.1f)|r", myDiff, pShort, pDiff)
        elseif pDiff >= 2.0 and pDiff > myDiff + 2.0 then
            recSuffix = "  |cff66ffbb-> 推荐让给" .. pShort .. "|r"
            rollBadge = string.format("|cff66ccff推荐让给 %s (%+.1f)|r  |cff9a9aa4(你 %+.1f)|r", pShort, pDiff, myDiff)
        elseif myDiff >= 2.0 and pDiff >= 2.0 then
            recSuffix = "  |cffffd100-> 双人皆有提升|r"
            rollBadge = string.format("|cffffd100双人皆提升：你 %+.1f / %s %+.1f|r", myDiff, pShort, pDiff)
        else
            rollBadge = "|cff9a9aa4双人皆无提升 · 贪婪卖店|r"
        end
    else
        if myDiff >= 2.0 then
            rollBadge = string.format("|cff5ce67e对你有提升 (%+.1f) · 建议需求|r", myDiff)
        else
            rollBadge = string.format("|cff9a9aa4对你无提升 (%+.1f) · 贪婪卖店|r", myDiff)
        end
    end

    return {
        eval = eval,
        myText = myText,
        pText = pText,
        recSuffix = recSuffix,
        rollBadge = rollBadge,
    }
end

local function AttachRollFrameBadge(rollID, badgeText)
    for i = 1, 8 do
        local gf = _G["GroupLootFrame" .. i]
        if gf and gf:IsShown() and gf.rollID == rollID then
            if not gf._hcLootBadge then
                local b = CreateFrame("Frame", nil, gf)
                b:SetHeight(20)
                b:SetPoint("BOTTOMLEFT", gf, "TOPLEFT", 4, 2)
                b:SetPoint("BOTTOMRIGHT", gf, "TOPRIGHT", -4, 2)
                local bg = b:CreateTexture(nil, "BACKGROUND")
                bg:SetAllPoints(b)
                bg:SetColorTexture(0.06, 0.07, 0.09, 0.92)
                local line = b:CreateTexture(nil, "BORDER")
                line:SetHeight(1)
                line:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 0, 0)
                line:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, 0)
                line:SetColorTexture(0.85, 0.68, 0.20, 0.75)
                local txt = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
                txt:SetPoint("CENTER", b, "CENTER", 0, 0)
                ns.ApplySoftShadow(txt)
                b.txt = txt
                gf:HookScript("OnHide", function() b:Hide() end)
                gf._hcLootBadge = b
            end
            gf._hcLootBadge.txt:SetText(badgeText)
            gf._hcLootBadge:Show()
            return true
        end
    end
    return false
end

function ns:RunDebugLootTest()
    local testLink = (GetInventoryItemLink and (GetInventoryItemLink("player", 18) or GetInventoryItemLink("player", 5) or GetInventoryItemLink("player", 16))) or nil
    if testLink and not ns.IsSecret(testLink) then
        local v = self:ComputeLootVerdict(testLink, nil)
        if v then
            self:Print(string.format("[分装模拟] %s -> %s", testLink, v.rollBadge))
            if self.ShowBannerNotice then
                self:ShowBannerNotice("分装建议模拟：" .. v.rollBadge, "info", 4.5, "Interface\\Icons\\INV_Misc_Coin_01")
            end
            return
        end
    end
    if self.ShowBannerNotice then
        self:ShowBannerNotice("分装建议模拟：|cff66ccff推荐让给 郝无聊 (+14.2)|r  |cff9a9aa4(你 +1.8)|r", "info", 4.5, "Interface\\Icons\\INV_Misc_Coin_01")
    end
end

local gearRescanScheduled = false
local gearRescanNeedSync = false

local function ScheduleGearCacheRescan(syncPartner)
    if syncPartner then
        gearRescanNeedSync = true
    end
    if gearRescanScheduled then
        return
    end
    gearRescanScheduled = true
    local function run()
        gearRescanScheduled = false
        local shouldSync = gearRescanNeedSync
        gearRescanNeedSync = false
        ns:ScanMyEquippedGear()
        if shouldSync and ns.SendGearSync then
            ns:SendGearSync()
        end
    end
    if C_Timer and C_Timer.After then
        C_Timer.After(0.35, run)
    else
        run()
    end
end

function ns:InitLootCompare()
    self:ScanMyEquippedGear()

    local eqFrame = CreateFrame("Frame")
    eqFrame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
    eqFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
    eqFrame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
    eqFrame:RegisterEvent("START_LOOT_ROLL")
    eqFrame:SetScript("OnEvent", function(_, event, arg1)
        if event == "PLAYER_EQUIPMENT_CHANGED" then
            local function afterEquip()
                ns:ScanMyEquippedGear()
                if ns.SendGearSync then
                    ns:SendGearSync()
                end
            end
            if C_Timer and C_Timer.After then
                C_Timer.After(0.5, afterEquip)
            else
                afterEquip()
            end
        elseif event == "PLAYER_ENTERING_WORLD" then
            ScheduleGearCacheRescan(true)
        elseif event == "GET_ITEM_INFO_RECEIVED" then
            local itemID = arg1
            if itemID and not ns.IsSecret(itemID) then
                itemID = tonumber(itemID) or itemID
                if ns._pendingGearItemIDs and ns._pendingGearItemIDs[itemID] then
                    ScheduleGearCacheRescan(true)
                elseif ns._gearScanIncomplete then
                    ScheduleGearCacheRescan(true)
                end
            end
        elseif event == "START_LOOT_ROLL" then
            if not (ns.db and ns.db.enabled and ns.db.lootCompare) then
                return
            end
            local rollID = tonumber(arg1)
            if not rollID or not GetLootRollItemLink then
                return
            end
            C_Timer.After(0.15, function()
                local ok, link = pcall(GetLootRollItemLink, rollID)
                if not ok or not link or ns.IsSecret(link) then
                    return
                end
                local tipLines = nil
                if C_TooltipInfo and C_TooltipInfo.GetLootRollItem then
                    local okT, tData = pcall(C_TooltipInfo.GetLootRollItem, rollID)
                    if okT and tData and not ns.IsSecret(tData) then
                        tipLines = tData.lines
                    end
                end
                local verdict = ns:ComputeLootVerdict(link, tipLines)
                if verdict then
                    AttachRollFrameBadge(rollID, verdict.rollBadge)
                    ns:Print(string.format("掉落分装建议：%s -> %s", link, verdict.rollBadge))
                end
            end)
        end
    end)

    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
            if not (ns.db and ns.db.enabled and ns.db.lootCompare) then
                return
            end
            if not tooltip or not data or ns.IsSecret(data) then
                return
            end
            if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then
                return
            end

            local itemLink = nil
            if tooltip.GetItem then
                local ok, _, link = pcall(tooltip.GetItem, tooltip)
                if ok and link and not ns.IsSecret(link) then
                    itemLink = link
                end
            end
            if not itemLink and data.hyperlink and not ns.IsSecret(data.hyperlink) then
                itemLink = data.hyperlink
            end
            if not itemLink then
                return
            end

            local verdict = ns:ComputeLootVerdict(itemLink, data.lines)
            if not verdict then
                return
            end

            tooltip:AddLine(" ")
            tooltip:AddLine("|cffffd100[双猎分装比对]|r" .. verdict.recSuffix)
            tooltip:AddLine(verdict.myText)
            if ns.partnerName then
                tooltip:AddLine(verdict.pText)
            end
            tooltip:Show()
        end)
    end
end
