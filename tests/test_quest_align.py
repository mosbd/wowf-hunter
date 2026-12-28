import unittest
from pathlib import Path

from lupa import LuaRuntime

REPO_ROOT = Path(__file__).resolve().parents[1]


CORE_STUBS = r"""
HunterCoopDB = { ignoredQuests = {} }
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
CreateFrame = function()
    return { RegisterEvent = function() end, SetScript = function() end }
end
UnitName = function() return "郝无聊" end
GetTime = function() return 10 end
GetRealZoneText = function() return "贫瘠之地" end
GetZoneText = function() return "贫瘠之地" end
completed_ids = {}
onquest_ids = {}
pushable_ids = {}
C_QuestLog = {
    IsQuestFlaggedCompleted = function(qid) return completed_ids[qid] == true end,
    IsOnQuest = function(qid) return onquest_ids[qid] == true end,
    IsComplete = function() return false end,
    IsPushableQuest = function(qid) return pushable_ids[qid] ~= false end,
    GetTitleForQuestID = function(qid) return "任务" .. tostring(qid) end,
    GetQuestObjectives = function(qid)
        local hints = {
            [527] = "希尔斯布莱德农民: 0/6",
            [528] = "希尔斯布莱德议员: 0/6",
            [529] = "铁箱: 0/1",
            [530] = "铁箱：0/1",
        }
        local text = hints[qid]
        if not text then
            return {}
        end
        return { { text = text, numFulfilled = 0, numRequired = 1 } }
    end,
}
ERR_QUEST_PUSH_SUCCESS_S = "已与%s共享任务"
ERR_QUEST_PUSH_INVALID_S = "无法与%s共享任务"
ERR_QUEST_PUSH_ALREADY_DONE_S = "%s已经完成这个任务了"
ERR_QUEST_PUSH_ONQUEST_S = "%s已经有这个任务了"
ERR_QUEST_PUSH_BUSY_S = "%s很忙。"
ERR_QUEST_PUSH_NOT_ALLOWED_S = "无法共享该任务"
"""


def _load_core():
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(CORE_STUBS)
    lua.execute("ns = {}")
    loader = lua.eval("function(path, ns) assert(loadfile(path))(nil, ns) end")
    loader(str(REPO_ROOT / "HunterCoop" / "Core.lua"), lua.globals().ns)
    lua.execute("ns.db = HunterCoopDB")
    return lua, lua.globals().ns


def _load_quest_panel(lua):
    loader = lua.eval("function(path, ns) assert(loadfile(path))(nil, ns) end")
    loader(str(REPO_ROOT / "HunterCoop" / "QuestPrereqData.lua"), lua.globals().ns)
    loader(str(REPO_ROOT / "HunterCoop" / "QuestPanel.lua"), lua.globals().ns)
    return lua.globals().ns


def _lua_items(tbl):
    if tbl is None:
        return []
    return [tbl[i] for i in range(1, len(tbl) + 1)]


def _lua_ids(tbl):
    return [int(item.qid) for item in _lua_items(tbl)]


class QuestShareClassificationTests(unittest.TestCase):
    def test_zhcn_share_messages_are_classified(self):
        lua, ns = _load_core()
        classify = ns.ClassifyQuestShareMessage
        self.assertEqual(classify("无法与郝漂亮共享任务")[0], "ineligible")
        self.assertEqual(classify("郝漂亮已经完成这个任务了")[0], "already_done")
        self.assertEqual(classify("无法共享该任务")[0], "unshareable")
        self.assertEqual(classify("郝漂亮已经有这个任务了")[0], "onquest")
        self.assertEqual(classify("郝漂亮很忙。")[0], "busy")
        self.assertEqual(classify("已与郝漂亮共享任务")[0], "success")
        self.assertIsNone(classify("接受任务：十字路口"))
        self.assertIsNone(classify("你不满足接取条件"))
        self.assertIsNone(classify("You are not eligible for this flight path."))
        self.assertEqual(classify("QUEST_PUSH_NOT_ELIGIBLE")[0], "ineligible")

    def test_english_fallback_strings_still_classify(self):
        lua, ns = _load_core()
        lua.execute(
            """
            ERR_QUEST_PUSH_INVALID_S = nil
            ERR_QUEST_PUSH_ALREADY_DONE_S = nil
            ERR_QUEST_PUSH_NOT_ALLOWED_S = nil
            """
        )
        classify = lua.globals().ns.ClassifyQuestShareMessage
        self.assertEqual(classify("Bob is not eligible for that quest.")[0], "ineligible")
        self.assertEqual(classify("Bob has completed that quest")[0], "already_done")
        self.assertEqual(classify("That quest cannot be shared.")[0], "unshareable")

    def test_share_failure_is_recorded_only_for_pending_push(self):
        lua, ns = _load_core()
        lua.execute("ns:BeginPendingQuestShare(42, '测试任务')")
        handled = ns.HandleQuestShareSystemMessage(ns, "无法与郝漂亮共享任务")
        self.assertTrue(handled)
        fail = ns.GetQuestShareFail(ns, 42)
        self.assertIsNotNone(fail)
        self.assertEqual(fail.kind, "ineligible")
        self.assertEqual(fail.reason, "卡前置")
        self.assertTrue(fail.permanent)
        self.assertTrue(fail.prereqBlocked)

        lua.execute("ns.pendingShareQuest = nil")
        ns.HandleQuestShareSystemMessage(ns, "无法共享该任务")
        self.assertIsNone(ns.GetQuestShareFail(ns, 99))


class QuestIgnoreAndAlignTests(unittest.TestCase):
    def test_ignore_toggle_persists_in_saved_variables(self):
        lua, ns = _load_core()
        self.assertFalse(ns.IsQuestIgnored(ns, 1001))
        self.assertTrue(ns.ToggleQuestIgnored(ns, 1001))
        self.assertTrue(ns.IsQuestIgnored(ns, 1001))
        self.assertTrue(lua.eval("HunterCoopDB.ignoredQuests[1001]"))
        self.assertFalse(ns.ToggleQuestIgnored(ns, 1001))
        self.assertFalse(ns.IsQuestIgnored(ns, 1001))

    def test_partner_completed_and_unpushable_are_not_alerted(self):
        lua, ns = _load_core()
        lua.execute(
            """
            ns.partnerName = "郝漂亮"
            ns.partnerQuests = { [2001] = "completed" }
            ns.partnerActiveQuests = {
                [2002] = { id = 2002, title = "送信", prog = "进行中", zone = "贫瘠之地", pushable = false },
                [2003] = { id = 2003, title = "野猪人", prog = "进行中", zone = "贫瘠之地", pushable = true },
            }
            """
        )
        self.assertFalse(ns.ShouldAlertMissedQuest(ns, 2001))
        self.assertFalse(ns.ShouldAlertMissedQuest(ns, 2002))
        self.assertTrue(ns.ShouldAlertMissedQuest(ns, 2003))
        ns.SetQuestIgnored(ns, 2003, True)
        self.assertFalse(ns.ShouldAlertMissedQuest(ns, 2003))

    def test_analyze_filters_unpushable_completed_and_ignored(self):
        lua, ns = _load_core()
        ns = _load_quest_panel(lua)
        lua.execute(
            """
            ns.partnerName = "郝漂亮"
            ns.lastPartnerQuestSyncAt = 100
            ns.partnerQuests = { [3002] = "completed" }
            ns.partnerActiveQuests = {
                [3001] = { id = 3001, title = "不可共享任务", prog = "进行中", zone = "贫瘠之地", pushable = false },
                [3003] = { id = 3003, title = "可共享漏接", prog = "进行中", zone = "贫瘠之地", pushable = true },
            }
            ns.ScanActiveQuestLogEntries = function()
                return {
                    { id = 3002, title = "对方已完成", prog = "进行中", zone = "贫瘠之地", pushable = true },
                    { id = 3004, title = "自己不可共享", prog = "进行中", zone = "贫瘠之地", pushable = false },
                    { id = 3005, title = "已忽略任务", prog = "进行中", zone = "贫瘠之地", pushable = true },
                    { id = 3006, title = "可推送漏接", prog = "进行中", zone = "贫瘠之地", pushable = true },
                }
            end
            pushable_ids[3004] = false
            onquest_ids[3002] = true
            onquest_ids[3004] = true
            onquest_ids[3005] = true
            onquest_ids[3006] = true
            ns:SetQuestIgnored(3005, true)
            """
        )
        analysis = ns.AnalyzeUnionQuests()
        missed = {int(item.qid) for item in analysis.missedItems.values()}
        pushable = {int(item.qid) for item in analysis.pushableMissed.values()}
        self.assertEqual(missed, {3001, 3003, 3004, 3006})
        self.assertEqual(pushable, {3006})
        self.assertEqual(ns.GetQuestMismatchCount(ns), 4)

        by_id = {int(item.qid): item for item in analysis.allItems.values()}
        self.assertTrue(by_id[3001].unshareable)
        self.assertTrue(by_id[3001].mismatch)
        self.assertTrue(by_id[3002].partnerDone)
        self.assertFalse(by_id[3002].mismatch)
        self.assertTrue(by_id[3004].unshareable)
        self.assertTrue(by_id[3004].mismatch)
        self.assertTrue(by_id[3005].ignored)
        self.assertFalse(by_id[3005].mismatch)


