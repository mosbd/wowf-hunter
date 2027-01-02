#!/usr/bin/env python3
"""
Static validation & knowledge-hygiene gate for wowf-hunter (RareHunter + HunterCoop + GoblinFlip).

Usage:
  python scripts/validate.py
  python scripts/validate.py --sync-from RareHunter|HunterCoop

Development setup:
  python -m pip install -r requirements-dev.txt

Checks:
  1. SuiteShell.lua byte-for-byte mirror parity across RareHunter/ and HunterCoop/
  2. UTF-8 without BOM + 100% GBK character compatibility across .lua, .toc, .xml
  3. Engine & architecture invariants (no disabled COMBAT_LOG_EVENT_UNFILTERED)
  4. XML well-formedness, .toc manifest existence, Lua syntax via luaparser & lexical scope
     (including Lua 5.1 local-function calls that would bind to a later declaration)
  5. Version parity between each .toc and its Lua ADDON_VER
  6. CoopData inline-contract constraints (action text length and enum values)
  7. CoopSync QLOG/QSYNC idle-timeout, QASK in-flight guard, and 215-byte chunk packing
  8. Knowledge governance: AGENTS.md budget, docs routing, manifest metadata and links
  9. Privacy hygiene: private LAN IPv4, user-home paths, SSH key paths, private keys and WTF IDs
 10. WorldMapFrame taint guards: no AddDataProvider/SetScript/ShowUIPanel map opens or writes onto Blizzard map frames
 11. GoblinFlip contracts and AuctionHouseFrame taint guards
"""

import argparse
import codecs
import hashlib
import ipaddress
import json
import os
import re
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from urllib.parse import unquote, urlparse

try:
    from luaparser import ast as lua_ast
    from luaparser import astnodes as lua_nodes
except ImportError as exc:  # fail closed in main(); tests may import helpers without it
    lua_ast = None
    lua_nodes = None
    LUAPARSER_IMPORT_ERROR = exc
else:
    LUAPARSER_IMPORT_ERROR = None

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ADDON_DIRS = ["RareHunter", "HunterCoop"]
SCAN_ADDON_DIRS = ["RareHunter", "HunterCoop", "GoblinFlip"]
AGENTS_MAX_LINES = 95
KNOWLEDGE_MANIFEST = "docs/knowledge-manifest.json"
KNOWLEDGE_MAX_AGE_DAYS = 180
KNOWLEDGE_TIMEZONE = timezone(timedelta(hours=8))
ADDON_VERSION_SOURCES = [
    ("HunterCoop", "HunterCoop/HunterCoop.toc", "HunterCoop/CoopSync.lua"),
    ("RareHunter", "RareHunter/RareHunter.toc", "RareHunter/PartySync.lua"),
    ("GoblinFlip", "GoblinFlip/GoblinFlip.toc", "GoblinFlip/Core.lua"),
]
ACTION_FIELD_LIMITS = {"tank": 15, "sniper": 15}
ENUM_FIELD_VALUES = {
    "badge": {"boss", "flee", "heal", "tame"},
    "kind": {"jump", "quest", "tame"},
    "grid": {"4x3", "3x2"},
}
LUA51_UNSUPPORTED_NODE_NAMES = (
    "FloorDivOp",
    "BAndOp",
    "BOrOp",
    "BXorOp",
    "BShiftLOp",
    "BShiftROp",
    "UBNotOp",
    "Goto",
    "Label",
)
LUA51_UNSUPPORTED_NODE_TYPES = tuple(
    getattr(lua_nodes, name)
    for name in LUA51_UNSUPPORTED_NODE_NAMES
    if lua_nodes is not None and hasattr(lua_nodes, name)
)
LUA51_LOOP_NODE_TYPES = tuple(
    getattr(lua_nodes, name)
    for name in ("While", "Repeat", "Fornum", "Forin")
    if lua_nodes is not None and hasattr(lua_nodes, name)
)
LUA51_FUNCTION_NODE_TYPES = tuple(
    getattr(lua_nodes, name)
    for name in ("Function", "AnonymousFunction", "LocalFunction", "Method")
    if lua_nodes is not None and hasattr(lua_nodes, name)
)

PRIVATE_IPV4_CANDIDATE = re.compile(r"(?<![\d.])(?:\d{1,3}\.){3}\d{1,3}(?!\d|\.\d)")
PRIVATE_IPV4_NETWORKS = tuple(
    (ipaddress.ip_network(network), label)
    for network, label in (
        ("10." + "0.0.0/8", "RFC1918 private IPv4"),
        ("172." + "16.0.0/12", "RFC1918 private IPv4"),
        ("192." + "168.0.0/16", "RFC1918 private IPv4"),
        ("169." + "254.0.0/16", "IPv4 link-local address"),
    )
)
PRIVATE_IPV6_CANDIDATE = re.compile(r"(?i)(?<![0-9a-f:])[0-9a-f:]{2,}(?![0-9a-f:])")
PRIVATE_IPV6_NETWORKS = tuple(
    ipaddress.ip_network(network) for network in ("fc" + "00::/7", "fe" + "80::/10")
)
_SSH_KEY_BASENAMES = ("id_" + "rsa", "id_" + "dsa", "id_" + "ecdsa", "id_" + "ed25519")
SSH_KEY_PATTERN = re.compile(
    r"(?i)(?<![A-Za-z0-9_-])(?:"
    + "|".join(_SSH_KEY_BASENAMES)
    + r")(?:_[A-Za-z0-9_-]+)?(?![A-Za-z0-9_-]|\.pub(?![A-Za-z0-9_-]))"
)
SSH_IDENTITY_PATTERN = re.compile(
    r"""(?ix)
    (?:
        \bssh\b[^\n]*?\s-i\s+
        |
        ^[ \t]*IdentityFile[ \t]+
    )
    (?:"([^"\n]+)"|'([^'\n]+)'|([^\s\n]+))
    """
)
PRIVACY_TEXT_PATTERNS = [
    (
        re.compile(
            r"(?i)(?<![A-Za-z0-9])(?:[A-Z]:[\\/]+Users[\\/]+[^\\/\s`\"'<>|]+|/(?:home|Users)/[^/\s`\"'<>]+)"
        ),
        "user-home path (possible system username)",
    ),
    (SSH_KEY_PATTERN, "SSH private key filename/path"),
    (re.compile(r"(?i)WTF[\\/]+Account[\\/]+[^\s`\"'<>]+"), "Battle.net WTF Account path"),
    (
        re.compile(r"-----BEGIN (?:RSA |DSA |EC |OPENSSH |ENCRYPTED |PGP )?PRIVATE KEY(?: BLOCK)?-----"),
        "private key material",
    ),
]


