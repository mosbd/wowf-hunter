local _, ns = ...

-- ============================================================================
-- GoblinFlip 卖店队列契约
--
-- 左键 [卖店] 成交行写入 GoblinFlipDB.vendorQueue[itemID] =
--   { name, unitVendor, addedAt, remainingQty, graceUntil }。
--   DISENCHANT / GAP / SNIPE 不得入队。
-- 超过 86400 秒的条目自动剔除。
-- 安全买 1 件每成功 PlaceBid 一次，remainingQty +1；卖出时按该格
--   实际 stackCount 扣减并钳到 0。remainingQty > 0 时即使背包暂时
--   为 0 也保留条目（仍受 24 小时 TTL 约束），方便邮箱分批取货。
-- FinishSell / AbortSell 后若背包已无该 itemID，且没有 remainingQty
--   或 remainingQty 刚到 0，不立刻删除，写入 graceUntil = now + 120。
--   2 分钟内再卖完一批则滑动刷新 graceUntil。PruneVendorQueue 在
--   graceUntil 到期且背包仍为 0 时剔除。背包无可卖格子时浮窗仍隐藏。
-- 清 / /gf vqueue clear 立即清空，不受宽限或 remainingQty 影响。
-- 打开商人时只显示浮窗，禁止在 MERCHANT_SHOW 时静默卖出。
-- 可卖格子必须同时满足：itemID 在未过期队列中、not ns.IsNonVendorItem、
--   未锁定、not hasNoValue、单位卖店价 > 0。
-- 卖店只调用 C_Container.UseContainerItem（或 UseContainerItem 回退），
--   每批最多 6 格，C_Timer.After(0.35) 续卖；MERCHANT_CLOSED 立即中止。
--   连续 3 次格子数不下降则停止，避免商人限流后空转。
-- 浮窗挂 UIParent，只锚到 MerchantFrame 外侧，禁止改 MerchantFrame 内部。
-- isLocked / hasNoValue 为 nil 视为未锁定、有卖店价；仅秘密值丢弃该格。
-- 背包扫描覆盖 0 .. maxBag：NUM_BAG_SLOTS 只有普通背包 4，材料包是
--   Enum.BagIndex.ReagentBag / NUM_TOTAL_EQUIPPED_BAG_SLOTS（1.60.1 为 5）。
--   未装备材料包时 GetContainerNumSlots(5) 为 0 / nil / 秘密值，按 0 格跳过。
-- ============================================================================

local QUEUE_TTL_SEC = 86400
local QUEUE_GRACE_SEC = 120
local SELL_BATCH = 6
local SELL_PACE_SEC = 0.35
local SELL_STALL_LIMIT = 3

local helperFrame
local eventFrame
local merchantOpen = false
local sellActive = false
local sellSoldSlots = 0
local sellCopper = 0
local sellGeneration = 0
local pendingShow = false
local lastRemainingSlots = nil
local stallTicks = 0
local pendingSoldRows = nil
local BagHasItemID

local function Now()
    if _G.time then
        return tonumber(time()) or 0
    end
    return 0
end

local function SafeNumber(value)
    if value == nil or ns.IsSecret(value) then
        return nil
    end
    return tonumber(value)
end

local function SafeBool(value)
    if ns.IsSecret(value) then
        return nil
    end
    return value == true
end

local function EnsureQueue(db)
    db = db or ns.db or _G.GoblinFlipDB
    if type(db) ~= "table" then
        return nil
    end
    if type(db.vendorQueue) ~= "table" then
        db.vendorQueue = {}
    end
    return db.vendorQueue
end

local function QueueEntry(itemID, db)
    itemID = SafeNumber(itemID)
    if not itemID or itemID <= 0 then
        return nil
    end
    local queue = EnsureQueue(db)
    if not queue then
        return nil
    end
    local entry = queue[itemID] or queue[tostring(itemID)]
    if type(entry) ~= "table" then
        return nil
    end
    return entry
end

local function RemainingQty(entry)
    if type(entry) ~= "table" then
        return nil
    end
    if entry.remainingQty == nil then
        return nil
    end
    local n = tonumber(entry.remainingQty)
    if not n then
        return 0
    end
    n = math.floor(n)
    if n < 0 then
        return 0
    end
    return n
end

