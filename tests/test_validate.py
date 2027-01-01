import contextlib
import codecs
import io
import json
import shutil
import sys
import tempfile
import unittest
from datetime import date
from pathlib import Path
from unittest import mock

from lupa import LuaRuntime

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

    def test_rejects_lua_53_only_syntax(self):
        for source in (
            "local x = 7 // 2\n",
            "local x = 7 & 2\n",
            "for i = 1, 2 do goto continue end\n",
        ):
            errors: list[str] = []
            validate.check_lua_syntax("probe.lua", source, errors)
            self.assertTrue(any(error.startswith("[LUA51]") for error in errors), errors)

    def test_rejects_break_outside_a_loop_or_inside_a_nested_function(self):
        for source in (
            "break\n",
            "while true do local function f() break end end\n",
        ):
            errors: list[str] = []
            validate.check_lua_syntax("probe.lua", source, errors)
            self.assertTrue(
                any(error.startswith("[LUA51]") and "break outside" in error for error in errors),
                errors,
            )

    def test_accepts_break_inside_loop_bodies(self):
        for source in (
            "while true do break end\n",
            "for i = 1, 2 do if i == 1 then break end end\n",
            "repeat break until true\n",
        ):
            errors: list[str] = []
            validate.check_lua_syntax("probe.lua", source, errors)
            self.assertEqual(errors, [], source)

    def test_rejects_lua_54_local_attributes(self):
        errors: list[str] = []
        validate.check_lua_syntax("probe.lua", "local x <const> = 1\n", errors)
        self.assertTrue(any("local attribute" in error for error in errors), errors)

    def test_rejects_out_of_scope_lowercase_local(self):
        source = (
            "local list = {}\n"
            "for _, e in ipairs(list) do local id = e.id end\n"
            "for qid, _ in pairs(list) do list[1] = e.id end\n"
        )
        errors: list[str] = []
        validate.check_lua_scope("probe.lua", source, errors)
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("undeclared lowercase global 'e'", errors[0])

    def test_scope_check_accepts_leveled_long_strings_and_methods(self):
        source = (
            "local obj = {}\n"
            "function obj:run(a)\n"
            "  local s = [==[ out ]==]\n"
            "  if a then local inner = 1 return inner else return self, s end\n"
            "end\n"
        )
        errors: list[str] = []
        validate.check_lua_scope("probe.lua", source, errors)
        self.assertEqual(errors, [])

    def test_rejects_call_to_later_camelcase_local_function(self):
        source = (
            "local function VisibleDeals()\n"
            "  return DealKey({})\n"
            "end\n"
            "local function DealKey(deal)\n"
            "  return tostring(deal)\n"
            "end\n"
        )
        errors: list[str] = []
        validate.check_lua_local_order("probe.lua", source, errors)
        self.assertTrue(any(error.startswith("[LUA-LOCAL-ORDER]") and "DealKey" in error for error in errors), errors)

    def test_local_order_accepts_forward_declaration_and_prior_definition(self):
        source = (
            "local QueryCurrentItem\n"
            "local function Advance()\n"
            "  QueryCurrentItem()\n"
            "end\n"
            "local function DealKey(deal)\n"
            "  return tostring(deal)\n"
            "end\n"
            "local function VisibleDeals(deal)\n"
            "  return DealKey(deal)\n"
            "end\n"
            "QueryCurrentItem = function()\n"
            "  Advance()\n"
            "end\n"
        )
        errors: list[str] = []
        validate.check_lua_local_order("probe.lua", source, errors)
        self.assertEqual(errors, [])


