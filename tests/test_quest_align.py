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
    loader(str(REPO_ROOT / "HunterCoop" / "QuestPanel.lua"), lua.globals().ns)
    return lua.globals().ns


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
        self.assertEqual(fail.reason, "缺前置/不满足条件")
        self.assertTrue(fail.permanent)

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
        self.assertEqual(missed, {3003, 3006})
        self.assertEqual(pushable, {3006})
        self.assertEqual(ns.GetQuestMismatchCount(ns), 2)

        by_id = {int(item.qid): item for item in analysis.allItems.values()}
        self.assertTrue(by_id[3001].unshareable)
        self.assertFalse(by_id[3001].mismatch)
        self.assertTrue(by_id[3002].partnerDone)
        self.assertFalse(by_id[3002].mismatch)
        self.assertTrue(by_id[3004].unshareable)
        self.assertFalse(by_id[3004].mismatch)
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
        self.assertEqual(ns.FormatMismatchEmptyText(), "正在同步队友任务日志，完成后会显示真实漏接与差异")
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
        self.assertEqual(ns.FormatMismatchEmptyText(), "正在同步队友任务日志，完成后会显示真实漏接与差异")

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


if __name__ == "__main__":
    unittest.main()