function ns.PruneVendorQueue(now, db)
    now = tonumber(now) or Now()
    local queue = EnsureQueue(db)
    if not queue then
        return 0
    end
    local removed = 0
    for key, entry in pairs(queue) do
        local drop = false
        if type(entry) ~= "table" then
            drop = true
        else
            local addedAt = tonumber(entry.addedAt) or 0
            if (now - addedAt) > QUEUE_TTL_SEC then
                drop = true
            else
                local remaining = RemainingQty(entry)
                local graceUntil = tonumber(entry.graceUntil)
                if (remaining == nil or remaining <= 0) and graceUntil and now >= graceUntil then
                    local itemID = SafeNumber(key)
                    if (not itemID or not BagHasItemID or not BagHasItemID(itemID)) then
                        drop = true
                    end
                end
            end
        end
        if drop then
            queue[key] = nil
            removed = removed + 1
        end
    end
    return removed
end

function ns.CountVendorQueue(db)
    ns.PruneVendorQueue(nil, db)
    local queue = EnsureQueue(db)
    local n = 0
    if not queue then
        return 0
    end
    for _, entry in pairs(queue) do
        if type(entry) == "table" then
            n = n + 1
        end
    end
    return n
end

function ns.ClearVendorQueue(db)
    db = db or ns.db or _G.GoblinFlipDB
    if type(db) ~= "table" then
        return
    end
    db.vendorQueue = {}
end

function ns.EnqueueVendorItem(itemID, name, unitVendor)
    itemID = SafeNumber(itemID)
    if not itemID or itemID <= 0 then
        return false
    end
    itemID = math.floor(itemID)
    if ns.IsNonVendorItem and ns.IsNonVendorItem(itemID) then
        return false
    end
    local queue = EnsureQueue()
    if not queue then
        return false
    end
    ns.PruneVendorQueue()
    local label = name
    if label == nil or ns.IsSecret(label) then
        label = tostring(itemID)
    else
        label = tostring(label)
    end
    local prev = queue[itemID] or queue[tostring(itemID)]
    local remainingQty = RemainingQty(prev)
    queue[itemID] = {
        name = label,
        unitVendor = math.max(0, math.floor(SafeNumber(unitVendor) or 0)),
        addedAt = Now(),
    }
    if remainingQty ~= nil then
        queue[itemID].remainingQty = remainingQty
    end
    queue[tostring(itemID)] = nil
    if ns.Print then
        ns:Print("已加入卖店队列：" .. label)
    end
    return true
end

function ns.NoteVendorQueueBought(itemID, qty)
    itemID = SafeNumber(itemID)
    if not itemID or itemID <= 0 then
        return false
    end
    itemID = math.floor(itemID)
    qty = math.floor(SafeNumber(qty) or 1)
    if qty < 1 then
        qty = 1
    end
    local entry = QueueEntry(itemID)
    if not entry then
        return false
    end
    local remaining = RemainingQty(entry) or 0
    entry.remainingQty = remaining + qty
    entry.graceUntil = nil
    return true
end

local function MerchantIsOpen()
    if merchantOpen then
        return true
    end
    local mf = _G.MerchantFrame
    if mf and mf.IsShown then
        local shown = mf:IsShown()
        if ns.IsSecret(shown) then
            return false
        end
        return shown == true
    end
    return false
end

local function MaxBagIndex()
    local total = SafeNumber(_G.NUM_TOTAL_EQUIPPED_BAG_SLOTS)
    if total and total >= 5 then
        return math.floor(total)
    end
    local reagent = nil
    if type(_G.Enum) == "table" and type(_G.Enum.BagIndex) == "table" then
        reagent = SafeNumber(_G.Enum.BagIndex.ReagentBag)
    end
    if reagent and reagent >= 5 then
        return math.floor(reagent)
    end
    local n = SafeNumber(_G.NUM_BAG_SLOTS)
    if n and n >= 0 then
        return math.max(5, math.floor(n) + 1)
    end
    return 5
end

local function ContainerNumSlots(bag)
    if _G.C_Container and _G.C_Container.GetContainerNumSlots then
        local ok, n = pcall(_G.C_Container.GetContainerNumSlots, bag)
        if ok then
            n = SafeNumber(n)
            if n and n > 0 then
                return math.floor(n)
            end
        end
        return 0
    end
    if _G.GetContainerNumSlots then
        local ok, n = pcall(_G.GetContainerNumSlots, bag)
        if ok then
            n = SafeNumber(n)
            if n and n > 0 then
                return math.floor(n)
            end
        end
    end
    return 0
end

