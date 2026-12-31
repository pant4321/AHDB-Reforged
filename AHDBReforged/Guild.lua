-- Protocol 4 shares verified price sections from personal scans only.
local _, A = ...
local AGE, LEASE, MAX = 86400, 180, 2700
local wire=A.GuildSync
local labels,SECTION_WIDTH=wire.labels,wire.width
local scope, market, house, incoming, sending
local peers, generation, nextHello, nextRequest = {}, 0, 0, 0
local build, announce, request
local function current()
  if not A.myName or not AuctionDBForeverChar.guildPrices or not IsInGuild() then return end
  local name=GetGuildInfo("player")
  if name then return name..":"..A:HouseKey(A:PlayerHouse()) end
end
local function fresh(ts)
  return type(ts)=="number" and ts>GetServerTime()-AGE and ts<=GetServerTime()+2
end
local function localScan()
  local h=A:SavedHouse(house)
  local last=h and h.scans[#h.scans]
  return last and fresh(last[1]) and last[1] or 0
end
function A:GuildSendAllowed(key)
  return key and key==scope and key==current()
end
local mergedRows
function A:GuildPrices(h)
  if scope and h==house then return mergedRows() end
end

local held, wanted, fullReady
local published,sections,remote={},{},{}
local sectionJobs,restoringSections,lastBatch
local stats=A.guildStats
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
local tick,record=A.GuildTick,A.GuildRecord
local discoveryStart
function A:GuildTransferDetails()
  return self:GuildReport(published,incoming)
end
function A:SaveInterruptedGuildTransfer()
  local s=incoming and incoming.got>0 and incoming or held
  if s and s.got>0 and scope and AuctionDBForeverChar.guildPrices and wanted(s) then
    AuctionDBForeverChar.guildPartial={scope=scope,name=s.name,guid=s.guid,section=s.section,ts=s.ts,
      hash=s.hash,n=s.n,baseID=s.baseID,parts=s.parts}
  end
  if incoming and incoming.got>0 then record(incoming,"reload/logout") end
  incoming=nil
end
local function stop(reason)
  if not incoming then return end
  record(incoming,reason)
  stats.stopped=stats.stopped+1
  stats.reason=reason
  incoming=nil
end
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
local merged
function A:MarketFresh(h)
  local limit=self.db.freshMinutes or 10
  if limit<=0 then return false end
  local history=self:SavedHouse(h)
  local scan=history and history.scans[#history.scans]
  local ts=scan and scan[1] or 0
  -- Only a complete set of recent full sections covers a full scan.
  if h==house then
    local oldest
    for k=1,4 do
      local v=sections[k]
      if not v then oldest=nil break end
      oldest=math.min(oldest or v.ts,v.ts)
    end
    ts=math.max(ts,oldest or 0)
  end
  return fresh(ts) and GetServerTime()-ts<limit*60
end
local function paused()
  return (IsInRaid and IsInRaid()) and (InCombatLockdown and InCombatLockdown()) or false
end
local length,packet,readPacket=wire.length,wire.packet,wire.readPacket
local function send(kind,data,done)
  if scope and current()==scope and #data<=230 then
    A:SendGroup("GUILD",kind,data,"guild cache "..kind,scope,done)
  end
end
local function quickTime()
  local h=house and A:SavedHouse(house)
  return h and h.browsePrices and h.browsePrices.ts or 0
end
local function refreshSections()
  merged=nil
  A:Fire("GUILD_CACHE")
end
mergedRows=function()
  if merged then return merged end
  if not next(sections) then return end
  merged=A:MergeGuildSections(sections,fresh)
  return merged
end
local function advertise(quick)
  local list,ts={},nil
  for k=quick and 5 or 1,quick and 7 or 4 do
    local s=published[k]
    if s and fresh(s.ts) then
      ts=s.ts
      list[#list+1]=("%d:%d:%d:%d:%d:%d"):format(k,s.hash,length(s.data),s.corrected,s.base or 0,length(s.delta))
    end
  end
  if ts then send("V","4,"..market..","..ts..","..table.concat(list,";")) end
end
local function buildSections(quick,source,ts,corrected,started)
  started=started or GetTime()
  if not scope or not fresh(ts) or not source then return end
  local jobs=sectionJobs
  local token={}
  jobs[quick]=token
  A:CacheJob(function() return jobs==sectionJobs and jobs[quick]==token end,function()
    return A:EncodeGuildSections(source,quick,ts,corrected,published,sections)
  end,function(out)
    stats.encode=GetTime()-started
    if not out then announce(false) return end
    for k=quick and 5 or 1,quick and 7 or 4 do published[k]=out[k] end
    if quick then advertise(true) else fullReady=ts announce(false) end
  end)
end
local function buildQuick()
  local ts=quickTime()
  if ts>localScan() and fresh(ts) then buildSections(true,A:BrowsePrices(house),ts,0) end
end
local function resetSections()
  local had=next(sections)
  published,sections,remote,sectionJobs={},{},{},{}
  merged,lastBatch,restoringSections=nil,nil,0
  local char=AuctionDBForeverChar
  local part=char.guildPartial
  if part and (type(part)~="table" or type(part.name)~="string" or not scope or not labels[part.section] or not fresh(part.ts) or part.ts<=localScan() or part.scope~=scope or blocked(part.name,part.guid)) then
    char.guildPartial=nil
  end
  local saved=char.guildSections or {}
  char.guildSections=saved
  if had then refreshSections() end
  for k,v in pairs(saved) do
    if not scope or type(v)~="table" or type(v.name)~="string" or not labels[k] or v.scope~=scope or not fresh(v.ts) or blocked(v.name,v.guid)
      or type(v.data)~="string" or #v.data>MAX*SECTION_WIDTH then saved[k]=nil
    else
      local jobs=sectionJobs
      restoringSections=restoringSections+1
      A:CacheJob(function() return jobs==sectionJobs end,function()
        return A:DecodeMarket(v.data,nil,v.ts,v.hash)
      end,function(out)
        restoringSections=restoringSections-1
        if saved[k]~=v then return end
        if not out then saved[k]=nil return end
        out.ts,out.name,out.guid,out.corrected=v.ts,v.name,v.guid,v.corrected or 0
        sections[k]=out
        refreshSections()
      end)
    end
  end
end
announce=function(ask)
  advertise(false)
  advertise(true)
  if not scope then return end
  nextHello=GetTime()+70
  send("P","4,"..market..","..(ask and "1" or "0"))
end

build=function(corrected)
  generation=generation+1
  local gen,ts,started=generation,localScan(),GetTime()
  if ts==0 then return end
  local h=A:SavedHouse(house)
  A:CacheJob(function() return generation==gen and scope and ts==localScan() end,function()
    local rows,i={},0
    for id in pairs(h.items) do
      if type(id)=="number" then
        local p=A:LastPrice(id,house)
        if p and p[1]==ts and p[2]>0 and p[3]>=p[2] and p[4]>0 then rows[id]=p end
      end
      i=i+1
      A:CachePause(i)
    end
    return rows
  end,function(s)
    if s then buildSections(false,s,ts,corrected,started) end
  end)
end

-- One-time conversion. Never publish the received rows as local scans.
local function migrateCache()
  local char=AuctionDBForeverChar
  local v=char.guildCache
  if not v then return end
  if type(v)~="table" or v.version~=3 or v.scope~=scope or not fresh(v.ts) or type(v.name)~="string" or blocked(v.name,v.guid)
    or type(v.data)~="string" or #v.data>MAX*192 then char.guildCache=nil return end
  local jobs=sectionJobs
  restoringSections=restoringSections+1
  A:CacheJob(function() return jobs==sectionJobs end,function()
    local decoded=A:DecodeMarket(v.data,nil,v.ts,v.hash)
    return A:EncodeGuildSections(decoded.rows,false,v.ts,v.corrected,{},{})
  end,function(out)
    restoringSections=restoringSections-1
    if char.guildCache~=v then return end
    char.guildCache=nil
    if not out or blocked(v.name,v.guid) then return end
    for k,part in pairs(out) do
      local old=char.guildSections[k]
      if not old or old.ts<v.ts then
        part.name,part.guid,part.ts,part.corrected=v.name,v.guid,v.ts,v.corrected or 0
        sections[k]=part
        char.guildSections[k]={version=4,name=v.name,guid=v.guid,scope=scope,ts=v.ts,
          corrected=part.corrected,hash=part.hash,data=part.data}
      end
    end
    refreshSections()
  end)
end

local function sync()
  local key=current()
  if scope==key then
    if not scope and (not AuctionDBForeverChar.guildPrices or not IsInGuild()) then
      AuctionDBForeverChar.guildCache=nil
      AuctionDBForeverChar.guildPartial,AuctionDBForeverChar.guildSections=nil,nil
    end
    return
  end
  generation=generation+1
  stop("Guild changed or sharing off")
  fullReady,roster,held=nil,nil,nil
  scope,peers,incoming,sending=key,{},nil,nil
  discoveryStart,stats.discovery=GetTime(),nil
  nextRequest=0
  house=key and A:PlayerHouse()
  resetSections()
  if not scope then
    if not AuctionDBForeverChar.guildPrices or not IsInGuild() then AuctionDBForeverChar.guildCache=nil end
    return
  end
  market=A:HouseKey(house)
  migrateCache()
  buildQuick()
  announce(true)
  build()
end

-- Pull consecutive windows. Everyone listening can use the same broadcast.
-- Keep a small bounded window in ChatThrottleLib outside instances so frame ticks don't stall throughput.
local CTL_WINDOW = 3
local function publish(first,last,base,data,requester,s)
  local function active() return published[s.section]==s end
  local width=SECTION_WIDTH
  local job={section=s.section,started=GetTime(),requester=requester,first=first,pos=first,last=last,n=length(data),inflight=0,lastActive=GetTime()}
  sending=job
  local function finish()
    if sending==job and job.pos>job.last and job.inflight==0 then
      -- Keep the display between pulls without blocking the next request.
      lastBatch=job
      sending=nil
    end
  end
  local function pump()
    if sending~=job then return end
    if not active() or not fresh(s.ts) or paused() then
      sending=nil
      return
    end
    local inInst=IsInInstance and IsInInstance()
    local limit=not inInst and CTL_WINDOW or 1
    stats.window=limit
    if GetFramerate then stats.fps=math.floor(GetFramerate()+0.5) end
    if ChatThrottleLib.avail then stats.ctlAvail=math.floor(ChatThrottleLib.avail) end
    while sending==job and job.pos<=job.last and job.inflight<limit do
      if not active() or not fresh(s.ts) or paused() then
        sending=nil
        return
      end
      local i=job.pos
      job.pos=i+1
      job.inflight=job.inflight+1
      s.sent=s.sent or {}
      local key=base..":"..i
      local part=data:sub((i-1)*width+1,i*width)
      send("K",packet(s,base,i,part),function(ok,wait,delay)
        job.inflight=math.max(0,job.inflight-1)
        job.lastActive=GetTime()
        stats.queue=stats.queue+(wait or 0)
        stats.peak=math.max(stats.peak,wait or 0)
        if delay==0.5 then stats.slow=stats.slow+1 end
        if ok then
          stats.txStart=stats.txStart or job.started
          tick("tx")
          stats.sent=stats.sent+#part
          if s.sent[key] then stats.repeated=stats.repeated+1 end
          s.sent[key]=true
        else job.failed=true stats.failed=stats.failed+1 end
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
local helloPending
listen("P",function(sender,payload)
  local key,ask=payload:match("^4,([^,]+),([01])$")
  if key~=market or blocked(sender,rosterGUID(sender)) then return end
  local p=peers[sender] or {ts=0}
  p.expires=GetTime()+LEASE
  peers[sender]=p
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
  local section=tonumber(payload:match("^4,([1-7]),"))
  if not section then return end
  payload=payload:sub(5)
  local name,ts,hash,base,first,last=payload:match("^([^,]+),(%d+),(%d+),(%d+),(%d+),(%d+)$")
  if not name then return end
  first,last,base=tonumber(first),tonumber(last),tonumber(base)
  if blocked(sender,rosterGUID(sender)) then return ignoreD("blocked") end
  if not paused()
      and incoming and incoming.section==section and incoming.ts==tonumber(ts) and sameName(name,incoming.name) and tonumber(hash)==incoming.hash and base==incoming.baseID
      and first==incoming.missing and last>=first and last<=incoming.n then
    incoming.window=last
    nextRequest=GetTime()+4
  end
  if not sameName(name,A.myName) then return end
  if paused() then return ignoreD("paused") end
  local source=published[section]
  if not source or source.section~=section or source.ts~=tonumber(ts) or source.hash~=tonumber(hash) then
    return ignoreD("stale offer")
  end
  if sending then
    if GetTime()-(sending.lastActive or 0)>=30 then
      sending=nil
    else
      return ignoreD("busy sending")
    end
  end
  local data=base==0 and source.data or base==source.base and source.delta
  if not data or first<1 or last<first or last-first>=48 or last>length(data) then return ignoreD("bad range") end
  local now=GetTime()
  local prior=lastRequest[sender]
  if prior and now<prior.untilTime and (now<prior.earliest or
      (prior.section==section and first~=prior.next)) then return ignoreD("cooldown") end
  lastRequest[sender]={section=section,next=last+1,earliest=now+.08,untilTime=now+.75}
  publish(first,last,base,data,sender,source)
end)

listen("V",function(sender,payload)
  local key,ts,list=payload:match("^4,([^,]+),(%d+),(.+)$")
  ts=tonumber(ts)
  if key~=market or not fresh(ts) then return end
  local guid=rosterGUID(sender)
  if blocked(sender,guid) then return end
  local offers=remote[sender] or {}
  remote[sender]=offers
  local first=tonumber(list:match("^([1-7]):"))
  if not first then return end
  if discoveryStart and not stats.discovery then stats.discovery=GetTime()-discoveryStart end
  peers[sender]={guid=guid,ts=math.max(ts,peers[sender] and peers[sender].ts or 0),expires=GetTime()+LEASE}
  for k,v in pairs(offers) do
    if (first>4)==(k>4) and v.ts<ts then offers[k]=nil end
  end
  for part in list:gmatch("[^;]+") do
    local k,hash,n,c,base,dn=part:match("^([1-7]):(%d+):(%d+):([01]):(%d+):(%d+)$")
    k,hash,n,base,dn=tonumber(k),tonumber(hash),tonumber(n),tonumber(base),tonumber(dn)
    if k and (k>4)==(first>4) and n>0 and n<=MAX and dn<=n and hash<=2147483647 and base<=2147483647 then
      local prior=offers[k]
      if prior and prior.ts==ts and prior.hash==hash then
        prior.expires=GetTime()+LEASE
        prior.corrected=tonumber(c)
        prior.base,prior.dn=base,dn
      else
        offers[k]={name=sender,guid=guid,ts=ts,section=k,hash=hash,n=n,corrected=tonumber(c),
          base=base,dn=dn,expires=GetTime()+LEASE}
      end
    end
  end
end)

wanted=function(p)
  if not fresh(p.ts) or p.ts<=localScan() then return false end
  local k=p.section
  if k>4 and (p.ts<=quickTime() or (sections[k-4] and sections[k-4].ts>=p.ts)) then return false end
  local old=sections[k]
  return not old or p.ts>old.ts or (p.ts==old.ts and p.corrected>old.corrected and p.hash~=old.hash)
end
request=function()
  if paused() or (restoringSections or 0)>0 or (incoming and incoming.decoding) then return end
  local now=GetTime()
  if held and (held.untilTime<=now or not wanted(held)) then held=nil end
  local best=wire.choose(remote,incoming,wanted,now)
  if not best then
    if incoming then
      if wanted(incoming) and incoming.got>0 then held=incoming held.untilTime=now+90 end
      stop(wanted(incoming) and "Source unavailable" or "Newer data available")
    end
    return
  end
  local s=incoming
  if not s or s.section~=best.section or s.name~=best.name or s.hash~=best.hash or s.ts~=best.ts then
    if s and s.got>0 and (s.name~=best.name or s.section~=best.section)
       and not (held and held.name==best.name and held.section==best.section) then
      held=s
      held.untilTime=now+90
    end
    stop("Snapshot replaced")
    local base
    local checkpoint=AuctionDBForeverChar.guildPartial
    local resumeFull=checkpoint and checkpoint.name==best.name and checkpoint.ts==best.ts
      and checkpoint.hash==best.hash and checkpoint.section==best.section and checkpoint.baseID==0
    if not resumeFull and not best.full and best.dn>0 and best.base~=0 then
      local own,received=published[best.section],sections[best.section]
      if received and received.hash==best.base then base=received
      elseif own and own.hash==best.base then base=own end
    end
    s={section=best.section,name=best.name,guid=best.guid,ts=best.ts,hash=best.hash,n=base and best.dn or best.n,
       corrected=best.corrected,base=base,baseID=base and base.hash or 0,started=now,
       parts={},got=0,missing=1,attempts=0,bytes=0,gaps=0,maxGap=0,pausedSeconds=0,repeats=0,dupes=0}
    -- Never mix senders or reuse packets from another delta base.
    if held and held.section==s.section and held.name==s.name and held.ts==s.ts and held.hash==s.hash and held.baseID==s.baseID and held.n==s.n then
      s,held=held,nil
      s.attempts=0
    else wire.resume(s,scope) end
    incoming=s
    local delay=.1+math.random()*.25
    nextRequest=now+delay
    C_Timer.After(delay,function() if incoming==s then request() end end)
    return
  end
  if now<nextRequest then return end
  if s.attempts>=3 then
    local alternate=false
    for _,list in pairs(remote) do
      local p=list[s.section]
      if p and p~=best and p.expires>now and wanted(p) and (not p.blocked or p.blocked<=now) then
        alternate=true break
      end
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
  if s.requested and s.missing<=s.requested then stats.retries=stats.retries+1 s.repeats=s.repeats+1 end
  s.window=last
  s.requested=math.max(s.requested or 0,last)
  s.attempts=s.attempts+1
  nextRequest=now+3
  if s.attempts>=2 then announce(false) end
  local prefix="4,"..s.section..","
  send("D",prefix..("%s,%d,%d,%d,%d,%d"):format(s.name,s.ts,s.hash,s.baseID,s.missing,last))
end

listen("K",function(sender,payload)
  local s=incoming
  if paused() or not s or s.decoding or sender~=s.name or not wanted(s) then return end
  local ts,hash,base,i,data=readPacket(s,payload)
  i=tonumber(i)
  if tonumber(ts)~=s.ts or tonumber(hash)~=s.hash or tonumber(base)~=s.baseID or i<1 or i>s.n then return end
  if s.parts[i] then stats.duplicates=stats.duplicates+1 s.dupes=s.dupes+1 return end
  local function reject(reason)
    record(s,reason)
    stats.rejected=stats.rejected+1
    stats.reason=reason
    local peer=(remote[sender] or {})[s.section]
    if peer then
      if s.base then peer.full=true else peer.blocked=GetTime()+15 end
    end
    incoming=nil
  end
  local width=SECTION_WIDTH
  if #data>width or (i<s.n and #data~=width) or data:find("[^%w%./+=]") then reject("Invalid packet") return end
  tick("rx")
  stats.received=stats.received+#data
  s.parts[i]=data
  s.got=s.got+1
  local now=GetTime()
  if s.progress then
    local gap=now-s.progress
    s.maxGap=math.max(s.maxGap,gap)
    if gap>=2 then s.gaps=s.gaps+gap end
  end
  s.firstPacket=s.firstPacket or now
  s.bytes=s.bytes+#data
  s.progress=now
  s.attempts=0
  while s.parts[s.missing] do s.missing=s.missing+1 end
  nextRequest=GetTime()+((i==s.window or i==s.n or s.parts[i+1]) and math.random()*0.4 or 2)
  if s.got~=s.n then
    if i==s.window then
      C_Timer.After(math.max(.1,nextRequest-GetTime()),function() if incoming==s then request() end end)
    end
    return
  end
  s.decoding=GetTime()
  local raw=table.concat(s.parts)
  A:CacheJob(function() return incoming==s end,function()
    return A:DecodeMarket(raw,s.base,s.ts,s.hash)
  end,function(out)
    stats.decode=GetTime()-s.decoding
    if not out then reject("Snapshot validation failed") return end
    incoming=nil
    s.guid=s.guid or rosterGUID(sender)
    if current()~=scope or blocked(sender,s.guid) or not wanted(s) then
      stats.reason="Replaced during validation"
      record(s,stats.reason)
      return
    end
    record(s,"complete",#out.data)
    out.ts,out.corrected,out.name,out.guid=s.ts,s.corrected,s.name,s.guid
    local saved={version=4,scope=scope,ts=s.ts,hash=s.hash,data=out.data,
      corrected=s.corrected,name=sender,guid=s.guid}
    stats.last=("%s  %.1f KiB in %.1fs"):format(s.base and "Delta" or "Full",#raw/1024,GetTime()-s.started)
    AuctionDBForeverChar.guildSections[s.section]=saved
    sections[s.section]=out
    refreshSections()
    request()
  end)
end)

local function upkeep()
  for name,v in pairs(lastRequest) do if v.untilTime<=GetTime() then lastRequest[name]=nil end end
  sync()
  if scope then
    if incoming and paused() then
      stats.paused=stats.paused+1
      incoming.pausedSeconds=incoming.pausedSeconds+1
    end
    for k,v in pairs(sections) do
      if not fresh(v.ts) then
        sections[k],AuctionDBForeverChar.guildSections[k]=nil,nil
        refreshSections()
      end
    end
    for name,p in pairs(peers) do if p.expires<=GetTime() then peers[name]=nil end end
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
A:Listen("BROWSE_PRICES",function(_,h)
  if scope and h==house then buildQuick() end
end)
A:Listen("SCAN_DATA",function(_,e)
  if scope and e.house==A:SavedHouse(house) then
    if incoming and incoming.ts<=e.ts then stop("Personal scan completed") end
    fullReady=nil
    generation=generation+1
    sectionJobs[false]=nil
    local ts=e.ts
    -- Give the commodity pass time to finish before sending a whole snapshot.
    -- Closing the AH or a stalled secondary scan must not prevent sharing.
    local deadline=GetTime()+30
    local function fallback()
      if not scope or localScan()~=ts or fullReady==ts then return end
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

local function shareStatus(anonymous)
  local job=sending or lastBatch
  if not job or (not sending and GetTime()-job.lastActive>=6) then return end
  local action=sending and "Sending" or (job.failed and "Send failed" or "Sent")
  local prefix=anonymous and "" or (job.requester..": ")
  local kind=labels[job.section]
  return prefix..("%s %s %d-%d of %d"):format(action,kind,job.first,job.last,job.n)
end

function A:GuildProgress(anonymous)
  if not scope then return "Inactive" end
  if paused() then return "Paused in raid combat" end
  if incoming then
    if incoming.got==0 then return "Waiting for snapshot ("..incoming.attempts.."/3 requests)" end
    if incoming.decoding then return "Checking prices..." end
    local elapsed=GetTime()-incoming.started
    local rate=incoming.bytes/1024/math.max(.01,elapsed)
    local eta=elapsed>=2 and ("  ~%ds left"):format(math.ceil((incoming.n-incoming.got)*elapsed/math.max(1,incoming.got-(incoming.resumed or 0)))) or ""
    return ("%s %d%%  %d/%d  %.2f KiB/s%s"):format(labels[incoming.section],
      100*incoming.got/incoming.n,incoming.got,incoming.n,rate,eta)
  end
  local sharing=shareStatus(anonymous)
  if sharing then return sharing end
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
  local detail,latest
  for _,v in pairs(sections) do if not latest or v.ts>latest.ts then latest=v end end
  if incoming or shareStatus() or paused() then detail=self:GuildProgress()
  elseif restoringSections>0 then detail="Loading saved prices"
  elseif latest and latest.ts>=localScan() then
    detail=("Guild prices from %s, %s ago"):format(latest.name,self:Age(latest.ts))
  elseif count==0 then detail="No other contributors detected"
  elseif localScan()>0 then detail="Using your own scan"
  else detail="No recent scans available" end
  if not incoming then
    for _,list in pairs(remote) do
      for _,p in pairs(list) do
        if p.blocked and p.blocked>GetTime() and wanted(p) then
          detail="Retrying "..labels[p.section].." in "..math.ceil(p.blocked-GetTime()).."s"
        end
      end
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
  if saved and saved.name and blocked(saved.name,saved.guid) then AuctionDBForeverChar.guildCache=nil end
  remote[name]=nil
  for sender in pairs(remote) do if blocked(sender,rosterGUID(sender)) then remote[sender]=nil end end
  for k,v in pairs(AuctionDBForeverChar.guildSections or {}) do
    if blocked(v.name,v.guid) then
      sections[k],AuctionDBForeverChar.guildSections[k]=nil,nil
      refreshSections()
    end
  end
  AuctionDBForeverChar.guildPartial=nil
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
  for _,v in pairs(sections) do add(v.name,v.ts,false) end
  table.sort(rows,function(a,b) return a.name:lower()<b.name:lower() end)
  return rows
end
