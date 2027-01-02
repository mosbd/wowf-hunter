import unittest
from pathlib import Path

from lupa import LuaRuntime

REPO_ROOT = Path(__file__).resolve().parents[1]


LOOT_STUBS = r"""
HunterCoopDB = { enabled = true, lootCompare = true, role = "tank" }
SlashCmdList = {}
wipe = function(t) for k in pairs(t) do t[k] = nil end end
strtrim = function(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
strsplit = function(sep, s, limit)
    local out, start, count = {}, 1, 1
    s = tostring(s or "")
    while true do
        if limit and count >= limit then
            out[#out + 1] = s:sub(start)
            break
        end
        local i, j = s:find(sep, start, true)
        if not i then
            out[#out + 1] = s:sub(start)
            break
        end
        out[#out + 1] = s:sub(start, i - 1)
        start = j + 1
        count = count + 1
    end
    return table.unpack(out)
end

created_frames = {}
CreateFrame = function()
    local f = { events = {}, scripts = {} }
    function f:RegisterEvent(event) self.events[event] = true end
    function f:SetScript(kind, fn) self.scripts[kind] = fn end
    created_frames[#created_frames + 1] = f
    return f
end

timers = {}
C_Timer = {
    After = function(_, fn)
        timers[#timers + 1] = fn
    end,
}
function flush_timers()
    local pending = timers
    timers = {}
    for i = 1, #pending do
        pending[i]()
    end
end
function fire_event(event, arg1)
    for i = 1, #created_frames do
        local f = created_frames[i]
        if f.events[event] and f.scripts.OnEvent then
            f.scripts.OnEvent(f, event, arg1)
        end
    end
end

UnitName = function() return "郝漂亮" end
GetTime = function() return 10 end

SLOT_IDS = {
    HeadSlot = 1, NeckSlot = 2, ShoulderSlot = 3, ChestSlot = 5, WaistSlot = 6,
    LegsSlot = 7, FeetSlot = 8, WristSlot = 9, HandsSlot = 10, Finger0Slot = 11,
    Finger1Slot = 12, Trinket0Slot = 13, Trinket1Slot = 14, BackSlot = 15,
    MainHandSlot = 16, SecondaryHandSlot = 17, RangedSlot = 18,
}
GetInventorySlotInfo = function(name) return SLOT_IDS[name] end

equipped_links = {}
item_cache_ready = true
requested_item_ids = {}
item_db = {}
item_stats = {}

function reset_gear_world()
    equipped_links = {}
    item_cache_ready = true
    uncached_links = {}
    requested_item_ids = {}
    item_db = {}
    item_stats = {}
    timers = {}
end

function register_item(itemID, name, quality, ilvl, equipLoc, classID, subClassID, stats)
    item_db[itemID] = {
        name = name,
        quality = quality,
        ilvl = ilvl,
        equipLoc = equipLoc,
        classID = classID,
        subClassID = subClassID,
    }
    item_stats[itemID] = stats or {}
end

function make_link(itemID, uniqueID)
    local info = item_db[itemID]
    local name = info and info.name or ("item" .. tostring(itemID))
    uniqueID = uniqueID or 0
    return "|cff1eff00|Hitem:" .. tostring(itemID) .. ":0:0:0:0:0:0:" .. tostring(uniqueID) .. "|h[" .. name .. "]|h|r"
end

GetInventoryItemLink = function(_, slotID)
    return equipped_links[slotID]
end

uncached_links = {}

local function lookup_item(itemRef)
    if type(itemRef) == "number" then
        return item_db[itemRef], itemRef
    end
    local id = tonumber(tostring(itemRef or ""):match("item:(%d+)"))
    if id then
        return item_db[id], id
    end
    return nil, nil
end

local function link_is_cached(itemRef)
    if not item_cache_ready then
        return false
    end
    if type(itemRef) == "string" and uncached_links[itemRef] then
        return false
    end
    return true
end

GetItemInfo = function(itemRef)
    if not link_is_cached(itemRef) then
        return nil
    end
    local info, itemID = lookup_item(itemRef)
    if not info then
        return nil
    end
    return info.name, make_link(itemID), info.quality, info.ilvl, 30,
        "Weapon", "Crossbow", 1, info.equipLoc, 1, 0, info.classID, info.subClassID
end

GetItemStats = function(itemRef)
    if not link_is_cached(itemRef) then
        return nil
    end
    local _, itemID = lookup_item(itemRef)
    if not itemID then
        return nil
    end
    return item_stats[itemID]
end

C_Item = {
    GetItemInfo = GetItemInfo,
    GetItemStats = GetItemStats,
    RequestLoadItemDataByID = function(itemID)
        requested_item_ids[itemID] = true
    end,
}

gear_sync_calls = 0
"""