local function ReadBagSlot(bag, slot)
    if _G.C_Container and _G.C_Container.GetContainerItemInfo then
        local ok, info = pcall(_G.C_Container.GetContainerItemInfo, bag, slot)
        if not ok or info == nil or ns.IsSecret(info) or type(info) ~= "table" then
            return nil
        end
        local itemID = SafeNumber(info.itemID)
        if (not itemID or itemID <= 0) and _G.C_Container.GetContainerItemID then
            local idOK, rawID = pcall(_G.C_Container.GetContainerItemID, bag, slot)
            if idOK then
                itemID = SafeNumber(rawID)
            end
        end
        if not itemID or itemID <= 0 then
            return nil
        end
        local locked = SafeBool(info.isLocked)
        local noValue = SafeBool(info.hasNoValue)
        if locked == nil or noValue == nil then
            return nil
        end
        local stackCount = SafeNumber(info.stackCount) or 1
        if stackCount < 1 then
            stackCount = 1
        end
        return {
            itemID = math.floor(itemID),
            stackCount = math.floor(stackCount),
            isLocked = locked,
            hasNoValue = noValue,
        }
    end
    local getter = _G.GetContainerItemInfo
    if not getter then
        return nil
    end
    local ok, texture, count, locked, _, _, _, _, _, noValue, itemID = pcall(getter, bag, slot)
    if not ok or ns.IsSecret(texture) then
        return nil
    end
    itemID = SafeNumber(itemID)
    if (not itemID or itemID <= 0) and _G.GetContainerItemID then
        local idOK, rawID = pcall(_G.GetContainerItemID, bag, slot)
        if idOK then
            itemID = SafeNumber(rawID)
        end
    end
    if not itemID or itemID <= 0 then
        return nil
    end
    local lockedFlag = SafeBool(locked)
    local noValueFlag = SafeBool(noValue)
    if lockedFlag == nil or noValueFlag == nil then
        return nil
    end
    local stackCount = SafeNumber(count) or 1
    if stackCount < 1 then
        stackCount = 1
    end
    return {
        itemID = math.floor(itemID),
        stackCount = math.floor(stackCount),
        isLocked = lockedFlag,
        hasNoValue = noValueFlag,
    }
end

local function LiveVendorPrice(itemID)
    local getter = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    if not getter then
        return nil, nil
    end
    local ok, itemName, _, _, _, _, _, _, _, _, _, sellPrice, _, _, bindType = pcall(getter, itemID)
    if not ok then
        return nil, nil
    end
    if ns.IsSecret(itemName) or ns.IsSecret(sellPrice) or ns.IsSecret(bindType) then
        return nil, nil
    end
    return SafeNumber(sellPrice), SafeNumber(bindType)
end

local function StoredVendorPrice(itemID)
    local db = ns.db
    if type(db) ~= "table" or type(db.itemMeta) ~= "table" then
        return nil, nil
    end
    local row = db.itemMeta[itemID] or db.itemMeta[tostring(itemID)]
    if type(row) ~= "table" then
        return nil, nil
    end
    return SafeNumber(row.v or row.vendorSellPrice), SafeNumber(row.b or row.bindType)
end

local function ResolveUnitVendor(itemID, entry)
    local livePrice, bindType = LiveVendorPrice(itemID)
    if bindType == 1 then
        return 0
    end
    if livePrice and livePrice > 0 then
        return math.floor(livePrice)
    end
    local storedPrice, storedBind = StoredVendorPrice(itemID)
    if storedBind == 1 then
        return 0
    end
    if storedPrice and storedPrice > 0 then
        return math.floor(storedPrice)
    end
    if entry then
        local queued = SafeNumber(entry.unitVendor)
        if queued and queued > 0 then
            return math.floor(queued)
        end
    end
    return 0
end

local function SlotIsEligible(info, now)
    if type(info) ~= "table" then
        return false, 0
    end
    local itemID = info.itemID
    local entry = QueueEntry(itemID)
    if not entry then
        return false, 0
    end
    local addedAt = tonumber(entry.addedAt) or 0
    if (now - addedAt) > QUEUE_TTL_SEC then
        return false, 0
    end
    if ns.IsNonVendorItem and ns.IsNonVendorItem(itemID) then
        return false, 0
    end
    if info.isLocked or info.hasNoValue then
        return false, 0
    end
    local unitVendor = ResolveUnitVendor(itemID, entry)
    if unitVendor <= 0 then
        return false, 0
    end
    return true, unitVendor
end

