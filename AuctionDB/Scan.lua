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
local function browseOnly(self)
  self:Detail("Updating %s prices from browse listings", self.house)
  self:BrowseTotals({fallback=true, house=self:House(self.house), name=self.house})
end

recover = function(self)
  local r=request(self)
  if not r or self.scanState or not self.ahOpen or self.house~=r.house or IsShiftKeyDown() then return end
  if self:MarketFresh(self.house) then self.sv.scanRequest=nil return end
  if not self.db.autoScan or self.db.recovery==false then
    if r.phase=="retry" then
      self:Print("Scan retry ready at the %s AH: click AHDB Scan or run /ahdb scan", r.house)
    elseif r.phase=="fallback" then
      self:Print("Browse recovery pending at the %s AH: click AHDB Browse or run /ahdb browse", r.house)
    end
    return
  end
  if r.phase=="retry" then
    self:CoordinateScan(self.house,function()
      if request(self)==r and self.db.recovery and self:CanScan() then self:Scan(false) end
    end)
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
    self:GuildScanSignal("F",r.house)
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
    self:Print("Next full scan in %dm %02ds. Use /ahdb scan force to retry now.", math.floor(left / 60), left % 60)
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
  self:GuildScanSignal("S",self.house)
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
  elseif self.db.autoScan and self:CanScan() and not (self.MarketFresh and self:MarketFresh(self.house)) then
    self:CoordinateScan(self.house,function()
      if self:CanScan() and not self:MarketFresh(self.house) then self:Scan() end
    end)
  elseif unfinished[key] then
    local ts = unfinished[key]
    unfinished[key] = nil
    self:RetryTotals(ts)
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
      self:GuildScanSignal("F",self.scanHouseName)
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
  self:GuildScanSignal("F",self.scanHouseName)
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

function ADB:ScanProgress()
  local browse=self:ActiveBrowse()
  if browse then
    local reason = self:BrowsePauseReason() or (browse.sent and "Receiving") or "Next page"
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

ADB:AddCommand("next", function(self) self:Print(self:ScanStatusText()) end,
               "next - time left before the next full AH scan (also in the minimap button's tooltip)")
ADB:AddCommand("scan", function(self, rest)
  if rest~="" and rest~="force" then return self:Print("Use /ahdb scan or /ahdb scan force") end
  self:Scan(rest=="force")
end,
               "scan [force] - full AH scan (AH open, once per 15 min; force: ignore AHDB's timer)")

ADB:AddCommand("deep", function(self) self:Scan(false) end, "deep - alias for scan")
ADB:AddCommand("browse",function(self)
  if not self.ahOpen then return self:Print("Open the AH first") end
  if self.scanState then return self:Print("%s",self:ScanStatusText()) end
  browseOnly(self)
end,"browse - update minimum prices without a full scan")

-- Shared with the browse worker and scan controls.
ADB.ScanRequest=request
ADB.StartBrowseOnly=browseOnly
ADB.scanCooldown=SCAN_COOLDOWN
function ADB:PendingTotals() return unfinished end