CROSSBOW_ID = 13038
MH_SWORD_ID = 22001
OH_SWORD_ID = 22002


def _load_loot_compare():
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(LOOT_STUBS)
    lua.execute("ns = {}")
    loader = lua.eval("function(path, ns) assert(loadfile(path))(nil, ns) end")
    loader(str(REPO_ROOT / "HunterCoop" / "Core.lua"), lua.globals().ns)
    loader(str(REPO_ROOT / "HunterCoop" / "LootCompare.lua"), lua.globals().ns)
    lua.execute("ns.db = HunterCoopDB")
    lua.execute(
        """
        ns.SendGearSync = function()
            gear_sync_calls = gear_sync_calls + 1
        end
        """
    )
    return lua, lua.globals().ns


def _setup_crossbow_world(lua, cached=True, equipped=True):
    lua.execute("reset_gear_world()")
    lua.execute(
        f"""
        register_item({CROSSBOW_ID}, "迅捷之风", 3, 35, "INVTYPE_RANGEDRIGHT", 2, 18, {{
            ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 21.25,
            ITEM_MOD_AGILITY_SHORT = 7,
        }})
        """
    )
    if equipped:
        lua.execute(f'equipped_links[18] = make_link({CROSSBOW_ID}, 77)')
    lua.execute(f"item_cache_ready = {'true' if cached else 'false'}")


def _setup_dual_wield_world(lua):
    lua.execute("reset_gear_world()")
    lua.execute(
        f"""
        register_item({MH_SWORD_ID}, "主手剑", 3, 30, "INVTYPE_WEAPONMAINHAND", 2, 7, {{
            ITEM_MOD_AGILITY_SHORT = 10,
        }})
        register_item({OH_SWORD_ID}, "副手剑", 2, 25, "INVTYPE_WEAPONOFFHAND", 2, 7, {{
            ITEM_MOD_AGILITY_SHORT = 4,
        }})
        equipped_links[16] = make_link({MH_SWORD_ID})
        equipped_links[17] = make_link({OH_SWORD_ID})
        """
    )


