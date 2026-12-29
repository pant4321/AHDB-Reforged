-- Protocol 2. Only a local full scan can be published. Received snapshots
-- stay in the character file and are never relayed or merged into history.
local _, A = ...
local AGE, LEASE, WIDTH, MAX = 86400, 180, 196, 2048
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

-- Independent packets contain whole base-36 rows. Checksum covers the exact
-- packet order and separators. Never decompress arbitrary addon messages.
local function checksum(sum,text)
  for i=1,#text do sum=(sum*31+text:byte(i))%2147483647 end
  return sum
end
local function packet(s,text)
  if #text<1 or #text>WIDTH or text:find("[^a-z0-9,.]") then return false end
  for row in (text.."."):gmatch("(.-)%.") do
    local id,lo,med,qty=row:match("^(%w+),(%w+),(%w+),(%w+)$")
    if not id or #row>35 then return false end
    id,lo,med,qty=tonumber(id,36),tonumber(lo,36),tonumber(med,36),tonumber(qty,36)
    if id<1 or id>9999999 or s.rows[id] or lo<1 or med<lo or med>1000000000000
       or qty<1 or qty>1000000000 then return false end
    s.rows[id]={s.ts,lo,med,qty}
    s.count=s.count+1
  end
  return true
end
local function change(snapshot)
  cached=snapshot
  A:Fire("GUILD_CACHE")
end
local function restore()
  local sv=AuctionDBForeverChar.guildCache
  if not sv then return end
  if type(sv)~="table" or sv.scope~=scope or type(sv.ts)~="number" or not fresh(sv.ts)
     or type(sv.data)~="string" or #sv.data>MAX*(WIDTH+1) or (sv.corrected~=0 and sv.corrected~=1) then
    AuctionDBForeverChar.guildCache=nil
    return
  end
  local s={ts=sv.ts,rows={},count=0,hash=sv.hash,corrected=sv.corrected}
  local pos,sum=1,0
  local function step()
    if not scope or sv~=AuctionDBForeverChar.guildCache or sv.scope~=scope then return end
    for _=1,12 do
      if pos>#sv.data then
        if sum==sv.hash and s.count>0 then change(s) else AuctionDBForeverChar.guildCache=nil end
        return
      end
      local stop=sv.data:find("|",pos,true)
      if not stop or not packet(s,sv.data:sub(pos,stop-1)) then AuctionDBForeverChar.guildCache=nil return end
      sum=checksum(sum,sv.data:sub(pos,stop))
      pos=stop+1
    end
    C_Timer.After(0,step)
  end
  step()
end

local function send(kind,data,done)
  if scope and current()==scope and #data<=230 then
    A:SendGroup("GUILD",kind,data,"guild cache "..kind,scope,done)
  end
