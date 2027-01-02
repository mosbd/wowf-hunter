#!/usr/bin/env python3
"""Generate a self-contained GoblinFlip heatmap HTML report from SavedVariables.

Usage:
  python scripts/heatmap_report.py --sv <GoblinFlip.lua> --out <report.html>
  python scripts/heatmap_report.py --sv <GoblinFlip.lua> --archive-dir <dir> --out <report.html>
"""

from __future__ import annotations

import argparse
import html
import sys
from datetime import datetime
from pathlib import Path


WEEKDAYS = ("周一", "周二", "周三", "周四", "周五", "周六", "周日")
SLOT_SEC = 900
SLOTS_PER_DAY = 96
HOURS = 24


class LuaParseError(ValueError):
    pass


class LuaParser:
    def __init__(self, text: str):
        self.text = text
        self.n = len(text)
        self.i = 0

    def parse_saved_variables(self) -> dict:
        found: dict = {}
        while True:
            self._skip()
            if self.i >= self.n:
                break
            name = self._parse_name()
            if not name:
                self.i += 1
                continue
            self._skip()
            if self._peek() != "=":
                continue
            self.i += 1
            value = self._parse_value()
            found[name] = value
        return found

    def _peek(self) -> str:
        return self.text[self.i] if self.i < self.n else ""

    def _skip(self) -> None:
        while self.i < self.n:
            ch = self.text[self.i]
            if ch in " \t\r\n":
                self.i += 1
                continue
            if self.text.startswith("--[[", self.i):
                end = self.text.find("]]", self.i + 4)
                self.i = self.n if end < 0 else end + 2
                continue
            if self.text.startswith("--", self.i):
                end = self.text.find("\n", self.i + 2)
                self.i = self.n if end < 0 else end + 1
                continue
            break

    def _parse_name(self) -> str:
        self._skip()
        if self.i >= self.n:
            return ""
        ch = self.text[self.i]
        if not (ch.isalpha() or ch == "_"):
            return ""
        start = self.i
        self.i += 1
        while self.i < self.n:
            cur = self.text[self.i]
            if cur.isalnum() or cur == "_":
                self.i += 1
            else:
                break
        return self.text[start:self.i]

    def _parse_value(self):
        self._skip()
        ch = self._peek()
        if ch == "{":
            return self._parse_table()
        if ch in ("'", '"'):
            return self._parse_string()
        if ch == "-" or ch.isdigit():
            return self._parse_number()
        name = self._parse_name()
        if name == "true":
            return True
        if name == "false":
            return False
        if name == "nil" or name == "":
            return None
        return name

    def _parse_string(self) -> str:
        quote = self.text[self.i]
        self.i += 1
        out = []
        while self.i < self.n:
            ch = self.text[self.i]
            self.i += 1
            if ch == quote:
                return "".join(out)
            if ch == "\\" and self.i < self.n:
                esc = self.text[self.i]
                self.i += 1
                mapping = {"n": "\n", "t": "\t", "r": "\r", "\\": "\\", '"': '"', "'": "'"}
                out.append(mapping.get(esc, esc))
            else:
                out.append(ch)
        raise LuaParseError("unterminated string")

    def _parse_number(self):
        start = self.i
        if self._peek() == "-":
            self.i += 1
        while self.i < self.n and (self.text[self.i].isdigit() or self.text[self.i] in ".eE+-"):
            # stop on a second sign that is not exponent
            if self.text[self.i] in "+-" and self.i > start and self.text[self.i - 1] not in "eE":
                break
            self.i += 1
        raw = self.text[start:self.i]
        if raw in ("", "-", ".", "-."):
            raise LuaParseError(f"invalid number at {start}")
        if any(c in raw for c in ".eE"):
            return float(raw)
        return int(raw)

    def _parse_table(self) -> dict:
        if self._peek() != "{":
            raise LuaParseError("expected table")
        self.i += 1
        array_index = 1
        out: dict = {}
        while True:
            self._skip()
            if self._peek() == "}":
                self.i += 1
                return out
            if self._peek() == "":
                raise LuaParseError("unterminated table")
            key = None
            if self._peek() == "[":
                self.i += 1
                key = self._parse_value()
                self._skip()
                if self._peek() != "]":
                    raise LuaParseError("expected ]")
                self.i += 1
                self._skip()
                if self._peek() != "=":
                    raise LuaParseError("expected = after key")
                self.i += 1
                value = self._parse_value()
            else:
                name = self._parse_name()
                self._skip()
                if name and self._peek() == "=":
                    self.i += 1
                    key = name
                    value = self._parse_value()
                else:
                    if name:
                        # bare identifier value
                        if name == "true":
                            value = True
                        elif name == "false":
                            value = False
                        elif name == "nil":
                            value = None
                        else:
                            value = name
                    else:
                        value = self._parse_value()
                    key = array_index
                    array_index += 1
            out[key] = value
            self._skip()
            if self._peek() in ",;":
                self.i += 1


