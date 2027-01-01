import unittest
from pathlib import Path

from lupa import LuaRuntime

REPO_ROOT = Path(__file__).resolve().parents[1]


def _load_lua(relative_path: str, extra_setup: str = ""):
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(
        """
        printed = {}
        toggle_world_map_calls = 0
        show_ui_panel_calls = 0
        quest_map_open_calls = 0
        selected_quest = nil
        ToggleWorldMap = function() toggle_world_map_calls = toggle_world_map_calls + 1 end
        ShowUIPanel = function() show_ui_panel_calls = show_ui_panel_calls + 1 end
        QuestMapFrame_OpenToQuestDetails = function()
            quest_map_open_calls = quest_map_open_calls + 1
        end
        WorldMapFrame = {
            shown = false,
            IsShown = function(self) return self.shown end,
            GetCanvas = function() return nil end,
            GetMapID = function() return 947 end,
            HookScript = function() end,
        }
        C_QuestLog = {
            SetSelectedQuest = function(qid) selected_quest = qid end,
            GetTitleForQuestID = function() return "苦楚药剂" end,
            GetQuestObjectives = function()
                return { { text = "收集药剂: 0/6" } }
            end,
        }
        GetInstanceInfo = function() return "艾泽拉斯", "none", 0, "", 0, 0, false, 0 end
        """
    )
    if extra_setup:
        lua.execute(extra_setup)
    lua.execute("ns = { IsSecret = function() return false end }")
    lua.execute(
        "ns.Print = function(_, msg) printed[#printed + 1] = msg end"
    )
    loader = lua.eval("function(path, ns) assert(loadfile(path))(nil, ns) end")
    loader(str(REPO_ROOT / relative_path), lua.globals().ns)
    return lua, lua.globals().ns


class WorldMapTaintRuntimeTests(unittest.TestCase):
    def test_open_quest_details_does_not_open_world_map(self):
        lua, ns = _load_lua("HunterCoop/QuestPanel.lua")
        ns.GetQuestObjectiveHint = lua.eval(
            "function(_, qid) return '收集药剂' end"
        )
        self.assertTrue(ns.OpenQuestDetails(ns, 123))
        self.assertEqual(lua.globals().selected_quest, 123)
        self.assertEqual(lua.globals().quest_map_open_calls, 0)
        self.assertEqual(lua.globals().show_ui_panel_calls, 0)
        self.assertEqual(lua.globals().toggle_world_map_calls, 0)
        printed = list(lua.globals().printed.values())
        self.assertTrue(any("苦楚药剂" in str(msg) for msg in printed), printed)
        self.assertTrue(any("按 L 打开任务日志" in str(msg) for msg in printed), printed)

    def test_open_dungeon_map_preview_asks_player_to_press_m(self):
        lua, ns = _load_lua("HunterCoop/RouteTracker.lua")
        lua.execute(
            """
            ns.DUNGEON_BY_KEY = {
                wc = { key = "wc", name = "哀嚎洞穴", steps = { { floor = 1 } }, floors = { {} } }
            }
            ns.DUNGEON_BY_INSTANCE_ID = {}
            ns.DUNGEONS = { ns.DUNGEON_BY_KEY.wc }
            ns.db = { stepProgress = { wc = 1 }, activeDungeonKey = "wc" }
            """
        )
        ns.OpenDungeonMapPreview(ns, "wc")
        self.assertEqual(lua.globals().toggle_world_map_calls, 0)
        self.assertEqual(lua.globals().show_ui_panel_calls, 0)
        printed = list(lua.globals().printed.values())
        self.assertTrue(any("请按 M 打开大地图" in str(msg) for msg in printed), printed)

    def test_open_dungeon_map_preview_refreshes_when_map_already_shown(self):
        lua, ns = _load_lua("HunterCoop/RouteTracker.lua")
        lua.execute(
            """
            ns.DUNGEON_BY_KEY = {
                wc = { key = "wc", name = "哀嚎洞穴", steps = { { floor = 1 } }, floors = { {} } }
            }
            ns.DUNGEON_BY_INSTANCE_ID = {}
            ns.DUNGEONS = { ns.DUNGEON_BY_KEY.wc }
            ns.db = { stepProgress = { wc = 1 }, activeDungeonKey = "wc" }
            WorldMapFrame.shown = true
            refresh_calls = 0
            ns.RefreshDungeonMapPins = function() refresh_calls = refresh_calls + 1 end
            """
        )
        ns.OpenDungeonMapPreview(ns, "wc")
        self.assertEqual(lua.globals().toggle_world_map_calls, 0)
        self.assertEqual(lua.globals().show_ui_panel_calls, 0)
        self.assertEqual(lua.globals().refresh_calls, 1)


if __name__ == "__main__":
    unittest.main()
