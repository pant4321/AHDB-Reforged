-- Simulate multiple independent clients with real scheduling, message framing
-- and saved history. No live guild traffic.
math.randomseed(41)
local now, clients, timers, sent = 200000, {}, {}, 0
local duplicate=true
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
        if b.ignoreHello and text:match("^P;") then msg=nil end
        if msg and b.myName=="Alice" and msg:match("^K;") then
          if drop then drop=false msg=nil
          elseif corrupt then msg=msg:gsub(".$","!") end
        end
        if msg then
          b.events.CHAT_MSG_ADDON(b,prefix,msg,channel,a.myName)
          if duplicate and b.myName=="Claire" and msg:match("^K;") then
            duplicate=false
            b.events.CHAT_MSG_ADDON(b,prefix,msg,channel,a.myName)
          end
        end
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
  env.ChatThrottleLib={version=32,SendAddonMessage=function(_,priority,prefix,msg,ch,to,queue,cb)
    assert(priority==(msg:match("^K;") and "BULK" or "NORMAL"))
    local function attempt()
      if deliver(prefix,msg,ch)==1 then env.C_Timer.After(1,attempt) else cb(nil,true) end
    end
    env.C_Timer.After(.25,attempt)
  end}
  a.env=env
  env.InCombatLockdown=function() return a.combat end
  env.IsInRaid=function() return a.raid end
  a.char=env.AuctionDBForeverChar
  a.sv={houses={["rp Alliance"]=a.h}}
  function a:On(k,fn) self.events[k]=fn end
  function a:Listen(k,fn) self.listeners[k]=fn end
  function a:Fire(k,...) if self.listeners[k] then self.listeners[k](self,...) end end
  function a:AddCommand(k,fn) self[k..'Cmd']=fn end
  function a:Debug() end
  function a:Print() end
  a.version="rc6"
  a.db.logLevel="normal"
  function a:StorageSummary() return "Test" end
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
  for _,file in ipairs({"History","Comm","CacheCodec","Guild","Bug"}) do
    setfenv(assert(loadfile("AuctionDB/"..file..".lua")),env)("AuctionDB",a)
  end
  a:Fire("LOGIN")
  return a
end

local a,b,c,d=client("Alice"),client("Bob"),client("Claire"),client("Dan")
b.ignoreHello=true -- neither requester ever appears in the publisher peer table
local first=199990
b:scan(7800,first)
a:enable(true)
c:enable(true)
b:enable(true)
advance(20)
assert(not a:GuildPrices("Alliance") and not c:GuildPrices("Alliance"))
assert(not drop and not throttle)
advance(260)
assert(b.guildStats.tx>0)
assert(a.char.guildCache and c.char.guildCache and not d.char.guildCache)
assert(not a:LastPrice(1,"Alliance") and not a:GuildPrices("Neutral"))
for i=1,7800 do
  local p,browse,guild=a:LatestPrice(i,"Alliance")
  assert(guild and not browse and p[1]==first and p[2]==100+i and p[3]==200+i and p[4]==i)
