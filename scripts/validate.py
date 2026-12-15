#!/usr/bin/env python3
"""
Static validation & knowledge-hygiene gate for wowf-hunter (RareHunter + HunterCoop).

Usage:
  python scripts/validate.py          # Run all checks
  python scripts/validate.py --sync   # Sync RareHunter/SuiteShell.lua -> HunterCoop/SuiteShell.lua, then validate

Checks:
  1. SuiteShell.lua byte-for-byte mirror parity across RareHunter/ and HunterCoop/
  2. UTF-8 without BOM + 100% GBK character compatibility across .lua, .toc, .xml
  3. Engine & architecture invariants (no disabled COMBAT_LOG_EVENT_UNFILTERED)
  4. XML well-formedness, .toc manifest existence, and Lua block/bracket/string balance
  5. Knowledge governance: AGENTS.md conciseness budget (<= 95 lines) & docs/*.md bidirectional routing
  6. Privacy hygiene: no private LAN IPs, SSH key filenames, or WTF account IDs in tracked files
"""

import hashlib
import os
import re
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ADDON_DIRS = ["RareHunter", "HunterCoop"]
AGENTS_MAX_LINES = 95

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


def check_lua_balance(path: str, text: str, errors: list[str]) -> None:
    i, n = 0, len(text)
    line_no = 1
    block_stack: list[tuple[str, int]] = []
    paren_stack: list[tuple[str, int]] = []

    while i < n:
        c = text[i]
        if c == "\n":
            line_no += 1
            i += 1
        elif c in " \t\r":
            i += 1
        elif c == "-" and i + 1 < n and text[i + 1] == "-":
            if i + 3 < n and text[i + 2 : i + 4] == "[[":
                end = text.find("]]", i + 4)
                if end == -1:
                    errors.append(f"[LUA-COMMENT] {path}:{line_no} unclosed multiline comment")
                    return
                line_no += text[i : end + 2].count("\n")
                i = end + 2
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
                    errors.append(f"[LUA-STR] {path}:{line_no} unclosed string literal")
                    break
                else:
                    i += 1
        elif c in "([{":
            if c == "[" and i + 1 < n and text[i + 1] == "[":
                end = text.find("]]", i + 2)
                if end == -1:
                    errors.append(f"[LUA-LSTR] {path}:{line_no} unclosed [[ multiline string")
                    return
                line_no += text[i : end + 2].count("\n")
                i = end + 2
            else:
                paren_stack.append((c, line_no))
                i += 1
        elif c in ")]}":
            pairs = {")": "(", "]": "[", "}": "{"}
            if not paren_stack or paren_stack[-1][0] != pairs[c]:
                errors.append(f"[LUA-PAREN] {path}:{line_no} mismatched '{c}'")
            else:
                paren_stack.pop()
            i += 1
        elif c.isalpha() or c == "_":
            j = i + 1
            while j < n and (text[j].isalnum() or text[j] == "_"):
                j += 1
            word = text[i:j]
            if word == "COMBAT_LOG_EVENT_UNFILTERED":
                errors.append(f"[ENGINE-16001] {path}:{line_no} forbidden event COMBAT_LOG_EVENT_UNFILTERED")
            if word in ("function", "if", "repeat", "do"):
                block_stack.append((word, line_no))
            elif word == "end":
                if not block_stack or block_stack[-1][0] == "repeat":
                    errors.append(f"[LUA-END] {path}:{line_no} unexpected 'end'")
                else:
                    block_stack.pop()
            elif word == "until":
                if not block_stack or block_stack[-1][0] != "repeat":
                    errors.append(f"[LUA-UNTIL] {path}:{line_no} unexpected 'until'")
                else:
                    block_stack.pop()
            i = j
        else:
            i += 1

    if paren_stack:
        errors.append(f"[LUA-UNCLOSED-PAREN] {path}: {paren_stack}")
    if block_stack:
        errors.append(f"[LUA-UNCLOSED-BLOCK] {path}: {block_stack}")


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
                check_lua_balance(rel, text, errors)

    check_knowledge_governance(errors)
    check_privacy_hygiene(errors)

    if errors:
        for e in errors:
            print("ERROR:", e, file=sys.stderr)
        return 1

    print(
        f"OK: Validated {checked} addon files + knowledge governance & privacy gates "
        "(SuiteShell mirror, UTF-8 no-BOM, 100% GBK, no-CLEU, XML/TOC, Lua balance, AGENTS<=95L, docs routing)."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