end
announce=function(ask)
  if not scope then return end
  local s=offer
  nextHello=GetTime()+70
  send("P",("2,%s,%d,%d,%d,%d,%d"):format(market,s and s.ts or 0,s and s.hash or 0,
    s and #s.parts or 0,s and s.corrected or 0,ask and 1 or 0))
end

-- Yield between batches so neither encoding nor loading holds up the AH.
build=function(corrected)
  generation=generation+1
  local gen=generation
  local ts=localScan()
  if ts==0 then return end
  local h=A:SavedHouse(house)
  local ids={}
  for id in pairs(h.items) do if type(id)=="number" then ids[#ids+1]=id end end
  table.sort(ids)
  local s={ts=ts,hash=0,parts={},corrected=corrected or 0}
  local pos,buf=1,""
  local function flush()
    s.parts[#s.parts+1]=buf
    s.hash=checksum(s.hash,buf.."|")
    buf=""
  end
  local function step()
    if generation~=gen or not scope or ts~=localScan() then return end
    for i=pos,math.min(pos+199,#ids) do
      local id=ids[i]
      local p=A:LastPrice(id,house)
      if p and p[1]==ts and p[2]>0 and p[3]>=p[2] and p[4]>0 then
        local row=table.concat({A.B36(id),A.B36(p[2]),A.B36(p[3]),A.B36(p[4])},",")
        if #buf+#row+1>WIDTH then flush() end
        buf=buf=="" and row or buf.."."..row
      end
    end
    pos=pos+200
    if pos<=#ids then C_Timer.After(0,step) return end
    if buf~="" then flush() end
    if #s.parts<1 or #s.parts>MAX then return end
    if offer and offer.ts==s.ts and offer.hash==s.hash then return end
    offer=s
    sending=nil
    announce(false)
  end
  step()
end

local function sync()
  local key=current()
  if scope==key then return end
  generation=generation+1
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
-- Only one bulk packet is queued at a time alongside ordinary addon traffic.
local function publish(first,last)
  local s=offer
  local job={pos=first,last=last}
  sending=job
  local function pump()
    if sending~=job or s~=offer or not fresh(s.ts) or job.pos>job.last then
      if sending==job then sending=nil end
      return
    end
    local i=job.pos
    job.pos=i+1
    send("K",("%d,%d,%d,%s"):format(s.ts,s.hash,i,s.parts[i]),pump)
  end
  pump()
end
local function listen(kind,fn)
  A:OnGroupMessage(kind,function(_,sender,channel,payload)
    if channel=="GUILD" and scope and scope==current() and sender~=A.myName and #payload<=230 then
      fn(sender,payload)
    end
  end)
end
local helloPending
listen("P",function(sender,payload)
  local key,ts,hash,n,corrected,ask=payload:match("^2,([^,]+),(%d+),(%d+),(%d+),([01]),([01])$")
  if key~=market then return end
  ts,hash,n,corrected=tonumber(ts),tonumber(hash),tonumber(n),tonumber(corrected)
  if hash>2147483646 or n>MAX or (ts~=0 and (not fresh(ts) or n<1)) then return end
  local prior=peers[sender]
  peers[sender]={name=sender,ts=ts,hash=hash,n=n,corrected=corrected,expires=GetTime()+LEASE,
    blocked=prior and prior.hash==hash and prior.blocked or nil}
  if ask=="1" and not helloPending then
    helloPending=true
    C_Timer.After(math.max(0,nextHello-58-GetTime())+math.random()*3,function()
      helloPending=nil
      announce(false)
    end)
  end
end)

listen("D",function(sender,payload)
  local name,ts,hash,first,last=payload:match("^([^,]+),(%d+),(%d+),(%d+),(%d+)$")
  if not name or not peers[sender] or peers[sender].expires<=GetTime() then return end
  first,last=tonumber(first),tonumber(last)
  if incoming and name==incoming.name and tonumber(hash)==incoming.hash and first==incoming.missing and last>=first and last<=incoming.n then
    nextRequest=GetTime()+4
  end
  if name~=A.myName or not offer or sending or tonumber(ts)~=offer.ts or tonumber(hash)~=offer.hash
     or first<1 or last<first or last-first>=48 or last>#offer.parts then return end
  publish(first,last)
end)

local function wanted(p)
  if not fresh(p.ts) or p.ts<=localScan() then return false end
  return not cached or p.ts>cached.ts or (p.ts==cached.ts and p.corrected>cached.corrected and p.hash~=cached.hash)
end
request=function()
  local now=GetTime()
  local best
  for name,p in pairs(peers) do
    if p.expires<=now then peers[name]=nil
    elseif wanted(p) and (not p.blocked or p.blocked<now) and
      (not best or p.ts>best.ts or (p.ts==best.ts and (p.corrected>best.corrected or
        (p.corrected==best.corrected and p.name<best.name)))) then best=p end
  end
  if not best then incoming=nil return end
  local s=incoming
  if not s or s.name~=best.name or s.hash~=best.hash or s.ts~=best.ts or s.n~=best.n then
    s={name=best.name,ts=best.ts,hash=best.hash,n=best.n,corrected=best.corrected,
       rows={},parts={},count=0,got=0,missing=1,attempts=0,sum=0}
    incoming=s
    nextRequest=now+math.random()*2
    return
  end
  if now<nextRequest then return end
  if s.attempts>=4 then best.blocked=now+60 incoming=nil return end
  local last=math.min(s.n,s.missing+47)
  while last>s.missing and s.parts[last] do last=last-1 end
  s.attempts=s.attempts+1
  nextRequest=now+6
  send("D",("%s,%d,%d,%d,%d"):format(s.name,s.ts,s.hash,s.missing,last))
end

listen("K",function(sender,payload)
  local s=incoming
  if not s or sender~=s.name or not wanted(s) then return end
  local ts,hash,i,data=payload:match("^(%d+),(%d+),(%d+),(.+)$")
  i=tonumber(i)
  if tonumber(ts)~=s.ts or tonumber(hash)~=s.hash or i<1 or i>s.n or s.parts[i] then return end
  local function reject()
    if peers[sender] then peers[sender].blocked=GetTime()+60 end
    incoming=nil
  end
  if not packet(s,data) then reject() return end
  s.parts[i]=data.."|"
  s.got=s.got+1
  s.attempts=0
  while s.parts[s.missing] do
    s.sum=checksum(s.sum,s.parts[s.missing])
    s.missing=s.missing+1
  end
  nextRequest=GetTime()+((i%48==0 or i==s.n) and math.random() or 3)
  if s.got~=s.n then return end
  if s.sum~=s.hash then reject() return end
  local raw=table.concat(s.parts)
  AuctionDBForeverChar.guildCache={scope=scope,ts=s.ts,hash=s.hash,data=raw,corrected=s.corrected}
  incoming=nil
  s.parts=nil
  change(s)
end)

local function upkeep()
  sync()
  if scope then
    if cached and not fresh(cached.ts) then AuctionDBForeverChar.guildCache=nil change(nil) end
    if offer and not fresh(offer.ts) then offer,sending=nil,nil end
    if GetTime()>=nextHello then announce(false) end
    request()
  end
  C_Timer.After(scope and 1 or 15,upkeep)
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
    offer,sending,incoming=nil,nil,nil
    local ts=e.ts
    -- Give the commodity pass time to finish before sending a whole snapshot.
    -- Closing the AH or a stalled secondary scan must not prevent sharing.
    local deadline=GetTime()+180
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

function A:GuildStatus()
  if not AuctionDBForeverChar.guildPrices then return "Disabled" end
  if not IsInGuild() then return "Waiting for guild" end
  if not scope or scope~=current() then return "Looking for guildmates..." end
  local count=0
  for _,p in pairs(peers) do if p.expires>GetTime() then count=count+1 end end
  local status=("%d guildmate%s sharing"):format(count,count==1 and "" or "s")
  local detail=cached and ("%d items, %s ago"):format(cached.count,self:Age(cached.ts)) or "No guild prices saved"
  if incoming then detail=("Receiving prices  %d%%"):format(100*incoming.got/incoming.n)
  elseif sending then detail=("Sharing prices  %d%%"):format(100*(sending.pos-1)/#offer.parts) end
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