class QuestLogPushFlagProtocolTests(unittest.TestCase):
    def test_qlog_sync_roundtrips_pushable_flag(self):
        lua = LuaRuntime(unpack_returned_tuples=True)
        lua.execute(
            r"""
            sent_packets = {}
            timers = {}
            Enum = { SendAddonMessageResult = { Success = 0, AddonMessageThrottle = 3 } }
            C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
            C_ChatInfo = {
                RegisterAddonMessagePrefix = function() end,
                SendAddonMessage = function(_, pkt)
                    sent_packets[#sent_packets + 1] = pkt
                    return 0
                end,
            }
            IsInGroup = function() return true end
            IsInRaid = function() return false end
            UnitExists = function(u) return u == "party1" end
            UnitName = function(u) return u == "player" and "郝无聊" or "郝漂亮" end
            GetTime = function() return 100 end
            wipe = function(t) for k in pairs(t) do t[k] = nil end end
            strsplit = function(sep, s, limit)
                local out, start, count = {}, 1, 1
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
            strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
            CreateFrame = function()
                local f = { RegisterEvent = function() end }
                function f:SetScript(_, fn) _G._on_event = fn end
                return f
            end
            ns = {
                IsSecret = function() return false end,
                IsUnknownName = function(n) return not n or n == "" end,
                ShortPlayerName = function(n) return n and n:match("^([^-%s]+)") or nil end,
                ScanActiveQuestLogEntries = function()
                    return {
                        { id = 5722, prog = "进行中", zone = "怒焰裂谷", title = "寻找背包", pushable = false },
                    }
                end,
            }
            """
        )
        loader = lua.eval("function(path, ns) assert(loadfile(path))(nil, ns) end")
        loader(str(REPO_ROOT / "HunterCoop" / "CoopSync.lua"), lua.globals().ns)
        lua.execute(
            """
            ns:SendActiveQuestLogSync(true)
            local n = 0
            while #timers > 0 and n < 200 do
                local fn = table.remove(timers, 1)
                fn()
                n = n + 1
            end
            """
        )
        sent = list(lua.eval("sent_packets").values())
        self.assertTrue(any("5722^A^怒焰裂谷^寻找背包^N" in pkt for pkt in sent), sent)

        lua.execute(
            """
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_BGN\\t9;1", "PARTY", "郝漂亮")
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_DAT\\t9;5722^A^怒焰裂谷^寻找背包^N", "PARTY", "郝漂亮")
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_END\\t9;1", "PARTY", "郝漂亮")
            """
        )
        self.assertFalse(lua.eval("ns.partnerActiveQuests[5722].pushable"))

        lua.execute(
            """
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_BGN\\t10;1", "PARTY", "郝漂亮")
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_DAT\\t10;1001^A^杜隆塔尔^旧格式任务", "PARTY", "郝漂亮")
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_END\\t10;1", "PARTY", "郝漂亮")
            """
        )
        self.assertTrue(lua.eval("ns.partnerActiveQuests[1001].pushable"))

    def test_legacy_fifth_field_keeps_unshareable_even_if_hint_was_appended(self):
        lua = LuaRuntime(unpack_returned_tuples=True)
        lua.execute(
            r"""
            sent_packets = {}
            timers = {}
            Enum = { SendAddonMessageResult = { Success = 0, AddonMessageThrottle = 3 } }
            C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
            C_ChatInfo = {
                RegisterAddonMessagePrefix = function() end,
                SendAddonMessage = function(_, pkt)
                    sent_packets[#sent_packets + 1] = pkt
                    return 0
                end,
            }
            IsInGroup = function() return true end
            IsInRaid = function() return false end
            UnitExists = function(u) return u == "party1" end
            UnitName = function(u) return u == "player" and "郝无聊" or "郝漂亮" end
            GetTime = function() return 100 end
            wipe = function(t) for k in pairs(t) do t[k] = nil end end
            strsplit = function(sep, s, limit)
                local out, start, count = {}, 1, 1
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
            strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
            CreateFrame = function()
                local f = { RegisterEvent = function() end }
                function f:SetScript(_, fn) _G._on_event = fn end
                return f
            end
            ns = {
                IsSecret = function() return false end,
                IsUnknownName = function(n) return not n or n == "" end,
                ShortPlayerName = function(n) return n and n:match("^([^-%s]+)") or nil end,
                ScanActiveQuestLogEntries = function() return {} end,
            }
            """
        )
        loader = lua.eval("function(path, ns) assert(loadfile(path))(nil, ns) end")
        loader(str(REPO_ROOT / "HunterCoop" / "CoopSync.lua"), lua.globals().ns)
        lua.execute(
            """
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_BGN\\t11;1", "PARTY", "郝漂亮")
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_DAT\\t11;5722^A^怒焰裂谷^寻找背包^N^背包", "PARTY", "郝漂亮")
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_END\\t11;1", "PARTY", "郝漂亮")
            """
        )
        self.assertFalse(lua.eval("ns.partnerActiveQuests[5722].pushable"))