class WorldMapTaintGuardTests(unittest.TestCase):
    def test_repository_lua_has_no_worldmap_taint_patterns(self):
        errors: list[str] = []
        validate.check_worldmap_taint(errors)
        self.assertEqual(errors, [])

    def test_forbidden_worldmap_patterns_are_detected(self):
        samples = {
            "add_provider.lua": "WorldMapFrame:AddDataProvider({})\n",
            "set_script.lua": 'WorldMapFrame:SetScript("OnShow", function() end)\n',
            "toggle.lua": "ToggleWorldMap()\n",
            "show_panel.lua": "ShowUIPanel(WorldMapFrame)\n",
            "quest_details.lua": "QuestMapFrame_OpenToQuestDetails(12)\n",
            "chat_link.lua": 'ChatEdit_InsertLink("link")\n',
            "parent_map.lua": 'CreateFrame("Frame", nil, WorldMapFrame)\n',
            "parent_scroll.lua": 'CreateFrame("Frame", nil, WorldMapFrame.ScrollContainer)\n',
            "parent_alias.lua": (
                "local mapContainer = WorldMapFrame.ScrollContainer or WorldMapFrame.BorderFrame or WorldMapFrame\n"
                'CreateFrame("Frame", nil, mapContainer)\n'
            ),
            "pcall_toggle.lua": "pcall(ToggleWorldMap)\n",
            "pcall_quest.lua": "pcall(QuestMapFrame_OpenToQuestDetails, 12)\n",
            "pcall_show.lua": "pcall(ShowUIPanel, WorldMapFrame)\n",
            "pcall_parent.lua": 'pcall(CreateFrame, "Frame", nil, WorldMapFrame)\n',
            "write_field.lua": "WorldMapFrame._hcOverlay = true\n",
            "write_canvas.lua": "WorldMapFrame:GetCanvas().customPin = true\n",
            "canvas_setscript.lua": 'WorldMapFrame:GetCanvas():SetScript("OnMouseUp", function() end)\n',
        }
        for filename, source in samples.items():
            with tempfile.TemporaryDirectory() as temp:
                root = Path(temp)
                (root / "HunterCoop").mkdir()
                (root / "RareHunter").mkdir()
                (root / "HunterCoop" / filename).write_text(source, encoding="utf-8")
                errors: list[str] = []
                validate.check_worldmap_taint(errors, root=temp)
                self.assertTrue(
                    any(error.startswith("[WORLDMAP-TAINT]") for error in errors),
                    (filename, errors),
                )

    def test_safe_overlay_hooks_are_allowed(self):
        source = (
            "local canvas = WorldMapFrame:GetCanvas()\n"
            'local overlay = CreateFrame("Frame", nil, canvas)\n'
            'local direct = CreateFrame("Frame", nil, WorldMapFrame:GetCanvas())\n'
            'WorldMapFrame:HookScript("OnShow", function() end)\n'
            'hooksecurefunc(WorldMapFrame, "OnMapChanged", function() end)\n'
        )
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "HunterCoop").mkdir()
            (root / "RareHunter").mkdir()
            (root / "HunterCoop" / "safe.lua").write_text(source, encoding="utf-8")
            errors: list[str] = []
            validate.check_worldmap_taint(errors, root=temp)
            self.assertEqual(errors, [])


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

    def test_quoted_keys_and_non_string_values_are_rejected(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "HunterCoop").mkdir()
            (root / "HunterCoop" / "CoopData.lua").write_text(
                'ns.MOB_BRIEFS = { [1] = { grid = 3, ["badge"] = "invalid" } }\n',
                encoding="utf-8",
            )
            errors: list[str] = []
            validate.check_coop_data_contract(errors, root=temp)
            self.assertTrue(any("grid must be a string literal" in error for error in errors), errors)
            self.assertTrue(any("badge='invalid'" in error for error in errors), errors)


