-- Full AH scan (C_AuctionHouse.ReplicateItems) and price history per auction house.
-- Forever facts (probe): ~85K entries, data in ~10s, indexes 0..n-1, one scan per 15 min per client session (a repeat
-- request is silently ignored), hasAllInfo can stay false but itemID/count/buyout are always there.
local _, ADB = ...

local SCAN_COOLDOWN = 15 * 60
local BATCH = 8000
local READ_BUDGET_MS = 12

ADB.ahOpen = false
ADB.scanState = nil -- nil, "waiting" (requested), "reading"

-- The server limit survives /reload and logging out to another character, but not a game restart: the last scan time
-- is kept in a console variable registered by the addon, which lives as long as the game client.
local LAST_SCAN_CVAR = "ahdbLastScan"
local restoreRequest, recover, unfinished
local function request(self)
  local r = self.sv and self.sv.scanRequest
  if not r then return end
  if GetServerTime() - r.started >= SCAN_COOLDOWN then
    self.sv.scanRequest = nil
    return
  end
  if r.key ~= self:HouseKey(r.house) then return end
  return r
end

function ADB:ScanCooldownLeft()
  local last = tonumber(C_CVar.GetCVar(LAST_SCAN_CVAR)) or 0
  return math.max(0, SCAN_COOLDOWN - (GetServerTime() - last))
end

-- "Full scan ready" message once the 15 min are up, when not at the AH (crafting, questing...).
local readyGen = 0
function ADB:ScheduleReady()
  readyGen = readyGen + 1
  local gen = readyGen
  local left = self:ScanCooldownLeft()
  if left == 0 then return end
  C_Timer.After(left + 1, function()
    if gen ~= readyGen or self:ScanCooldownLeft() > 0 then return end
    if self.db.scanReadyAlert and not self.ahOpen then
      self:Print("|cFF00FF00full AH scan ready|r: open the auction house to scan")
    end
  end)
end

-- "next full scan in 3 min 25 s", "full scan ready", ...
function ADB:ScanStatusText()
  if self.scanState then return self:ScanProgress() or "processing auction list" end
  local r = request(self)
  local left = self:ScanCooldownLeft()
  if r and r.phase == "retry" then return r.house .. " scan retry ready" end
  if r and r.phase == "fallback" then return r.house .. " browse recovery pending (/ahdb browse)" end
  if r and r.phase == "stopped" then
    local nextText = left == 0 and "full scan ready" or
      ("next full scan in %d min %02d s"):format(math.floor(left / 60), left % 60)
    return "browse recovery stopped (/ahdb browse); " .. nextText
  end
  if left == 0 then return "full scan ready" end
  return ("next full scan in %d min %02d s"):format(math.floor(left / 60), left % 60)
end