class DuplicateTitleAndTurnInTests(unittest.TestCase):
    def test_duplicate_titles_get_questid_and_hint_unique_titles_stay_clean(self):
        lua, ns = _load_core()
        ns = _load_quest_panel(lua)
        lua.execute(
            """
            ns.partnerName = "郝漂亮"
            ns.lastPartnerQuestSyncAt = 100
            ns.partnerActiveQuests = {
                [527] = { id = 527, title = "希尔斯布莱德之战", prog = "0/1 1/5", zone = "希尔斯布莱德丘陵", pushable = true, hint = "希尔斯布莱德农民" },
            }
            ns.ScanActiveQuestLogEntries = function()
                return {
                    { id = 528, title = "希尔斯布莱德之战", prog = "可交!", zone = "希尔斯布莱德丘陵", pushable = true, hint = "希尔斯布莱德议员", ready = true },
                    { id = 5722, title = "寻找背包", prog = "进行中", zone = "怒焰裂谷", pushable = true },
                }
            end
            onquest_ids[528] = true
            onquest_ids[5722] = true
            """
        )
        analysis = ns.AnalyzeUnionQuests()
        by_id = {int(item.qid): item for item in analysis.allItems.values()}
        self.assertTrue(by_id[527].duplicateTitle)
        self.assertTrue(by_id[528].duplicateTitle)
        self.assertFalse(by_id[5722].duplicateTitle)
        self.assertIn("#527", by_id[527].displayTitle)
        self.assertIn("希尔斯布莱德农民", by_id[527].displayTitle)
        self.assertIn("#528", by_id[528].displayTitle)
        self.assertIn("希尔斯布莱德议员", by_id[528].displayTitle)
        self.assertEqual(by_id[5722].displayTitle, "寻找背包")
        self.assertEqual(by_id[5722].title, "寻找背包")

    def test_local_turned_in_partner_stage_is_yijiao_and_not_missed(self):
        lua, ns = _load_core()
        ns = _load_quest_panel(lua)
        lua.execute(
            """
            ns.partnerName = "郝漂亮"
            ns.lastPartnerQuestSyncAt = 100
            ns.partnerActiveQuests = {
                [527] = { id = 527, title = "希尔斯布莱德之战", prog = "0/1 1/5", zone = "希尔斯布莱德丘陵", pushable = true },
                [528] = { id = 528, title = "希尔斯布莱德之战", prog = "进行中", zone = "希尔斯布莱德丘陵", pushable = true },
            }
            ns.ScanActiveQuestLogEntries = function()
                return {
                    { id = 528, title = "希尔斯布莱德之战", prog = "可交!", zone = "希尔斯布莱德丘陵", pushable = true, ready = true },
                }
            end
            completed_ids[527] = true
            onquest_ids[528] = true
            """
        )
        analysis = ns.AnalyzeUnionQuests()
        by_id = {int(item.qid): item for item in analysis.allItems.values()}
        missed = {int(item.qid) for item in analysis.missedItems.values()}
        pushable = {int(item.qid) for item in analysis.pushableMissed.values()}
        self.assertTrue(by_id[527].myDone)
        self.assertFalse(by_id[527].mismatch)
        self.assertNotIn(527, missed)
        self.assertNotIn(527, pushable)
        self.assertEqual(ns.GetQuestMismatchCount(ns), 0)
        self.assertFalse(ns.ShouldAlertMissedQuest(ns, 527))
        self.assertTrue(by_id[527].duplicateTitle)
        self.assertIn("#527", by_id[527].displayTitle)

    def test_synced_partner_turned_in_marks_my_quest_and_blocks_push(self):
        lua, ns = _load_core()
        ns = _load_quest_panel(lua)
        lua.execute(
            """
            ns.partnerName = "郝漂亮"
            ns.lastPartnerQuestSyncAt = 100
            ns.partnerTurnedInQuests = { [528] = true }
            ns.partnerActiveQuests = {}
            ns.ScanActiveQuestLogEntries = function()
                return {
                    { id = 528, title = "希尔斯布莱德之战", prog = "进行中", zone = "希尔斯布莱德丘陵", pushable = true },
                    { id = 529, title = "希尔斯布莱德之战", prog = "进行中", zone = "希尔斯布莱德丘陵", pushable = true },
                }
            end
            onquest_ids[528] = true
            onquest_ids[529] = true
            """
        )
        analysis = ns.AnalyzeUnionQuests()
        by_id = {int(item.qid): item for item in analysis.allItems.values()}
        missed = {int(item.qid) for item in analysis.missedItems.values()}
        pushable = {int(item.qid) for item in analysis.pushableMissed.values()}
        self.assertTrue(by_id[528].partnerDone)
        self.assertFalse(by_id[528].mismatch)
        self.assertNotIn(528, missed)
        self.assertNotIn(528, pushable)
        self.assertIn(529, missed)
        self.assertIn(529, pushable)
        self.assertEqual(ns.GetQuestMismatchCount(ns), 1)

    def test_qdone_roundtrip_reports_arbitrary_completed_partner_quests(self):
        lua = LuaRuntime(unpack_returned_tuples=True)
        lua.execute(
            r"""
            sent_packets = {}
            timers = {}
            Enum = { SendAddonMessageResult = { Success = 0, AddonMessageThrottle = 3 } }
            C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
            C_ChatInfo = {
                RegisterAddonMessagePrefix = function() end,
                SendAddonMessage = function(_, pkt)
                    sent_packets[#sent_packets + 1] = pkt
                    return 0
                end,
            }
            IsInGroup = function() return true end
            IsInRaid = function() return false end
            UnitExists = function(u) return u == "party1" end
            UnitName = function(u) return u == "player" and "郝无聊" or "郝漂亮" end
            GetTime = function() return 100 end
            wipe = function(t) for k in pairs(t) do t[k] = nil end end
            strsplit = function(sep, s, limit)
                local out, start, count = {}, 1, 1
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
            strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
            CreateFrame = function()
                local f = { RegisterEvent = function() end }
                function f:SetScript(_, fn) _G._on_event = fn end
                return f
            end
            completed_ids = { [527] = true }
            C_QuestLog = {
                IsQuestFlaggedCompleted = function(qid) return completed_ids[qid] == true end,
            }
            ns = {
                IsSecret = function() return false end,
                IsUnknownName = function(n) return not n or n == "" end,
                ShortPlayerName = function(n) return n and n:match("^([^-%s]+)") or nil end,
                IsLocalQuestCompleted = function(_, qid) return completed_ids[qid] == true end,
                ScanActiveQuestLogEntries = function()
                    return {
                        { id = 528, prog = "可交!", zone = "希尔斯布莱德丘陵", title = "希尔斯布莱德之战", pushable = true, hint = "希尔斯布莱德议员" },
                    }
                end,
            }
            """
        )
        loader = lua.eval("function(path, ns) assert(loadfile(path))(nil, ns) end")
        loader(str(REPO_ROOT / "HunterCoop" / "CoopSync.lua"), lua.globals().ns)
        lua.execute(
            """
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_BGN\\t3;1", "PARTY", "郝漂亮")
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_DAT\\t3;527^A^希尔斯布莱德丘陵^希尔斯布莱德之战^P", "PARTY", "郝漂亮")
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_END\\t3;1", "PARTY", "郝漂亮")
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQHINT\\t527^希尔斯布莱德农民", "PARTY", "郝漂亮")
            local n = 0
            while #timers > 0 and n < 200 do
                local fn = table.remove(timers, 1)
                fn()
                n = n + 1
            end
            """
        )
        self.assertEqual(lua.eval("ns.partnerActiveQuests[527].hint"), "希尔斯布莱德农民")
        self.assertTrue(lua.eval("ns.partnerActiveQuests[527].pushable"))
        sent = list(lua.eval("sent_packets").values())
        self.assertTrue(any(pkt.startswith("1\tQDONE\t527") for pkt in sent), sent)

        lua.execute(
            """
            wipe(sent_packets)
            wipe(timers)
            ns:SendActiveQuestLogSync(true)
            local n = 0
            while #timers > 0 and n < 200 do
                local fn = table.remove(timers, 1)
                fn()
                n = n + 1
            end
            """
        )
        sent = list(lua.eval("sent_packets").values())
        self.assertTrue(any("528^R^希尔斯布莱德丘陵^希尔斯布莱德之战^P" in pkt for pkt in sent), sent)
        self.assertTrue(any(pkt.startswith("1\tQHINT\t528^希尔斯布莱德议员") for pkt in sent), sent)
        self.assertFalse(any("^P^" in pkt or "^N^" in pkt for pkt in sent), sent)

        lua.execute(
            """
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQDONE\\t528", "PARTY", "郝漂亮")
            """
        )
        self.assertTrue(lua.eval("ns.partnerTurnedInQuests[528]"))
        lua.execute(
            """
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQDONE\\t", "PARTY", "郝漂亮")
            """
        )
        self.assertIsNone(lua.eval("ns.partnerTurnedInQuests[528]"))

    def test_objective_hint_strips_progress_and_unique_formatter_stays_clean(self):
        lua, ns = _load_core()
        self.assertEqual(ns.GetQuestObjectiveHint(ns, 527), "希尔斯布莱德农民")
        hint_fw = ns.GetQuestObjectiveHint(ns, 530)
        self.assertEqual(hint_fw, "铁箱")
        hint_fw.encode("utf-8")
        self.assertEqual(
            ns.FormatQuestDisplayTitle(ns, "希尔斯布莱德之战", 527, "希尔斯布莱德农民", True),
            "希尔斯布莱德之战  #527 希尔斯布莱德农民",
        )
        self.assertEqual(
            ns.FormatQuestDisplayTitle(ns, "寻找背包", 5722, "背包", False),
            "寻找背包",
        )


SYNC_STUBS = r"""
sent_packets = {}
timers = {}
clock = 100
Enum = { SendAddonMessageResult = { Success = 0, AddonMessageThrottle = 3 } }
C_Timer = {
    After = function(delay, fn)
        timers[#timers + 1] = { due = clock + (delay or 0), fn = fn }
    end,
}
C_ChatInfo = {
    RegisterAddonMessagePrefix = function() end,
    SendAddonMessage = function(_, pkt)
        sent_packets[#sent_packets + 1] = pkt
        return 0
    end,
}
IsInGroup = function() return true end
IsInRaid = function() return false end
UnitExists = function(u) return u == "party1" end
UnitName = function(u) return u == "player" and "郝无聊" or "郝漂亮" end
GetTime = function() return clock end
wipe = function(t) for k in pairs(t) do t[k] = nil end end
strsplit = function(sep, s, limit)
    local out, start, count = {}, 1, 1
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
strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
CreateFrame = function()
    local f = { RegisterEvent = function() end }
    function f:SetScript(_, fn) _G._on_event = fn end
    return f
end
function fire_due_timers(limit)
    local n = 0
    local progressed = true
    while progressed and n < (limit or 200) do
        progressed = false
        local i = 1
        while i <= #timers do
            if timers[i].due <= clock then
                local item = table.remove(timers, i)
                item.fn()
                n = n + 1
                progressed = true
            else
                i = i + 1
            end
        end
    end
    return n
end
function fire_all_timers(limit)
    local n = 0
    while #timers > 0 and n < (limit or 200) do
        local item = table.remove(timers, 1)
        item.fn()
        n = n + 1
    end
    return n
end
ns = {
    IsSecret = function() return false end,
    IsUnknownName = function(n) return not n or n == "" end,
    ShortPlayerName = function(n) return n and n:match("^([^-%s]+)") or nil end,
    GetTrackedQuestIDs = function() return {} end,
    GetLocalQuestState = function() return "missing" end,
    ScanActiveQuestLogEntries = function() return {} end,
}
"""


def _load_sync(lua_setup=""):
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(SYNC_STUBS)
    if lua_setup:
        lua.execute(lua_setup)
    loader = lua.eval("function(path, ns) assert(loadfile(path))(nil, ns) end")
    loader(str(REPO_ROOT / "HunterCoop" / "CoopSync.lua"), lua.globals().ns)
    return lua


