import re
import unittest
from pathlib import Path

from lupa import LuaRuntime

REPO_ROOT = Path(__file__).resolve().parents[1]


def _load_coop_data():
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(
        """
        wipe = function(t) for k in pairs(t) do t[k] = nil end end
        ns = {}
        """
    )
    loader = lua.eval("function(path, ns) assert(loadfile(path))(nil, ns) end")
    loader(str(REPO_ROOT / "HunterCoop" / "CoopData.lua"), lua.globals().ns)
    lua.execute("ns:InitDataIndices()")
    return lua.globals().ns


def _tier_keys():
    text = (REPO_ROOT / "HunterCoop" / "MainPanel.lua").read_text(encoding="utf-8")
    block = re.search(r"local DUNGEON_TIERS = \{(.+?)\n\}", text, re.S)
    if not block:
        raise AssertionError("DUNGEON_TIERS not found")
    keys = []
    for raw in re.findall(r"keys\s*=\s*\{([^}]*)\}", block.group(1)):
        keys.extend(re.findall(r'"([^"]+)"', raw))
    return keys


class DungeonGuideCoverageTests(unittest.TestCase):
    def test_thirty_dungeons_have_unique_keys_and_instance_ids(self):
        ns = _load_coop_data()
        dungeons = list(ns.DUNGEONS.values())
        self.assertEqual(len(dungeons), 30)
        keys = [d.key for d in dungeons]
        instance_ids = [int(d.instanceID) for d in dungeons]
        self.assertEqual(len(keys), len(set(keys)))
        self.assertEqual(len(instance_ids), len(set(instance_ids)))
        self.assertTrue(all(isinstance(i, int) and i > 0 for i in instance_ids))

    def test_every_floor_grid_has_the_required_integer_tiles(self):
        ns = _load_coop_data()
        for dungeon in ns.DUNGEONS.values():
            floors = list((dungeon.floors or {}).values())
            if dungeon.key == "alcaz":
                self.assertEqual(floors, [])
                continue
            self.assertGreaterEqual(len(floors), 1, dungeon.key)
            for floor in floors:
                tiles = [int(tile) for tile in floor.tiles.values()]
                if floor.grid == "4x3":
                    self.assertEqual(len(tiles), 12, dungeon.key)
                elif floor.grid == "3x2":
                    self.assertEqual(len(tiles), 6, dungeon.key)
                else:
                    self.fail(f"{dungeon.key} has unexpected grid {floor.grid}")
                self.assertTrue(all(tile > 0 for tile in tiles), dungeon.key)

    def test_dungeon_tiers_match_coop_data_one_to_one(self):
        ns = _load_coop_data()
        data_keys = [d.key for d in ns.DUNGEONS.values()]
        tier_keys = _tier_keys()
        self.assertEqual(sorted(tier_keys), sorted(data_keys))
        self.assertEqual(len(tier_keys), len(set(tier_keys)))

    def test_forever_mid_late_dungeons_do_not_invent_quest_ids(self):
        ns = _load_coop_data()
        for key in ("sunkencity", "krodok", "alcaz", "demonsfall", "blackmaw", "karacrypt", "shapers"):
            dungeon = ns.DUNGEON_BY_KEY[key]
            self.assertIsNotNone(dungeon, key)
            self.assertEqual(list((dungeon.quests or {}).values()), [], key)
            self.assertIn("[新]", dungeon.navTitle or "")


if __name__ == "__main__":
    unittest.main()
