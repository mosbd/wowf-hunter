import unittest
from pathlib import Path

from lupa import LuaRuntime

REPO_ROOT = Path(__file__).resolve().parents[1]


GOBLIN_STUBS = r"""
GoblinFlipDB = {}
SlashCmdList = {}
issecretvalue = function(value)
    return type(value) == "table" and value.__gf_secret == true
end
wipe = function(t) for k in pairs(t) do t[k] = nil end end
strtrim = function(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
time = function() return now_ts or 1000 end
GetTime = function() return 10 end
now_ts = 1000

created_frames = {}
CreateFrame = function()
    local f = { events = {}, scripts = {} }
    function f:RegisterEvent(event) self.events[event] = true end
    function f:SetScript(kind, fn) self.scripts[kind] = fn end
    function f:Hide() end
    function f:Show() end
    function f:IsShown() return false end
    created_frames[#created_frames + 1] = f
    return f
end

timers = {}
timer_delays = {}
C_Timer = {
    After = function(delay, fn)
        timer_delays[#timer_delays + 1] = delay
        timers[#timers + 1] = fn
    end,
}
function flush_timers(limit)
    limit = limit or 50
    local n = 0
    while #timers > 0 and n < limit do
        local pending = timers
        timers = {}
        for i = 1, #pending do
            pending[i]()
        end
        n = n + 1
    end
end
function flush_one_timer_wave()
    local pending = timers
    timers = {}
    for i = 1, #pending do
        pending[i]()
    end
end

item_db = {}
function register_item(id, name, quality, sell, classID, subClassID, itemLevel, maxStack, bindType)
    local stack = maxStack
    if stack == nil then
        if classID == 2 or classID == 4 or classID == 9 then
            stack = 1
        else
            stack = 20
        end
    end
    item_db[id] = {
        name = name,
        quality = quality,
        sell = sell,
        classID = classID,
        subClassID = subClassID,
        itemLevel = itemLevel or 1,
        maxStack = stack,
        bindType = bindType or 0,
    }
end
getiteminfo_calls = 0
GetItemInfo = function(id)
    getiteminfo_calls = (getiteminfo_calls or 0) + 1
    local it = item_db[id]
    if not it then
        return nil
    end
    return it.name, "item:" .. id, it.quality, it.itemLevel or 1, 1, "x", "y", it.maxStack or 20, "", 1, it.sell, it.classID, it.subClassID, it.bindType or 0
end
C_Item = {
    GetItemInfo = GetItemInfo,
    RequestLoadItemDataByID = function() end,
}

replicate_items = {}
commodity_results = {}
item_results = {}
search_queries = {}
printed = {}
DEFAULT_CHAT_FRAME = {
    AddMessage = function(_, msg)
        printed[#printed + 1] = msg
    end,
}
C_AuctionHouse = {
    ReplicateItems = function()
        replicate_called = (replicate_called or 0) + 1
    end,
    GetNumReplicateItems = function()
        return #replicate_items
    end,
    GetReplicateItemInfo = function(i)
        local row = replicate_items[i + 1]
        if not row then
            return nil
        end
        return row.name, row.texture, row.count, row.quality, true, 1, nil,
            row.minBid or 0, 0, row.buyout, 0, nil, nil, nil, nil, row.saleStatus or 0, row.itemID, true
    end,
    MakeItemKey = function(itemID)
        return { itemID = itemID, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }
    end,
    SendSearchQuery = function(itemKey, sorts, separate)
        search_queries[#search_queries + 1] = itemKey.itemID
    end,
    IsThrottledMessageSystemReady = function()
        return throttle_ready ~= false
    end,
    GetNumCommoditySearchResults = function(itemID)
        local rows = commodity_results[itemID]
        if not rows then
            return 0
        end
        return #rows
    end,
    GetCommoditySearchResultInfo = function(itemID, i)
        local rows = commodity_results[itemID]
        if not rows then
            return nil
        end
        return rows[i]
    end,
    GetNumItemSearchResults = function(itemKey)
        local rows = item_results[itemKey.itemID]
        if not rows then
            return 0
        end
        return #rows
    end,
    GetItemSearchResultInfo = function(itemKey, i)
        local rows = item_results[itemKey.itemID]
        if not rows then
            return nil
        end
        return rows[i]
    end,
    PlaceBid = function(auctionID, buyoutAmount)
        place_bid_calls = place_bid_calls or {}
        place_bid_calls[#place_bid_calls + 1] = {
            auctionID = auctionID,
            buyoutAmount = buyoutAmount,
        }
    end,
}

player_money = 10000000
GetMoney = function()
    return player_money
end
place_bid_calls = {}

AuctionHouseFrame = {
    shown = true,
    IsShown = function(self) return self.shown end,
    HookScript = function() end,
}
"""


FLIP_PANEL_STUBS = r"""
local function new_region()
    local region = { shown = true, text = "", points = {} }
    function region:SetAllPoints() end
    function region:SetColorTexture() end
    function region:SetPoint(point, rel, relPoint, x, y)
        self.points[#self.points + 1] = { point, rel, relPoint, x or 0, y or 0 }
    end
    function region:SetFont() end
    function region:GetFont() return "Fonts\\FRIZQT__.TTF", 12, "" end
    function region:SetShadowColor() end
    function region:SetShadowOffset() end
    function region:SetText(value) self.text = value or "" end
    function region:GetText() return self.text end
    function region:SetJustifyH(value) self.justifyH = value end
    function region:SetWordWrap(value) self.wordWrap = value and true or false end
    function region:Show() self.shown = true end
    function region:Hide() self.shown = false end
    function region:IsShown() return self.shown end
    return region
end

created_frames = created_frames or {}
CreateFrame = function(kind, name, parent)
    local frame = {
        events = {},
        scripts = {},
        shown = true,
        kind = kind,
        name = name,
        parent = parent,
    }
    function frame:RegisterEvent(event) self.events[event] = true end
    function frame:SetScript(script_kind, fn) self.scripts[script_kind] = fn end
    function frame:HookScript(script_kind, fn)
        self.hooks = self.hooks or {}
        self.hooks[script_kind] = fn
    end
    function frame:Hide() self.shown = false end
    function frame:Show() self.shown = true end
    function frame:IsShown() return self.shown end
    function frame:SetSize(w, h)
        self.width = w
        self.height = h
    end
    function frame:SetHeight(h) self.height = h end
    function frame:SetPoint(point, rel, relPoint, x, y)
        self.points = self.points or {}
        self.points[#self.points + 1] = { point, rel, relPoint, x or 0, y or 0 }
    end
    function frame:ClearAllPoints() end
    function frame:SetFrameStrata() end
    function frame:SetClampedToScreen() end
    function frame:EnableMouse() end
    function frame:SetMovable() end
    function frame:RegisterForDrag() end
    function frame:RegisterForClicks() end
    function frame:EnableMouseWheel() end
    function frame:Enable() self.enabled = true end
    function frame:Disable() self.enabled = false end
    function frame:IsEnabled()
        if self.enabled == nil then
            return true
        end
        return self.enabled
    end
    function frame:SetEnabled(flag) self.enabled = flag and true or false end
    function frame:StartMoving() end
    function frame:StopMovingOrSizing() end
    function frame:GetPoint() return "CENTER", UIParent, "CENTER", 0, 0 end
    function frame:GetLeft() return 100 end
    function frame:GetRight() return 432 end
    function frame:GetWidth() return 1920 end
    function frame:CreateTexture() return new_region() end
    function frame:CreateFontString() return new_region() end
    function frame:SetFont() end
    function frame:SetAutoFocus() end
    function frame:SetTextInsets() end
    function frame:SetMaxLetters() end
    function frame:SetJustifyH() end
    function frame:SetText(value) self.text = value or "" end
    function frame:GetText() return self.text or "" end
    function frame:HasFocus() return self.focused == true end
    function frame:SetFocus() self.focused = true end
    function frame:ClearFocus()
        local had_focus = self.focused == true
        self.focused = false
        if had_focus and self.scripts and self.scripts["OnEditFocusLost"] then
            self.scripts["OnEditFocusLost"](self)
        end
    end
    created_frames[#created_frames + 1] = frame
    if name then
        _G[name] = frame
    end
    return frame
end

UIParent = CreateFrame("Frame", "UIParent")
GameTooltip = {
    SetOwner = function() end,
    SetItemByID = function() end,
    SetText = function() end,
    AddLine = function() end,
    Show = function() end,
    Hide = function() end,
}
"""


def _load_goblin():
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(GOBLIN_STUBS)
    lua.execute("ns = {}")
    loader = lua.eval("function(path, ns) assert(loadfile(path))(nil, ns) end")
    for name in ("Core.lua", "Watchlist.lua", "Disenchant.lua", "Arbitrage.lua", "Scanner.lua", "WatchlistScanner.lua", "VendorSeller.lua", "SafeBuy.lua"):
        loader(str(REPO_ROOT / "GoblinFlip" / name), lua.globals().ns)
    lua.execute(
        """
        GoblinFlipDB = GoblinFlipDB or {}
        ns.db = GoblinFlipDB
        ns.SanitizeDB(ns.db)
        ns.db.capitalCopper = 300000
        ns.db.maxSingleRatio = 0.30
        ns.db.minProfitCopper = 1000
        ns.db.minProfit = 100
        ns.db.minUnitProfit = 0
        ns.db.minRoiPct = 20
        ns.db.minListings = 3
        ns.db.ahCutRate = 0.05
        ns.db.priceHistory = ns.db.priceHistory or {}
        ns.db.history = ns.db.history or {}
        ns.db.lastSnapshot = ns.db.lastSnapshot or {}
        ns.db.itemMeta = ns.db.itemMeta or {}
        ns.db.watchlistExtra = ns.db.watchlistExtra or {}
        ns.db.watchlistHidden = ns.db.watchlistHidden or {}
        ns.db.nonVendorItems = ns.db.nonVendorItems or {}
        ns.db.heatmapSamples = ns.db.heatmapSamples or {}
        ns.db.heatmapAuto = ns.db.heatmapAuto == true
        ns.db.vendorQueue = ns.db.vendorQueue or {}
        ns.db.lastScanAt = 0
        ns.lastUserActionAt = 0
        """
    )
    return lua, lua.globals().ns


def _load_goblin_with_panel():
    lua, ns = _load_goblin()
    lua.execute(FLIP_PANEL_STUBS)
    loader = lua.eval("function(path, ns) assert(loadfile(path))(nil, ns) end")
    loader(str(REPO_ROOT / "GoblinFlip" / "FlipPanel.lua"), ns)
    return lua, ns


def _settings(lua):
    return lua.globals().ns.BuildArbitrageSettings(lua.globals().ns.db)


def _tiers(lua, pairs):
    return lua.table_from([lua.table_from({"price": price, "qty": qty}) for price, qty in pairs])


def _agg(lua, **kwargs):
    tiers = kwargs.pop("tiers")
    payload = {
        "itemID": kwargs.get("itemID", 1),
        "name": kwargs.get("name", "测试物品"),
        "quality": kwargs.get("quality", 1),
        "vendorSellPrice": kwargs.get("vendorSellPrice", 0),
        "listingCount": kwargs.get("listingCount", len(tiers)),
        "totalQty": kwargs.get("totalQty", sum(qty for _, qty in tiers)),
        "classID": kwargs.get("classID", 7),
        "itemLevel": kwargs.get("itemLevel", 1),
        "maxStack": kwargs.get("maxStack"),
        "bindType": kwargs.get("bindType"),
        "hasRandomSuffix": kwargs.get("hasRandomSuffix", False),
        "minUnit": tiers[0][0],
        "minUnitBuyout": tiers[0][0],
        "secondUnitBuyout": tiers[1][0] if len(tiers) > 1 else None,
        "medianUnit": kwargs.get("medianUnit", tiers[0][0]),
        "tiers": _tiers(lua, tiers),
        "source": kwargs.get("source"),
    }
    return lua.table_from(payload)


class GoblinFlipScannerPricingTests(unittest.TestCase):
    def test_gold_ore_total_buyout_divides_to_unit_price(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            register_item(2772, "金矿石", 1, 250, 7, 7)
            replicate_items = {
                { name = "金矿石", count = 3, quality = 1, buyout = 2697, itemID = 2772 },
            }
            """
        )
        listing = ns.ReadReplicateItem(0)
        self.assertIsNotNone(listing)
        self.assertEqual(int(listing.buyoutPrice), 2697)
        self.assertEqual(int(listing.count), 3)
        self.assertEqual(int(listing.unitBuyout), 899)

    def test_lookup_item_meta_captures_item_level(self):
        lua, ns = _load_goblin()
        lua.execute('register_item(7935, "精制秘银胸甲", 2, 800, 4, 1, 48)')
        meta, pending = ns.LookupItemMeta(7935)
        self.assertFalse(bool(pending))
        self.assertIsNotNone(meta)
        self.assertEqual(int(meta.itemLevel), 48)
        self.assertEqual(int(meta.classID), 4)
        self.assertEqual(int(meta.itemQuality), 2)
        self.assertEqual(int(meta.maxStack), 1)

    def test_lookup_item_meta_captures_stackable_max_stack(self):
        lua, ns = _load_goblin()
        lua.execute('register_item(2772, "金矿石", 1, 250, 7, 7, 1, 20)')
        meta, pending = ns.LookupItemMeta(2772)
        self.assertFalse(bool(pending))
        self.assertEqual(int(meta.maxStack), 20)
        self.assertFalse(bool(ns.IsNonStackable(meta)))

    def test_pattern_vestments_item_search_keeps_single_buyout(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            register_item(14512, "图样：信念外衣", 4, 15000, 9, 2, 62)
            commodity_results[14512] = {}
            item_results[14512] = {
                { buyoutAmount = 30016, quantity = 8, itemKey = { itemID = 14512, itemSuffix = 0 } },
            }
            """
        )
        bucket = ns.ReadItemSearchAggregate(14512)
        self.assertIsNotNone(bucket)
        self.assertEqual(int(bucket.minUnit), 30016)
        self.assertNotEqual(int(bucket.minUnit), 3752)
        self.assertEqual(int(bucket.tiers[1].price), 30016)
        self.assertEqual(int(bucket.tiers[1].qty), 8)
        self.assertEqual(int(bucket.totalQty), 8)
        settings = _settings(lua)
        self.assertIsNone(ns.EvaluateVendorSweep(bucket, settings))

    def test_bid_only_entries_are_skipped(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            register_item(2772, "金矿石", 1, 250, 7, 7)
            replicate_items = {
                { name = "金矿石", count = 3, quality = 1, buyout = 0, minBid = 1800, itemID = 2772 },
                { name = "金矿石", count = 3, quality = 1, buyout = 2697, minBid = 1800, itemID = 2772 },
            }
            """
        )
        self.assertIsNone(ns.ReadReplicateItem(0))
        listing = ns.ReadReplicateItem(1)
        self.assertIsNotNone(listing)
        self.assertEqual(int(listing.unitBuyout), 899)

    def test_price_tiers_are_aggregated_by_integer_unit(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            register_item(2772, "金矿石", 1, 50, 7, 7)
            replicate_items = {
                { name = "金矿石", count = 3, quality = 1, buyout = 2697, itemID = 2772 },
                { name = "金矿石", count = 2, quality = 1, buyout = 1798, itemID = 2772 },
                { name = "金矿石", count = 5, quality = 1, buyout = 6000, itemID = 2772 },
            }
            """
        )
        ns.BeginAggregation()
        for i in range(3):
            listing = ns.ReadReplicateItem(i)
            self.assertIsNotNone(listing)
            ns.IngestListing(listing)
        bucket = ns.FinalizeAggregates()[2772]
        self.assertEqual(int(bucket.listingCount), 3)
        self.assertEqual(int(bucket.totalQty), 10)
        self.assertEqual(int(bucket.minUnit), 899)
        self.assertEqual(int(bucket.tiers[1].price), 899)
        self.assertEqual(int(bucket.tiers[1].qty), 5)
        self.assertEqual(int(bucket.tiers[2].price), 1200)
        self.assertEqual(int(bucket.tiers[2].qty), 5)
        self.assertGreater(int(bucket.medianUnit), 0)


