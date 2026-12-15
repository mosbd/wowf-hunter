import contextlib
import io
import sys
import tempfile
import unittest
from datetime import date
from pathlib import Path
from unittest import mock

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


class ProtocolGuardTests(unittest.TestCase):
    def test_coop_sends_are_bounded_and_report_failures(self):
        text = (REPO_ROOT / "HunterCoop" / "CoopSync.lua").read_text(encoding="utf-8")
        self.assertIn("if #pkt > MAX_ADDON_MESSAGE_BYTES then", text)
        self.assertIn("return ok and sent ~= false", text)
        self.assertIn('FitValue("QNEW"', text)
        self.assertIn('FitValue("WP"', text)
        self.assertIn('FitValue("ALERT"', text)
        self.assertIn("TruncateUtf8(token, 180)", text)

    def test_rare_hunter_also_guards_the_byte_limit(self):
        text = (REPO_ROOT / "RareHunter" / "PartySync.lua").read_text(encoding="utf-8")
        self.assertIn("if #payload > MAX_ADDON_MESSAGE_BYTES then", text)
        self.assertIn("return ok and sent ~= false", text)


class KnowledgeGovernanceTests(unittest.TestCase):
    def test_repository_knowledge_metadata_and_links_are_current(self):
        errors: list[str] = []
        validate.check_knowledge_governance(errors)
        validate.check_markdown_links(errors)
        self.assertEqual(errors, [])

    def test_stale_knowledge_is_rejected(self):
        errors: list[str] = []
        validate.check_knowledge_governance(errors, today=date(2030, 1, 1))
        self.assertTrue(any(error.startswith("[KNOWLEDGE-STALE]") for error in errors), errors)

    def test_nested_orphan_docs_are_detected(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "docs" / "nested").mkdir(parents=True)
            (root / "AGENTS.md").write_text("# Agents\n", encoding="utf-8")
            (root / "docs" / "nested" / "guide.md").write_text("# Guide\n", encoding="utf-8")
            errors: list[str] = []
            validate.check_knowledge_governance(errors, root=temp)
            self.assertTrue(any("docs/nested/guide.md" in error for error in errors), errors)

    def test_broken_local_markdown_link_is_detected(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "AGENTS.md").write_text("# Agents\n", encoding="utf-8")
            (root / "README.md").write_text(
                "See [the missing guide](docs/missing.md).\n", encoding="utf-8"
            )
            errors: list[str] = []
            validate.check_markdown_links(errors, root=temp)
            self.assertTrue(any(error.startswith("[DOC-LINK]") for error in errors), errors)


class PrivacyTests(unittest.TestCase):
    def test_all_rfc1918_ranges_are_detected(self):
        for octets in (["10", "0", "0", "2"], ["172", "16", "0", "2"], ["192", "168", "1", "2"]):
            address = ".".join(octets)
            hits = validate.find_privacy_violations(f"host={address}")
            self.assertTrue(any(desc == "RFC1918 private IPv4" for desc, _ in hits), address)

    def test_public_addresses_builds_and_web_paths_are_clean(self):
        for value in (
            "Build 1.60.1.71346",
            ".".join(["8", "8", "8", "8"]),
            "https://example.com/home/guide",
        ):
            self.assertEqual(validate.find_privacy_violations(value), [], value)

    def test_user_home_paths_are_detected(self):
        sep = chr(92)
        paths = [
            sep.join(["C:", "Users", "alice", "notes.txt"]),
            "/".join(["", "home", "alice", "notes.txt"]),
            "/".join(["", "Users", "alice", "notes.txt"]),
        ]
        for path in paths:
            hits = validate.find_privacy_violations(path)
            self.assertTrue(any("user-home" in desc for desc, _ in hits), path)

    def test_ssh_wtf_and_pem_patterns_are_detected(self):
        ssh_path = "/".join([".ssh", "id_" + "ed25519"])
        wtf_path = chr(92).join(["WTF", "Account", "123#1"])
        pem_header = "-----BEGIN " + "RSA " + "PRIVATE KEY-----"
        for value in (ssh_path, wtf_path, pem_header):
            self.assertTrue(validate.find_privacy_violations(value), value)

    def test_privacy_scan_failure_is_not_silently_ignored(self):
        errors: list[str] = []
        with mock.patch.object(validate.subprocess, "run", side_effect=FileNotFoundError("git")):
            validate.check_privacy_hygiene(errors)
        self.assertTrue(any(error.startswith("[PRIVACY-SCAN]") for error in errors), errors)


class MirrorSyncTests(unittest.TestCase):
    def test_implicit_sync_switch_is_rejected(self):
        stderr = io.StringIO()
        with contextlib.redirect_stderr(stderr), self.assertRaises(SystemExit) as raised:
            validate.parse_args(["--sync"])
        self.assertEqual(raised.exception.code, 2)
        self.assertIn("--sync-from", stderr.getvalue())

    def test_sync_copies_only_from_the_explicit_source(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "RareHunter").mkdir()
            (root / "HunterCoop").mkdir()
            rare = root / "RareHunter" / "SuiteShell.lua"
            coop = root / "HunterCoop" / "SuiteShell.lua"
            rare.write_text("rare", encoding="utf-8")
            coop.write_text("coop", encoding="utf-8")

            validate.sync_mirror("RareHunter", root=temp)
            self.assertEqual(coop.read_text(encoding="utf-8"), "rare")

            coop.write_text("new-coop", encoding="utf-8")
            validate.sync_mirror("HunterCoop", root=temp)
            self.assertEqual(rare.read_text(encoding="utf-8"), "new-coop")


if __name__ == "__main__":
    unittest.main()