ADB:Listen("LOGIN", function(self)
  if not C_CVar.GetCVar(LAST_SCAN_CVAR) then C_CVar.RegisterCVar(LAST_SCAN_CVAR, "0") end
  self:Debug("last scan in this game session: %s", C_CVar.GetCVar(LAST_SCAN_CVAR))
  self:ScheduleReady()
  local now = GetServerTime()
  self.sv.pendingTotals = self.sv.pendingTotals or {}
  for k, ts in pairs(self.sv.pendingTotals) do
    if type(ts) ~= "number" or now - ts >= SCAN_COOLDOWN then self.sv.pendingTotals[k] = nil end
  end
  unfinished = self.sv.pendingTotals
  -- Migrate or expire legacy table-based interrupted-scan snapshots to save SavedVariables constants.
  for _, db in pairs(self.sv.partial or {}) do
    local snap = db.snapshot
    if snap and (type(snap.ts) ~= "number" or now - snap.ts >= 86400) then
      db.snapshot = nil
    elseif snap and snap.rows then
      local parts = {}
      for id, row in pairs(snap.rows) do
        if row and row.min then parts[#parts + 1] = ("%d,%.0f,%d"):format(id, row.min, row.qty or 0) end
      end
      snap.data = table.concat(parts, " ")
      snap.rows = nil
    end
  end
  restoreRequest(self)
end)

function ADB:CanScan() return self.ahOpen and not self.scanState and self:ScanCooldownLeft() == 0 end

-- Remember only the scan timestamp, never the large replicate arrays.
unfinished = {}
local retryTotals
local function browseOnly(self)
  self:Detail("Updating %s prices from browse listings", self.house)
  self:BrowseTotals({fallback=true, house=self:House(self.house), name=self.house})
end

recover = function(self)
  local r=request(self)
  if not r or self.scanState or not self.ahOpen or self.house~=r.house or IsShiftKeyDown() then return end
  if not self.db.autoScan or self.db.recovery==false then
    if r.phase=="retry" then
      self:Print("Scan retry ready at the %s AH: click AHDB Scan or run /ahdb scan", r.house)
    elseif r.phase=="fallback" then
      self:Print("Browse recovery pending at the %s AH: click AHDB Browse or run /ahdb browse", r.house)
    end
    return
  end
  if r.phase=="retry" then self:Scan(false)
  elseif r.phase=="fallback" then browseOnly(self) end
end

local function waitForReply(self,r)
  self.scanHouse=self:House(r.house)
  self.scanHouseName=r.house
  self.scanStart=GetTime()-math.max(0,GetServerTime()-r.started)
  self.scanState="waiting"
  self:Fire("SCAN_STATE")
  C_Timer.After(math.max(0,r.deadline-GetServerTime()),function()
    if self.sv.scanRequest~=r or self.scanState~="waiting" then return end
    self.scanState=nil
    if r.attempt==1 and GetServerTime()-(tonumber(r.previous) or 0)>=SCAN_COOLDOWN then
      C_CVar.SetCVar(LAST_SCAN_CVAR,r.previous)
      self:ScheduleReady()
      r.phase="retry"
      self:Print("No full scan response. One retry available at the %s AH.",r.house)
    else
      r.phase="fallback"
      self:Print("No full scan response. Using browse prices at the %s AH.",r.house)
    end
    self:Fire("SCAN_STATE")
    recover(self)
  end)
end

restoreRequest=function(self)
  local r=request(self)
  if not r then return end
  local expected=r.phase=="retry" and r.previous or tostring(r.started)
  if C_CVar.GetCVar(LAST_SCAN_CVAR)~=expected then self.sv.scanRequest=nil return end
  if r.phase=="waiting" then waitForReply(self,r)
  elseif r.phase=="reading" then r.phase="fallback" end
end

function ADB:Scan(force)
  if not self.ahOpen then
    self:Print("open the Auction House first (%s)", self:ScanStatusText())
    return
  end
  if self.scanState then
    self:Print("scan already in progress (%s)", self.scanState)
    return
  end
  local left = self:ScanCooldownLeft()
  if left > 0 and not force then
    self:Print("full scan allowed once per 15 min: %d min %02d s left (restarting the game resets it; " ..
                 "/ahdb scan force to try anyway)", math.floor(left / 60), left % 60)
    return
  end
  local last=request(self)
  local retry=last and last.phase=="retry" and last.house==self.house
  local now=GetServerTime()
  local r={house=self.house,key=self:HouseKey(self.house),started=now,previous=C_CVar.GetCVar(LAST_SCAN_CVAR) or "0",
    deadline=now+self.db.scanWait*60,attempt=retry and 2 or 1,phase="waiting"}
  self.sv.scanRequest=r
  C_CVar.SetCVar(LAST_SCAN_CVAR,tostring(now))
  self:ScheduleReady()
  unfinished[r.key]=nil
  waitForReply(self,r)
  self:Debug("%s of the %s AH started...",retry and "retry" or "full scan",self.house)
  C_AuctionHouse.ReplicateItems()
end

-- Trial (starter) accounts can't use the auction house: the server opens nothing and a scan would only time out.
local function limitedAccount()
  return (IsTrialAccount and IsTrialAccount()) or (IsVeteranTrialAccount and IsVeteranTrialAccount()) or
           (GameLimitedMode_IsActive and GameLimitedMode_IsActive())
end

ADB:On("AUCTION_HOUSE_SHOW", function(self)
  if limitedAccount() then
    self:Print("the auction house isn't available to trial accounts: nothing to scan")
    return
  end
  self.ahOpen = true
  -- faction auctioneers belong to Alliance or Horde, the goblin (neutral) ones to neither
  self.house = UnitFactionGroup("npc") or "Neutral"
  self.sv.lastHouse = self.house
  -- on retail the AH UI may not be loaded yet when this event reaches us
  if not AuctionHouseFrame then C_AddOns.LoadAddOn("Blizzard_AuctionHouseUI") end
  self:Fire("AH_SHOW")
  if IsShiftKeyDown() or self.scanState then return end
  local r=request(self)
  local key=self:HouseKey(self.house)
  if r and r.house==self.house and (r.phase=="retry" or r.phase=="fallback") then
    recover(self)
  elseif self.db.autoScan and self:CanScan() then
    self:Scan()
  elseif unfinished[key] then
    local ts = unfinished[key]
    unfinished[key] = nil
    retryTotals(self, ts)
  end
end)

ADB:On("AUCTION_HOUSE_CLOSED", function(self)
  if not self.ahOpen then return end -- fires twice
  self.ahOpen = false
  self.house = nil
  if self.scanState == "waiting" then
    -- Keep the original timeout alive. It already handles missing responses
    -- and permits one retry without sending a duplicate request on reopen.
    local r = request(self)
    if r then
      self:Print("Still waiting for the %s AH scan (%ds left). Reopen the AH to finish.",
        self.scanHouseName, math.max(0, r.deadline - GetServerTime()))
    else
      self:Print("Still waiting for the %s AH scan. Reopen the AH to finish.", self.scanHouseName)
    end
  else
    self:StopTotals("AH closed")
  end
  self:Fire("AH_CLOSED")
end)

-- Fires once with the data, then thousands of times as item info loads: only the first one matters.
ADB:On("REPLICATE_ITEM_LIST_UPDATE", function(self)
  if self.scanState ~= "waiting" then return end
  if (C_AuctionHouse.GetNumReplicateItems() or 0) == 0 then return end
  if self.sv.scanRequest then self.sv.scanRequest.phase="reading" end
  self.scanState = "reading"
  self:Fire("SCAN_STATE")
  self:ReadReplicate()
end)

local gearCache = {}
local function isGear(itemID)
  local cached = gearCache[itemID]
  if cached ~= nil then return cached end
  local classID = select(6, C_Item.GetItemInfoInstant(itemID))
  local result = classID == Enum.ItemClass.Weapon or classID == Enum.ItemClass.Armor
  if classID ~= nil then gearCache[itemID] = result end
  return result
end

-- Copies what we need of each entry into flat arrays (the replicate data may go away when the AH closes):
-- e = {n, item[k], count[k], buyout[k], bid[k] (next bid, 0 if none), topBid[k] (current bid, only when someone bid: one
-- at the buyout price didn't buy the auction, and no one else can, AH error HigherBid; seen 2026-11-09),
-- timeLeft[k] (if bid), idx[k] (replicate index),
-- mine[k] (true for our own auctions), withBids, byItem, nItems, house, ts; on WoW Forever gear[k] (weapons and armor:
-- random suffixes) and their link[k]; with the record full scans option also link[k] of every auction,
-- allTimeLeft[k], minBid[k], curBid[k]},
-- also passed with the SCAN_DATA internal event, then with SCAN_LINKS once the links are complete (ADB:CompleteLinks).

-- Incomplete lists are observations only. Never publish them as SCAN_DATA.
local pending
local function partial(self, house)
  self.sv.partial = self.sv.partial or {}
  local key = self:HouseKey(house)
  local db = self.sv.partial
  db[key] = db[key] or { searches = {} }
  return db[key]
end

local MAX_PARTIAL_SEARCHES = 200

local function checkpoint(self)
  if not pending then return end
  local e, rows = pending, {}
  for i = 1, e.n do
    local id, qty, price = e.item[i], e.count[i], e.buyout[i]
    if price > 0 then
      local unit = math.floor(price / qty)
      local row = rows[id] or { min = unit, qty = 0 }
      row.min, row.qty = math.min(row.min, unit), row.qty + qty
      rows[id] = row
    end
  end
  if e.n > 0 then
    -- Pack into one string so an interrupted full scan adds only 1 SavedVariables constant.
    local parts = {}
    for id, row in pairs(rows) do parts[#parts + 1] = ("%d,%.0f,%d"):format(id, row.min, row.qty) end
    partial(self, self.scanHouseName).snapshot = { ts = GetServerTime(), n = e.n, data = table.concat(parts, " ") }
  end
end
ADB:On("PLAYER_LOGOUT", checkpoint)

local function pruneSearches(rows)
  local count = 0
  for _ in pairs(rows) do count = count + 1 end
  if count <= MAX_PARTIAL_SEARCHES then return end
  local list = {}
  for k, row in pairs(rows) do list[#list + 1] = { k = k, ts = row.ts or 0 } end
  table.sort(list, function(a, b) return a.ts < b.ts end)
  for i = 1, count - MAX_PARTIAL_SEARCHES do rows[list[i].k] = nil end
end

local AH = C_AuctionHouse
local function observe(self, key, commodity)
  if not self.ahOpen then return end
  local kind = commodity and "Commodity" or "Item"
  local count = AH["GetNum"..kind.."SearchResults"](key)
  local info = AH["Get"..kind.."SearchResultInfo"]
  local full = AH["HasFull"..kind.."SearchResults"](key)
  local low, total = nil, 0
  for i = 1, count do
    local row = info(key, i)
    if not row then return end
    local qty = row.quantity or 1
    local price = commodity and row.unitPrice or row.buyoutAmount
    if price and price > 0 and qty > 0 then
      if not commodity then price = math.floor(price / qty) end
      low, total = math.min(low or price, price), total + qty
    end
  end
  if not low then return end
  local id = commodity and tostring(key) or table.concat({key.itemID, key.itemLevel or 0,
    key.itemSuffix or 0, key.battlePetSpeciesID or 0}, "/")
  local rows = partial(self, self.house).searches
  if full or not rows[id] or not rows[id].full then
    local isNew = rows[id] == nil
    rows[id] = { ts = GetServerTime(), min = low, qty = total, full = full }
    if isNew then pruneSearches(rows) end
  end
end
ADB:On("COMMODITY_SEARCH_RESULTS_UPDATED", function(self,id) observe(self,id,true) end)
ADB:On("ITEM_SEARCH_RESULTS_UPDATED", function(self,key) observe(self,key,false) end)

ADB:AddCommand("partial", function(self, rest)
  local house = self.house or self.sv.lastHouse
  if not house then return self:Print("Visit an auction house first") end
  local db, id = partial(self, house), tonumber(rest)
  local n = 0
  local function show(label, row, ts)
    self:Print("%s: %s minimum, %d seen, %d min ago", label, GetMoneyString(row.min),
      row.qty, math.floor((GetServerTime()-ts)/60))
  end
  local snap = db.snapshot
  if id and snap then
    if snap.data then
      for entry in snap.data:gmatch("%S+") do
        local sid, minP, qty = entry:match("^(%d+),([^,]+),(%d+)$")
        if tonumber(sid) == id then
          show("Partial scan", { min = tonumber(minP), qty = tonumber(qty) }, snap.ts)
          break
        end
      end
    elseif snap.rows and snap.rows[id] then
      show("Partial scan", snap.rows[id], snap.ts)
    end
  end
  for k, row in pairs(db.searches) do
    n = n + 1
    if id and tonumber(k:match("^%d+")) == id then
      show(k .. (row.full and " search" or " partial search"), row, row.ts)
    end
  end
  if not id then self:Print("%s: %d search keys, %d interrupted scan rows. /ahdb partial ITEMID",
    house, n, snap and snap.n or 0) end
end, "partial [itemID] - inspect separately saved observations")

function ADB:ReadReplicate()
  local n = C_AuctionHouse.GetNumReplicateItems()
  self.waitSeconds=GetTime()-self.scanStart
  self:Detail("scan data after %.1fs: %d entries", GetTime() - self.scanStart, n)
  local e = {
    n = 0,
    item = {},
    count = {},
    buyout = {},
    bid = {},
    topBid = {},
    timeLeft = {},
    idx = {},
    mine = {},
    house = self.scanHouse
  }
  -- suffix prices need the links of the gear, full scan recording (Record.lua) each auction's link, time left, min
  -- bid and current bid
  local record = self.db.recordScans
  local suffixes = self.suffixes
  if suffixes then e.gear = {} end
  if suffixes or record then e.link = {} end
  if record then e.allTimeLeft, e.minBid, e.curBid = {}, {}, {} end
  pending = e
  e.readTotal, e.readIndex = n, 0
  local getInfo = AH.GetReplicateItemInfo
  local getTimeLeft = AH.GetReplicateItemTimeLeft
  local getLink = AH.GetReplicateItemLink
  local getNum = AH.GetNumReplicateItems
  local prof = debugprofilestop
  local items, counts, buyouts, bids, topBids, timeLefts, idxs, mines =
    e.item, e.count, e.buyout, e.bid, e.topBid, e.timeLeft, e.idx, e.mine
  local gears, links, allTimeLefts, minBids, curBids =
    e.gear, e.link, e.allTimeLeft, e.minBid, e.curBid
  local withBids = 0
  local i = 0
  local function step()
    local function interrupted()
      checkpoint(self)
      pending, self.scanState = nil, nil
      if self.sv.scanRequest then self.sv.scanRequest.phase="fallback" end
      self:Print("Interrupted scan: retained %d of %d rows separately. /ahdb partial", e.n, n)
      self:Fire("SCAN_STATE")
      recover(self)
    end
    if n == 0 or getNum() ~= n then return interrupted() end
    local last = math.min(i + BATCH, n) - 1
    local started = prof()
    for idx = i, last do
      if idx > i and idx % 200 == 0 and prof() - started >= READ_BUDGET_MS then
        last = idx - 1
        break
      end
      local _, _, count, _, _, _, _, minBid, minIncrement, buyout, bidAmount, _, _, owner, _, _, itemID =
        getInfo(idx)
      if itemID then
        local k = e.n + 1
        e.n = k
        items[k] = itemID
        counts[k] = (count and count > 0) and count or 1
        buyouts[k] = buyout or 0
        local bid = 0
        if bidAmount and bidAmount > 0 then
          topBids[k] = bidAmount
          bid = bidAmount + (minIncrement or 0)
        elseif minBid and minBid > 0 then
          bid = minBid
        end
        bids[k] = bid
        if bid > 0 then
          withBids = withBids + 1
          timeLefts[k] = getTimeLeft(idx)
        end
        idxs[k] = idx
        -- the owner is only set on our own auctions (nil for everyone else's)
        if owner and owner ~= "" then mines[k] = true end
        local gear = suffixes and isGear(itemID)
        if gear then gears[k] = true end
        if gear or record then links[k] = getLink(idx) end
        if record then
          allTimeLefts[k] = timeLefts[k] or getTimeLeft(idx)
          minBids[k] = minBid or 0
          curBids[k] = bidAmount or 0
        end
      end
    end
    i = last + 1
    e.readIndex = i
    if i < n then
      C_Timer.After(0, step)
      return
    end
    self:Detail("read %d entries (%d with a bid) in %.1fs", e.n, withBids, GetTime() - self.scanStart)
    if e.n ~= n then return interrupted() end
    pending = nil
    partial(self, self.scanHouseName).snapshot = nil
    e.withBids = withBids
    local ok, err = pcall(self.RecordHistory, self, e)
    if not ok then
      self:ScanFailed(e, err)
      return
    end
    self:ScanDone(e)
  end
  step()
end

-- Per item min / quantity weighted median unit buyout and total quantity, added to the item's history (History.lua).
function ADB:RecordHistory(e)
  local byItem = {}
  for k = 1, e.n do
    local id = e.item[k]
    local t = byItem[id]
    if not t then
      t = {qty = 0, units = {}}
      byItem[id] = t
    end
    t.qty = t.qty + e.count[k]
    if e.buyout[k] > 0 then t.units[#t.units + 1] = {math.floor(e.buyout[k] / e.count[k]), e.count[k]} end
  end
  local ts = GetServerTime()
  e.ts = ts
  local nItems = 0
  for id, t in pairs(byItem) do
    e.current = id
    nItems = nItems + 1
    local minU, median = self:PriceStats(t.units)
    t.min, t.median = minU, median
    self:AddHistoryPoint(e.house, id, ts, minU, median, t.qty)
  end
  e.current = nil
  local scans = self.scanHouse.scans
  scans[#scans + 1] = {ts, e.n, nItems}
  while #scans > 100 do table.remove(scans, 1) end
  if self.CompactHistoryAsync then
    local target = self.scanHouse
    C_Timer.After(0, function() self:CompactHistoryAsync(target, ts) end)
  else
    self:CompactHistory(self.scanHouse, ts)
  end
  e.byItem = byItem
  e.nItems = nItems
end

-- Scan done: summary, then the scan data goes to whoever listens (e.g. add-ons on top of AHDB).
function ADB:ScanDone(e)
  self.scanState = nil
  self.sv.scanRequest=nil
  local seconds=GetTime()-self.scanStart
  self.sv.lastPerformance={time=GetServerTime(),duration=seconds,wait=self.waitSeconds,items=e.nItems,auctions=e.n}
  if self.db.scanSummary~=false then self:Print("%d items updated in %.0fs",e.nItems,seconds) end
  self:Fire("SCAN_STATE")
  self:Fire("SCAN_DATA", e)
  if self.house == self.scanHouseName then
    self:BrowseTotals(e)
  else
    unfinished[self:HouseKey(self.scanHouseName)] = e.ts
  end
  if e.link then
    self:CompleteLinks(e, function()
      if e.gear then self:RecordSuffixes(e) end
      self:Fire("SCAN_LINKS", e)
    end)
  end
end

-- The full scan's list misses part of the commodities' auctions (8-20% of the quantity of Linen Cloth, Copper Bar...
-- at both faction AHs, the same auctions scan after scan; gear is complete; seen 2026-11-22). The AH UI's search shows
-- them all: an empty browse search, paged to the end (as Auctionator's default scan), gives every item's total quantity
-- and min price. Items with more listed there than in the scan get that quantity (and that min when lower) in the
-- scan's point; the median stays the one of the auctions the scan has.
-- Only one page in flight. Manual browse requests replace the shared cursor.
local browse, ourBrowse, foreignList, pokeBrowse
-- Wait only for outstanding work. The deadline recovers from a dropped response.
local pendingUntil, queued, queuedAt = 0, 0, nil
local RESUME_DELAY = 3
local POST_TIMEOUT = 10
-- Adaptive send pacing: start brisk and only slow down when WoW actually throttles us.
local MIN_INTERVAL, MAX_INTERVAL = 0.25, 2.0
local function answered() pendingUntil = 0; if pokeBrowse then pokeBrowse(0) end end
local function ready() queued, queuedAt = 0, nil; if pokeBrowse then pokeBrowse(0) end end
local function throttled()
  local now = GetTime()
  queuedAt = queuedAt or now
  queued = now + 8
  if browse then
    browse.throttleWaits = (browse.throttleWaits or 0) + 1
    browse.clean = 0
    browse.interval = math.min(MAX_INTERVAL, (browse.interval or MIN_INTERVAL) * 1.5)
  end
end

-- Full-scan Totals only corrects commodities; skipping Weapon/Armor avoids tens of thousands of suffix-gear rows.
local function totalsClassFilters()
  local skipWeapon = Enum and Enum.ItemClass and Enum.ItemClass.Weapon
  local skipArmor = Enum and Enum.ItemClass and Enum.ItemClass.Armor
  local seen, filters = {}, {}
  local function add(classID)
    if type(classID) ~= "number" or classID == skipWeapon or classID == skipArmor or seen[classID] then return end
    seen[classID] = true
    filters[#filters + 1] = { classID = classID }
  end
  if _G.AuctionCategories then
    for _, cat in ipairs(_G.AuctionCategories) do
      for _, f in ipairs(cat.filters or {}) do add(f.classID) end
    end
  end
  if #filters == 0 and Enum and Enum.ItemClass then
    for _, key in ipairs({"Consumable", "Container", "Reagent", "Projectile", "Tradegoods", "Quiver",
      "Recipe", "Gem", "Miscellaneous", "Glyph", "ItemEnhancement", "Questitem", "Key"}) do
      add(Enum.ItemClass[key])
    end
  end
  table.sort(filters, function(a, b) return a.classID < b.classID end)
  return filters
end
if C_EventUtils and C_EventUtils.IsEventValid then
  for event, fn in pairs({
    AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED = throttled,
    AUCTION_HOUSE_THROTTLED_SYSTEM_READY = ready,
    AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED = answered
  }) do
    if C_EventUtils.IsEventValid(event) then ADB:On(event, fn) end
  end
end
local function yieldAH(replaced)
  if ourBrowse then return end
  pendingUntil = GetTime() + 8
  if browse and browse.userPaused and browse.resumeAt then
    -- Keep paused while the user keeps posting/searching items in a row.
    browse.resumeAt = GetTime() + RESUME_DELAY
  end
  if replaced then
    foreignList = true
    if browse then
      browse.more, browse.sent, browse.tries, browse.pages = false, nil, 0, 0
    end
  end
end

local function isPaused(job) return job and (job.userPaused or job.sellPaused) end

local function sellVisible()
  local ah = AuctionHouseFrame
  if not ah then return false end
  local a, b = ah.ItemSellFrame, ah.CommoditiesSellFrame
  return (a and a:IsVisible()) or (b and b:IsVisible()) or false
end

local function endPauseTime(job)
  if job.pausedAt then
    job.pausedTotal = (job.pausedTotal or 0) + math.max(0, GetTime() - job.pausedAt)
    job.pausedAt = nil
  end
  job.resumeAt = nil
  job.nextPage = math.max(job.nextPage, GetTime())
end

local function postStarted()
  if not browse or not browse.userPaused then return end
  browse.pendingPosts = (browse.pendingPosts or 0) + 1
  browse.lastPostAt = GetTime()
  browse.resumeAt = nil
  ADB:Fire("SCAN_STATE")
end

local function saleCompleted()
  answered()
  if browse and browse.userPaused then
    browse.pendingPosts = math.max(0, (browse.pendingPosts or 0) - 1)
    if browse.pendingPosts == 0 then
      browse.lastPostAt = nil
      browse.resumeAt = GetTime() + RESUME_DELAY
    else
      browse.resumeAt = nil
    end
    ADB:Fire("SCAN_STATE")
  end
end

function ADB:PauseTotals()
  if not browse or browse.userPaused then return end
  browse.sellIgnored = nil
  browse.userPaused = true
  browse.pendingPosts = 0
  browse.lastPostAt = nil
  browse.pausedAt = browse.pausedAt or GetTime()
  browse.resumeAt = nil
  self:Fire("SCAN_STATE")
end

function ADB:ResumeTotals()
  if not browse or not isPaused(browse) then return end
  browse.userPaused = false
  browse.sellPaused = false
  browse.pendingPosts = 0
  browse.lastPostAt = nil
  browse.sellIgnored = sellVisible()
  endPauseTime(browse)
  self:Fire("SCAN_STATE")
end

local function onSellShow()
  if not browse or browse.sellIgnored or browse.sellPaused then return end
  browse.sellPaused = true
  browse.pausedAt = browse.pausedAt or GetTime()
  ADB:Fire("SCAN_STATE")
end

local function onSellHide()
  C_Timer.After(1, function()
    if not browse or sellVisible() then return end
    browse.sellIgnored = nil
    if not browse.sellPaused then return end
    browse.sellPaused = false
    if not browse.userPaused then endPauseTime(browse) end
    ADB:Fire("SCAN_STATE")
  end)
end

local function busy()
  if isPaused(browse) then return "Paused" end
  if ADB.ahBusy then return "AH busy" end
  local now = GetTime()
  if now < queued then
    -- Don't stay locked for the full 8s if a SYSTEM_READY event was missed.
    local stuck = queuedAt and (now - queuedAt) >= 2
    if not (stuck and AH.IsThrottledMessageSystemReady and AH.IsThrottledMessageSystemReady()) then
      return "Throttled"
    end
    queued, queuedAt = 0, nil
  end
  if now < pendingUntil then return "AH request" end
  local frame = AuctionHouseFrame and AuctionHouseFrame.BrowseResultsFrame
  if foreignList and frame and frame:IsVisible() then return "Viewing results" end
  if AH.IsThrottledMessageSystemReady and not AH.IsThrottledMessageSystemReady() then return "Throttled" end
  return false
end

local function browseEnd(self, why)
  local job = browse
  browse = nil
  pokeBrowse = nil
  self.scanState = nil
  if why and job and job.e.fallback and job.e.request and self.sv.scanRequest == job.e.request then
    job.e.request.phase = "stopped"
    self:Print("Browse recovery ended (%s). /ahdb browse to retry", why)
  elseif why then
    self:Print("couldn't get the AH's totals (%s): commodity quantities are the scan's (may be low)", why)
  end
  self:Fire("SCAN_STATE")
end

function ADB:StopTotals(why)
  if not browse then return end
  if why == "AH closed" then
    if not browse.e.fallback then unfinished[self:HouseKey(browse.house)] = browse.e.ts end
    browseEnd(self)
  else
    browseEnd(self, why)
  end
end

function ADB:BrowseTotals(e)
  if not self.ahOpen then return end
  if e.fallback then
    local r = request(self)
    if r and r.phase == "fallback" and r.house == self.house then e.request = r end
  end
  self.scanState = "totals"
  self:Fire("SCAN_STATE")
  local job = {
    e = e, house = self.house, start = GetTime(), wallStart = GetServerTime(), pausedTotal = 0, tries = 0, pages = 0,
    nextPage = GetTime(), interval = self.db.conservative and 0.75 or MIN_INTERVAL, clean = 0, throttleWaits = 0, replyTime = 0, gen = 0,
  }
  if sellVisible() then
    job.sellPaused = true
    job.pausedAt = GetTime()
  end
  browse = job
  local watch
  pokeBrowse = function(delay)
    if browse ~= job then return end
    job.gen = job.gen + 1
    local gen = job.gen
    C_Timer.After(delay or 0.1, function()
      if browse == job and job.gen == gen then watch() end
    end)
  end
  watch = function()
    if browse ~= job then return end
    local now = GetTime()
    if job.userPaused and (job.pendingPosts or 0) > 0 and job.lastPostAt and now - job.lastPostAt >= POST_TIMEOUT then
      -- Recover if a post was rejected and never fired AUCTION_HOUSE_AUCTION_CREATED.
      job.pendingPosts = 0
      job.lastPostAt = nil
      job.resumeAt = now + RESUME_DELAY
      self:Fire("SCAN_STATE")
    end
    if job.userPaused and job.resumeAt and now >= job.resumeAt then
      job.userPaused = false
      job.sellPaused = false
      job.pendingPosts = 0
      job.lastPostAt = nil
      job.sellIgnored = sellVisible()
      endPauseTime(job)
      self:Fire("SCAN_STATE")
    end
    local paused = isPaused(job)
    local pausedNow = paused and job.pausedAt and math.max(0, now - job.pausedAt) or 0
    if now - job.start - (job.pausedTotal or 0) - pausedNow >= 900 then return browseEnd(self, "scan expired") end
    if paused then
      pokeBrowse(0.1)
      return
    end
    local due = now >= job.nextPage and (not job.sent or now - job.sent >= 8 * job.tries)
    local reason = due and busy()
    if due and not reason then
      if job.tries >= 3 then return browseEnd(self, "no answer from the AH") end
      job.sent, job.tries = now, job.tries + 1
      job.nextPage = now + job.interval
      ourBrowse = true
      local ok
      if job.more then
        ok = pcall(AH.RequestMoreBrowseResults)
      else
        foreignList = false
        local classFilters = (not e.fallback and not job.unfilteredFallback) and totalsClassFilters() or {}
        job.filtered = #classFilters > 0
        ok = pcall(AH.SendBrowseQuery, {searchString = "", sorts = {}, filters = {}, itemClassFilters = classFilters})
        if not ok and job.filtered then
          self:Debug("totals: filtered browse query rejected, falling back to full browse")
          job.filtered = false
          job.unfilteredFallback = true
          ok = pcall(AH.SendBrowseQuery, {searchString = "", sorts = {}, filters = {}, itemClassFilters = {}})
        end
      end
      ourBrowse = false
      if not ok and browse == job then return browseEnd(self, "query unavailable") end
    end
    if browse == job then pokeBrowse(0.1) end
  end
  pokeBrowse(0)
end

-- itemID -> {qty, min, commodity}: minPrice is a unit price only for commodities (else a whole auction's). The AH key
-- info (isCommodity) isn't cached for most items: then stackable items are the commodities, their item info loaded
-- first (up to 5s).
function ADB:ApplyTotals(e)
  local totals, keys = {}, {}
  for _, r in ipairs(C_AuctionHouse.GetBrowseResults()) do
    local id = r.itemKey.itemID
    local t = totals[id]
    if not t then
      t = {0, 0}
      totals[id] = t
      keys[id] = r.itemKey
    end
    t[1] = t[1] + (r.totalQuantity or 0)
    if r.minPrice and r.minPrice > 0 and (t[2] == 0 or r.minPrice < t[2]) then t[2] = r.minPrice end
  end
  local load, n = {}, 0
  for id, key in pairs(keys) do
    local info = C_AuctionHouse.GetItemKeyInfo(key)
    if info then
      totals[id][3] = info.isCommodity
    else
      load[id] = true
      n = n + 1
    end
  end
  self.scanState = e.fallback and "saving_browse" or "saving_totals"
  self:Fire("SCAN_STATE")
  local savingState = self.scanState
  self:LoadItems(load, function(left)
    for id in pairs(load) do totals[id][3] = (select(8, C_Item.GetItemInfo(id)) or 1) > 1 end
    self:Debug("totals: %d items without AH key info (commodity from the stack size), %d of them without item info", n,
               left)
    local ok, err = pcall(function()
      if e.fallback then
        -- Pack into a single string so thousands of browse rows add only 1 constant to SavedVariables.
        local parts, count = {}, 0
        for id, b in pairs(totals) do
          local stack = select(8, C_Item.GetItemInfo(id))
          if b[2] > 0 and (b[3] or stack == 1) then
            parts[#parts + 1] = ("%d,%.0f,%d"):format(id, b[2], b[1])
            count = count + 1
          end
        end
        if count > 0 then e.house.browsePrices = {ts = e.ts, data = table.concat(parts, " ")} end
        if e.request and self.sv.scanRequest == e.request then self.sv.scanRequest = nil end
        if self.db.scanSummary then self:Print("Browse complete: %d minimum prices, no medians", count) end
        self:Fire("BROWSE_PRICES", e.name)
      else
        self:CorrectScan(e, totals)
      end
    end)
    if self.scanState == savingState then self.scanState = nil end
    if not ok then
      self:Print("|cFFFF0000%s|r: %s", e.fallback and "failed to save browse prices" or "failed to save totals",
        tostring(err))
    end
    self:Fire("SCAN_STATE")
  end, 5)
end

-- Rebuild only the relevant rows from saved history, including earlier corrections.
retryTotals = function(self, expected)
  if not self.ahOpen then return self:Print("Open the auction house first") end
  if self.scanState then return self:Print("Scan already in progress (%s)", self.scanState) end
  local h = self:SavedHouse(self.house)
  local scan = h and h.scans[#h.scans]
  if expected and (not scan or scan[1] ~= expected or GetServerTime()-expected >= SCAN_COOLDOWN) then return end
  if not scan or GetServerTime() - scan[1] >= SCAN_COOLDOWN then
    return self:Print("Need a full scan from the last 15 minutes at this AH. Use /ahdb scan when ready.")
  end
  unfinished[self:HouseKey(self.house)] = nil
  self:Debug("Starting totals only for the %s AH scan from %d seconds ago", self.house, GetServerTime()-scan[1])
  self:BrowseTotals({house=h, ts=scan[1], n=scan[2], nItems=scan[3], byItem={}, retryHouse=self.house})
end
ADB:AddCommand("totals", function(self) retryTotals(self) end, "totals - retry commodity corrections for the latest recent full scan")

function ADB:CorrectScan(e, totals)
  local newer = {}
  if e.retryHouse then
    for id in pairs(totals) do
      local point = self:LastPrice(id, e.retryHouse)
      if point and point[1] == e.ts then
        e.byItem[id] = {min=point[2], median=point[3], qty=point[4]}
      elseif point and point[1] > e.ts then
        newer[id] = true
      end
    end
  end
  local fixed, added, diffs = 0, 0, {}
  for id, t in pairs(e.byItem) do
    local b = totals[id]
    if b and b[1] > t.qty then
      local minU = t.min
      if b[3] and b[2] > 0 and (minU == 0 or b[2] < minU) then minU = b[2] end
      self:UpdateHistoryPoint(e.house, id, e.ts, minU, t.median, b[1])
      fixed = fixed + 1
      added = added + b[1] - t.qty
      diffs[#diffs + 1] = {id, t.qty, b[1]}
    end
  end
  -- commodities with none of their auctions in the scan: the min price as median too
  local missing = 0
  for id, b in pairs(totals) do
    if b[3] and not newer[id] and not e.byItem[id] and b[1] > 0 then
      self:AddHistoryPoint(e.house, id, e.ts, b[2], b[2], b[1])
      missing = missing + 1
      added = added + b[1]
      diffs[#diffs + 1] = {id, 0, b[1]}
    end
  end
  fixed = fixed + missing
  table.sort(diffs, function(a, b) return a[3] - a[2] > b[3] - b[2] end)
  for i = 1, math.min(10, #diffs) do
    local d = diffs[i]
    self:Debug("totals: %s %d in the scan, %d listed", select(2, C_Item.GetItemInfo(d[1])) or d[1], d[2], d[3])
  end
  self:Debug("AH totals: %d items had more listed than in the scan (+%d, %d not in it at all), quantities corrected",
             fixed, added, missing)
  self:Fire("SCAN_TOTALS", e)
end

local function browseResults(self)
  if foreignList then answered() end
  if not browse or not browse.sent or foreignList then return end
  local now = GetTime()
  browse.replyTime = (browse.replyTime or 0) + math.max(0, now - browse.sent)
  browse.pages = browse.pages + 1
  browse.sent, browse.tries = nil, 0
  browse.clean = (browse.clean or 0) + 1
  if browse.clean >= 5 then
    browse.clean = 0
    browse.interval = math.max(self.db.conservative and 0.75 or MIN_INTERVAL, (browse.interval or MIN_INTERVAL) * 0.85)
  end
  if not AH.HasFullBrowseResults() then
    browse.more = true
    -- Leave a brief window for manual AH actions and wake immediately when ready.
    browse.nextPage = math.max(browse.nextPage, now + 0.05)
    if pokeBrowse then pokeBrowse(math.max(0, browse.nextPage - now)) end
    return
  end
  local results = C_AuctionHouse.GetBrowseResults()
  if browse.filtered and browse.pages == 1 and #results == 0 then
    -- Server returned nothing for the class-filtered query; retry once unfiltered.
    self:Debug("totals: filtered browse returned 0 results, retrying unfiltered")
    browse.filtered = false
    browse.unfilteredFallback = true
    browse.more, browse.pages = false, 0
    browse.nextPage = now
    if pokeBrowse then pokeBrowse(0) end
    return
  end
  local e = browse.e
  if e.fallback then e.ts = GetServerTime() end
  local elapsed = now - browse.start - (browse.pausedTotal or 0)
  local wallElapsed = math.max(0, GetServerTime() - (browse.wallStart or GetServerTime()) - math.floor(browse.pausedTotal or 0))
  self.sv.lastBrowse={time=GetServerTime(),seconds=elapsed,pages=browse.pages,throttles=browse.throttleWaits or 0}
  self:Detail("browse: %d results in %.1fs (%ds wall, %d pages, %.2fs avg reply, %d throttles, %.2fs interval, %s)",
    #results, elapsed, wallElapsed, browse.pages, (browse.replyTime or 0) / math.max(1, browse.pages),
    browse.throttleWaits or 0, browse.interval or MIN_INTERVAL, browse.filtered and "non-gear" or "all")
  browse = nil
  pokeBrowse = nil
  self.scanState = nil
  self:ApplyTotals(e)
end

ADB:On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", browseResults)
ADB:On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", browseResults)

for _, fn in ipairs({"SendBrowseQuery", "RequestMoreBrowseResults", "SearchForFavorites",
  "SearchForItemKeys", "SearchForSpecificItems"}) do
  if AH[fn] then hooksecurefunc(AH, fn, function() yieldAH(true) end) end
end
for _, fn in ipairs({"SendSearchQuery", "SendSellSearchQuery", "RequestMoreItemSearchResults",
  "RequestMoreCommoditySearchResults", "CancelAuction", "PlaceBid",
  "StartCommoditiesPurchase", "ConfirmCommoditiesPurchase", "QueryOwnedAuctions", "QueryBids"}) do
  if AH[fn] then hooksecurefunc(AH, fn, function() yieldAH(false) end) end
end
for _, fn in ipairs({"PostItem", "PostCommodity"}) do
  if AH[fn] then
    hooksecurefunc(AH, fn, function()
      yieldAH(false)
      postStarted()
    end)
  end
end
for _, event in ipairs({"ITEM_SEARCH_RESULTS_UPDATED", "COMMODITY_SEARCH_RESULTS_UPDATED",
  "AUCTION_CANCELED", "OWNED_AUCTIONS_UPDATED",
  "BIDS_UPDATED", "COMMODITY_PRICE_UPDATED", "COMMODITY_PURCHASE_SUCCEEDED"}) do
  if C_EventUtils and C_EventUtils.IsEventValid and C_EventUtils.IsEventValid(event) then
    ADB:On(event, answered)
  end
end
if C_EventUtils and C_EventUtils.IsEventValid and C_EventUtils.IsEventValid("AUCTION_HOUSE_AUCTION_CREATED") then
  ADB:On("AUCTION_HOUSE_AUCTION_CREATED", saleCompleted)
end
ADB:Listen("AH_CLOSED", function() foreignList, pendingUntil, queued, queuedAt = false, 0, 0, nil end)

-- Some auctions have no link yet when the scan is read (their item info is still loading, ~20% of them, all there 3s
-- later): fetch them again for up to 10s (while the AH is open), then use the item's base link for any still missing
-- (no suffix).
function ADB:CompleteLinks(e, done)
  local missing = {}
  for k = 1, e.n do if not e.link[k] and (e.allTimeLeft or e.gear[k]) then missing[#missing + 1] = k end end
  self:Debug("%d auctions without a link yet", #missing)
  local tries = 0
  local function try()
    local left = {}
    for _, k in ipairs(missing) do
      e.link[k] = self.ahOpen and C_AuctionHouse.GetReplicateItemLink(e.idx[k]) or nil
      if not e.link[k] then left[#left + 1] = k end
    end
    missing = left
    tries = tries + 1
    if #missing > 0 and tries < 10 and self.ahOpen then
      C_Timer.After(1, try)
      return
    end
    for _, k in ipairs(missing) do e.link[k] = select(2, C_Item.GetItemInfo(e.item[k])) end
    self:Debug("links completed after %d tries, %d with the item's base link", tries, #missing)
    done()
  end
  try()
end

-- Min / median / quantity of each suffix variant of the gear of the scan (ADB:SuffixKey), same scan time as the
-- items' points.
function ADB:RecordSuffixes(e)
  local byKey, n = {}, 0
  for k in pairs(e.gear) do
    local key = self:SuffixKey(e.link[k])
    if key then
      local t = byKey[key]
      if not t then
        t = {qty = 0, units = {}}
        byKey[key] = t
        n = n + 1
      end
      t.qty = t.qty + e.count[k]
      if e.buyout[k] > 0 then t.units[#t.units + 1] = {math.floor(e.buyout[k] / e.count[k]), e.count[k]} end
    end
  end
  for key, t in pairs(byKey) do
    local minU, median = self:PriceStats(t.units)
    self:AddHistoryPoint(e.house, key, e.ts, minU, median, t.qty)
  end
  self:Debug("%d suffix variants recorded", n)
end

-- Error while recording the scan: say so (with the item being recorded, if any) instead of staying "in progress".
function ADB:ScanFailed(e, err)
  self.scanState = nil
  if self.sv.scanRequest and self.sv.scanRequest.phase == "reading" then
    self.sv.scanRequest.phase = "fallback"
  end
  self:Print("|cFFFF0000scan failed|r (item %s): %s", tostring(e.current), tostring(err))
  if e.current then
    for k = 1, e.n do
      if e.item[k] == e.current then
        self:Debug("auction %s: count %s, buyout %s, bid %s", tostring(e.idx[k]), tostring(e.count[k]),
                   tostring(e.buyout[k]), tostring(e.bid[k]))
      end
    end
  end
  self:Fire("SCAN_STATE")
end

local function pauseReason()
  local reason = busy()
  if reason == "Throttled" and GetTime() >= queued then
    -- Readiness can be false while receiving a page or between scheduled requests.
    if GetTime() < browse.nextPage or (browse.sent and GetTime() - browse.sent < 8) then return false end
  end
  return reason
end

function ADB:ScanProgress()
  if browse then
    local reason = pauseReason() or (browse.sent and "Receiving") or "Next page"
    if (browse.pendingPosts or 0) > 0 then
      reason = ("Waiting for %d post%s"):format(browse.pendingPosts, browse.pendingPosts == 1 and "" or "s")
    end
    return ("%s  -  Pages %d  -  %ds%s"):format(browse.e.fallback and "Browse recovery" or "Totals",browse.pages,
      math.floor(GetTime() - browse.start), reason and ("  -  " .. reason) or "")
  end
  if self.scanState == "saving_browse" then return "Saving browse prices..." end
  if self.scanState == "saving_totals" then return "Saving totals..." end
  if self.scanState == "waiting" then
    local r=self.sv.scanRequest
    if r then
      return ("%s  -  %ds until timeout"):format(r.attempt==2 and "Retrying" or "Waiting for auction list",
        math.max(0,r.deadline-GetServerTime()))
    end
    return ("Waiting for auction list  -  %ds"):format(math.floor(GetTime() - self.scanStart))
  end
  if self.scanState == "reading" and pending and pending.readTotal > 0 then
    local fraction = pending.readIndex / pending.readTotal
    return ("Reading  %d / %d auctions  -  %d%%"):format(pending.readIndex,
      pending.readTotal, math.floor(fraction * 100)), fraction
  end
end

ADB:AddCommand("progress", function(self)
  local status = self:ScanProgress()
  self:Print("%s", status or self:ScanStatusText())
end, "progress - current scan progress or cooldown")

-- Scan button text and whether it can be clicked: "Scan", "Scanning" or the time left before the next scan.
function ADB:ScanButtonState()
  if browse then return pauseReason() and "Paused" or (browse.e.fallback and "Browse" or "Totals"), false end
  if self.scanState == "saving_browse" or self.scanState == "saving_totals" then return "Saving", false end
  if self.scanState then return "Scanning", false end
  if not self.ahOpen then return "Scan", false end
  local r = request(self)
  if r and r.house == self.house and r.phase == "fallback" then return "Browse", true end
  local left = self:ScanCooldownLeft()
  if left > 0 then return ("%d:%02d"):format(math.floor(left / 60), left % 60), false end
  return "Scan", true
end

-- "AHDB Scan" button above the AH frame, with the time left before the next scan.
ADB:Listen("AH_SHOW", function(self)
  if not self.sellPauseHooked and AuctionHouseFrame then
    self.sellPauseHooked = true
    for _, key in ipairs({"ItemSellFrame", "CommoditiesSellFrame"}) do
      local f = AuctionHouseFrame[key]
      if f and f.HookScript then
        f:HookScript("OnShow", onSellShow)
        f:HookScript("OnHide", onSellHide)
      end
    end
  end
  if self.scanButton then return end
  local b = CreateFrame("Button", nil, AuctionHouseFrame, "UIPanelButtonTemplate")
  b:SetSize(110, 22)
  b:SetPoint("BOTTOMRIGHT", AuctionHouseFrame, "TOPRIGHT", 0, 2)
  b:SetScript("OnClick", function()
    local r = request(self)
    if not self.scanState and r and r.house == self.house and r.phase == "fallback" then
      browseOnly(self)
    else
      self:Scan()
    end
  end)
  -- Cover the disabled button during scans, keeping its OnUpdate running.
  local bar = CreateFrame("StatusBar", nil, AuctionHouseFrame, "BackdropTemplate")
  bar:SetFrameLevel(b:GetFrameLevel() + 1)
  bar:SetSize(140, 18)
  bar:SetPoint("RIGHT", b, "RIGHT", -3, 0)
  bar:SetBackdrop({bgFile="Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile="Interface\\Tooltips\\UI-Tooltip-Border", edgeSize=12,
    insets={left=3, right=3, top=3, bottom=3}})
  bar:SetBackdropColor(0.08, 0.05, 0.02, 1)
  bar:SetBackdropBorderColor(0.95, 0.78, 0.43, 1)
  bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
  bar:SetStatusBarColor(0.14, 0.45, 0.21)
  bar:SetMinMaxValues(0, 1)
  local label = bar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  label:SetPoint("CENTER")
  label:SetShadowOffset(1, -1)
  bar:EnableMouse(true)
  local function detail()
    GameTooltip:SetText("AuctionDB")
    GameTooltip:AddLine(self:ScanProgress() or self:ScanStatusText(), 1, 1, 1)
    GameTooltip:Show()
  end
  bar:SetScript("OnEnter", function()
    GameTooltip:SetOwner(bar, "ANCHOR_LEFT")
    detail()
  end)
  bar:SetScript("OnLeave", function() if GameTooltip:IsOwned(bar) then GameTooltip:Hide() end end)
  bar:Hide()
  local pauseBtn = CreateFrame("Button", nil, AuctionHouseFrame, "UIPanelButtonTemplate")
  pauseBtn:SetFrameLevel(b:GetFrameLevel() + 1)
  pauseBtn:SetSize(96, 22)
  pauseBtn:SetPoint("RIGHT", bar, "LEFT", -4, 0)
  pauseBtn:SetScript("OnClick", function()
    if isPaused(browse) then
      self:ResumeTotals()
    else
      self:PauseTotals()
    end
  end)
  pauseBtn:SetScript("OnEnter", function()
    GameTooltip:SetOwner(pauseBtn, "ANCHOR_LEFT")
    GameTooltip:SetText("AuctionDB")
    if isPaused(browse) then
      if (browse.pendingPosts or 0) > 0 then
        GameTooltip:AddLine(("Waiting for %d auction post%s to finish before resuming."):format(
          browse.pendingPosts, browse.pendingPosts == 1 and "" or "s"), 1, 1, 1, true)
      else
        GameTooltip:AddLine(browse.sellPaused and "Paused on the Sell tab. Click to resume now." or
          "Paused until all items you list finish posting. Click to resume now.", 1, 1, 1, true)
      end
    else
      GameTooltip:AddLine("Pause scan until all items you hit Sell on finish posting", 1, 1, 1, true)
    end
    GameTooltip:Show()
  end)
  pauseBtn:SetScript("OnLeave", function() if GameTooltip:IsOwned(pauseBtn) then GameTooltip:Hide() end end)
  pauseBtn:Hide()
  local glow = bar:CreateTexture(nil, "ARTWORK")
  glow:SetTexture("Interface\\TargetingFrame\\UI-StatusBar")
  glow:SetSize(42, 10)
  glow:SetVertexColor(0.22, 0.65, 0.34, 0.55)
  local moving, throttleStart
  bar:SetScript("OnUpdate", function()
    if not moving then return end
    glow:ClearAllPoints()
    glow:SetPoint("CENTER", bar, "CENTER", 43 * math.sin(GetTime() * 2), 0)
  end)
  local function update()
    local status, fraction = self:ScanProgress()
    local text, enabled = self:ScanButtonState()
    local reason = browse and pauseReason()
    if reason == "Throttled" then
      throttleStart = throttleStart or GetTime()
      if GetTime() - throttleStart < 3 then reason = nil end
    else
      throttleStart = nil
    end
    moving = browse ~= nil and not reason
    if moving then glow:Show() else glow:Hide() end
    b:SetEnabled(enabled)
    if browse then
      pauseBtn:SetText(isPaused(browse) and "Resume" or "Pause till sell")
      pauseBtn:Show()
    else
      if GameTooltip:IsOwned(pauseBtn) then GameTooltip:Hide() end
      pauseBtn:Hide()
    end
    if status then
      b:SetAlpha(0)
      bar:SetValue(fraction or 0)
      if browse then
        if (browse.pendingPosts or 0) > 0 then
          label:SetText(("Posting %d..."):format(browse.pendingPosts))
        else
          label:SetText(isPaused(browse) and "Paused" or (reason and "Paused" or "Updating prices..."))
        end
      elseif self.scanState == "saving_browse" or self.scanState == "saving_totals" then
        label:SetText("Saving prices...")
      elseif self.scanState == "waiting" and self.scanStart then
        label:SetText(("Waiting %ds..."):format(math.max(0, math.floor(GetTime() - self.scanStart))))
      elseif fraction then
        label:SetText(("Scanning %d%%"):format(math.floor(fraction * 100)))
      else
        label:SetText("Scanning...")
      end
      bar:Show()
      if GameTooltip:IsOwned(bar) then detail() end
    else
      if GameTooltip:IsOwned(bar) then GameTooltip:Hide() end
      bar:Hide()
      b:SetAlpha(1)
      b:SetText("AHDB " .. text)
    end
  end
  local elapsed = 1
  b:SetScript("OnUpdate", function(_, dt)
    elapsed = elapsed + dt
    if elapsed < 0.2 then return end
    elapsed = 0
    update()
  end)
  self.scanButton = b
end)

ADB:AddCommand("next", function(self) self:Print(self:ScanStatusText()) end,
               "next - time left before the next full AH scan (also in the minimap button's tooltip)")
ADB:AddCommand("scan", function(self, rest)
  if rest~="" and rest~="force" then return self:Print("Use /ahdb scan or /ahdb scan force") end
  self:Scan(rest=="force")
end,
               "scan [force] - full AH scan (AH open, once per 15 min; force: ignore AHDB's timer)")

ADB:AddCommand("deep", function(self) self:Scan(false) end, "deep - alias for scan")
ADB:AddCommand("stoptotals", function(self) self:StopTotals("stopped manually") end,
  "stoptotals - end the current correction pass")
ADB:AddCommand("pause", function(self)
  if browse then self:PauseTotals() else self:Print("No active browse scan to pause") end
end, "pause - pause the current scan until your posts finish")
ADB:AddCommand("pausesell", function(self)
  if browse then self:PauseTotals() else self:Print("No active browse scan to pause") end
end, "pausesell - alias for pause")
ADB:AddCommand("resume", function(self)
  if browse then self:ResumeTotals() else self:Print("No paused scan to resume") end
end, "resume - resume a paused scan")

ADB:AddCommand("browse",function(self)
  if not self.ahOpen then return self:Print("Open the AH first") end
  if self.scanState then return self:Print("%s",self:ScanStatusText()) end
  browseOnly(self)
end,"browse - update minimum prices without a full scan")
