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
            0, 0, row.buyout, 0, nil, nil, nil, nil, row.saleStatus or 0, row.itemID, true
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


class GoblinFlipVendorTests(unittest.TestCase):
    def test_vendor_flip_ignores_ah_cut_and_requires_one_silver_profit(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        listing = lua.table_from(
            {
                "itemID": 2589,
                "name": "亚麻布",
                "count": 10,
                "quality": 1,
                "buyoutPrice": 400,
                "unitBuyout": 40,
                "vendorSellPrice": 50,
            }
        )
        deal = ns.EvaluateVendorDeal(listing, settings)
        self.assertIsNotNone(deal)
        self.assertEqual(deal.kind, "VENDOR")
        self.assertEqual(int(deal.netProfit), 100)
        self.assertEqual(int(deal.ahCutRate), 0)

        noise = lua.table_from(
            {
                "itemID": 2589,
                "name": "亚麻布",
                "count": 1,
                "quality": 1,
                "buyoutPrice": 49,
                "unitBuyout": 49,
                "vendorSellPrice": 50,
            }
        )
        self.assertIsNone(ns.EvaluateVendorDeal(noise, settings))

        equal = lua.table_from(
            {
                "itemID": 2589,
                "count": 10,
                "buyoutPrice": 500,
                "unitBuyout": 50,
                "vendorSellPrice": 50,
            }
        )
        self.assertIsNone(ns.EvaluateVendorDeal(equal, settings))


class GoblinFlipSnipeTests(unittest.TestCase):
    def test_snipe_uses_min_of_second_and_median_and_nine_gold_cap(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        self.assertEqual(int(settings.maxSingleCopper), 90000)

        listing = lua.table_from(
            {
                "itemID": 4306,
                "name": "丝绸",
                "count": 1,
                "quality": 1,
                "buyoutPrice": 2000,
                "unitBuyout": 2000,
                "classID": 7,
            }
        )
        item_agg = lua.table_from(
            {
                "listingCount": 4,
                "secondUnitBuyout": 4000,
                "minUnitBuyout": 2000,
                "classID": 7,
            }
        )
        history = lua.table_from({"seenScans": 3, "medianUnit": 5000})
        deal = ns.EvaluateSnipeDeal(listing, item_agg, history, settings)
        self.assertIsNotNone(deal)
        self.assertEqual(deal.kind, "SNIPE")
        self.assertEqual(int(deal.refUnit), 4000)
        self.assertEqual(int(deal.netUnitProfit), 1800)
        self.assertEqual(int(deal.netProfit), 1800)
        self.assertGreaterEqual(float(deal.roiPct), 20)
        self.assertTrue(deal.fastMoving)

        over_cap = lua.table_from(
            {
                "itemID": 4306,
                "count": 1,
                "quality": 1,
                "buyoutPrice": 90001,
                "unitBuyout": 90001,
                "classID": 7,
            }
        )
        self.assertIsNone(ns.EvaluateSnipeDeal(over_cap, item_agg, history, settings))

        at_cap = lua.table_from(
            {
                "itemID": 4306,
                "count": 1,
                "quality": 1,
                "buyoutPrice": 90000,
                "unitBuyout": 2000,
                "classID": 7,
            }
        )
        # buyout equals the 9g cap, unit price still cheap enough versus ref 4000
        capped = ns.EvaluateSnipeDeal(at_cap, item_agg, history, settings)
        self.assertIsNotNone(capped)

    def test_gray_junk_is_skipped_unless_vendor_flip(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        listing = lua.table_from(
            {
                "itemID": 1,
                "count": 1,
                "quality": 0,
                "buyoutPrice": 100,
                "unitBuyout": 100,
                "classID": 7,
            }
        )
        item_agg = lua.table_from({"listingCount": 5, "secondUnitBuyout": 400, "classID": 7})
        self.assertIsNone(ns.EvaluateSnipeDeal(listing, item_agg, None, settings))


class GoblinFlipAntiBaitTests(unittest.TestCase):
    def test_rejects_thin_market_without_history(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        listing = lua.table_from(
            {
                "itemID": 929,
                "count": 1,
                "quality": 1,
                "buyoutPrice": 1000,
                "unitBuyout": 1000,
                "classID": 0,
            }
        )
        thin = lua.table_from({"listingCount": 1, "secondUnitBuyout": 0, "classID": 0})
        self.assertFalse(ns.PassesLiquidityGuard(thin, None, settings))
        self.assertIsNone(ns.EvaluateSnipeDeal(listing, thin, None, settings))

        two = lua.table_from({"listingCount": 2, "secondUnitBuyout": 5000, "classID": 0})
        self.assertFalse(ns.PassesLiquidityGuard(two, None, settings))
        self.assertIsNone(ns.EvaluateSnipeDeal(listing, two, None, settings))

    def test_history_can_unlock_thin_market(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        listing = lua.table_from(
            {
                "itemID": 929,
                "count": 1,
                "quality": 2,
                "buyoutPrice": 1000,
                "unitBuyout": 1000,
                "classID": 0,
            }
        )
        thin = lua.table_from({"listingCount": 1, "classID": 0})
        history = lua.table_from({"seenScans": 2, "medianUnit": 4000})
        self.assertTrue(ns.PassesLiquidityGuard(thin, history, settings))
        deal = ns.EvaluateSnipeDeal(listing, thin, history, settings)
        self.assertIsNotNone(deal)
        self.assertEqual(int(deal.refUnit), 4000)


class GoblinFlipSortTests(unittest.TestCase):
    def test_vendor_then_fast_snipe_then_regular_snipe(self):
        lua, ns = _load_goblin()
        settings = _settings(lua)
        aggregates = lua.table_from(
            {
                101: lua.table_from(
                    {
                        "itemID": 101,
                        "name": "治疗药水",
                        "listingCount": 4,
                        "secondUnitBuyout": 5000,
                        "classID": 0,
                        "listings": lua.table_from(
                            [
                                lua.table_from(
                                    {
                                        "itemID": 101,
                                        "name": "治疗药水",
                                        "count": 1,
                                        "quality": 1,
                                        "buyoutPrice": 2000,
                                        "unitBuyout": 2000,
                                        "vendorSellPrice": 10,
                                        "classID": 0,
                                    }
                                )
                            ]
                        ),
                    }
                ),
                102: lua.table_from(
                    {
                        "itemID": 102,
                        "name": "铜矿石",
                        "listingCount": 4,
                        "secondUnitBuyout": 8000,
                        "classID": 7,
                        "listings": lua.table_from(
                            [
                                lua.table_from(
                                    {
                                        "itemID": 102,
                                        "name": "铜矿石",
                                        "count": 1,
                                        "quality": 1,
                                        "buyoutPrice": 1000,
                                        "unitBuyout": 1000,
                                        "vendorSellPrice": 10,
                                        "classID": 7,
                                    }
                                )
                            ]
                        ),
                    }
                ),
                103: lua.table_from(
                    {
                        "itemID": 103,
                        "name": "破布",
                        "listingCount": 3,
                        "vendorSellPrice": 80,
                        "listings": lua.table_from(
                            [
                                lua.table_from(
                                    {
                                        "itemID": 103,
                                        "name": "破布",
                                        "count": 10,
                                        "quality": 0,
                                        "buyoutPrice": 200,
                                        "unitBuyout": 20,
                                        "vendorSellPrice": 80,
                                        "classID": 15,
                                    }
                                )
                            ]
                        ),
                    }
                ),
                104: lua.table_from(
                    {
                        "itemID": 104,
                        "name": "优质治疗药水",
                        "listingCount": 5,
                        "secondUnitBuyout": 9000,
                        "classID": 0,
                        "listings": lua.table_from(
                            [
                                lua.table_from(
                                    {
                                        "itemID": 104,
                                        "name": "优质治疗药水",
                                        "count": 1,
                                        "quality": 1,
                                        "buyoutPrice": 1500,
                                        "unitBuyout": 1500,
                                        "vendorSellPrice": 10,
                                        "classID": 0,
                                    }
                                )
                            ]
                        ),
                    }
                ),
            }
        )
        deals = ns.EvaluateScan(aggregates, lua.table_from({}), settings)
        kinds = [(deals[i].kind, bool(deals[i].fastMoving), int(deals[i].itemID), int(deals[i].netProfit)) for i in range(1, len(deals) + 1)]
        self.assertGreaterEqual(len(kinds), 3)
        self.assertEqual(kinds[0][0], "VENDOR")
        fast_idx = next(i for i, row in enumerate(kinds) if row[0] == "SNIPE" and row[1])
        slow_idx = next((i for i, row in enumerate(kinds) if row[0] == "SNIPE" and not row[1]), None)
        self.assertTrue(all(row[0] == "VENDOR" for row in kinds[:fast_idx]))
        if slow_idx is not None:
            self.assertLess(fast_idx, slow_idx)
        vendor_profits = [row[3] for row in kinds if row[0] == "VENDOR"]
        self.assertEqual(vendor_profits, sorted(vendor_profits, reverse=True))
        fast_profits = [row[3] for row in kinds if row[0] == "SNIPE" and row[1]]
        self.assertEqual(fast_profits, sorted(fast_profits, reverse=True))


class GoblinFlipScannerTests(unittest.TestCase):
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
                { name = "丝绸", count = 1, quality = 1, buyout = 0, itemID = 4306 },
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
        # next scan min unit 60 -> samples 40,50,70,60 median floor((50+60)/2)=55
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
        self.assertEqual(int(aggregates[2589].minUnitBuyout), 10)
        self.assertEqual(int(aggregates[2589].secondUnitBuyout), 20)
        self.assertGreaterEqual(int(ns.db.priceHistory[2589].seenScans), 1)


class GoblinFlipFormatTests(unittest.TestCase):
    def test_format_money_and_default_capital(self):
        lua, ns = _load_goblin()
        self.assertEqual(ns.FormatMoney(300000), "30金")
        self.assertEqual(ns.FormatMoney(90000), "9金")
        self.assertEqual(ns.FormatMoney(1000), "10银")
        self.assertEqual(int(ns.GetMaxSingleCopper(ns.db)), 90000)


if __name__ == "__main__":
    unittest.main()