class QuestLogSyncReliabilityTests(unittest.TestCase):
    def test_multichunk_qlog_survives_beyond_eight_seconds(self):
        lua = _load_sync()
        lua.execute(
            """
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_BGN\\t21;12", "PARTY", "郝漂亮")
            for i = 1, 12 do
                clock = 100 + (i * 1.2)
                fire_due_timers(200)
                local qid = 4000 + i
                local pkt = string.format("1\\tQLOG_DAT\\t21;%d^A^贫瘠之地^任务%d^P", qid, i)
                _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", pkt, "PARTY", "郝漂亮")
            end
            clock = 114.4
            fire_due_timers(200)
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_END\\t21;12", "PARTY", "郝漂亮")
            fire_due_timers(200)
            """
        )
        self.assertEqual(lua.eval("clock"), 114.4)
        self.assertIsNotNone(lua.eval("ns.partnerActiveQuests[4001]"))
        self.assertIsNotNone(lua.eval("ns.partnerActiveQuests[4012]"))
        self.assertEqual(lua.eval("ns.partnerActiveQuests[4001].title"), "任务1")
        sent = list(lua.eval("sent_packets").values())
        self.assertFalse(any(pkt.startswith("1\tQASK\t") for pkt in sent), sent)

    def test_stalled_qlog_times_out_and_asks_again(self):
        lua = _load_sync()
        lua.execute(
            """
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_BGN\\t22;4", "PARTY", "郝漂亮")
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_DAT\\t22;5001^A^贫瘠之地^半截任务^P", "PARTY", "郝漂亮")
            for t = 101, 109 do
                clock = t
                fire_due_timers(200)
            end
            """
        )
        self.assertIsNone(lua.eval("ns.partnerActiveQuests[5001]"))
        sent_early = list(lua.eval("sent_packets").values())
        self.assertFalse(any(pkt.startswith("1\tQASK\t") for pkt in sent_early), sent_early)

        lua.execute(
            """
            for t = 110, 123 do
                clock = t
                fire_due_timers(200)
            end
            """
        )
        sent = list(lua.eval("sent_packets").values())
        self.assertTrue(any(pkt.startswith("1\tQASK\t") for pkt in sent), sent)
        self.assertIsNone(lua.eval("ns.partnerActiveQuests[5001]"))

    def test_qask_does_not_restart_inflight_qlog_snap(self):
        lua = _load_sync(
            """
            ns.ScanActiveQuestLogEntries = function()
                local entries = {}
                for i = 1, 40 do
                    entries[i] = {
                        id = 6000 + i,
                        prog = "进行中",
                        zone = "贫瘠之地",
                        title = "同步任务" .. tostring(i),
                        pushable = true,
                    }
                end
                return entries
            end
            """
        )
        lua.execute("ns:SendActiveQuestLogSync(true)")
        lua.execute(
            """
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQASK\\t", "PARTY", "郝漂亮")
            fire_all_timers(400)
            """
        )
        sent = list(lua.eval("sent_packets").values())
        bgn = [pkt for pkt in sent if pkt.startswith("1\tQLOG_BGN\t")]
        self.assertEqual(len(bgn), 1, sent)
        self.assertTrue(bgn[0].startswith("1\tQLOG_BGN\t1;40"), bgn)
        self.assertTrue(all(len(pkt.encode("utf-8")) <= 255 for pkt in sent), sent)

    def test_qhint_only_sends_colliding_titles(self):
        lua = _load_sync(
            """
            ns.ScanActiveQuestLogEntries = function()
                return {
                    { id = 5722, prog = "进行中", zone = "怒焰裂谷", title = "寻找背包", pushable = true, hint = "背包" },
                    { id = 1001, prog = "进行中", zone = "杜隆塔尔", title = "野猪人", pushable = true, hint = "野猪人" },
                }
            end
            """
        )
        lua.execute(
            """
            ns:SendQuestHintSync(true)
            fire_all_timers(200)
            """
        )
        sent = list(lua.eval("sent_packets").values())
        self.assertTrue(any(pkt == "1\tQHINT\t" for pkt in sent), sent)
        self.assertFalse(any("5722^背包" in pkt or "1001^野猪人" in pkt for pkt in sent), sent)

        lua.execute(
            """
            wipe(sent_packets)
            ns.ScanActiveQuestLogEntries = function()
                return {
                    { id = 527, prog = "进行中", zone = "希尔斯布莱德丘陵", title = "希尔斯布莱德之战", pushable = true, hint = "希尔斯布莱德农民" },
                    { id = 528, prog = "进行中", zone = "希尔斯布莱德丘陵", title = "希尔斯布莱德之战", pushable = true, hint = "希尔斯布莱德议员" },
                    { id = 5722, prog = "进行中", zone = "怒焰裂谷", title = "寻找背包", pushable = true, hint = "背包" },
                }
            end
            ns:SendQuestHintSync(true)
            fire_all_timers(200)
            """
        )
        sent = list(lua.eval("sent_packets").values())
        joined = "\n".join(sent)
        self.assertIn("527^希尔斯布莱德农民", joined)
        self.assertIn("528^希尔斯布莱德议员", joined)
        self.assertNotIn("5722^背包", joined)

        lua.execute(
            """
            wipe(sent_packets)
            ns.partnerActiveQuests = {
                [527] = { id = 527, title = "希尔斯布莱德之战", prog = "进行中", zone = "希尔斯布莱德丘陵" },
            }
            ns.ScanActiveQuestLogEntries = function()
                return {
                    { id = 528, prog = "可交!", zone = "希尔斯布莱德丘陵", title = "希尔斯布莱德之战", pushable = true, hint = "希尔斯布莱德议员" },
                    { id = 5722, prog = "进行中", zone = "怒焰裂谷", title = "寻找背包", pushable = true, hint = "背包" },
                }
            end
            ns:SendQuestHintSync(true)
            fire_all_timers(200)
            """
        )
        sent = list(lua.eval("sent_packets").values())
        joined = "\n".join(sent)
        self.assertIn("528^希尔斯布莱德议员", joined)
        self.assertNotIn("5722^背包", joined)


def _load_sync_and_panel(lua_setup=""):
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(CORE_STUBS)
    lua.execute(SYNC_STUBS)
    lua.execute(
        """
        ns = {
            IsSecret = function() return false end,
            IsUnknownName = function(n) return not n or n == "" end,
            ShortPlayerName = function(n) return n and n:match("^([^-%s]+)") or nil end,
            GetTrackedQuestIDs = function() return {} end,
            GetLocalQuestState = function() return "missing" end,
        }
        """
    )
    loader = lua.eval("function(path, ns) assert(loadfile(path))(nil, ns) end")
    loader(str(REPO_ROOT / "HunterCoop" / "Core.lua"), lua.globals().ns)
    lua.execute("ns.db = HunterCoopDB")
    loader(str(REPO_ROOT / "HunterCoop" / "CoopSync.lua"), lua.globals().ns)
    loader(str(REPO_ROOT / "HunterCoop" / "QuestPrereqData.lua"), lua.globals().ns)
    loader(str(REPO_ROOT / "HunterCoop" / "QuestPanel.lua"), lua.globals().ns)
    if lua_setup:
        lua.execute(lua_setup)
    return lua, lua.globals().ns


