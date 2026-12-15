# 《魔兽世界：无限》(1.60.1) 客户端引擎与 UI 避坑手册 (`docs/engine-16001.md`)

> 适用场景：编写事件监听、调用暴雪 API、修改窗体布局/模板或排查客户端报错时阅读。
> 本文解释机制、实测现象与实现方法，不另行定义全局规范；强制红线以 `AGENTS.md` 第 2 节为唯一来源。

## 1. 混合引擎身份特征

* **客户端信息**：Flavor `wowf`，Build `1.60.1.71346`，`.toc` 版本 `## Interface: 16001`，`WOW_PROJECT_CAMELOT = 18`。
* **API 选型**：游戏内容虽为 60 级经典旧世 + 原创扩展，但 Lua UI 引擎是**现代 12.x 主线客户端架构**。
  * 必须使用现代命名空间 API：`C_Map`、`UiMapPoint`、`C_SuperTrack`、`C_TooltipInfo`、`TooltipDataProcessor`、`C_NamePlate`、`C_UnitAuras`、`C_QuestLog`、`C_Container`、`NineSliceUtil`、`MinimalSliderWithSteppersTemplate`、`SearchBoxTemplate`。
  * 切勿使用已被移除的旧版 1.15 全局函数（如 `GetQuestLogTitle`、旧式 `GameTooltip:HookScript("OnTooltipSetItem")`）。

## 2. 运行时禁区与防崩规范

1. **`COMBAT_LOG_EVENT_UNFILTERED` 已被引擎禁用**
   * 注册或依赖 `CLEU` 无效甚至报错（`scripts/validate.py` 已设为红线拦截）。
   * 替代方案：使用 `UNIT_SPELLCAST_START` / `UNIT_SPELLCAST_SUCCEEDED`（`"player"`、`"pet"`、`"target"`、`"nameplate*"`）、`UNIT_HEALTH`、`UNIT_PET`、`UNIT_AURA`、`ENCOUNTER_START` / `ENCOUNTER_END`、`START_LOOT_ROLL`、`QUEST_ACCEPTED`、`QUEST_LOG_UPDATE`。
2. **`issecretvalue` 秘密值（Secret Value）防污染**
   * 12.x 引擎在战斗中或受保护场景下，`UnitName`、`UnitHealth`、`C_UnitAuras`、`C_TooltipInfo` 的部分返回值可能是“秘密值”（Secret Value）。对秘密值做 `==`、`..`、模式匹配或用作 table key 会当场抛 Lua 错误。
   * 所有外部输入必须先走 `ns.IsSecret(val)`（内部通过 `pcall(_G.issecretvalue, val)` 安全判定）。
3. **国服字体严格 GBK 字符集限制（防 `▯` 空白方框）**
   * 客户端中文字体缺失所有 Emoji 以及 `⇄` (`U+21C4`)、`▶` (`U+25B6`)、`•` 等非 GBK 符号，渲染出来全是空白框 `▯`。
   * 所有代码与配置必须为 **UTF-8 无 BOM**，且所有字符必须属于 `GBK` 编码可表示子集；图标统一采用暴雪内置贴图内联语法 `|TInterface\...\IconName:15:15:0:0|t`。
4. **角色名“空格分隔服务器后缀”**
   * 除 `"名字-服务器"` 外，`16001` 的 `UnitName` 与 `CHAT_MSG_ADDON` 发送者常返回 `"名字 服务器"`（中间为空格）。提取短名字必须用 `s:match("^([^-%s]+)")`。
5. **首帧 `"未知目标"` (`UNKNOWNOBJECT`) 竞态**
   * 单位刚刷出或小地图软光标首帧探测常拿到 `"未知目标"`。严禁将其缓存入 `learnedRares` 或同步给队友；需用 `ns.IsUnknownName(name)` 拦截并延迟 `0.25s` 重试或回退查询 `MOB_DB[npcID]`。
6. **插件通信 255 字节硬上限**
   * `C_ChatInfo.SendAddonMessage` 单包超过 255 字节会被客户端静默丢弃。任何长度可变列表（如 `QSYNC` 任务摘要、`QLOG_ADD` 任务日志同步）的分片正文（PAYLOAD）必须控制在 `<= 200` 字节；协议头另计，完整帧仍不得超过 255 字节。现代 12.x API 返回数值 `Enum.SendAddonMessageResult`（`Success = 0`），不是布尔值；`HunterCoop`/`RareHunter` 的成功判定会与该枚举比较并兼容旧版布尔/nil 返回。`SendMsg`/`SendPacket` 会拒发超限完整帧并返回 `false`；`CoopSync` 的变长字段由 `FitValue` 按 UTF-8 字节边界截断，调用方不得再假定发送一定成功。

## 3. UI 布局与模板实测经验

1. **`NineSlicePanelTemplate` 遮挡标题**：`CreateFrame("Frame", nil, parent, "NineSlicePanelTemplate")` 的渲染层级高于 `parent` 自身的 `OVERLAY` 层；窗口顶部标题 `FontString` 必须挂载在 `nineSlice` 上。
2. **避免使用 `UIPanelScrollFrameTemplate`**：在 `16001` 中滚动区域与滚动条轨道存在错位，统一使用虚拟滚动行池（`rowPool`）+ `minimal-scrollbar-small-*` 细滚动条。
3. **安全动作按钮脱战延迟更新**：`RareHunter` 索敌横幅采用普通 `Frame` 视觉层 + `SecureActionButtonTemplate` 点击层分离设计；`InCombatLockdown()` 为真时严禁调用 `SetAttribute`、`Show/Hide` 或 `SetPoint`，挂起至 `PLAYER_REGEN_ENABLED` 执行。
4. **左栏防碰撞锚点**：列表行或左侧导航项同时包含左文字与右计数角标时，左文字必须同时设置 `SetPoint("LEFT", ...)`、`SetPoint("RIGHT", badge, "LEFT", -6, 0)` 与 `SetWordWrap(false)`，物理杜绝文字长短变化引起重叠。
5. **无依赖双插件加载序**：客户端按目录字母序加载插件（`HunterCoop` 先于 `RareHunter`），且玩家可能单独启用其一。因此 `SuiteShell.lua` 在两个目录各保留一份完全相同的幂等副本（通过 `_shellVer` 保证全局只初始化一次）；确认权威源后，用 `python scripts/validate.py --sync-from RareHunter` 或 `--sync-from HunterCoop` 显式同步，不再提供隐式覆盖开关。
