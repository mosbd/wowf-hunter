import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from scripts.heatmap_report import (
    collect_samples,
    load_saved_variables,
    main,
    merge_databases,
    render_html,
)


SAMPLE_SV = """
GoblinFlipDB = {
["heatmapAuto"] = false,
["heatmapSamples"] = {
[1767225600] = {
["belowVendor"] = 4,
["kinds"] = 120,
["qty"] = 800,
["s"] = 1767225600,
["src"] = "manual",
["t"] = 1767225660,
["w"] = {
[2776] = {
["m"] = 900,
["q"] = 40,
},
},
},
[1767226500] = {
["belowVendor"] = 9,
["kinds"] = 150,
["qty"] = 980,
["s"] = 1767226500,
["src"] = "auto",
["t"] = 1767226560,
["w"] = {
[2776] = {
["m"] = 700,
["q"] = 55,
},
},
},
},
["lastSnapshot"] = {
[2776] = {
["name"] = "金矿石",
["minUnit"] = 700,
},
},
}
"""

ARCHIVE_SV = """
GoblinFlipDB = {
["heatmapSamples"] = {
[1767225600] = {
["belowVendor"] = 1,
["kinds"] = 10,
["qty"] = 20,
["s"] = 1767225600,
["src"] = "manual",
["t"] = 1767225601,
["w"] = {
[2776] = {
["m"] = 1200,
["q"] = 8,
},
},
},
[1767227400] = {
["belowVendor"] = 2,
["kinds"] = 80,
["qty"] = 300,
["s"] = 1767227400,
["src"] = "auto",
["t"] = 1767227460,
["w"] = {
[2776] = {
["m"] = 1500,
["q"] = 12,
},
},
},
},
["itemMeta"] = {
[2776] = {
["itemName"] = "金矿石",
},
},
}
"""


class HeatmapReportTests(unittest.TestCase):
    def test_parse_heatmap_samples_and_item_names(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "GoblinFlip.lua"
            path.write_text(SAMPLE_SV, encoding="utf-8")
            db = load_saved_variables(path)
            samples = collect_samples(db)
            self.assertEqual(sorted(samples), [1767225600, 1767226500])
            self.assertEqual(samples[1767225600]["kinds"], 120)
            self.assertEqual(samples[1767226500]["w"][2776]["m"], 700)
            html = render_html(samples, {2776: "金矿石"})
            self.assertIn("GoblinFlip 热力报告", html)
            self.assertIn("全服在售种类", html)
            self.assertIn("金矿石 (2776)", html)
            self.assertIn("低价买入窗口", html)
            self.assertIn("高价卖出窗口", html)
            self.assertIn("15分钟", html)

    def test_archive_dir_merges_newer_slot_and_cli_writes_html(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            sv = root / "GoblinFlip.lua"
            archive = root / "bak"
            archive.mkdir()
            sv.write_text(SAMPLE_SV, encoding="utf-8")
            (archive / "GoblinFlip.lua.bak").write_text(ARCHIVE_SV, encoding="utf-8")
            samples, names = merge_databases([archive / "GoblinFlip.lua.bak", sv])
            self.assertEqual(samples[1767225600]["kinds"], 120)
            self.assertIn(1767227400, samples)
            self.assertEqual(names[2776], "金矿石")
            out = root / "report.html"
            code = main(["--sv", str(sv), "--archive-dir", str(archive), "--out", str(out)])
            self.assertEqual(code, 0)
            text = out.read_text(encoding="utf-8")
            self.assertIn("样本 3 帧", text)
            self.assertIn("<!DOCTYPE html>", text)

    def test_cli_requires_input(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "out.html"
            code = main(["--out", str(out)])
            self.assertEqual(code, 2)
            self.assertFalse(out.exists())


if __name__ == "__main__":
    unittest.main()
