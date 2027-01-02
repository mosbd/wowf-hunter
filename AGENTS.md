# AGENTS.md — `wowf-hunter`

专为 **《魔兽世界：无限》(WoW: Forever · Build `1.60.1.71346` / `Interface: 16001`)** 同屋并排双猎人打造的零依赖插件仓库：`RareHunter` + `HunterCoop`，外加独立拍卖行 `GoblinFlip`。**核心哲学：娱乐性第一，升级效率第二。**

> **规范优先级**：第 2 节硬红线是唯一权威；第 3 节是知识入口。`docs/` 与 `README.md` 只解释机制与功能。冲突时以第 2 节为准并立即修复文档。

## 1. 仓库结构与职责边界

```text
RareHunter/           野外稀有侦测、100码雷达、宠物体检、大地图标点与3D导航
  SuiteShell.lua      唯一宿主窗体 WowfHunterFrame（四页签、池化折叠树、共享设置、隔离调试台）
HunterCoop/           双人任务对齐、30本多层平面图与路牌、双宠/假死战术坞、姓名板微标与分装比对
  SuiteShell.lua      与 RareHunter/SuiteShell.lua 字节级镜像（字母序加载与独立运行）
  CoopData.lua        副本/任务/路牌/词库（顶部 Schema 契约）
  CoopSync.lua        双机同步协议（顶部分片与报文契约）
  QuestPrereqData.lua 已核实任务前置与 Questie 只读钩子
  QuestPanel.lua      【任务对齐】主页签（当前区域 / 全局对齐 / 可交任务 / 副本 / 全部）
  MainPanel.lua       【副本导游】主页签（初/进/中阶导航 + 任务/跑图双子视图）
  RouteTracker.lua    侧边路牌 + 副本地图拼接与 Alt+左键打点
  TacticalHUD.lua     通知卡、指哪讲哪、战术坞与快捷键代理
GoblinFlip/           独立拍卖行捡漏：硬通货精扫、全服实时扫描、30金套利、无污染侧栏
scripts/validate.py   静态门禁（GBK / Lua 5.1 / 契约 / 镜像 / 隐私 / 文档治理）
scripts/deploy.example.ps1  本地与双机部署脱敏模板（实际 deploy.ps1 已被 gitignore）
docs/                 按需专题知识库（见第 3 节）
```

## 2. 全局硬性红线（任何会话均须遵守）

1. **校验与单测必跑**：首次 `python -m pip install -r requirements-dev.txt`。每次修改后必须通过 `python scripts/validate.py` **且** `python -m unittest discover -s tests -v`（覆盖 UI 渲染、事件流、限流与边界，再部署）。`validate.py` 保证 100% GBK、无 BOM、真实 Lua 5.1。镜像同步必须 `--sync-from RareHunter` 或 `--sync-from HunterCoop`；`--sync` 已移除。CI 在 `main` push 与全部 PR 上跑同一门禁。
2. **`1.60.1` API 先核验再编码**：使用不熟悉的暴雪 API、事件或返回签名前，对照 `docs/engine-16001.md` 的权威入口（`Gethe/wow-ui-source` `forever`、`wuxianwow.com/api`、Warcraft Wiki `1.60.1`），禁止凭 1.12/Classic/Retail 记忆猜测。
3. **`16001` 引擎禁区**：禁用 `COMBAT_LOG_EVENT_UNFILTERED`；外部单位/光环/Tooltip 返回值先经 `ns.IsSecret(val)`；短角色名兼容空格后缀 `s:match("^([^-%s]+)")`。
4. **窗体与调试隔离**：顶栏仅 `[野外稀有] · [任务对齐] · [副本导游] · [设置选项]`；正式界面与设置页禁止模拟/测试/清缓存按钮（一律 `/wh debug`）。
5. **隐私安全**：Git 跟踪文件禁止局域网 IP、SSH 私钥路径、系统用户名、战网账号目录。

## 3. 按需知识路由表（仅在涉及对应任务时加载）

* **策划 / 双人交互 / 提示文案** -> `docs/product-vision.md`（同屋双猎分工、趣味优先、否决的反模式）
* **暴雪 API / 事件 / UI 框体** -> `docs/engine-16001.md`（权威 API 入口、秘密值、拍卖行、地图污染）
* **拍卖行扫描 / 套利** -> `docs/engine-16001.md` 拍卖行节 + `GoblinFlip/*.lua` 顶部契约
* **副本地图 / 标点 / `1.60.1` 数据挖掘** -> `docs/datamining-and-maps.md`（4x3 / 3x2 切片与 `wago.tools`）
* **下一阶段 / 新野外图与猎人工具** -> `docs/roadmap.md`（30 本已覆盖；后续看新野外图与宠物技能速查）
* **副本数据包或同步协议** -> `HunterCoop/CoopData.lua` 与 `HunterCoop/CoopSync.lua` 顶部契约

文档元数据在 `docs/knowledge-manifest.json`；校验拒绝缺元数据、正文漂移、失效范围与超过 180 天未复核。

## 4. 知识维护（Definition of Done）

1. **分层**：可静态判定规则写入 `scripts/validate.py`；数据/协议约定写 `.lua` 顶部契约；机制、挖掘、产品取舍与待办写入对应 `docs/*.md`。`AGENTS.md` 保持 `<= 95` 行，禁止把专题细节堆回本文件。
2. **随改随更**：增删改 `docs/**/*.md` 时同步本路由表与 manifest 的 `last_verified` / `content_sha256`。交付路线图功能时更新 `docs/roadmap.md` 与 `README.md`。新的 `16001` 怪癖或设计边界写入 `docs/engine-16001.md` 或 `docs/product-vision.md`；废弃实现时删除过时说明。