function ns.CollectEligibleVendorSlots()
    ns.PruneVendorQueue()
    local now = Now()
    local slots = {}
    local totalCopper = 0
    for bag = 0, MaxBagIndex() do
        local numSlots = ContainerNumSlots(bag)
        for slot = 1, numSlots do
            local info = ReadBagSlot(bag, slot)
            local eligible, unitVendor = SlotIsEligible(info, now)
            if eligible then
                local copper = unitVendor * info.stackCount
                slots[#slots + 1] = {
                    bag = bag,
                    slot = slot,
                    itemID = info.itemID,
                    stackCount = info.stackCount,
                    unitVendor = unitVendor,
                    copper = copper,
                }
                totalCopper = totalCopper + copper
            end
        end
    end
    return slots, totalCopper
end

BagHasItemID = function(itemID)
    itemID = SafeNumber(itemID)
    if not itemID then
        return false
    end
    itemID = math.floor(itemID)
    for bag = 0, MaxBagIndex() do
        local numSlots = ContainerNumSlots(bag)
        for slot = 1, numSlots do
            local info = ReadBagSlot(bag, slot)
            if info and info.itemID == itemID then
                return true
            end
        end
    end
    return false
end

local function CreditSoldRemaining(itemID, count)
    local entry = QueueEntry(itemID)
    if not entry then
        return
    end
    local remaining = RemainingQty(entry)
    if remaining == nil then
        return
    end
    count = math.floor(SafeNumber(count) or 1)
    if count < 1 then
        count = 1
    end
    remaining = remaining - count
    if remaining < 0 then
        remaining = 0
    end
    entry.remainingQty = remaining
end