end
print("7800 items, 2 receivers, one dropped packet, messages",sent,"saved bytes",#a.char.guildCache.data)
assert(sent<900)
assert(b.guildStats.repeated==1)
assert(a.guildStats.retries>=1)
assert(c.guildStats.duplicates>=1)
assert(not a:Diagnostics():find("Bob"))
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
assert(a.guildStats.rejected>0)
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
-- Exercise the asynchronous ChatThrottleLib path, preserving one outstanding send.
local x,y=client("Seller"),client("Buyer")
for _,v in ipairs({x,y}) do
  v.guild="Guild2"
  v.env.ChatThrottleLib={version=32,SendAddonMessage=function(_,priority,prefix,msg,ch,target,queue,cb)
    assert(priority==(msg:match("^K;") and "BULK" or "NORMAL") and ch=="GUILD")
    v.env.C_Timer.After(v.latency or .02,function() cb(nil,v.env.C_ChatInfo.SendAddonMessage(prefix,msg,ch)==0) end)
  end}
end
local t=math.floor(now)
x:scan(1500,t)
x:enable(true)
y:enable(true)
advance(25)
assert(y.char.guildCache and y.char.guildCache.name=="Seller")
assert(y:MarketFresh("Alliance") and not y:MarketFresh("Neutral"))
y.db.freshMinutes=0
assert(not y:MarketFresh("Alliance"))
y.db.freshMinutes=10
local nextTS=math.floor(now)
x.h.scans={{nextTS}}
for i=1,1499 do x.h.items[i]=x.h.items[i]:gsub("^%d+",tostring(nextTS)) end
x.h.items[1500]=nil
x.h.items[123]=nextTS..",7,900,42"
x.h.items[1600]=nextTS..",55,55,1"
y.combat=true
y.raid=true
x:Fire("SCAN_DATA",{house=x.h,ts=nextTS})
x:Fire("SCAN_TOTALS",{house=x.h,ts=nextTS})
advance(15)
assert(y.char.guildCache.ts==t)
y.combat=false
y.raid=true
advance(10)
assert(y.guildStats.last:match("^Delta"),y.guildStats.last)
y.raid=false
assert(y:LatestPrice(123,"Alliance")[2]==7 and y:LatestPrice(123,"Alliance")[4]==42)
assert(not y:LatestPrice(1500,"Alliance") and y:LatestPrice(1600,"Alliance")[3]==55)
assert(y:LatestPrice(100,"Alliance")[1]==nextTS)
y:untrustCmd("sELLeR")
assert(not y:MarketFresh("Alliance") and not y.char.guildCache)
advance(85)
assert(not y.char.guildCache)
x.latency=.75
y:unblockCmd("Seller")
advance(125)
assert(x.guildStats.peak>=.75 and x.guildStats.queue>10)
assert(x:Diagnostics():find("0.75s peak",1,true))
assert(not y:Diagnostics():find("Seller"))
assert(y.char.guildCache and y.guildStats.last:match("^Full"))
advance(600)
assert(not y:MarketFresh("Alliance"))
print("delta, block, throttle adapter, combat, raid and freshness checks passed")
now=now+86401
local late=client("Late",{guildPrices=true,guildCache=expired})
late:enable(true)
assert(not late.char.guildCache and not late:GuildPrices("Alliance"))
print("secondary scan and expiration checks passed")

-- Two AH opens in the same frame should elect a single scanner.
local function member(name,group)
  local v=client(name)
  v.guild=group
  v.house="Alliance"
  v.db.autoScan=true
  v.ahOpen=true
  v:enable(true)
  function v:attempt()
    self:CoordinateScan(self.house,function()
      self.started=(self.started or 0)+1
      self:GuildScanSignal("S",self.house)
    end)
  end
  return v
end
local one,two=member("Alan","Coordination"),member("Bea","Coordination")
one:attempt()
two:attempt()
advance(4)
assert(one.started==1 and not two.started)
one:scan(100,math.floor(now))
advance(18)
assert(two:MarketFresh("Alliance") and not two.started)
local roster=two:GuildContributors()
assert(#roster==1 and roster[1].name=="Alan")
local three,four=member("Cat","Recovery"),member("Don","Recovery")
three:attempt()
four:attempt()
advance(4)
assert(three.started and not four.started)
three:GuildScanSignal("F","Alliance")
advance(4)
assert(four.started==1)
local quit=member("Ellie","TestClose")
quit:attempt()
quit:Fire("AH_CLOSED")
advance(4)
assert(not quit.started)
local old,new,receiver=member("Old","Failover"),member("New","Failover"),member("Reader","Failover")
old:scan(100,math.floor(now)-80)
new:scan(7800,math.floor(now)-10)
advance(7)
assert(receiver.guildStats.rx>0 and not receiver.char.guildCache)
new.closed=true
advance(21)
assert(receiver.char.guildCache and receiver.char.guildCache.name=="Old")
print("election, cancellation, failover and contributors passed")

-- A newer announcement must not discard a healthy final window.
local main,later,viewer=member("Main","Finish"),member("Later","Finish"),member("Viewer","Finish")
local stamp=math.floor(now)
main:scan(7800,stamp)
for i=1,80 do
  advance(1)
  if viewer.guildStats.rx>=140 then break end
end
assert(viewer.guildStats.rx>=140 and not viewer.char.guildCache)
later:scan(100,math.floor(now))
local sawFirst=false
for i=1,50 do
  advance(.5)
  if viewer.char.guildCache and viewer.char.guildCache.name=="Main" then sawFirst=true end
end
assert(sawFirst and viewer.char.guildCache.name=="Later")
-- A stalled commodity pass publishes a first version, then corrects it.
local pub,sub=member("Pub","Totals"),member("Sub","Totals")
local t=math.floor(now)
pub.h.scans={{t}}
pub.h.items={[1]=t..",100,150,20"}
pub.scanState="totals"
pub:Fire("SCAN_DATA",{house=pub.h,ts=t})
advance(25)
assert(not sub.char.guildCache)
advance(15)
assert(sub:LatestPrice(1,"Alliance")[4]==20)
pub.h.items[1]=t..",100,150,45"
pub:Fire("SCAN_TOTALS",{house=pub.h,ts=t})
advance(12)
assert(sub:LatestPrice(1,"Alliance")[4]==45)
print("late replacement and delayed commodity update passed")
-- Resume the same snapshot after a short outage, with no second full send.
local source,sink=member("Source","Resume"),member("Sink","Resume")
source:scan(7800,math.floor(now))
advance(8)
assert(sink.guildStats.rx>0 and not sink.char.guildCache)
source.raid,source.combat=true,true
advance(16)
assert(sink.guildStats.stopped>0)
source.raid,source.combat=false,false
advance(110)
assert(sink.char.guildCache and source.guildStats.repeated==0)
print("partial transfer resumed without duplicate packets")
