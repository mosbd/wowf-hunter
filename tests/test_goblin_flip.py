import unittest
from pathlib import Path

from lupa import LuaRuntime

REPO_ROOT = Path(__file__).resolve().parents[1]


GOBLIN_STUBS = r"""
GoblinFlipDB = {}
SlashCmdList = {}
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
C_Timer = {
    After = function(_, fn)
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

item_db = {}
function register_item(id, name, quality, sell, classID, subClassID)
    item_db[id] = {
        name = name,
        quality = quality,
        sell = sell,
        classID = classID,
        subClassID = subClassID,
    }
end
GetItemInfo = function(id)
    local it = item_db[id]
    if not it then
        return nil
    end
    return it.name, "item:" .. id, it.quality, 1, 1, "x", "y", 20, "", 1, it.sell, it.classID, it.subClassID
end
C_Item = {
    GetItemInfo = GetItemInfo,
    RequestLoadItemDataByID = function() end,
}

replicate_items = {}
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
}

AuctionHouseFrame = {
    shown = true,
    IsShown = function(self) return self.shown end,
    HookScript = function() end,
}
"""


def _load_goblin():
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(GOBLIN_STUBS)
    lua.execute("ns = {}")
    loader = lua.eval("function(path, ns) assert(loadfile(path))(nil, ns) end")
    for name in ("Core.lua", "Arbitrage.lua", "Scanner.lua"):
        loader(str(REPO_ROOT / "GoblinFlip" / name), lua.globals().ns)
    lua.execute(
        """
        GoblinFlipDB = GoblinFlipDB or {}
        ns.db = GoblinFlipDB
        ns.db.capitalCopper = 300000
        ns.db.maxSingleRatio = 0.30
        ns.db.minProfitCopper = 1000
        ns.db.minRoiPct = 20
        ns.db.minListings = 3
        ns.db.ahCutRate = 0.05
        ns.db.priceHistory = {}
        ns.db.lastScanAt = 0
        """
    )
    return lua, lua.globals().ns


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
        "minUnit": tiers[0][0],
        "minUnitBuyout": tiers[0][0],
        "secondUnitBuyout": tiers[1][0] if len(tiers) > 1 else None,
        "medianUnit": kwargs.get("medianUnit", tiers[0][0]),
        "tiers": _tiers(lua, tiers),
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
            listingCount=3,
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
            listingCount=3,
            totalQty=11,
            medianUnit=1000,
            tiers=[(1000, 10), (50000, 1)],
        )
        deal = ns.EvaluateGapDeal(item_agg, None, settings)
        capped_raw = min(50000, int(1000 * 1.35))
        self.assertEqual(capped_raw, 1350)
        if deal is not None:
            self.assertLessEqual(int(deal.rawSell), 1350)
            self.assertLess(int(deal.sellPrice), 50000)
            self.assertEqual(int(deal.nextWallPrice), 50000)
        else:
            # Cap pulls the target sell back toward median; 25% margin may fail.
            sell_price = max(1, capped_raw - 1)
            net_per = int(sell_price * 0.95) - 1000
            self.assertLess(net_per / 1000, 0.25)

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
            listingCount=1,
            totalQty=1,
            medianUnit=10000,
            classID=9,
            tiers=[(4000, 1)],
        )
        history = lua.table_from({"seenScans": 3, "medianUnit": 10000})
        deal = ns.EvaluateSnipeDeal(item_agg, history, settings)
        self.assertIsNotNone(deal)
        self.assertEqual(deal.kind, "SNIPE")
        self.assertEqual(int(deal.refUnit), 10000)
        self.assertLessEqual(int(deal.unitBuyout), int(10000 * 0.65))
        self.assertGreaterEqual(float(deal.roiPct), 30)
        self.assertEqual(int(deal.buyQty), 1)

        expensive = _agg(
            lua,
            quality=2,
            listingCount=1,
            totalQty=1,
            medianUnit=10000,
            tiers=[(90001, 1)],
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
                    listingCount=3,
                    totalQty=12,
                    medianUnit=1800,
                    tiers=[(1000, 8), (1800, 4)],
                ),
                103: _agg(
                    lua,
                    itemID=103,
                    name="设计图",
                    quality=3,
                    listingCount=1,
                    totalQty=1,
                    medianUnit=10000,
                    classID=9,
                    tiers=[(3000, 1)],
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
            """
        )
        linen.minUnit = 60
        linen.minUnitBuyout = 60
        ns.UpdatePriceHistory(db, aggregates, 2000)
        hist = db.priceHistory[2589]
        self.assertEqual(int(hist.seenScans), 4)
        self.assertEqual(int(hist.medianUnit), 55)
        self.assertEqual(int(hist.lastScanAt), 2000)

        lua.execute(
            """
            local samples = {}
            for i = 1, 14 do samples[i] = i * 10 end
            ns.db.priceHistory[2589].samples = samples
            ns.db.priceHistory[2589].seenScans = 14
            """
        )
        linen.minUnit = 999
        linen.minUnitBuyout = 999
        ns.UpdatePriceHistory(db, aggregates, 3000)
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
            ns.db.priceHistory[4306] = { samples = {10000, 10000}, medianUnit = 10000, seenScans = 2, lastScanAt = 1 }
            replicate_items = {
                { name = "图样", count = 1, quality = 2, buyout = 4000, itemID = 4306 },
            }
            """
        )
        ns.BeginProcessReplicateList()
        lua.execute("flush_timers(20)")
        deals = ns.lastDeals
        self.assertGreaterEqual(len(deals), 1)
        self.assertEqual(deals[1].kind, "SNIPE")
        self.assertEqual(int(deals[1].refUnit), 10000)
        self.assertEqual(int(ns.db.priceHistory[4306].seenScans), 3)


class GoblinFlipFormatTests(unittest.TestCase):
    def test_format_money_and_default_capital(self):
        lua, ns = _load_goblin()
        self.assertEqual(ns.FormatMoney(300000), "30金")
        self.assertEqual(ns.FormatMoney(90000), "9金")
        self.assertEqual(ns.FormatMoney(1000), "10银")
        self.assertEqual(int(ns.GetMaxSingleCopper(ns.db)), 90000)


if __name__ == "__main__":
    unittest.main()
