-- Simulate multiple independent clients with real scheduling, message framing
-- and saved history. No live guild traffic.
math.randomseed(41)
local now, clients, timers, sent = 200000, {}, {}, 0
local drop, corrupt, throttle = true, false, true
local function advance(duration)
  local deadline=now+duration
  while true do
    local j
    for i,t in ipairs(timers) do
      if t.at<=deadline and (not j or t.at<timers[j].at) then j=i end
    end
    if not j then now=deadline return end
    local t=table.remove(timers,j)
    now=t.at
    if not t.owner.closed then t.fn() end
  end
end
local function client(name,sv)
  local a={myName=name,events={},listeners={},trusted={},db={},guild="Guild",h={items={},daily={},scans={}}}
  clients[#clients+1]=a
  local function deliver(prefix,text,channel)
    assert(channel=="GUILD" and #text<=255)
    if text:sub(1,1)=="K" and throttle then throttle=false return 1 end
    sent=sent+1
    for _,b in ipairs(clients) do
      if not b.closed and a.guild==b.guild and b~=a then
        local msg=text
        if b.myName=="Alice" and msg:match("^K;") then
          if drop then drop=false msg=nil
          elseif corrupt then msg=msg:gsub(".$","!") end
        end
        if msg then b.events.CHAT_MSG_ADDON(b,prefix,msg,channel,a.myName) end
      end
    end
    return 0
  end
  local env=setmetatable({
    GetTime=function() return now end,GetServerTime=function() return math.floor(now) end,
    IsInGuild=function() return a.guild~=nil end,GetGuildInfo=function() return a.guild end,
    AuctionDBForeverChar=sv or {},Enum={SendAddonMessageResult={Success=0,AddonMessageThrottle=1}},
    C_Timer={After=function(delay,fn) timers[#timers+1]={at=now+math.max(.01,delay),fn=fn,owner=a} end},
    C_ChatInfo={SendAddonMessage=deliver},wipe=function(t) for k in pairs(t) do t[k]=nil end end
  },{__index=_G})
  a.char=env.AuctionDBForeverChar
  a.sv={houses={["rp Alliance"]=a.h}}
  function a:On(k,fn) self.events[k]=fn end
  function a:Listen(k,fn) self.listeners[k]=fn end
  function a:Fire(k,...) if self.listeners[k] then self.listeners[k](self,...) end end
  function a:AddCommand() end
  function a:Debug() end
  function a:Age(t) return tostring(now-t) end
  function a:PlayerHouse() return "Alliance" end
  function a:HouseKey(h) return "rp "..h end
  function a:SavedHouse(h) if h=="Alliance" then return self.h end end
  function a:enable(v)
    self.char.guildPrices=v
    self:Fire("OPTION_CHANGED","guildPrices")
  end
  function a:scan(n,ts)
    self.h.scans={{ts}}
    self.h.items={}
    for i=1,n do self.h.items[i]=table.concat({ts,100+i,200+i,i},",") end
    self:Fire("SCAN_TOTALS",{house=self.h,ts=ts})
  end
  for _,file in ipairs({"History","Comm","Guild"}) do
    setfenv(assert(loadfile("AuctionDB/"..file..".lua")),env)("AuctionDB",a)
  end
  a:Fire("LOGIN")
  return a
end

local a,b,c,d=client("Alice"),client("Bob"),client("Claire"),client("Dan")
local first=199990
b:scan(7800,first)
a:enable(true)
c:enable(true)
b:enable(true)
advance(20)
assert(not a:GuildPrices("Alliance") and not c:GuildPrices("Alliance"))
assert(not drop and not throttle)
advance(260)
assert(a.char.guildCache and c.char.guildCache and not d.char.guildCache)
assert(not a:LastPrice(1,"Alliance") and not a:GuildPrices("Neutral"))
for i=1,7800 do
  local p,browse,guild=a:LatestPrice(i,"Alliance")
  assert(guild and not browse and p[1]==first and p[2]==100+i and p[3]==200+i and p[4]==i)
end
print("7800 items, 2 receivers, one dropped packet, messages",sent,"saved bytes",#a.char.guildCache.data)
assert(sent<900)
a.h.items[1]="200001,5,6,7"
assert(a:LatestPrice(1,"Alliance")[2]==5)
a.h.browsePrices={ts=200002,data="1,3,12"}
assert(a:LatestPrice(1,"Alliance")[2]==3)
a.closed=true
a=client("Alice",a.char)
advance(7)
assert(a:GuildPrices("Alliance")[7800])
corrupt=true
b:scan(20,200280)
advance(15)
assert(a:LatestPrice(1,"Alliance")[1]==first and c:LatestPrice(1,"Alliance")[1]==200280)
corrupt=false
advance(100)
assert(a:LatestPrice(1,"Alliance")[1]==200280 and not a:LatestPrice(7800,"Alliance"))
a:enable(false)
assert(not a.char.guildCache and not a:GuildPrices("Alliance"))
c.guild=nil
c.events.PLAYER_GUILD_UPDATE()
assert(c:GuildStatus()=="Waiting for guild" and not c.char.guildCache)
c.guild="Other"
c.events.PLAYER_GUILD_UPDATE()
assert(not c:GuildPrices("Alliance"))
print("guild cache checks passed")
-- A secondary pass should finish before the next snapshot is offered.
a:enable(true)
advance(30)
assert(a:LatestPrice(1,"Alliance")[1]==200280)
local stamp=math.floor(now)
b.h.scans={{stamp}}
b.h.items={[1]=stamp..",9,10,11"}
b.scanState="totals"
local e={house=b.h,ts=stamp}
b:Fire("SCAN_DATA",e)
advance(25)
assert(a:LatestPrice(1,"Alliance")[1]==200280)
b.h.items[1]=stamp..",9,10,999"
b.scanState=nil
b:Fire("SCAN_TOTALS",e)
advance(12)
assert(a:LatestPrice(1,"Alliance")[4]==999)
local expired=a.char.guildCache
assert(expired and expired.ts==stamp)
a:enable(false)
b:enable(false)
now=now+86401
local late=client("Late",{guildPrices=true,guildCache=expired})
late:enable(true)
assert(not late.char.guildCache and not late:GuildPrices("Alliance"))
print("secondary scan and expiration checks passed")
