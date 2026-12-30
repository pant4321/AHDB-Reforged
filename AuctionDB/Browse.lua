local _, ADB = ...
local AH=C_AuctionHouse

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

-- Quick Scan and commodity totals use the same query; skipping Weapon/Armor avoids tens of thousands of suffix-gear rows.
local quickClasses={7,0,1,9,5,12}
local separateClass={}
for _,class in ipairs(quickClasses) do separateClass[class]=true end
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
  -- The category menu can be partially populated when the AH first opens.
  if Enum and Enum.ItemClass then
    for _, key in ipairs({"Consumable", "Container", "Reagent", "Projectile", "Tradegoods", "TradeGoods", "Quiver",
      "Recipe", "Gem", "Miscellaneous", "Glyph", "ItemEnhancement", "Questitem", "QuestItem", "Key"}) do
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
  if browse and browse.pauseMode=="posts" and browse.resumeAt then
    -- Keep paused while the user keeps posting/searching items in a row.
    browse.resumeAt = GetTime() + RESUME_DELAY
  end
  if replaced then
    foreignList = true
    if browse then
      if browse.e.fallback then browse.pageTotals={} end
      browse.more, browse.sent, browse.tries, browse.pages = false, nil, 0, 0
    end
  end
end

local function isPaused(job) return job and (job.pauseMode=="posts" or job.pauseMode=="sell") end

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
  if not browse or browse.pauseMode~="posts" then return end
  browse.pendingPosts = (browse.pendingPosts or 0) + 1
  browse.lastPostAt = GetTime()
  browse.resumeAt = nil
  ADB:Fire("SCAN_STATE")
end

local function saleCompleted()
  answered()
  if browse and browse.pauseMode=="posts" then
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
  if not browse or browse.pauseMode=="posts" then return end
  browse.pauseMode = "posts"
  browse.pendingPosts = 0
  browse.lastPostAt = nil
  browse.pausedAt = browse.pausedAt or GetTime()
  browse.resumeAt = nil
  self:Fire("SCAN_STATE")
end

function ADB:ResumeTotals()
  if not browse or not isPaused(browse) then return end
  browse.pendingPosts = 0
  browse.lastPostAt = nil
  browse.pauseMode = sellVisible() and "override" or nil
  endPauseTime(browse)
  self:Fire("SCAN_STATE")
end

local function onSellShow()
  if not browse or browse.pauseMode then return end
  browse.pauseMode = "sell"
  browse.pausedAt = browse.pausedAt or GetTime()
  ADB:Fire("SCAN_STATE")
end

