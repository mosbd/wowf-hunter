import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from scripts import validate


class LuaSyntaxTests(unittest.TestCase):
    def test_accepts_leveled_long_string(self):
        errors: list[str] = []
        validate.check_lua_syntax(
            "probe.lua", "local s = [==[ text ]] still ]==]\nreturn s\n", errors
        )
        self.assertEqual(errors, [])

    def test_rejects_invalid_lua_syntax(self):
        errors: list[str] = []
        validate.check_lua_syntax("probe.lua", "local = 1\n", errors)
        self.assertTrue(any(error.startswith("[LUA-SYNTAX]") for error in errors), errors)

    def test_rejects_disabled_combat_log_event(self):
        errors: list[str] = []
        validate.check_lua_syntax(
            "probe.lua", 'local event = "COMBAT_LOG_EVENT_UNFILTERED"\n', errors
        )
        self.assertTrue(any(error.startswith("[ENGINE-16001]") for error in errors), errors)


class ContractTests(unittest.TestCase):
    def test_repository_versions_and_contracts_match(self):
        errors: list[str] = []
        validate.check_version_consistency(errors)
        validate.check_coop_data_contract(errors)
        self.assertEqual(errors, [])

    def test_version_drift_is_detected(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "HunterCoop").mkdir()
            (root / "RareHunter").mkdir()
            (root / "HunterCoop" / "HunterCoop.toc").write_text(
                "## Interface: 16001\n## Version: 0.5.0\n", encoding="utf-8"
            )
            (root / "HunterCoop" / "CoopSync.lua").write_text(
                'local ADDON_VER = "0.4.0"\n', encoding="utf-8"
            )
            (root / "RareHunter" / "RareHunter.toc").write_text(
                "## Interface: 16001\n## Version: 0.9.0\n", encoding="utf-8"
            )
            (root / "RareHunter" / "PartySync.lua").write_text(
                'local ADDON_VER = "0.9.0"\n', encoding="utf-8"
            )
            errors: list[str] = []
            validate.check_version_consistency(errors, root=temp)
            self.assertTrue(any("HunterCoop" in error for error in errors), errors)

    def test_action_text_over_limit_is_detected(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "HunterCoop").mkdir()
            too_long = "x" * 16
            (root / "HunterCoop" / "CoopData.lua").write_text(
                f'ns.MOB_BRIEFS = {{ [1] = {{ tank = "{too_long}", sniper = "ok", '
                'badge = "boss" } }\n',
                encoding="utf-8",
            )
            errors: list[str] = []
            validate.check_coop_data_contract(errors, root=temp)
            self.assertTrue(any("[CONTRACT]" in error and "tank" in error for error in errors), errors)


if __name__ == "__main__":
    unittest.main()