class QuestSyncIndicatorTests(unittest.TestCase):
    def test_get_quest_sync_status_covers_disconnected_pending_receiving_sending_and_idle(self):
        lua = _load_sync(
            """
            ns.ScanActiveQuestLogEntries = function()
                return {
                    { id = 5722, prog = "进行中", zone = "怒焰裂谷", title = "寻找背包", pushable = true },
                }
            end
            """
        )
        ns = lua.globals().ns

        st = ns.GetQuestSyncStatus(ns)
        self.assertFalse(st.connected)
        self.assertFalse(st.synced)
        self.assertFalse(st.receiving)
        self.assertEqual(int(st.received), 0)
        self.assertEqual(int(st.total), 0)
        self.assertFalse(st.sending)

        lua.execute('ns.partnerName = "郝漂亮"')
        st = ns.GetQuestSyncStatus(ns)
        self.assertTrue(st.connected)
        self.assertFalse(st.synced)
        self.assertFalse(st.receiving)
        self.assertFalse(st.sending)

        lua.execute(
            """
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_BGN\\t31;2", "PARTY", "郝漂亮")
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_DAT\\t31;7001^A^贫瘠之地^十字路口^P", "PARTY", "郝漂亮")
            """
        )
        st = ns.GetQuestSyncStatus(ns)
        self.assertTrue(st.connected)
        self.assertFalse(st.synced)
        self.assertTrue(st.receiving)
        self.assertEqual(int(st.received), 1)
        self.assertEqual(int(st.total), 2)

        lua.execute(
            """
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_DAT\\t31;7002^A^贫瘠之地^野猪人^P", "PARTY", "郝漂亮")
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_END\\t31;2", "PARTY", "郝漂亮")
            """
        )
        st = ns.GetQuestSyncStatus(ns)
        self.assertTrue(st.synced)
        self.assertFalse(st.receiving)
        self.assertEqual(int(st.received), 0)
        self.assertEqual(int(st.total), 0)

        lua.execute("ns:SendActiveQuestLogSync(true)")
        st = ns.GetQuestSyncStatus(ns)
        self.assertTrue(st.sending)
        self.assertTrue(st.synced)

        lua.execute("fire_all_timers(200)")
        st = ns.GetQuestSyncStatus(ns)
        self.assertFalse(st.sending)
        self.assertTrue(st.synced)
        self.assertFalse(st.receiving)

    def test_pre_first_sync_does_not_mark_partner_rows_as_missed(self):
        lua, ns = _load_sync_and_panel(
            """
            ns.ScanActiveQuestLogEntries = function()
                return {
                    { id = 3006, title = "可推送漏接", prog = "进行中", zone = "贫瘠之地", pushable = true },
                }
            end
            """
        )
        lua.execute(
            """
            onquest_ids[3006] = true
            ns.partnerName = "郝漂亮"
            ns.partnerActiveQuests = {}
            """
        )
        analysis = ns.AnalyzeUnionQuests()
        missed = {int(item.qid) for item in analysis.missedItems.values()}
        diff = {int(item.qid) for item in analysis.diffItems.values()}
        pushable = {int(item.qid) for item in analysis.pushableMissed.values()}
        self.assertEqual(missed, set())
        self.assertEqual(diff, set())
        self.assertEqual(pushable, set())
        self.assertEqual(ns.GetQuestMismatchCount(ns), 0)
        pill = ns.FormatLiveProgPill("郝漂亮", None, True, True)
        self.assertIn("同步中...", pill)
        self.assertNotIn("未接", pill)
        self.assertEqual(ns.FormatQuestSyncButtonLabel(), "同步中...")
        self.assertEqual(ns.FormatMismatchEmptyText(), "正在同步队友任务日志，完成后会显示真实全局对齐结果")
        self.assertNotIn("100% 同步", ns.FormatMismatchEmptyText())

        lua.execute(
            """
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_BGN\\t41;1", "PARTY", "郝漂亮")
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_DAT\\t41;8001^A^贫瘠之地^队友任务^P", "PARTY", "郝漂亮")
            """
        )
        st = ns.GetQuestSyncStatus(ns)
        self.assertTrue(st.receiving)
        self.assertEqual(ns.FormatQuestSyncButtonLabel(), "同步中(1/1)")
        analysis = ns.AnalyzeUnionQuests()
        self.assertEqual({int(item.qid) for item in analysis.missedItems.values()}, set())

        lua.execute(
            """
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_END\\t41;1", "PARTY", "郝漂亮")
            """
        )
        st = ns.GetQuestSyncStatus(ns)
        self.assertTrue(st.synced)
        self.assertFalse(st.receiving)
        analysis = ns.AnalyzeUnionQuests()
        missed = {int(item.qid) for item in analysis.missedItems.values()}
        pushable = {int(item.qid) for item in analysis.pushableMissed.values()}
        self.assertEqual(missed, {3006, 8001})
        self.assertEqual(pushable, {3006})
        self.assertEqual(ns.GetQuestMismatchCount(ns), 2)
        pill = ns.FormatLiveProgPill("郝漂亮", None, True, False)
        self.assertIn("未接", pill)
        self.assertEqual(ns.FormatQuestSyncButtonLabel(), "刷新同步")
        self.assertNotIn("正在同步", ns.FormatMismatchEmptyText())

    def test_sync_button_label_tracks_receiving_sending_and_idle(self):
        lua, ns = _load_sync_and_panel(
            """
            ns.ScanActiveQuestLogEntries = function()
                return {
                    { id = 5722, prog = "进行中", zone = "怒焰裂谷", title = "寻找背包", pushable = true },
                }
            end
            """
        )
        self.assertEqual(ns.FormatQuestSyncButtonLabel(), "刷新同步")
        self.assertEqual(ns.FormatMismatchEmptyText(), "尚未连接到队友（组队后自动实时核对漏接任务）")

        lua.execute('ns.partnerName = "郝漂亮"')
        self.assertEqual(ns.FormatQuestSyncButtonLabel(), "同步中...")
        self.assertEqual(ns.FormatMismatchEmptyText(), "正在同步队友任务日志，完成后会显示真实全局对齐结果")

        lua.execute(
            """
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_BGN\\t51;46", "PARTY", "郝漂亮")
            for i = 1, 37 do
                local pkt = string.format("1\\tQLOG_DAT\\t51;%d^A^贫瘠之地^任务%d^P", 9000 + i, i)
                _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", pkt, "PARTY", "郝漂亮")
            end
            """
        )
        self.assertEqual(ns.FormatQuestSyncButtonLabel(), "同步中(37/46)")

        lua.execute(
            """
            for i = 38, 46 do
                local pkt = string.format("1\\tQLOG_DAT\\t51;%d^A^贫瘠之地^任务%d^P", 9000 + i, i)
                _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", pkt, "PARTY", "郝漂亮")
            end
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_END\\t51;46", "PARTY", "郝漂亮")
            """
        )
        self.assertEqual(ns.FormatQuestSyncButtonLabel(), "刷新同步")
        self.assertEqual(ns.FormatMismatchEmptyText(), "太棒了！你们两人的任务接取与完成状态 100% 同步！")

        lua.execute("ns:TriggerManualQuestSync()")
        self.assertEqual(ns.FormatQuestSyncButtonLabel(), "同步中...")
        lua.execute("fire_all_timers(400)")
        self.assertEqual(ns.FormatQuestSyncButtonLabel(), "刷新同步")

    def test_qlog_timeout_clears_receiving_and_notifies_views(self):
        lua = _load_sync()
        lua.execute(
            """
            refresh_count = 0
            ns.RefreshQuestPanel = function()
                refresh_count = refresh_count + 1
            end
            ns.partnerName = "郝漂亮"
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_BGN\\t61;4", "PARTY", "郝漂亮")
            """
        )
        self.assertTrue(lua.eval("ns:GetQuestSyncStatus().receiving"))
        self.assertGreaterEqual(lua.eval("refresh_count"), 1)

        lua.execute(
            """
            for t = 101, 114 do
                clock = t
                fire_due_timers(200)
            end
            """
        )
        st = lua.globals().ns.GetQuestSyncStatus(lua.globals().ns)
        self.assertFalse(st.receiving)
        self.assertFalse(st.synced)


def _load_align_stack(lua_setup=""):
    lua, ns = _load_core()
    loader = lua.eval("function(path, ns) assert(loadfile(path))(nil, ns) end")
    loader(str(REPO_ROOT / "HunterCoop" / "CoopData.lua"), lua.globals().ns)
    lua.execute("if ns.InitDataIndices then ns:InitDataIndices() end")
    loader(str(REPO_ROOT / "HunterCoop" / "QuestPrereqData.lua"), lua.globals().ns)
    lua.execute("if ns.RebuildQuestPrereqHints then ns:RebuildQuestPrereqHints() end")
    loader(str(REPO_ROOT / "HunterCoop" / "QuestPanel.lua"), lua.globals().ns)
    if lua_setup:
        lua.execute(lua_setup)
    return lua, lua.globals().ns