def sha256_file(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        h.update(f.read())
    return h.hexdigest()


def check_lua_syntax(path: str, text: str, errors: list[str]) -> None:
    """Parse with a real Lua grammar instead of a home-grown token-balance check."""
    if lua_ast is None:
        return  # main() reports the missing dependency once
    try:
        tree = lua_ast.parse(text)
    except Exception as exc:  # luaparser raises several parser/runtime wrappers
        detail = " ".join(str(exc).split())[:400]
        errors.append(f"[LUA-SYNTAX] {path}: {type(exc).__name__}: {detail}")
        return
    forbidden = "COMBAT_LOG_EVENT_UNFILTERED"
    for node in lua_ast.walk(tree):
        is_name = isinstance(node, lua_nodes.Name) and node.id == forbidden
        is_string = isinstance(node, lua_nodes.String) and _lua_string(node.s) == forbidden
        if is_name or is_string:
            errors.append(
                f"[ENGINE-16001] {path}:{getattr(node, 'line', '?')} forbidden event {forbidden}"
            )
        if isinstance(node, LUA51_UNSUPPORTED_NODE_TYPES):
            errors.append(
                f"[LUA51] {path}:{getattr(node, 'line', '?')} uses Lua >5.1 syntax: "
                f"{type(node).__name__}"
            )
        if isinstance(node, lua_nodes.Name) and getattr(node, "attribute", None) is not None:
            errors.append(
                f"[LUA51] {path}:{getattr(node, 'line', '?')} uses a Lua 5.4 local attribute"
            )
    _check_lua51_break_scopes(tree, path, errors)


def _lua_string(value: object) -> str:
    if isinstance(value, bytes):
        return value.decode("utf-8", errors="replace")
    return str(value)


def _lua_child_nodes(node: object):
    for value in vars(node).values():
        if isinstance(value, lua_nodes.Node):
            yield value
        elif isinstance(value, list):
            for item in value:
                if isinstance(item, lua_nodes.Node):
                    yield item


def _check_lua51_break_scopes(
    node: object, path: str, errors: list[str], loop_depth: int = 0
) -> None:
    if isinstance(node, lua_nodes.Break):
        if loop_depth <= 0:
            errors.append(
                f"[LUA51] {path}:{getattr(node, 'line', '?')} break outside a loop"
            )
        return
    next_depth = loop_depth
    if isinstance(node, LUA51_LOOP_NODE_TYPES):
        next_depth += 1
    if isinstance(node, LUA51_FUNCTION_NODE_TYPES):
        next_depth = 0
    for child in _lua_child_nodes(node):
        _check_lua51_break_scopes(child, path, errors, next_depth)


def check_coop_sync_protocol(errors: list[str], root: str | None = None) -> None:
    """Keep QLOG/QSYNC staging on idle timeout and refuse the old 8s wall-clock abort."""
    repo_root = REPO_ROOT if root is None else root
    path = os.path.join(repo_root, "HunterCoop", "CoopSync.lua")
    if not os.path.isfile(path):
        errors.append("[SYNC-PROTOCOL] missing HunterCoop/CoopSync.lua")
        return
    with open(path, "r", encoding="utf-8") as handle:
        text = handle.read()
    required = (
        "local function HasBulkTag(tag)",
        "STAGING_IDLE_SEC = 10.0",
        "STAGING_MAX_SEC = 45.0",
        "STAGING_POLL_SEC = 4.0",
        "QASK_COOLDOWN_SEC = 12.0",
        "BULK_CHUNK_PAYLOAD_BYTES = 215",
        "st.lastAt = GetTime()",
        'HasBulkTag("QLOG_SNAP")',
        'HasBulkTag("QSYNC")',
        "QREQ",
    )
    for needle in required:
        if needle not in text:
            errors.append(f"[SYNC-PROTOCOL] CoopSync.lua missing required guard: {needle}")
    if "C_Timer.After(8.0" in text:
        errors.append("[SYNC-PROTOCOL] CoopSync.lua still uses a hard 8.0s C_Timer staging timeout")
    if "curLen + #token + 1 > 180" in text or "curLen + #tok + 1 > 180 and #parts" in text:
        errors.append("[SYNC-PROTOCOL] QLOG_DAT/QSYNC_DAT chunk packing still uses the 180-byte threshold")


def check_loot_compare_contract(errors: list[str], root: str | None = None) -> None:
    """Keep equipped-gear scoring from treating uncached login items as empty slots."""
    repo_root = REPO_ROOT if root is None else root
    path = os.path.join(repo_root, "HunterCoop", "LootCompare.lua")
    if not os.path.isfile(path):
        errors.append("[LOOT-COMPARE] missing HunterCoop/LootCompare.lua")
        return
    with open(path, "r", encoding="utf-8") as handle:
        text = handle.read()
    required = (
        "CANONICAL_CAT_SLOTS",
        "CANONICAL_CAT_ORDER",
        "function ns:EvaluateMyEquippedCategory(lookupCat)",
        'RegisterEvent("GET_ITEM_INFO_RECEIVED")',
        'RegisterEvent("PLAYER_ENTERING_WORLD")',
        "RequestLoadItemDataByID",
        "正在读取已装备物品",
        "已装备同款",
        "无猎人有效属性",
        'equipLoc == "INVTYPE_TRINKET"',
    )
    for needle in required:
        if needle not in text:
            errors.append(f"[LOOT-COMPARE] LootCompare.lua missing required guard: {needle}")
    if "pairs(EQUIP_LOC_TO_SLOTS)" in text:
        errors.append("[LOOT-COMPARE] ScanMyEquippedGear must not iterate EQUIP_LOC_TO_SLOTS with pairs()")
    if "eval and eval.score or 0" in text and "IsItemCached" not in text:
        errors.append("[LOOT-COMPARE] uncached equipped items must not fall back to score 0")
    if "ilvl * 0.8" in text:
        errors.append("[LOOT-COMPARE] weapons/armor must not use the ilvl * 0.8 hunter-score fallback")


WORLDMAP_FORBIDDEN_CALLS = {
    "ToggleWorldMap",
    "OpenWorldMap",
    "QuestMapFrame_OpenToQuestDetails",
    "ChatEdit_InsertLink",
}
WORLDMAP_FORBIDDEN_METHODS = {
    "AddDataProvider",
    "RemoveDataProvider",
    "AddCanvasClickHandler",
    "RemoveCanvasClickHandler",
}
WORLDMAP_FRAME_NAMES = {"WorldMapFrame", "QuestMapFrame", "ScrollContainer"}
WORLDMAP_SHOW_ARGS = {"WorldMapFrame", "QuestMapFrame", "QuestLogFrame"}


def _lua_node_name(node: object) -> str | None:
    if lua_nodes is not None and isinstance(node, lua_nodes.Name):
        return node.id
    return None


def _lua_index_parts(node: object) -> tuple[str | None, str | None]:
    if lua_nodes is None or not isinstance(node, lua_nodes.Index):
        return None, None
    base = _lua_node_name(node.value)
    key = None
    if isinstance(node.idx, lua_nodes.Name):
        key = node.idx.id
    elif isinstance(node.idx, lua_nodes.String):
        key = _lua_string(node.idx.s)
    return base, key


def _is_getcanvas_expr(node: object) -> bool:
    return (
        lua_nodes is not None
        and isinstance(node, lua_nodes.Invoke)
        and _lua_node_name(node.source) == "WorldMapFrame"
        and _lua_node_name(node.func) == "GetCanvas"
    )


def _is_worldmap_frame_expr(node: object, aliases: set[str] | None = None) -> bool:
    name = _lua_node_name(node)
    if name in WORLDMAP_FRAME_NAMES or (aliases is not None and name in aliases):
        return True
    base, key = _lua_index_parts(node)
    if base == "WorldMapFrame" and key in {"ScrollContainer", "BorderFrame", "QuestMapFrame"}:
        return True
    if aliases is not None and base in aliases:
        return True
    or_op = getattr(lua_nodes, "OrLoOp", None) if lua_nodes is not None else None
    if or_op is not None and isinstance(node, or_op):
        return _is_worldmap_frame_expr(node.left, aliases) or _is_worldmap_frame_expr(node.right, aliases)
    return _is_getcanvas_expr(node)


def _is_prohibited_map_parent(node: object, aliases: set[str] | None = None) -> bool:
    """Canvas overlays are allowed; WorldMapFrame/ScrollContainer parents are not."""
    if _is_getcanvas_expr(node):
        return False
    name = _lua_node_name(node)
    if name in WORLDMAP_FRAME_NAMES or (aliases is not None and name in aliases):
        return True
    base, key = _lua_index_parts(node)
    if base == "WorldMapFrame" and key in {"ScrollContainer", "BorderFrame", "QuestMapFrame"}:
        return True
    if aliases is not None and base in aliases:
        return True
    or_op = getattr(lua_nodes, "OrLoOp", None) if lua_nodes is not None else None
    if or_op is not None and isinstance(node, or_op):
        return _is_prohibited_map_parent(node.left, aliases) or _is_prohibited_map_parent(node.right, aliases)
    return False


def _collect_worldmap_aliases(tree: object) -> set[str]:
    aliases: set[str] = set()
    changed = True
    while changed:
        changed = False
        for node in lua_ast.walk(tree):
            targets = []
            values = []
            if isinstance(node, lua_nodes.LocalAssign):
                targets = node.targets or []
                values = node.values or []
            elif isinstance(node, lua_nodes.Assign):
                targets = node.targets or []
                values = node.values or []
            for target, value in zip(targets, values):
                name = _lua_node_name(target)
                if name and name not in aliases and _is_prohibited_map_parent(value, aliases):
                    aliases.add(name)
                    changed = True
    return aliases


def _unwrap_protected_call(node: object) -> tuple[str | None, list[object]]:
    call_name = _lua_node_name(getattr(node, "func", None))
    args = list(getattr(node, "args", None) or [])
    if call_name == "pcall" and args:
        return _lua_node_name(args[0]), args[1:]
    if call_name == "xpcall" and args:
        return _lua_node_name(args[0]), args[2:]
    return call_name, args


def check_worldmap_taint(errors: list[str], root: str | None = None) -> None:
    """Reject Lua patterns that taint WorldMapFrame and block native waypoint Shift-clicks."""
    if lua_ast is None or lua_nodes is None:
        return
    repo_root = REPO_ROOT if root is None else root
    for addon in SCAN_ADDON_DIRS:
        addon_dir = os.path.join(repo_root, addon)
        if not os.path.isdir(addon_dir):
            continue
        for fn in sorted(os.listdir(addon_dir)):
            if not fn.endswith(".lua"):
                continue
            rel = f"{addon}/{fn}"
            path = os.path.join(addon_dir, fn)
            try:
                with open(path, "r", encoding="utf-8") as handle:
                    text = handle.read()
                tree = lua_ast.parse(text)
            except OSError as exc:
                errors.append(f"[WORLDMAP-TAINT] cannot read {rel}: {exc}")
                continue
            except Exception:
                continue  # check_lua_syntax reports the parse failure
            aliases = _collect_worldmap_aliases(tree)
            for node in lua_ast.walk(tree):
                line = getattr(node, "line", "?")
                if isinstance(node, lua_nodes.Call):
                    call_name, call_args = _unwrap_protected_call(node)
                    if call_name in WORLDMAP_FORBIDDEN_CALLS:
                        errors.append(
                            f"[WORLDMAP-TAINT] {rel}:{line} forbidden call {call_name}()"
                        )
                    if call_name == "ShowUIPanel":
                        for arg in call_args:
                            arg_name = _lua_node_name(arg)
                            if arg_name in WORLDMAP_SHOW_ARGS or (
                                arg_name is not None and arg_name in aliases
                            ):
                                errors.append(
                                    f"[WORLDMAP-TAINT] {rel}:{line} ShowUIPanel({arg_name}) taints the world map"
                                )
                    if call_name == "CreateFrame":
                        parent = call_args[2] if len(call_args) >= 3 else None
                        if parent is not None and _is_prohibited_map_parent(parent, aliases):
                            errors.append(
                                f"[WORLDMAP-TAINT] {rel}:{line} CreateFrame must not parent to WorldMapFrame/ScrollContainer"
                            )
                    if call_name == "hooksecurefunc" and call_args:
                        target = _lua_node_name(call_args[0])
                        method = None
                        if len(call_args) >= 2 and isinstance(call_args[1], lua_nodes.String):
                            method = _lua_string(call_args[1].s)
                        if target in WORLDMAP_FRAME_NAMES and method in WORLDMAP_FORBIDDEN_METHODS:
                            errors.append(
                                f"[WORLDMAP-TAINT] {rel}:{line} hooksecurefunc on {target}.{method} is forbidden"
                            )
                elif isinstance(node, lua_nodes.Invoke):
                    method = _lua_node_name(node.func)
                    source_name = _lua_node_name(node.source)
                    source_base, source_key = _lua_index_parts(node.source)
                    on_map_frame = source_name in WORLDMAP_FRAME_NAMES or (
                        source_base == "WorldMapFrame"
                        and source_key in {"ScrollContainer", "BorderFrame", "QuestMapFrame"}
                    )
                    if method in WORLDMAP_FORBIDDEN_METHODS:
                        errors.append(
                            f"[WORLDMAP-TAINT] {rel}:{line} forbidden method {method}()"
                        )
                    if on_map_frame and method == "SetScript":
                        errors.append(
                            f"[WORLDMAP-TAINT] {rel}:{line} {source_name or source_key}:SetScript taints WorldMapFrame"
                        )
                    if (
                        isinstance(node.source, lua_nodes.Invoke)
                        and _lua_node_name(node.source.source) == "WorldMapFrame"
                        and _lua_node_name(node.source.func) == "GetCanvas"
                        and method == "SetScript"
                    ):
                        errors.append(
                            f"[WORLDMAP-TAINT] {rel}:{line} GetCanvas():SetScript taints the map canvas"
                        )
                elif isinstance(node, lua_nodes.Assign):
                    for target in node.targets or []:
                        base, key = _lua_index_parts(target)
                        if base in WORLDMAP_FRAME_NAMES or base in aliases or (
                            isinstance(target, lua_nodes.Index)
                            and _is_worldmap_frame_expr(target.value, aliases)
                        ):
                            errors.append(
                                f"[WORLDMAP-TAINT] {rel}:{line} must not write field {key or '?'} onto a Blizzard map frame"
                            )
                        if (
                            isinstance(target, lua_nodes.Index)
                            and isinstance(target.value, lua_nodes.Invoke)
                            and _lua_node_name(target.value.source) == "WorldMapFrame"
                            and _lua_node_name(target.value.func) == "GetCanvas"
                        ):
                            errors.append(
                                f"[WORLDMAP-TAINT] {rel}:{line} must not write fields onto WorldMapFrame:GetCanvas()"
                            )


AUCTIONHOUSE_FRAME_NAMES = {"AuctionHouseFrame"}


def _is_g_auctionhouse_expr(node: object) -> bool:
    if lua_nodes is None or not isinstance(node, lua_nodes.Index):
        return False
    base = _lua_node_name(node.value)
    key = None
    if isinstance(node.idx, lua_nodes.Name):
        key = node.idx.id
    elif isinstance(node.idx, lua_nodes.String):
        key = _lua_string(node.idx.s)
    return base == "_G" and key == "AuctionHouseFrame"


def _is_auctionhouse_frame_expr(node: object, aliases: set[str] | None = None) -> bool:
    name = _lua_node_name(node)
    if name in AUCTIONHOUSE_FRAME_NAMES or (aliases is not None and name in aliases):
        return True
    if _is_g_auctionhouse_expr(node):
        return True
    base, key = _lua_index_parts(node)
    if base == "AuctionHouseFrame" or (aliases is not None and base in aliases):
        return True
    if base == "_G" and key == "AuctionHouseFrame":
        return True
    or_op = getattr(lua_nodes, "OrLoOp", None) if lua_nodes is not None else None
    if or_op is not None and isinstance(node, or_op):
        return _is_auctionhouse_frame_expr(node.left, aliases) or _is_auctionhouse_frame_expr(node.right, aliases)
    return False


def _collect_auctionhouse_aliases(tree: object) -> set[str]:
    aliases: set[str] = set()
    changed = True
    while changed:
        changed = False
        for node in lua_ast.walk(tree):
            targets = []
            values = []
            if isinstance(node, lua_nodes.LocalAssign):
                targets = node.targets or []
                values = node.values or []
            elif isinstance(node, lua_nodes.Assign):
                targets = node.targets or []
                values = node.values or []
            for target, value in zip(targets, values):
                name = _lua_node_name(target)
                if name and name not in aliases and _is_auctionhouse_frame_expr(value, aliases):
                    aliases.add(name)
                    changed = True
    return aliases


def check_auctionhouse_taint(errors: list[str], root: str | None = None) -> None:
    """Reject Lua patterns that parent GoblinFlip UI to AuctionHouseFrame or replace its scripts."""
    if lua_ast is None or lua_nodes is None:
        return
    repo_root = REPO_ROOT if root is None else root
    addon_dir = os.path.join(repo_root, "GoblinFlip")
    if not os.path.isdir(addon_dir):
        errors.append("[AH-TAINT] missing GoblinFlip/")
        return
    for fn in sorted(os.listdir(addon_dir)):
        if not fn.endswith(".lua"):
            continue
        rel = f"GoblinFlip/{fn}"
        path = os.path.join(addon_dir, fn)
        try:
            with open(path, "r", encoding="utf-8") as handle:
                text = handle.read()
            tree = lua_ast.parse(text)
        except OSError as exc:
            errors.append(f"[AH-TAINT] cannot read {rel}: {exc}")
            continue
        except Exception:
            continue
        aliases = _collect_auctionhouse_aliases(tree)
        for node in lua_ast.walk(tree):
            line = getattr(node, "line", "?")
            if isinstance(node, lua_nodes.Call):
                call_name, call_args = _unwrap_protected_call(node)
                if call_name == "CreateFrame":
                    parent = call_args[2] if len(call_args) >= 3 else None
                    if parent is not None and _is_auctionhouse_frame_expr(parent, aliases):
                        errors.append(
                            f"[AH-TAINT] {rel}:{line} CreateFrame must not parent to AuctionHouseFrame"
                        )
            elif isinstance(node, lua_nodes.Invoke):
                method = _lua_node_name(node.func)
                if _is_auctionhouse_frame_expr(node.source, aliases) and method == "SetScript":
                    errors.append(
                        f"[AH-TAINT] {rel}:{line} AuctionHouseFrame:SetScript taints the auction house"
                    )
            elif isinstance(node, lua_nodes.Assign):
                for target in node.targets or []:
                    if isinstance(target, lua_nodes.Index) and _is_auctionhouse_frame_expr(target.value, aliases):
                        _base, key = _lua_index_parts(target)
                        errors.append(
                            f"[AH-TAINT] {rel}:{line} must not write field {key or '?'} onto AuctionHouseFrame"
                        )


def check_goblin_flip_contract(errors: list[str], root: str | None = None) -> None:
    """Keep the standalone GoblinFlip scanner, arbitrage engine, and side panel from regressing."""
    repo_root = REPO_ROOT if root is None else root
    required_files = (
        "GoblinFlip/GoblinFlip.toc",
        "GoblinFlip/Core.lua",
        "GoblinFlip/Watchlist.lua",
        "GoblinFlip/Disenchant.lua",
        "GoblinFlip/Scanner.lua",
        "GoblinFlip/WatchlistScanner.lua",
        "GoblinFlip/Arbitrage.lua",
        "GoblinFlip/FlipPanel.lua",
        "GoblinFlip/VendorSeller.lua",
        "GoblinFlip/SafeBuy.lua",
    )
    texts: dict[str, str] = {}
    for rel in required_files:
        path = os.path.join(repo_root, *rel.split("/"))
        if not os.path.isfile(path):
            errors.append(f"[GOBLIN-FLIP] missing {rel}")
            continue
        try:
            with open(path, "r", encoding="utf-8") as handle:
                texts[rel] = handle.read()
        except OSError as exc:
            errors.append(f"[GOBLIN-FLIP] cannot read {rel}: {exc}")
    toc = texts.get("GoblinFlip/GoblinFlip.toc", "")
    for needle in ("## Interface: 16001", "## Version: 0.5.5", "## SavedVariables: GoblinFlipDB"):
        if needle not in toc:
            errors.append(f"[GOBLIN-FLIP] GoblinFlip.toc missing {needle}")
    toc_files = [line.strip() for line in toc.splitlines() if line.strip() and not line.strip().startswith("#")]
    for lua_name in ("Core.lua", "Watchlist.lua", "Disenchant.lua", "Arbitrage.lua", "Scanner.lua", "WatchlistScanner.lua", "FlipPanel.lua", "VendorSeller.lua", "SafeBuy.lua"):
        if lua_name not in toc_files:
            errors.append(f"[GOBLIN-FLIP] GoblinFlip.toc must list {lua_name}")
    if "Disenchant.lua" in toc_files and "Arbitrage.lua" in toc_files:
        if toc_files.index("Disenchant.lua") > toc_files.index("Arbitrage.lua"):
            errors.append("[GOBLIN-FLIP] GoblinFlip.toc must load Disenchant.lua before Arbitrage.lua")
    core = texts.get("GoblinFlip/Core.lua", "")
    for needle in (
        "function ns.IsSecret",
        "function ns.FormatMoney",
        'SLASH_GOBLINFLIP1 = "/gf"',
        'SLASH_GOBLINFLIP2 = "/goblinflip"',
        'cmd == "add"',
        'cmd == "del"',
        'cmd == "list"',
        'cmd == "minprofit"',
        'cmd == "minunit"',
        'cmd == "novendor"',
        "minProfit",
        "minUnitProfit",
        "function ns.SetMinProfitCopper",
        "function ns.SetMinUnitProfitCopper",
        "ns.VERSION = ADDON_VER",
        "watchlistExtra",
        "watchlistHidden",
        "nonVendorItems",
        "itemMeta",
        "heatmapSamples",
        "heatmapAuto",
        'cmd == "heatmap"',
        "function ns.NoteUserActivity",
        "function ns.SetHeatmapAuto",
        "vendorQueue",
        'cmd == "vqueue"',
        'cmd == "sell"',
        "InitVendorSeller",
        "InitSafeBuy",
        "minProfitCopper = db.minProfit",
    ):
        if needle not in core:
            errors.append(f"[GOBLIN-FLIP] Core.lua missing required guard: {needle}")
    watchlist = texts.get("GoblinFlip/Watchlist.lua", "")
    for needle in (
        "WATCHLIST_BUILTIN",
        "249409",
        "天蓝染料",
        "249429",
        "无瑕鳞片",
        "273125",
        "巫妖的食指",
        "273128",
        "造物者火花",
        "249424",
        "玫瑰盖菇",
        "250072",
        "迅击肉排",
        "12363",
        "奥术水晶",
        "16204",
        "幻影之尘",
        "watchlistExtra",
        "watchlistHidden",
    ):
        if needle not in watchlist:
            errors.append(f"[GOBLIN-FLIP] Watchlist.lua missing required guard: {needle}")
    builtin_ids = [int(match) for match in re.findall(r"itemID\s*=\s*(\d+)", watchlist)]
    if len(builtin_ids) != len(set(builtin_ids)):
        errors.append("[GOBLIN-FLIP] Watchlist.lua builtin itemIDs must be unique")
    if not (50 <= len(builtin_ids) <= 70):
        errors.append(
            f"[GOBLIN-FLIP] Watchlist.lua builtin count {len(builtin_ids)} must stay between 50 and 70"
        )
    watch_scanner = texts.get("GoblinFlip/WatchlistScanner.lua", "")
    for needle in (
        "C_AuctionHouse.SendSearchQuery",
        "MakeItemKey",
        "GetNumCommoditySearchResults",
        "GetCommoditySearchResultInfo",
        "GetNumItemSearchResults",
        "GetItemSearchResultInfo",
        "COMMODITY_SEARCH_RESULTS_UPDATED",
        "ITEM_SEARCH_RESULTS_UPDATED",
        "AUCTION_HOUSE_THROTTLED_SYSTEM_READY",
        "WATCH_PACE_SEC",
        "WATCH_ITEM_TIMEOUT_SEC",
        "THROTTLE_RETRY_SEC",
        "local WATCH_PACE_SEC = 0.05",
        "local WATCH_ITEM_TIMEOUT_SEC = 1.5",
        "local THROTTLE_RETRY_SEC = 0.2",
        "throttleTimerPending",
        "IsThrottledMessageSystemReady",
        "等待限流",
        "unitPrice",
        "buyoutAmount",
        "math.floor(buyoutAmount)",
        "14512",
        "StartCandidateVerifyScan",
        "精准复核中",
        "全服复核完成",
        "EvaluateSingleItemDeal",
        "UpsertStreamedDeal",
        "StopWatchlistScan",
    ):
        if needle not in watch_scanner:
            errors.append(f"[GOBLIN-FLIP] WatchlistScanner.lua missing required guard: {needle}")
    if "buyoutAmount / quantity" in watch_scanner:
        errors.append("[GOBLIN-FLIP] WatchlistScanner.lua must not divide GetItemSearchResultInfo buyoutAmount by quantity")
    disenchant = texts.get("GoblinFlip/Disenchant.lua", "")
    for needle in (
        "DISENCHANT",
        "EvaluateDisenchantDeal",
        "10940",
        "10938",
        "16204",
        "14344",
        "expectedNet",
        "itemLevel",
        "ahCutRate",
        "lastSnapshot",
        "priceHistory",
    ):
        if needle not in disenchant:
            errors.append(f"[GOBLIN-FLIP] Disenchant.lua missing required guard: {needle}")
    scanner = texts.get("GoblinFlip/Scanner.lua", "")
    for needle in (
        "C_AuctionHouse.ReplicateItems",
        "GetNumReplicateItems",
        "GetReplicateItemInfo",
        "REPLICATE_ITEM_LIST_UPDATE",
        "C_AuctionHouse.SendBrowseQuery",
        "GetBrowseResults",
        "HasFullBrowseResults",
        "RequestMoreBrowseResults",
        "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED",
        "AUCTION_HOUSE_BROWSE_RESULTS_ADDED",
        "AUCTION_HOUSE_THROTTLED_SYSTEM_READY",
        "BROWSE_POLL_SEC",
        "BROWSE_STALL_SEC",
        "browseIngestedCount",
        "browseKindCount",
        "OnBrowseResultsAdded",
        "ITEM_INFO_DEBOUNCE_SEC",
        "ComputeConservativeRefUnit",
        "lastHourBucket",
        "secondUnitBuyout",
        "priceHistory",
        "lastSnapshot",
        "history",
        "ns.IsSecret",
        "CHUNK_SIZE",
        "math.floor(buyoutPrice / count)",
        "itemLevel",
        "maxStack",
        "itemStackCount",
        "LookupItemMetaCached",
        "ComputeReplicateUnitBuyout",
        "IsNonStackable",
        "bindType",
        "itemMeta",
        "GetItemKeyInfo",
        "RequestLoadItemDataByID",
        "verifiedCandidates",
        "browseVerifyRetryPasses",
        "tiers",
        "minUnit",
        "medianUnit",
        "OnReplicateScanTimeout",
        "OnReplicateEarlyCheck",
        "SCAN_EARLY_CHECK_SEC",
        "快照冷却中，可先用扫硬通货",
        "MAX_SAVED_TIERS",
        "FINALIZE_CHUNK_SIZE",
        "cheapestListing",
        "整理盘口",
        "BeginChunkedFinishScan",
        "全服实时扫描中",
        "CollectBrowseVerifyCandidates",
        "StartCandidateVerifyScan",
        "精准复核",
        "HEATMAP_SLOT_SEC",
        "HEATMAP_MAX_SLOTS",
        "heatmapSamples",
        "heatmapOnly",
        "RecordHeatmapSample",
        "AbortHeatmapScan",
        "HeatmapAutoTick",
        "math.floor(now / HEATMAP_SLOT_SEC) * HEATMAP_SLOT_SEC",
    ):
        if needle not in scanner:
            errors.append(f"[GOBLIN-FLIP] Scanner.lua missing required guard: {needle}")
    if re.search(r"\bQueryAuctionItems\s*\(", scanner):
        errors.append("[GOBLIN-FLIP] Scanner.lua must not call QueryAuctionItems on 16001")
    if re.search(r"\bminBid\b", scanner) and "不使用 minBid" not in scanner and "绝不回退到 minBid" not in scanner:
        errors.append("[GOBLIN-FLIP] Scanner.lua must ignore bid-only listings and not fall back to minBid")
    if "unitPrices[#bucket.unitPrices" in scanner or "bucket.listings[#bucket.listings" in scanner:
        errors.append("[GOBLIN-FLIP] Scanner.lua must not retain every replicate listing in unitPrices/listings")
    if "table.sort(bucket.listings" in scanner or "table.sort(bucket.unitPrices" in scanner:
        errors.append("[GOBLIN-FLIP] Scanner.lua must not sort every replicate listing at scan finish")
    arbitrage = texts.get("GoblinFlip/Arbitrage.lua", "")
    for needle in (
        "VENDOR",
        "DISENCHANT",
        "GAP",
        "SNIPE",
        "maxSingleRatio",
        "ahCutRate",
        "EvaluateGapDeal",
        "EvaluateVendorSweep",
        "EvaluateDisenchantDeal",
        "EvaluateSnipeDeal",
        "IsGreenGearResaleBlocked",
        "t1Price * 6",
        "listingCount < 4",
        "seen < 3",
        "t2Price - 1",
        "IsNonStackable",
        "PassesDealProfitGates",
        "minUnitProfit",
        "minProfit",
        "CollectBrowseVerifyCandidates",
        "MAX_VERIFY_CANDIDATES",
        "GetArbitrageSettings",
        "IsNonVendorItem",
        "NON_VENDOR_BUILTIN",
        "5530",
        "EvaluateSingleItemDeal",
        "UpsertStreamedDeal",
        "EvaluateItemDeals",
    ):
        if needle not in arbitrage:
            errors.append(f"[GOBLIN-FLIP] Arbitrage.lua missing required guard: {needle}")
    panel = texts.get("GoblinFlip/FlipPanel.lua", "")
    for needle in (
        'CreateFrame("Frame", "GoblinFlipFrame", _G.UIParent)',
        'HookScript("OnShow"',
        'HookScript("OnHide"',
        "扫硬通货",
        "全服扫描",
        "停止扫描",
        "卖店",
        "拆魔",
        "断层",
        "抄底",
        "DISENCHANT",
        "SendSearchQuery",
        "/gf minprofit",
        "StopWatchlistScan",
        'CreateFrame("EditBox"',
        "总利(银)",
        "单次(银)",
        "OnEnterPressed",
        "OnEscapePressed",
        "OnEditFocusLost",
        "HasFocus",
        "GoblinFlip v",
        "15分采:关",
        "15分采:开",
        "AbortHeatmapScan",
        "SetHeatmapAuto",
        "EnqueueVendorItem",
        'deal.kind == "VENDOR"',
        "function ns.SearchAuctionItem",
        "SetSafeBuyItemID",
    ):
        if needle not in panel:
            errors.append(f"[GOBLIN-FLIP] FlipPanel.lua missing required guard: {needle}")
    seller = texts.get("GoblinFlip/VendorSeller.lua", "")
    for needle in (
        "vendorQueue",
        "function ns.EnqueueVendorItem",
        "function ns.PruneVendorQueue",
        "function ns.ClearVendorQueue",
        "function ns.CollectEligibleVendorSlots",
        "function ns.SellQueuedVendorItems",
        "function ns:InitVendorSeller",
        "MERCHANT_SHOW",
        "MERCHANT_CLOSED",
        "BAG_UPDATE_DELAYED",
        "C_Container.GetContainerNumSlots",
        "C_Container.GetContainerItemInfo",
        "C_Container.UseContainerItem",
        "GetContainerNumSlots",
        "GetContainerItemInfo",
        "UseContainerItem",
        "ns.IsSecret",
        "ns.IsNonVendorItem",
        "hasNoValue",
        "isLocked",
        "86400",
        "C_Timer.After",
        "local SELL_BATCH = 6",
        "local SELL_PACE_SEC = 0.35",
        "SELL_STALL_LIMIT",
        "stallTicks",
        "卖捡漏货",
        'CreateFrame("Frame", "GoblinFlipVendorSellerFrame", _G.UIParent)',
        "MerchantFrame",
        "NUM_TOTAL_EQUIPPED_BAG_SLOTS",
        "ReagentBag",
        "remainingQty",
        "graceUntil",
        "QUEUE_GRACE_SEC",
        "function ns.NoteVendorQueueBought",
        "local QUEUE_GRACE_SEC = 120",
    ):
        if needle not in seller:
            errors.append(f"[GOBLIN-FLIP] VendorSeller.lua missing required guard: {needle}")
    safebuy = texts.get("GoblinFlip/SafeBuy.lua", "")
    for needle in (
        "function ns.CollectSafeBuyListings",
        "function ns.FindCheapestSafeBuyListing",
        "function ns.ExecuteSafeBuyClick",
        "function ns.JumpToNextVendorDeal",
        "function ns:InitSafeBuy",
        "C_AuctionHouse.PlaceBid",
        "GetNumItemSearchResults",
        "GetItemSearchResultInfo",
        "ITEM_SEARCH_RESULTS_UPDATED",
        "AUCTION_HOUSE_THROTTLED_SYSTEM_READY",
        "containsOwnerItem",
        "buyoutAmount",
        "ns.IsSecret",
        "ns.IsNonVendorItem",
        "ns.EnqueueVendorItem",
        "ns.NoteVendorQueueBought",
        "安全买 1 件",
        "下一件",
        "BUY_INFLIGHT_TIMEOUT_SEC",
        "local BUY_INFLIGHT_TIMEOUT_SEC = 2.5",
        'CreateFrame("Frame", "GoblinFlipSafeBuyFrame", _G.UIParent)',
        "maxSingleBuy",
        "GetMoney",
    ):
        if needle not in safebuy:
            errors.append(f"[GOBLIN-FLIP] SafeBuy.lua missing required guard: {needle}")
    if "COMBAT_LOG_EVENT_UNFILTERED" in panel or "COMBAT_LOG_EVENT_UNFILTERED" in scanner or "COMBAT_LOG_EVENT_UNFILTERED" in seller or "COMBAT_LOG_EVENT_UNFILTERED" in safebuy:
        errors.append("[GOBLIN-FLIP] GoblinFlip must not use COMBAT_LOG_EVENT_UNFILTERED")
    if 'CreateFrame("Frame"' in seller and "MerchantFrame)" in seller:
        errors.append("[GOBLIN-FLIP] VendorSeller.lua must not parent the helper frame to MerchantFrame")
    if 'CreateFrame("Frame"' in safebuy and "AuctionHouseFrame)" in safebuy:
        errors.append("[GOBLIN-FLIP] SafeBuy.lua must not parent the helper frame to AuctionHouseFrame")
    if "PlaceBid" in safebuy and "C_Timer.After" in safebuy:
        # PlaceBid 只能出现在点击路径；超时回调只释放在途锁。
        if "api.PlaceBid" not in safebuy:
            errors.append("[GOBLIN-FLIP] SafeBuy.lua must call C_AuctionHouse.PlaceBid from the click path")


def check_quest_align_contract(errors: list[str], root: str | None = None) -> None:
    """Keep the redesigned quest-align sidebar and toc load order from regressing."""
    repo_root = REPO_ROOT if root is None else root
    panel_path = os.path.join(repo_root, "HunterCoop", "QuestPanel.lua")
    toc_path = os.path.join(repo_root, "HunterCoop", "HunterCoop.toc")
    prereq_path = os.path.join(repo_root, "HunterCoop", "QuestPrereqData.lua")
    if not os.path.isfile(prereq_path):
        errors.append("[QUEST-ALIGN] missing HunterCoop/QuestPrereqData.lua")
    try:
        with open(panel_path, "r", encoding="utf-8") as handle:
            panel = handle.read()
        with open(toc_path, "r", encoding="utf-8") as handle:
            toc = handle.read()
    except OSError as exc:
        errors.append(f"[QUEST-ALIGN] cannot read quest align sources: {exc}")
        return
    for banned in ("cur_pinned_miss", "精选双人挑战", 'currentCategory == "outdoor"'):
        if banned in panel:
            errors.append(f"[QUEST-ALIGN] QuestPanel.lua still contains retired view marker: {banned}")
    for required in ('title = "当前区域"', 'title = "全局对齐"', 'title = "可交任务"', 'title = "副本任务"', 'title = "全部任务"', "仅追踪本区"):
        if required not in panel:
            errors.append(f"[QUEST-ALIGN] QuestPanel.lua missing required label: {required}")
    toc_files = [line.strip() for line in toc.splitlines() if line.strip() and not line.strip().startswith("#")]
    if "QuestPrereqData.lua" not in toc_files or "QuestPanel.lua" not in toc_files:
        errors.append("[QUEST-ALIGN] HunterCoop.toc must list QuestPrereqData.lua and QuestPanel.lua")
    elif toc_files.index("QuestPrereqData.lua") > toc_files.index("QuestPanel.lua"):
        errors.append("[QUEST-ALIGN] QuestPrereqData.lua must load before QuestPanel.lua")
    core_path = os.path.join(repo_root, "HunterCoop", "Core.lua")
    try:
        with open(core_path, "r", encoding="utf-8") as handle:
            core = handle.read()
    except OSError as exc:
        errors.append(f"[QUEST-ALIGN] cannot read HunterCoop/Core.lua: {exc}")
        return
    if "function ns.IsDungeonQuestTag" not in core:
        errors.append("[QUEST-ALIGN] Core.lua must classify dungeon tags via ns.IsDungeonQuestTag")
    if re.search(r"tid\s*==\s*1\s*or\s*tid\s*==\s*81", core):
        errors.append("[QUEST-ALIGN] QuestTag Group/Elite (1) must not be classified as dungeon")
    if "prev.isDungeon == true" in core and "isDungeon == true) or (prev" in core:
        errors.append("[QUEST-ALIGN] knownQuests.isDungeon must not stick via OR with the previous cache")


def check_version_consistency(errors: list[str], root: str | None = None) -> None:
    """Treat each .toc Version as the release source of truth."""
    repo_root = REPO_ROOT if root is None else root
    for addon, toc_rel, lua_rel in ADDON_VERSION_SOURCES:
        toc_path = os.path.join(repo_root, *toc_rel.split("/"))
        lua_path = os.path.join(repo_root, *lua_rel.split("/"))
        try:
            with open(toc_path, "r", encoding="utf-8") as f:
                toc_text = f.read()
            with open(lua_path, "r", encoding="utf-8") as f:
                lua_text = f.read()
        except OSError as exc:
            errors.append(f"[VERSION] {addon}: cannot read version source: {exc}")
            continue
        toc_match = re.search(r"^##\s*Version:\s*(\S+)\s*$", toc_text, re.MULTILINE)
        lua_match = re.search(r'^local\s+ADDON_VER\s*=\s*"([^"]+)"', lua_text, re.MULTILINE)
        if not toc_match or not lua_match:
            errors.append(
                f"[VERSION] {addon}: missing ## Version in {toc_rel} or local ADDON_VER in {lua_rel}"
            )
        elif toc_match.group(1) != lua_match.group(1):
            errors.append(
                f"[VERSION] {addon}: {toc_rel} Version={toc_match.group(1)} "
                f"!= {lua_rel} ADDON_VER={lua_match.group(1)}"
            )


def check_coop_data_contract(errors: list[str], root: str | None = None) -> None:
    """Turn the short inline CoopData schema rules into executable checks."""
    if lua_ast is None or lua_nodes is None:
        return
    repo_root = REPO_ROOT if root is None else root
    rel = "HunterCoop/CoopData.lua"
    path = os.path.join(repo_root, *rel.split("/"))
    try:
        with open(path, "r", encoding="utf-8") as f:
            text = f.read()
        tree = lua_ast.parse(text)
    except OSError as exc:
        errors.append(f"[CONTRACT] cannot read {rel}: {exc}")
        return
    except Exception:
        return  # check_lua_syntax reports the parse failure

    governed_fields = set(ACTION_FIELD_LIMITS) | set(ENUM_FIELD_VALUES)
    for node in lua_ast.walk(tree):
        if not isinstance(node, lua_nodes.Field):
            continue
        if isinstance(node.key, lua_nodes.Name):
            key = node.key.id
        elif isinstance(node.key, lua_nodes.String):
            key = _lua_string(node.key.s)
        else:
            continue
        if key not in governed_fields:
            continue
        if not isinstance(node.value, lua_nodes.String):
            errors.append(
                f"[CONTRACT] {rel}:{node.line} {key} must be a string literal"
            )
            continue
        value = _lua_string(node.value.s)
        limit = ACTION_FIELD_LIMITS.get(key)
        if limit is not None and len(value) > limit:
            errors.append(
                f"[CONTRACT] {rel}:{node.line} {key} is {len(value)} chars (max {limit}): {value}"
            )
        allowed = ENUM_FIELD_VALUES.get(key)
        if allowed is not None and value not in allowed:
            errors.append(
                f"[CONTRACT] {rel}:{node.line} {key}='{value}' is not one of {sorted(allowed)}"
            )


def check_dungeon_guide_coverage(errors: list[str], root: str | None = None) -> None:
    """Keep the 30-dungeon guide schema, unique keys, and MainPanel tiers aligned."""
    repo_root = REPO_ROOT if root is None else root
    data_path = os.path.join(repo_root, "HunterCoop", "CoopData.lua")
    panel_path = os.path.join(repo_root, "HunterCoop", "MainPanel.lua")
    try:
        data_text = Path(data_path).read_text(encoding="utf-8")
        panel_text = Path(panel_path).read_text(encoding="utf-8")
    except OSError as exc:
        errors.append(f"[DUNGEON-GUIDE] cannot read dungeon guide sources: {exc}")
        return

    dungeon_block = re.search(r"ns\.DUNGEONS\s*=\s*\{(.*?)\n\}\n", data_text, re.S)
    if not dungeon_block:
        errors.append("[DUNGEON-GUIDE] ns.DUNGEONS table not found")
        return
    keys = re.findall(r'^\s*key\s*=\s*"([^"]+)"', dungeon_block.group(1), re.M)
    instance_ids = [int(x) for x in re.findall(r"^\s*instanceID\s*=\s*(\d+)", dungeon_block.group(1), re.M)]
    if len(keys) != 30:
        errors.append(f"[DUNGEON-GUIDE] expected 30 dungeons, found {len(keys)}")
    if len(keys) != len(set(keys)):
        errors.append("[DUNGEON-GUIDE] dungeon keys must be unique")
    if len(instance_ids) != len(set(instance_ids)):
        errors.append("[DUNGEON-GUIDE] instanceID values must be unique")
    if len(instance_ids) != len(keys):
        errors.append("[DUNGEON-GUIDE] every dungeon needs an instanceID")

    floors = re.findall(
        r'grid\s*=\s*"(4x3|3x2)"\s*,\s*tiles\s*=\s*\{([^}]*)\}',
        dungeon_block.group(1),
    )
    for grid, raw_tiles in floors:
        tiles = [tok.strip() for tok in raw_tiles.split(",") if tok.strip()]
        expect = 12 if grid == "4x3" else 6
        if len(tiles) != expect or any(not tok.isdigit() for tok in tiles):
            errors.append(
                f"[DUNGEON-GUIDE] {grid} floor must list {expect} integer FileDataIDs, got {tiles}"
            )

    tier_keys = re.findall(r'keys\s*=\s*\{([^}]*)\}', panel_text)
    listed: list[str] = []
    for block in tier_keys:
        listed.extend(re.findall(r'"([^"]+)"', block))
    if sorted(listed) != sorted(keys):
        missing = sorted(set(keys) - set(listed))
        extra = sorted(set(listed) - set(keys))
        errors.append(
            f"[DUNGEON-GUIDE] DUNGEON_TIERS mismatch missing={missing} extra={extra}"
        )
    if len(listed) != len(set(listed)):
        errors.append("[DUNGEON-GUIDE] DUNGEON_TIERS contains duplicate keys")


def _discover_docs(repo_root: str) -> list[str]:
    docs_dir = os.path.join(repo_root, "docs")
    found: list[str] = []
    for dirpath, dirnames, filenames in os.walk(docs_dir):
        dirnames.sort()
        for filename in sorted(filenames):
            if filename.endswith(".md"):
                rel = os.path.relpath(os.path.join(dirpath, filename), repo_root)
                found.append(rel.replace(os.sep, "/"))
    return sorted(found)


def _doc_content_hash(path: str) -> str:
    # Path.read_text performs universal-newline translation, keeping hashes stable
    # between the Windows checkout and the Linux CI runner.
    text = Path(path).read_text(encoding="utf-8")
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def check_knowledge_manifest(
    errors: list[str],
    actual_docs: list[str],
    repo_root: str,
    today: date | None = None,
) -> None:
    manifest_path = os.path.join(repo_root, *KNOWLEDGE_MANIFEST.split("/"))
    try:
        with open(manifest_path, "r", encoding="utf-8") as f:
            manifest = json.load(f)
    except (OSError, json.JSONDecodeError) as exc:
        errors.append(f"[KNOWLEDGE-MANIFEST] cannot load {KNOWLEDGE_MANIFEST}: {exc}")
        return

    if not isinstance(manifest, dict) or manifest.get("schema") != 1:
        errors.append(f"[KNOWLEDGE-MANIFEST] {KNOWLEDGE_MANIFEST} must use schema 1")
        return
    max_age_days = manifest.get("max_age_days")
    if not isinstance(max_age_days, int) or isinstance(max_age_days, bool) or max_age_days <= 0:
        errors.append("[KNOWLEDGE-MANIFEST] max_age_days must be a positive integer")
        max_age_days = KNOWLEDGE_MAX_AGE_DAYS
    elif max_age_days > KNOWLEDGE_MAX_AGE_DAYS:
        errors.append(
            f"[KNOWLEDGE-MANIFEST] max_age_days={max_age_days} exceeds the repository "
            f"limit {KNOWLEDGE_MAX_AGE_DAYS}"
        )
        max_age_days = KNOWLEDGE_MAX_AGE_DAYS
    entries = manifest.get("documents")
    if not isinstance(entries, list):
        errors.append("[KNOWLEDGE-MANIFEST] documents must be a list")
        return

    current_day = today or datetime.now(KNOWLEDGE_TIMEZONE).date()
    seen: set[str] = set()
    for index, entry in enumerate(entries):
        if not isinstance(entry, dict):
            errors.append(f"[KNOWLEDGE-MANIFEST] documents[{index}] must be an object")
            continue
        rel_doc = entry.get("path")
        if not isinstance(rel_doc, str) or not rel_doc:
            errors.append(f"[KNOWLEDGE-MANIFEST] documents[{index}] is missing a path")
            continue
        if rel_doc in seen:
            errors.append(f"[KNOWLEDGE-MANIFEST] duplicate document entry '{rel_doc}'")
        seen.add(rel_doc)
        if rel_doc not in actual_docs:
            errors.append(f"[KNOWLEDGE-MANIFEST] entry points to unknown doc '{rel_doc}'")

        expected_hash = entry.get("content_sha256")
        if not isinstance(expected_hash, str) or not re.fullmatch(r"[0-9a-f]{64}", expected_hash):
            errors.append(
                f"[KNOWLEDGE-MANIFEST] '{rel_doc}' content_sha256 must be a lowercase SHA-256"
            )
        elif rel_doc in actual_docs:
            try:
                actual_hash = _doc_content_hash(os.path.join(repo_root, *rel_doc.split("/")))
            except OSError as exc:
                errors.append(f"[KNOWLEDGE-MANIFEST] cannot hash '{rel_doc}': {exc}")
            else:
                if actual_hash != expected_hash:
                    errors.append(
                        f"[KNOWLEDGE-HASH] '{rel_doc}' changed without refreshing "
                        "content_sha256 in the manifest"
                    )

        owner = entry.get("owner")
        if not isinstance(owner, str) or not owner.strip():
            errors.append(f"[KNOWLEDGE-MANIFEST] '{rel_doc}' is missing owner")

        verified_raw = entry.get("last_verified")
        try:
            verified = date.fromisoformat(verified_raw)
        except (TypeError, ValueError):
            errors.append(
                f"[KNOWLEDGE-MANIFEST] '{rel_doc}' last_verified must be YYYY-MM-DD"
            )
        else:
            age = (current_day - verified).days
            if age < 0:
                errors.append(f"[KNOWLEDGE-MANIFEST] '{rel_doc}' last_verified is in the future")
            elif age > max_age_days:
                errors.append(
                    f"[KNOWLEDGE-STALE] '{rel_doc}' was verified {age} days ago "
                    f"(max {max_age_days}); re-check it and update last_verified"
                )

        applies_to = entry.get("applies_to")
        if not isinstance(applies_to, list) or not applies_to:
            errors.append(f"[KNOWLEDGE-MANIFEST] '{rel_doc}' needs a non-empty applies_to list")
        else:
            for target in applies_to:
                if not isinstance(target, str) or not target:
                    errors.append(f"[KNOWLEDGE-MANIFEST] '{rel_doc}' has an invalid applies_to entry")
                    continue
                normalized = target.replace("\\", "/")
                if (
                    normalized.startswith("/")
                    or re.match(r"^[A-Za-z]:/", normalized)
                    or ".." in normalized.split("/")
                ):
                    errors.append(
                        f"[KNOWLEDGE-MANIFEST] '{rel_doc}' applies_to must stay inside the repo: {target}"
                    )
                    continue
                if not os.path.exists(os.path.join(repo_root, *normalized.split("/"))):
                    errors.append(
                        f"[KNOWLEDGE-MANIFEST] '{rel_doc}' applies_to target does not exist: {target}"
                    )

        if "source_build" in entry and (
            not isinstance(entry["source_build"], str) or not entry["source_build"].strip()
        ):
            errors.append(f"[KNOWLEDGE-MANIFEST] '{rel_doc}' source_build must be a non-empty string")
        if "sources" in entry:
            sources = entry["sources"]
            if not isinstance(sources, list) or not sources:
                errors.append(f"[KNOWLEDGE-MANIFEST] '{rel_doc}' sources must be a non-empty list")
            else:
                for source in sources:
                    parsed = urlparse(source) if isinstance(source, str) else None
                    if parsed is None or parsed.scheme not in {"http", "https"} or not parsed.netloc:
                        errors.append(f"[KNOWLEDGE-MANIFEST] '{rel_doc}' has invalid source URL: {source}")

    for rel_doc in sorted(set(actual_docs) - seen):
        errors.append(f"[KNOWLEDGE-MANIFEST] missing metadata entry for '{rel_doc}'")


def _iter_markdown_link_targets(text: str):
    inline_start = re.compile(r"!?\[[^\]\n]*\]\(")
    for match in inline_start.finditer(text):
        i = match.end()
        if i >= len(text):
            continue
        if text[i] == "<":
            end = text.find(">", i + 1)
            if end != -1:
                yield text[i + 1 : end]
                continue
        start = i
        depth = 1
        while i < len(text) and text[i] not in "\r\n":
            char = text[i]
            if char == "\\":
                i += 2
                continue
            if char == "(":
                depth += 1
            elif char == ")":
                depth -= 1
                if depth == 0:
                    raw_target = text[start:i].strip()
                    if raw_target:
                        yield raw_target.split()[0]
                    break
            i += 1
    reference_re = re.compile(
        r"(?m)^[ \t]{0,3}\[[^\]\n]+\]:[ \t]*(?:<([^>\n]+)>|(\S+))"
    )
    for match in reference_re.finditer(text):
        yield match.group(1) or match.group(2)


LUA_KEYWORDS = {
    "and", "break", "do", "else", "elseif", "end", "false", "for", "function",
    "goto", "if", "in", "local", "nil", "not", "or", "repeat", "return", "then",
    "true", "until", "while",
}

LUA_ALLOWED_LOWER_GLOBALS = {
    "abs", "assert", "bit", "ceil", "coroutine", "date", "debugprofilestop",
    "error", "floor", "format", "geterrorhandler", "getfenv", "getmetatable",
    "gsub", "hooksecurefunc", "ipairs", "issecretvalue", "loadstring", "math",
    "max", "min", "next", "pairs", "pcall", "print", "rawequal", "rawget",
    "rawset", "securecall", "select", "setfenv", "setmetatable", "strfind",
    "string", "strjoin", "strlen", "strlower", "strmatch", "strsplit", "strsub",
    "strtrim", "strupper", "table", "time", "tinsert", "tonumber", "tostring",
    "tremove", "type", "unpack", "wipe", "xpcall",
}


def _match_lua_long_bracket(text: str, pos: int) -> int | None:
    if pos >= len(text) or text[pos] != "[":
        return None
    j = pos + 1
    while j < len(text) and text[j] == "=":
        j += 1
    if j < len(text) and text[j] == "[":
        return j - pos - 1
    return None


def tokenize_lua(text: str) -> list[tuple[str, str, int]]:
    tokens: list[tuple[str, str, int]] = []
    i, n, line_no = 0, len(text), 1
    while i < n:
        c = text[i]
        if c == "\n":
            line_no += 1
            i += 1
        elif c in " \t\r":
            i += 1
        elif c == "-" and i + 1 < n and text[i + 1] == "-":
            lvl = _match_lua_long_bracket(text, i + 2)
            if lvl is not None:
                closing = "]" + ("=" * lvl) + "]"
                end = text.find(closing, i + 4 + lvl)
                if end == -1:
                    break
                line_no += text[i : end + len(closing)].count("\n")
                i = end + len(closing)
            else:
                end = text.find("\n", i + 2)
                i = n if end == -1 else end
        elif c in ('"', "'"):
            q = c
            i += 1
            while i < n:
                if text[i] == "\\":
                    i += 2
                elif text[i] == q:
                    i += 1
                    break
                elif text[i] == "\n":
                    break
                else:
                    i += 1
        elif c == "[":
            lvl = _match_lua_long_bracket(text, i)
            if lvl is not None:
                closing = "]" + ("=" * lvl) + "]"
                end = text.find(closing, i + 2 + lvl)
                if end == -1:
                    break
                line_no += text[i : end + len(closing)].count("\n")
                i = end + len(closing)
            else:
                tokens.append(("OP", c, line_no))
                i += 1
        elif c.isalpha() or c == "_":
            j = i + 1
            while j < n and (text[j].isalnum() or text[j] == "_"):
                j += 1
            tokens.append(("ID", text[i:j], line_no))
            i = j
        elif c.isdigit():
            j = i + 1
            while j < n and (text[j].isalnum() or text[j] in "._"):
                j += 1
            tokens.append(("NUM", text[i:j], line_no))
            i = j
        else:
            if text[i : i + 3] == "...":
                tokens.append(("OP", "...", line_no))
                i += 3
            elif text[i : i + 2] in ("==", "~=", "<=", ">=", ".."):
                tokens.append(("OP", text[i : i + 2], line_no))
                i += 2
            else:
                tokens.append(("OP", c, line_no))
                i += 1
    return tokens


def check_lua_scope(path: str, text: str, errors: list[str]) -> None:
    toks = tokenize_lua(text)
    scopes: list[set[str]] = [set()]
    brace_depth = 0
    awaiting_do = False
    i, total = 0, len(toks)

    def check_ident(idx: int) -> None:
        kind, val, ln = toks[idx]
        if kind != "ID" or val in LUA_KEYWORDS or not val[0].islower():
            return
        prev_val = toks[idx - 1][1] if idx > 0 else ""
        next_val = toks[idx + 1][1] if idx + 1 < total else ""
        if prev_val in (".", ":"):
            return
        if brace_depth > 0 and next_val == "=" and prev_val in ("{", ",", ";"):
            return
        if val not in LUA_ALLOWED_LOWER_GLOBALS and not any(val in s for s in scopes):
            errors.append(
                f"[LUA-SCOPE] {path}:{ln} undeclared lowercase global '{val}' (likely out-of-scope local)"
            )

    while i < total:
        kind, val, _ = toks[i]
        nxt = toks[i + 1] if i + 1 < total else ("", "", 0)

        if kind == "OP" and val == "{":
            brace_depth += 1
        elif kind == "OP" and val == "}":
            brace_depth = max(0, brace_depth - 1)
        elif kind == "ID" and val == "local":
            if nxt[0] == "ID" and nxt[1] == "function" and i + 2 < total:
                scopes[-1].add(toks[i + 2][1])
                i += 1
                continue
            j = i + 1
            while j < total and toks[j][0] == "ID":
                scopes[-1].add(toks[j][1])
                if j + 1 < total and toks[j + 1][1] == ",":
                    j += 2
                else:
                    break
            i = j + 1
            continue
        elif kind == "ID" and val == "function":
            fn_scope: set[str] = set()
            j = i + 1
            has_colon = False
            while j < total and not (toks[j][0] == "OP" and toks[j][1] == "("):
                if toks[j][1] == ":":
                    has_colon = True
                j += 1
            if has_colon:
                fn_scope.add("self")
            if j < total and toks[j][1] == "(":
                j += 1
                while j < total and toks[j][1] != ")":
                    if toks[j][0] == "ID":
                        fn_scope.add(toks[j][1])
                    j += 1
            scopes.append(fn_scope)
            i = j + 1
            continue
        elif kind == "ID" and val == "for":
            for_scope: set[str] = set()
            j = i + 1
            while j < total and toks[j][1] not in ("=", "in"):
                if toks[j][0] == "ID":
                    for_scope.add(toks[j][1])
                j += 1
            while j < total and toks[j][1] != "do":
                check_ident(j)
                j += 1
            scopes.append(for_scope)
            i = j + 1
            continue
        elif kind == "ID" and val == "while":
            awaiting_do = True
        elif kind == "ID" and val == "then":
            scopes.append(set())
        elif kind == "ID" and val == "elseif":
            if len(scopes) > 1:
                scopes.pop()
        elif kind == "ID" and val == "else":
            if len(scopes) > 1:
                scopes.pop()
            scopes.append(set())
        elif kind == "ID" and val == "do":
            scopes.append(set())
            awaiting_do = False
        elif kind == "ID" and val == "repeat":
            scopes.append(set())
        elif kind == "ID" and val in ("end", "until"):
            if len(scopes) > 1:
                scopes.pop()
        elif kind == "ID":
            check_ident(i)

        i += 1
    _ = awaiting_do


def _lua_name_id(node: object) -> str | None:
    if lua_nodes is not None and isinstance(node, lua_nodes.Name):
        return node.id
    return None


def _lua_block_body(block: object) -> list:
    if lua_nodes is not None and isinstance(block, lua_nodes.Block):
        return list(block.body or [])
    return []


def _lua_direct_local_names(block: object) -> list[str]:
    names: list[str] = []
    for stmt in _lua_block_body(block):
        if isinstance(stmt, lua_nodes.LocalFunction):
            name = _lua_name_id(stmt.name)
            if name:
                names.append(name)
        elif isinstance(stmt, lua_nodes.LocalAssign):
            for target in stmt.targets or []:
                name = _lua_name_id(target)
                if name:
                    names.append(name)
    return names


class _LuaLocalFrame:
    def __init__(self, parent: "_LuaLocalFrame | None", locals_now: set[str], later: set[str]):
        self.parent = parent
        self.locals_now = set(locals_now)
        self.later = set(later)

    def resolve(self, name: str) -> str:
        frame: _LuaLocalFrame | None = self
        while frame is not None:
            if name in frame.locals_now:
                return "in-scope"
            if name in frame.later:
                return "later-local"
            frame = frame.parent
        return "global"


def check_lua_local_order(path: str, text: str, errors: list[str]) -> None:
    """Reject calls to a local declared later in an enclosing Lua 5.1 block.

    `local function VisibleDeals()` that calls `DealKey()` before
    `local function DealKey()` is compiled as a global lookup, so the live
    client raises `attempt to call a nil value`. The older lowercase-only
    scope scan misses CamelCase locals such as `DealKey`.
    """
    if lua_ast is None or lua_nodes is None:
        return
    try:
        tree = lua_ast.parse(text)
    except Exception:
        return

    def walk_function(fn: object, parent: _LuaLocalFrame, method: bool = False) -> None:
        params: set[str] = {"self"} if method else set()
        for arg in getattr(fn, "args", None) or []:
            name = _lua_name_id(arg)
            if name:
                params.add(name)
        if isinstance(fn, lua_nodes.LocalFunction):
            name = _lua_name_id(fn.name)
            if name:
                params.add(name)
        walk_block(fn.body, _LuaLocalFrame(parent, params, set(_lua_direct_local_names(fn.body))))

    def walk_expr(node: object, frame: _LuaLocalFrame) -> None:
        if node is None:
            return
        if isinstance(node, list):
            for item in node:
                walk_expr(item, frame)
            return
        if not isinstance(node, lua_nodes.Node):
            return
        if isinstance(node, lua_nodes.Call):
            if isinstance(node.func, lua_nodes.Name) and frame.resolve(node.func.id) == "later-local":
                errors.append(
                    f"[LUA-LOCAL-ORDER] {path}:{getattr(node, 'line', '?')} calls local "
                    f"'{node.func.id}' before it is declared"
                )
            elif not isinstance(node.func, lua_nodes.Name):
                walk_expr(node.func, frame)
            walk_expr(node.args, frame)
            return
        if isinstance(node, lua_nodes.Invoke):
            walk_expr(node.source, frame)
            walk_expr(node.args, frame)
            return
        if isinstance(node, lua_nodes.Index):
            walk_expr(node.value, frame)
            if node.notation == lua_nodes.IndexNotation.SQUARE:
                walk_expr(node.idx, frame)
            return
        if isinstance(node, lua_nodes.AnonymousFunction):
            walk_function(node, frame)
            return
        if isinstance(node, lua_nodes.Name):
            return
        if isinstance(node, lua_nodes.Table):
            for field in node.fields or []:
                if getattr(field, "between_brackets", False):
                    walk_expr(getattr(field, "key", None), frame)
                walk_expr(getattr(field, "value", None), frame)
            return
        for key, value in vars(node).items():
            if key.startswith("_") or key in ("comments", "wrapped"):
                continue
            if isinstance(value, (lua_nodes.Node, list)):
                walk_expr(value, frame)

    def walk_else(orelse: object, frame: _LuaLocalFrame) -> None:
        if orelse is None:
            return
        if isinstance(orelse, lua_nodes.ElseIf):
            walk_expr(orelse.test, frame)
            walk_block(orelse.body, _LuaLocalFrame(frame, set(), set(_lua_direct_local_names(orelse.body))))
            walk_else(orelse.orelse, frame)
            return
        if isinstance(orelse, lua_nodes.Block):
            walk_block(orelse, _LuaLocalFrame(frame, set(), set(_lua_direct_local_names(orelse))))
            return
        if isinstance(orelse, list):
            for item in orelse:
                walk_else(item, frame)

    def walk_block(block: object, frame: _LuaLocalFrame) -> None:
        for stmt in _lua_block_body(block):
            if isinstance(stmt, lua_nodes.LocalFunction):
                walk_function(stmt, frame)
                name = _lua_name_id(stmt.name)
                if name:
                    frame.locals_now.add(name)
                    frame.later.discard(name)
                continue
            if isinstance(stmt, lua_nodes.LocalAssign):
                walk_expr(stmt.values, frame)
                for target in stmt.targets or []:
                    name = _lua_name_id(target)
                    if name:
                        frame.locals_now.add(name)
                        frame.later.discard(name)
                continue
            if isinstance(stmt, lua_nodes.Function):
                if isinstance(stmt.name, lua_nodes.Index):
                    walk_expr(stmt.name.value, frame)
                walk_function(stmt, frame)
                continue
            if isinstance(stmt, lua_nodes.Method):
                walk_expr(stmt.source, frame)
                walk_function(stmt, frame, method=True)
                continue
            if isinstance(stmt, lua_nodes.Assign):
                walk_expr(stmt.values, frame)
                for target in stmt.targets or []:
                    if not isinstance(target, lua_nodes.Name):
                        walk_expr(target, frame)
                continue
            if isinstance(stmt, lua_nodes.Fornum):
                walk_expr([stmt.start, stmt.stop, getattr(stmt, "step", None)], frame)
                locals_now = set()
                name = _lua_name_id(stmt.target)
                if name:
                    locals_now.add(name)
                walk_block(stmt.body, _LuaLocalFrame(frame, locals_now, set(_lua_direct_local_names(stmt.body))))
                continue
            if isinstance(stmt, lua_nodes.Forin):
                walk_expr(stmt.iter, frame)
                locals_now = {_lua_name_id(target) for target in (stmt.targets or []) if _lua_name_id(target)}
                walk_block(stmt.body, _LuaLocalFrame(frame, locals_now, set(_lua_direct_local_names(stmt.body))))
                continue
            if isinstance(stmt, lua_nodes.While):
                walk_expr(stmt.test, frame)
                walk_block(stmt.body, _LuaLocalFrame(frame, set(), set(_lua_direct_local_names(stmt.body))))
                continue
            if hasattr(lua_nodes, "Do") and isinstance(stmt, lua_nodes.Do):
                walk_block(stmt.body, _LuaLocalFrame(frame, set(), set(_lua_direct_local_names(stmt.body))))
                continue
            if lua_nodes is not None and hasattr(lua_nodes, "Repeat") and isinstance(stmt, lua_nodes.Repeat):
                body_frame = _LuaLocalFrame(frame, set(), set(_lua_direct_local_names(stmt.body)))
                walk_block(stmt.body, body_frame)
                walk_expr(stmt.test, body_frame)
                continue
            if isinstance(stmt, lua_nodes.If):
                walk_expr(stmt.test, frame)
                walk_block(stmt.body, _LuaLocalFrame(frame, set(), set(_lua_direct_local_names(stmt.body))))
                walk_else(stmt.orelse, frame)
                continue
            walk_expr(stmt, frame)

    walk_block(tree.body, _LuaLocalFrame(None, set(), set(_lua_direct_local_names(tree.body))))


def check_markdown_links(errors: list[str], root: str | None = None) -> None:
    repo_root = Path(REPO_ROOT if root is None else root).resolve()
    sources = [repo_root / "AGENTS.md", repo_root / "README.md"]
    sources.extend(repo_root / rel for rel in _discover_docs(str(repo_root)))
    for source in sources:
        if not source.is_file():
            continue
        text = source.read_text(encoding="utf-8")
        text = re.sub(r"```.*?```", "", text, flags=re.DOTALL)
        text = re.sub(r"`[^`\n]+`", "", text)
        for raw_target in _iter_markdown_link_targets(text):
            target = raw_target.strip()
            if not target or target.startswith(
                ("#", "//", "http://", "https://", "mailto:", "tel:", "data:")
            ):
                continue
            unescaped_target = re.sub(
                r"""\\([!"#$%&'()*+,\-./:;<=>?@\[\\\]^_`{|}~])""", r"\1", target
            )
            file_part = unquote(unescaped_target.split("#", 1)[0].split("?", 1)[0])
            if not file_part:
                continue
            if file_part.startswith("/"):
                destination = (repo_root / file_part.lstrip("/")).resolve()
            else:
                destination = (source.parent / file_part).resolve()
            try:
                destination.relative_to(repo_root)
            except ValueError:
                errors.append(f"[DOC-LINK] {source.relative_to(repo_root)} links outside repo: {target}")
                continue
            if not destination.exists():
                errors.append(f"[DOC-LINK] {source.relative_to(repo_root)} links to missing: {target}")


def check_knowledge_governance(
    errors: list[str],
    root: str | None = None,
    today: date | None = None,
) -> None:
    repo_root = REPO_ROOT if root is None else root
    agents_path = os.path.join(repo_root, "AGENTS.md")
    if not os.path.isfile(agents_path):
        errors.append("[KNOWLEDGE] Missing root AGENTS.md")
        return

    with open(agents_path, "r", encoding="utf-8") as f:
        agents_text = f.read()

    line_count = len(agents_text.splitlines())
    if line_count > AGENTS_MAX_LINES:
        errors.append(
            f"[KNOWLEDGE-BUDGET] AGENTS.md is {line_count} lines (limit {AGENTS_MAX_LINES}). "
            "Move detailed domain notes into docs/*.md and keep AGENTS.md as a concise router."
        )

    referenced_docs = set(re.findall(r"docs/[A-Za-z0-9_./-]+\.md", agents_text))
    for rel_doc in sorted(referenced_docs):
        full_doc = os.path.join(repo_root, *rel_doc.split("/"))
        if not os.path.isfile(full_doc):
            errors.append(f"[KNOWLEDGE-LINK] AGENTS.md references missing file '{rel_doc}'")

    actual_docs = _discover_docs(repo_root)
    for rel_doc in actual_docs:
        if rel_doc not in referenced_docs:
            errors.append(f"[ORPHAN-DOC] '{rel_doc}' is not indexed in AGENTS.md routing table")
    check_knowledge_manifest(errors, actual_docs, repo_root, today)


def _is_concrete_ssh_identity(identity: str) -> bool:
    value = identity.strip().rstrip("\"'`),.;")
    if not value or "<" in value or ">" in value:
        return False
    if value.lower().endswith(".pub"):
        return False
    if value.startswith(("$", "%")) and "/" not in value and "\\" not in value:
        return False
    return True


def decode_privacy_text(raw: bytes) -> str:
    for bom, encoding in (
        (codecs.BOM_UTF32_LE, "utf-32-le"),
        (codecs.BOM_UTF32_BE, "utf-32-be"),
        (codecs.BOM_UTF8, "utf-8"),
        (codecs.BOM_UTF16_LE, "utf-16-le"),
        (codecs.BOM_UTF16_BE, "utf-16-be"),
    ):
        if raw.startswith(bom):
            return raw[len(bom) :].decode(encoding)
    if b"\x00" in raw:
        raise UnicodeError("contains NUL bytes and no supported UTF-16/UTF-32 BOM")
    return raw.decode("utf-8")


def find_privacy_violations(text: str) -> list[tuple[str, str]]:
    violations: list[tuple[str, str]] = []
    for match in PRIVATE_IPV4_CANDIDATE.finditer(text):
        candidate = match.group(0)
        try:
            octets = [int(part, 10) for part in candidate.split(".")]
            if any(octet > 255 for octet in octets):
                continue
            address = ipaddress.IPv4Address(".".join(str(octet) for octet in octets))
        except ValueError:
            continue
        for network, label in PRIVATE_IPV4_NETWORKS:
            if address in network:
                violations.append((label, candidate))
                break
    for match in PRIVATE_IPV6_CANDIDATE.finditer(text):
        candidate = match.group(0)
        address = None
        for value in (
            candidate,
            candidate.rstrip(":"),
            candidate.lstrip(":"),
            candidate.strip(":"),
        ):
            try:
                parsed = ipaddress.ip_address(value)
            except ValueError:
                continue
            if isinstance(parsed, ipaddress.IPv6Address):
                address = parsed
                break
        if address is not None and any(address in network for network in PRIVATE_IPV6_NETWORKS):
            violations.append(("IPv6 ULA/link-local address", candidate))
    for pattern, description in PRIVACY_TEXT_PATTERNS:
        for match in pattern.finditer(text):
            violations.append((description, match.group(0).strip()))
    for match in SSH_IDENTITY_PATTERN.finditer(text):
        identity = next((group for group in match.groups() if group), "")
        if _is_concrete_ssh_identity(identity):
            violations.append(("SSH identity-file path", match.group(0).strip()))
    return violations


def check_privacy_hygiene(errors: list[str], root: str | None = None) -> None:
    repo_root = REPO_ROOT if root is None else root
    try:
        completed = subprocess.run(
            ["git", "-C", repo_root, "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            check=False,
        )
    except OSError as exc:
        errors.append(f"[PRIVACY-SCAN] cannot run git ls-files: {exc}")
        return
    if completed.returncode != 0:
        detail = completed.stderr.decode("utf-8", errors="replace").strip()[:300]
        errors.append(
            f"[PRIVACY-SCAN] git ls-files failed with exit {completed.returncode}: {detail}"
        )
        return

    for raw_name in completed.stdout.split(b"\0"):
        if not raw_name:
            continue
        rel = os.fsdecode(raw_name)
        full = os.path.join(repo_root, *rel.replace("\\", "/").split("/"))
        if not os.path.isfile(full):
            continue
        try:
            with open(full, "rb") as f:
                raw_content = f.read()
        except OSError as exc:
            errors.append(f"[PRIVACY-SCAN] cannot read {rel}: {exc}")
            continue
        try:
            content = decode_privacy_text(raw_content)
        except UnicodeError as exc:
            errors.append(f"[PRIVACY-SCAN] cannot decode {rel} reliably: {exc}")
            continue
        for description, evidence in find_privacy_violations(content):
            errors.append(f"[PRIVACY] {rel} contains {description}: '{evidence}'")


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Validate the wowf-hunter repository.")
    parser.add_argument(
        "--sync-from",
        choices=ADDON_DIRS,
        help="explicitly copy this addon's SuiteShell.lua to the other addon before validating",
    )
    parser.add_argument("--sync", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args(argv)
    if args.sync:
        parser.error(
            "--sync was removed because it could silently overwrite the other copy; "
            "use --sync-from RareHunter or --sync-from HunterCoop"
        )
    return args


def sync_mirror(source_addon: str, root: str | None = None) -> str:
    """Copy SuiteShell only from an explicitly named source addon."""
    if source_addon not in ADDON_DIRS:
        raise ValueError(f"unknown source addon: {source_addon}")
    repo_root = REPO_ROOT if root is None else root
    target_addon = ADDON_DIRS[1] if source_addon == ADDON_DIRS[0] else ADDON_DIRS[0]
    source = os.path.join(repo_root, source_addon, "SuiteShell.lua")
    target = os.path.join(repo_root, target_addon, "SuiteShell.lua")
    if not os.path.isfile(source):
        raise FileNotFoundError(source)
    shutil.copyfile(source, target)
    return target


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    errors: list[str] = []
    checked = 0
    if lua_ast is None:
        errors.append(
            "[LUA-PARSER] Missing luaparser; run `python -m pip install -r requirements-dev.txt` "
            f"({LUAPARSER_IMPORT_ERROR})"
        )

    shell_a = os.path.join(REPO_ROOT, "RareHunter", "SuiteShell.lua")
    shell_b = os.path.join(REPO_ROOT, "HunterCoop", "SuiteShell.lua")
    if args.sync_from:
        try:
            target = sync_mirror(args.sync_from)
            print(f"Synced SuiteShell.lua from {args.sync_from} -> {target}")
        except (OSError, ValueError) as exc:
            errors.append(f"[MIRROR-SYNC] {exc}")

    if not os.path.isfile(shell_a) or not os.path.isfile(shell_b):
        errors.append("[MIRROR] Missing SuiteShell.lua in RareHunter/ or HunterCoop/")
    elif sha256_file(shell_a) != sha256_file(shell_b):
        errors.append(
            "[MIRROR] RareHunter/SuiteShell.lua and HunterCoop/SuiteShell.lua differ! "
            "Decide which copy is authoritative, then run `python scripts/validate.py "
            "--sync-from RareHunter` or `--sync-from HunterCoop`."
        )

    for addon in SCAN_ADDON_DIRS:
        addon_dir = os.path.join(REPO_ROOT, addon)
        if not os.path.isdir(addon_dir):
            errors.append(f"[ADDON] missing {addon}/")
            continue
        for fn in sorted(os.listdir(addon_dir)):
            if not fn.endswith((".lua", ".toc", ".xml")):
                continue
            p = os.path.join(addon_dir, fn)
            rel = os.path.relpath(p, REPO_ROOT)
            checked += 1

            with open(p, "rb") as f:
                raw = f.read()
            if raw.startswith(b"\xef\xbb\xbf"):
                errors.append(f"[BOM] {rel} has UTF-8 BOM (must be UTF-8 without BOM)")

            try:
                text = raw.decode("utf-8")
            except UnicodeDecodeError as exc:
                errors.append(f"[UTF8] {rel}: {exc}")
                continue

            for lineno, line in enumerate(text.splitlines(), 1):
                for col, ch in enumerate(line, 1):
                    try:
                        ch.encode("gbk")
                    except UnicodeEncodeError:
                        errors.append(f"[NON-GBK] {rel}:{lineno}:{col} char={ch!r} (U+{ord(ch):04X})")

            if fn.endswith(".xml"):
                try:
                    ET.fromstring(text)
                except ET.ParseError as exc:
                    errors.append(f"[XML] {rel}: {exc}")
            elif fn.endswith(".toc"):
                for line in text.splitlines():
                    s = line.strip()
                    if s and not s.startswith("#"):
                        if not os.path.isfile(os.path.join(addon_dir, s)):
                            errors.append(f"[TOC-MISSING] {rel} references missing file '{s}'")
            elif fn.endswith(".lua"):
                check_lua_syntax(rel, text, errors)
                check_lua_scope(rel, text, errors)
                check_lua_local_order(rel, text, errors)

    check_version_consistency(errors)
    check_coop_sync_protocol(errors)
    check_loot_compare_contract(errors)
    check_quest_align_contract(errors)
    check_worldmap_taint(errors)
    check_auctionhouse_taint(errors)
    check_goblin_flip_contract(errors)
    check_coop_data_contract(errors)
    check_dungeon_guide_coverage(errors)
    check_knowledge_governance(errors)
    check_markdown_links(errors)
    check_privacy_hygiene(errors)

    if errors:
        for e in errors:
            print("ERROR:", e, file=sys.stderr)
        return 1

    print(
        f"OK: Validated {checked} addon files + knowledge governance & privacy gates "
        "(SuiteShell mirror, UTF-8 no-BOM, 100% GBK, no-CLEU, XML/TOC, real Lua syntax, "
        "TOC/Lua version parity, Lua local-order, CoopData contracts, WorldMap/AH taint guards, GoblinFlip contracts, AGENTS<=95L, "
        "recursive docs routing, manifest freshness/ownership, local Markdown links)."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