class LootCompareGearCacheTests(unittest.TestCase):
    def test_identical_equipped_crossbow_is_not_reported_as_upgrade(self):
        lua, ns = _load_loot_compare()
        _setup_crossbow_world(lua, cached=True, equipped=True)
        ns.ScanMyEquippedGear(ns)

        ranged = ns.myGearScores["INVTYPE_RANGED"]
        self.assertIsNotNone(ranged)
        self.assertAlmostEqual(float(ranged.dps), 21.3, places=1)
        self.assertAlmostEqual(float(ranged.score), 153.5, places=1)

        hover_link = lua.eval(f"make_link({CROSSBOW_ID})")
        verdict = ns.ComputeLootVerdict(ns, hover_link, None)
        self.assertIsNotNone(verdict)
        self.assertIn("已装备同款", verdict.myText)
        self.assertIn("+0.0", verdict.myText)
        self.assertNotIn("优先拿", verdict.myText)
        self.assertNotIn("+21.3", verdict.myText)
        self.assertNotIn("+153.5", verdict.myText)
        self.assertNotIn("建议需求", verdict.rollBadge)

    def test_uncached_login_scan_does_not_store_zero_upgrade(self):
        lua, ns = _load_loot_compare()
        _setup_crossbow_world(lua, cached=False, equipped=True)
        ns.ScanMyEquippedGear(ns)

        self.assertIsNone(ns.myGearScores["INVTYPE_RANGED"])
        self.assertTrue(bool(ns._gearScanIncomplete))
        self.assertTrue(bool(lua.globals().requested_item_ids[CROSSBOW_ID]))

        hover_link = lua.eval(f"make_link({CROSSBOW_ID})")
        verdict = ns.ComputeLootVerdict(ns, hover_link, None)
        # Hovered item itself is uncached, so EvaluateHunterItem returns nil.
        self.assertIsNone(verdict)

        lua.execute(
            f"""
            -- 拍卖行悬停链接已缓存，但身上同款链接仍未进缓存
            item_cache_ready = true
            uncached_links[equipped_links[18]] = true
            """
        )
        hover_link = lua.eval(f"make_link({CROSSBOW_ID})")
        verdict = ns.ComputeLootVerdict(ns, hover_link, None)
        self.assertIsNotNone(verdict)
        self.assertIn("正在读取已装备物品", verdict.myText)
        self.assertNotIn("优先拿", verdict.myText)
        self.assertNotIn("+21.3", verdict.myText)
        self.assertNotIn("+153.5", verdict.myText)
        self.assertIn("正在读取已装备物品", verdict.rollBadge)

        digest = ns.SerializeMyGearDigest(ns)
        self.assertNotIn("RANGED:0.0:0.0", digest)

    def test_item_info_received_rescan_restores_equipped_score(self):
        lua, ns = _load_loot_compare()
        _setup_crossbow_world(lua, cached=False, equipped=True)
        ns.InitLootCompare(ns)
        self.assertIsNone(ns.myGearScores["INVTYPE_RANGED"])

        lua.execute("item_cache_ready = true")
        lua.execute(f"fire_event('GET_ITEM_INFO_RECEIVED', {CROSSBOW_ID})")
        lua.execute("flush_timers()")

        ranged = ns.myGearScores["INVTYPE_RANGED"]
        self.assertIsNotNone(ranged)
        self.assertAlmostEqual(float(ranged.score), 153.5, places=1)
        self.assertAlmostEqual(float(ranged.dps), 21.3, places=1)
        self.assertGreaterEqual(int(lua.globals().gear_sync_calls), 1)

        hover_link = lua.eval(f"make_link({CROSSBOW_ID})")
        verdict = ns.ComputeLootVerdict(ns, hover_link, None)
        self.assertIn("已装备同款", verdict.myText)
        self.assertNotIn("优先拿", verdict.myText)

        live = ns.EvaluateMyEquippedCategory(ns, "INVTYPE_RANGED")
        self.assertFalse(bool(live.incomplete))
        self.assertAlmostEqual(float(live.score), 153.5, places=1)

    def test_canonical_weapon_always_evaluates_main_and_off_hand(self):
        lua, ns = _load_loot_compare()
        _setup_dual_wield_world(lua)

        weakest_scores = []
        for _ in range(12):
            ns.ScanMyEquippedGear(ns)
            weapon = ns.myGearScores["INVTYPE_WEAPON"]
            self.assertIsNotNone(weapon)
            weakest_scores.append(float(weapon.score))

        # 主手 10*2.2=22.0，副手 4*2.2=8.8；规范化武器分类必须取双槽较弱者
        self.assertTrue(all(abs(score - 8.8) < 0.05 for score in weakest_scores), weakest_scores)

        live = ns.EvaluateMyEquippedCategory(ns, "INVTYPE_WEAPON")
        self.assertFalse(bool(live.incomplete))
        self.assertAlmostEqual(float(live.score), 8.8, places=1)
        item_ids = [int(live.itemIDs[i]) for i in range(1, len(live.itemIDs) + 1)]
        self.assertEqual(item_ids, [MH_SWORD_ID, OH_SWORD_ID])

        two_hand = ns.EvaluateMyEquippedCategory(ns, "INVTYPE_2HWEAPON")
        self.assertAlmostEqual(float(two_hand.score), 30.8, places=1)

    def test_entering_world_rescans_after_cache_fills(self):
        lua, ns = _load_loot_compare()
        _setup_crossbow_world(lua, cached=False, equipped=True)
        ns.InitLootCompare(ns)
        lua.execute("item_cache_ready = true")
        lua.execute("fire_event('PLAYER_ENTERING_WORLD')")
        lua.execute("flush_timers()")
        ranged = ns.myGearScores["INVTYPE_RANGED"]
        self.assertIsNotNone(ranged)
        self.assertAlmostEqual(float(ranged.dps), 21.3, places=1)