def _as_int(value, default=0) -> int:
    try:
        return int(value)
    except (TypeError, ValueError):
        return default


def _as_dict(value) -> dict:
    return value if isinstance(value, dict) else {}


def load_saved_variables(path: Path) -> dict:
    raw = path.read_bytes()
    if raw.startswith(b"\xef\xbb\xbf"):
        raw = raw[3:]
    text = raw.decode("utf-8")
    parsed = LuaParser(text).parse_saved_variables()
    db = parsed.get("GoblinFlipDB")
    return db if isinstance(db, dict) else {}


def _slot_of(key, frame: dict) -> int | None:
    slot = _as_int(frame.get("s"), 0)
    if slot <= 0:
        slot = _as_int(key, 0)
    if slot <= 0:
        stamp = _as_int(frame.get("t"), 0)
        if stamp > 0:
            slot = (stamp // SLOT_SEC) * SLOT_SEC
    if slot <= 0:
        return None
    return (slot // SLOT_SEC) * SLOT_SEC


def collect_samples(db: dict) -> dict[int, dict]:
    samples = {}
    for key, frame in _as_dict(db.get("heatmapSamples")).items():
        if not isinstance(frame, dict):
            continue
        slot = _slot_of(key, frame)
        if slot is None:
            continue
        prev = samples.get(slot)
        if prev is None or _as_int(frame.get("t"), 0) >= _as_int(prev.get("t"), 0):
            samples[slot] = frame
    return samples


def collect_item_names(db: dict) -> dict[int, str]:
    names: dict[int, str] = {}
    for source_key in ("itemMeta", "lastSnapshot", "history"):
        source = _as_dict(db.get(source_key))
        for key, row in source.items():
            item_id = _as_int(key, 0)
            if item_id <= 0 or not isinstance(row, dict):
                continue
            name = row.get("name") or row.get("itemName")
            if isinstance(name, str) and name and item_id not in names:
                names[item_id] = name
    return names


def merge_databases(paths: list[Path]) -> tuple[dict[int, dict], dict[int, str]]:
    samples: dict[int, dict] = {}
    names: dict[int, str] = {}
    for path in paths:
        db = load_saved_variables(path)
        names.update(collect_item_names(db))
        for slot, frame in collect_samples(db).items():
            prev = samples.get(slot)
            if prev is None or _as_int(frame.get("t"), 0) >= _as_int(prev.get("t"), 0):
                samples[slot] = frame
    return samples, names


def discover_sv_paths(sv_path: Path | None, archive_dir: Path | None) -> list[Path]:
    paths: list[Path] = []
    if archive_dir is not None:
        if not archive_dir.is_dir():
            raise FileNotFoundError(f"archive dir not found: {archive_dir}")
        for child in sorted(archive_dir.iterdir()):
            if child.is_file() and child.suffix.lower() in {".lua", ".bak"}:
                paths.append(child)
    if sv_path is not None:
        if not sv_path.is_file():
            raise FileNotFoundError(f"SavedVariables not found: {sv_path}")
        if sv_path not in paths:
            paths.append(sv_path)
    if not paths:
        raise FileNotFoundError("no SavedVariables files to parse")
    return paths


def _local_parts(slot: int) -> tuple[int, int, int]:
    dt = datetime.fromtimestamp(slot)
    return dt.weekday(), dt.hour, dt.minute


def _heat_color(value: float, vmax: float, invert: bool = False) -> str:
    if vmax <= 0:
        return "#1b1d22"
    ratio = max(0.0, min(1.0, value / vmax))
    if invert:
        ratio = 1.0 - ratio
    # dark -> gold
    r = int(28 + ratio * 210)
    g = int(32 + ratio * 150)
    b = int(40 + (1.0 - ratio) * 20)
    return f"#{r:02x}{g:02x}{b:02x}"


def _price_color(value: float, vmin: float, vmax: float) -> str:
    if vmax <= vmin:
        return "#243044"
    ratio = (value - vmin) / (vmax - vmin)
    # low price = green buy window, high price = gold sell window
    r = int(40 + ratio * 200)
    g = int(160 - ratio * 70)
    b = int(70 + (1.0 - ratio) * 40)
    return f"#{r:02x}{g:02x}{b:02x}"


def _fmt_num(value) -> str:
    if value is None:
        return "-"
    if isinstance(value, float) and not value.is_integer():
        return f"{value:.1f}"
    return str(int(value))


def _avg(values: list[float]) -> float | None:
    if not values:
        return None
    return sum(values) / len(values)


def build_activity_grids(samples: dict[int, dict]) -> dict:
    hour_kinds = [[[] for _ in range(HOURS)] for _ in range(7)]
    hour_qty = [[[] for _ in range(HOURS)] for _ in range(7)]
    hour_below = [[[] for _ in range(HOURS)] for _ in range(7)]
    slot_kinds = [[[] for _ in range(SLOTS_PER_DAY)] for _ in range(7)]
    slot_qty = [[[] for _ in range(SLOTS_PER_DAY)] for _ in range(7)]
    slot_below = [[[] for _ in range(SLOTS_PER_DAY)] for _ in range(7)]
    for slot, frame in samples.items():
        weekday, hour, minute = _local_parts(slot)
        idx = hour * 4 + minute // 15
        kinds = float(_as_int(frame.get("kinds"), 0))
        qty = float(_as_int(frame.get("qty"), 0))
        below = float(_as_int(frame.get("belowVendor"), 0))
        hour_kinds[weekday][hour].append(kinds)
        hour_qty[weekday][hour].append(qty)
        hour_below[weekday][hour].append(below)
        slot_kinds[weekday][idx].append(kinds)
        slot_qty[weekday][idx].append(qty)
        slot_below[weekday][idx].append(below)
    return {
        "hour_kinds": hour_kinds,
        "hour_qty": hour_qty,
        "hour_below": hour_below,
        "slot_kinds": slot_kinds,
        "slot_qty": slot_qty,
        "slot_below": slot_below,
    }


def collect_watch_series(samples: dict[int, dict]) -> dict[int, dict[int, dict]]:
    series: dict[int, dict[int, dict]] = {}
    for slot, frame in samples.items():
        watch = _as_dict(frame.get("w"))
        for key, row in watch.items():
            item_id = _as_int(key, 0)
            if item_id <= 0 or not isinstance(row, dict):
                continue
            series.setdefault(item_id, {})[slot] = {
                "m": _as_int(row.get("m"), 0),
                "q": _as_int(row.get("q"), 0),
            }
    return series


def _hour_table(title: str, grid: list, unit: str) -> str:
    flat = [v for row in grid for cell in row for v in cell]
    vmax = max(flat) if flat else 0
    head = "".join(f"<th>{hour:02d}</th>" for hour in range(HOURS))
    rows = []
    for weekday, label in enumerate(WEEKDAYS):
        cells = []
        for hour in range(HOURS):
            avg = _avg(grid[weekday][hour])
            if avg is None:
                cells.append('<td class="empty"></td>')
            else:
                color = _heat_color(avg, vmax)
                cells.append(
                    f'<td style="background:{color}" title="{html.escape(label)} {hour:02d}:00 平均{html.escape(unit)} {_fmt_num(avg)}">{_fmt_num(round(avg))}</td>'
                )
        rows.append(f"<tr><th>{label}</th>{''.join(cells)}</tr>")
    return (
        f"<section><h2>{html.escape(title)}</h2>"
        f'<table class="heat hour"><thead><tr><th></th>{head}</tr></thead>'
        f"<tbody>{''.join(rows)}</tbody></table></section>"
    )


def _slot_label(idx: int) -> str:
    hour = idx // 4
    minute = (idx % 4) * 15
    return f"{hour:02d}:{minute:02d}"


def _slot_table(title: str, grid: list, unit: str) -> str:
    flat = [v for row in grid for cell in row for v in cell]
    vmax = max(flat) if flat else 0
    head = "".join(f"<th>{_slot_label(idx)}</th>" for idx in range(SLOTS_PER_DAY))
    rows = []
    for weekday, label in enumerate(WEEKDAYS):
        cells = []
        for idx in range(SLOTS_PER_DAY):
            avg = _avg(grid[weekday][idx])
            if avg is None:
                cells.append('<td class="empty"></td>')
            else:
                color = _heat_color(avg, vmax)
                cells.append(
                    f'<td style="background:{color}" title="{html.escape(label)} {_slot_label(idx)} 平均{html.escape(unit)} {_fmt_num(avg)}">{_fmt_num(round(avg))}</td>'
                )
        rows.append(f"<tr><th>{label}</th>{''.join(cells)}</tr>")
    return (
        f"<section><h2>{html.escape(title)}</h2>"
        f'<div class="scroll"><table class="heat slot"><thead><tr><th></th>{head}</tr></thead>'
        f"<tbody>{''.join(rows)}</tbody></table></div></section>"
    )


def _item_hour_grid(series: dict[int, dict], field: str) -> list:
    grid = [[[] for _ in range(HOURS)] for _ in range(7)]
    for slot, row in series.items():
        weekday, hour, _minute = _local_parts(slot)
        grid[weekday][hour].append(float(row.get(field) or 0))
    return grid


def _item_price_table(item_id: int, name: str, series: dict[int, dict]) -> str:
    grid = _item_hour_grid(series, "m")
    values = [v for row in grid for cell in row for v in cell if v > 0]
    vmin = min(values) if values else 0
    vmax = max(values) if values else 0
    buy_cut = vmin + (vmax - vmin) * 0.25 if values else 0
    sell_cut = vmax - (vmax - vmin) * 0.25 if values else 0
    head = "".join(f"<th>{hour:02d}</th>" for hour in range(HOURS))
    rows = []
    buy_windows = []
    sell_windows = []
    for weekday, label in enumerate(WEEKDAYS):
        cells = []
        for hour in range(HOURS):
            avg = _avg([v for v in grid[weekday][hour] if v > 0])
            if avg is None:
                cells.append('<td class="empty"></td>')
                continue
            klass = ""
            if values and avg <= buy_cut:
                klass = " buy"
                buy_windows.append(f"{label} {hour:02d}:00")
            elif values and avg >= sell_cut:
                klass = " sell"
                sell_windows.append(f"{label} {hour:02d}:00")
            color = _price_color(avg, vmin, vmax if vmax > vmin else vmin + 1)
            cells.append(
                f'<td class="{klass.strip()}" style="background:{color}" title="{html.escape(label)} {hour:02d}:00 最低单价 {_fmt_num(avg)}">{_fmt_num(round(avg))}</td>'
            )
        rows.append(f"<tr><th>{label}</th>{''.join(cells)}</tr>")
    buy_txt = "、".join(buy_windows[:8]) if buy_windows else "样本不足"
    sell_txt = "、".join(sell_windows[:8]) if sell_windows else "样本不足"
    title = f"{name} ({item_id}) 最低单价"
    return (
        f"<section class='item'><h3>{html.escape(title)}</h3>"
        f"<p class='hint'>低价买入窗口：{html.escape(buy_txt)}。高价卖出窗口：{html.escape(sell_txt)}。</p>"
        f'<table class="heat hour"><thead><tr><th></th>{head}</tr></thead>'
        f"<tbody>{''.join(rows)}</tbody></table></section>"
    )


def _item_qty_table(item_id: int, name: str, series: dict[int, dict]) -> str:
    grid = _item_hour_grid(series, "q")
    return _hour_table(f"{name} ({item_id}) 供应量", grid, "数量")


def render_html(samples: dict[int, dict], names: dict[int, str]) -> str:
    grids = build_activity_grids(samples)
    watch = collect_watch_series(samples)
    generated = datetime.now().strftime("%Y-%m-%d %H:%M")
    slot_count = len(samples)
    first = min(samples) if samples else 0
    last = max(samples) if samples else 0
    span = ""
    if samples:
        span = (
            datetime.fromtimestamp(first).strftime("%Y-%m-%d %H:%M")
            + " ~ "
            + datetime.fromtimestamp(last).strftime("%Y-%m-%d %H:%M")
        )
    item_sections = []
    for item_id in sorted(watch):
        name = names.get(item_id) or f"物品{item_id}"
        item_sections.append(_item_price_table(item_id, name, watch[item_id]))
        item_sections.append(_item_qty_table(item_id, name, watch[item_id]))
    if not item_sections:
        item_sections.append("<p>当前样本里没有观察名单物品。</p>")
    body = f"""
<h1>GoblinFlip 热力报告</h1>
<p class="meta">生成时间 {html.escape(generated)} · 样本 {slot_count} 帧 · {html.escape(span or "无样本")}</p>
<p class="hint">每个 15 分钟刻度最多 1 帧。绿色偏低价买入窗口，金色偏高价卖出窗口。全服活跃度越高颜色越亮。</p>
{_hour_table("全服在售种类（星期 x 小时）", grids["hour_kinds"], "种类")}
{_hour_table("全服挂单总量（星期 x 小时）", grids["hour_qty"], "总量")}
{_hour_table("低于卖店价的物品数（星期 x 小时）", grids["hour_below"], "件数")}
{_slot_table("全服在售种类（星期 x 15分钟）", grids["slot_kinds"], "种类")}
{_slot_table("全服挂单总量（星期 x 15分钟）", grids["slot_qty"], "总量")}
{_slot_table("低于卖店价的物品数（星期 x 15分钟）", grids["slot_below"], "件数")}
<h2>硬通货 / 观察名单</h2>
{''.join(item_sections)}
"""
    return f"""<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<title>GoblinFlip 热力报告</title>
<style>
body {{ font-family: "Microsoft YaHei", sans-serif; background:#111318; color:#eee; margin:24px; }}
h1,h2,h3 {{ color:#ffd100; }}
.meta,.hint {{ color:#c8c2b0; }}
table.heat {{ border-collapse: collapse; margin: 8px 0 24px; }}
table.heat th, table.heat td {{ border:1px solid #2a2d36; text-align:center; font-size:11px; }}
table.hour td, table.hour th {{ min-width:28px; height:22px; padding:2px; }}
table.slot td, table.slot th {{ min-width:18px; height:18px; padding:1px; font-size:9px; }}
td.empty {{ background:#1b1d22; }}
td.buy {{ outline:2px solid #55dd77; }}
td.sell {{ outline:2px solid #ffd100; }}
.scroll {{ overflow-x:auto; }}
section.item {{ margin-bottom: 18px; }}
</style>
</head>
<body>
{body}
</body>
</html>
"""


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="GoblinFlip heatmap HTML report")
    parser.add_argument("--sv", help="path to GoblinFlip.lua SavedVariables")
    parser.add_argument("--out", required=True, help="output HTML path")
    parser.add_argument("--archive-dir", help="directory of SavedVariables backups to merge")
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    sv_path = Path(args.sv) if args.sv else None
    archive_dir = Path(args.archive_dir) if args.archive_dir else None
    if sv_path is None and archive_dir is None:
        print("need --sv or --archive-dir", file=sys.stderr)
        return 2
    try:
        paths = discover_sv_paths(sv_path, archive_dir)
        samples, names = merge_databases(paths)
    except (OSError, LuaParseError, UnicodeDecodeError) as exc:
        print(str(exc), file=sys.stderr)
        return 1
    out_path = Path(args.out)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(render_html(samples, names), encoding="utf-8")
    print(f"wrote {out_path} ({len(samples)} slots)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