local function onSellHide()
  C_Timer.After(1, function()
    if not browse or sellVisible() then return end
    if browse.pauseMode=="override" then browse.pauseMode=nil return end
    if browse.pauseMode~="sell" then return end
    browse.pauseMode=nil
    endPauseTime(browse)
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
  elseif why and job and job.e.fallback then
    self:Print("Quick Scan stopped (%s)",why)
  elseif why then
    self:Print("couldn't get the AH's totals (%s): commodity quantities are the scan's (may be low)", why)
  end
  self:Fire("SCAN_STATE")
end

function ADB:StopTotals(why)
  if not browse then return end
  if why == "AH closed" then
    if not browse.e.fallback then self:PendingTotals()[self:HouseKey(browse.house)] = browse.e.ts end
    browseEnd(self)
  else
    browseEnd(self, why)
  end
end

local function groupedFilters(classFilters)
  local separate,other={},{}
  for _,filter in ipairs(classFilters) do
    if separateClass[filter.classID] then
      separate[filter.classID]={filter}
    else
      other[#other+1]=filter
    end
  end
  local groups={}
  for _,class in ipairs(quickClasses) do
    if separate[class] then table.insert(groups,separate[class]) end
  end
  if #other>0 then table.insert(groups,other) end
  return groups
end

function ADB:BrowseTotals(e)
  if not self.ahOpen then return end
  if e.fallback then
    local r = self:ScanRequest()
    if r and r.phase == "fallback" and r.house == self.house then e.request = r end
  end
  self.scanState = "totals"
  self:Fire("SCAN_STATE")
  local job = {
    e = e, house = self.house, start = GetTime(), wallStart = GetServerTime(), pausedTotal = 0, tries = 0, pages = 0,
    nextPage = GetTime(), interval = self.db.conservative and 0.75 or MIN_INTERVAL, clean = 0, throttleWaits = 0, replyTime = 0, gen = 0,
  }
  if sellVisible() then
    job.pauseMode = "sell"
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
    if job.pauseMode=="posts" and (job.pendingPosts or 0) > 0 and job.lastPostAt and now - job.lastPostAt >= POST_TIMEOUT then
      -- Recover if a post was rejected and never fired AUCTION_HOUSE_AUCTION_CREATED.
      job.pendingPosts = 0
      job.lastPostAt = nil
      job.resumeAt = now + RESUME_DELAY
      self:Fire("SCAN_STATE")
    end
    if job.pauseMode=="posts" and job.resumeAt and now >= job.resumeAt then
      self:ResumeTotals()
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
        local classFilters = (not job.unfilteredFallback) and totalsClassFilters() or {}
        if e.fallback then
          if not job.groups then
            job.groups=groupedFilters(classFilters)
            job.group=1
            e.quickTotals={}
            job.pageTotals={}
          end
          classFilters=job.groups[job.group] or {}
        end
        job.filtered = #classFilters > 0
        if job.filtered or not e.fallback then
          ok = pcall(AH.SendBrowseQuery, {searchString = "", sorts = {}, filters = {}, itemClassFilters = classFilters})
        end
        if not ok and job.filtered and not e.fallback then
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
local function collectRows(rows)
  local totals, keys = {}, {}
  for _, r in ipairs(rows) do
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
  return totals,keys
end

function ADB:ApplyTotals(e)
  local totals,keys=e.quickTotals
  if not totals then totals,keys=collectRows(AH.GetBrowseResults()) end
  -- Filtered non-gear listings are commodities or single items. Save their
  -- minimums immediately, even when the client has no item metadata cached.
  if e.fallback then
    local parts = {}
    for id,b in pairs(totals) do
      if b[2]>0 then parts[#parts+1]=("%d,%.0f,%d"):format(id,b[2],b[1]) end
    end
    if #parts==0 then return browseEnd(self,"no prices") end
    e.house.browsePrices={ts=e.ts,data=table.concat(parts," ")}
    if e.request and self.sv.scanRequest==e.request then self.sv.scanRequest=nil end
    if self.db.scanSummary then self:Print("Quick Scan: %d minimum prices",#parts) end
    self:Fire("BROWSE_PRICES",e.name)
    self:Fire("SCAN_STATE")
    return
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
  self.scanState = "saving_totals"
  self:Fire("SCAN_STATE")
  local savingState = self.scanState
  self:LoadItems(load, function(left)
    for id in pairs(load) do totals[id][3] = (select(8, C_Item.GetItemInfo(id)) or 1) > 1 end
    self:Debug("totals: %d items without AH key info (commodity from the stack size), %d of them without item info", n,
               left)
    local ok, err = pcall(function()
      self:CorrectScan(e, totals)
    end)
    if self.scanState == savingState then self.scanState = nil end
    if not ok then
      self:Print("|cFFFF0000%s|r: %s", "failed to save totals",
        tostring(err))
    end
    self:Fire("SCAN_STATE")
  end, 5)
end

-- Rebuild only the relevant rows from saved history, including earlier corrections.
function ADB:RetryTotals(expected)
  if not self.ahOpen then return self:Print("Open the auction house first") end
  if self.scanState then return self:Print("Scan already in progress (%s)", self.scanState) end
  local h = self:SavedHouse(self.house)
  local scan = h and h.scans[#h.scans]
  if expected and (not scan or scan[1] ~= expected or GetServerTime()-expected >= self.scanCooldown) then return end
  if not scan or GetServerTime() - scan[1] >= self.scanCooldown then
    return self:Print("Need a full scan from the last 15 minutes at this AH. Use /ahdb scan when ready.")
  end
  self:PendingTotals()[self:HouseKey(self.house)] = nil
  self:Debug("Starting totals only for the %s AH scan from %d seconds ago", self.house, GetServerTime()-scan[1])
  self:BrowseTotals({house=h, ts=scan[1], n=scan[2], nItems=scan[3], byItem={}, retryHouse=self.house})
end
ADB:AddCommand("totals", function(self) self:RetryTotals() end, "totals - recheck quantities from your last full scan")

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
  local results
  if browse.e.fallback then
    results=AH.GetBrowseResults()
    -- The client may repeat earlier rows. Keep the latest aggregate per ID.
    for id,row in pairs(collectRows(results)) do browse.pageTotals[id]=row end
  end
  if not AH.HasFullBrowseResults() then
    browse.more = true
    -- Leave a brief window for manual AH actions and wake immediately when ready.
    browse.nextPage = math.max(browse.nextPage, now + 0.05)
    if pokeBrowse then pokeBrowse(math.max(0, browse.nextPage - now)) end
    return
  end
  results=results or AH.GetBrowseResults()
  if browse.e.fallback then
    local e=browse.e
    for id,row in pairs(browse.pageTotals) do e.quickTotals[id]=row end
    if browse.group<#browse.groups then
      browse.group=browse.group+1
      browse.pageTotals={}
      browse.more=false
      pokeBrowse(math.max(0,browse.nextPage-now))
      return
    end
  end
  if not browse.e.fallback and browse.filtered and browse.pages == 1 and #results == 0 then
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

function ADB:BrowsePauseReason()
  local reason = busy()
  if reason == "Throttled" and GetTime() >= queued then
    -- Readiness can be false while receiving a page or between scheduled requests.
    if GetTime() < browse.nextPage or (browse.sent and GetTime() - browse.sent < 8) then return false end
  end
  return reason
end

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

function ADB:ActiveBrowse() return browse end
function ADB:BrowsePaused() return isPaused(browse) end
ADB:Listen("AH_SHOW",function(self)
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
end)