HOLY_AXE_ID = 2080
KNUCKLES_ID = 7683
BUTCHER_ID = 8226
HEAL_CHEST_ID = 41001
HUNTER_CHEST_ID = 41002
HUNTER_LEGS_ID = 41003
RANGED_UPGRADE_ID = 13039
MELEE_UPGRADE_ID = 22010
ACTIVE_TRINKET_ID = 43001
HEAL_TRINKET_ID = 43002
BEAST_AP_AXE_ID = 22011


def _lua_tip(lua, name, lines):
    lua.execute(f"{name} = {{}}")
    for index, line in enumerate(lines, 1):
        lua.globals()[name][index] = lua.table_from({"leftText": line})


def _setup_reported_weapon_world(lua):
    lua.execute("reset_gear_world()")
    lua.execute(
        f"""
        register_item({HOLY_AXE_ID}, "神圣惩戒之丘陵斧", 2, 34, "INVTYPE_WEAPON", 2, 0, {{
            ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 17.7,
            ITEM_MOD_HOLY_DAMAGE_DONE_SHORT = 7,
        }})
        register_item({KNUCKLES_ID}, "染血的手指虎", 3, 34, "INVTYPE_WEAPON", 2, 13, {{
            ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 21.9,
            ITEM_MOD_ATTACK_POWER_SHORT = 12,
        }})
        register_item({BUTCHER_ID}, "屠夫", 3, 31, "INVTYPE_WEAPONMAINHAND", 2, 7, {{
            ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 19.6,
            ITEM_MOD_AGILITY_SHORT = 5,
            ITEM_MOD_STAMINA_SHORT = 4,
        }})
        equipped_links[16] = make_link({KNUCKLES_ID})
        equipped_links[17] = make_link({BUTCHER_ID})
        """
    )


