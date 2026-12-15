# Copilot Instructions

请以仓库根目录的 **`AGENTS.md`** 作为唯一架构入口与按需文档索引（`docs/*.md`），切勿跳过阅读对应的专题文档。
首次开发运行 `python -m pip install -r requirements-dev.txt`；每次完成代码或数据修改后，必须运行 `python scripts/validate.py` 并通过全部检查。
若修改了 `SuiteShell.lua`，先确认哪一份是权威源，再显式运行 `python scripts/validate.py --sync-from RareHunter` 或 `--sync-from HunterCoop`；隐式的 `--sync` 已移除。
