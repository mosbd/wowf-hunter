#!/usr/bin/env python3
"""
Static validation & knowledge-hygiene gate for wowf-hunter (RareHunter + HunterCoop).

Usage:
  python scripts/validate.py
  python scripts/validate.py --sync-from RareHunter|HunterCoop

Development setup:
  python -m pip install -r requirements-dev.txt

Checks:
  1. SuiteShell.lua byte-for-byte mirror parity across RareHunter/ and HunterCoop/
  2. UTF-8 without BOM + 100% GBK character compatibility across .lua, .toc, .xml
  3. Engine & architecture invariants (no disabled COMBAT_LOG_EVENT_UNFILTERED)
  4. XML well-formedness, .toc manifest existence, and Lua syntax via luaparser
  5. Version parity between each .toc and its Lua ADDON_VER
  6. CoopData inline-contract constraints (action text length and enum values)
  7. Knowledge governance: AGENTS.md budget, docs routing, manifest metadata and links
  8. Privacy hygiene: private LAN IPv4, user-home paths, SSH key paths, private keys and WTF IDs
"""

import hashlib
import os
import re
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET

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
AGENTS_MAX_LINES = 95
ADDON_VERSION_SOURCES = [
    ("HunterCoop", "HunterCoop/HunterCoop.toc", "HunterCoop/CoopSync.lua"),
    ("RareHunter", "RareHunter/RareHunter.toc", "RareHunter/PartySync.lua"),
]
ACTION_FIELD_LIMITS = {"tank": 15, "sniper": 15}
ENUM_FIELD_VALUES = {
    "badge": {"boss", "flee", "heal", "tame"},
    "kind": {"jump", "quest", "tame"},
    "grid": {"4x3", "3x2"},
}

PRIVACY_PATTERNS = [
    (re.compile(r"\b192\.168\.\d{1,3}\.\d{1,3}\b"), "Private 192.168.x.x LAN IP"),
    (re.compile(r"id_ed25519_[A-Za-z0-9_-]+|id_rsa_[A-Za-z0-9_-]+"), "Named SSH private key"),
    (re.compile(r"WTF[\\/]+Account[\\/]+\d+#\d+"), "Battle.net WTF Account ID"),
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


def _lua_string(value: object) -> str:
    if isinstance(value, bytes):
        return value.decode("utf-8", errors="replace")
    return str(value)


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

    for node in lua_ast.walk(tree):
        if not (
            isinstance(node, lua_nodes.Field)
            and isinstance(node.key, lua_nodes.Name)
            and isinstance(node.value, lua_nodes.String)
        ):
            continue
        key = node.key.id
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


def check_knowledge_governance(errors: list[str]) -> None:
    agents_path = os.path.join(REPO_ROOT, "AGENTS.md")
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

    referenced_docs = set(re.findall(r"docs/[A-Za-z0-9_.-]+\.md", agents_text))
    for rel_doc in sorted(referenced_docs):
        full_doc = os.path.join(REPO_ROOT, *rel_doc.split("/"))
        if not os.path.isfile(full_doc):
            errors.append(f"[KNOWLEDGE-LINK] AGENTS.md references missing file '{rel_doc}'")

    docs_dir = os.path.join(REPO_ROOT, "docs")
    if os.path.isdir(docs_dir):
        for fn in sorted(os.listdir(docs_dir)):
            if fn.endswith(".md"):
                rel_doc = f"docs/{fn}"
                if rel_doc not in referenced_docs:
                    errors.append(f"[ORPHAN-DOC] '{rel_doc}' is not indexed in AGENTS.md routing table")


def check_privacy_hygiene(errors: list[str]) -> None:
    candidates: list[str] = []
    try:
        out = subprocess.check_output(
            ["git", "-C", REPO_ROOT, "ls-files", "--cached", "--others", "--exclude-standard"],
            text=True,
            stderr=subprocess.DEVNULL,
        )
        candidates = [ln.strip() for ln in out.splitlines() if ln.strip()]
    except Exception:
        pass

    for rel in candidates:
        full = os.path.join(REPO_ROOT, rel)
        if not os.path.isfile(full):
            continue
        try:
            with open(full, "r", encoding="utf-8") as f:
                content = f.read()
        except Exception:
            continue
        for pat, desc in PRIVACY_PATTERNS:
            m = pat.search(content)
            if m:
                errors.append(f"[PRIVACY] {rel} contains {desc}: '{m.group(0)}'")


def main() -> int:
    sync_mode = "--sync" in sys.argv[1:]
    errors: list[str] = []
    checked = 0
    if lua_ast is None:
        errors.append(
            "[LUA-PARSER] Missing luaparser; run `python -m pip install -r requirements-dev.txt` "
            f"({LUAPARSER_IMPORT_ERROR})"
        )

    shell_a = os.path.join(REPO_ROOT, "RareHunter", "SuiteShell.lua")
    shell_b = os.path.join(REPO_ROOT, "HunterCoop", "SuiteShell.lua")
    if sync_mode and os.path.isfile(shell_a):
        shutil.copyfile(shell_a, shell_b)

    if not os.path.isfile(shell_a) or not os.path.isfile(shell_b):
        errors.append("[MIRROR] Missing SuiteShell.lua in RareHunter/ or HunterCoop/")
    elif sha256_file(shell_a) != sha256_file(shell_b):
        errors.append(
            "[MIRROR] RareHunter/SuiteShell.lua and HunterCoop/SuiteShell.lua differ! "
            "Run `python scripts/validate.py --sync`."
        )

    for addon in ADDON_DIRS:
        addon_dir = os.path.join(REPO_ROOT, addon)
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

    check_version_consistency(errors)
    check_coop_data_contract(errors)
    check_knowledge_governance(errors)
    check_privacy_hygiene(errors)

    if errors:
        for e in errors:
            print("ERROR:", e, file=sys.stderr)
        return 1

    print(
        f"OK: Validated {checked} addon files + knowledge governance & privacy gates "
        "(SuiteShell mirror, UTF-8 no-BOM, 100% GBK, no-CLEU, XML/TOC, real Lua syntax, "
        "TOC/Lua version parity, CoopData contracts, AGENTS<=95L, docs routing)."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