class LootCompareHunterScoreTests(unittest.TestCase):
    def test_holy_spell_axe_scores_zero_and_is_not_an_upgrade(self):
        lua, ns = _load_loot_compare()
        _setup_reported_weapon_world(lua)
        ns.partnerName = "郝无聊"
        ns.partnerGearScores["INVTYPE_WEAPON"] = lua.table_from({"score": 7.0, "dps": 0})

        lua.execute(f"equipped_links[16] = make_link({HOLY_AXE_ID})")
        lua.execute(f"equipped_links[17] = make_link({HOLY_AXE_ID})")
        ns.ScanMyEquippedGear(ns)
        holy_score = ns.myGearScores["INVTYPE_WEAPON"]
        self.assertIsNotNone(holy_score)
        self.assertAlmostEqual(float(holy_score.score), 0.0, places=1)

        _setup_reported_weapon_world(lua)
        ns.ScanMyEquippedGear(ns)
        weapon = ns.myGearScores["INVTYPE_WEAPON"]
        self.assertIsNotNone(weapon)
        # 双持取较弱槽：手指虎 +12 攻强 = 12.0，屠夫 +5 敏 +4 耐 = 14.4
        self.assertAlmostEqual(float(weapon.score), 12.0, places=1)

        _lua_tip(
            lua,
            "holy_tip",
            [
                "每秒伤害 17.7",
                "装备：使神圣法术和效果所造成的伤害提高最多7点",
            ],
        )
        hover_link = lua.eval(f"make_link({HOLY_AXE_ID})")
        verdict = ns.ComputeLootVerdict(ns, hover_link, lua.globals().holy_tip)
        self.assertIsNotNone(verdict)
        self.assertAlmostEqual(float(verdict.eval.score), 0.0, places=1)
        self.assertIn("无猎人有效属性", verdict.myText)
        self.assertIn("无猎人有效属性", verdict.pText)
        self.assertNotIn("有提升", verdict.myText)
        self.assertNotIn("有提升", verdict.pText)
        self.assertNotIn("推荐", verdict.recSuffix)
        self.assertNotIn("建议需求", verdict.rollBadge)
        self.assertIn("贪婪卖店", verdict.rollBadge)

        lua.execute(f"equipped_links[16] = make_link({BUTCHER_ID})")
        lua.execute(f"equipped_links[17] = make_link({BUTCHER_ID})")
        ns.ScanMyEquippedGear(ns)
        butcher = ns.myGearScores["INVTYPE_WEAPON"]
        self.assertAlmostEqual(float(butcher.score), 14.4, places=1)
        verdict = ns.ComputeLootVerdict(ns, hover_link, lua.globals().holy_tip)
        self.assertAlmostEqual(float(verdict.eval.score), 0.0, places=1)
        self.assertNotIn("有提升", verdict.myText)
        self.assertNotIn("+15.2", verdict.myText)
        self.assertNotIn("+20.2", verdict.pText)

    def test_healing_mail_chest_scores_zero_and_is_not_an_upgrade(self):
        lua, ns = _load_loot_compare()
        lua.execute("reset_gear_world()")
        lua.execute(
            f"""
            register_item({HEAL_CHEST_ID}, "治疗锁甲胸甲", 3, 40, "INVTYPE_CHEST", 4, 3, {{
                ITEM_MOD_SPELL_HEALING_DONE_SHORT = 14,
            }})
            register_item({HUNTER_CHEST_ID}, "敏捷锁甲胸甲", 3, 40, "INVTYPE_CHEST", 4, 3, {{
                ITEM_MOD_AGILITY_SHORT = 8,
                ITEM_MOD_STAMINA_SHORT = 10,
            }})
            equipped_links[5] = make_link({HUNTER_CHEST_ID})
            """
        )
        ns.ScanMyEquippedGear(ns)
        chest = ns.myGearScores["INVTYPE_CHEST"]
        self.assertAlmostEqual(float(chest.score), 26.1, places=1)

        _lua_tip(lua, "heal_tip", ["装备：治疗效果提高最多14点。"])
        hover_link = lua.eval(f"make_link({HEAL_CHEST_ID})")
        verdict = ns.ComputeLootVerdict(ns, hover_link, lua.globals().heal_tip)
        self.assertIsNotNone(verdict)
        self.assertAlmostEqual(float(verdict.eval.score), 0.0, places=1)
        self.assertIn("无猎人有效属性", verdict.myText)
        self.assertNotIn("有提升", verdict.myText)
        self.assertNotIn("建议需求", verdict.rollBadge)

        lua.execute(f"equipped_links[5] = make_link({HEAL_CHEST_ID})")
        ns.ScanMyEquippedGear(ns)
        self.assertAlmostEqual(float(ns.myGearScores["INVTYPE_CHEST"].score), 0.0, places=1)

    def test_valid_hunter_upgrades_still_score_and_compare(self):
        lua, ns = _load_loot_compare()
        _setup_crossbow_world(lua, cached=True, equipped=True)
        lua.execute(
            f"""
            register_item({RANGED_UPGRADE_ID}, "精良硬弓", 3, 40, "INVTYPE_RANGEDRIGHT", 2, 2, {{
                ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 24.0,
                ITEM_MOD_AGILITY_SHORT = 8,
            }})
            register_item({MELEE_UPGRADE_ID}, "野性之斧", 3, 36, "INVTYPE_WEAPON", 2, 0, {{
                ITEM_MOD_AGILITY_SHORT = 9,
                ITEM_MOD_ATTACK_POWER_SHORT = 16,
            }})
            register_item({HUNTER_LEGS_ID}, "猎手护腿", 3, 38, "INVTYPE_LEGS", 4, 2, {{
                ITEM_MOD_AGILITY_SHORT = 10,
                ITEM_MOD_STAMINA_SHORT = 8,
                ITEM_MOD_INTELLECT_SHORT = 4,
                ITEM_MOD_CRIT_RATING_SHORT = 14,
                ITEM_MOD_HIT_RATING_SHORT = 10,
            }})
            register_item({HUNTER_CHEST_ID}, "旧皮护腿", 2, 30, "INVTYPE_LEGS", 4, 2, {{
                ITEM_MOD_AGILITY_SHORT = 4,
                ITEM_MOD_STAMINA_SHORT = 4,
            }})
            register_item({BUTCHER_ID}, "屠夫", 3, 31, "INVTYPE_WEAPONMAINHAND", 2, 7, {{
                ITEM_MOD_AGILITY_SHORT = 5,
                ITEM_MOD_STAMINA_SHORT = 4,
            }})
            equipped_links[16] = make_link({BUTCHER_ID})
            equipped_links[17] = make_link({BUTCHER_ID})
            equipped_links[7] = make_link({HUNTER_CHEST_ID})
            """
        )
        ns.ScanMyEquippedGear(ns)

        ranged_link = lua.eval(f"make_link({RANGED_UPGRADE_ID})")
        ranged_verdict = ns.ComputeLootVerdict(ns, ranged_link, None)
        self.assertIsNotNone(ranged_verdict)
        # 24.0*6.5 + 8*2.2 = 173.6；当前弩 21.25*6.5 + 7*2.2 = 153.525 -> 153.5
        self.assertAlmostEqual(float(ranged_verdict.eval.score), 173.6, places=1)
        self.assertAlmostEqual(float(ranged_verdict.eval.dps), 24.0, places=1)
        self.assertIn("优先拿", ranged_verdict.myText)

        melee_link = lua.eval(f"make_link({MELEE_UPGRADE_ID})")
        melee_verdict = ns.ComputeLootVerdict(ns, melee_link, None)
        self.assertAlmostEqual(float(melee_verdict.eval.score), 35.8, places=1)
        self.assertIn("有提升", melee_verdict.myText)

        legs_link = lua.eval(f"make_link({HUNTER_LEGS_ID})")
        legs_verdict = ns.ComputeLootVerdict(ns, legs_link, None)
        # 10*2.2 + 8*0.85 + 4*0.65 + 14*1.0 + 10*1.2 = 57.4
        # 1.60.1 GetItemStats：1% 暴击 = 14 rating，1% 命中 = 10 rating
        self.assertAlmostEqual(float(legs_verdict.eval.score), 57.4, places=1)
        self.assertIn("有提升", legs_verdict.myText)

    def test_active_trinket_keeps_modest_fallback_but_healer_trinket_does_not(self):
        lua, ns = _load_loot_compare()
        lua.execute("reset_gear_world()")
        lua.execute(
            f"""
            register_item({ACTIVE_TRINKET_ID}, "竞技场大师饰品", 3, 40, "INVTYPE_TRINKET", 4, 0, {{}})
            register_item({HEAL_TRINKET_ID}, "治疗祷言饰品", 3, 40, "INVTYPE_TRINKET", 4, 0, {{
                ITEM_MOD_SPELL_HEALING_DONE_SHORT = 22,
            }})
            equipped_links[13] = make_link({ACTIVE_TRINKET_ID})
            equipped_links[14] = make_link({ACTIVE_TRINKET_ID})
            """
        )
        ns.ScanMyEquippedGear(ns)
        trinket = ns.myGearScores["INVTYPE_TRINKET"]
        self.assertIsNotNone(trinket)
        self.assertAlmostEqual(float(trinket.score), 14.0, places=1)

        hover_link = lua.eval(f"make_link({ACTIVE_TRINKET_ID})")
        verdict = ns.ComputeLootVerdict(ns, hover_link, None)
        self.assertIn("已装备同款", verdict.myText)
        self.assertNotIn("有提升", verdict.myText)

        _lua_tip(lua, "heal_trinket_tip", ["装备：治疗效果提高最多22点。"])
        heal_link = lua.eval(f"make_link({HEAL_TRINKET_ID})")
        heal_verdict = ns.ComputeLootVerdict(ns, heal_link, lua.globals().heal_trinket_tip)
        self.assertAlmostEqual(float(heal_verdict.eval.score), 0.0, places=1)
        self.assertIn("无猎人有效属性", heal_verdict.myText)
        self.assertNotIn("有提升", heal_verdict.myText)

        lua.execute(
            f"""
            equipped_links[13] = make_link({HEAL_TRINKET_ID})
            equipped_links[14] = make_link({HEAL_TRINKET_ID})
            """
        )
        ns.ScanMyEquippedGear(ns)
        self.assertAlmostEqual(float(ns.myGearScores["INVTYPE_TRINKET"].score), 0.0, places=1)

    def test_situational_attack_power_uses_small_weight(self):
        lua, ns = _load_loot_compare()
        lua.execute("reset_gear_world()")
        lua.execute(
            f"""
            register_item({KNUCKLES_ID}, "染血的手指虎", 3, 34, "INVTYPE_WEAPON", 2, 13, {{
                ITEM_MOD_ATTACK_POWER_SHORT = 12,
            }})
            register_item({BEAST_AP_AXE_ID}, "屠兽斧", 2, 30, "INVTYPE_WEAPON", 2, 0, {{}})
            register_item({BUTCHER_ID}, "屠夫", 3, 31, "INVTYPE_WEAPONMAINHAND", 2, 7, {{
                ITEM_MOD_AGILITY_SHORT = 5,
                ITEM_MOD_STAMINA_SHORT = 4,
            }})
            equipped_links[16] = make_link({BUTCHER_ID})
            equipped_links[17] = make_link({BUTCHER_ID})
            """
        )
        ns.ScanMyEquippedGear(ns)

        _lua_tip(
            lua,
            "knuckle_tip",
            [
                "装备：+12 攻击强度。",
                "装备：+15 对人形生物攻击强度。",
            ],
        )
        knuckle_link = lua.eval(f"make_link({KNUCKLES_ID})")
        knuckle_verdict = ns.ComputeLootVerdict(ns, knuckle_link, lua.globals().knuckle_tip)
        # 12 无条件攻强 + 15*0.25 情境攻强 = 15.75 -> 15.8，不得把 +15 算成完整攻强
        self.assertAlmostEqual(float(knuckle_verdict.eval.score), 15.8, places=1)
        self.assertLess(float(knuckle_verdict.eval.score), 20.0)

        _lua_tip(lua, "beast_tip", ["装备：对野兽的攻击强度提高20。"])
        beast_link = lua.eval(f"make_link({BEAST_AP_AXE_ID})")
        beast_verdict = ns.ComputeLootVerdict(ns, beast_link, lua.globals().beast_tip)
        self.assertAlmostEqual(float(beast_verdict.eval.score), 5.0, places=1)
        self.assertNotAlmostEqual(float(beast_verdict.eval.score), 20.0, places=1)