class GoblinFlipVendorTests(unittest.TestCase):
    def test_vendor_sweep_caps_unstacked_qty_to_max_single_buy(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        self.assertEqual(int(settings.maxSingleBuy), 90000)
        item_agg = _agg(
            lua,
            itemID=2589,
            name="亚麻布",
            vendorSellPrice=50,
            listingCount=1,
            totalQty=10000,
            quality=1,
            tiers=[(40, 10000)],
        )
        deal = ns.EvaluateVendorSweep(item_agg, settings)
        self.assertIsNotNone(deal)
        self.assertEqual(deal.kind, "VENDOR")
        self.assertEqual(int(deal.buyQty), 2250)
        self.assertEqual(int(deal.totalCost), 90000)
        self.assertEqual(int(deal.netProfit), 50 * 2250 - 90000)
        self.assertEqual(int(deal.ahCutRate), 0)

    def test_vendor_sweep_walks_below_vendor_tiers(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        item_agg = _agg(
            lua,
            vendorSellPrice=100,
            listingCount=3,
            totalQty=18,
            tiers=[(40, 10), (80, 5), (120, 3)],
        )
        deal = ns.EvaluateVendorSweep(item_agg, settings)
        self.assertIsNotNone(deal)
        self.assertEqual(int(deal.buyQty), 15)
        self.assertEqual(int(deal.totalCost), 10 * 40 + 5 * 80)
        self.assertEqual(int(deal.netProfit), 100 * 15 - 800)

    def test_vendor_requires_one_silver_profit(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        item_agg = _agg(lua, vendorSellPrice=50, listingCount=1, totalQty=1, tiers=[(49, 1)])
        self.assertIsNone(ns.EvaluateVendorSweep(item_agg, settings))


class GoblinFlipGapTests(unittest.TestCase):
    def test_thin_wall_triggers_on_affordable_tier1_and_25pct_jump(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        item_agg = _agg(
            lua,
            itemID=2772,
            name="金矿石",
            listingCount=4,
            totalQty=12,
            medianUnit=1800,
            tiers=[(1000, 8), (1800, 4)],
        )
        deal = ns.EvaluateGapDeal(item_agg, None, settings)
        self.assertIsNotNone(deal)
        self.assertEqual(deal.kind, "GAP")
        self.assertEqual(int(deal.buyQty), 8)
        self.assertEqual(int(deal.totalCost), 8000)
        self.assertEqual(int(deal.nextWallPrice), 1800)
        raw_sell = min(1800, int(1800 * 1.35))
        sell_price = max(1, raw_sell - 1)
        net_per = int(sell_price * 0.95) - 1000
        self.assertEqual(int(deal.sellPrice), sell_price)
        self.assertEqual(int(deal.netProfit), net_per * 8)
        self.assertGreaterEqual(float(deal.margin), 0.25)

    def test_thick_tier1_over_max_single_buy_is_rejected(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        item_agg = _agg(
            lua,
            listingCount=4,
            totalQty=200,
            medianUnit=2000,
            tiers=[(1000, 100), (2000, 100)],
        )
        self.assertGreater(1000 * 100, 90000)
        self.assertIsNone(ns.EvaluateGapDeal(item_agg, None, settings))

    def test_absurd_tier2_outlier_is_capped_by_median(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        item_agg = _agg(
            lua,
            listingCount=4,
            totalQty=11,
            medianUnit=1000,
            tiers=[(1000, 10), (5000, 1)],
        )
        deal = ns.EvaluateGapDeal(item_agg, None, settings)
        capped_raw = min(5000, int(1000 * 1.35))
        self.assertEqual(capped_raw, 1350)
        self.assertIsNotNone(deal)
        self.assertLessEqual(int(deal.rawSell), 1350)
        self.assertLess(int(deal.sellPrice), 5000)
        self.assertEqual(int(deal.nextWallPrice), 5000)
        bait = _agg(
            lua,
            listingCount=4,
            totalQty=11,
            medianUnit=1000,
            tiers=[(1000, 10), (50000, 1)],
        )
        self.assertIsNone(ns.EvaluateGapDeal(bait, None, settings))

    def test_one_off_dead_junk_is_excluded(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        item_agg = _agg(
            lua,
            listingCount=1,
            totalQty=1,
            medianUnit=5000,
            tiers=[(1000, 1), (5000, 1)],
        )
        # listingCount 1 and totalQty 2 after two tiers? keep totalQty 2 / listingCount 1
        item_agg.totalQty = 2
        item_agg.listingCount = 1
        self.assertIsNone(ns.EvaluateGapDeal(item_agg, None, settings))


class GoblinFlipSnipeTests(unittest.TestCase):
    def test_deep_mispricing_requires_65pct_ref_and_30pct_roi(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        item_agg = _agg(
            lua,
            itemID=4306,
            name="图样",
            quality=2,
            listingCount=2,
            totalQty=2,
            medianUnit=10000,
            classID=9,
            tiers=[(4000, 1), (9000, 1)],
        )
        history = lua.table_from({"seenScans": 3, "medianUnit": 10000})
        deal = ns.EvaluateSnipeDeal(item_agg, history, settings)
        self.assertIsNotNone(deal)
        self.assertEqual(deal.kind, "SNIPE")
        self.assertEqual(int(deal.refUnit), 10000)
        self.assertEqual(int(deal.sellPrice), 8999)
        self.assertLessEqual(int(deal.unitBuyout), int(10000 * 0.65))
        self.assertGreaterEqual(float(deal.roiPct), 30)
        self.assertEqual(int(deal.buyQty), 1)

        expensive = _agg(
            lua,
            quality=2,
            listingCount=2,
            totalQty=2,
            medianUnit=10000,
            classID=9,
            tiers=[(90001, 1), (91000, 1)],
        )
        self.assertIsNone(ns.EvaluateSnipeDeal(expensive, history, settings))

    def test_random_suffix_equipment_is_excluded_from_resale(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        item_agg = _agg(
            lua,
            quality=2,
            listingCount=3,
            totalQty=3,
            medianUnit=10000,
            classID=4,
            tiers=[(2000, 1), (8000, 2)],
        )
        item_agg.hasRandomSuffix = True
        history = lua.table_from({"seenScans": 3, "medianUnit": 10000})
        self.assertIsNone(ns.EvaluateGapDeal(item_agg, history, settings))
        self.assertIsNone(ns.EvaluateSnipeDeal(item_agg, history, settings))

    def test_gray_junk_is_skipped_unless_vendor_flip(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        item_agg = _agg(
            lua,
            quality=0,
            listingCount=5,
            totalQty=5,
            medianUnit=400,
            tiers=[(100, 5)],
        )
        history = lua.table_from({"seenScans": 3, "medianUnit": 400})
        self.assertIsNone(ns.EvaluateSnipeDeal(item_agg, history, settings))
        self.assertIsNone(ns.EvaluateGapDeal(item_agg, history, settings))


class GoblinFlipSortTests(unittest.TestCase):
    def test_vendor_then_gap_then_snipe(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        aggregates = lua.table_from(
            {
                101: _agg(
                    lua,
                    itemID=101,
                    name="破布",
                    quality=0,
                    vendorSellPrice=80,
                    listingCount=1,
                    totalQty=10,
                    tiers=[(20, 10)],
                ),
                102: _agg(
                    lua,
                    itemID=102,
                    name="金矿石",
                    listingCount=4,
                    totalQty=12,
                    medianUnit=1800,
                    tiers=[(1000, 8), (1800, 4)],
                ),
                103: _agg(
                    lua,
                    itemID=103,
                    name="设计图",
                    quality=3,
                    listingCount=2,
                    totalQty=2,
                    medianUnit=10000,
                    classID=9,
                    tiers=[(3000, 1), (9000, 1)],
                ),
            }
        )
        history = lua.table_from({103: lua.table_from({"seenScans": 3, "medianUnit": 10000})})
        deals = ns.EvaluateScan(aggregates, history, settings)
        kinds = [deals[i].kind for i in range(1, len(deals) + 1)]
        self.assertGreaterEqual(len(kinds), 3)
        self.assertEqual(kinds[0], "VENDOR")
        self.assertIn("GAP", kinds)
        self.assertIn("SNIPE", kinds)
        self.assertLess(kinds.index("VENDOR"), kinds.index("GAP"))
        self.assertLess(kinds.index("GAP"), kinds.index("SNIPE"))

    def test_vendor_then_disenchant_then_gap_then_snipe(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        aggregates = lua.table_from(
            {
                101: _agg(
                    lua,
                    itemID=101,
                    name="破布",
                    quality=0,
                    vendorSellPrice=80,
                    listingCount=1,
                    totalQty=10,
                    tiers=[(20, 10)],
                ),
                7935: _agg(
                    lua,
                    itemID=7935,
                    name="精制秘银胸甲",
                    quality=2,
                    classID=4,
                    itemLevel=48,
                    listingCount=1,
                    totalQty=1,
                    vendorSellPrice=800,
                    medianUnit=20000,
                    tiers=[(2000, 1)],
                ),
                11176: _agg(lua, itemID=11176, name="梦境之尘", listingCount=4, totalQty=20, tiers=[(1000, 20)]),
                11175: _agg(lua, itemID=11175, name="强效虚空精华", listingCount=4, totalQty=12, tiers=[(5000, 12)]),
                11178: _agg(lua, itemID=11178, name="大块强光碎片", listingCount=4, totalQty=8, tiers=[(20000, 8)]),
                102: _agg(
                    lua,
                    itemID=102,
                    name="金矿石",
                    listingCount=4,
                    totalQty=12,
                    medianUnit=1800,
                    tiers=[(1000, 8), (1800, 4)],
                ),
                103: _agg(
                    lua,
                    itemID=103,
                    name="设计图",
                    quality=3,
                    listingCount=2,
                    totalQty=2,
                    medianUnit=10000,
                    classID=9,
                    tiers=[(3000, 1), (9000, 1)],
                ),
            }
        )
        history = lua.table_from({103: lua.table_from({"seenScans": 3, "medianUnit": 10000})})
        deals = ns.EvaluateScan(aggregates, history, settings)
        kinds = [deals[i].kind for i in range(1, len(deals) + 1)]
        self.assertIn("VENDOR", kinds)
        self.assertIn("DISENCHANT", kinds)
        self.assertIn("GAP", kinds)
        self.assertIn("SNIPE", kinds)
        self.assertLess(kinds.index("VENDOR"), kinds.index("DISENCHANT"))
        self.assertLess(kinds.index("DISENCHANT"), kinds.index("GAP"))
        self.assertLess(kinds.index("GAP"), kinds.index("SNIPE"))


class GoblinFlipGapBaitTests(unittest.TestCase):
    def test_white_armor_and_tools_are_rejected(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        rag_vest = _agg(
            lua,
            itemID=193,
            name="破布外衣",
            quality=1,
            classID=4,
            listingCount=5,
            totalQty=12,
            medianUnit=70000,
            tiers=[(100, 10), (70000, 2)],
        )
        skinning_knife = _agg(
            lua,
            itemID=7005,
            name="剥皮小刀",
            quality=1,
            classID=2,
            listingCount=5,
            totalQty=12,
            medianUnit=70000,
            tiers=[(100, 10), (70000, 2)],
        )
        self.assertIsNone(ns.EvaluateGapDeal(rag_vest, None, settings))
        self.assertIsNone(ns.EvaluateGapDeal(skinning_knife, None, settings))

    def test_extreme_bait_jump_is_rejected_real_gaps_pass(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        bait = _agg(
            lua,
            itemID=8364,
            name="秘银冠鳟",
            quality=1,
            classID=0,
            listingCount=5,
            totalQty=15,
            medianUnit=70000,
            tiers=[(100, 12), (70000, 3)],
        )
        self.assertGreater(70000, 100 * 6)
        self.assertIsNone(ns.EvaluateGapDeal(bait, None, settings))

        essence = _agg(
            lua,
            itemID=10939,
            name="强效魔法精华",
            quality=2,
            classID=7,
            listingCount=6,
            totalQty=20,
            medianUnit=1178,
            tiers=[(573, 10), (1178, 10)],
        )
        essence_deal = ns.EvaluateGapDeal(essence, None, settings)
        self.assertIsNotNone(essence_deal)
        self.assertEqual(essence_deal.kind, "GAP")
        self.assertLess(1178 / 573, 6)

        bomb = _agg(
            lua,
            itemID=10562,
            name="高爆炸弹",
            quality=1,
            classID=0,
            listingCount=6,
            totalQty=20,
            medianUnit=6000,
            tiers=[(1700, 10), (6000, 10)],
        )
        bomb_deal = ns.EvaluateGapDeal(bomb, None, settings)
        self.assertIsNotNone(bomb_deal)
        self.assertEqual(bomb_deal.kind, "GAP")
        self.assertLess(6000 / 1700, 6)

    def test_gap_requires_market_depth(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        shallow = _agg(
            lua,
            itemID=2776,
            name="金矿石",
            quality=1,
            classID=7,
            listingCount=3,
            totalQty=9,
            medianUnit=1800,
            tiers=[(1000, 6), (1800, 3)],
        )
        self.assertIsNone(ns.EvaluateGapDeal(shallow, None, settings))
        deep_listings = _agg(
            lua,
            itemID=2776,
            name="金矿石",
            quality=1,
            classID=7,
            listingCount=4,
            totalQty=8,
            medianUnit=1800,
            tiers=[(1000, 4), (1800, 4)],
        )
        self.assertIsNotNone(ns.EvaluateGapDeal(deep_listings, None, settings))


class GoblinFlipDisenchantTests(unittest.TestCase):
    def _mat_aggregates(self, lua, dust=1000, essence=5000, shard=20000):
        return lua.table_from(
            {
                11176: _agg(lua, itemID=11176, name="梦境之尘", listingCount=4, totalQty=20, tiers=[(dust, 20)]),
                11175: _agg(lua, itemID=11175, name="强效虚空精华", listingCount=4, totalQty=12, tiers=[(essence, 12)]),
                11178: _agg(lua, itemID=11178, name="大块强光碎片", listingCount=4, totalQty=8, tiers=[(shard, 8)]),
            }
        )

    def test_green_armor_and_weapon_expected_value_math(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        mats = self._mat_aggregates(lua)
        armor = _agg(
            lua,
            itemID=7935,
            name="精制秘银胸甲",
            quality=2,
            classID=4,
            itemLevel=48,
            listingCount=1,
            totalQty=1,
            vendorSellPrice=800,
            tiers=[(2000, 1)],
        )
        weapon = _agg(
            lua,
            itemID=7944,
            name="秘银细剑",
            quality=2,
            classID=2,
            itemLevel=48,
            listingCount=1,
            totalQty=1,
            vendorSellPrice=800,
            tiers=[(2000, 1)],
        )
        armor_ev = 0.75 * 1.5 * 1000 + 0.20 * 1.5 * 5000 + 0.05 * 1.0 * 20000
        weapon_ev = 0.20 * 1.5 * 1000 + 0.75 * 1.5 * 5000 + 0.05 * 1.0 * 20000
        self.assertEqual(armor_ev, 3625)
        self.assertEqual(weapon_ev, 6925)
        armor_deal = ns.EvaluateDisenchantDeal(armor, settings, mats)
        weapon_deal = ns.EvaluateDisenchantDeal(weapon, settings, mats)
        self.assertIsNotNone(armor_deal)
        self.assertIsNotNone(weapon_deal)
        self.assertEqual(armor_deal.kind, "DISENCHANT")
        self.assertEqual(weapon_deal.kind, "DISENCHANT")
        self.assertEqual(str(armor_deal.gearLabel), "绿甲")
        self.assertEqual(str(weapon_deal.gearLabel), "绿武")
        self.assertEqual(int(armor_deal.expectedNet), int(armor_ev * 0.95))
        self.assertEqual(int(weapon_deal.expectedNet), int(weapon_ev * 0.95))
        self.assertEqual(int(armor_deal.netProfit), int(armor_ev * 0.95) - 2000)
        self.assertEqual(int(weapon_deal.netProfit), int(weapon_ev * 0.95) - 2000)
        self.assertGreater(int(weapon_deal.netProfit), int(armor_deal.netProfit))

    def test_random_suffix_green_is_allowed_for_disenchant(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        mats = self._mat_aggregates(lua)
        armor = _agg(
            lua,
            itemID=7935,
            name="精制秘银胸甲",
            quality=2,
            classID=4,
            itemLevel=48,
            hasRandomSuffix=True,
            listingCount=2,
            totalQty=2,
            medianUnit=20000,
            tiers=[(2000, 1), (8000, 1)],
        )
        self.assertIsNone(ns.EvaluateGapDeal(armor, None, settings))
        self.assertIsNone(ns.EvaluateSnipeDeal(armor, lua.table_from({"seenScans": 3, "medianUnit": 20000}), settings))
        deal = ns.EvaluateDisenchantDeal(armor, settings, mats)
        self.assertIsNotNone(deal)
        self.assertEqual(deal.kind, "DISENCHANT")
        self.assertTrue(bool(deal.hasRandomSuffix))
        scan_aggs = lua.table_from({7935: armor})
        for mat_id in (11176, 11175, 11178):
            scan_aggs[mat_id] = mats[mat_id]
        deals = ns.EvaluateScan(scan_aggs, lua.table_from({}), settings)
        kinds = [deals[i].kind for i in range(1, len(deals) + 1)]
        self.assertIn("DISENCHANT", kinds)

    def test_missing_mat_price_is_skipped(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        armor = _agg(
            lua,
            itemID=7935,
            name="精制秘银胸甲",
            quality=2,
            classID=4,
            itemLevel=48,
            listingCount=1,
            totalQty=1,
            tiers=[(2000, 1)],
        )
        missing_dust = lua.table_from(
            {
                11175: _agg(lua, itemID=11175, name="强效虚空精华", listingCount=4, totalQty=12, tiers=[(5000, 12)]),
                11178: _agg(lua, itemID=11178, name="大块强光碎片", listingCount=4, totalQty=8, tiers=[(20000, 8)]),
            }
        )
        self.assertIsNone(ns.EvaluateDisenchantDeal(armor, settings, missing_dust))
        lua.execute("ns.db.lastSnapshot = {}; ns.db.priceHistory = {}")
        self.assertIsNone(ns.LookupMatMinUnit(11176, missing_dust))

    def test_mat_price_falls_back_to_snapshot_then_history(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            ns.db.lastSnapshot = { [11176] = { minUnit = 1000 } }
            ns.db.priceHistory = { [11175] = { medianUnit = 5000 }, [11178] = { medianUnit = 20000 } }
            """
        )
        self.assertEqual(int(ns.LookupMatMinUnit(11176, {})), 1000)
        self.assertEqual(int(ns.LookupMatMinUnit(11175, {})), 5000)
        settings = _settings(lua)
        armor = _agg(
            lua,
            itemID=7935,
            name="精制秘银胸甲",
            quality=2,
            classID=4,
            itemLevel=48,
            listingCount=1,
            totalQty=1,
            tiers=[(2000, 1)],
        )
        deal = ns.EvaluateDisenchantDeal(armor, settings, {})
        self.assertIsNotNone(deal)
        self.assertEqual(int(deal.expectedNet), int(3625 * 0.95))

    def test_five_percent_cut_is_applied(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        mats = self._mat_aggregates(lua)
        armor = _agg(
            lua,
            itemID=7935,
            name="精制秘银胸甲",
            quality=2,
            classID=4,
            itemLevel=48,
            listingCount=1,
            totalQty=1,
            tiers=[(2000, 1)],
        )
        deal = ns.EvaluateDisenchantDeal(armor, settings, mats)
        self.assertIsNotNone(deal)
        self.assertEqual(float(deal.ahCutRate), 0.05)
        self.assertEqual(int(deal.expectedNet), int(3625 * 0.95))
        self.assertNotEqual(int(deal.expectedNet), 3625)
        self.assertEqual(int(deal.netProfit), int(deal.expectedNet) - 2000)


class GoblinFlipHistoryTests(unittest.TestCase):
    def test_chunked_replicate_aggregation_and_rolling_median(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            register_item(2589, "亚麻布", 1, 25, 7, 5)
            register_item(4306, "丝绸", 1, 150, 7, 5)
            replicate_items = {
                { name = "亚麻布", count = 10, quality = 1, buyout = 400, itemID = 2589 },
                { name = "亚麻布", count = 10, quality = 1, buyout = 800, itemID = 2589 },
                { name = "亚麻布", count = 20, quality = 1, buyout = 2000, itemID = 2589 },
                { name = "丝绸", count = 1, quality = 1, buyout = 900, itemID = 4306 },
                { name = "丝绸", count = 1, quality = 1, buyout = 0, minBid = 100, itemID = 4306 },
                { name = "已售", count = 1, quality = 1, buyout = 100, itemID = 4306, saleStatus = 1 },
            }
            """
        )
        ns.BeginAggregation()
        total = 6
        index = 0
        chunk = 2
        while index < total:
            last = min(total - 1, index + chunk - 1)
            for i in range(index, last + 1):
                listing = ns.ReadReplicateItem(i)
                if listing is not None:
                    ns.IngestListing(listing)
            index = last + 1
        aggregates = ns.FinalizeAggregates()
        linen = aggregates[2589]
        self.assertEqual(int(linen.listingCount), 3)
        self.assertEqual(int(linen.totalQty), 40)
        self.assertEqual(int(linen.minUnit), 40)
        self.assertEqual(int(linen.minUnitBuyout), 40)
        self.assertEqual(int(linen.secondUnitBuyout), 80)
        silk = aggregates[4306]
        self.assertEqual(int(silk.listingCount), 1)
        self.assertEqual(int(silk.minUnitBuyout), 900)
        self.assertIsNone(silk.secondUnitBuyout)

        db = ns.db
        ns.UpdatePriceHistory(db, aggregates, 1000)
        hist = db.priceHistory[2589]
        self.assertEqual(int(hist.seenScans), 1)
        self.assertEqual(int(hist.medianUnit), 40)
        lua.execute(
            """
            ns.db.priceHistory[2589].samples = {40, 50, 70}
            ns.db.priceHistory[2589].seenScans = 3
            ns.db.priceHistory[2589].lastHourBucket = 0
            """
        )
        linen.minUnit = 60
        linen.minUnitBuyout = 60
        ns.UpdatePriceHistory(db, aggregates, 4000)
        hist = db.priceHistory[2589]
        self.assertEqual(int(hist.seenScans), 4)
        self.assertEqual(int(hist.medianUnit), 40)
        self.assertEqual(int(hist.lastScanAt), 4000)

        lua.execute(
            """
            local samples = {}
            for i = 1, 14 do samples[i] = i * 10 end
            ns.db.priceHistory[2589].samples = samples
            ns.db.priceHistory[2589].seenScans = 14
            ns.db.priceHistory[2589].lastHourBucket = 1
            """
        )
        linen.minUnit = 999
        linen.minUnitBuyout = 999
        ns.UpdatePriceHistory(db, aggregates, 8000)
        hist = db.priceHistory[2589]
        samples = [int(hist.samples[i]) for i in range(1, len(hist.samples) + 1)]
        self.assertEqual(len(samples), 14)
        self.assertEqual(samples[0], 20)
        self.assertEqual(samples[-1], 999)

    def test_begin_process_replicate_list_uses_chunk_scheduler(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            register_item(2589, "亚麻布", 1, 80, 7, 5)
            replicate_items = {}
            for i = 1, 5 do
                replicate_items[i] = { name = "亚麻布", count = 1, quality = 1, buyout = 10 * i, itemID = 2589 }
            end
            """
        )
        ns.BeginProcessReplicateList()
        lua.execute("flush_timers(20)")
        aggregates = ns.lastAggregates
        self.assertEqual(int(aggregates[2589].listingCount), 5)
        self.assertEqual(int(aggregates[2589].minUnit), 10)
        self.assertEqual(int(aggregates[2589].secondUnitBuyout), 20)
        self.assertGreaterEqual(int(ns.db.priceHistory[2589].seenScans), 1)


class GoblinFlipHistoryOrderTests(unittest.TestCase):
    def test_finish_scan_evaluates_against_pre_scan_history(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            register_item(4306, "图样", 2, 100, 9, 0)
            ns.db.priceHistory[4306] = { samples = {10000, 10000, 10000}, medianUnit = 10000, seenScans = 3, lastScanAt = 1 }
            replicate_items = {
                { name = "图样", count = 1, quality = 2, buyout = 4000, itemID = 4306 },
                { name = "图样", count = 1, quality = 2, buyout = 9000, itemID = 4306 },
            }
            """
        )
        ns.BeginProcessReplicateList()
        lua.execute("flush_timers(20)")
        deals = ns.lastDeals
        self.assertGreaterEqual(len(deals), 1)
        self.assertEqual(deals[1].kind, "SNIPE")
        self.assertEqual(int(deals[1].refUnit), 10000)
        self.assertEqual(int(ns.db.priceHistory[4306].seenScans), 4)


class GoblinFlipMegaserverScanTests(unittest.TestCase):
    def test_ingest_keeps_only_cheapest_listing(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            register_item(2589, "亚麻布", 1, 25, 7, 5)
            """
        )
        ns.BeginAggregation()
        for i in range(1, 41):
            listing = lua.table_from(
                {
                    "itemID": 2589,
                    "name": "亚麻布",
                    "count": 2,
                    "quality": 1,
                    "buyoutPrice": 20 * i,
                    "unitBuyout": 10 * i,
                    "suffixID": 12 if i == 7 else 0,
                    "vendorSellPrice": 25,
                    "classID": 7,
                }
            )
            ns.IngestListing(listing)
        cheaper_same_unit = lua.table_from(
            {
                "itemID": 2589,
                "name": "亚麻布",
                "count": 1,
                "quality": 1,
                "buyoutPrice": 10,
                "unitBuyout": 10,
                "suffixID": 0,
                "vendorSellPrice": 25,
                "classID": 7,
            }
        )
        ns.IngestListing(cheaper_same_unit)
        bucket = ns.scanState.aggregates[2589]
        self.assertEqual(int(bucket.listingCount), 41)
        self.assertEqual(int(bucket.totalQty), 81)
        self.assertEqual(len(list(bucket.listings.values())), 1)
        self.assertIsNone(bucket.unitPrices)
        self.assertEqual(int(bucket.listings[1].unitBuyout), 10)
        self.assertEqual(int(bucket.listings[1].buyoutPrice), 10)
        self.assertEqual(int(bucket.cheapestListing.buyoutPrice), 10)
        self.assertTrue(bool(bucket.hasRandomSuffix))
        finalized = ns.FinalizeAggregates()[2589]
        self.assertEqual(int(finalized.minUnit), 10)
        self.assertEqual(int(finalized.secondUnitBuyout), 20)
        self.assertEqual(len(list(finalized.listings.values())), 1)

    def test_merge_last_snapshot_caps_saved_tiers_and_omits_history_tiers(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            register_item(2589, "亚麻布", 1, 25, 7, 5)
            """
        )
        ns.BeginAggregation()
        for i in range(1, 9):
            ns.IngestListing(
                lua.table_from(
                    {
                        "itemID": 2589,
                        "name": "亚麻布",
                        "count": 1,
                        "quality": 1,
                        "buyoutPrice": 100 * i,
                        "unitBuyout": 100 * i,
                        "vendorSellPrice": 25,
                    }
                )
            )
        aggregates = ns.FinalizeAggregates()
        self.assertEqual(len(list(aggregates[2589].tiers.values())), 8)
        ns.MergeLastSnapshot(ns.db, aggregates, 1000, "replicate")
        ns.UpdatePriceHistory(ns.db, aggregates, 1000)
        snap = ns.db.lastSnapshot[2589]
        saved = [int(snap.tiers[i].price) for i in range(1, len(snap.tiers) + 1)]
        self.assertEqual(int(ns.MAX_SAVED_TIERS), 5)
        self.assertEqual(saved, [100, 200, 300, 400, 500])
        self.assertIsNone(ns.db.history[2589].tiers)
        self.assertEqual(int(ns.db.history[2589].minUnit), 100)
        self.assertEqual(int(ns.db.history[2589].listingCount), 8)

    def test_chunked_finalization_finishes_multi_item_dataset(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            scan_status = ""
            ns.SetScanStatus = function(_, text) scan_status = text end
            replicate_items = {}
            for i = 1, 620 do
                register_item(10000 + i, "测试物品" .. i, 1, 20, 7, 5)
                replicate_items[i] = {
                    name = "测试物品" .. i,
                    count = 1,
                    quality = 1,
                    buyout = 50 + i,
                    itemID = 10000 + i,
                }
            end
            """
        )
        ns.BeginProcessReplicateList()
        self.assertTrue(bool(ns.scanState.processing) or bool(ns.scanState.finalizing))
        lua.execute("flush_timers(40)")
        self.assertFalse(bool(ns.scanState.processing))
        self.assertFalse(bool(ns.scanState.finalizing))
        self.assertEqual(int(ns.lastAggregates[10001].listingCount), 1)
        self.assertEqual(int(ns.lastAggregates[10620].minUnit), 670)
        self.assertEqual(len(list(ns.lastAggregates[10001].listings.values())), 1)
        self.assertEqual(int(ns.db.lastSnapshot[10001].minUnit), 51)
        self.assertIsNone(ns.db.history[10001].tiers)
        printed = [str(msg) for msg in lua.globals().printed.values()]
        self.assertTrue(any("扫描完成" in msg for msg in printed), printed)
        self.assertIn("扫描完成", str(lua.globals().scan_status))

        ns.BeginAggregation()
        ns.IngestListing(
            lua.table_from(
                {
                    "itemID": 2589,
                    "name": "亚麻布",
                    "count": 4,
                    "quality": 1,
                    "buyoutPrice": 160,
                    "unitBuyout": 40,
                    "vendorSellPrice": 25,
                }
            )
        )
        ns.FinishScan()
        self.assertEqual(int(ns.lastAggregates[2589].minUnit), 40)
        self.assertFalse(bool(ns.scanState.processing))
        self.assertFalse(bool(ns.scanState.finalizing))


class GoblinFlipFormatTests(unittest.TestCase):
    def test_format_money_and_default_capital(self):
        lua, ns = _load_goblin()
        self.assertEqual(ns.FormatMoney(300000), "30金")
        self.assertEqual(ns.FormatMoney(90000), "9金")
        self.assertEqual(ns.FormatMoney(1000), "10银")
        self.assertEqual(int(ns.GetMaxSingleCopper(ns.db)), 90000)


def _hide_builtin_watchlist(lua, keep=()):
    keep_ids = set(keep)
    lua.execute("ns.db.watchlistHidden = {}; ns.db.watchlistExtra = {}")
    builtin = lua.globals().ns.WATCHLIST_BUILTIN
    for i in range(1, len(builtin) + 1):
        item_id = int(builtin[i].itemID)
        if item_id not in keep_ids:
            lua.globals().ns.db.watchlistHidden[item_id] = True


class GoblinFlipWatchlistTests(unittest.TestCase):
    def test_builtin_ids_match_verified_160_names(self):
        lua, ns = _load_goblin()
        expected = {
            249409: "天蓝染料",
            249429: "无瑕鳞片",
            273125: "巫妖的食指",
            273128: "造物者火花",
            249424: "玫瑰盖菇",
            250072: "迅击肉排",
            12363: "奥术水晶",
            12809: "守护之石",
            12431: "寒水魂精",
            20404: "暮光密文信",
            7077: "火焰之心",
            7069: "元素空气",
            14227: "铁网蛛丝",
            11040: "晨光麦",
            7969: "秘银马刺",
            13467: "冰盖草",
            16204: "幻影之尘",
            16202: "次级不灭精华",
            16203: "强效不灭精华",
            11176: "梦境之尘",
            11174: "次级虚空精华",
            11175: "强效虚空精华",
            11178: "大块强光碎片",
            14343: "小块魔光碎片",
            14344: "大块魔光碎片",
            11137: "幻象之尘",
            11135: "强效秘法精华",
            11082: "强效星界精华",
            10939: "强效魔法精华",
            3858: "秘银矿石",
            3860: "秘银锭",
            7911: "真银矿石",
            6037: "真银锭",
            10620: "瑟银矿石",
            12359: "瑟银锭",
            3859: "钢锭",
            2841: "青铜锭",
            3575: "铁锭",
            4338: "魔纹布",
            14047: "符文布",
            4305: "丝绸卷",
            14048: "符文布卷",
            4304: "厚皮",
            8170: "硬甲皮",
            4234: "重皮",
            13463: "梦叶草",
            13465: "山鼠草",
            8846: "格罗姆之血",
            13466: "瘟疫花",
            13468: "黑莲花",
            13446: "特效治疗药水",
            6149: "强效法力药水",
            21546: "神圣能量药剂",
            10562: "高爆炸弹",
        }
        pruned = {2447, 765, 785, 2589, 2318, 2770, 2840}
        builtin = ns.WATCHLIST_BUILTIN
        self.assertGreaterEqual(len(builtin), 50)
        self.assertLessEqual(len(builtin), 70)
        found = {}
        seen_ids = set()
        for i in range(1, len(builtin) + 1):
            item_id = int(builtin[i].itemID)
            name = str(builtin[i].name)
            self.assertNotIn(item_id, seen_ids)
            seen_ids.add(item_id)
            found[item_id] = name
        for item_id, name in expected.items():
            self.assertEqual(found.get(item_id), name, f"{item_id} should be {name}")
        for item_id in pruned:
            self.assertNotIn(item_id, found)
        self.assertEqual(found[249409], "天蓝染料")
        self.assertNotEqual(found.get(249429), "天蓝染料")
        self.assertEqual(int(ns.GetWatchlistCount(ns.db)), len(builtin))

    def test_slash_add_del_and_list_persist_overrides(self):
        lua, ns = _load_goblin()
        handler = lua.globals().SlashCmdList["GOBLINFLIP"]
        builtin_count = int(ns.GetWatchlistCount(ns.db))
        handler("add 4338")
        self.assertTrue(ns.IsWatchlistItem(4338, ns.db))
        handler("add |cffffffff|Hitem:6948:0:0:0:0:0:0:0|h[炉石]|h|r")
        self.assertTrue(ns.db.watchlistExtra[6948])
        self.assertEqual(int(ns.GetWatchlistCount(ns.db)), builtin_count + 1)
        handler("del 4338")
        self.assertFalse(ns.IsWatchlistItem(4338, ns.db))
        self.assertTrue(ns.db.watchlistHidden[4338])
        handler("del 6948")
        self.assertFalse(ns.IsWatchlistItem(6948, ns.db))
        handler("list")
        printed = [str(msg) for msg in lua.globals().printed.values()]
        self.assertTrue(any("硬通货观察名单" in msg for msg in printed), printed)
        handler("add 4338")
        self.assertTrue(ns.IsWatchlistItem(4338, ns.db))
        self.assertFalse(bool(ns.db.watchlistHidden[4338]))


class GoblinFlipWatchlistScanTests(unittest.TestCase):
    def test_commodity_tiers_feed_gap_and_vendor_scoring(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            register_item(2776, "金矿石", 1, 50, 7, 7)
            register_item(2589, "亚麻布", 1, 50, 7, 5)
            commodity_results[2776] = {
                { unitPrice = 1000, quantity = 8 },
                { unitPrice = 1800, quantity = 5 },
            }
            commodity_results[2589] = {
                { unitPrice = 40, quantity = 20 },
            }
            """
        )
        gold = ns.ReadCommoditySearchAggregate(2776)
        linen = ns.ReadCommoditySearchAggregate(2589)
        self.assertEqual(int(gold.tiers[1].price), 1000)
        self.assertEqual(int(gold.tiers[1].qty), 8)
        self.assertEqual(int(gold.tiers[2].price), 1800)
        self.assertEqual(int(gold.tiers[2].qty), 5)
        self.assertEqual(int(gold.minUnit), 1000)
        settings = _settings(lua)
        gap = ns.EvaluateGapDeal(gold, None, settings)
        self.assertIsNotNone(gap)
        self.assertEqual(gap.kind, "GAP")
        vendor = ns.EvaluateVendorSweep(linen, settings)
        self.assertIsNotNone(vendor)
        self.assertEqual(vendor.kind, "VENDOR")

    def test_item_search_falls_back_when_commodity_results_are_empty(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            register_item(13452, "猫鼬药剂", 1, 0, 0, 1)
            commodity_results[13452] = {}
            item_results[13452] = {
                { buyoutAmount = 2697, quantity = 3, itemKey = { itemID = 13452, itemSuffix = 0 } },
                { buyoutAmount = 4000, quantity = 2, itemKey = { itemID = 13452, itemSuffix = 0 } },
            }
            """
        )
        bucket = ns.ReadSearchAggregate(13452)
        self.assertIsNotNone(bucket)
        self.assertEqual(int(bucket.minUnit), 2697)
        self.assertEqual(int(bucket.tiers[1].qty), 3)
        self.assertEqual(int(bucket.secondUnitBuyout), 4000)

    def test_watchlist_queue_paces_and_skips_timeouts(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            register_item(2776, "金矿石", 1, 50, 7, 7)
            register_item(4338, "魔纹布", 1, 25, 7, 5)
            commodity_results[2776] = {
                { unitPrice = 1000, quantity = 8 },
                { unitPrice = 1800, quantity = 5 },
            }
            """
        )
        _hide_builtin_watchlist(lua, keep=(2776, 4338))
        self.assertEqual(float(ns.WATCH_PACE_SEC), 0.05)
        self.assertEqual(float(ns.WATCH_ITEM_TIMEOUT_SEC), 1.5)
        self.assertEqual(float(ns.THROTTLE_RETRY_SEC), 0.2)
        ns.StartWatchlistScan()
        queries = [int(x) for x in lua.globals().search_queries.values()]
        self.assertEqual(queries, [2776])
        ns.OnWatchlistSearchResult(2776, None)
        lua.execute("flush_timers(5)")
        queries = [int(x) for x in lua.globals().search_queries.values()]
        self.assertEqual(queries, [2776, 4338])
        delays = [float(x) for x in lua.globals().timer_delays.values()]
        self.assertIn(0.05, delays)
        self.assertIn(1.5, delays)
        lua.execute("flush_timers(5)")
        self.assertFalse(bool(ns.IsWatchlistScanRunning()))
        self.assertEqual(int(ns.lastAggregates[2776].minUnit), 1000)
        self.assertGreaterEqual(int(ns.db.history[2776].minUnit), 1000)
        self.assertEqual(int(ns.db.lastSnapshot[2776].minUnit), 1000)
        kinds = [ns.lastDeals[i].kind for i in range(1, len(ns.lastDeals) + 1)]
        self.assertIn("GAP", kinds)

    def test_passive_recording_when_idle_does_not_query(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            register_item(2589, "亚麻布", 1, 25, 7, 5)
            commodity_results[2589] = {
                { unitPrice = 40, quantity = 10 },
                { unitPrice = 80, quantity = 10 },
            }
            refresh_count = 0
            ns.RefreshFlipPanel = function()
                refresh_count = (refresh_count or 0) + 1
            end
            """
        )
        ns.InitWatchlistScanner()
        frame = ns.watchlistScannerFrame
        frame.scripts["OnEvent"](frame, "COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
        self.assertEqual(len(list(lua.globals().search_queries.values())), 0)
        self.assertGreater(int(lua.globals().refresh_count), 0)
        self.assertEqual(int(ns.db.history[2589].minUnit), 40)
        self.assertEqual(int(ns.db.lastSnapshot[2589].tiers[1].price), 40)
        self.assertEqual(int(ns.db.priceHistory[2589].seenScans), 1)
        frame.scripts["OnEvent"](frame, "COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
        self.assertEqual(int(ns.db.priceHistory[2589].seenScans), 1)

    def test_throttle_retry_polls_without_ready_event(self):
        lua, ns = _load_goblin()
        _hide_builtin_watchlist(lua, keep=(2841, 3575, 3858, 3860, 4338))
        lua.execute(
            """
            scan_status = ""
            refresh_count = 0
            throttle_ready = true
            ns.SetScanStatus = function(_, text) scan_status = text end
            ns.RefreshFlipPanel = function()
                refresh_count = (refresh_count or 0) + 1
            end
            """
        )
        self.assertTrue(ns.StartWatchlistScan())
        queries = [int(x) for x in lua.globals().search_queries.values()]
        self.assertEqual(queries, [2841])
        refresh_after_start = int(lua.globals().refresh_count)
        self.assertGreater(refresh_after_start, 0)

        def fire_pending_once():
            lua.execute(
                """
                local pending = timers
                timers = {}
                for i = 1, #pending do
                    pending[i]()
                end
                """
            )

        for item_id, expected in (
            (2841, [2841, 3575]),
            (3575, [2841, 3575, 3858]),
            (3858, [2841, 3575, 3858, 3860]),
        ):
            ns.OnWatchlistSearchResult(item_id, None)
            fire_pending_once()
            queries = [int(x) for x in lua.globals().search_queries.values()]
            self.assertEqual(queries, expected)

        lua.execute("throttle_ready = false")
        ns.OnWatchlistSearchResult(3860, None)
        fire_pending_once()
        queries = [int(x) for x in lua.globals().search_queries.values()]
        self.assertEqual(queries, [2841, 3575, 3858, 3860])
        self.assertTrue(bool(ns.IsWatchlistScanRunning()))
        self.assertTrue(bool(ns.watchState.waitingThrottle))
        self.assertEqual(lua.globals().scan_status, "硬通货 5/5 等待限流")
        self.assertEqual(int(lua.globals().refresh_count), refresh_after_start)
        delays = [float(x) for x in lua.globals().timer_delays.values()]
        self.assertIn(0.05, delays)
        self.assertIn(0.2, delays)
        self.assertIn(1.5, delays)
        self.assertEqual(float(ns.WATCH_PACE_SEC), 0.05)
        self.assertEqual(float(ns.THROTTLE_RETRY_SEC), 0.2)
        self.assertEqual(float(ns.WATCH_ITEM_TIMEOUT_SEC), 1.5)

        # AUCTION_HOUSE_THROTTLED_SYSTEM_READY never fires; retry must keep polling.
        lua.execute("flush_timers(3)")
        queries = [int(x) for x in lua.globals().search_queries.values()]
        self.assertEqual(queries, [2841, 3575, 3858, 3860])
        self.assertTrue(bool(ns.IsWatchlistScanRunning()))
        self.assertTrue(bool(ns.watchState.waitingThrottle))

        lua.execute("throttle_ready = true")
        fire_pending_once()
        queries = [int(x) for x in lua.globals().search_queries.values()]
        self.assertEqual(queries, [2841, 3575, 3858, 3860, 4338])
        self.assertFalse(bool(ns.watchState.waitingThrottle))

        ns.OnWatchlistSearchResult(4338, None)
        lua.execute("flush_timers(10)")
        self.assertFalse(bool(ns.IsWatchlistScanRunning()))
        self.assertGreater(int(lua.globals().refresh_count), refresh_after_start)
        printed = [str(msg) for msg in lua.globals().printed.values()]
        self.assertTrue(any("硬通货扫描完成" in msg for msg in printed), printed)


class GoblinFlipReplicateTimeoutTests(unittest.TestCase):
    def test_timeout_parses_cached_replicate_list(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            register_item(2589, "亚麻布", 1, 80, 7, 5)
            replicate_items = {
                { name = "亚麻布", count = 10, quality = 1, buyout = 400, itemID = 2589 },
                { name = "亚麻布", count = 10, quality = 1, buyout = 800, itemID = 2589 },
            }
            """
        )
        self.assertTrue(ns.StartFullScan())
        self.assertTrue(bool(ns.scanState.waiting))
        self.assertTrue(ns.OnReplicateScanTimeout())
        lua.execute("flush_timers(20)")
        self.assertEqual(int(ns.lastAggregates[2589].listingCount), 2)
        self.assertEqual(int(ns.lastAggregates[2589].minUnit), 40)
        self.assertEqual(int(ns.db.lastSnapshot[2589].minUnit), 40)

    def test_timeout_with_empty_cache_hints_watchlist_scan(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            replicate_items = {}
            scan_status = ""
            ns.SetScanStatus = function(_, text) scan_status = text end
            """
        )
        self.assertTrue(ns.StartFullScan())
        self.assertFalse(ns.OnReplicateScanTimeout())
        self.assertEqual(lua.globals().scan_status, "快照冷却中，可先用扫硬通货")
        printed = [str(msg) for msg in lua.globals().printed.values()]
        self.assertTrue(any("快照冷却中，可先用扫硬通货" in msg for msg in printed), printed)

    def test_synchronous_replicate_event_inside_replicate_items_is_handled(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            register_item(2589, "亚麻布", 1, 80, 7, 5)
            replicate_items = {
                { name = "亚麻布", count = 10, quality = 1, buyout = 400, itemID = 2589 },
                { name = "亚麻布", count = 10, quality = 1, buyout = 800, itemID = 2589 },
            }
            """
        )
        ns.InitScanner()
        lua.execute(
            """
            C_AuctionHouse.ReplicateItems = function()
                replicate_called = (replicate_called or 0) + 1
                local frame = ns.scannerFrame
                frame.scripts.OnEvent(frame, "REPLICATE_ITEM_LIST_UPDATE")
            end
            """
        )
        self.assertTrue(ns.StartFullScan())
        lua.execute("flush_timers(20)")
        self.assertFalse(bool(ns.scanState.waiting))
        self.assertFalse(bool(ns.scanState.processing))
        self.assertEqual(int(ns.lastAggregates[2589].listingCount), 2)
        self.assertEqual(int(ns.lastAggregates[2589].minUnit), 40)
        printed = [str(msg) for msg in lua.globals().printed.values()]
        self.assertFalse(any("快照超时" in msg or "快照冷却中" in msg for msg in printed), printed)

    def test_early_check_processes_cached_replicate_list_without_event(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            register_item(2589, "亚麻布", 1, 80, 7, 5)
            replicate_items = {
                { name = "亚麻布", count = 10, quality = 1, buyout = 400, itemID = 2589 },
            }
            """
        )
        self.assertTrue(ns.StartFullScan())
        self.assertTrue(bool(ns.scanState.waiting))
        self.assertTrue(ns.OnReplicateEarlyCheck())
        lua.execute("flush_timers(20)")
        self.assertFalse(bool(ns.scanState.waiting))
        self.assertEqual(int(ns.lastAggregates[2589].listingCount), 1)
        self.assertEqual(int(ns.lastAggregates[2589].minUnit), 40)


class GoblinFlipPanelRuntimeTests(unittest.TestCase):
    def test_refresh_renders_deals_and_right_click_dismisses_row(self):
        lua, ns = _load_goblin_with_panel()
        lua.execute(
            """
            ns.lastDeals = {
                {
                    kind = "VENDOR", tag = "[卖店]", itemID = 2589, name = "亚麻布",
                    buyQty = 10, count = 10, totalCost = 400, buyoutPrice = 400,
                    unitBuyout = 40, vendorSellPrice = 50, netProfit = 100, refUnit = 50,
                },
                {
                    kind = "DISENCHANT", tag = "[拆魔]", itemID = 7935, name = "精制秘银胸甲",
                    buyQty = 1, count = 1, totalCost = 5500, buyoutPrice = 5500,
                    unitBuyout = 5500, itemLevel = 48, gearLabel = "绿甲",
                    expectedNet = 9700, netProfit = 4200, roiPct = 76, refUnit = 9700,
                },
                {
                    kind = "GAP", tag = "[断层]", itemID = 2776, name = "金矿石",
                    buyQty = 8, count = 8, totalCost = 8000, buyoutPrice = 8000,
                    unitBuyout = 1000, nextWallPrice = 1800, sellPrice = 1799, netProfit = 2000,
                },
                {
                    kind = "SNIPE", tag = "[抄底]", itemID = 4306, name = "图样",
                    buyQty = 1, count = 1, totalCost = 4000, buyoutPrice = 4000,
                    unitBuyout = 4000, refUnit = 10000, sellPrice = 10000, netProfit = 5500,
                },
            }
            """
        )
        lua.execute("ns:InitFlipPanel(); ns:ShowFlipPanel(); ns:RefreshFlipPanel()")
        self.assertIsNotNone(ns.flipPanel)
        self.assertTrue(bool(ns.flipPanel.shown))

        def visible_rows():
            rows = []
            frames = lua.globals().created_frames
            for i in range(1, len(frames) + 1):
                frame = frames[i]
                if frame.deal is not None and bool(frame.shown):
                    rows.append(frame)
            return rows

        rows = visible_rows()
        self.assertEqual(len(rows), 4)
        line1 = [str(row.line1.text) for row in rows]
        line2 = [str(row.line2.text) for row in rows]
        self.assertTrue(any("[卖店]" in text and "亚麻布" in text for text in line1), line1)
        self.assertTrue(any("[拆魔]" in text and "精制秘银胸甲" in text for text in line1), line1)
        self.assertTrue(any("[断层]" in text and "金矿石" in text for text in line1), line1)
        self.assertTrue(any("[抄底]" in text and "图样" in text for text in line1), line1)
        self.assertTrue(any("卖店净赚" in text for text in line2), line2)
        self.assertTrue(any("拆装等48绿甲" in text and "期望净赚" in text for text in line2), line2)
        self.assertTrue(any("净赚" in text for text in line2), line2)
        self.assertFalse(bool(ns.flipPanel.emptyText.shown))

        tabs = ns.flipPanel.filterTabs
        self.assertEqual(len(tabs), 5)
        tab_kinds = [str(tabs[i].kind) for i in range(1, 6)]
        self.assertEqual(tab_kinds, ["ALL", "VENDOR", "DISENCHANT", "GAP", "SNIPE"])
        for i, kind in enumerate(tab_kinds, start=1):
            tabs[i].scripts["OnClick"]()
            shown = visible_rows()
            if kind == "ALL":
                self.assertEqual(len(shown), 4)
            else:
                self.assertEqual([str(row.deal.kind) for row in shown], [kind])
        tabs[1].scripts["OnClick"]()
        self.assertEqual(len(visible_rows()), 4)

        vendor_row = next(row for row in visible_rows() if row.deal.kind == "VENDOR")
        vendor_row.scripts["OnClick"](vendor_row, "RightButton")
        remaining = visible_rows()
        remaining_kinds = [str(row.deal.kind) for row in remaining]
        self.assertEqual(len(remaining), 3)
        self.assertNotIn("VENDOR", remaining_kinds)
        self.assertIn("DISENCHANT", remaining_kinds)
        self.assertIn("GAP", remaining_kinds)
        self.assertIn("SNIPE", remaining_kinds)

        lua.execute("ns:RefreshFlipPanel()")
        remaining_after_refresh = [str(row.deal.kind) for row in visible_rows()]
        self.assertEqual(remaining_after_refresh, remaining_kinds)


class GoblinFlipPanelContractTests(unittest.TestCase):
    def test_flip_panel_buttons_and_taint_guards(self):
        panel = (REPO_ROOT / "GoblinFlip" / "FlipPanel.lua").read_text(encoding="utf-8")
        self.assertIn('CreateFrame("Frame", "GoblinFlipFrame", _G.UIParent)', panel)
        self.assertIn("扫硬通货", panel)
        self.assertIn("全服扫描", panel)
        self.assertIn("停止扫描", panel)
        self.assertIn("硬通货", panel)
        self.assertIn("拆魔", panel)
        self.assertNotIn("AuctionHouseFrame,", panel)
        self.assertNotIn('SetScript("OnShow"', panel)
        toc = (REPO_ROOT / "GoblinFlip" / "GoblinFlip.toc").read_text(encoding="utf-8")
        self.assertIn("## Version: 0.5.5", toc)
        self.assertIn("Watchlist.lua", toc)
        self.assertIn("Disenchant.lua", toc)
        self.assertIn("WatchlistScanner.lua", toc)
        self.assertIn("VendorSeller.lua", toc)
        self.assertIn("SafeBuy.lua", toc)
        core = (REPO_ROOT / "GoblinFlip" / "Core.lua").read_text(encoding="utf-8")
        self.assertIn('ADDON_VER = "0.5.5"', core)


def _use_v031_defaults(lua):
    lua.execute(
        """
        ns.db.minProfit = 5000
        ns.db.minUnitProfit = 2000
        ns.db.minProfitCopper = 5000
        """
    )
    return lua.globals().ns.BuildArbitrageSettings(lua.globals().ns.db)


class GoblinFlipProfitGateTests(unittest.TestCase):
    def test_non_stackable_low_click_profit_is_rejected(self):
        lua, ns = _load_goblin()
        settings = _use_v031_defaults(lua)
        pants = _agg(
            lua,
            itemID=4316,
            name="深红丝质马裤",
            quality=2,
            classID=4,
            maxStack=1,
            vendorSellPrice=2430,
            listingCount=1,
            totalQty=37,
            tiers=[(2404, 37)],
        )
        self.assertTrue(bool(ns.IsNonStackable(pants)))
        self.assertIsNone(ns.EvaluateItemDeals(pants, None, settings)[1])
        cheap_clicks = _agg(
            lua,
            itemID=4317,
            name="廉价护腕",
            quality=1,
            classID=4,
            maxStack=1,
            vendorSellPrice=200,
            listingCount=1,
            totalQty=60,
            tiers=[(100, 60)],
        )
        vendor = ns.EvaluateVendorSweep(cheap_clicks, settings)
        self.assertIsNotNone(vendor)
        self.assertEqual(int(vendor.netUnitProfit), 100)
        self.assertEqual(int(vendor.netProfit), 6000)
        self.assertFalse(bool(ns.PassesDealProfitGates(vendor, cheap_clicks, settings)))
        self.assertIsNone(ns.EvaluateItemDeals(cheap_clicks, None, settings)[1])

    def test_non_stackable_unit_and_total_thresholds_can_pass(self):
        lua, ns = _load_goblin()
        settings = _use_v031_defaults(lua)
        one_piece = _agg(
            lua,
            itemID=14001,
            name="高利润配方",
            quality=2,
            classID=9,
            maxStack=1,
            vendorSellPrice=10000,
            listingCount=1,
            totalQty=1,
            tiers=[(4000, 1)],
        )
        deals = ns.EvaluateItemDeals(one_piece, None, settings)
        self.assertIsNotNone(deals[1])
        self.assertEqual(deals[1].kind, "VENDOR")
        self.assertGreaterEqual(int(deals[1].netProfit), 5000)
        self.assertGreaterEqual(int(deals[1].netUnitProfit), 2000)

        three_piece = _agg(
            lua,
            itemID=14002,
            name="中利润配方",
            quality=2,
            classID=9,
            maxStack=1,
            vendorSellPrice=5000,
            listingCount=1,
            totalQty=3,
            tiers=[(2500, 3)],
        )
        three_deals = ns.EvaluateItemDeals(three_piece, None, settings)
        self.assertIsNotNone(three_deals[1])
        self.assertEqual(int(three_deals[1].buyQty), 3)
        self.assertEqual(int(three_deals[1].netUnitProfit), 2500)
        self.assertEqual(int(three_deals[1].netProfit), 7500)

    def test_stackable_commodity_ignores_min_unit_profit(self):
        lua, ns = _load_goblin()
        settings = _use_v031_defaults(lua)
        linen = _agg(
            lua,
            itemID=2589,
            name="亚麻布",
            quality=1,
            classID=7,
            maxStack=20,
            vendorSellPrice=1500,
            listingCount=1,
            totalQty=20,
            tiers=[(1000, 20)],
        )
        self.assertFalse(bool(ns.IsNonStackable(linen)))
        deals = ns.EvaluateItemDeals(linen, None, settings)
        self.assertIsNotNone(deals[1])
        self.assertEqual(deals[1].kind, "VENDOR")
        self.assertEqual(int(deals[1].netUnitProfit), 500)
        self.assertEqual(int(deals[1].netProfit), 10000)

        essence = _agg(
            lua,
            itemID=10939,
            name="强效魔法精华",
            quality=2,
            classID=7,
            maxStack=20,
            vendorSellPrice=0,
            listingCount=6,
            totalQty=83,
            medianUnit=2000,
            tiers=[(1000, 83), (2000, 10)],
        )
        gap = ns.EvaluateItemDeals(essence, None, settings)
        self.assertIsNotNone(gap[1])
        self.assertEqual(gap[1].kind, "GAP")
        self.assertGreaterEqual(int(gap[1].netProfit), 5000)
        self.assertLess(int(gap[1].netUnitProfit), 2000)

    def test_stackable_below_min_profit_is_rejected(self):
        lua, ns = _load_goblin()
        settings = _use_v031_defaults(lua)
        linen = _agg(
            lua,
            itemID=2589,
            name="亚麻布",
            quality=1,
            classID=7,
            maxStack=20,
            vendorSellPrice=200,
            listingCount=1,
            totalQty=20,
            tiers=[(50, 20)],
        )
        vendor = ns.EvaluateVendorSweep(linen, settings)
        self.assertIsNotNone(vendor)
        self.assertEqual(int(vendor.netProfit), 3000)
        self.assertIsNone(ns.EvaluateItemDeals(linen, None, settings)[1])

    def test_disenchant_profit_gates_and_high_ev_pass(self):
        lua, ns = _load_goblin()
        settings = _use_v031_defaults(lua)
        mats = lua.table_from(
            {
                11176: _agg(lua, itemID=11176, name="梦境之尘", listingCount=4, totalQty=20, maxStack=20, tiers=[(10000, 20)]),
                11175: _agg(lua, itemID=11175, name="强效虚空精华", listingCount=4, totalQty=12, maxStack=20, tiers=[(20000, 12)]),
                11178: _agg(lua, itemID=11178, name="大块强光碎片", listingCount=4, totalQty=8, maxStack=20, tiers=[(40000, 8)]),
            }
        )
        armor_ev = 0.75 * 1.5 * 10000 + 0.20 * 1.5 * 20000 + 0.05 * 1.0 * 40000
        expected_net = int(armor_ev * 0.95)
        low_total = _agg(
            lua,
            itemID=7935,
            name="精制秘银胸甲",
            quality=2,
            classID=4,
            maxStack=1,
            itemLevel=48,
            listingCount=1,
            totalQty=1,
            vendorSellPrice=800,
            tiers=[(expected_net - 4000, 1)],
        )
        low_unit = _agg(
            lua,
            itemID=7936,
            name="精制秘银护腿",
            quality=2,
            classID=4,
            maxStack=1,
            itemLevel=48,
            listingCount=1,
            totalQty=1,
            vendorSellPrice=800,
            tiers=[(expected_net - 1500, 1)],
        )
        high_ev = _agg(
            lua,
            itemID=7937,
            name="精制秘银手套",
            quality=2,
            classID=4,
            maxStack=1,
            itemLevel=48,
            listingCount=1,
            totalQty=1,
            vendorSellPrice=800,
            tiers=[(expected_net - 6000, 1)],
        )
        self.assertIsNone(ns.EvaluateItemDeals(low_total, None, settings, mats)[1])
        self.assertIsNone(ns.EvaluateItemDeals(low_unit, None, settings, mats)[1])
        passed = ns.EvaluateItemDeals(high_ev, None, settings, mats)
        self.assertIsNotNone(passed[1])
        self.assertEqual(passed[1].kind, "DISENCHANT")
        self.assertGreaterEqual(int(passed[1].netProfit), 6000)

    def test_slash_minprofit_and_minunit_take_effect_immediately(self):
        lua, ns = _load_goblin()
        _use_v031_defaults(lua)
        handler = lua.globals().SlashCmdList["GOBLINFLIP"]
        handler("minprofit")
        handler("minunit")
        printed = [str(msg) for msg in lua.globals().printed.values()]
        self.assertTrue(any("最低总利润" in msg for msg in printed), printed)
        self.assertTrue(any("非堆叠单件利润" in msg for msg in printed), printed)
        handler("minprofit 10")
        handler("minunit 5")
        self.assertEqual(int(ns.db.minProfit), 1000)
        self.assertEqual(int(ns.db.minUnitProfit), 500)
        settings = ns.BuildArbitrageSettings(ns.db)
        pants = _agg(
            lua,
            itemID=4316,
            name="深红丝质马裤",
            quality=2,
            classID=4,
            maxStack=1,
            vendorSellPrice=2430,
            listingCount=1,
            totalQty=37,
            tiers=[(2404, 37)],
        )
        # 9银05铜 total still below 10银 after /gf minprofit 10
        self.assertIsNone(ns.EvaluateItemDeals(pants, None, settings)[1])
        handler("minprofit 9")
        settings = ns.BuildArbitrageSettings(ns.db)
        # total 905 >= 900, but 26铜/click still below minunit 5银
        self.assertIsNone(ns.EvaluateItemDeals(pants, None, settings)[1])
        handler("minunit 0")
        settings = ns.BuildArbitrageSettings(ns.db)
        deal = ns.EvaluateItemDeals(pants, None, settings)[1]
        self.assertIsNotNone(deal)
        self.assertEqual(deal.kind, "VENDOR")
        ns.lastAggregates = lua.table_from({4316: pants})
        ns.RecomputeDeals()
        self.assertGreaterEqual(len(ns.lastDeals), 1)

    def test_replicate_non_stackable_keeps_single_buyout(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            register_item(14512, "图样：信念外衣", 4, 15000, 9, 2, 62, 1)
            register_item(2772, "金矿石", 1, 250, 7, 7, 1, 20)
            replicate_items = {
                { name = "图样：信念外衣", count = 8, quality = 4, buyout = 30016, itemID = 14512 },
                { name = "金矿石", count = 3, quality = 1, buyout = 2697, itemID = 2772 },
            }
            getiteminfo_calls = 0
            """
        )
        ns.BeginAggregation()
        pattern = ns.ReadReplicateItem(0)
        ore = ns.ReadReplicateItem(1)
        self.assertIsNotNone(pattern)
        self.assertEqual(int(pattern.unitBuyout), 30016)
        self.assertNotEqual(int(pattern.unitBuyout), 3752)
        self.assertEqual(int(pattern.maxStack), 1)
        self.assertIsNotNone(ore)
        self.assertEqual(int(ore.unitBuyout), 899)
        self.assertEqual(int(ore.maxStack), 20)
        pattern_again = ns.ReadReplicateItem(0)
        self.assertEqual(int(pattern_again.unitBuyout), 30016)
        self.assertEqual(int(lua.globals().getiteminfo_calls), 2)

        ns.IngestListing(pattern)
        ns.FinalizeAggregates()
        ns.MergeLastSnapshot(ns.db, ns.scanState.aggregates, 1000, "replicate")
        self.assertEqual(int(ns.db.lastSnapshot[14512].maxStack), 1)
        self.assertEqual(int(ns.scanState.aggregates[14512].minUnit), 30016)

    def test_classid_fallback_marks_recipe_non_stackable(self):
        lua, ns = _load_goblin()
        recipe = lua.table_from({"classID": 9})
        cloth = lua.table_from({"classID": 7, "maxStack": 20})
        self.assertTrue(bool(ns.IsNonStackable(recipe)))
        self.assertFalse(bool(ns.IsNonStackable(cloth)))


class GoblinFlipPanelV031RuntimeTests(unittest.TestCase):
    def test_refresh_renders_four_deal_types_with_v031_defaults(self):
        lua, ns = _load_goblin_with_panel()
        settings = _use_v031_defaults(lua)
        lua.execute(
            """
            ns.lastDeals = {
                {
                    kind = "VENDOR", tag = "[卖店]", itemID = 2589, name = "亚麻布",
                    buyQty = 20, count = 20, totalCost = 20000, buyoutPrice = 20000,
                    unitBuyout = 1000, vendorSellPrice = 1500, netProfit = 10000, netUnitProfit = 500,
                    maxStack = 20, classID = 7, refUnit = 1500,
                },
                {
                    kind = "DISENCHANT", tag = "[拆魔]", itemID = 7935, name = "精制秘银胸甲",
                    buyQty = 1, count = 1, totalCost = 12287, buyoutPrice = 12287,
                    unitBuyout = 12287, itemLevel = 48, gearLabel = "绿甲",
                    expectedNet = 18287, netProfit = 6000, netUnitProfit = 6000, roiPct = 49,
                    maxStack = 1, classID = 4, refUnit = 18287,
                },
                {
                    kind = "GAP", tag = "[断层]", itemID = 2776, name = "金矿石",
                    buyQty = 8, count = 8, totalCost = 8000, buyoutPrice = 8000,
                    unitBuyout = 1000, nextWallPrice = 1800, sellPrice = 1799, netProfit = 5672,
                    netUnitProfit = 709, maxStack = 20, classID = 7,
                },
                {
                    kind = "SNIPE", tag = "[抄底]", itemID = 14512, name = "图样：信念外衣",
                    buyQty = 1, count = 1, totalCost = 4000, buyoutPrice = 4000,
                    unitBuyout = 4000, refUnit = 10000, sellPrice = 10000, netProfit = 5500,
                    netUnitProfit = 5500, maxStack = 1, classID = 9,
                },
            }
            """
        )
        lua.execute("ns:InitFlipPanel(); ns:ShowFlipPanel(); ns:RefreshFlipPanel()")
        self.assertEqual(int(settings.minProfit), 5000)
        self.assertEqual(int(settings.minUnitProfit), 2000)
        self.assertIsNotNone(ns.flipPanel)
        self.assertTrue(bool(ns.flipPanel.shown))

        def visible_rows():
            rows = []
            frames = lua.globals().created_frames
            for i in range(1, len(frames) + 1):
                frame = frames[i]
                if frame.deal is not None and bool(frame.shown):
                    rows.append(frame)
            return rows

        rows = visible_rows()
        self.assertEqual(len(rows), 4)
        line1 = [str(row.line1.text) for row in rows]
        self.assertTrue(any("[卖店]" in text and "亚麻布" in text for text in line1), line1)
        self.assertTrue(any("[拆魔]" in text and "精制秘银胸甲" in text for text in line1), line1)
        self.assertTrue(any("[断层]" in text and "金矿石" in text for text in line1), line1)
        self.assertTrue(any("[抄底]" in text and "图样：信念外衣" in text for text in line1), line1)
        self.assertFalse(bool(ns.flipPanel.emptyText.shown))
        tabs = ns.flipPanel.filterTabs
        self.assertEqual(len(tabs), 5)
        self.assertEqual([str(tabs[i].kind) for i in range(1, 6)], ["ALL", "VENDOR", "DISENCHANT", "GAP", "SNIPE"])

        lua.execute("ns.lastDeals = {}; ns:RefreshFlipPanel()")
        self.assertTrue(bool(ns.flipPanel.emptyText.shown))
        self.assertIn("/gf minprofit", str(ns.flipPanel.emptyText.text))
        self.assertEqual(len(visible_rows()), 0)


def _enable_browse_api(lua):
    lua.execute(
        """
        browse_query_called = 0
        browse_more_called = 0
        browse_full = false
        browse_results = {}
        getbrowse_calls = 0
        C_AuctionHouse.SendBrowseQuery = function(query)
            browse_query_called = (browse_query_called or 0) + 1
            browse_last_query = query
        end
        C_AuctionHouse.GetBrowseResults = function()
            getbrowse_calls = (getbrowse_calls or 0) + 1
            return browse_results
        end
        C_AuctionHouse.HasFullBrowseResults = function()
            return browse_full == true
        end
        C_AuctionHouse.RequestMoreBrowseResults = function()
            browse_more_called = (browse_more_called or 0) + 1
            if browse_page2 ~= nil then
                browse_results = browse_page2
                browse_full = true
            end
        end
        """
    )


class GoblinFlipV040BrowseAndGuardTests(unittest.TestCase):
    def test_browse_multipage_scan_uses_live_minprice_and_qty(self):
        lua, ns = _load_goblin()
        _enable_browse_api(lua)
        lua.execute(
            """
            C_AuctionHouse.SendSearchQuery = nil
            register_item(11176, "梦境之尘", 1, 0, 7, 5, 1, 20)
            register_item(11175, "强效虚空精华", 2, 0, 7, 5, 1, 20)
            register_item(11178, "大块强光碎片", 3, 0, 7, 5, 1, 20)
            register_item(2589, "亚麻布", 1, 25, 7, 5, 1, 20)
            register_item(7935, "精制秘银胸甲", 2, 800, 4, 4, 48, 1)
            browse_page1 = {
                { itemKey = { itemID = 11176, itemLevel = 0, itemSuffix = 0 }, minPrice = 3174, totalQuantity = 10252 },
                { itemKey = { itemID = 2589, itemLevel = 0, itemSuffix = 0 }, minPrice = 10, totalQuantity = 40 },
            }
            browse_page2 = {
                { itemKey = { itemID = 11176, itemLevel = 0, itemSuffix = 0 }, minPrice = 3174, totalQuantity = 10252 },
                { itemKey = { itemID = 2589, itemLevel = 0, itemSuffix = 0 }, minPrice = 10, totalQuantity = 40 },
                { itemKey = { itemID = 11175, itemLevel = 0, itemSuffix = 0 }, minPrice = 5000, totalQuantity = 12 },
                { itemKey = { itemID = 11178, itemLevel = 0, itemSuffix = 0 }, minPrice = 20000, totalQuantity = 8 },
                { itemKey = { itemID = 7935, itemLevel = 48, itemSuffix = 0 }, minPrice = 2000, totalQuantity = 1 },
            }
            browse_results = browse_page1
            browse_full = false
            """
        )
        self.assertTrue(bool(ns.HasBrowseScanAPI()))
        self.assertEqual(int(ns.GetScanCooldownRemaining()), 0)
        self.assertTrue(ns.StartFullScan())
        self.assertEqual(int(lua.globals().browse_query_called), 1)
        self.assertGreaterEqual(int(lua.globals().browse_more_called), 1)
        lua.execute("flush_timers(40)")
        dust = ns.lastAggregates[11176]
        self.assertEqual(int(dust.minUnit), 3174)
        self.assertEqual(int(dust.totalQty), 10252)
        self.assertEqual(str(dust.source), "browse")
        self.assertEqual(int(dust.tiers[1].price), 3174)
        self.assertEqual(int(dust.tiers[1].qty), 10252)
        self.assertIsNone(dust.tiers[2])
        kinds = [ns.lastDeals[i].kind for i in range(1, len(ns.lastDeals) + 1)]
        self.assertNotIn("VENDOR", kinds)
        self.assertNotIn("DISENCHANT", kinds)
        self.assertNotIn("SNIPE", kinds)
        self.assertNotIn("GAP", kinds)
        self.assertEqual(str(ns.db.lastSnapshot[11176].source), "browse")
        self.assertFalse(bool(ns.scanState.waiting))
        self.assertTrue(ns.StartFullScan())

    def test_hourly_price_history_dedupes_same_hour(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            register_item(2589, "亚麻布", 1, 25, 7, 5)
            """
        )
        ns.BeginAggregation()
        ns.IngestListing(
            lua.table_from(
                {
                    "itemID": 2589,
                    "name": "亚麻布",
                    "count": 10,
                    "quality": 1,
                    "buyoutPrice": 400,
                    "unitBuyout": 40,
                    "vendorSellPrice": 25,
                    "classID": 7,
                }
            )
        )
        aggregates = ns.FinalizeAggregates()
        for scan_at in (1000, 1100, 1200, 1300):
            ns.UpdatePriceHistory(ns.db, aggregates, scan_at)
        hist = ns.db.priceHistory[2589]
        samples = [int(hist.samples[i]) for i in range(1, len(hist.samples) + 1)]
        self.assertEqual(samples, [40])
        self.assertEqual(int(hist.seenScans), 1)
        self.assertEqual(int(hist.lastHourBucket), 0)

    def test_outlier_bait_wall_does_not_inflate_ref_unit(self):
        lua, ns = _load_goblin()
        samples = lua.table_from([70048, 64, 65, 66])
        ref = int(ns.ComputeConservativeRefUnit(samples))
        self.assertEqual(ref, 65)
        self.assertLess(ref, 1000)

    def test_snipe_rejects_single_sample_missing_tier2_and_tight_wall(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        book = _agg(
            lua,
            itemID=3661,
            name="被毁坏的书籍",
            quality=1,
            classID=15,
            listingCount=2,
            totalQty=2,
            medianUnit=7410000,
            tiers=[(5, 1), (7410000, 1)],
        )
        single = lua.table_from({"seenScans": 1, "medianUnit": 7410000})
        self.assertIsNone(ns.EvaluateSnipeDeal(book, single, settings))
        snapshot_only = _agg(
            lua,
            itemID=3661,
            name="被毁坏的书籍",
            quality=1,
            classID=15,
            listingCount=1,
            totalQty=1,
            medianUnit=7410000,
            tiers=[(5, 1)],
        )
        self.assertIsNone(ns.EvaluateSnipeDeal(snapshot_only, None, settings))

        liferoot = _agg(
            lua,
            itemID=3357,
            name="丧命草",
            quality=1,
            classID=7,
            listingCount=1,
            totalQty=20,
            medianUnit=2000,
            tiers=[(400, 20)],
        )
        history = lua.table_from({"seenScans": 3, "medianUnit": 2000})
        self.assertIsNone(ns.EvaluateSnipeDeal(liferoot, history, settings))

        mageweave = _agg(
            lua,
            itemID=4339,
            name="魔纹布卷",
            quality=1,
            classID=7,
            listingCount=2,
            totalQty=20,
            medianUnit=132000,
            maxStack=10,
            tiers=[(2148, 10), (2150, 10)],
        )
        wall_hist = lua.table_from({"seenScans": 3, "medianUnit": 132000})
        self.assertIsNone(ns.EvaluateSnipeDeal(mageweave, wall_hist, settings))

        genuine = _agg(
            lua,
            itemID=14001,
            name="真抄底配方",
            quality=2,
            classID=9,
            listingCount=2,
            totalQty=2,
            maxStack=1,
            medianUnit=10000,
            tiers=[(4000, 1), (9000, 1)],
        )
        deal = ns.EvaluateSnipeDeal(genuine, lua.table_from({"seenScans": 3, "medianUnit": 10000}), settings)
        self.assertIsNotNone(deal)
        self.assertEqual(deal.kind, "SNIPE")
        self.assertEqual(int(deal.sellPrice), 8999)

    def test_gap_and_snipe_exclude_green_armor_and_weapons(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        gun = _agg(
            lua,
            itemID=15325,
            name="震击猎枪",
            quality=2,
            classID=2,
            maxStack=1,
            listingCount=6,
            totalQty=12,
            medianUnit=20000,
            tiers=[(2000, 6), (8000, 6)],
        )
        robe = _agg(
            lua,
            itemID=3069,
            name="优美长袍",
            quality=2,
            classID=4,
            maxStack=1,
            listingCount=6,
            totalQty=12,
            medianUnit=20000,
            tiers=[(2000, 6), (8000, 6)],
        )
        history = lua.table_from({"seenScans": 3, "medianUnit": 20000})
        self.assertFalse(bool(gun.hasRandomSuffix))
        self.assertFalse(bool(robe.hasRandomSuffix))
        self.assertIsNone(ns.EvaluateGapDeal(gun, history, settings))
        self.assertIsNone(ns.EvaluateSnipeDeal(gun, history, settings))
        self.assertIsNone(ns.EvaluateGapDeal(robe, history, settings))
        self.assertIsNone(ns.EvaluateSnipeDeal(robe, history, settings))

    def test_gap_history_caps_lone_overpriced_tier2(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        item_agg = _agg(
            lua,
            itemID=2776,
            name="金矿石",
            listingCount=4,
            totalQty=12,
            medianUnit=1800,
            maxStack=20,
            classID=7,
            tiers=[(1000, 8), (5000, 4)],
        )
        history = lua.table_from({"seenScans": 2, "medianUnit": 1200})
        deal = ns.EvaluateGapDeal(item_agg, history, settings)
        self.assertIsNotNone(deal)
        self.assertLessEqual(int(deal.sellPrice), int(1200 * 1.5))
        self.assertLess(int(deal.sellPrice), 5000)

    def test_flip_panel_runtime_renders_v040(self):
        lua, ns = _load_goblin_with_panel()
        lua.execute(
            """
            ns.lastDeals = {
                {
                    kind = "VENDOR", tag = "[卖店]", itemID = 2589, name = "亚麻布",
                    buyQty = 20, count = 20, totalCost = 200, buyoutPrice = 200,
                    unitBuyout = 10, vendorSellPrice = 25, netProfit = 300, refUnit = 25,
                },
                {
                    kind = "DISENCHANT", tag = "[拆魔]", itemID = 7935, name = "精制秘银胸甲",
                    buyQty = 1, count = 1, totalCost = 2000, buyoutPrice = 2000,
                    unitBuyout = 2000, itemLevel = 48, gearLabel = "绿甲",
                    expectedNet = 9000, netProfit = 7000, roiPct = 350, refUnit = 9000,
                },
            }
            """
        )
        lua.execute("ns:InitFlipPanel(); ns:ShowFlipPanel(); ns:RefreshFlipPanel()")
        self.assertEqual(str(ns.ADDON_VER), "0.5.5")
        self.assertTrue(bool(ns.flipPanel.shown))
        self.assertIn("全服扫描", str(ns.flipPanel.scanBtn.label.text))
        rows = []
        frames = lua.globals().created_frames
        for i in range(1, len(frames) + 1):
            frame = frames[i]
            if frame.deal is not None and bool(frame.shown):
                rows.append(frame)
        line1 = [str(row.line1.text) for row in rows]
        self.assertTrue(any("[卖店]" in text and "亚麻布" in text for text in line1), line1)
        self.assertTrue(any("[拆魔]" in text and "精制秘银胸甲" in text for text in line1), line1)
        toc = (REPO_ROOT / "GoblinFlip" / "GoblinFlip.toc").read_text(encoding="utf-8")
        self.assertIn("## Version: 0.5.5", toc)


def _enable_incremental_browse_api(lua):
    lua.execute(
        """
        browse_query_called = 0
        browse_more_called = 0
        browse_full = false
        browse_results = {}
        browse_pages = {}
        browse_page_index = 0
        getbrowse_calls = 0
        C_AuctionHouse.SendBrowseQuery = function(query)
            browse_query_called = (browse_query_called or 0) + 1
            browse_last_query = query
        end
        C_AuctionHouse.GetBrowseResults = function()
            getbrowse_calls = (getbrowse_calls or 0) + 1
            return browse_results
        end
        C_AuctionHouse.HasFullBrowseResults = function()
            return browse_full == true
        end
        C_AuctionHouse.RequestMoreBrowseResults = function()
            browse_more_called = (browse_more_called or 0) + 1
        end
        function append_browse_page(page)
            for i = 1, #page do
                browse_results[#browse_results + 1] = page[i]
            end
        end
        """
    )


class GoblinFlipV041BrowsePerfTests(unittest.TestCase):
    def test_added_payload_ingests_5000_rows_without_quadratic_getiteminfo(self):
        lua, ns = _load_goblin()
        _enable_incremental_browse_api(lua)
        lua.execute(
            """
            browse_pages = {}
            for page = 1, 100 do
                local rows = {}
                for i = 1, 50 do
                    local itemID = 20000 + (page - 1) * 50 + i
                    register_item(itemID, "浏览物品" .. itemID, 1, 20, 7, 5, 1, 20)
                    rows[i] = {
                        itemKey = { itemID = itemID, itemLevel = 0, itemSuffix = 0 },
                        minPrice = 100 + i,
                        totalQuantity = 2,
                    }
                end
                browse_pages[page] = rows
            end
            browse_results = {}
            append_browse_page(browse_pages[1])
            browse_full = false
            getiteminfo_calls = 0
            getbrowse_calls = 0
            """
        )
        ns.InitScanner()
        self.assertTrue(ns.StartFullScan())
        self.assertEqual(int(ns.scanState.browseIngestedCount), 50)
        self.assertEqual(int(ns.scanState.browseKindCount), 50)
        frame = ns.scannerFrame
        for page in range(2, 101):
            lua.execute(
                f"""
                append_browse_page(browse_pages[{page}])
                if {page} == 100 then
                    browse_full = true
                end
                """
            )
            added = lua.globals().browse_pages[page]
            before_getbrowse = int(lua.globals().getbrowse_calls)
            frame.scripts["OnEvent"](frame, "AUCTION_HOUSE_BROWSE_RESULTS_ADDED", added)
            self.assertEqual(int(lua.globals().getbrowse_calls), before_getbrowse)
        lua.execute("flush_timers(40)")
        self.assertEqual(int(ns.scanState.browseIngestedCount), 5000)
        self.assertLessEqual(int(lua.globals().getiteminfo_calls), 5000)
        self.assertEqual(int(ns.lastAggregates[20001].listingCount), 1)
        self.assertEqual(int(ns.lastAggregates[25000].minUnit), 150)
        self.assertFalse(bool(ns.scanState.waiting))
        self.assertFalse(bool(ns.scanState.processing))
        self.assertTrue(bool(lua.globals().browse_full))

    def test_added_nil_payload_ingests_only_tail_slice(self):
        lua, ns = _load_goblin()
        _enable_incremental_browse_api(lua)
        lua.execute(
            """
            register_item(2589, "亚麻布", 1, 25, 7, 5)
            register_item(2592, "毛料", 1, 30, 7, 5)
            register_item(4306, "丝绸", 1, 150, 7, 5)
            browse_page1 = {
                { itemKey = { itemID = 2589, itemLevel = 0, itemSuffix = 0 }, minPrice = 10, totalQuantity = 20 },
                { itemKey = { itemID = 2592, itemLevel = 0, itemSuffix = 0 }, minPrice = 20, totalQuantity = 10 },
            }
            browse_page2_tail = {
                { itemKey = { itemID = 4306, itemLevel = 0, itemSuffix = 0 }, minPrice = 40, totalQuantity = 8 },
            }
            browse_results = {}
            append_browse_page(browse_page1)
            browse_full = false
            getiteminfo_calls = 0
            """
        )
        ns.InitScanner()
        self.assertTrue(ns.StartFullScan())
        self.assertEqual(int(ns.scanState.browseIngestedCount), 2)
        first_calls = int(lua.globals().getiteminfo_calls)
        self.assertEqual(first_calls, 2)
        lua.execute("append_browse_page(browse_page2_tail)")
        frame = ns.scannerFrame
        frame.scripts["OnEvent"](frame, "AUCTION_HOUSE_BROWSE_RESULTS_ADDED", None)
        self.assertEqual(int(ns.scanState.browseIngestedCount), 3)
        self.assertEqual(int(lua.globals().getiteminfo_calls), 3)
        self.assertEqual(int(ns.scanState.aggregates[2589].listingCount), 1)
        self.assertEqual(int(ns.scanState.aggregates[4306].minUnit), 40)
        lua.execute("browse_full = true")
        ns.OnBrowseResultsPoll()
        lua.execute("flush_timers(20)")
        self.assertEqual(int(ns.lastAggregates[2589].listingCount), 1)
        self.assertEqual(int(lua.globals().getiteminfo_calls), 3)

    def test_throttle_and_poll_do_not_rebuild_or_recall_getiteminfo(self):
        lua, ns = _load_goblin()
        _enable_incremental_browse_api(lua)
        lua.execute(
            """
            register_item(2589, "亚麻布", 1, 25, 7, 5)
            register_item(2592, "毛料", 1, 30, 7, 5)
            browse_page1 = {
                { itemKey = { itemID = 2589, itemLevel = 0, itemSuffix = 0 }, minPrice = 10, totalQuantity = 20 },
                { itemKey = { itemID = 2592, itemLevel = 0, itemSuffix = 0 }, minPrice = 20, totalQuantity = 10 },
            }
            browse_results = {}
            append_browse_page(browse_page1)
            browse_full = false
            getiteminfo_calls = 0
            """
        )
        ns.InitScanner()
        self.assertTrue(ns.StartFullScan())
        calls_after_start = int(lua.globals().getiteminfo_calls)
        lua.execute(
            """
            ns.scanState.aggregates._rebuildMark = 41
            ns.scanState.itemMetaCache._rebuildMark = 42
            """
        )
        frame = ns.scannerFrame
        frame.scripts["OnEvent"](frame, "AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
        ns.OnBrowseResultsPoll()
        self.assertEqual(int(lua.globals().getiteminfo_calls), calls_after_start)
        self.assertEqual(int(ns.scanState.aggregates._rebuildMark), 41)
        self.assertEqual(int(ns.scanState.itemMetaCache._rebuildMark), 42)
        self.assertEqual(int(ns.scanState.aggregates[2589].listingCount), 1)
        self.assertEqual(int(ns.scanState.browseIngestedCount), 2)
        self.assertTrue(bool(ns.scanState.waiting))
        self.assertEqual(float(ns.BROWSE_POLL_SEC), 0.25)

    def test_getiteminfo_received_during_browse_wait_does_not_publish(self):
        lua, ns = _load_goblin()
        _enable_incremental_browse_api(lua)
        lua.execute(
            """
            register_item(2589, "亚麻布", 1, 25, 7, 5)
            browse_page1 = {
                { itemKey = { itemID = 2589, itemLevel = 0, itemSuffix = 0 }, minPrice = 10, totalQuantity = 20 },
            }
            browse_results = {}
            append_browse_page(browse_page1)
            browse_full = false
            publish_calls = 0
            local original = ns.RecomputeDeals
            ns.RecomputeDeals = function(...)
                publish_calls = (publish_calls or 0) + 1
                return original(...)
            end
            """
        )
        ns.InitScanner()
        self.assertTrue(ns.StartFullScan())
        self.assertTrue(bool(ns.scanState.waiting))
        lua.globals().ns.scanState.pendingItems[2589] = True
        frame = ns.scannerFrame
        for _ in range(50):
            frame.scripts["OnEvent"](frame, "GET_ITEM_INFO_RECEIVED", 2589, True)
        self.assertEqual(int(lua.globals().publish_calls), 0)
        self.assertTrue(bool(ns.scanState.waiting))


def _deal_kinds(ns):
    deals = ns.lastDeals or {}
    return [deals[i].kind for i in range(1, len(deals) + 1)]


def _deal_item_ids(ns, kind=None):
    deals = ns.lastDeals or {}
    ids = []
    for i in range(1, len(deals) + 1):
        deal = deals[i]
        if kind is None or deal.kind == kind:
            ids.append(int(deal.itemID))
    return ids


def _candidate_ids(candidates):
    return [int(candidates[i]) for i in range(1, len(candidates) + 1)]


def _flush_pending_once(lua):
    lua.execute(
        """
        local pending = timers
        timers = {}
        for i = 1, #pending do
            pending[i]()
        end
        """
    )


def _flush_until_verify_running(lua, ns, limit=80):
    for _ in range(limit):
        if bool(ns.IsWatchlistScanRunning()):
            return True
        if len(list(lua.globals().timers.values())) == 0:
            break
        _flush_pending_once(lua)
    return bool(ns.IsWatchlistScanRunning())


class GoblinFlipV042BrowseVerifyTests(unittest.TestCase):
    def test_collect_candidates_priority_filters_dedupe_and_cap(self):
        lua, ns = _load_goblin()
        settings = _use_v031_defaults(lua)
        aggregates = lua.table_from(
            {
                2589: _agg(
                    lua,
                    itemID=2589,
                    name="亚麻布",
                    quality=1,
                    classID=7,
                    maxStack=20,
                    vendorSellPrice=1500,
                    listingCount=1,
                    totalQty=20,
                    tiers=[(1000, 20)],
                ),
                2590: _agg(
                    lua,
                    itemID=2590,
                    name="廉价布",
                    quality=1,
                    classID=7,
                    maxStack=20,
                    vendorSellPrice=400,
                    listingCount=1,
                    totalQty=20,
                    tiers=[(100, 20)],
                ),
                7935: _agg(
                    lua,
                    itemID=7935,
                    name="精制秘银胸甲",
                    quality=2,
                    classID=4,
                    maxStack=1,
                    itemLevel=48,
                    listingCount=1,
                    totalQty=1,
                    vendorSellPrice=800,
                    tiers=[(12000, 1)],
                ),
                15325: _agg(
                    lua,
                    itemID=15325,
                    name="震击猎枪",
                    quality=2,
                    classID=2,
                    maxStack=1,
                    listingCount=1,
                    totalQty=1,
                    medianUnit=20000,
                    tiers=[(2000, 1)],
                ),
                4306: _agg(
                    lua,
                    itemID=4306,
                    name="真抄底配方",
                    quality=2,
                    classID=9,
                    maxStack=1,
                    listingCount=1,
                    totalQty=1,
                    medianUnit=10000,
                    tiers=[(4000, 1)],
                ),
                4307: _agg(
                    lua,
                    itemID=4307,
                    name="样本不足配方",
                    quality=2,
                    classID=9,
                    maxStack=1,
                    listingCount=1,
                    totalQty=1,
                    medianUnit=10000,
                    tiers=[(4000, 1)],
                ),
                11176: _agg(lua, itemID=11176, name="梦境之尘", listingCount=4, totalQty=20, maxStack=20, tiers=[(10000, 20)]),
                11175: _agg(lua, itemID=11175, name="强效虚空精华", listingCount=4, totalQty=12, maxStack=20, tiers=[(20000, 12)]),
                11178: _agg(lua, itemID=11178, name="大块强光碎片", listingCount=4, totalQty=8, maxStack=20, tiers=[(40000, 8)]),
            }
        )
        history = lua.table_from(
            {
                4306: lua.table_from({"samples": lua.table_from([10000, 10000, 10000]), "seenScans": 3, "medianUnit": 10000}),
                4307: lua.table_from({"samples": lua.table_from([10000, 10000]), "seenScans": 2, "medianUnit": 10000}),
                15325: lua.table_from({"samples": lua.table_from([20000, 20000, 20000]), "seenScans": 3, "medianUnit": 20000}),
                2589: lua.table_from({"samples": lua.table_from([1500, 1500, 1500]), "seenScans": 3, "medianUnit": 1500}),
            }
        )
        candidates = ns.CollectBrowseVerifyCandidates(aggregates, history, settings)
        ids = _candidate_ids(candidates)
        self.assertEqual(int(ns.MAX_VERIFY_CANDIDATES), 80)
        self.assertIn(2589, ids)
        self.assertIn(2590, ids)
        self.assertIn(7935, ids)
        self.assertIn(4306, ids)
        self.assertNotIn(15325, ids)
        self.assertNotIn(4307, ids)
        self.assertEqual(len(ids), len(set(ids)))
        self.assertLess(ids.index(2589), ids.index(7935))
        self.assertLess(ids.index(2590), ids.index(7935))
        self.assertLess(ids.index(7935), ids.index(4306))
        self.assertLess(ids.index(2589), ids.index(2590))

        cap_aggs = {}
        for i in range(1, 91):
            item_id = 30000 + i
            cap_aggs[item_id] = _agg(
                lua,
                itemID=item_id,
                name="卖店候选" + str(i),
                quality=1,
                classID=7,
                maxStack=20,
                vendorSellPrice=2000,
                listingCount=1,
                totalQty=20,
                tiers=[(1000, 20)],
            )
        capped = ns.CollectBrowseVerifyCandidates(lua.table_from(cap_aggs), lua.table_from({}), settings)
        self.assertEqual(len(capped), 80)

    def test_browse_verify_removes_bid_only_fake_vendor(self):
        lua, ns = _load_goblin()
        _use_v031_defaults(lua)
        _enable_browse_api(lua)
        lua.execute(
            """
            register_item(2589, "亚麻布", 1, 1500, 7, 5, 1, 20)
            browse_results = {
                { itemKey = { itemID = 2589, itemLevel = 0, itemSuffix = 0 }, minPrice = 1000, totalQuantity = 20 },
            }
            browse_full = true
            commodity_results[2589] = {}
            item_results[2589] = {}
            """
        )
        self.assertTrue(ns.StartFullScan())
        self.assertTrue(_flush_until_verify_running(lua, ns))
        self.assertEqual(str(ns.watchState.mode), "verify")
        self.assertNotIn(2589, _deal_item_ids(ns, "VENDOR"))
        ns.OnWatchlistSearchResult(2589, None)
        lua.execute("flush_timers(10)")
        self.assertFalse(bool(ns.IsWatchlistScanRunning()))
        self.assertIsNone(ns.lastAggregates[2589])
        self.assertNotIn(2589, _deal_item_ids(ns))
        printed = [str(msg) for msg in lua.globals().printed.values()]
        self.assertTrue(any("开始精准复核" in msg for msg in printed), printed)
        self.assertTrue(any("全服复核完成" in msg for msg in printed), printed)

    def test_browse_verify_removes_thin_one_unit_vendor(self):
        lua, ns = _load_goblin()
        _use_v031_defaults(lua)
        _enable_browse_api(lua)
        lua.execute(
            """
            register_item(2589, "亚麻布", 1, 1500, 7, 5, 1, 20)
            browse_results = {
                { itemKey = { itemID = 2589, itemLevel = 0, itemSuffix = 0 }, minPrice = 1000, totalQuantity = 50 },
            }
            browse_full = true
            commodity_results[2589] = {
                { unitPrice = 1000, quantity = 1 },
            }
            """
        )
        self.assertTrue(ns.StartFullScan())
        self.assertTrue(_flush_until_verify_running(lua, ns))
        self.assertNotIn(2589, _deal_item_ids(ns, "VENDOR"))
        ns.OnWatchlistSearchResult(2589, None)
        lua.execute("flush_timers(10)")
        self.assertFalse(bool(ns.IsWatchlistScanRunning()))
        self.assertEqual(int(ns.lastAggregates[2589].totalQty), 1)
        self.assertEqual(str(ns.lastAggregates[2589].source), "verify")
        self.assertEqual(int(ns.lastAggregates[2589].tiers[1].qty), 1)
        vendor = ns.EvaluateVendorSweep(ns.lastAggregates[2589], ns.BuildArbitrageSettings(ns.db))
        self.assertIsNotNone(vendor)
        self.assertLess(int(vendor.netProfit), 5000)
        self.assertNotIn(2589, _deal_item_ids(ns, "VENDOR"))

    def test_browse_verify_promotes_snipe_and_gap(self):
        lua, ns = _load_goblin()
        _use_v031_defaults(lua)
        _enable_browse_api(lua)
        lua.execute(
            """
            register_item(14001, "真抄底配方", 2, 100, 9, 0, 1, 1)
            ns.db.priceHistory[14001] = {
                samples = {10000, 10000, 10000},
                medianUnit = 10000,
                seenScans = 3,
                lastScanAt = 1,
            }
            browse_results = {
                { itemKey = { itemID = 14001, itemLevel = 1, itemSuffix = 0 }, minPrice = 3000, totalQuantity = 2 },
            }
            browse_full = true
            commodity_results[14001] = {}
            item_results[14001] = {
                { buyoutAmount = 3000, quantity = 1, itemKey = { itemID = 14001, itemSuffix = 0 } },
                { buyoutAmount = 9000, quantity = 1, itemKey = { itemID = 14001, itemSuffix = 0 } },
            }
            """
        )
        self.assertTrue(ns.StartFullScan())
        self.assertTrue(_flush_until_verify_running(lua, ns))
        kinds_before = _deal_kinds(ns)
        self.assertNotIn("SNIPE", kinds_before)
        self.assertNotIn("GAP", kinds_before)
        ns.OnWatchlistSearchResult(14001, None)
        lua.execute("flush_timers(10)")
        self.assertFalse(bool(ns.IsWatchlistScanRunning()))
        self.assertEqual(int(ns.lastAggregates[14001].tiers[1].price), 3000)
        self.assertEqual(int(ns.lastAggregates[14001].tiers[2].price), 9000)
        kinds = _deal_kinds(ns)
        self.assertTrue("SNIPE" in kinds or "GAP" in kinds, kinds)
        self.assertIn(14001, _deal_item_ids(ns))

    def test_stop_verify_publishes_partial_verified_deals(self):
        lua, ns = _load_goblin()
        _use_v031_defaults(lua)
        _enable_browse_api(lua)
        lua.execute(
            """
            scan_status = ""
            ns.SetScanStatus = function(_, text) scan_status = text end
            register_item(2589, "亚麻布", 1, 1500, 7, 5, 1, 20)
            register_item(2592, "毛料", 1, 1800, 7, 5, 1, 20)
            browse_results = {
                { itemKey = { itemID = 2589, itemLevel = 0, itemSuffix = 0 }, minPrice = 1000, totalQuantity = 20 },
                { itemKey = { itemID = 2592, itemLevel = 0, itemSuffix = 0 }, minPrice = 1200, totalQuantity = 20 },
            }
            browse_full = true
            commodity_results[2589] = {
                { unitPrice = 1000, quantity = 20 },
            }
            commodity_results[2592] = {
                { unitPrice = 1200, quantity = 20 },
            }
            """
        )
        self.assertTrue(ns.StartFullScan())
        self.assertTrue(_flush_until_verify_running(lua, ns))
        self.assertIn("精准复核中", str(lua.globals().scan_status))
        first_id = int(ns.watchState.currentItemID)
        other_id = 2592 if first_id == 2589 else 2589
        ns.OnWatchlistSearchResult(first_id, None)
        self.assertTrue(bool(ns.IsWatchlistScanRunning()))
        self.assertTrue(ns.StopWatchlistScan())
        self.assertFalse(bool(ns.IsWatchlistScanRunning()))
        self.assertEqual(str(ns.lastAggregates[first_id].source), "verify")
        self.assertIn(first_id, _deal_item_ids(ns, "VENDOR"))
        self.assertNotIn(other_id, _deal_item_ids(ns, "VENDOR"))
        printed = [str(msg) for msg in lua.globals().printed.values()]
        self.assertTrue(any("已停止精准复核" in msg for msg in printed), printed)

    def test_browse_complete_without_precise_api_finishes_immediately(self):
        lua, ns = _load_goblin()
        _enable_browse_api(lua)
        lua.execute(
            """
            register_item(2589, "亚麻布", 1, 1500, 7, 5, 1, 20)
            browse_results = {
                { itemKey = { itemID = 2589, itemLevel = 0, itemSuffix = 0 }, minPrice = 1000, totalQuantity = 20 },
            }
            browse_full = true
            C_AuctionHouse.SendSearchQuery = nil
            """
        )
        self.assertFalse(bool(ns.HasPreciseSearchAPI()))
        self.assertTrue(ns.StartFullScan())
        lua.execute("flush_timers(20)")
        self.assertFalse(bool(ns.scanState.waiting))
        self.assertFalse(bool(ns.scanState.processing))
        self.assertFalse(bool(ns.IsWatchlistScanRunning()))
        self.assertEqual(str(ns.lastAggregates[2589].source), "browse")
        self.assertNotIn(2589, _deal_item_ids(ns, "VENDOR"))
        printed = [str(msg) for msg in lua.globals().printed.values()]
        self.assertTrue(any("扫描完成" in msg for msg in printed), printed)
        self.assertFalse(any("精准复核" in msg for msg in printed), printed)


class GoblinFlipV043NonVendorTests(unittest.TestCase):
    def test_blind_powder_is_excluded_from_vendor_and_verify_candidates(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        blind = _agg(
            lua,
            itemID=5530,
            name="致盲粉",
            quality=1,
            classID=0,
            maxStack=20,
            vendorSellPrice=125,
            listingCount=1,
            totalQty=20,
            tiers=[(88, 20)],
        )
        linen = _agg(
            lua,
            itemID=2589,
            name="亚麻布",
            quality=1,
            classID=7,
            maxStack=20,
            vendorSellPrice=125,
            listingCount=1,
            totalQty=20,
            tiers=[(88, 20)],
        )
        self.assertTrue(bool(ns.IsNonVendorItem(5530, ns.db, blind)))
        self.assertIsNone(ns.EvaluateVendorSweep(blind, settings))
        self.assertIsNotNone(ns.EvaluateVendorSweep(linen, settings))
        aggregates = lua.table_from({5530: blind, 2589: linen})
        candidates = ns.CollectBrowseVerifyCandidates(aggregates, lua.table_from({}), settings)
        ids = _candidate_ids(candidates)
        self.assertNotIn(5530, ids)
        self.assertIn(2589, ids)

    def test_bind_on_pickup_is_excluded_from_vendor_deal(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        bop = _agg(
            lua,
            itemID=19019,
            name="雷霆之怒",
            quality=5,
            classID=2,
            maxStack=1,
            bindType=1,
            vendorSellPrice=125,
            listingCount=1,
            totalQty=20,
            tiers=[(88, 20)],
        )
        self.assertTrue(bool(ns.IsNonVendorItem(19019, ns.db, bop)))
        self.assertIsNone(ns.EvaluateVendorSweep(bop, settings))
        lua.execute('register_item(19019, "雷霆之怒", 5, 125, 2, 7, 80, 1, 1)')
        meta, pending = ns.LookupItemMeta(19019)
        self.assertFalse(bool(pending))
        self.assertEqual(int(meta.bindType), 1)
        self.assertEqual(int(meta.vendorSellPrice), 125)

    def test_slash_novendor_persists_and_filters_vendor_deals(self):
        lua, ns = _load_goblin()
        handler = lua.globals().SlashCmdList["GOBLINFLIP"]
        item_agg = _agg(
            lua,
            itemID=12345,
            name="测试卖店货",
            quality=1,
            classID=7,
            maxStack=20,
            vendorSellPrice=125,
            listingCount=1,
            totalQty=20,
            tiers=[(88, 20)],
        )
        ns.lastAggregates = lua.table_from({12345: item_agg})
        ns.RecomputeDeals()
        self.assertIn(12345, _deal_item_ids(ns, "VENDOR"))
        handler("novendor 12345")
        self.assertTrue(bool(ns.db.nonVendorItems[12345]))
        self.assertNotIn(12345, _deal_item_ids(ns, "VENDOR"))
        handler("novendor list")
        printed = [str(msg) for msg in lua.globals().printed.values()]
        self.assertTrue(any("5530" in msg for msg in printed), printed)
        self.assertTrue(any("12345" in msg for msg in printed), printed)
        handler("novendor del 12345")
        self.assertFalse(bool(ns.db.nonVendorItems[12345]))
        self.assertIn(12345, _deal_item_ids(ns, "VENDOR"))
        handler("help")
        printed = [str(msg) for msg in lua.globals().printed.values()]
        self.assertTrue(any("/gf novendor <物品ID>" in msg for msg in printed), printed)
        handler("novendor del 5530")
        printed = [str(msg) for msg in lua.globals().printed.values()]
        self.assertTrue(any("内置不可卖店" in msg for msg in printed), printed)
        self.assertTrue(bool(ns.IsNonVendorItem(5530, ns.db, None)))


class GoblinFlipV045BrowseVendorGuardTests(unittest.TestCase):
    def test_malachite_unverified_browse_emits_no_vendor_and_is_verified(self):
        lua, ns = _load_goblin()
        settings = _use_v031_defaults(lua)
        browse = _agg(
            lua,
            itemID=774,
            name="孔雀石",
            quality=1,
            classID=7,
            maxStack=20,
            vendorSellPrice=15,
            listingCount=1,
            totalQty=2326,
            source="browse",
            tiers=[(10, 2326)],
        )
        self.assertIsNone(ns.EvaluateVendorSweep(browse, settings))
        deals = ns.EvaluateScan(lua.table_from({774: browse}), lua.table_from({}), settings)
        self.assertEqual(len(deals), 0)
        candidates = ns.CollectBrowseVerifyCandidates(lua.table_from({774: browse}), lua.table_from({}), settings)
        self.assertIn(774, _candidate_ids(candidates))

        verified = _agg(
            lua,
            itemID=774,
            name="孔雀石",
            quality=1,
            classID=7,
            maxStack=20,
            vendorSellPrice=15,
            listingCount=2,
            totalQty=622,
            source="verify",
            tiers=[(10, 24), (15, 598)],
        )
        sweep = ns.EvaluateVendorSweep(verified, settings)
        self.assertIsNotNone(sweep)
        self.assertEqual(int(sweep.buyQty), 24)
        self.assertEqual(int(sweep.netProfit), 120)
        verified_deals = ns.EvaluateScan(lua.table_from({774: verified}), lua.table_from({}), settings)
        self.assertEqual(len(verified_deals), 0)

    def test_verified_vendor_uses_real_below_vendor_qty(self):
        lua, ns = _load_goblin()
        settings = _use_v031_defaults(lua)
        verified = _agg(
            lua,
            itemID=774,
            name="孔雀石",
            quality=1,
            classID=7,
            maxStack=20,
            vendorSellPrice=15,
            listingCount=2,
            totalQty=2000,
            source="verify",
            tiers=[(10, 1500), (15, 500)],
        )
        deals = ns.EvaluateScan(lua.table_from({774: verified}), lua.table_from({}), settings)
        self.assertEqual(len(deals), 1)
        self.assertEqual(deals[1].kind, "VENDOR")
        self.assertEqual(str(deals[1].tag), "[卖店]")
        self.assertEqual(int(deals[1].buyQty), 1500)
        self.assertEqual(int(deals[1].netProfit), 7500)

    def test_unverified_browse_disenchant_blocked_until_verified(self):
        lua, ns = _load_goblin()
        settings = _use_v031_defaults(lua)
        mats = lua.table_from(
            {
                11176: _agg(lua, itemID=11176, name="梦境之尘", listingCount=4, totalQty=20, tiers=[(10000, 20)]),
                11175: _agg(lua, itemID=11175, name="强效虚空精华", listingCount=4, totalQty=12, tiers=[(20000, 12)]),
                11178: _agg(lua, itemID=11178, name="大块强光碎片", listingCount=4, totalQty=8, tiers=[(40000, 8)]),
            }
        )
        browse = _agg(
            lua,
            itemID=7935,
            name="精制秘银胸甲",
            quality=2,
            classID=4,
            maxStack=1,
            itemLevel=48,
            listingCount=1,
            totalQty=1,
            vendorSellPrice=800,
            source="browse",
            tiers=[(2000, 1)],
        )
        self.assertIsNone(ns.EvaluateDisenchantDeal(browse, settings, mats))
        scan_aggs = lua.table_from({7935: browse})
        for mat_id in (11176, 11175, 11178):
            scan_aggs[mat_id] = mats[mat_id]
        deals = ns.EvaluateScan(scan_aggs, lua.table_from({}), settings)
        kinds = [deals[i].kind for i in range(1, len(deals) + 1)]
        self.assertNotIn("DISENCHANT", kinds)
        candidates = ns.CollectBrowseVerifyCandidates(scan_aggs, lua.table_from({}), settings)
        self.assertIn(7935, _candidate_ids(candidates))

        verified = _agg(
            lua,
            itemID=7935,
            name="精制秘银胸甲",
            quality=2,
            classID=4,
            maxStack=1,
            itemLevel=48,
            listingCount=1,
            totalQty=1,
            vendorSellPrice=800,
            source="verify",
            tiers=[(2000, 1)],
        )
        deal = ns.EvaluateDisenchantDeal(verified, settings, mats)
        self.assertIsNotNone(deal)
        self.assertEqual(deal.kind, "DISENCHANT")
        scan_aggs[7935] = verified
        verified_deals = ns.EvaluateScan(scan_aggs, lua.table_from({}), settings)
        verified_kinds = [verified_deals[i].kind for i in range(1, len(verified_deals) + 1)]
        self.assertIn("DISENCHANT", verified_kinds)

    def test_browse_verify_malachite_search_rejects_thin_cheap_tier(self):
        lua, ns = _load_goblin()
        _use_v031_defaults(lua)
        _enable_browse_api(lua)
        lua.execute(
            """
            register_item(774, "孔雀石", 1, 15, 7, 4, 1, 20)
            browse_results = {
                { itemKey = { itemID = 774, itemLevel = 0, itemSuffix = 0 }, minPrice = 10, totalQuantity = 2326 },
            }
            browse_full = true
            commodity_results[774] = {
                { unitPrice = 10, quantity = 24 },
                { unitPrice = 15, quantity = 598 },
            }
            """
        )
        self.assertTrue(ns.StartFullScan())
        self.assertTrue(_flush_until_verify_running(lua, ns))
        self.assertEqual(str(ns.lastAggregates[774].source), "browse")
        self.assertNotIn(774, _deal_item_ids(ns, "VENDOR"))
        ns.OnWatchlistSearchResult(774, None)
        lua.execute("flush_timers(10)")
        self.assertFalse(bool(ns.IsWatchlistScanRunning()))
        self.assertEqual(str(ns.lastAggregates[774].source), "verify")
        self.assertEqual(int(ns.lastAggregates[774].tiers[1].price), 10)
        self.assertEqual(int(ns.lastAggregates[774].tiers[1].qty), 24)
        self.assertEqual(int(ns.lastAggregates[774].tiers[2].price), 15)
        sweep = ns.EvaluateVendorSweep(ns.lastAggregates[774], ns.BuildArbitrageSettings(ns.db))
        self.assertIsNotNone(sweep)
        self.assertEqual(int(sweep.netProfit), 120)
        self.assertNotIn(774, _deal_item_ids(ns, "VENDOR"))


class GoblinFlipV046StreamingDealTests(unittest.TestCase):
    def test_evaluate_single_item_and_upsert_match_full_scan_rules(self):
        lua, ns = _load_goblin()
        settings = _use_v031_defaults(lua)
        vendor = _agg(
            lua,
            itemID=2589,
            name="亚麻布",
            quality=1,
            classID=7,
            maxStack=20,
            vendorSellPrice=1500,
            listingCount=1,
            totalQty=20,
            source="verify",
            tiers=[(1000, 20)],
        )
        thin = _agg(
            lua,
            itemID=774,
            name="孔雀石",
            quality=1,
            classID=7,
            maxStack=20,
            vendorSellPrice=15,
            listingCount=2,
            totalQty=622,
            source="verify",
            tiers=[(10, 24), (15, 598)],
        )
        gap = _agg(
            lua,
            itemID=2776,
            name="金矿石",
            quality=1,
            classID=7,
            maxStack=20,
            vendorSellPrice=50,
            listingCount=2,
            totalQty=13,
            medianUnit=1800,
            source="watchlist",
            tiers=[(1000, 8), (1800, 5)],
        )
        history = lua.table_from({})
        ns.lastAggregates = lua.table_from({2589: vendor, 774: thin, 2776: gap})
        vendor_deal = ns.EvaluateSingleItemDeal(vendor, history, settings)
        self.assertIsNotNone(vendor_deal)
        self.assertEqual(str(vendor_deal.kind), "VENDOR")
        self.assertIsNone(ns.EvaluateSingleItemDeal(thin, history, settings))
        gap_deal = ns.EvaluateSingleItemDeal(gap, history, settings)
        self.assertIsNotNone(gap_deal)
        self.assertEqual(str(gap_deal.kind), "GAP")

        deals = lua.table_from([])
        self.assertFalse(bool(ns.UpsertStreamedDeal(deals, 774, None)))
        self.assertTrue(bool(ns.UpsertStreamedDeal(deals, 2776, gap_deal)))
        self.assertTrue(bool(ns.UpsertStreamedDeal(deals, 2589, vendor_deal)))
        self.assertEqual(str(deals[1].kind), "VENDOR")
        self.assertEqual(int(deals[1].itemID), 2589)
        self.assertEqual(str(deals[2].kind), "GAP")
        self.assertTrue(bool(ns.UpsertStreamedDeal(deals, 2589, None)))
        self.assertEqual(len(deals), 1)
        self.assertEqual(int(deals[1].itemID), 2776)
        self.assertFalse(bool(ns.UpsertStreamedDeal(deals, 2589, None)))

    def test_verify_streams_first_vendor_before_later_candidates_finish(self):
        lua, ns = _load_goblin()
        _use_v031_defaults(lua)
        lua.execute(
            """
            refresh_count = 0
            ns.RefreshFlipPanel = function()
                refresh_count = (refresh_count or 0) + 1
            end
            register_item(2589, "亚麻布", 1, 1500, 7, 5, 1, 20)
            register_item(774, "孔雀石", 1, 15, 7, 4, 1, 20)
            register_item(2592, "毛料", 1, 1800, 7, 5, 1, 20)
            commodity_results[2589] = {
                { unitPrice = 1000, quantity = 20 },
            }
            commodity_results[774] = {
                { unitPrice = 10, quantity = 24 },
                { unitPrice = 15, quantity = 598 },
            }
            commodity_results[2592] = {
                { unitPrice = 1200, quantity = 20 },
            }
            """
        )
        self.assertTrue(ns.StartCandidateVerifyScan(lua.table_from([2589, 774, 2592])))
        self.assertTrue(bool(ns.IsWatchlistScanRunning()))
        self.assertEqual(int(ns.watchState.currentItemID), 2589)
        refresh_after_start = int(lua.globals().refresh_count)
        ns.OnWatchlistSearchResult(2589, None)
        self.assertTrue(bool(ns.IsWatchlistScanRunning()))
        self.assertIn(2589, _deal_item_ids(ns, "VENDOR"))
        self.assertNotIn(774, _deal_item_ids(ns))
        self.assertNotIn(2592, _deal_item_ids(ns))
        self.assertGreater(int(lua.globals().refresh_count), refresh_after_start)
        self.assertEqual(int(ns.watchState.index), 2)

        _flush_pending_once(lua)
        self.assertEqual(int(ns.watchState.currentItemID), 774)
        refresh_before_thin = int(lua.globals().refresh_count)
        ns.OnWatchlistSearchResult(774, None)
        self.assertTrue(bool(ns.IsWatchlistScanRunning()))
        self.assertEqual(int(lua.globals().refresh_count), refresh_before_thin)
        self.assertIn(2589, _deal_item_ids(ns, "VENDOR"))
        self.assertNotIn(774, _deal_item_ids(ns, "VENDOR"))
        self.assertEqual(int(ns.lastAggregates[774].tiers[1].qty), 24)

    def test_watchlist_streams_gap_before_second_item_finishes(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            refresh_count = 0
            ns.RefreshFlipPanel = function()
                refresh_count = (refresh_count or 0) + 1
            end
            register_item(2776, "金矿石", 1, 50, 7, 7)
            register_item(4338, "魔纹布", 1, 25, 7, 5)
            commodity_results[2776] = {
                { unitPrice = 1000, quantity = 8 },
                { unitPrice = 1800, quantity = 5 },
            }
            """
        )
        _hide_builtin_watchlist(lua, keep=(2776, 4338))
        self.assertTrue(ns.StartWatchlistScan())
        self.assertEqual(int(ns.watchState.currentItemID), 2776)
        ns.OnWatchlistSearchResult(2776, None)
        self.assertTrue(bool(ns.IsWatchlistScanRunning()))
        kinds = _deal_kinds(ns)
        self.assertTrue("GAP" in kinds or "SNIPE" in kinds, kinds)
        self.assertIn(2776, _deal_item_ids(ns))
        self.assertNotIn(4338, _deal_item_ids(ns))
        queries = [int(x) for x in lua.globals().search_queries.values()]
        self.assertEqual(queries, [2776])

    def test_clicking_streamed_deal_stops_scan_and_keeps_deal_visible(self):
        lua, ns = _load_goblin_with_panel()
        _use_v031_defaults(lua)
        lua.execute(
            """
            register_item(2589, "亚麻布", 1, 1500, 7, 5, 1, 20)
            register_item(774, "孔雀石", 1, 15, 7, 4, 1, 20)
            commodity_results[2589] = {
                { unitPrice = 1000, quantity = 20 },
            }
            """
        )
        lua.execute("ns:InitFlipPanel(); ns:ShowFlipPanel()")
        self.assertTrue(ns.StartCandidateVerifyScan(lua.table_from([2589, 774])))
        ns.OnWatchlistSearchResult(2589, None)
        self.assertTrue(bool(ns.IsWatchlistScanRunning()))
        self.assertIn(2589, _deal_item_ids(ns, "VENDOR"))

        rows = []
        frames = lua.globals().created_frames
        for i in range(1, len(frames) + 1):
            frame = frames[i]
            if frame.deal is not None and bool(frame.shown):
                rows.append(frame)
        self.assertGreaterEqual(len(rows), 1)
        vendor_row = next(row for row in rows if int(row.deal.itemID) == 2589)
        vendor_row.scripts["OnClick"](vendor_row, "LeftButton")
        self.assertFalse(bool(ns.IsWatchlistScanRunning()))
        self.assertIn(2589, _deal_item_ids(ns, "VENDOR"))
        visible = []
        for i in range(1, len(frames) + 1):
            frame = frames[i]
            if frame.deal is not None and bool(frame.shown):
                visible.append(int(frame.deal.itemID))
        self.assertIn(2589, visible)
        printed = [str(msg) for msg in lua.globals().printed.values()]
        self.assertTrue(any("已停止精准复核" in msg for msg in printed), printed)
        queries = [int(x) for x in lua.globals().search_queries.values()]
        self.assertIn(2589, queries)


class GoblinFlipV047VendorFloorTests(unittest.TestCase):
    def test_stackable_twelve_copper_spread_enters_verify_candidates(self):
        lua, ns = _load_goblin()
        settings = _use_v031_defaults(lua)
        settings.maxSingleBuy = 2000000
        settings.maxSingleCopper = 2000000
        silk_bag = _agg(
            lua,
            itemID=4245,
            name="丝绸小包",
            quality=1,
            classID=1,
            maxStack=20,
            vendorSellPrice=2000,
            listingCount=1,
            totalQty=571,
            source="browse",
            tiers=[(1988, 571)],
        )
        self.assertFalse(bool(ns.IsNonStackable(silk_bag)))
        self.assertEqual(2000 - 1988, 12)
        self.assertEqual(12 * 571, 6852)
        self.assertGreaterEqual(6852, int(settings.minProfit))
        candidates = ns.CollectBrowseVerifyCandidates(
            lua.table_from({4245: silk_bag}),
            lua.table_from({}),
            settings,
        )
        self.assertIn(4245, _candidate_ids(candidates))

    def test_one_to_thirty_five_copper_spreads_enter_candidates_when_floors_are_zero(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            ns.db.minProfit = 0
            ns.db.minProfitCopper = 0
            ns.db.minUnitProfit = 0
            """
        )
        settings = ns.BuildArbitrageSettings(ns.db)
        self.assertEqual(int(settings.minProfit), 0)
        self.assertEqual(int(settings.minUnitProfit), 0)
        wolfhide = _agg(
            lua,
            itemID=4235,
            name="厚狼皮",
            quality=1,
            classID=7,
            maxStack=20,
            vendorSellPrice=50,
            listingCount=1,
            totalQty=20,
            source="browse",
            tiers=[(49, 20)],
        )
        chest = _agg(
            lua,
            itemID=10399,
            name="变节者胸甲",
            quality=1,
            classID=4,
            maxStack=1,
            vendorSellPrice=200,
            listingCount=1,
            totalQty=1,
            source="browse",
            tiers=[(165, 1)],
        )
        self.assertEqual(50 - 49, 1)
        self.assertEqual(200 - 165, 35)
        self.assertTrue(bool(ns.IsNonStackable(chest)))
        candidates = ns.CollectBrowseVerifyCandidates(
            lua.table_from({4235: wolfhide, 10399: chest}),
            lua.table_from({}),
            settings,
        )
        ids = _candidate_ids(candidates)
        self.assertIn(4235, ids)
        self.assertIn(10399, ids)

    def test_vendor_sweep_emits_thirty_five_copper_when_minprofit_zero(self):
        lua, ns = _load_goblin()
        default_settings = _use_v031_defaults(lua)
        verified = _agg(
            lua,
            itemID=10399,
            name="变节者胸甲",
            quality=1,
            classID=4,
            maxStack=1,
            vendorSellPrice=200,
            listingCount=1,
            totalQty=1,
            source="verify",
            tiers=[(165, 1)],
        )
        self.assertIsNone(ns.EvaluateVendorSweep(verified, default_settings))
        lua.execute(
            """
            ns.db.minProfit = 0
            ns.db.minProfitCopper = 0
            ns.db.minUnitProfit = 0
            """
        )
        zero_settings = ns.BuildArbitrageSettings(ns.db)
        deal = ns.EvaluateVendorSweep(verified, zero_settings)
        self.assertIsNotNone(deal)
        self.assertEqual(deal.kind, "VENDOR")
        self.assertEqual(str(deal.tag), "[卖店]")
        self.assertEqual(int(deal.netProfit), 35)
        self.assertEqual(int(deal.netUnitProfit), 35)
        self.assertTrue(bool(ns.PassesDealProfitGates(deal, verified, zero_settings)))
        deals = ns.EvaluateScan(lua.table_from({10399: verified}), lua.table_from({}), zero_settings)
        self.assertEqual(len(deals), 1)
        self.assertEqual(deals[1].kind, "VENDOR")
        self.assertEqual(int(deals[1].netProfit), 35)


def _visible_panel_item_ids(lua):
    ids = []
    frames = lua.globals().created_frames
    for i in range(1, len(frames) + 1):
        frame = frames[i]
        if frame.deal is not None and bool(frame.shown):
            ids.append(int(frame.deal.itemID))
    return ids


class GoblinFlipV048PanelThresholdTests(unittest.TestCase):
    def _ready_panel(self):
        lua, ns = _load_goblin_with_panel()
        _use_v031_defaults(lua)
        lua.execute("ns:InitFlipPanel(); ns:ShowFlipPanel(); ns:RefreshFlipPanel()")
        return lua, ns

    def test_panel_header_shows_loaded_version(self):
        lua, ns = self._ready_panel()
        self.assertEqual(str(ns.VERSION), "0.5.5")
        self.assertEqual(str(ns.ADDON_VER), "0.5.5")
        self.assertIn("v0.5.5", str(ns.flipPanel.title.text))
        self.assertIn("GoblinFlip v0.5.5", str(ns.flipPanel.title.text))

    def test_panel_shows_initial_minprofit_and_minunit_in_silver(self):
        lua, ns = self._ready_panel()
        self.assertEqual(str(ns.flipPanel.minProfitLabel.text), "总利(银)")
        self.assertEqual(str(ns.flipPanel.minUnitLabel.text), "单次(银)")
        self.assertEqual(str(ns.flipPanel.minProfitBox.kind), "EditBox")
        self.assertEqual(str(ns.flipPanel.minUnitBox.kind), "EditBox")
        self.assertEqual(str(ns.flipPanel.minProfitBox.text), "50")
        self.assertEqual(str(ns.flipPanel.minUnitBox.text), "20")
        self.assertNotIn(".0", str(ns.flipPanel.minProfitBox.text))
        self.assertNotIn(".0", str(ns.flipPanel.minUnitBox.text))

    def test_editboxes_persist_and_reveal_low_profit_vendor_deal(self):
        lua, ns = self._ready_panel()
        verified = _agg(
            lua,
            itemID=10399,
            name="变节者胸甲",
            quality=1,
            classID=4,
            maxStack=1,
            vendorSellPrice=200,
            listingCount=1,
            totalQty=1,
            tiers=[(165, 1)],
        )
        verified.source = "verify"
        lua.execute("ns.lastAggregates = {}")
        ns.lastAggregates[10399] = verified
        ns.RecomputeDeals()
        ns.RefreshFlipPanel()
        self.assertNotIn(10399, _deal_item_ids(ns, "VENDOR"))
        self.assertNotIn(10399, _visible_panel_item_ids(lua))

        profit_box = ns.flipPanel.minProfitBox
        unit_box = ns.flipPanel.minUnitBox
        profit_box.focused = True
        profit_box.text = "0"
        profit_box.scripts["OnEnterPressed"](profit_box)
        self.assertEqual(int(ns.db.minProfit), 0)
        self.assertEqual(str(profit_box.text), "0")
        self.assertFalse(bool(profit_box.focused))

        unit_box.focused = True
        unit_box.text = "0"
        unit_box.scripts["OnEditFocusLost"](unit_box)
        self.assertEqual(int(ns.db.minUnitProfit), 0)
        self.assertEqual(str(unit_box.text), "0")
        self.assertIn(10399, _deal_item_ids(ns, "VENDOR"))
        self.assertIn(10399, _visible_panel_item_ids(lua))

    def test_escape_restores_saved_value_and_clears_focus(self):
        lua, ns = self._ready_panel()
        box = ns.flipPanel.minProfitBox
        box.focused = True
        box.text = "999"
        box.scripts["OnEscapePressed"](box)
        self.assertEqual(str(box.text), "50")
        self.assertFalse(bool(box.focused))
        self.assertEqual(int(ns.db.minProfit), 5000)

        unit_box = ns.flipPanel.minUnitBox
        unit_box.focused = True
        unit_box.text = "3"
        unit_box.scripts["OnEscapePressed"](unit_box)
        self.assertEqual(str(unit_box.text), "20")
        self.assertFalse(bool(unit_box.focused))
        self.assertEqual(int(ns.db.minUnitProfit), 2000)

    def test_invalid_editbox_input_restores_saved_value(self):
        lua, ns = self._ready_panel()
        box = ns.flipPanel.minProfitBox
        box.focused = True
        box.text = "abc"
        box.scripts["OnEnterPressed"](box)
        self.assertEqual(int(ns.db.minProfit), 5000)
        self.assertEqual(str(box.text), "50")

        box.focused = True
        box.text = "-5"
        box.scripts["OnEditFocusLost"](box)
        self.assertEqual(int(ns.db.minProfit), 5000)
        self.assertEqual(str(box.text), "50")

        unit_box = ns.flipPanel.minUnitBox
        unit_box.focused = True
        unit_box.text = "abc"
        unit_box.scripts["OnEnterPressed"](unit_box)
        self.assertEqual(int(ns.db.minUnitProfit), 2000)
        self.assertEqual(str(unit_box.text), "20")

        unit_box.focused = True
        unit_box.text = "-5"
        unit_box.scripts["OnEditFocusLost"](unit_box)
        self.assertEqual(int(ns.db.minUnitProfit), 2000)
        self.assertEqual(str(unit_box.text), "20")

    def test_slash_commands_sync_editboxes_unless_focused(self):
        lua, ns = self._ready_panel()
        handler = lua.globals().SlashCmdList["GOBLINFLIP"]
        handler("minprofit 10")
        handler("minunit 5")
        self.assertEqual(int(ns.db.minProfit), 1000)
        self.assertEqual(int(ns.db.minUnitProfit), 500)
        self.assertEqual(str(ns.flipPanel.minProfitBox.text), "10")
        self.assertEqual(str(ns.flipPanel.minUnitBox.text), "5")

        profit_box = ns.flipPanel.minProfitBox
        profit_box.focused = True
        profit_box.text = "77"
        handler("minprofit 12")
        ns.RefreshFlipPanel()
        self.assertEqual(int(ns.db.minProfit), 1200)
        self.assertEqual(str(profit_box.text), "77")
        self.assertTrue(bool(profit_box.focused))

        profit_box.focused = False
        ns.RefreshFlipPanel()
        self.assertEqual(str(profit_box.text), "12")


def _cold_item_cache(lua):
    lua.execute(
        """
        item_db = {}
        request_load_ids = {}
        C_Item.RequestLoadItemDataByID = function(itemID)
            request_load_ids[#request_load_ids + 1] = itemID
        end
        ns.ResetItemMetaCache()
        """
    )


class GoblinFlipV049ItemMetaCacheTests(unittest.TestCase):
    def test_lookup_persists_real_getiteminfo_into_item_meta(self):
        lua, ns = _load_goblin()
        lua.execute('register_item(2589, "亚麻布", 1, 25, 7, 5, 13, 20, 0)')
        meta, pending = ns.LookupItemMeta(2589)
        self.assertFalse(bool(pending))
        self.assertEqual(str(meta.itemName), "亚麻布")
        stored = ns.db.itemMeta[2589]
        self.assertIsNotNone(stored)
        self.assertEqual(str(stored.n), "亚麻布")
        self.assertEqual(int(stored.q), 1)
        self.assertEqual(int(stored.l), 13)
        self.assertEqual(int(stored.s), 20)
        self.assertEqual(int(stored.v), 25)
        self.assertEqual(int(stored.c), 7)
        self.assertEqual(int(stored.sc), 5)
        self.assertEqual(int(stored.b), 0)

    def test_reload_recovers_meta_and_replicate_deals_immediately(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            register_item(2589, "亚麻布", 1, 1500, 7, 5, 13, 20, 0)
            register_item(7935, "精制秘银胸甲", 2, 800, 4, 4, 48, 1, 2)
            register_item(11176, "梦境之尘", 1, 0, 7, 12, 1, 20, 0)
            register_item(11175, "强效虚空精华", 2, 0, 7, 12, 1, 20, 0)
            register_item(11178, "大块强光碎片", 3, 0, 7, 12, 1, 20, 0)
            register_item(14001, "真抄底配方", 2, 100, 9, 0, 1, 1, 0)
            """
        )
        for item_id in (2589, 7935, 11176, 11175, 11178, 14001):
            meta, pending = ns.LookupItemMeta(item_id)
            self.assertFalse(bool(pending), item_id)
            self.assertIsNotNone(meta)
        _cold_item_cache(lua)
        meta, pending = ns.LookupItemMeta(2589)
        self.assertFalse(bool(pending))
        self.assertEqual(str(meta.itemName), "亚麻布")
        self.assertEqual(int(meta.vendorSellPrice), 1500)
        self.assertEqual(int(meta.itemQuality), 1)
        self.assertEqual(int(meta.classID), 7)
        self.assertEqual(int(meta.maxStack), 20)
        self.assertEqual(int(meta.bindType), 0)
        loaded = [int(v) for v in lua.globals().request_load_ids.values()]
        self.assertIn(2589, loaded)

        lua.execute(
            """
            replicate_items = {
                { name = "亚麻布", count = 20, quality = 1, buyout = 20000, itemID = 2589 },
                { name = "精制秘银胸甲", count = 1, quality = 2, buyout = 2000, itemID = 7935 },
                { name = "梦境之尘", count = 20, quality = 1, buyout = 200000, itemID = 11176 },
                { name = "强效虚空精华", count = 12, quality = 2, buyout = 240000, itemID = 11175 },
                { name = "大块强光碎片", count = 8, quality = 3, buyout = 320000, itemID = 11178 },
                { name = "真抄底配方", count = 1, quality = 2, buyout = 3000, itemID = 14001 },
                { name = "真抄底配方", count = 1, quality = 2, buyout = 9000, itemID = 14001 },
            }
            ns.db.priceHistory[14001] = {
                samples = {10000, 10000, 10000},
                medianUnit = 10000,
                seenScans = 3,
                lastScanAt = 1,
            }
            """
        )
        ns.BeginAggregation()
        for i in range(7):
            listing = ns.ReadReplicateItem(i)
            self.assertIsNotNone(listing, i)
            self.assertFalse(bool(listing.pendingItem), listing.name)
            ns.IngestListing(listing)
        ns.FinishScan()
        self.assertEqual(str(ns.lastAggregates[2589].name), "亚麻布")
        self.assertEqual(int(ns.lastAggregates[2589].vendorSellPrice), 1500)
        self.assertEqual(int(ns.lastAggregates[7935].quality), 2)
        self.assertEqual(int(ns.lastAggregates[7935].classID), 4)
        kinds = _deal_kinds(ns)
        self.assertIn("VENDOR", kinds)
        self.assertIn("DISENCHANT", kinds)
        self.assertTrue("SNIPE" in kinds or "GAP" in kinds, kinds)
        self.assertEqual(str(ns.db.lastSnapshot[2589].name), "亚麻布")
        self.assertEqual(int(ns.db.lastSnapshot[2589].vendorSellPrice), 1500)
        self.assertNotEqual(str(ns.db.lastSnapshot[2589].name), "物品2589")

    def test_reload_browse_ingest_recovers_candidates(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        lua.execute(
            """
            register_item(2589, "亚麻布", 1, 1500, 7, 5, 13, 20, 0)
            register_item(7935, "精制秘银胸甲", 2, 800, 4, 4, 48, 1, 2)
            register_item(11176, "梦境之尘", 1, 0, 7, 12, 1, 20, 0)
            register_item(11175, "强效虚空精华", 2, 0, 7, 12, 1, 20, 0)
            register_item(11178, "大块强光碎片", 3, 0, 7, 12, 1, 20, 0)
            register_item(14001, "真抄底配方", 2, 100, 9, 0, 1, 1, 0)
            """
        )
        for item_id in (2589, 7935, 11176, 11175, 11178, 14001):
            ns.LookupItemMeta(item_id)
        _cold_item_cache(lua)
        lua.execute(
            """
            ns.db.priceHistory[14001] = {
                samples = {10000, 10000, 10000},
                medianUnit = 10000,
                seenScans = 3,
                lastScanAt = 1,
            }
            """
        )
        ns.BeginAggregation()
        rows = [
            (2589, 1000, 20, 0),
            (7935, 2000, 1, 48),
            (11176, 10000, 20, 0),
            (11175, 20000, 12, 0),
            (11178, 40000, 8, 0),
            (14001, 3000, 2, 1),
        ]
        for item_id, price, qty, ilvl in rows:
            ns.IngestBrowseResult(
                lua.table_from(
                    {
                        "itemKey": lua.table_from(
                            {"itemID": item_id, "itemLevel": ilvl, "itemSuffix": 0}
                        ),
                        "minPrice": price,
                        "totalQuantity": qty,
                    }
                )
            )
        bucket = ns.scanState.aggregates[2589]
        self.assertEqual(str(bucket.name), "亚麻布")
        self.assertEqual(int(bucket.vendorSellPrice), 1500)
        self.assertEqual(int(bucket.quality), 1)
        self.assertEqual(int(bucket.maxStack), 20)
        self.assertEqual(int(bucket.bindType), 0)
        self.assertFalse(bool(bucket.pendingItem))
        self.assertEqual(int(ns.scanState.aggregates[7935].quality), 2)
        self.assertEqual(int(ns.scanState.aggregates[7935].classID), 4)
        ns.FinalizeAggregates()
        candidates = ns.CollectBrowseVerifyCandidates(
            ns.scanState.aggregates, ns.db.priceHistory, settings
        )
        ids = _candidate_ids(candidates)
        self.assertIn(2589, ids)
        self.assertIn(7935, ids)
        self.assertIn(14001, ids)

        _enable_browse_api(lua)
        lua.execute(
            """
            browse_results = {
                { itemKey = { itemID = 2589, itemLevel = 0, itemSuffix = 0 }, minPrice = 1000, totalQuantity = 20 },
                { itemKey = { itemID = 7935, itemLevel = 48, itemSuffix = 0 }, minPrice = 2000, totalQuantity = 1 },
                { itemKey = { itemID = 11176, itemLevel = 0, itemSuffix = 0 }, minPrice = 10000, totalQuantity = 20 },
                { itemKey = { itemID = 11175, itemLevel = 0, itemSuffix = 0 }, minPrice = 20000, totalQuantity = 12 },
                { itemKey = { itemID = 11178, itemLevel = 0, itemSuffix = 0 }, minPrice = 40000, totalQuantity = 8 },
                { itemKey = { itemID = 14001, itemLevel = 1, itemSuffix = 0 }, minPrice = 3000, totalQuantity = 2 },
            }
            browse_full = true
            commodity_results[2589] = { { unitPrice = 1000, quantity = 20 } }
            commodity_results[11176] = { { unitPrice = 10000, quantity = 20 } }
            commodity_results[11175] = { { unitPrice = 20000, quantity = 12 } }
            commodity_results[11178] = { { unitPrice = 40000, quantity = 8 } }
            item_results[7935] = {
                { buyoutAmount = 2000, quantity = 1, itemKey = { itemID = 7935, itemSuffix = 0 } },
            }
            item_results[14001] = {
                { buyoutAmount = 3000, quantity = 1, itemKey = { itemID = 14001, itemSuffix = 0 } },
                { buyoutAmount = 9000, quantity = 1, itemKey = { itemID = 14001, itemSuffix = 0 } },
            }
            """
        )
        self.assertTrue(ns.StartFullScan())
        self.assertTrue(_flush_until_verify_running(lua, ns))
        for _ in range(12):
            if not bool(ns.IsWatchlistScanRunning()):
                break
            current = int(ns.watchState.currentItemID)
            ns.OnWatchlistSearchResult(current, None)
            if bool(ns.IsWatchlistScanRunning()):
                _flush_pending_once(lua)
        self.assertFalse(bool(ns.IsWatchlistScanRunning()))
        kinds = _deal_kinds(ns)
        self.assertIn("VENDOR", kinds)
        self.assertIn("DISENCHANT", kinds)
        self.assertTrue("SNIPE" in kinds or "GAP" in kinds, kinds)

    def test_last_snapshot_fallback_when_item_meta_missing(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            ns.db.itemMeta = {}
            ns.db.lastSnapshot[2589] = {
                itemID = 2589,
                name = "亚麻布",
                vendorSellPrice = 1500,
                quality = 1,
                classID = 7,
                subClassID = 5,
                itemLevel = 13,
                maxStack = 20,
                bindType = 0,
            }
            """
        )
        _cold_item_cache(lua)
        meta, pending = ns.LookupItemMeta(2589)
        self.assertTrue(bool(pending))
        self.assertEqual(str(meta.itemName), "亚麻布")
        self.assertEqual(int(meta.vendorSellPrice), 1500)
        self.assertEqual(int(meta.itemQuality), 1)
        self.assertEqual(int(meta.classID), 7)
        self.assertEqual(int(meta.maxStack), 20)
        self.assertEqual(int(meta.bindType), 0)

    def test_merge_last_snapshot_keeps_real_meta_when_pending(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            ns.db.lastSnapshot[2589] = {
                itemID = 2589,
                name = "亚麻布",
                vendorSellPrice = 1500,
                quality = 1,
                classID = 7,
                subClassID = 5,
                itemLevel = 13,
                maxStack = 20,
                bindType = 0,
                minUnit = 900,
                medianUnit = 900,
                listingCount = 1,
                totalQty = 20,
                tiers = { { price = 900, qty = 20 } },
            }
            ns.db.itemMeta[2589] = {
                n = "亚麻布", q = 1, l = 13, s = 20, v = 1500, c = 7, sc = 5, b = 0,
            }
            """
        )
        aggregates = lua.table_from(
            {
                2589: lua.table_from(
                    {
                        "itemID": 2589,
                        "name": "物品2589",
                        "vendorSellPrice": 0,
                        "quality": 0,
                        "classID": None,
                        "subClassID": None,
                        "itemLevel": 0,
                        "maxStack": None,
                        "bindType": None,
                        "pendingItem": True,
                        "minUnit": 800,
                        "medianUnit": 800,
                        "listingCount": 1,
                        "totalQty": 20,
                        "tiers": lua.table_from([lua.table_from({"price": 800, "qty": 20})]),
                        "cheapestListing": lua.table_from({"pendingItem": True}),
                    }
                )
            }
        )
        ns.MergeLastSnapshot(ns.db, aggregates, 2000, "browse")
        snap = ns.db.lastSnapshot[2589]
        self.assertEqual(str(snap.name), "亚麻布")
        self.assertEqual(int(snap.vendorSellPrice), 1500)
        self.assertEqual(int(snap.quality), 1)
        self.assertEqual(int(snap.classID), 7)
        self.assertEqual(int(snap.subClassID), 5)
        self.assertEqual(int(snap.maxStack), 20)
        self.assertEqual(int(snap.bindType), 0)
        self.assertEqual(int(snap.minUnit), 800)
        stored = ns.db.itemMeta[2589]
        self.assertEqual(str(stored.n), "亚麻布")
        self.assertEqual(int(stored.v), 1500)
        self.assertEqual(int(stored.q), 1)

    def test_first_cold_scan_uses_item_key_info_quality(self):
        lua, ns = _load_goblin()
        lua.execute(
            """
            C_AuctionHouse.GetItemKeyInfo = function(itemKey)
                if itemKey.itemID == 14001 then
                    return { itemName = "真抄底配方", quality = 2 }
                end
                return nil
            end
            """
        )
        ns.BeginAggregation()
        ns.IngestBrowseResult(
            lua.table_from(
                {
                    "itemKey": lua.table_from({"itemID": 14001, "itemLevel": 1, "itemSuffix": 0}),
                    "minPrice": 3000,
                    "totalQuantity": 2,
                }
            )
        )
        bucket = ns.scanState.aggregates[14001]
        self.assertEqual(str(bucket.name), "真抄底配方")
        self.assertEqual(int(bucket.quality), 2)
        self.assertTrue(bool(bucket.pendingItem))
        self.assertTrue(bool(ns.scanState.pendingItems[14001]))

    def test_first_cold_scan_reeval_starts_verify_once(self):
        lua, ns = _load_goblin()
        _enable_browse_api(lua)
        lua.execute(
            """
            verify_starts = 0
            local original = ns.StartCandidateVerifyScan
            ns.StartCandidateVerifyScan = function(ids, opts)
                verify_starts = (verify_starts or 0) + 1
                return original(ids, opts)
            end
            browse_results = {
                { itemKey = { itemID = 2589, itemLevel = 0, itemSuffix = 0 }, minPrice = 1000, totalQuantity = 20 },
            }
            browse_full = true
            commodity_results[2589] = { { unitPrice = 1000, quantity = 20 } }
            """
        )
        self.assertTrue(ns.StartFullScan())
        lua.execute("flush_timers(20)")
        self.assertFalse(bool(ns.IsWatchlistScanRunning()))
        self.assertEqual(int(lua.globals().verify_starts), 0)
        self.assertTrue(bool(ns.scanState.pendingItems[2589]))
        self.assertEqual(str(ns.scanState.aggregates[2589].name), "物品2589")
        self.assertEqual(int(ns.scanState.aggregates[2589].quality), 0)

        lua.execute('register_item(2589, "亚麻布", 1, 1500, 7, 5, 13, 20, 0)')
        ns.InitScanner()
        frame = ns.scannerFrame
        frame.scripts["OnEvent"](frame, "GET_ITEM_INFO_RECEIVED", 2589, True)
        self.assertTrue(_flush_until_verify_running(lua, ns))
        self.assertEqual(str(ns.scanState.aggregates[2589].name), "亚麻布")
        self.assertEqual(int(ns.scanState.aggregates[2589].vendorSellPrice), 1500)
        self.assertEqual(int(ns.scanState.aggregates[2589].quality), 1)
        self.assertGreaterEqual(int(lua.globals().verify_starts), 1)
        ns.OnWatchlistSearchResult(2589, None)
        lua.execute("flush_timers(10)")
        self.assertFalse(bool(ns.IsWatchlistScanRunning()))
        self.assertIn(2589, _deal_item_ids(ns, "VENDOR"))
        first_starts = int(lua.globals().verify_starts)
        frame.scripts["OnEvent"](frame, "GET_ITEM_INFO_RECEIVED", 2589, True)
        lua.execute("flush_timers(10)")
        self.assertEqual(int(lua.globals().verify_starts), first_starts)
        self.assertLessEqual(int(ns.scanState.browseVerifyRetryPasses), 2)



def _count_heatmap_slots(lua, ns):
    lua.execute(
        """
        heatmap_slot_count = 0
        for _ in pairs(ns.db.heatmapSamples or {}) do
            heatmap_slot_count = heatmap_slot_count + 1
        end
        """
    )
    return int(lua.globals().heatmap_slot_count)


def _complete_browse_scan(lua, ns, item_id=2776, min_price=1000, qty=20, sell=1500):
    _enable_browse_api(lua)
    lua.execute(
        f"""
        register_item({item_id}, "金矿石", 1, {sell}, 7, 7, 1, 20)
        browse_results = {{
            {{ itemKey = {{ itemID = {item_id}, itemLevel = 0, itemSuffix = 0 }}, minPrice = {min_price}, totalQuantity = {qty} }},
        }}
        browse_full = true
        C_AuctionHouse.SendSearchQuery = nil
        """
    )
    started = ns.StartFullScan()
    lua.execute("flush_timers(20)")
    return started


class GoblinFlipHeatmapTests(unittest.TestCase):
    def test_slot_alignment_and_one_frame_per_slot(self):
        lua, ns = _load_goblin()
        lua.execute("now_ts = 1000")
        self.assertEqual(int(ns.HeatmapSlot()), 900)
        lua.execute("now_ts = 1799")
        self.assertEqual(int(ns.HeatmapSlot()), 900)
        lua.execute("now_ts = 1800")
        self.assertEqual(int(ns.HeatmapSlot()), 1800)
        lua.execute("now_ts = 2699")
        self.assertEqual(int(ns.HeatmapSlot()), 1800)
        lua.execute("now_ts = 2700")
        self.assertEqual(int(ns.HeatmapSlot()), 2700)

        lua.execute("now_ts = 1000")
        self.assertTrue(_complete_browse_scan(lua, ns, min_price=1000, qty=20))
        slot = 900
        first = ns.db.heatmapSamples[slot]
        self.assertIsNotNone(first)
        self.assertEqual(int(first.s), 900)
        self.assertEqual(str(first.src), "manual")
        self.assertEqual(int(first.kinds), 1)
        self.assertEqual(int(first.qty), 20)
        self.assertEqual(int(first.w[2776].m), 1000)

        lua.execute("now_ts = 1200")
        self.assertTrue(_complete_browse_scan(lua, ns, min_price=400, qty=8))
        second = ns.db.heatmapSamples[slot]
        self.assertEqual(int(second.t), int(first.t))
        self.assertEqual(int(second.qty), 20)
        self.assertEqual(int(second.w[2776].m), 1000)
        self.assertEqual(_count_heatmap_slots(lua, ns), 1)

    def test_manual_full_scan_fills_empty_slot_from_aggregates(self):
        lua, ns = _load_goblin()
        lua.execute("now_ts = 2700")
        self.assertTrue(_complete_browse_scan(lua, ns, min_price=80, qty=12, sell=1500))
        frame = ns.db.heatmapSamples[2700]
        self.assertIsNotNone(frame)
        self.assertEqual(str(frame.src), "manual")
        self.assertEqual(int(frame.belowVendor), 1)
        self.assertEqual(int(frame.w[2776].q), 12)
        self.assertEqual(int(lua.globals().browse_query_called), 1)

        lua, ns = _load_goblin()
        lua.execute(
            """
            now_ts = 3600
            register_item(2776, "金矿石", 1, 80, 7, 7)
            replicate_items = {
                { name = "金矿石", count = 10, quality = 1, buyout = 400, itemID = 2776 },
            }
            """
        )
        self.assertTrue(ns.StartFullScan())
        ns.OnReplicateItemListUpdate()
        lua.execute("flush_timers(20)")
        frame = ns.db.heatmapSamples[3600]
        self.assertIsNotNone(frame)
        self.assertEqual(str(frame.src), "manual")
        self.assertEqual(int(frame.qty), 10)

    def test_auto_sampler_guards_and_idle_window(self):
        lua, ns = _load_goblin()
        _enable_browse_api(lua)
        lua.execute(
            """
            now_ts = 4500
            browse_results = {
                { itemKey = { itemID = 2776, itemLevel = 0, itemSuffix = 0 }, minPrice = 900, totalQuantity = 6 },
            }
            browse_full = true
            register_item(2776, "金矿石", 1, 80, 7, 7)
            """
        )
        ns.db.heatmapAuto = False
        ns.lastUserActionAt = 0
        self.assertFalse(bool(ns.HeatmapAutoTick()))
        self.assertEqual(int(lua.globals().browse_query_called), 0)

        ns.SetHeatmapAuto(True)
        lua.globals().AuctionHouseFrame.shown = False
        ns.lastUserActionAt = 0
        self.assertFalse(bool(ns.HeatmapAutoTick()))

        lua.globals().AuctionHouseFrame.shown = True
        ns.lastUserActionAt = 4490
        lua.execute("now_ts = 4500")
        self.assertFalse(bool(ns.HeatmapAutoTick()))
        self.assertEqual(int(lua.globals().browse_query_called), 0)

        ns.lastUserActionAt = 4460
        self.assertTrue(bool(ns.HeatmapAutoTick()))
        lua.execute("flush_timers(20)")
        frame = ns.db.heatmapSamples[4500]
        self.assertIsNotNone(frame)
        self.assertEqual(str(frame.src), "auto")
        self.assertFalse(bool(ns.scanState.heatmapOnly))

        ns.scanState.waiting = True
        ns.lastUserActionAt = 0
        self.assertFalse(bool(ns.HeatmapAutoTick()))
        ns.scanState.waiting = False

    def test_user_actions_abort_background_heatmap_scan(self):
        lua, ns = _load_goblin_with_panel()
        _enable_browse_api(lua)
        lua.execute(
            """
            now_ts = 5400
            browse_full = false
            browse_results = {
                { itemKey = { itemID = 2776, itemLevel = 0, itemSuffix = 0 }, minPrice = 900, totalQuantity = 6 },
            }
            register_item(2776, "金矿石", 1, 80, 7, 7)
            ns.lastDeals = {
                {
                    kind = "VENDOR", tag = "[卖店]", itemID = 2776, name = "金矿石",
                    buyQty = 6, count = 6, totalCost = 5400, buyoutPrice = 5400,
                    unitBuyout = 900, vendorSellPrice = 1500, netProfit = 3600, refUnit = 1500,
                },
            }
            """
        )
        ns.SetHeatmapAuto(True)
        ns.lastUserActionAt = 0
        self.assertTrue(bool(ns.StartHeatmapScan()))
        self.assertTrue(bool(ns.scanState.heatmapOnly))
        self.assertTrue(bool(ns.scanState.waiting))

        lua.execute("ns:InitFlipPanel(); ns:ShowFlipPanel(); ns:RefreshFlipPanel()")
        rows = []
        frames = lua.globals().created_frames
        for i in range(1, len(frames) + 1):
            frame = frames[i]
            if frame.deal is not None and bool(frame.shown):
                rows.append(frame)
        self.assertGreaterEqual(len(rows), 1)
        rows[0].scripts["OnClick"](rows[0], "LeftButton")
        self.assertFalse(bool(ns.scanState.heatmapOnly))
        self.assertFalse(bool(ns.scanState.waiting))
        self.assertGreater(int(ns.lastUserActionAt), 0)

        ns.lastUserActionAt = 0
        lua.execute("browse_full = false")
        self.assertTrue(bool(ns.StartHeatmapScan()))
        self.assertTrue(bool(ns.StartFullScan()))
        self.assertFalse(bool(ns.scanState.heatmapOnly))
        lua.execute("flush_timers(20)")

        lua.execute("browse_full = false")
        ns.lastUserActionAt = 0
        ns.scanState.waiting = False
        ns.scanState.processing = False
        ns.scanState.finalizing = False
        self.assertTrue(bool(ns.StartHeatmapScan()))
        self.assertTrue(bool(ns.StartWatchlistScan()))
        self.assertFalse(bool(ns.scanState.heatmapOnly))
        ns.StopWatchlistScan()

    def test_heatmap_only_scan_does_not_overwrite_deals_or_verify(self):
        lua, ns = _load_goblin()
        _enable_browse_api(lua)
        lua.execute(
            """
            now_ts = 6300
            browse_full = true
            browse_results = {
                { itemKey = { itemID = 2776, itemLevel = 0, itemSuffix = 0 }, minPrice = 10, totalQuantity = 20 },
            }
            register_item(2776, "金矿石", 1, 1500, 7, 7, 1, 20)
            ns.lastDeals = {
                {
                    kind = "GAP", tag = "[断层]", itemID = 2776, name = "金矿石",
                    buyQty = 8, count = 8, totalCost = 8000, buyoutPrice = 8000,
                    unitBuyout = 1000, nextWallPrice = 1800, sellPrice = 1799, netProfit = 2000,
                },
            }
            verify_started = 0
            ns.StartCandidateVerifyScan = function()
                verify_started = (verify_started or 0) + 1
                return true
            end
            """
        )
        before_kind = str(ns.lastDeals[1].kind)
        before_item = int(ns.lastDeals[1].itemID)
        self.assertTrue(bool(ns.StartHeatmapScan()))
        lua.execute("flush_timers(20)")
        self.assertEqual(str(ns.lastDeals[1].kind), before_kind)
        self.assertEqual(int(ns.lastDeals[1].itemID), before_item)
        self.assertEqual(int(lua.globals().verify_started), 0)
        self.assertFalse(bool(ns.IsWatchlistScanRunning()))
        frame = ns.db.heatmapSamples[6300]
        self.assertIsNotNone(frame)
        self.assertEqual(str(frame.src), "auto")
        printed = [str(msg) for msg in lua.globals().printed.values()]
        self.assertFalse(any("精准复核" in msg for msg in printed), printed)

    def test_rolling_cap_prunes_oldest_slots(self):
        lua, ns = _load_goblin()
        ns.HEATMAP_MAX_SLOTS = 2
        lua.execute(
            """
            ns.db.heatmapSamples = {}
            ns.RecordHeatmapSample({}, "manual", 900)
            ns.RecordHeatmapSample({}, "manual", 1800)
            ns.RecordHeatmapSample({}, "auto", 2700)
            """
        )
        self.assertEqual(_count_heatmap_slots(lua, ns), 2)
        self.assertIsNone(ns.db.heatmapSamples[900])
        self.assertIsNotNone(ns.db.heatmapSamples[1800])
        self.assertIsNotNone(ns.db.heatmapSamples[2700])

    def test_panel_toggle_stays_synced_with_slash(self):
        lua, ns = _load_goblin_with_panel()
        lua.execute("ns:InitFlipPanel(); ns:ShowFlipPanel(); ns:RefreshFlipPanel()")
        self.assertEqual(str(ns.flipPanel.heatmapBtn.label.text), "15分采:关")
        self.assertFalse(bool(ns.db.heatmapAuto))
        ns.flipPanel.heatmapBtn.scripts["OnClick"](ns.flipPanel.heatmapBtn)
        self.assertTrue(bool(ns.db.heatmapAuto))
        self.assertEqual(str(ns.flipPanel.heatmapBtn.label.text), "15分采:开")

        handler = lua.globals().SlashCmdList["GOBLINFLIP"]
        handler("heatmap off")
        ns.RefreshFlipPanel()
        self.assertFalse(bool(ns.db.heatmapAuto))
        self.assertEqual(str(ns.flipPanel.heatmapBtn.label.text), "15分采:关")
        handler("heatmap on")
        ns.RefreshFlipPanel()
        self.assertTrue(bool(ns.db.heatmapAuto))
        self.assertEqual(str(ns.flipPanel.heatmapBtn.label.text), "15分采:开")
        handler("heatmap status")
        printed = [str(msg) for msg in lua.globals().printed.values()]
        self.assertTrue(any("15分采:开" in msg for msg in printed), printed)


VENDOR_BAG_STUBS = r"""
NUM_BAG_SLOTS = 4
NUM_TOTAL_EQUIPPED_BAG_SLOTS = 5
Enum = Enum or {}
Enum.BagIndex = Enum.BagIndex or { Backpack = 0, Bag_1 = 1, Bag_2 = 2, Bag_3 = 3, Bag_4 = 4, ReagentBag = 5 }
bags = {}
sold_slots = {}
reagent_bag_slots = 8
for bag = 0, 5 do
    bags[bag] = {}
end
MerchantFrame = {
    shown = false,
    IsShown = function(self) return self.shown end,
}
function set_bag_slot(bag, slot, itemID, count, locked, noValue)
    bags[bag] = bags[bag] or {}
    bags[bag][slot] = {
        itemID = itemID,
        stackCount = count or 1,
        isLocked = locked == true,
        hasNoValue = noValue == true,
        iconFileID = 1,
        quality = 1,
        hyperlink = "item:" .. tostring(itemID),
        itemName = "bag-item",
    }
end
C_Container = {
    GetContainerNumSlots = function(bag)
        if bag == 0 then
            return 16
        end
        if bag == 5 then
            return reagent_bag_slots
        end
        return 8
    end,
    GetContainerItemInfo = function(bag, slot)
        local row = bags[bag] and bags[bag][slot]
        return row
    end,
    UseContainerItem = function(bag, slot)
        local row = bags[bag] and bags[bag][slot]
        sold_slots[#sold_slots + 1] = {
            bag = bag,
            slot = slot,
            itemID = row and row.itemID or nil,
        }
        if bags[bag] then
            bags[bag][slot] = nil
        end
    end,
}
"""


def _load_goblin_with_vendor():
    lua, ns = _load_goblin_with_panel()
    lua.execute(VENDOR_BAG_STUBS)
    ns.InitVendorSeller()
    lua.execute("ns:InitFlipPanel(); ns:ShowFlipPanel(); ns:RefreshFlipPanel()")
    return lua, ns


def _fire_vendor_event(ns, event):
    frame = ns.vendorSellerEventFrame
    frame.scripts["OnEvent"](frame, event)


def _sold_item_ids(lua):
    sold = lua.globals().sold_slots
    ids = []
    for i in range(1, len(sold) + 1):
        item_id = sold[i].itemID
        if item_id is not None:
            ids.append(int(item_id))
    return ids


def _queue_ids(ns):
    ids = []
    queue = ns.db.vendorQueue
    for key in queue:
        ids.append(int(key))
    return sorted(ids)


class GoblinFlipVendorSellerTests(unittest.TestCase):
    def _deal_rows(self, lua):
        rows = []
        frames = lua.globals().created_frames
        for i in range(1, len(frames) + 1):
            frame = frames[i]
            if frame.deal is not None and bool(frame.shown):
                rows.append(frame)
        return rows

    def test_left_click_vendor_enqueues_other_kinds_do_not(self):
        lua, ns = _load_goblin_with_vendor()
        lua.execute(
            """
            ns.lastDeals = {
                {
                    kind = "VENDOR", tag = "[卖店]", itemID = 2589, name = "亚麻布",
                    buyQty = 10, count = 10, totalCost = 400, buyoutPrice = 400,
                    unitBuyout = 40, vendorSellPrice = 50, netProfit = 100, refUnit = 50,
                },
                {
                    kind = "DISENCHANT", tag = "[拆魔]", itemID = 7935, name = "精制秘银胸甲",
                    buyQty = 1, count = 1, totalCost = 5500, buyoutPrice = 5500,
                    unitBuyout = 5500, itemLevel = 48, gearLabel = "绿甲",
                    expectedNet = 9700, netProfit = 4200, roiPct = 76, refUnit = 9700,
                },
                {
                    kind = "GAP", tag = "[断层]", itemID = 2776, name = "金矿石",
                    buyQty = 8, count = 8, totalCost = 8000, buyoutPrice = 8000,
                    unitBuyout = 1000, nextWallPrice = 1800, sellPrice = 1799, netProfit = 2000,
                },
                {
                    kind = "SNIPE", tag = "[抄底]", itemID = 4306, name = "图样",
                    buyQty = 1, count = 1, totalCost = 4000, buyoutPrice = 4000,
                    unitBuyout = 4000, refUnit = 10000, sellPrice = 10000, netProfit = 5500,
                },
            }
            """
        )
        ns.RefreshFlipPanel()
        rows = {str(row.deal.kind): row for row in self._deal_rows(lua)}
        rows["VENDOR"].scripts["OnClick"](rows["VENDOR"], "LeftButton")
        self.assertEqual(_queue_ids(ns), [2589])
        self.assertEqual(str(ns.db.vendorQueue[2589].name), "亚麻布")
        self.assertEqual(int(ns.db.vendorQueue[2589].unitVendor), 50)
        for kind in ("DISENCHANT", "GAP", "SNIPE"):
            rows[kind].scripts["OnClick"](rows[kind], "LeftButton")
        self.assertEqual(_queue_ids(ns), [2589])

    def test_stale_queue_entries_expire_and_are_not_sold(self):
        lua, ns = _load_goblin_with_vendor()
        lua.execute(
            """
            now_ts = 100000
            register_item(2589, "亚麻布", 1, 50, 7, 5)
            ns.db.vendorQueue = {
                [2589] = { name = "亚麻布", unitVendor = 50, addedAt = 100000 - 86401 },
            }
            set_bag_slot(0, 1, 2589, 10, false, false)
            MerchantFrame.shown = true
            """
        )
        ns.PruneVendorQueue()
        self.assertEqual(_queue_ids(ns), [])
        _fire_vendor_event(ns, "MERCHANT_SHOW")
        self.assertFalse(bool(ns.vendorSellerFrame.shown))
        slots, copper = ns.CollectEligibleVendorSlots()
        self.assertEqual(len(slots), 0)
        self.assertEqual(int(copper), 0)
        ns.SellQueuedVendorItems()
        lua.execute("flush_timers(10)")
        self.assertEqual(_sold_item_ids(lua), [])
        self.assertIsNotNone(lua.globals().bags[0][1])

    def test_unqueued_bag_items_are_never_sold(self):
        lua, ns = _load_goblin_with_vendor()
        lua.execute(
            """
            now_ts = 2000
            register_item(2589, "亚麻布", 1, 50, 7, 5)
            register_item(117, "硬肉干", 1, 25, 0, 5)
            register_item(2453, "跌打草", 1, 10, 7, 9)
            register_item(7935, "精制秘银胸甲", 2, 800, 4, 1, 48)
            ns.EnqueueVendorItem(2589, "亚麻布", 50)
            set_bag_slot(0, 1, 2589, 4, false, false)
            set_bag_slot(0, 2, 117, 5, false, false)
            set_bag_slot(1, 1, 2453, 8, false, false)
            set_bag_slot(1, 2, 7935, 1, false, false)
            MerchantFrame.shown = true
            """
        )
        _fire_vendor_event(ns, "MERCHANT_SHOW")
        self.assertTrue(bool(ns.vendorSellerFrame.shown))
        self.assertEqual(_sold_item_ids(lua), [])
        ns.vendorSellerFrame.sellBtn.scripts["OnClick"]()
        lua.execute("flush_timers(10)")
        self.assertEqual(_sold_item_ids(lua), [2589])
        self.assertIsNone(lua.globals().bags[0][1])
        self.assertEqual(int(lua.globals().bags[0][2].itemID), 117)
        self.assertEqual(int(lua.globals().bags[1][1].itemID), 2453)
        self.assertEqual(int(lua.globals().bags[1][2].itemID), 7935)

    def test_locked_novalue_and_nonvendor_slots_are_skipped(self):
        lua, ns = _load_goblin_with_vendor()
        lua.execute(
            """
            now_ts = 3000
            register_item(2589, "亚麻布", 1, 50, 7, 5)
            register_item(2592, "毛料", 1, 33, 7, 5)
            register_item(4306, "丝绸", 1, 150, 7, 5)
            register_item(5530, "致盲粉", 1, 125, 0, 0)
            ns.db.vendorQueue = {
                [2589] = { name = "亚麻布", unitVendor = 50, addedAt = 3000 },
                [2592] = { name = "毛料", unitVendor = 33, addedAt = 3000 },
                [4306] = { name = "丝绸", unitVendor = 150, addedAt = 3000 },
                [5530] = { name = "致盲粉", unitVendor = 125, addedAt = 3000 },
            }
            set_bag_slot(0, 1, 2589, 2, true, false)
            set_bag_slot(0, 2, 2592, 3, false, true)
            set_bag_slot(0, 3, 4306, 1, false, false)
            set_bag_slot(0, 4, 5530, 5, false, false)
            MerchantFrame.shown = true
            """
        )
        slots, copper = ns.CollectEligibleVendorSlots()
        self.assertEqual(len(slots), 1)
        self.assertEqual(int(slots[1].itemID), 4306)
        self.assertEqual(int(copper), 150)
        _fire_vendor_event(ns, "MERCHANT_SHOW")
        ns.SellQueuedVendorItems()
        lua.execute("flush_timers(10)")
        self.assertEqual(_sold_item_ids(lua), [4306])
        self.assertEqual(int(lua.globals().bags[0][1].itemID), 2589)
        self.assertEqual(int(lua.globals().bags[0][2].itemID), 2592)
        self.assertEqual(int(lua.globals().bags[0][4].itemID), 5530)

    def test_merchant_show_displays_count_and_copper_closed_hides_and_stops_batch(self):
        lua, ns = _load_goblin_with_vendor()
        lua.execute(
            """
            now_ts = 4000
            register_item(2589, "亚麻布", 1, 50, 7, 5)
            ns.EnqueueVendorItem(2589, "亚麻布", 50)
            for slot = 1, 14 do
                set_bag_slot(0, slot, 2589, 2, false, false)
            end
            MerchantFrame.shown = true
            """
        )
        _fire_vendor_event(ns, "MERCHANT_SHOW")
        self.assertTrue(bool(ns.vendorSellerFrame.shown))
        label = str(ns.vendorSellerFrame.sellBtn.label.text)
        self.assertIn("卖捡漏货 (14格", label)
        self.assertIn(str(ns.FormatMoney(14 * 2 * 50)), label)
        self.assertEqual(_sold_item_ids(lua), [])
        ns.vendorSellerFrame.sellBtn.scripts["OnClick"]()
        self.assertEqual(len(_sold_item_ids(lua)), 6)
        self.assertTrue(bool(ns.IsVendorSellActive()))
        lua.globals().MerchantFrame.shown = False
        _fire_vendor_event(ns, "MERCHANT_CLOSED")
        self.assertFalse(bool(ns.vendorSellerFrame.shown))
        self.assertFalse(bool(ns.IsVendorSellActive()))
        lua.execute("flush_timers(10)")
        self.assertEqual(len(_sold_item_ids(lua)), 6)
        remaining = 0
        bags = lua.globals().bags[0]
        for slot in range(1, 15):
            if bags[slot] is not None:
                remaining += 1
        self.assertEqual(remaining, 8)

    def test_sell_button_batches_over_twelve_slots_and_cleans_queue(self):
        lua, ns = _load_goblin_with_vendor()
        lua.execute(
            """
            now_ts = 5000
            register_item(2589, "亚麻布", 1, 50, 7, 5)
            register_item(2592, "毛料", 1, 40, 7, 5)
            ns.EnqueueVendorItem(2589, "亚麻布", 50)
            ns.EnqueueVendorItem(2592, "毛料", 40)
            for slot = 1, 13 do
                set_bag_slot(0, slot, 2589, 1, false, false)
            end
            set_bag_slot(1, 1, 2592, 2, false, false)
            set_bag_slot(1, 2, 117, 3, false, false)
            register_item(117, "硬肉干", 1, 25, 0, 5)
            MerchantFrame.shown = true
            """
        )
        _fire_vendor_event(ns, "MERCHANT_SHOW")
        ns.vendorSellerFrame.sellBtn.scripts["OnClick"]()
        self.assertEqual(len(_sold_item_ids(lua)), 6)
        lua.execute("flush_timers(10)")
        sold = _sold_item_ids(lua)
        self.assertEqual(sold.count(2589), 13)
        self.assertEqual(sold.count(2592), 1)
        self.assertNotIn(117, sold)
        self.assertEqual(_queue_ids(ns), [2589, 2592])
        self.assertEqual(int(ns.db.vendorQueue[2589].graceUntil), 5120)
        self.assertEqual(int(ns.db.vendorQueue[2592].graceUntil), 5120)
        self.assertFalse(bool(ns.vendorSellerFrame.shown))
        printed = [str(msg) for msg in lua.globals().printed.values()]
        self.assertTrue(any("已售出 14 格捡漏货" in msg for msg in printed), printed)
        delays = [float(v) for v in lua.globals().timer_delays.values()]
        self.assertIn(0.35, delays)
        self.assertNotIn(0.25, delays)

    def test_nil_lock_novalue_and_stack_accept_single_items(self):
        lua, ns = _load_goblin_with_vendor()
        lua.execute(
            """
            now_ts = 8000
            register_item(7935, "精制秘银胸甲", 2, 800, 4, 1, 48, 1)
            register_item(4306, "丝绸", 1, 150, 7, 5)
            ns.db.vendorQueue = {
                [7935] = { name = "精制秘银胸甲", unitVendor = 800, addedAt = 8000 },
                [4306] = { name = "丝绸", unitVendor = 150, addedAt = 8000 },
            }
            bags[0][1] = {
                itemID = 7935,
                stackCount = nil,
                isLocked = nil,
                hasNoValue = nil,
            }
            bags[0][2] = {
                itemID = 4306,
                stackCount = 1,
                isLocked = nil,
                hasNoValue = false,
            }
            MerchantFrame.shown = true
            """
        )
        slots, copper = ns.CollectEligibleVendorSlots()
        self.assertEqual(len(slots), 2)
        self.assertEqual(int(slots[1].itemID), 7935)
        self.assertEqual(int(slots[1].stackCount), 1)
        self.assertEqual(int(slots[2].itemID), 4306)
        self.assertEqual(int(copper), 950)
        _fire_vendor_event(ns, "MERCHANT_SHOW")
        self.assertTrue(bool(ns.vendorSellerFrame.shown))
        self.assertIn("卖捡漏货 (2格", str(ns.vendorSellerFrame.sellBtn.label.text))
        ns.SellQueuedVendorItems()
        lua.execute("flush_timers(10)")
        sold = _sold_item_ids(lua)
        self.assertEqual(sold.count(7935), 1)
        self.assertEqual(sold.count(4306), 1)
        self.assertIsNone(lua.globals().bags[0][1])
        self.assertIsNone(lua.globals().bags[0][2])

    def test_secret_lock_or_novalue_slots_are_rejected(self):
        lua, ns = _load_goblin_with_vendor()
        lua.execute(
            """
            now_ts = 8100
            register_item(2589, "亚麻布", 1, 50, 7, 5)
            register_item(2592, "毛料", 1, 33, 7, 5)
            register_item(4306, "丝绸", 1, 150, 7, 5)
            ns.db.vendorQueue = {
                [2589] = { name = "亚麻布", unitVendor = 50, addedAt = 8100 },
                [2592] = { name = "毛料", unitVendor = 33, addedAt = 8100 },
                [4306] = { name = "丝绸", unitVendor = 150, addedAt = 8100 },
            }
            bags[0][1] = {
                itemID = 2589,
                stackCount = 2,
                isLocked = { __gf_secret = true },
                hasNoValue = false,
            }
            bags[0][2] = {
                itemID = 2592,
                stackCount = 3,
                isLocked = false,
                hasNoValue = { __gf_secret = true },
            }
            bags[0][3] = {
                itemID = 4306,
                stackCount = 1,
                isLocked = false,
                hasNoValue = false,
            }
            MerchantFrame.shown = true
            """
        )
        slots, copper = ns.CollectEligibleVendorSlots()
        self.assertEqual(len(slots), 1)
        self.assertEqual(int(slots[1].itemID), 4306)
        self.assertEqual(int(copper), 150)
        _fire_vendor_event(ns, "MERCHANT_SHOW")
        ns.SellQueuedVendorItems()
        lua.execute("flush_timers(10)")
        self.assertEqual(_sold_item_ids(lua), [4306])
        self.assertEqual(int(lua.globals().bags[0][1].itemID), 2589)
        self.assertEqual(int(lua.globals().bags[0][2].itemID), 2592)

    def test_fifteen_slots_pace_in_batches_of_six(self):
        lua, ns = _load_goblin_with_vendor()
        lua.execute(
            """
            now_ts = 8200
            register_item(2589, "亚麻布", 1, 50, 7, 5)
            ns.EnqueueVendorItem(2589, "亚麻布", 50)
            for slot = 1, 15 do
                set_bag_slot(0, slot, 2589, 1, false, false)
            end
            MerchantFrame.shown = true
            """
        )
        _fire_vendor_event(ns, "MERCHANT_SHOW")
        ns.SellQueuedVendorItems()
        self.assertEqual(len(_sold_item_ids(lua)), 6)
        self.assertTrue(bool(ns.IsVendorSellActive()))
        lua.execute("flush_one_timer_wave()")
        self.assertEqual(len(_sold_item_ids(lua)), 12)
        self.assertTrue(bool(ns.IsVendorSellActive()))
        lua.execute("flush_one_timer_wave()")
        self.assertEqual(len(_sold_item_ids(lua)), 15)
        lua.execute("flush_timers(10)")
        self.assertEqual(len(_sold_item_ids(lua)), 15)
        self.assertFalse(bool(ns.IsVendorSellActive()))
        delays = [float(v) for v in lua.globals().timer_delays.values()]
        self.assertGreaterEqual(len(delays), 3)
        self.assertTrue(all(delay == 0.35 for delay in delays), delays)
        printed = [str(msg) for msg in lua.globals().printed.values()]
        self.assertTrue(any("已售出 15 格捡漏货" in msg for msg in printed), printed)

    def test_stall_guard_stops_after_three_nonprogress_ticks(self):
        lua, ns = _load_goblin_with_vendor()
        lua.execute(
            """
            now_ts = 8300
            register_item(2589, "亚麻布", 1, 50, 7, 5)
            ns.EnqueueVendorItem(2589, "亚麻布", 50)
            for slot = 1, 8 do
                set_bag_slot(0, slot, 2589, 1, false, false)
            end
            MerchantFrame.shown = true
            C_Container.UseContainerItem = function(bag, slot)
                local row = bags[bag] and bags[bag][slot]
                sold_slots[#sold_slots + 1] = {
                    bag = bag,
                    slot = slot,
                    itemID = row and row.itemID or nil,
                }
            end
            """
        )
        _fire_vendor_event(ns, "MERCHANT_SHOW")
        ns.SellQueuedVendorItems()
        self.assertEqual(len(_sold_item_ids(lua)), 6)
        lua.execute("flush_one_timer_wave()")
        self.assertTrue(bool(ns.IsVendorSellActive()))
        lua.execute("flush_one_timer_wave()")
        self.assertTrue(bool(ns.IsVendorSellActive()))
        lua.execute("flush_one_timer_wave()")
        self.assertFalse(bool(ns.IsVendorSellActive()))
        lua.execute("flush_timers(10)")
        self.assertFalse(bool(ns.IsVendorSellActive()))
        remaining = 0
        bags = lua.globals().bags[0]
        for slot in range(1, 9):
            if bags[slot] is not None:
                remaining += 1
        self.assertEqual(remaining, 8)
        self.assertTrue(bool(ns.vendorSellerFrame.shown))
        self.assertIn("卖捡漏货 (8格", str(ns.vendorSellerFrame.sellBtn.label.text))
        printed = [str(msg) for msg in lua.globals().printed.values()]
        self.assertFalse(any("已售出" in msg for msg in printed), printed)
        sold_attempts = len(_sold_item_ids(lua))
        self.assertGreaterEqual(sold_attempts, 6)
        self.assertLessEqual(sold_attempts, 18)

    def test_reagent_bag_queued_items_are_counted_and_sold(self):
        lua, ns = _load_goblin_with_vendor()
        lua.execute(
            """
            now_ts = 9000
            register_item(2589, "亚麻布", 1, 50, 7, 5)
            register_item(2592, "毛料", 1, 40, 7, 5)
            ns.EnqueueVendorItem(2589, "亚麻布", 50)
            ns.EnqueueVendorItem(2592, "毛料", 40)
            set_bag_slot(0, 1, 2589, 2, false, false)
            set_bag_slot(5, 1, 2592, 3, false, false)
            reagent_bag_slots = 8
            MerchantFrame.shown = true
            """
        )
        slots, copper = ns.CollectEligibleVendorSlots()
        self.assertEqual(len(slots), 2)
        bags_seen = sorted(int(slots[i].bag) for i in range(1, len(slots) + 1))
        self.assertEqual(bags_seen, [0, 5])
        self.assertEqual(int(copper), 2 * 50 + 3 * 40)
        _fire_vendor_event(ns, "MERCHANT_SHOW")
        self.assertTrue(bool(ns.vendorSellerFrame.shown))
        self.assertIn("卖捡漏货 (2格", str(ns.vendorSellerFrame.sellBtn.label.text))
        ns.vendorSellerFrame.sellBtn.scripts["OnClick"]()
        lua.execute("flush_timers(10)")
        sold = _sold_item_ids(lua)
        self.assertEqual(sold.count(2589), 1)
        self.assertEqual(sold.count(2592), 1)
        self.assertIsNone(lua.globals().bags[5][1])

        lua.execute(
            """
            sold_slots = {}
            bags[5][1] = {
                itemID = 2592,
                stackCount = 3,
                isLocked = false,
                hasNoValue = false,
            }
            reagent_bag_slots = 0
            ns.EnqueueVendorItem(2592, "毛料", 40)
            """
        )
        slots, copper = ns.CollectEligibleVendorSlots()
        reagent_slots = [slots[i] for i in range(1, len(slots) + 1) if int(slots[i].bag) == 5]
        self.assertEqual(reagent_slots, [])
        ns.SellQueuedVendorItems()
        lua.execute("flush_timers(10)")
        self.assertEqual(_sold_item_ids(lua), [])
        self.assertEqual(int(lua.globals().bags[5][1].itemID), 2592)

    def test_slash_vqueue_and_sell(self):
        lua, ns = _load_goblin_with_vendor()
        lua.execute(
            """
            now_ts = 6000
            register_item(2589, "亚麻布", 1, 50, 7, 5)
            ns.EnqueueVendorItem(2589, "亚麻布", 50)
            set_bag_slot(0, 1, 2589, 2, false, false)
            """
        )
        handler = lua.globals().SlashCmdList["GOBLINFLIP"]
        handler("vqueue")
        printed = [str(msg) for msg in lua.globals().printed.values()]
        self.assertTrue(any("卖店队列 1 件" in msg for msg in printed), printed)
        lua.globals().MerchantFrame.shown = True
        _fire_vendor_event(ns, "MERCHANT_SHOW")
        handler("sell")
        lua.execute("flush_timers(10)")
        self.assertEqual(_sold_item_ids(lua), [2589])
        handler("vqueue clear")
        self.assertEqual(_queue_ids(ns), [])


def _lua_same(lua, left, right):
    return bool(lua.eval("function(a, b) return a == b end")(left, right))


def _layout_points(region):
    points = []
    stored = region.points
    if stored is None:
        return points
    for i in range(1, len(stored) + 1):
        row = stored[i]
        points.append(
            (
                str(row[1]),
                row[2],
                str(row[3]) if row[3] is not None else None,
                float(row[4] or 0),
                float(row[5] or 0),
            )
        )
    return points


def _has_layout_point(lua, region, point, relative, relative_point, x, y):
    for item in _layout_points(region):
        if (
            item[0] == point
            and _lua_same(lua, item[1], relative)
            and item[2] == relative_point
            and item[3] == x
            and item[4] == y
        ):
            return True
    return False


class GoblinFlipTextBoundsTests(unittest.TestCase):
    def test_flip_panel_dynamic_text_stays_inside_frame(self):
        lua, ns = _load_goblin_with_panel()
        lua.execute("ns:InitFlipPanel(); ns:ShowFlipPanel(); ns:RefreshFlipPanel()")
        panel = ns.flipPanel
        empty = panel.emptyText
        self.assertTrue(_has_layout_point(lua, empty, "LEFT", panel.list, "LEFT", 12, 0))
        self.assertTrue(_has_layout_point(lua, empty, "RIGHT", panel.list, "RIGHT", -12, 0))
        self.assertFalse(_has_layout_point(lua, empty, "CENTER", panel.list, "CENTER", 0, 0))
        self.assertEqual(str(empty.justifyH), "CENTER")
        self.assertTrue(bool(empty.wordWrap))
        self.assertIn("/gf minprofit", str(empty.text))
        self.assertTrue(bool(empty.shown))

        capital = panel.capitalLine
        self.assertTrue(_has_layout_point(lua, capital, "TOPLEFT", panel.title, "BOTTOMLEFT", 0, -6))
        self.assertTrue(_has_layout_point(lua, capital, "RIGHT", panel, "RIGHT", -12, 0))
        self.assertEqual(str(capital.justifyH), "LEFT")
        self.assertFalse(bool(capital.wordWrap))
        lua.execute("ns.db.capitalCopper = 123456789; ns.db.maxSingleRatio = 0.30; ns:RefreshFlipPanel()")
        self.assertIn("金", str(panel.capitalLine.text))
        self.assertIn("银", str(panel.capitalLine.text))
        self.assertIn("铜", str(panel.capitalLine.text))
        self.assertFalse(bool(panel.capitalLine.wordWrap))

        status = panel.statusLine
        self.assertTrue(_has_layout_point(lua, status, "TOPLEFT", panel.watchBtn, "BOTTOMLEFT", 0, -6))
        self.assertTrue(_has_layout_point(lua, status, "RIGHT", panel, "RIGHT", -12, 0))
        self.assertEqual(str(status.justifyH), "LEFT")
        self.assertFalse(bool(status.wordWrap))
        lua.execute('ns:SetScanStatus("全服实时扫描中：已收 128 种，正在精准复核候选盘口并刷新侧栏成交列表")')
        self.assertFalse(bool(panel.statusLine.wordWrap))
        self.assertIn("全服实时扫描中", str(panel.statusLine.text))

        title = panel.title
        self.assertTrue(_has_layout_point(lua, title, "TOPLEFT", panel, "TOPLEFT", 12, -10))
        self.assertTrue(_has_layout_point(lua, title, "RIGHT", panel.heatmapBtn, "LEFT", -6, 0))
        self.assertEqual(str(title.justifyH), "LEFT")
        self.assertFalse(bool(title.wordWrap))
        self.assertIn("GoblinFlip v0.5.5", str(title.text))

    def test_vendor_sell_button_clamps_dynamic_label(self):
        lua, ns = _load_goblin_with_vendor()
        lua.execute(
            """
            now_ts = 7000
            register_item(2589, "亚麻布", 1, 6856, 7, 5)
            ns.EnqueueVendorItem(2589, "亚麻布", 6856)
            for slot = 1, 16 do
                set_bag_slot(0, slot, 2589, 1, false, false)
            end
            set_bag_slot(1, 1, 2589, 1, false, false)
            set_bag_slot(1, 2, 2589, 1, false, false)
            MerchantFrame.shown = true
            """
        )
        _fire_vendor_event(ns, "MERCHANT_SHOW")
        helper = ns.vendorSellerFrame
        self.assertEqual(int(helper.width), 276)
        self.assertEqual(int(helper.height), 32)
        self.assertEqual(int(helper.sellBtn.width), 236)
        self.assertEqual(int(helper.clearBtn.width), 28)
        label = helper.sellBtn.label
        self.assertTrue(_has_layout_point(lua, label, "LEFT", helper.sellBtn, "LEFT", 4, 0))
        self.assertTrue(_has_layout_point(lua, label, "RIGHT", helper.sellBtn, "RIGHT", -4, 0))
        self.assertEqual(str(label.justifyH), "CENTER")
        self.assertFalse(bool(label.wordWrap))
        text = str(label.text)
        self.assertIn("卖捡漏货 (18格", text)
        self.assertIn(str(ns.FormatMoney(18 * 6856)), text)
        self.assertIn("金", text)
        self.assertIn("银", text)
        self.assertIn("铜", text)
        clear_label = helper.clearBtn.label
        self.assertTrue(_has_layout_point(lua, clear_label, "LEFT", helper.clearBtn, "LEFT", 4, 0))
        self.assertTrue(_has_layout_point(lua, clear_label, "RIGHT", helper.clearBtn, "RIGHT", -4, 0))
        self.assertEqual(str(clear_label.justifyH), "CENTER")
        self.assertFalse(bool(clear_label.wordWrap))


def _load_goblin_with_safebuy():
    lua, ns = _load_goblin_with_panel()
    lua.execute(
        """
        ns:InitFlipPanel()
        ns:ShowFlipPanel()
        ns:InitSafeBuy()
        AuctionHouseFrame.shown = true
        """
    )
    frame = ns.safeBuyEventFrame
    frame.scripts["OnEvent"](frame, "AUCTION_HOUSE_SHOW")
    return lua, ns


def _place_bid_calls(lua):
    calls = []
    raw = lua.globals().place_bid_calls
    if raw is None:
        return calls
    for i in range(1, len(raw) + 1):
        row = raw[i]
        calls.append((int(row.auctionID), int(row.buyoutAmount)))
    return calls


def _fire_safebuy(ns, event, arg1=None):
    frame = ns.safeBuyEventFrame
    frame.scripts["OnEvent"](frame, event, arg1)


class GoblinFlipSafeBuyTests(unittest.TestCase):
    def _ready_ray(self, extra_lua=""):
        lua, ns = _load_goblin_with_safebuy()
        lua.execute(
            """
            register_item(4388, "退化射线", 1, 1000, 7, 3, 1, 1, 0)
            ns.db.minUnitProfit = 0
            ns.db.minProfit = 0
            ns.db.minProfitCopper = 0
            player_money = 100000
            place_bid_calls = {}
            item_results[4388] = {
                { auctionID = 101, buyoutAmount = 993, quantity = 1, containsOwnerItem = false },
                { auctionID = 102, buyoutAmount = 987, quantity = 1, containsOwnerItem = false },
                { auctionID = 103, buyoutAmount = 990, quantity = 1, containsOwnerItem = false },
                { auctionID = 104, buyoutAmount = 0, quantity = 1, containsOwnerItem = false, minBid = 900 },
                { auctionID = 105, buyoutAmount = 988, quantity = 1, containsOwnerItem = true },
            }
            """
            + extra_lua
        )
        ns.SetSafeBuyItemID(4388, "退化射线")
        _fire_safebuy(
            ns,
            "ITEM_SEARCH_RESULTS_UPDATED",
            lua.table_from({"itemID": 4388, "itemLevel": 0, "itemSuffix": 0, "battlePetSpeciesID": 0}),
        )
        return lua, ns

    def test_cheapest_eligible_listing_skips_ineligible_rows(self):
        lua, ns = self._ready_ray()
        cheapest, eligible, info = ns.FindCheapestSafeBuyListing(
            lua.table_from({"itemID": 4388, "itemLevel": 0, "itemSuffix": 0})
        )
        self.assertIsNotNone(cheapest)
        self.assertEqual(int(cheapest.auctionID), 102)
        self.assertEqual(int(cheapest.buyoutAmount), 987)
        self.assertEqual(int(cheapest.unitProfit), 13)
        self.assertEqual(len(eligible), 3)
        self.assertTrue(bool(info.nonStackable))
        ids = [int(eligible[i].auctionID) for i in range(1, len(eligible) + 1)]
        self.assertEqual(ids, [102, 103, 101])

    def test_filters_nonvendor_price_profit_money_and_cap(self):
        lua, ns = self._ready_ray()
        lua.execute(
            """
            register_item(5530, "致盲粉", 1, 125, 0, 0, 1, 20, 0)
            register_item(19019, "雷霆之怒", 5, 1000, 2, 7, 80, 1, 1)
            """
        )
        ns.db.minUnitProfit = 20
        cheapest, eligible, _ = ns.FindCheapestSafeBuyListing(
            lua.table_from({"itemID": 4388})
        )
        self.assertIsNone(cheapest)
        self.assertEqual(len(eligible), 0)

        ns.db.minUnitProfit = 0
        lua.globals().player_money = 980
        cheapest, eligible, _ = ns.FindCheapestSafeBuyListing(lua.table_from({"itemID": 4388}))
        self.assertEqual(len(eligible), 0)

        lua.globals().player_money = 100000
        ns.db.capitalCopper = 10000
        ns.db.maxSingleRatio = 0.05
        cheapest, eligible, _ = ns.FindCheapestSafeBuyListing(lua.table_from({"itemID": 4388}))
        self.assertEqual(len(eligible), 0)

        ns.db.capitalCopper = 300000
        ns.db.maxSingleRatio = 0.30
        lua.execute(
            """
            item_results[4388] = {
                { auctionID = 201, buyoutAmount = 1000, quantity = 1, containsOwnerItem = false },
                { auctionID = 202, buyoutAmount = 1001, quantity = 1, containsOwnerItem = false },
            }
            """
        )
        cheapest, eligible, _ = ns.FindCheapestSafeBuyListing(lua.table_from({"itemID": 4388}))
        self.assertIsNone(cheapest)

        ns.SetSafeBuyItemID(5530, "致盲粉")
        lua.execute(
            """
            item_results[5530] = {
                { auctionID = 301, buyoutAmount = 10, quantity = 1, containsOwnerItem = false },
            }
            """
        )
        cheapest, eligible, info = ns.FindCheapestSafeBuyListing(lua.table_from({"itemID": 5530}))
        self.assertFalse(bool(info.nonStackable))
        self.assertEqual(len(eligible), 0)

        ns.SetSafeBuyItemID(19019, "雷霆之怒")
        lua.execute(
            """
            item_results[19019] = {
                { auctionID = 401, buyoutAmount = 100, quantity = 1, containsOwnerItem = false },
            }
            """
        )
        cheapest, eligible, _ = ns.FindCheapestSafeBuyListing(lua.table_from({"itemID": 19019}))
        self.assertEqual(len(eligible), 0)

    def test_one_click_places_one_bid_and_locks_until_refresh(self):
        lua, ns = self._ready_ray()
        self.assertTrue(bool(ns.safeBuyFrame.buyBtn.enabled))
        ns.safeBuyFrame.buyBtn.scripts["OnClick"]()
        self.assertEqual(_place_bid_calls(lua), [(102, 987)])
        self.assertTrue(bool(ns.IsSafeBuyInFlight()))
        self.assertFalse(bool(ns.safeBuyFrame.buyBtn.enabled))
        ns.safeBuyFrame.buyBtn.scripts["OnClick"]()
        ns.ExecuteSafeBuyClick()
        self.assertEqual(_place_bid_calls(lua), [(102, 987)])

        lua.execute(
            """
            item_results[4388] = {
                { auctionID = 103, buyoutAmount = 990, quantity = 1, containsOwnerItem = false },
                { auctionID = 101, buyoutAmount = 993, quantity = 1, containsOwnerItem = false },
            }
            """
        )
        _fire_safebuy(
            ns,
            "ITEM_SEARCH_RESULTS_UPDATED",
            lua.table_from({"itemID": 4388, "itemLevel": 0, "itemSuffix": 0}),
        )
        self.assertFalse(bool(ns.IsSafeBuyInFlight()))
        self.assertTrue(bool(ns.safeBuyFrame.buyBtn.enabled))
        ns.ExecuteSafeBuyClick()
        self.assertEqual(_place_bid_calls(lua), [(102, 987), (103, 990)])

    def test_inflight_lock_releases_on_throttle_ready_and_timeout(self):
        lua, ns = self._ready_ray()
        ns.ExecuteSafeBuyClick()
        self.assertTrue(bool(ns.IsSafeBuyInFlight()))
        _fire_safebuy(ns, "AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
        self.assertFalse(bool(ns.IsSafeBuyInFlight()))

        lua.execute("place_bid_calls = {}")
        lua.execute(
            """
            item_results[4388] = {
                { auctionID = 102, buyoutAmount = 987, quantity = 1, containsOwnerItem = false },
            }
            """
        )
        ns.ExecuteSafeBuyClick()
        self.assertEqual(_place_bid_calls(lua), [(102, 987)])
        self.assertTrue(bool(ns.IsSafeBuyInFlight()))
        lua.execute("flush_timers(5)")
        self.assertFalse(bool(ns.IsSafeBuyInFlight()))

        lua.execute("place_bid_calls = {}")
        lua.execute(
            """
            item_results[4388] = {
                { auctionID = 501, buyoutAmount = 987, quantity = 1, containsOwnerItem = false },
            }
            """
        )
        ns.ExecuteSafeBuyClick()
        self.assertTrue(bool(ns.IsSafeBuyInFlight()))
        delays = [float(v) for v in lua.globals().timer_delays.values()]
        self.assertIn(2.5, delays)
        lua.execute("flush_timers(5)")
        self.assertFalse(bool(ns.IsSafeBuyInFlight()))
        self.assertTrue(bool(ns.safeBuyFrame.buyBtn.enabled))

    def test_price_guard_locks_when_listings_exhausted_or_price_rises(self):
        lua, ns = self._ready_ray()
        self.assertTrue(bool(ns.GetSafeBuyState().canBuy))
        lua.execute(
            """
            item_results[4388] = {
                { auctionID = 601, buyoutAmount = 1000, quantity = 1, containsOwnerItem = false },
                { auctionID = 602, buyoutAmount = 1200, quantity = 1, containsOwnerItem = false },
            }
            """
        )
        _fire_safebuy(
            ns,
            "ITEM_SEARCH_RESULTS_UPDATED",
            lua.table_from({"itemID": 4388}),
        )
        state = ns.GetSafeBuyState()
        self.assertFalse(bool(state.canBuy))
        self.assertEqual(str(state.reason), "none")
        self.assertFalse(bool(ns.safeBuyFrame.buyBtn.enabled))
        ns.ExecuteSafeBuyClick()
        self.assertEqual(_place_bid_calls(lua), [])

        lua.execute("item_results[4388] = {}")
        _fire_safebuy(ns, "ITEM_SEARCH_RESULTS_UPDATED", lua.table_from({"itemID": 4388}))
        self.assertFalse(bool(ns.safeBuyFrame.buyBtn.enabled))
        self.assertIn("无可买挂单", str(ns.safeBuyFrame.status.text))

    def test_purchase_enqueues_vendor_queue(self):
        lua, ns = self._ready_ray()
        ns.ExecuteSafeBuyClick()
        self.assertEqual(int(ns.db.vendorQueue[4388].unitVendor), 1000)
        self.assertEqual(str(ns.db.vendorQueue[4388].name), "退化射线")
        self.assertEqual(int(ns.db.vendorQueue[4388].remainingQty), 1)

    def test_next_vendor_deal_navigates_last_deals(self):
        lua, ns = self._ready_ray()
        lua.execute(
            """
            ns.lastDeals = {
                { kind = "VENDOR", tag = "[卖店]", itemID = 4388, name = "退化射线" },
                { kind = "DISENCHANT", tag = "[拆魔]", itemID = 7935, name = "精制秘银胸甲" },
                { kind = "VENDOR", tag = "[卖店]", itemID = 2589, name = "亚麻布" },
                { kind = "VENDOR", tag = "[卖店]", itemID = 2592, name = "毛料" },
            }
            search_queries = {}
            """
        )
        ns.safeBuyFrame.nextBtn.scripts["OnClick"]()
        self.assertEqual(int(ns.GetSafeBuyState().itemID), 2589)
        queries = [int(x) for x in lua.globals().search_queries.values()]
        self.assertEqual(queries[-1], 2589)
        ok, item_id = ns.JumpToNextVendorDeal()
        self.assertTrue(bool(ok))
        self.assertEqual(int(item_id), 2592)
        ok, item_id = ns.JumpToNextVendorDeal()
        self.assertTrue(bool(ok))
        self.assertEqual(int(item_id), 4388)

    def test_closed_ah_and_stackable_view_disable_buy(self):
        lua, ns = self._ready_ray()
        lua.execute(
            """
            register_item(2589, "亚麻布", 1, 25, 7, 5, 1, 20, 0)
            item_results[2589] = {
                { auctionID = 701, buyoutAmount = 10, quantity = 20, containsOwnerItem = false },
            }
            """
        )
        ns.SetSafeBuyItemID(2589, "亚麻布")
        _fire_safebuy(ns, "ITEM_SEARCH_RESULTS_UPDATED", lua.table_from({"itemID": 2589}))
        self.assertFalse(bool(ns.GetSafeBuyState().canBuy))
        self.assertEqual(str(ns.GetSafeBuyState().reason), "stackable")
        self.assertFalse(bool(ns.safeBuyFrame.buyBtn.enabled))

        lua.globals().AuctionHouseFrame.shown = False
        _fire_safebuy(ns, "AUCTION_HOUSE_CLOSED")
        self.assertFalse(bool(ns.safeBuyFrame.shown))
        ns.ExecuteSafeBuyClick()
        self.assertEqual(_place_bid_calls(lua), [])

    def test_safe_buy_bar_clamps_dynamic_text(self):
        lua, ns = self._ready_ray()
        bar = ns.safeBuyFrame
        self.assertEqual(int(bar.width), 332)
        self.assertEqual(int(bar.height), 58)
        self.assertTrue(_has_layout_point(lua, bar.status, "TOPLEFT", bar, "TOPLEFT", 8, -6))
        self.assertTrue(_has_layout_point(lua, bar.status, "TOPRIGHT", bar, "TOPRIGHT", -8, -6))
        self.assertEqual(str(bar.status.justifyH), "LEFT")
        self.assertFalse(bool(bar.status.wordWrap))
        self.assertIn("退化射线", str(bar.status.text))
        self.assertIn("余3", str(bar.status.text))
        buy_label = bar.buyBtn.label
        self.assertTrue(_has_layout_point(lua, buy_label, "LEFT", bar.buyBtn, "LEFT", 4, 0))
        self.assertTrue(_has_layout_point(lua, buy_label, "RIGHT", bar.buyBtn, "RIGHT", -4, 0))
        self.assertEqual(str(buy_label.justifyH), "CENTER")
        self.assertFalse(bool(buy_label.wordWrap))
        self.assertIn("安全买 1 件", str(buy_label.text))
        next_label = bar.nextBtn.label
        self.assertTrue(_has_layout_point(lua, next_label, "LEFT", bar.nextBtn, "LEFT", 4, 0))
        self.assertTrue(_has_layout_point(lua, next_label, "RIGHT", bar.nextBtn, "RIGHT", -4, 0))
        self.assertFalse(bool(next_label.wordWrap))
        self.assertEqual(str(next_label.text), "下一件")
        lua.execute('register_item(4388, "超级超级超级长的退化射线测试名称防止溢出", 1, 1000, 7, 3, 1, 1, 0)')
        ns.RefreshSafeBuyBar()
        self.assertFalse(bool(bar.status.wordWrap))
        self.assertFalse(bool(buy_label.wordWrap))

    def test_decimal_silver_slash_and_minprofit_sync(self):
        lua, ns = _load_goblin()
        handler = lua.globals().SlashCmdList["GOBLINFLIP"]
        handler("minprofit 0.5")
        handler("minunit 0.5")
        self.assertEqual(int(ns.db.minProfit), 50)
        self.assertEqual(int(ns.db.minProfitCopper), 50)
        self.assertEqual(int(ns.db.minUnitProfit), 50)
        handler("minprofit 0")
        self.assertEqual(int(ns.db.minProfit), 0)
        self.assertEqual(int(ns.db.minProfitCopper), 0)
        ns.db.minProfit = 1234
        ns.db.minProfitCopper = 9
        ns.SanitizeDB(ns.db)
        self.assertEqual(int(ns.db.minProfit), 1234)
        self.assertEqual(int(ns.db.minProfitCopper), 1234)
        printed = [str(msg) for msg in lua.globals().printed.values()]
        self.assertTrue(any("最低总利润已设为" in msg for msg in printed), printed)


def _load_goblin_with_vendor_and_safebuy():
    lua, ns = _load_goblin_with_vendor()
    lua.execute(
        """
        ns:InitSafeBuy()
        AuctionHouseFrame.shown = true
        """
    )
    frame = ns.safeBuyEventFrame
    frame.scripts["OnEvent"](frame, "AUCTION_HOUSE_SHOW")
    return lua, ns


class GoblinFlipVendorQueueGraceTests(unittest.TestCase):
    def test_native_ah_multitrip_keeps_queue_for_sliding_grace(self):
        lua, ns = _load_goblin_with_vendor()
        lua.execute(
            """
            now_ts = 10000
            register_item(2589, "亚麻布", 1, 50, 7, 5)
            ns.EnqueueVendorItem(2589, "亚麻布", 50)
            set_bag_slot(0, 1, 2589, 8, false, false)
            set_bag_slot(0, 2, 2589, 8, false, false)
            MerchantFrame.shown = true
            """
        )
        _fire_vendor_event(ns, "MERCHANT_SHOW")
        self.assertTrue(bool(ns.vendorSellerFrame.shown))
        ns.SellQueuedVendorItems()
        lua.execute("flush_timers(10)")
        self.assertEqual(_sold_item_ids(lua), [2589, 2589])
        self.assertEqual(_queue_ids(ns), [2589])
        self.assertIsNone(ns.db.vendorQueue[2589].remainingQty)
        self.assertEqual(int(ns.db.vendorQueue[2589].graceUntil), 10120)
        self.assertFalse(bool(ns.vendorSellerFrame.shown))

        lua.execute("now_ts = 10060")
        _fire_vendor_event(ns, "MERCHANT_SHOW")
        self.assertEqual(_queue_ids(ns), [2589])
        self.assertFalse(bool(ns.vendorSellerFrame.shown))

        lua.execute(
            """
            sold_slots = {}
            set_bag_slot(0, 1, 2589, 6, false, false)
            """
        )
        _fire_vendor_event(ns, "MERCHANT_SHOW")
        self.assertTrue(bool(ns.vendorSellerFrame.shown))
        self.assertIn("卖捡漏货 (1格", str(ns.vendorSellerFrame.sellBtn.label.text))
        ns.SellQueuedVendorItems()
        lua.execute("flush_timers(10)")
        self.assertEqual(_sold_item_ids(lua), [2589])
        self.assertEqual(_queue_ids(ns), [2589])
        self.assertEqual(int(ns.db.vendorQueue[2589].graceUntil), 10180)
        self.assertFalse(bool(ns.vendorSellerFrame.shown))

        lua.execute("now_ts = 10180")
        ns.PruneVendorQueue()
        self.assertEqual(_queue_ids(ns), [])

    def test_safebuy_remaining_qty_survives_past_grace_until_sold_out(self):
        lua, ns = _load_goblin_with_vendor_and_safebuy()
        lua.execute(
            """
            now_ts = 20000
            register_item(4388, "退化射线", 1, 1000, 7, 3, 1, 1, 0)
            ns.db.minUnitProfit = 0
            ns.db.minProfit = 0
            ns.db.minProfitCopper = 0
            player_money = 100000
            place_bid_calls = {}
            item_results[4388] = {
                { auctionID = 801, buyoutAmount = 900, quantity = 1, containsOwnerItem = false },
                { auctionID = 802, buyoutAmount = 901, quantity = 1, containsOwnerItem = false },
                { auctionID = 803, buyoutAmount = 902, quantity = 1, containsOwnerItem = false },
            }
            """
        )
        ns.SetSafeBuyItemID(4388, "退化射线")
        _fire_safebuy(
            ns,
            "ITEM_SEARCH_RESULTS_UPDATED",
            lua.table_from({"itemID": 4388, "itemLevel": 0, "itemSuffix": 0, "battlePetSpeciesID": 0}),
        )
        ns.ExecuteSafeBuyClick()
        lua.execute(
            """
            item_results[4388] = {
                { auctionID = 802, buyoutAmount = 901, quantity = 1, containsOwnerItem = false },
                { auctionID = 803, buyoutAmount = 902, quantity = 1, containsOwnerItem = false },
            }
            """
        )
        _fire_safebuy(ns, "ITEM_SEARCH_RESULTS_UPDATED", lua.table_from({"itemID": 4388}))
        ns.ExecuteSafeBuyClick()
        lua.execute(
            """
            item_results[4388] = {
                { auctionID = 803, buyoutAmount = 902, quantity = 1, containsOwnerItem = false },
            }
            """
        )
        _fire_safebuy(ns, "ITEM_SEARCH_RESULTS_UPDATED", lua.table_from({"itemID": 4388}))
        ns.ExecuteSafeBuyClick()
        self.assertEqual(int(ns.db.vendorQueue[4388].remainingQty), 3)

        lua.execute(
            """
            set_bag_slot(0, 1, 4388, 1, false, false)
            set_bag_slot(0, 2, 4388, 1, false, false)
            MerchantFrame.shown = true
            """
        )
        _fire_vendor_event(ns, "MERCHANT_SHOW")
        ns.SellQueuedVendorItems()
        lua.execute("flush_timers(10)")
        self.assertEqual(_sold_item_ids(lua).count(4388), 2)
        self.assertEqual(int(ns.db.vendorQueue[4388].remainingQty), 1)
        self.assertIsNone(ns.db.vendorQueue[4388].graceUntil)
        self.assertEqual(_queue_ids(ns), [4388])

        lua.execute("now_ts = 20121")
        ns.PruneVendorQueue()
        self.assertEqual(_queue_ids(ns), [4388])
        self.assertEqual(int(ns.db.vendorQueue[4388].remainingQty), 1)
        _fire_vendor_event(ns, "MERCHANT_SHOW")
        self.assertFalse(bool(ns.vendorSellerFrame.shown))

        lua.execute(
            """
            sold_slots = {}
            now_ts = 20130
            set_bag_slot(0, 1, 4388, 1, false, false)
            """
        )
        _fire_vendor_event(ns, "MERCHANT_SHOW")
        self.assertTrue(bool(ns.vendorSellerFrame.shown))
        ns.SellQueuedVendorItems()
        lua.execute("flush_timers(10)")
        self.assertEqual(_sold_item_ids(lua), [4388])
        self.assertEqual(int(ns.db.vendorQueue[4388].remainingQty), 0)
        self.assertEqual(int(ns.db.vendorQueue[4388].graceUntil), 20250)
        self.assertEqual(_queue_ids(ns), [4388])

        lua.execute("now_ts = 20250")
        ns.PruneVendorQueue()
        self.assertEqual(_queue_ids(ns), [])

    def test_clear_button_and_slash_wipe_queue_during_grace_or_remaining(self):
        lua, ns = _load_goblin_with_vendor()
        lua.execute(
            """
            now_ts = 30000
            register_item(2589, "亚麻布", 1, 50, 7, 5)
            ns.db.vendorQueue = {
                [2589] = {
                    name = "亚麻布",
                    unitVendor = 50,
                    addedAt = 30000,
                    remainingQty = 4,
                    graceUntil = 30120,
                },
            }
            MerchantFrame.shown = true
            """
        )
        _fire_vendor_event(ns, "MERCHANT_SHOW")
        self.assertFalse(bool(ns.vendorSellerFrame.shown))
        ns.vendorSellerFrame.clearBtn.scripts["OnClick"]()
        self.assertEqual(_queue_ids(ns), [])

        lua.execute(
            """
            ns.db.vendorQueue = {
                [2589] = {
                    name = "亚麻布",
                    unitVendor = 50,
                    addedAt = 30000,
                    remainingQty = 2,
                },
            }
            """
        )
        handler = lua.globals().SlashCmdList["GOBLINFLIP"]
        handler("vqueue clear")
        self.assertEqual(_queue_ids(ns), [])
        ns.ClearVendorQueue()
        self.assertEqual(_queue_ids(ns), [])

    def test_merchant_popup_stays_hidden_when_bags_empty_during_grace(self):
        lua, ns = _load_goblin_with_vendor()
        lua.execute(
            """
            now_ts = 40000
            register_item(2589, "亚麻布", 1, 50, 7, 5)
            ns.EnqueueVendorItem(2589, "亚麻布", 50)
            set_bag_slot(0, 1, 2589, 3, false, false)
            MerchantFrame.shown = true
            """
        )
        _fire_vendor_event(ns, "MERCHANT_SHOW")
        ns.SellQueuedVendorItems()
        lua.execute("flush_timers(10)")
        self.assertEqual(_queue_ids(ns), [2589])
        self.assertEqual(int(ns.db.vendorQueue[2589].graceUntil), 40120)
        lua.execute("now_ts = 40030")
        _fire_vendor_event(ns, "MERCHANT_SHOW")
        self.assertEqual(_queue_ids(ns), [2589])
        self.assertFalse(bool(ns.vendorSellerFrame.shown))
        slots, copper = ns.CollectEligibleVendorSlots()
        self.assertEqual(len(slots), 0)
        self.assertEqual(int(copper), 0)


if __name__ == "__main__":
    unittest.main()
