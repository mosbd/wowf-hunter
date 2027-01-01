# AGENTS.md — `wowf-hunter`

专为 **《魔兽世界：无限》(WoW: Forever · Build `1.60.1.71346` / `Interface: 16001`)** 同屋并排双猎人组队打造的零依赖插件仓库：双子套件 `RareHunter` + `HunterCoop`，外加独立拍卖行捡漏插件 `GoblinFlip`（**核心哲学：娱乐性第一，升级效率第二**）。

> **规范优先级**：本文件第 2 节的硬红线是全局强制规则的唯一权威定义，第 3 节是知识加载入口；`docs/` 与 `README.md` 只解释机制、方法和用户功能，不得另立冲突规范。如果发现不一致，以本文件第 2 节为准，并立即修复冲突文档。

## 1. 仓库结构与职责边界

```text
RareHunter/          野外稀有侦测、100码追踪软光标雷达、宠物体检、大地图标点与3D导航
  SuiteShell.lua     唯一宿主窗体 WowfHunterFrame（四页签顶栏、池化折叠树、共享设置、隔离调试台）
HunterCoop/          双人任务对齐、30大副本多层平面图与闭环路牌、双宠/假死战术坞、姓名板微标与分装比对
  SuiteShell.lua     与 RareHunter/SuiteShell.lua 字节级完全一致的幂等镜像（兼容字母序加载与独立运行）
  CoopData.lua       副本章节、地图切片ID、任务链、路牌步骤、寻宝点与“指哪讲哪”词库（顶部含 Schema 契约）
  CoopSync.lua       双机实时握手、任务/装备/宠血/假死/地图打点同步协议（顶部含分片与报文契约）
  QuestPrereqData.lua 任务前置提示表与 Questie 只读钩子（仅收录已核实任务链）
  QuestPanel.lua     独立【任务对齐】主页签（当前区域 / 全局对齐 / 可交任务 / 副本 / 全部）
  MainPanel.lua      【副本导游】主页签（按初/进/中阶可折叠导航 + 任务/跑图双子视图）
  RouteTracker.lua   屏幕侧边路牌 + WorldMapFrame 副本地图拼接画布与 Alt+左键双机打点
  TacticalHUD.lua    顶部通知卡、指哪讲哪双人对照卡、双猎战术坞与快捷键代理
GoblinFlip/          独立拍卖行捡漏：ReplicateItems 全服快照、30金本金套利与无污染侧栏
scripts/
  validate.py        强制静态门禁（GBK/真实 Lua 语法/版本与数据契约/镜像/隐私/文档治理）
  deploy.example.ps1 本地与双机 SSH 部署脱敏模板（实际 deploy.ps1 已由 .gitignore 忽略）
docs/                按需加载的专题知识库（见第 3 节路由表）
```

## 2. 全局硬性红线（任何会话均须遵守）

1. **校验门禁必跑**：首次运行 `python -m pip install -r requirements-dev.txt`；每次修改后必须运行 `python scripts/validate.py`，确保 **100% GBK 字符集**（防 `▯` 缺字框）、无 BOM，并通过真实 Lua 5.1 语法解析。CI 在 `main` 的 push 与所有 PR 上强制执行同一门禁。镜像同步必须显式指定权威源：`python scripts/validate.py --sync-from RareHunter` 或 `--sync-from HunterCoop`；已移除会静默覆盖的 `--sync`。
2. **`16001` 引擎禁区**：严禁使用客户端已禁用的 `COMBAT_LOG_EVENT_UNFILTERED`；外部单位/光环/Tooltip 返回值必须先经 `ns.IsSecret(val)` 判空；截取短角色名必须兼容空格后缀 `s:match("^([^-%s]+)")`。
3. **窗体与调试隔离**：一级顶栏仅放 `[野外稀有] · [任务对齐] · [副本导游] · [设置选项]` 四个主 Tab，禁放子模块私有控件；正式界面与常规设置页严禁出现任何模拟/测试/清缓存按钮（一律收敛在 `/wh debug` 后）。
4. **隐私安全**：严禁在任何受 Git 跟踪的文件中写入局域网 IP、SSH 私钥路径、系统用户名或战网账号目录。

## 3. 按需知识路由表（仅在涉及对应任务时加载）

* **策划功能 / 调整双人交互 / 编写提示文案** -> 阅读 `docs/product-vision.md`（同屋双猎分工画像、趣味优先准则、明确否决的反模式）
* **调用暴雪 API / 处理事件通信 / 修改 UI 框体** -> 阅读 `docs/engine-16001.md`（`16001` 混合引擎陷阱、`issecretvalue`、`NineSlice` 层级、安全按钮与 255 字节分片）
* **新增副本地图 / 校准标点 / 挖掘 `1.60.1` 数据** -> 阅读 `docs/datamining-and-maps.md`（无 `UiMap` 副本的 4x3 / 3x2 CASC 切片拼接与 `wago.tools` 查询接口）
* **规划下一阶段 / 扩充野外区域与猎人工具** -> 阅读 `docs/roadmap.md`（13–60 级 30 本已覆盖；后续看新野外图与宠物技能速查）
* **修改副本数据包或同步协议** -> 直接阅读 `HunterCoop/CoopData.lua` 与 `HunterCoop/CoopSync.lua` 文件顶部的内联契约注释。

知识文档的 owner、适用范围、核对日期、内容哈希、数据来源与复查期限登记在 `docs/knowledge-manifest.json`；校验脚本会拒绝缺失元数据、正文漂移、失效范围和超过 180 天未复核的文档。

## 4. 知识维护与防腐败要求（强制 Definition of Done）

**维护仓库知识体系与编写业务代码同等重要；未同步更新对应知识层的修改视为任务未完成：**

1. **严格分层归位（禁止跨层堆砌）**：
   * 可静态判定的规则 -> **优先写入 `scripts/validate.py`** 转化为自动拦截；
   * 数据表结构与协议报文约定 -> **维护在对应 `.lua` 文件顶部契约注释**；
   * 机制踩坑、挖掘方法、产品取舍与待办规划 -> **归入对应 `docs/*.md` 专题文档**；
   * `AGENTS.md` **严格保持精简（`<= 95` 行，由 `validate.py` 强制检查）**，严禁把专题细节直接堆回本文件。
2. **随改随更与清理僵尸知识**：
   * 新增、改名或删除 `docs/**/*.md` 时，必须同步本文件路由表与 `docs/knowledge-manifest.json`；修改某文档负责的范围或复核其内容后，更新对应 `last_verified` 与 `content_sha256`（严禁产生未索引、无元数据、正文漂移或过期的孤儿文档）；
   * 交付路线图功能时同步更新 `docs/roadmap.md` 与 `README.md`；
   * 发现新的 `16001` 引擎怪癖或与用户确认新的设计边界时，当场沉淀至 `docs/engine-16001.md` 或 `docs/product-vision.md`；废弃旧实现时同步删除过时说明。