CRIT_GLOVE_ID = 44001
HIT_GLOVE_ID = 44002
HOUND_GLOVE_ID = 44003
TOOLTIP_CRIT_GLOVE_ID = 44004


class LootCompareRatingScaleTests(unittest.TestCase):
    def test_one_percent_crit_rating_scores_fourteen_not_one_hundred_ninety_six(self):
        lua, ns = _load_loot_compare()
        lua.execute("reset_gear_world()")
        lua.execute(
            f"""
            register_item({CRIT_GLOVE_ID}, "暴击手套", 2, 30, "INVTYPE_HAND", 4, 2, {{
                ITEM_MOD_CRIT_RATING_SHORT = 14,
            }})
            register_item({HOUND_GLOVE_ID}, "驯犬手套", 2, 30, "INVTYPE_HAND", 4, 2, {{
                ITEM_MOD_ATTACK_POWER_SHORT = 24,
            }})
            equipped_links[10] = make_link({CRIT_GLOVE_ID})
            """
        )
        ns.ScanMyEquippedGear(ns)
        hands = ns.myGearScores["INVTYPE_HAND"]
        self.assertIsNotNone(hands)
        self.assertAlmostEqual(float(hands.score), 14.0, places=1)
        self.assertNotAlmostEqual(float(hands.score), 196.0, places=1)

        _lua_tip(lua, "hound_tip", ["装备：+21 对野兽攻击强度。"])
        hound_link = lua.eval(f"make_link({HOUND_GLOVE_ID})")
        verdict = ns.ComputeLootVerdict(ns, hound_link, lua.globals().hound_tip)
        self.assertIsNotNone(verdict)
        # +24 攻强 + 21*0.25 情境攻强 = 29.25 -> 29.3；相对 1% 暴击手套 14.0 为 +15.3
        self.assertAlmostEqual(float(verdict.eval.score), 29.3, places=1)
        self.assertIn("有提升", verdict.myText)
        self.assertIn("+15.3", verdict.myText)
        self.assertNotIn("-166.7", verdict.myText)

    def test_one_percent_hit_rating_scores_twelve_not_one_hundred_twenty(self):
        lua, ns = _load_loot_compare()
        lua.execute("reset_gear_world()")
        lua.execute(
            f"""
            register_item({HIT_GLOVE_ID}, "命中手套", 2, 30, "INVTYPE_HAND", 4, 2, {{
                ITEM_MOD_HIT_RATING_SHORT = 10,
            }})
            """
        )
        hover_link = lua.eval(f"make_link({HIT_GLOVE_ID})")
        verdict = ns.ComputeLootVerdict(ns, hover_link, None)
        self.assertIsNotNone(verdict)
        self.assertAlmostEqual(float(verdict.eval.score), 12.0, places=1)
        self.assertNotAlmostEqual(float(verdict.eval.score), 120.0, places=1)

    def test_tooltip_percent_crit_keeps_percentage_weight_when_stats_missing(self):
        lua, ns = _load_loot_compare()
        lua.execute("reset_gear_world()")
        lua.execute(
            f"""
            register_item({TOOLTIP_CRIT_GLOVE_ID}, "提示暴击手套", 2, 30, "INVTYPE_HAND", 4, 2, {{}})
            """
        )
        _lua_tip(lua, "crit_tip", ["装备：使你造成致命一击的几率提高1%。"])
        hover_link = lua.eval(f"make_link({TOOLTIP_CRIT_GLOVE_ID})")
        verdict = ns.ComputeLootVerdict(ns, hover_link, lua.globals().crit_tip)
        self.assertIsNotNone(verdict)
        self.assertAlmostEqual(float(verdict.eval.score), 14.0, places=1)
        self.assertNotAlmostEqual(float(verdict.eval.score), 196.0, places=1)


if __name__ == "__main__":
    unittest.main()