class QuestAlignRedesignTests(unittest.TestCase):
    def test_curzone_excludes_other_zone_misses_and_badge_matches_count(self):
        lua, ns = _load_align_stack(
            """
            ns.partnerName = "郝漂亮"
            ns.lastPartnerQuestSyncAt = 100
            ns.partnerActiveQuests = {
                [8101] = { id = 8101, title = "本区共享", prog = "进行中", zone = "贫瘠之地", pushable = true },
                [8102] = { id = 8102, title = "外区漏接", prog = "进行中", zone = "杜隆塔尔", pushable = true },
            }
            ns.ScanActiveQuestLogEntries = function()
                return {
                    { id = 8101, title = "本区共享", prog = "进行中", zone = "贫瘠之地", pushable = true },
                    { id = 8103, title = "本区独有", prog = "进行中", zone = "贫瘠之地", pushable = true },
                }
            end
            onquest_ids[8101] = true
            onquest_ids[8103] = true
            """
        )
        analysis = ns.AnalyzeUnionQuests()
        cur_ids = set(_lua_ids(analysis.curZoneItems))
        self.assertEqual(cur_ids, {8101, 8103})
        self.assertNotIn(8102, cur_ids)
        self.assertEqual(int(analysis.curZoneMismatchCnt), 1)
        self.assertEqual(ns.FormatAlignBadge(analysis.curZoneMismatchCnt, len(cur_ids)), "|cffffb84d!1|r/2")
        self.assertEqual(analysis.curZoneBadge, "|cffffb84d!1|r/2")
        rows = ns.BuildQuestDisplayRows(analysis, "curzone")
        self.assertEqual(set(_lua_ids(rows)), {8101, 8103})
        self.assertNotIn(8102, set(_lua_ids(rows)))

    def test_zone_order_current_then_count_then_mismatch_then_name(self):
        lua, ns = _load_align_stack(
            """
            ns.partnerName = "郝漂亮"
            ns.lastPartnerQuestSyncAt = 100
            ns.partnerActiveQuests = {
                [8201] = { id = 8201, title = "当前共享", prog = "进行中", zone = "贫瘠之地", pushable = true },
                [8202] = { id = 8202, title = "石爪漏接", prog = "进行中", zone = "石爪山脉", pushable = true },
            }
            ns.ScanActiveQuestLogEntries = function()
                return {
                    { id = 8201, title = "当前共享", prog = "进行中", zone = "贫瘠之地", pushable = true },
                    { id = 8211, title = "贫瘠额外", prog = "进行中", zone = "贫瘠之地", pushable = true },
                    { id = 8221, title = "银松甲", prog = "进行中", zone = "银松森林", pushable = true },
                    { id = 8222, title = "银松乙", prog = "进行中", zone = "银松森林", pushable = true },
                    { id = 8223, title = "银松丙", prog = "进行中", zone = "银松森林", pushable = true },
                    { id = 8231, title = "希尔斯甲", prog = "进行中", zone = "希尔斯布莱德丘陵", pushable = true },
                    { id = 8232, title = "希尔斯乙", prog = "进行中", zone = "希尔斯布莱德丘陵", pushable = true },
                    { id = 8241, title = "西部荒野甲", prog = "进行中", zone = "西部荒野", pushable = true },
                    { id = 8242, title = "西部荒野乙", prog = "进行中", zone = "西部荒野", pushable = true },
                }
            end
            """
        )
        analysis = ns.AnalyzeUnionQuests()
        order = [analysis.zoneOrder[i] for i in range(1, len(analysis.zoneOrder) + 1)]
        self.assertEqual(order[0], "贫瘠之地")
        self.assertEqual(order[1], "银松森林")
        self.assertEqual(order[2], "希尔斯布莱德丘陵")
        self.assertEqual(order[3], "西部荒野")
        self.assertEqual(order[4], "石爪山脉")

    def test_turnin_three_tiers_and_sort(self):
        lua, ns = _load_align_stack(
            """
            ns.partnerName = "郝漂亮"
            ns.lastPartnerQuestSyncAt = 100
            ns.partnerTurnedInQuests = { [8303] = true }
            ns.partnerActiveQuests = {
                [8301] = { id = 8301, title = "双方可交外区", prog = "可交!", zone = "银松森林", pushable = true, ready = true },
                [8302] = { id = 8302, title = "双方可交本区", prog = "可交!", zone = "贫瘠之地", pushable = true, ready = true },
                [8304] = { id = 8304, title = "仅我可交", prog = "进行中", zone = "贫瘠之地", pushable = true },
                [8305] = { id = 8305, title = "外区仅队友可交", prog = "可交!", zone = "石爪山脉", pushable = true, ready = true },
            }
            ns.ScanActiveQuestLogEntries = function()
                return {
                    { id = 8301, title = "双方可交外区", prog = "可交!", zone = "银松森林", pushable = true, ready = true },
                    { id = 8302, title = "双方可交本区", prog = "可交!", zone = "贫瘠之地", pushable = true, ready = true },
                    { id = 8303, title = "补交清尾", prog = "可交!", zone = "贫瘠之地", pushable = true, ready = true },
                    { id = 8304, title = "仅我可交", prog = "可交!", zone = "贫瘠之地", pushable = true, ready = true },
                    { id = 8306, title = "进行中不算", prog = "进行中", zone = "贫瘠之地", pushable = true },
                }
            end
            completed_ids[8303] = false
            """
        )
        analysis = ns.AnalyzeUnionQuests()
        ids = _lua_ids(analysis.turninItems)
        self.assertEqual(ids, [8302, 8301, 8303, 8304, 8305])
        by_id = {int(item.qid): item for item in analysis.turninItems.values()}
        self.assertTrue(by_id[8302].bothReady)
        self.assertTrue(by_id[8301].bothReady)
        self.assertTrue(by_id[8303].turninCleanup)
        self.assertTrue(by_id[8304].oneReady)
        self.assertNotIn(8306, set(ids))
        self.assertEqual(analysis.turninBadge, "|cffffb84d5|r")

    def test_mismatch_sort_shareable_then_blocked_then_progress_gap(self):
        lua, ns = _load_align_stack(
            """
            ns.partnerName = "郝漂亮"
            ns.lastPartnerQuestSyncAt = 100
            ns.partnerActiveQuests = {
                [8402] = { id = 8402, title = "队友可推给我", prog = "进行中", zone = "贫瘠之地", pushable = true },
                [8404] = { id = 8404, title = "进度差", prog = "可交!", zone = "贫瘠之地", pushable = true, ready = true },
                [8405] = { id = 8405, title = "外区可共享漏接", prog = "进行中", zone = "石爪山脉", pushable = true },
            }
            ns.ScanActiveQuestLogEntries = function()
                return {
                    { id = 8401, title = "我可推给队友", prog = "进行中", zone = "贫瘠之地", pushable = true },
                    { id = 8403, title = "不可共享漏接", prog = "进行中", zone = "贫瘠之地", pushable = false },
                    { id = 8404, title = "进度差", prog = "进行中", zone = "贫瘠之地", pushable = true },
                }
            end
            pushable_ids[8403] = false
            """
        )
        analysis = ns.AnalyzeUnionQuests()
        ids = _lua_ids(analysis.mismatchItems)
        self.assertEqual(ids[:2], [8401, 8402])
        self.assertEqual(ids[2], 8405)
        self.assertEqual(ids[3], 8403)
        self.assertIn(8404, _lua_ids(analysis.diffItems))
        self.assertEqual(_lua_ids(analysis.diffItems)[-1], 8404)
        self.assertEqual(ids[-1], 8404)
        self.assertEqual(analysis.mismatchBadge, "|cffffb84d5|r")

    def test_track_only_zone_quests_symmetric_shared_order(self):
        lua, ns = _load_align_stack()
        lua.execute(
            """
            watched = {}
            C_QuestLog.GetNumQuestWatches = function() return #watched end
            C_QuestLog.GetQuestIDForQuestWatchIndex = function(i) return watched[i] end
            C_QuestLog.RemoveQuestWatch = function(qid)
                for i = #watched, 1, -1 do
                    if watched[i] == qid then table.remove(watched, i) end
                end
            end
            C_QuestLog.AddQuestWatch = function(qid) watched[#watched + 1] = qid end
            C_QuestLog.IsOnQuest = function(qid) return onquest_ids[qid] == true end
            """
        )
        lua.execute(
            """
            ns.partnerName = "郝漂亮"
            ns.lastPartnerQuestSyncAt = 100
            ns.partnerActiveQuests = {
                [8501] = { id = 8501, title = "共享进行", prog = "进行中", zone = "贫瘠之地", pushable = true },
                [8502] = { id = 8502, title = "共享可交", prog = "可交!", zone = "贫瘠之地", pushable = true, ready = true },
                [8504] = { id = 8504, title = "队友独有", prog = "进行中", zone = "贫瘠之地", pushable = true },
            }
            ns.ScanActiveQuestLogEntries = function()
                return {
                    { id = 8502, title = "共享可交", prog = "可交!", zone = "贫瘠之地", pushable = true, ready = true },
                    { id = 8501, title = "共享进行", prog = "进行中", zone = "贫瘠之地", pushable = true },
                    { id = 8503, title = "我独有", prog = "进行中", zone = "贫瘠之地", pushable = true },
                    { id = 8599, title = "外区任务", prog = "进行中", zone = "杜隆塔尔", pushable = true },
                }
            end
            """
        )
        analysis_a = ns.AnalyzeUnionQuests()
        order_a = [int(qid) for qid in ns.CollectZoneTrackQuestIDs(ns, "贫瘠之地", analysis_a).values()]
        self.assertEqual(order_a, [8501, 8502, 8503])

        lua.execute(
            """
            ns.partnerActiveQuests = {
                [8501] = { id = 8501, title = "共享进行", prog = "进行中", zone = "贫瘠之地", pushable = true },
                [8502] = { id = 8502, title = "共享可交", prog = "可交!", zone = "贫瘠之地", pushable = true, ready = true },
                [8503] = { id = 8503, title = "我独有", prog = "进行中", zone = "贫瘠之地", pushable = true },
            }
            ns.ScanActiveQuestLogEntries = function()
                return {
                    { id = 8501, title = "共享进行", prog = "进行中", zone = "贫瘠之地", pushable = true },
                    { id = 8502, title = "共享可交", prog = "可交!", zone = "贫瘠之地", pushable = true, ready = true },
                    { id = 8504, title = "队友独有", prog = "进行中", zone = "贫瘠之地", pushable = true },
                }
            end
            """
        )
        analysis_b = ns.AnalyzeUnionQuests()
        order_b = [int(qid) for qid in ns.CollectZoneTrackQuestIDs(ns, "贫瘠之地", analysis_b).values()]
        self.assertEqual(order_b, [8501, 8502, 8504])
        self.assertEqual(order_a[:2], order_b[:2])
        watched = [int(qid) for qid in ns.TrackOnlyZoneQuests(ns, "贫瘠之地", analysis_b).values()]
        self.assertEqual(watched, [8501, 8502, 8504])
        self.assertEqual([int(x) for x in lua.eval("watched").values()], [8501, 8502, 8504])

        lua.execute(
            """
            watch_types = { [8501] = 0 }
            C_QuestLog.GetQuestWatchType = function(qid) return watch_types[qid] end
            C_QuestLog.IsOnQuest = function(qid) return true end
            C_QuestLog.RemoveQuestWatch = function(qid) watch_types[qid] = nil end
            C_QuestLog.AddQuestWatch = function(qid) watch_types[qid] = 1 end
            """
        )
        self.assertTrue(ns.ToggleQuestWatchByID(ns, 8501))
        self.assertIsNone(lua.eval("watch_types[8501]"))
        self.assertTrue(ns.ToggleQuestWatchByID(ns, 8501))
        self.assertEqual(int(lua.eval("watch_types[8501]")), 1)

    def test_find_suspected_prereq_same_title_and_same_zone_completed(self):
        lua, ns = _load_align_stack(
            """
            ns.partnerName = "郝漂亮"
            ns.lastPartnerQuestSyncAt = 100
            ns.partnerActiveQuests = {
                [527] = { id = 527, title = "希尔斯布莱德之战", prog = "进行中", zone = "希尔斯布莱德丘陵", pushable = true },
                [8602] = { id = 8602, title = "旧丘陵任务", prog = "进行中", zone = "希尔斯布莱德丘陵", pushable = true },
            }
            ns.ScanActiveQuestLogEntries = function()
                return {
                    { id = 528, title = "希尔斯布莱德之战", prog = "进行中", zone = "希尔斯布莱德丘陵", pushable = true },
                    { id = 8601, title = "新丘陵任务", prog = "进行中", zone = "希尔斯布莱德丘陵", pushable = true },
                }
            end
            completed_ids[8602] = true
            """
        )
        analysis = ns.AnalyzeUnionQuests()
        by_id = {int(item.qid): item for item in analysis.allItems.values()}
        suspects_528 = _lua_items(ns.FindSuspectedPrereqQuests(ns, by_id[528], analysis))
        self.assertGreaterEqual(len(suspects_528), 1)
        self.assertEqual(int(suspects_528[0].qid), 527)
        suspects_8601 = _lua_items(ns.FindSuspectedPrereqQuests(ns, by_id[8601], analysis))
        suspect_ids = {int(s.qid) for s in suspects_8601}
        self.assertIn(8602, suspect_ids)
        line = ns.FormatSuspectedPrereqLine(ns, by_id[528].prereqSuspects)
        self.assertIn("疑似前置", line)
        self.assertIn("#527", line)

        lua.execute(
            """
            ns.partnerActiveQuests = {
                [528] = { id = 528, title = "希尔斯布莱德之战", prog = "进行中", zone = "希尔斯布莱德丘陵", pushable = true },
            }
            ns.ScanActiveQuestLogEntries = function()
                return {
                    { id = 527, title = "希尔斯布莱德之战", prog = "进行中", zone = "希尔斯布莱德丘陵", pushable = true },
                }
            end
            """
        )
        analysis = ns.AnalyzeUnionQuests()
        by_id = {int(item.qid): item for item in analysis.allItems.values()}
        suspects = _lua_items(ns.FindSuspectedPrereqQuests(ns, by_id[528], analysis))
        self.assertEqual(int(suspects[0].qid), 527)

    def test_qreq_share_request_protocol_prints_and_refreshes(self):
        lua = _load_sync()
        lua.execute(
            """
            printed = {}
            refreshed = 0
            ns.Print = function(_, msg) printed[#printed + 1] = msg end
            ns.RefreshQuestPanel = function() refreshed = refreshed + 1 end
            ns.partnerName = "郝漂亮"
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQREQ\\t5722^寻找背包", "PARTY", "郝漂亮")
            """
        )
        printed = list(lua.eval("printed").values())
        self.assertTrue(any("[队友请求共享]" in str(msg) and "寻找背包" in str(msg) for msg in printed), printed)
        self.assertGreaterEqual(int(lua.eval("refreshed")), 1)

        lua.execute(
            """
            wipe(sent_packets)
            ns.partnerName = "郝漂亮"
            ns:SendQuestShareRequest(5722, "寻找背包")
            fire_all_timers(20)
            """
        )
        sent = list(lua.eval("sent_packets").values())
        self.assertTrue(any(pkt.startswith("1\tQREQ\t5722^寻找背包") for pkt in sent), sent)

    def test_builtin_prereq_hints_reuse_verified_coopdata_chains(self):
        lua, ns = _load_align_stack()
        info = ns.GetQuestPrereqInfo(ns, 5728)
        self.assertIsNotNone(info)
        self.assertEqual(int(info.prereqId), 5727)
        self.assertEqual(info.giverNpc, "萨尔")
        drink = ns.GetQuestPrereqInfo(ns, 1491)
        self.assertEqual(int(drink.prereqId), 865)
        self.assertEqual(drink.prereqTitle, "迅猛龙角")