class ProtocolGuardTests(unittest.TestCase):
    def test_coop_sends_are_bounded_and_report_failures(self):
        text = (REPO_ROOT / "HunterCoop" / "CoopSync.lua").read_text(encoding="utf-8")
        self.assertIn("if #pkt > MAX_ADDON_MESSAGE_BYTES then", text)
        self.assertIn("return ok and IsAddonSendSuccess(sent)", text)
        self.assertIn('FitValue("QNEW"', text)
        self.assertIn('FitValue("WP"', text)
        self.assertIn('FitValue("ALERT"', text)
        self.assertIn("TruncateUtf8(token, 180)", text)
        errors: list[str] = []
        validate.check_coop_sync_protocol(errors)
        self.assertEqual(errors, [])
        validate.check_loot_compare_contract(errors)
        self.assertEqual(errors, [])

    def test_rare_hunter_also_guards_the_byte_limit(self):
        text = (REPO_ROOT / "RareHunter" / "PartySync.lua").read_text(encoding="utf-8")
        self.assertIn("if #payload > MAX_ADDON_MESSAGE_BYTES then", text)
        self.assertIn("return ok and IsAddonSendSuccess(sent)", text)

    @staticmethod
    def _load_addon_namespace(relative_path: str):
        lua = LuaRuntime(unpack_returned_tuples=True)
        lua.execute(
            "ns = {}\n"
            "C_ChatInfo = { RegisterAddonMessagePrefix = function() end }\n"
            "CreateFrame = function() return { RegisterEvent = function() end, "
            "SetScript = function() end } end\n"
        )
        loader = lua.eval(
            "function(path, ns) local fn = assert(loadfile(path)); fn(nil, ns) end"
        )
        loader(str(REPO_ROOT / relative_path), lua.globals().ns)
        return lua, lua.globals().ns

    def test_numeric_send_results_use_the_success_enum(self):
        for relative_path in ("HunterCoop/CoopSync.lua", "RareHunter/PartySync.lua"):
            lua, ns = self._load_addon_namespace(relative_path)
            lua.execute("Enum = { SendAddonMessageResult = { Success = 0 } }")
            self.assertTrue(ns.IsAddonSendSuccess(0), relative_path)
            self.assertFalse(ns.IsAddonSendSuccess(1), relative_path)
            self.assertFalse(ns.IsAddonSendSuccess(3), relative_path)

    def test_legacy_boolean_and_nil_send_results_still_work(self):
        for relative_path in ("HunterCoop/CoopSync.lua", "RareHunter/PartySync.lua"):
            lua, ns = self._load_addon_namespace(relative_path)
            lua.execute("Enum = nil")
            self.assertTrue(ns.IsAddonSendSuccess(True), relative_path)
            self.assertFalse(ns.IsAddonSendSuccess(False), relative_path)
            self.assertTrue(ns.IsAddonSendSuccess(None), relative_path)
            self.assertTrue(ns.IsAddonSendSuccess(0), relative_path)

    def test_staged_qlog_commit_and_throttle_retry_queue(self):
        lua = LuaRuntime(unpack_returned_tuples=True)
        lua.execute(
            """
            sent_packets = {}
            timers = {}
            throttle_next = false
            Enum = { SendAddonMessageResult = { Success = 0, AddonMessageThrottle = 3 } }
            C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
            C_ChatInfo = {
                RegisterAddonMessagePrefix = function() end,
                SendAddonMessage = function(_, pkt)
                    if throttle_next then
                        throttle_next = false
                        return 3
                    end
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
                    return { { id = 5722, prog = "进行中", zone = "怒焰裂谷", title = "寻找背包" } }
                end,
            }
            """
        )
        loader = lua.eval("function(path, ns) assert(loadfile(path))(nil, ns) end")
        loader(str(REPO_ROOT / "HunterCoop" / "CoopSync.lua"), lua.globals().ns)

        # 1) Partial QLOG transaction (1 of 2 chunks) must NOT wipe existing partnerActiveQuests
        lua.execute(
            """
            ns.partnerActiveQuests[1001] = { id = 1001, title = "旧任务", prog = "进行中", zone = "杜隆塔尔" }
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_BGN\\t1;2", "PARTY", "郝漂亮")
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_DAT\\t1;2001^A^贫瘠之地^十字路口", "PARTY", "郝漂亮")
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_END\\t1;2", "PARTY", "郝漂亮")
            """
        )
        self.assertIsNotNone(lua.eval("ns.partnerActiveQuests[1001]"))
        self.assertIsNone(lua.eval("ns.partnerActiveQuests[2001]"))

        # 2) Complete QLOG transaction atomically swaps partnerActiveQuests
        lua.execute(
            """
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_BGN\\t2;2", "PARTY", "郝漂亮")
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_DAT\\t2;2001^A^贫瘠之地^十字路口|2002^R^怒焰裂谷^试探敌人", "PARTY", "郝漂亮")
            _on_event(nil, "CHAT_MSG_ADDON", "HunterCoop", "1\\tQLOG_END\\t2;2", "PARTY", "郝漂亮")
            local n = 0
            while #timers > 0 and n < 200 do
                local fn = table.remove(timers, 1)
                fn()
                n = n + 1
            end
            """
        )
        self.assertIsNone(lua.eval("ns.partnerActiveQuests[1001]"))
        self.assertEqual(lua.eval("ns.partnerActiveQuests[2001].prog"), "进行中")
        self.assertEqual(lua.eval("ns.partnerActiveQuests[2002].prog"), "可交!")
        self.assertTrue(lua.eval("ns.partnerActiveQuests[2002].ready"))

        # 3) Outbound throttle (code 3) retains packet in queue and delivers on retry
        lua.execute(
            """
            wipe(sent_packets)
            wipe(timers)
            ns:SendActiveQuestLogSync(true)
            throttle_next = true
            local n = 0
            while #timers > 0 and n < 200 do
                local fn = table.remove(timers, 1)
                fn()
                n = n + 1
            end
            """
        )
        sent = list(lua.eval("sent_packets").values())
        self.assertGreaterEqual(len(sent), 3, sent)
        self.assertTrue(sent[0].startswith("1\tQLOG_BGN\t1;1"))
        self.assertIn("5722^A^怒焰裂谷^寻找背包", sent[1])
        self.assertTrue(sent[2].startswith("1\tQLOG_END\t1;1"))
        self.assertTrue(any(pkt.startswith("1\tQHINT\t") for pkt in sent), sent)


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

    def test_reference_angle_and_parenthesized_links_are_checked(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "docs").mkdir()
            (root / "docs" / "a b.md").write_text("# Spaced\n", encoding="utf-8")
            (root / "docs" / "a_(b).md").write_text("# Parenthesized\n", encoding="utf-8")
            (root / "AGENTS.md").write_text("# Agents\n", encoding="utf-8")
            (root / "README.md").write_text(
                "See [guide][g], [angle](<docs/a b.md>), [paren](docs/a_(b).md).\n\n"
                "[g]: <docs/a b.md>\n",
                encoding="utf-8",
            )
            errors: list[str] = []
            validate.check_markdown_links(errors, root=temp)
            self.assertEqual(errors, [])
            (root / "README.md").write_text(
                "See [missing][g].\n\n[g]: docs/missing.md\n", encoding="utf-8"
            )
            validate.check_markdown_links(errors, root=temp)
            self.assertTrue(any(error.startswith("[DOC-LINK]") for error in errors), errors)

    def test_escaped_and_repository_root_relative_links_are_resolved(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "docs").mkdir()
            (root / "docs" / "a_(b).md").write_text("# Parenthesized\n", encoding="utf-8")
            (root / "AGENTS.md").write_text("# Agents\n", encoding="utf-8")
            (root / "README.md").write_text(
                "See [escaped](docs/a_\\(b\\).md) and [root](/AGENTS.md).\n",
                encoding="utf-8",
            )
            errors: list[str] = []
            validate.check_markdown_links(errors, root=temp)
            self.assertEqual(errors, [])

    def test_changed_doc_requires_manifest_hash_refresh(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            shutil.copytree(REPO_ROOT / "docs", root / "docs")
            with (root / "docs" / "product-vision.md").open("a", encoding="utf-8") as f:
                f.write("\nnew unreviewed text\n")
            errors: list[str] = []
            validate.check_knowledge_manifest(
                errors,
                validate._discover_docs(temp),
                temp,
                today=date(2026, 12, 15),
            )
            self.assertTrue(any(error.startswith("[KNOWLEDGE-HASH]") for error in errors), errors)

    def test_manifest_cannot_exceed_freshness_limit(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            shutil.copytree(REPO_ROOT / "docs", root / "docs")
            manifest_path = root / "docs" / "knowledge-manifest.json"
            manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
            manifest["max_age_days"] = 999
            manifest_path.write_text(json.dumps(manifest), encoding="utf-8")
            errors: list[str] = []
            validate.check_knowledge_manifest(
                errors,
                validate._discover_docs(temp),
                temp,
                today=date(2026, 12, 15),
            )
            self.assertTrue(any("exceeds" in error for error in errors), errors)


class PrivacyTests(unittest.TestCase):
    def test_all_rfc1918_ranges_are_detected(self):
        for octets in (
            ["10", "0", "0", "2"],
            ["172", "16", "0", "2"],
            ["192", "168", "1", "2"],
        ):
            address = ".".join(octets)
            hits = validate.find_privacy_violations(f"host={address}")
            self.assertTrue(any(desc == "RFC1918 private IPv4" for desc, _ in hits), address)

    def test_private_ipv4_followed_by_a_period_is_detected(self):
        address = ".".join(["192", "168", "1", "10"])
        hits = validate.find_privacy_violations(f"host={address}.")
        self.assertTrue(any(desc == "RFC1918 private IPv4" for desc, _ in hits), hits)

    def test_leading_zero_ipv4_octets_are_detected(self):
        address = ".".join(["192", "168", "001", "010"])
        hits = validate.find_privacy_violations(f"host={address}")
        self.assertTrue(any(desc == "RFC1918 private IPv4" for desc, _ in hits), hits)

    def test_ipv6_private_ranges_are_detected(self):
        for parts in (["fd00", "", "1"], ["fe80", "", "1"]):
            address = ":".join(parts)
            hits = validate.find_privacy_violations(f"host={address}")
            self.assertTrue(any("IPv6 ULA" in desc for desc, _ in hits), address)

    def test_ipv4_link_local_addresses_have_their_own_label(self):
        address = ".".join(["169", "254", "1", "2"])
        hits = validate.find_privacy_violations(f"host={address}")
        self.assertTrue(any(desc == "IPv4 link-local address" for desc, _ in hits), hits)

    def test_ipv6_prefixed_by_a_separator_colon_is_detected(self):
        address = ":".join(["fd00", "", "1"])
        hits = validate.find_privacy_violations(f"ip:{address}")
        self.assertTrue(any("IPv6 ULA" in desc for desc, _ in hits), hits)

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
        ssh_key = "id_" + "ed25519"
        ssh_paths = [
            "/".join([".ssh", ssh_key]),
            "id_" + "rsa" + "_work",
            ssh_key + "_github",
            "/".join([".ssh", "id_" + "rsa" + "_deploy"]),
        ]
        wtf_path = chr(92).join(["WTF", "Account", "123#1"])
        pem_header = "-----BEGIN " + "RSA " + "PRIVATE KEY-----"
        for value in (*ssh_paths, wtf_path, pem_header):
            self.assertTrue(validate.find_privacy_violations(value), value)

    def test_other_private_key_headers_are_detected(self):
        headers = [
            "-----BEGIN " + label + "PRIVATE KEY-----"
            for label in ("DSA ", "ENCRYPTED ")
        ]
        headers.append("-----BEGIN " + "PGP " + "PRIVATE KEY BLOCK-----")
        for value in headers:
            self.assertTrue(validate.find_privacy_violations(value), value)

    def test_public_key_paths_are_not_treated_as_private_keys(self):
        public_key = "/".join(["~", ".ssh", "id_" + "ed25519" + ".pub"])
        self.assertEqual(validate.find_privacy_violations(public_key), [])

    def test_ssh_identity_option_paths_are_detected(self):
        key_path = "/".join(["~", ".ssh", "deploy" + "_key"])
        samples = [
            "ss" + "h -i " + '"' + key_path + '"',
            "Identity" + "File " + key_path,
        ]
        for value in samples:
            hits = validate.find_privacy_violations(value)
            self.assertTrue(any("identity-file" in desc for desc, _ in hits), (value, hits))
        self.assertEqual(validate.find_privacy_violations("ss" + "h -i $sshKey"), [])
        self.assertEqual(validate.find_privacy_violations("Identity" + "File <KEY_PATH>"), [])

    def test_utf16_privacy_text_is_decoded_before_scanning(self):
        text = "host=" + ".".join(["10", "0", "0", "2"])
        for encoding, bom in (
            ("utf-16-le", codecs.BOM_UTF16_LE),
            ("utf-16-be", codecs.BOM_UTF16_BE),
        ):
            raw = bom + text.encode(encoding)
            decoded = validate.decode_privacy_text(raw)
            self.assertEqual(decoded, text)
            hits = validate.find_privacy_violations(decoded)
            self.assertTrue(any(desc == "RFC1918 private IPv4" for desc, _ in hits), encoding)

    def test_unreliable_privacy_text_is_reported(self):
        for raw in (b"\x80\x81", b"a\x00b\x00"):
            with self.assertRaises(UnicodeError):
                validate.decode_privacy_text(raw)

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