function ns.CleanupSoldVendorQueue()
    ns.PruneVendorQueue()
    local queue = EnsureQueue()
    if not queue then
        return
    end
    local now = Now()
    local drop = {}
    for key, entry in pairs(queue) do
        if type(entry) ~= "table" then
            drop[#drop + 1] = key
        else
            local itemID = SafeNumber(key)
            if not itemID then
                drop[#drop + 1] = key
            elseif BagHasItemID(itemID) then
                entry.graceUntil = nil
            else
                local remaining = RemainingQty(entry)
                if remaining ~= nil and remaining > 0 then
                    entry.graceUntil = nil
                else
                    entry.graceUntil = now + QUEUE_GRACE_SEC
                end
            end
        end
    end
    for i = 1, #drop do
        queue[drop[i]] = nil
    end
end

local function UseBagSlot(bag, slot)
    if _G.C_Container and _G.C_Container.UseContainerItem then
        local ok = pcall(_G.C_Container.UseContainerItem, bag, slot)
        return ok == true
    end
    if _G.UseContainerItem then
        local ok = pcall(_G.UseContainerItem, bag, slot)
        return ok == true
    end
    return false
end

local function HideHelper()
    if helperFrame then
        helperFrame:Hide()
    end
end

local function InLockdown()
    if _G.InCombatLockdown then
        local locked = InCombatLockdown()
        if ns.IsSecret(locked) then
            return true
        end
        return locked == true
    end
    return false
end

local function AnchorHelper()
    if not helperFrame then
        return
    end
    helperFrame:ClearAllPoints()
    local mf = _G.MerchantFrame
    if mf then
        helperFrame:SetPoint("TOPLEFT", mf, "TOPRIGHT", 8, 0)
    else
        helperFrame:SetPoint("CENTER", _G.UIParent, "CENTER", 280, 80)
    end
end

local function RefreshHelper()
    if not helperFrame then
        return
    end
    if not MerchantIsOpen() then
        HideHelper()
        return
    end
    local slots, totalCopper = ns.CollectEligibleVendorSlots()
    local n = #slots
    if n < 1 then
        HideHelper()
        return
    end
    if InLockdown() then
        pendingShow = true
        return
    end
    pendingShow = false
    AnchorHelper()
    local money = ns.FormatMoney and ns.FormatMoney(totalCopper) or tostring(totalCopper)
    helperFrame.sellBtn.label:SetText("卖捡漏货 (" .. tostring(n) .. "格 · +" .. money .. ")")
    helperFrame:Show()
end

local function PrintSellSummary()
    if sellSoldSlots <= 0 then
        return
    end
    local money = ns.FormatMoney and ns.FormatMoney(sellCopper) or tostring(sellCopper)
    if ns.Print then
        ns:Print("已售出 " .. tostring(sellSoldSlots) .. " 格捡漏货，预计进账 " .. money .. "。")
    end
end

local function ResetSellProgress()
    lastRemainingSlots = nil
    stallTicks = 0
    pendingSoldRows = nil
end

local function SlotStillHolds(bag, slot, itemID)
    local info = ReadBagSlot(bag, slot)
    return info ~= nil and info.itemID == itemID
end

local function CreditPendingSoldRows()
    if type(pendingSoldRows) ~= "table" then
        return
    end
    for i = 1, #pendingSoldRows do
        local row = pendingSoldRows[i]
        if row and not SlotStillHolds(row.bag, row.slot, row.itemID) then
            sellSoldSlots = sellSoldSlots + 1
            sellCopper = sellCopper + (row.copper or 0)
            CreditSoldRemaining(row.itemID, row.stackCount)
        end
    end
    pendingSoldRows = nil
end

local function FinishSell()
    CreditPendingSoldRows()
    sellActive = false
    ns.CleanupSoldVendorQueue()
    PrintSellSummary()
    sellSoldSlots = 0
    sellCopper = 0
    ResetSellProgress()
    RefreshHelper()
end

local function AbortSell()
    sellGeneration = sellGeneration + 1
    if sellActive then
        CreditPendingSoldRows()
        sellActive = false
        ns.CleanupSoldVendorQueue()
        PrintSellSummary()
    end
    sellSoldSlots = 0
    sellCopper = 0
    ResetSellProgress()
    HideHelper()
end

local SellNextBatch

local function ScheduleNextBatch(generation)
    if not _G.C_Timer or not C_Timer.After then
        SellNextBatch(generation)
        return
    end
    C_Timer.After(SELL_PACE_SEC, function()
        SellNextBatch(generation)
    end)
end

SellNextBatch = function(generation)
    if generation ~= sellGeneration or not sellActive then
        return
    end
    if not MerchantIsOpen() then
        AbortSell()
        return
    end
    CreditPendingSoldRows()
    local slots = ns.CollectEligibleVendorSlots()
    local remaining = #slots
    if lastRemainingSlots ~= nil then
        if remaining >= lastRemainingSlots then
            stallTicks = stallTicks + 1
        else
            stallTicks = 0
        end
        if stallTicks >= SELL_STALL_LIMIT then
            FinishSell()
            return
        end
    end
    if remaining < 1 then
        FinishSell()
        return
    end
    lastRemainingSlots = remaining
    local limit = math.min(SELL_BATCH, remaining)
    local attempted = {}
    for i = 1, limit do
        local row = slots[i]
        if UseBagSlot(row.bag, row.slot) then
            attempted[#attempted + 1] = row
        end
    end
    pendingSoldRows = attempted
    ScheduleNextBatch(generation)
end

function ns.SellQueuedVendorItems()
    if sellActive then
        return false
    end
    if not MerchantIsOpen() then
        if ns.Print then
            ns:Print("请先打开商人，再卖出卖店队列里的捡漏货。")
        end
        return false
    end
    local slots = ns.CollectEligibleVendorSlots()
    if #slots < 1 then
        RefreshHelper()
        if ns.Print then
            ns:Print("当前没有可卖的捡漏货。")
        end
        return false
    end
    sellActive = true
    sellSoldSlots = 0
    sellCopper = 0
    ResetSellProgress()
    sellGeneration = sellGeneration + 1
    SellNextBatch(sellGeneration)
    return true
end

function ns.PrintVendorQueue()
    local n = ns.CountVendorQueue()
    if ns.Print then
        ns:Print("卖店队列 " .. tostring(n) .. " 件。")
    end
    local queue = EnsureQueue()
    if not queue or n < 1 then
        return n
    end
    local ids = {}
    for key, entry in pairs(queue) do
        if type(entry) == "table" then
            local itemID = SafeNumber(key)
            if itemID then
                ids[#ids + 1] = math.floor(itemID)
            end
        end
    end
    table.sort(ids)
    for i = 1, #ids do
        local itemID = ids[i]
        local entry = queue[itemID]
        local label = entry and entry.name or tostring(itemID)
        if ns.Print then
            ns:Print(tostring(itemID) .. " " .. tostring(label))
        end
    end
    return n
end

function ns.HandleVendorQueueSlash(rest)
    rest = strtrim and strtrim(tostring(rest or "")) or tostring(rest or "")
    local sub = rest:match("^(%S+)")
    sub = sub and sub:lower() or ""
    if sub == "clear" then
        ns.ClearVendorQueue()
        HideHelper()
        if ns.Print then
            ns:Print("已清空卖店队列。")
        end
        return
    end
    ns.PrintVendorQueue()
    if MerchantIsOpen() then
        RefreshHelper()
    end
end

function ns.HandleVendorSellSlash()
    if MerchantIsOpen() then
        local slots = ns.CollectEligibleVendorSlots()
        if #slots >= 1 then
            ns.SellQueuedVendorItems()
            return
        end
        ns.PrintVendorQueue()
        return
    end
    ns.PrintVendorQueue()
end

local function MakeFont(parent, size)
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    if fs.SetFont then
        fs:SetFont((fs.GetFont and select(1, fs:GetFont())) or "Fonts\\FRIZQT__.TTF", size or 12, "")
    end
    return fs
end

local function MakeButton(parent, w, h, text)
    local btn = CreateFrame("Button", nil, parent)
    btn:SetSize(w, h)
    local bg = btn:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(btn)
    bg:SetColorTexture(0.16, 0.13, 0.08, 0.95)
    btn.bg = bg
    local label = MakeFont(btn, 12)
    label:SetPoint("LEFT", btn, "LEFT", 4, 0)
    label:SetPoint("RIGHT", btn, "RIGHT", -4, 0)
    label:SetJustifyH("CENTER")
    label:SetWordWrap(false)
    label:SetText(text or "")
    btn.label = label
    return btn
end

local function EnsureHelper()
    if helperFrame then
        return helperFrame
    end
    helperFrame = CreateFrame("Frame", "GoblinFlipVendorSellerFrame", _G.UIParent)
    helperFrame:SetSize(276, 32)
    helperFrame:SetFrameStrata("HIGH")
    helperFrame:SetClampedToScreen(true)
    helperFrame:EnableMouse(true)
    helperFrame:Hide()
    local bg = helperFrame:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(helperFrame)
    bg:SetColorTexture(0.06, 0.06, 0.08, 0.94)
    local sellBtn = MakeButton(helperFrame, 236, 24, "卖捡漏货 (0格 · +0铜)")
    sellBtn:SetPoint("LEFT", helperFrame, "LEFT", 4, 0)
    sellBtn:SetScript("OnClick", function()
        ns.SellQueuedVendorItems()
    end)
    helperFrame.sellBtn = sellBtn
    local clearBtn = MakeButton(helperFrame, 28, 24, "清")
    clearBtn:SetPoint("LEFT", sellBtn, "RIGHT", 4, 0)
    clearBtn:SetScript("OnClick", function()
        ns.ClearVendorQueue()
        HideHelper()
        if ns.Print then
            ns:Print("已清空卖店队列。")
        end
    end)
    helperFrame.clearBtn = clearBtn
    ns.vendorSellerFrame = helperFrame
    return helperFrame
end

local function OnMerchantShow()
    merchantOpen = true
    ns.PruneVendorQueue()
    EnsureHelper()
    RefreshHelper()
end

local function OnMerchantClosed()
    merchantOpen = false
    AbortSell()
end

local function OnBagUpdateDelayed()
    ns.PruneVendorQueue()
    if not MerchantIsOpen() then
        return
    end
    if sellActive then
        return
    end
    RefreshHelper()
end

function ns:InitVendorSeller()
    EnsureQueue()
    ns.PruneVendorQueue()
    EnsureHelper()
    if eventFrame then
        return eventFrame
    end
    eventFrame = CreateFrame("Frame")
    eventFrame:RegisterEvent("MERCHANT_SHOW")
    eventFrame:RegisterEvent("MERCHANT_CLOSED")
    eventFrame:RegisterEvent("BAG_UPDATE_DELAYED")
    eventFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
    eventFrame:SetScript("OnEvent", function(_, event)
        if event == "MERCHANT_SHOW" then
            OnMerchantShow()
        elseif event == "MERCHANT_CLOSED" then
            OnMerchantClosed()
        elseif event == "BAG_UPDATE_DELAYED" then
            OnBagUpdateDelayed()
        elseif event == "PLAYER_REGEN_ENABLED" then
            if pendingShow then
                RefreshHelper()
            end
        end
    end)
    ns.vendorSellerEventFrame = eventFrame
    return eventFrame
end

function ns.IsVendorMerchantOpen()
    return MerchantIsOpen()
end

function ns.IsVendorSellActive()
    return sellActive == true
end