def _stub_quest_tags(lua, tags):
    lua.execute(
        """
        quest_tags = {}
        C_QuestLog.GetQuestTagInfo = function(qid)
            return quest_tags[qid]
        end
        """
    )
    for qid, info in tags.items():
        if info is None:
            lua.execute(f"quest_tags[{int(qid)}] = nil")
        else:
            tag_id = "nil" if info.get("tagID") is None else str(int(info["tagID"]))
            tag_name = info.get("tagName")
            if tag_name is None:
                lua.execute(f"quest_tags[{int(qid)}] = {{ tagID = {tag_id} }}")
            else:
                lua.execute(
                    f"quest_tags[{int(qid)}] = {{ tagID = {tag_id}, tagName = {tag_name!r} }}"
                )


class DungeonQuestTagClassificationTests(unittest.TestCase):
    def test_group_elite_tag_is_not_dungeon_but_dungeon_and_raid_are(self):
        lua, ns = _load_core()
        self.assertFalse(ns.IsDungeonQuestTag(1, "精英"))
        self.assertFalse(ns.IsDungeonQuestTag(1, "组队"))
        self.assertFalse(ns.IsDungeonQuestTag(1, "Group"))
        self.assertTrue(ns.IsDungeonQuestTag(81, "地下城"))
        self.assertTrue(ns.IsDungeonQuestTag(62, "团队"))
        self.assertTrue(ns.IsDungeonQuestTag(85, "英雄"))
        self.assertTrue(ns.IsDungeonQuestTag(88, "Raid"))
        self.assertTrue(ns.IsDungeonQuestTag(89, "Raid"))
        self.assertTrue(ns.IsDungeonQuestTag(None, "地下城"))
        self.assertTrue(ns.IsDungeonQuestTag(None, "Dungeon"))
        lua.execute(
            """
            Enum = {
                QuestTag = {
                    Group = 1,
                    Raid = 62,
                    Dungeon = 81,
                    Heroic = 85,
                    Raid10 = 88,
                    Raid25 = 89,
                }
            }
            """
        )
        self.assertFalse(ns.IsDungeonQuestTag(1, "精英"))
        self.assertTrue(ns.IsDungeonQuestTag(81, "地下城"))
        self.assertTrue(ns.IsDungeonQuestTag(62, "团队"))
        self.assertTrue(ns.IsEliteQuestTag(1, "精英"))
        self.assertTrue(ns.IsEliteQuestTag(1, "组队"))
        self.assertTrue(ns.IsEliteQuestTag(None, "Elite"))
        self.assertFalse(ns.IsEliteQuestTag(81, "地下城"))
        self.assertFalse(ns.IsEliteQuestTag(62, "团队"))

    def test_elixir_of_pain_elite_quest_is_not_marked_dungeon(self):
        lua, ns = _load_align_stack()
        _stub_quest_tags(
            lua,
            {
                502: {"tagID": 1, "tagName": "精英"},
                5722: {"tagID": 81, "tagName": "地下城"},
                7001: {"tagID": 62, "tagName": "团队"},
            },
        )
        lua.execute(
            """
            onquest_ids[502] = true
            onquest_ids[5722] = true
            onquest_ids[7001] = true
            C_QuestLog.GetNumQuestLogEntries = function() return 6 end
            C_QuestLog.GetInfo = function(i)
                local rows = {
                    { title = "银松森林", isHeader = true },
                    { title = "苦楚药剂", questID = 502, isHeader = false },
                    { title = "怒焰裂谷", isHeader = true },
                    { title = "寻找背包", questID = 5722, isHeader = false },
                    { title = "团队任务", isHeader = true },
                    { title = "黑龙军团", questID = 7001, isHeader = false },
                }
                return rows[i]
            end
            """
        )
        entries = {int(e.id): e for e in ns.ScanActiveQuestLogEntries(ns).values()}
        self.assertFalse(entries[502].isDungeon)
        self.assertTrue(entries[502].isElite)
        self.assertTrue(entries[5722].isDungeon)
        self.assertFalse(entries[5722].isElite)
        self.assertTrue(entries[7001].isDungeon)
        self.assertFalse(entries[7001].isElite)

        elite = ns.BuildQuestLogEntry(ns, 502, "苦楚药剂", "银松森林", True)
        self.assertFalse(elite.isDungeon)
        self.assertTrue(elite.isElite)

        analysis = ns.AnalyzeUnionQuests()
        by_id = {int(item.qid): item for item in analysis.allItems.values()}
        dungeon_ids = {int(item.qid) for item in analysis.dungeonItems.values()}
        self.assertFalse(by_id[502].isDungeon)
        self.assertTrue(by_id[502].isElite)
        self.assertTrue(by_id[5722].isDungeon)
        self.assertFalse(by_id[5722].isElite)
        self.assertNotIn(502, dungeon_ids)
        self.assertIn(5722, dungeon_ids)
        self.assertIn(7001, dungeon_ids)
        elite_prefix = ns.FormatQuestTypeTag(by_id[502])
        dungeon_prefix = ns.FormatQuestTypeTag(by_id[5722])
        self.assertEqual(elite_prefix, "|cffffb84d[精英]|r ")
        self.assertNotIn("[副本]", elite_prefix)
        self.assertEqual(dungeon_prefix, "|cff7ec8ff[副本]|r ")
        self.assertNotIn("[精英]", dungeon_prefix)
        combined = ns.FormatQuestTypeTag(by_id[502]) + "|cff8e8e96[不可共享]|r "
        self.assertIn("[精英]", combined)
        self.assertIn("[不可共享]", combined)
        dungeon_rows = ns.BuildQuestDisplayRows(analysis, "dungeon")
        row_ids = {int(item.qid) for item in dungeon_rows.values() if item.kind == "livequest"}
        self.assertNotIn(502, row_ids)
        self.assertIn(5722, row_ids)
        self.assertIn(7001, row_ids)

    def test_sticky_knownquests_isdungeon_heals_on_remember_sanitize_and_rescan(self):
        lua, ns = _load_align_stack()
        _stub_quest_tags(lua, {502: {"tagID": 1, "tagName": "精英"}})
        lua.execute(
            """
            HunterCoopDB.knownQuests = {
                ["郝无聊"] = {
                    [502] = { title = "苦楚药剂", zone = "银松森林", isDungeon = true },
                }
            }
            ns.db = HunterCoopDB
            onquest_ids[502] = true
            """
        )
        ns.RememberMyQuestMeta(ns, 502, "苦楚药剂", "银松森林", True)
        self.assertTrue(lua.eval('HunterCoopDB.knownQuests["郝无聊"][502].isDungeon'))
        ns.RememberMyQuestMeta(ns, 502, "苦楚药剂", "银松森林", False)
        self.assertFalse(lua.eval('HunterCoopDB.knownQuests["郝无聊"][502].isDungeon'))

        lua.execute(
            """
            HunterCoopDB.knownQuests["郝无聊"][502].isDungeon = true
            """
        )
        ns.SanitizeCoopDB(lua.globals().HunterCoopDB)
        self.assertFalse(lua.eval('HunterCoopDB.knownQuests["郝无聊"][502].isDungeon'))

        lua.execute(
            """
            HunterCoopDB.knownQuests["郝无聊"][502].isDungeon = true
            C_QuestLog.GetNumQuestLogEntries = function() return 1 end
            C_QuestLog.GetInfo = function()
                return { title = "银松森林", isHeader = true, isCollapsed = true }
            end
            """
        )
        entries = {int(e.id): e for e in ns.ScanActiveQuestLogEntries(ns).values()}
        self.assertIn(502, entries)
        self.assertFalse(entries[502].isDungeon)
        self.assertFalse(lua.eval('HunterCoopDB.knownQuests["郝无聊"][502].isDungeon'))

    def test_sanitize_preserves_cached_dungeon_flag_when_tag_lookup_is_unknown(self):
        lua, ns = _load_align_stack()
        lua.execute(
            """
            C_QuestLog.GetQuestTagInfo = nil
            HunterCoopDB.knownQuests = {
                ["郝无聊"] = {
                    [7001] = { title = "黑龙军团", zone = "团队任务", isDungeon = true },
                    [502] = { title = "苦楚药剂", zone = "银松森林", isDungeon = true },
                }
            }
            ns.db = HunterCoopDB
            """
        )
        ns.SanitizeCoopDB(lua.globals().HunterCoopDB)
        self.assertTrue(lua.eval('HunterCoopDB.knownQuests["郝无聊"][7001].isDungeon'))
        self.assertTrue(lua.eval('HunterCoopDB.knownQuests["郝无聊"][502].isDungeon'))

        _stub_quest_tags(
            lua,
            {
                7001: {"tagID": 62, "tagName": "团队"},
                502: {"tagID": 1, "tagName": "精英"},
            },
        )
        ns.SanitizeCoopDB(lua.globals().HunterCoopDB)
        self.assertTrue(lua.eval('HunterCoopDB.knownQuests["郝无聊"][7001].isDungeon'))
        self.assertFalse(lua.eval('HunterCoopDB.knownQuests["郝无聊"][502].isDungeon'))
        self.assertFalse(lua.eval('HunterCoopDB.knownQuests["郝无聊"][7001].isElite'))
        self.assertTrue(lua.eval('HunterCoopDB.knownQuests["郝无聊"][502].isElite'))

    def test_visible_scan_keeps_cached_flags_when_tag_lookup_is_unknown(self):
        lua, ns = _load_align_stack()
        lua.execute(
            """
            C_QuestLog.GetQuestTagInfo = nil
            HunterCoopDB.knownQuests = {
                ["郝无聊"] = {
                    [7001] = { title = "黑龙军团", zone = "团队任务", isDungeon = true, isElite = false },
                    [502] = { title = "苦楚药剂", zone = "银松森林", isDungeon = false, isElite = true },
                }
            }
            ns.db = HunterCoopDB
            onquest_ids[7001] = true
            onquest_ids[502] = true
            C_QuestLog.GetNumQuestLogEntries = function() return 2 end
            C_QuestLog.GetInfo = function(i)
                local rows = {
                    { title = "黑龙军团", questID = 7001, isHeader = false },
                    { title = "苦楚药剂", questID = 502, isHeader = false },
                }
                return rows[i]
            end
            """
        )
        entries = {int(e.id): e for e in ns.ScanActiveQuestLogEntries(ns).values()}
        self.assertTrue(entries[7001].isDungeon)
        self.assertFalse(entries[7001].isElite)
        self.assertFalse(entries[502].isDungeon)
        self.assertTrue(entries[502].isElite)
        self.assertTrue(lua.eval('HunterCoopDB.knownQuests["郝无聊"][7001].isDungeon'))
        self.assertTrue(lua.eval('HunterCoopDB.knownQuests["郝无聊"][502].isElite'))

    def test_partner_only_elite_quest_gets_elite_label_from_local_tag_lookup(self):
        lua, ns = _load_align_stack()
        _stub_quest_tags(lua, {502: {"tagID": 1, "tagName": "精英"}})
        lua.execute(
            """
            ns.partnerName = "郝漂亮"
            ns.lastPartnerQuestSyncAt = 100
            ns.partnerActiveQuests = {
                [502] = { id = 502, title = "苦楚药剂", prog = "进行中", zone = "银松森林", pushable = true },
            }
            ns.ScanActiveQuestLogEntries = function()
                return {}
            end
            """
        )
        analysis = ns.AnalyzeUnionQuests()
        by_id = {int(item.qid): item for item in analysis.allItems.values()}
        dungeon_ids = {int(item.qid) for item in analysis.dungeonItems.values()}
        self.assertIsNone(by_id[502].myEntry)
        self.assertTrue(by_id[502].isElite)
        self.assertFalse(by_id[502].isDungeon)
        self.assertNotIn(502, dungeon_ids)
        self.assertEqual(ns.FormatQuestTypeTag(by_id[502]), "|cffffb84d[精英]|r ")


if __name__ == "__main__":
    unittest.main()



