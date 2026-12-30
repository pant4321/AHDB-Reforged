-- Protocol 3. Only a local full scan can be published. Received snapshots
-- stay in the character file and are never relayed or merged into history.
local _, A = ...
local AGE, LEASE, WIDTH, MAX = 86400, 180, 192, 2700
local scope, market, house, offer, incoming, cached, sending
local peers, generation, nextHello, nextRequest = {}, 0, 0, 0
local build, announce, request
local function current()
  if not A.myName or not AuctionDBForeverChar.guildPrices or not IsInGuild() then return end
  local name=GetGuildInfo("player")
  if name then return name..":"..A:HouseKey(A:PlayerHouse()) end
end
local function fresh(ts)
  return ts and ts>GetServerTime()-AGE and ts<=GetServerTime()
end
local function localScan()
  local h=A:SavedHouse(house)
  local last=h and h.scans[#h.scans]
  return last and fresh(last[1]) and last[1] or 0
end
function A:GuildSendAllowed(key)
  return key and key==scope and key==current()
end
function A:GuildPrices(h)
  if cached and h==house and fresh(cached.ts) then return cached.rows end
end

local restoring,previous,held,waiting
local claims={}
local stats={sent=0,received=0,tx=0,rx=0,retries=0,duplicates=0,repeated=0,
  failed=0,queue=0,peak=0,paused=0,rejected=0,stopped=0,slow=0,ignored=0}
local function sameName(a,b)
  if not a or not b then return false end
  a,b=a:lower(),b:lower()
  if a==b then return true end
  return a:match("^([^-]+)")==b:match("^([^-]+)")
end
local function ignoreD(reason)
  stats.ignored=(stats.ignored or 0)+1
  stats.ignoreReason=reason
  A:Debug("guild: ignored D (%s)",reason)
end
local function tick(direction)
  local now=GetTime()
  local last=stats[direction.."Last"]
  if last and now-last<8 then
    local key=direction.."Seconds"
    stats[key]=(stats[key] or 0)+now-last
    stats[direction.."Intervals"]=(stats[direction.."Intervals"] or 0)+1
  end
  stats[direction.."Last"]=now
  stats[direction]=stats[direction]+1
end
local function stop(reason)
  if not incoming then return end
  stats.stopped=stats.stopped+1
  stats.reason=reason
  incoming=nil
end
A.guildStats=stats
local function blocked(name,guid)
  local t=AuctionDBForeverChar.blocked
  return t and (t[name:lower()] or (guid and t[guid]))
end
local roster
A:On("GUILD_ROSTER_UPDATE",function() roster=nil end)
local function rosterGUID(name)
  if not GetGuildRosterInfo or not GetNumGuildMembers then return end
  if roster then return roster[name] end
  roster={}
  for i=1,GetNumGuildMembers() do
    local member,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,guid=GetGuildRosterInfo(i)
    if member and type(guid)=="string" and guid~="" then roster[member]=guid end
  end
  return roster[name]
end
local function change(snapshot)
  cached=snapshot
  A:Fire("GUILD_CACHE")
end
local function restore()
  local sv=AuctionDBForeverChar.guildCache
  if not sv then return end
  -- RC4 had no original sender. Never let an unattributed cache skip a scan.
  if type(sv)~="table" or sv.version~=3 or sv.scope~=scope or type(sv.ts)~="number"
     or not fresh(sv.ts) or type(sv.data)~="string" or #sv.data>MAX*WIDTH
     or type(sv.name)~="string" or blocked(sv.name,sv.guid) then
    AuctionDBForeverChar.guildCache=nil
    return
  end
  restoring=sv
  A:CacheJob(function() return restoring==sv and scope==sv.scope end,function()
    return A:DecodeMarket(sv.data,nil,sv.ts,sv.hash)
  end,function(out)
    restoring=nil
    if not out then AuctionDBForeverChar.guildCache=nil return end
    out.ts,out.name,out.guid,out.corrected=sv.ts,sv.name,sv.guid,sv.corrected or 0
    change(out)
  end)
end

function A:MarketFresh(h)
  local limit=self.db.freshMinutes or 10
  if limit<=0 then return false end
  local history=self:SavedHouse(h)
  local scan=history and history.scans[#history.scans]
  local ts=scan and scan[1] or 0
  if self:GuildPrices(h) then ts=math.max(ts,cached.ts) end
  return fresh(ts) and GetServerTime()-ts<limit*60
end
local function paused()
  return (IsInRaid and IsInRaid()) and (InCombatLockdown and InCombatLockdown()) or false
end
local function length(data) return data and math.ceil(#data/WIDTH) or 0 end

local function send(kind,data,done)
  if scope and current()==scope and #data<=230 then
    A:SendGroup("GUILD",kind,data,"guild cache "..kind,scope,done)
  end
end
announce=function(ask)
  if not scope then return end
  local s=offer
  nextHello=GetTime()+70
  send("P",("3,%s,%d,%d,%d,%d,%d,%d,%d"):format(market,s and s.ts or 0,s and s.hash or 0,
    s and length(s.data) or 0,s and s.corrected or 0,ask and 1 or 0,s and s.base or 0,s and length(s.delta) or 0))
end

build=function(corrected)
  generation=generation+1
  local gen,ts,started=generation,localScan(),GetTime()
  if ts==0 then return end
  local h=A:SavedHouse(house)
  local base=offer or previous
  if cached and (not base or cached.ts>base.ts) then base=cached end
  A:CacheJob(function() return generation==gen and scope and ts==localScan() end,function()
    local rows,i={},0
    for id in pairs(h.items) do
      if type(id)=="number" then
        local p=A:LastPrice(id,house)
        if p and p[1]==ts and p[2]>0 and p[3]>=p[2] and p[4]>0 then rows[id]=p end
      end
      i=i+1
      if A.CachePause then A:CachePause(i) elseif i%250==0 then coroutine.yield() end
    end
    return A:EncodeMarket(rows,base)
  end,function(s)
    stats.encode=GetTime()-started
    if not s or length(s.data)>MAX or (offer and offer.ts==ts and offer.hash==s.hash) then return end
    s.ts,s.corrected=ts,corrected or 0
    offer,sending,previous=s,nil,nil
    announce(false)
  end)
end

local function sync()
  local key=current()
  if scope==key then return end
  generation=generation+1
  stop("Guild changed or sharing off")
  restoring,previous,roster=nil,nil,nil
  claims,held,waiting={},nil,nil
  scope,peers,offer,incoming,sending=key,{},nil,nil,nil
  nextRequest=0
  if cached then change(nil) end
  if not scope then
    if not AuctionDBForeverChar.guildPrices or not IsInGuild() then AuctionDBForeverChar.guildCache=nil end
    return
  end
  house=A:PlayerHouse()
  market=A:HouseKey(house)
  restore()
  announce(true)
  build()
end

-- Pull consecutive windows. Everyone listening can use the same broadcast.
-- Keep a small bounded window in ChatThrottleLib outside instances so frame ticks don't stall throughput.
local CTL_WINDOW = 3
local function publish(first,last,base,data)
  local s=offer
  local job={pos=first,last=last,n=length(data),inflight=0,lastActive=GetTime()}
  sending=job
  local function finish()
    if sending==job and job.pos>job.last and job.inflight==0 then sending=nil end
  end
  local function pump()
    if sending~=job then return end
    if s~=offer or not fresh(s.ts) or paused() then
      sending=nil
      return
    end
    local inInst=IsInInstance and IsInInstance()
    local limit=not inInst and CTL_WINDOW or 1
    stats.window=limit
    if GetFramerate then stats.fps=math.floor(GetFramerate()+0.5) end
    if ChatThrottleLib.avail then stats.ctlAvail=math.floor(ChatThrottleLib.avail) end
    while sending==job and job.pos<=job.last and job.inflight<limit do
      if s~=offer or not fresh(s.ts) or paused() then
        sending=nil
        return
      end
      local i=job.pos
      job.pos=i+1
      job.inflight=job.inflight+1
      s.sent=s.sent or {}
      local key=base..":"..i
      local part=data:sub((i-1)*WIDTH+1,i*WIDTH)
      send("K",("%d,%d,%d,%d,%s"):format(s.ts,s.hash,base,i,part),function(ok,wait,delay)
        job.inflight=math.max(0,job.inflight-1)
        job.lastActive=GetTime()
        stats.queue=stats.queue+(wait or 0)
        stats.peak=math.max(stats.peak,wait or 0)
        if delay==0.5 then stats.slow=stats.slow+1 end
        if ok then
          tick("tx")
          stats.sent=stats.sent+#part
          if s.sent[key] then stats.repeated=stats.repeated+1 end
          s.sent[key]=true
        else stats.failed=stats.failed+1 end
        finish()
        pump()
      end)
    end
    finish()
  end
  pump()
end
local function listen(kind,fn)
  A:OnGroupMessage(kind,function(_,sender,channel,payload)
    if channel=="GUILD" and scope and scope==current() and sender~=A.myName and not blocked(sender) and #payload<=230 then
      fn(sender,payload)
    end
  end)
end
-- A short claim elects one automatic scanner. A start only delays a scan;
-- only MarketFresh can skip it. Neither message consumes the server cooldown.
listen("S",function(sender,payload)
  local state,key=payload:match("^([QSF]),(.+)$")
  if key~=market or sameName(sender,A.myName) or blocked(sender,rosterGUID(sender)) then return end
  if state=="F" then claims[sender]=nil return end
  claims[sender]={active=state=="S",untilTime=GetTime()+(state=="S" and 75 or 4)}
end)
function A:GuildScanSignal(state,h)
  if scope and house==h then send("S",state..","..market) end
end
function A:CoordinateScan(h,start)
  if not AuctionDBForeverChar.guildPrices or h~=self:PlayerHouse() or self.db.freshMinutes==0 or paused() then
    return start()
  end
  sync()
  if not scope then return start() end
  local began=GetTime()
  local job={label="Checking guild scans"}
  waiting=job
  local function check()
    if waiting~=job then return end
    local now=GetTime()
    if not A.ahOpen or A.house~=h or A.scanState or not A.db.autoScan or A:MarketFresh(h) then
      waiting=nil
      return
    end
    local reason
    for name,c in pairs(claims) do
      if c.untilTime<=now or blocked(name) then claims[name]=nil
      elseif c.active or name:lower()<A.myName:lower() then reason="Waiting for "..name.." to scan" end
    end
    for _,p in pairs(peers) do
      if p.expires>now and p.ts>0 and GetServerTime()-p.ts<(A.db.freshMinutes or 10)*60
          and now-began<6 then reason="Waiting for fresh guild prices" end
    end
    if restoring or (incoming and GetServerTime()-incoming.ts<(A.db.freshMinutes or 10)*60
       and now-(incoming.progress or incoming.started)<10) then reason="Receiving fresh guild prices" end
    if not reason and not job.claimed then
      job.claimed=now
      A:GuildScanSignal("Q",h)
    end
    if now-began<120 and (reason or not job.claimed or now-job.claimed<1 or now-began<2) then
      job.label=reason or "Checking guild scans"
      C_Timer.After(.5,check)
      return
    end
    waiting=nil
    start()
  end
  check()
end
A:Listen("AH_CLOSED",function() waiting=nil end)
local helloPending
listen("P",function(sender,payload)
  local key,ts,hash,n,corrected,ask,base,dn=payload:match("^3,([^,]+),(%d+),(%d+),(%d+),([01]),([01]),(%d+),(%d+)$")
  if key~=market then return end
  ts,hash,n,corrected,base,dn=tonumber(ts),tonumber(hash),tonumber(n),tonumber(corrected),tonumber(base),tonumber(dn)
  if hash>2147483647 or n>MAX or dn>n or base>2147483647 or (ts~=0 and (not fresh(ts) or n<1)) then return end
  if claims[sender] and ts>0 and GetServerTime()-ts<75 then claims[sender].untilTime=GetTime()+4 end
  local prior=peers[sender]
  local guid=prior and prior.guid or rosterGUID(sender)
  if blocked(sender,guid) then return end
  peers[sender]={name=sender,guid=guid,ts=ts,hash=hash,n=n,base=base,dn=dn,corrected=corrected,expires=GetTime()+LEASE,
    full=prior and prior.hash==hash and prior.full,blocked=prior and prior.hash==hash and prior.blocked or nil}
  if ask=="1" and not helloPending then
    helloPending=true
    C_Timer.After(math.max(0,nextHello-58-GetTime())+math.random()*3,function()
      helloPending=nil
      announce(false)
    end)
  end
end)

local lastRequest={}
listen("D",function(sender,payload)
  local name,ts,hash,base,first,last=payload:match("^([^,]+),(%d+),(%d+),(%d+),(%d+),(%d+)$")
  if not name then return end
  first,last,base=tonumber(first),tonumber(last),tonumber(base)
  if blocked(sender,rosterGUID(sender)) then return ignoreD("blocked") end
  if not paused()
      and incoming and sameName(name,incoming.name) and tonumber(hash)==incoming.hash and base==incoming.baseID
      and first==incoming.missing and last>=first and last<=incoming.n then
    incoming.window=last
    nextRequest=GetTime()+4
  end
  if not sameName(name,A.myName) then return end
  if paused() then return ignoreD("paused") end
  if not offer then return ignoreD("no offer") end
  if sending then
    if GetTime()-(sending.lastActive or 0)>=30 then
      sending=nil
    else
      return ignoreD("busy sending")
    end
  end
  if tonumber(ts)~=offer.ts or tonumber(hash)~=offer.hash then return ignoreD("stale offer") end
  local data=base==0 and offer.data or base==offer.base and offer.delta
  if not data or first<1 or last<first or last-first>=48 or last>length(data) then return ignoreD("bad range") end
  local now=GetTime()
  if now<(lastRequest[sender] or 0) then return ignoreD("cooldown") end
  lastRequest[sender]=now+0.75
  publish(first,last,base,data)
end)

local function wanted(p)
  if not fresh(p.ts) or p.ts<=localScan() then return false end
  return not cached or p.ts>cached.ts or (p.ts==cached.ts and p.corrected>cached.corrected and p.hash~=cached.hash)
end
request=function()
  if paused() or restoring or (incoming and incoming.decoding) then return end
  local now=GetTime()
  local best
  if held and held.untilTime<=now then held=nil end
  for name,p in pairs(peers) do
    if p.expires<=now then peers[name]=nil
    elseif wanted(p) and (not p.blocked or p.blocked<now) and
      (not best or p.ts>best.ts or (p.ts==best.ts and (p.corrected>best.corrected or
        (p.corrected==best.corrected and p.name<best.name)))) then best=p end
  end
  -- Finish an active, nearly complete transfer if its source still offers it.
  local active=incoming and peers[incoming.name]
  if active and wanted(active) and active.ts==incoming.ts and active.hash==incoming.hash and active.corrected==incoming.corrected
     and incoming.got>=incoming.n*.75 and now-(incoming.progress or 0)<6 then best=active end
  if not best then
    if incoming then
      if wanted(incoming) and incoming.got>0 then held=incoming held.untilTime=now+90 end
      stop(wanted(incoming) and "Source unavailable" or "Newer data available")
    end
    return
  end
  local s=incoming
  if not s or s.name~=best.name or s.hash~=best.hash or s.ts~=best.ts then
    if s and s.got>0 and s.name~=best.name and not (held and held.name==best.name) then held=s held.untilTime=now+90 end
    stop("Snapshot replaced")
    local base
    if not best.full and best.dn>0 and best.base~=0 then
      if cached and cached.hash==best.base then base=cached
      elseif offer and offer.hash==best.base then base=offer end
    end
    s={name=best.name,guid=best.guid,ts=best.ts,hash=best.hash,n=base and best.dn or best.n,
       corrected=best.corrected,base=base,baseID=base and base.hash or 0,started=now,
       parts={},got=0,missing=1,attempts=0}
    -- Never mix senders or reuse packets from another delta base.
    if held and held.name==s.name and held.ts==s.ts and held.hash==s.hash and held.baseID==s.baseID and held.n==s.n then
      s,held=held,nil
      s.attempts=0
    end
    incoming=s
    nextRequest=now+math.random()
    return
  end
  if now<nextRequest then return end
  if s.attempts>=3 then
    local alternate=false
    for _,p in pairs(peers) do
      if p~=best and wanted(p) and (not p.blocked or p.blocked<=now) then alternate=true break end
    end
    if s.base and not alternate then best.full=true
    else
      best.blocked=now+(alternate and 60 or 15)
      if s.got>0 then held=s held.untilTime=now+90 end
    end
    stop("No response")
    return
  end
  local last=s.missing
  while last<s.n and last<s.missing+47 and not s.parts[last+1] do last=last+1 end
  if s.requested and s.missing<=s.requested then stats.retries=stats.retries+1 end
  s.window=last
  s.requested=math.max(s.requested or 0,last)
  s.attempts=s.attempts+1
  nextRequest=now+3
  if s.attempts>=2 then announce(false) end
  send("D",("%s,%d,%d,%d,%d,%d"):format(s.name,s.ts,s.hash,s.baseID,s.missing,last))
end

listen("K",function(sender,payload)
  local s=incoming
  if paused() or not s or s.decoding or sender~=s.name or not wanted(s) then return end
  local ts,hash,base,i,data=payload:match("^(%d+),(%d+),(%d+),(%d+),(.+)$")
  i=tonumber(i)
  if tonumber(ts)~=s.ts or tonumber(hash)~=s.hash or tonumber(base)~=s.baseID or i<1 or i>s.n then return end
  if s.parts[i] then stats.duplicates=stats.duplicates+1 return end
  local function reject(reason)
    stats.rejected=stats.rejected+1
    stats.reason=reason
    if peers[sender] then
      if s.base then peers[sender].full=true else peers[sender].blocked=GetTime()+15 end
    end
    incoming=nil
  end
  if #data>WIDTH or (i<s.n and #data~=WIDTH) or data:find("[^%w%./+=]") then reject("Invalid packet") return end
  tick("rx")
  stats.received=stats.received+#data
  s.parts[i]=data
  s.got=s.got+1
  s.progress=GetTime()
  s.attempts=0
  while s.parts[s.missing] do s.missing=s.missing+1 end
  nextRequest=GetTime()+((i==s.window or i==s.n or s.parts[i+1]) and math.random()*0.4 or 2)
  if s.got~=s.n then return end
  s.decoding=GetTime()
  local raw=table.concat(s.parts)
  A:CacheJob(function() return incoming==s end,function()
    return A:DecodeMarket(raw,s.base,s.ts,s.hash)
  end,function(out)
    stats.decode=GetTime()-s.decoding
    if not out then reject("Snapshot validation failed") return end
    incoming,held=nil,nil
    s.guid=s.guid or rosterGUID(sender)
    if current()~=scope or blocked(sender,s.guid) or not wanted(s) then stats.reason="Replaced during validation" return end
    out.ts,out.corrected,out.name,out.guid=s.ts,s.corrected,s.name,s.guid
    AuctionDBForeverChar.guildCache={version=3,scope=scope,ts=s.ts,hash=s.hash,data=out.data,
      corrected=s.corrected,name=sender,guid=s.guid}
    stats.last=("%s  %.1f KiB in %.1fs"):format(s.base and "Delta" or "Full",#raw/1024,GetTime()-s.started)
    change(out)
  end)
end)

local function upkeep()
  for name,untilTime in pairs(lastRequest) do if untilTime<=GetTime() then lastRequest[name]=nil end end
  sync()
  if scope then
    if incoming and paused() then stats.paused=stats.paused+1 end
    if cached and not fresh(cached.ts) then AuctionDBForeverChar.guildCache=nil change(nil) end
    if offer and not fresh(offer.ts) then offer,sending=nil,nil end
    if GetTime()>=nextHello then announce(false) end
    request()
  end
  C_Timer.After(scope and 1 or 5,upkeep)
end
A:Listen("LOGIN",function() C_Timer.After(4,upkeep) end)
A:On("PLAYER_GUILD_UPDATE",sync)
A:Listen("OPTION_CHANGED",function(_,key)
  if key=="guildPrices" then
    if not AuctionDBForeverChar.guildPrices then AuctionDBForeverChar.guildCache=nil end
    sync()
  end
end)
A:Listen("SCAN_DATA",function(_,e)
  if scope and e.house==A:SavedHouse(house) then
    stop("Personal scan completed")
    previous=offer
    offer,sending,incoming=nil,nil,nil
    local ts=e.ts
    -- Give the commodity pass time to finish before sending a whole snapshot.
    -- Closing the AH or a stalled secondary scan must not prevent sharing.
    local deadline=GetTime()+30
    local function fallback()
      if not scope or localScan()~=ts or offer then return end
      if (A.scanState=="totals" or A.scanState=="saving_totals") and GetTime()<deadline then
        C_Timer.After(10,fallback)
      else
        build()
      end
    end
    C_Timer.After(10,fallback)
  end
end)
A:Listen("SCAN_TOTALS",function(_,e)
  if scope and e.house==A:SavedHouse(house) and e.ts==localScan() then build(1) end
end)

function A:GuildProgress()
  if not scope then return "Inactive" end
  if paused() then return "Paused in raid combat" end
  if incoming then
    if incoming.got==0 then return "Waiting for snapshot ("..incoming.attempts.."/3 requests)" end
    if incoming.decoding then return "Checking prices..." end
    return ("%s  %d%%   %d/%d packets   %ds"):format(incoming.base and "Update" or "Full",
      100*incoming.got/incoming.n,incoming.got,incoming.n,GetTime()-incoming.started)
  end
  if sending then return ("Sharing prices  %d%%"):format(100*(sending.pos-1)/sending.n) end
  if waiting then return "Coordinating automatic scan" end
  return "Idle"
end
function A:GuildStatus()
  if not AuctionDBForeverChar.guildPrices then return "Disabled" end
  if not IsInGuild() then return "Waiting for guild" end
  if not scope or scope~=current() then return "Looking for guildmates..." end
  local count=0
  for _,p in pairs(peers) do
    if p.expires>GetTime() then
      count=count+1
    end
  end
  local status=("%d guildmate%s sharing"):format(count,count==1 and "" or "s")
  local detail=cached and ("%d items, %s ago"):format(cached.count,self:Age(cached.ts)) or
    "No guild prices saved"
  if incoming or sending or paused() then detail=self:GuildProgress()
  elseif waiting then detail=waiting.label
  elseif restoring then detail="Loading saved prices"
  elseif cached and cached.ts>=localScan() then detail="Synced: "..detail.." from "..cached.name
  elseif count==0 then detail="No other contributors detected"
  elseif localScan()>0 then detail="Your scan is newer or current"
  else detail="No recent scans available" end
  for _,p in pairs(peers) do
    if not incoming and p.expires>GetTime() and p.blocked and p.blocked>GetTime() and wanted(p) then
      detail="Transfer failed. Retrying in "..math.ceil(p.blocked-GetTime()).."s"
      break
    end
  end
  return status,detail
end
A:AddCommand("guild",function(self,rest)
  if rest~="" then
    local value=self:ParseOnOff(rest,AuctionDBForeverChar.guildPrices)
    if value==nil then return self:Print("Use /ahdb guild [on|off]") end
    self:SetOption("guildPrices",value)
  end
  sync()
  local status,detail=self:GuildStatus()
  self:Print("Guild prices   "..status..(detail and "   "..detail or ""))
end,"guild [on|off] - share prices or check guild status")

-- Only server-attributed guild senders can supply a snapshot. No forwarding.
function A:BlockGuild(name)
  local t=AuctionDBForeverChar.blocked or {}
  AuctionDBForeverChar.blocked=t
  local lower=name:lower()
  local guid
  for sender,p in pairs(peers) do
    if sender:lower()==lower then guid=p.guid peers[sender]=nil end
  end
  local saved=AuctionDBForeverChar.guildCache
  if saved and saved.name and saved.name:lower()==lower then guid=guid or saved.guid end
  t[lower]=guid or t[lower] or true
  if guid then t[guid]=true end
  if saved and saved.name and blocked(saved.name,saved.guid) then
    restoring=nil
    AuctionDBForeverChar.guildCache=nil
    change(nil)
  end
  held=nil
  if incoming and (blocked(incoming.name,incoming.guid) or incoming.base) then stop("Source blocked") end
  self:Print("Blocked guild prices from %s",name)
end
A:AddCommand("unblock",function(self,name)
  local t=AuctionDBForeverChar.blocked or {}
  local key=name:lower()
  if not t[key] then return self:Print("Use /ahdb blocked to check names") end
  if type(t[key])=="string" then t[t[key]]=nil end
  t[key]=nil
  self:Print("Unblocked %s",name)
  announce(true)
end,"unblock <name> - allow guild prices again")
A:AddCommand("blocked",function(self)
  local names={}
  for key in pairs(AuctionDBForeverChar.blocked or {}) do
    if key==key:lower() then names[#names+1]=key end
  end
  table.sort(names)
  self:Print("Blocked guild prices: %s",#names>0 and table.concat(names,", ") or "none")
end,"blocked - list blocked guild contributors")

function A:GuildContributors()
  local rows,seen={},{}
  local function add(name,ts,isBlocked)
    if seen[name:lower()] then return end
    seen[name:lower()]=true
    rows[#rows+1]={name=name,blocked=isBlocked,age=isBlocked and "Blocked" or
      (ts>0 and self:Age(ts).." ago" or "No scan")}
  end
  for name in pairs(AuctionDBForeverChar.blocked or {}) do
    if name==name:lower() then add(name,0,true) end
  end
  for name,p in pairs(peers) do if p.expires>GetTime() then add(name,p.ts,false) end end
  if cached then add(cached.name,cached.ts,false) end
  table.sort(rows,function(a,b) return a.name:lower()<b.name:lower() end)
  return rows
end
