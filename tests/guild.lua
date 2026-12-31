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
    C_Item={GetItemInfoInstant=function(id) return id,nil,nil,nil,nil,7 end},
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
  a.version="rc12"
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
  for _,file in ipairs({"History","Comm","CacheCodec","GuildSync","GuildSections","GuildStats","Guild","Bug"}) do
    setfenv(assert(loadfile("AHDBReforged/"..file..".lua")),env)("AHDBReforged",a)
  end
  a:Fire("LOGIN")
  return a
end

local function part(c) return (c.char.guildSections or {})[1] end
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
local seenBatch,seenGap=false,false
for i=1,1040 do
  advance(.25)
  local _,detail=b:GuildStatus()
  if detail:find(": Sending Trade goods") and not seenBatch then
    seenBatch=true
    assert(not b:Diagnostics():find(detail:match("^([^:]+):"),1,true))
  end
  if detail:find(": Sent Trade goods") then seenGap=true end
end
assert(seenBatch and seenGap and b:GuildProgress()=="Idle")
assert(b.guildStats.tx>0)
assert(part(a) and part(c) and not part(d))
assert(not a:LastPrice(1,"Alliance") and not a:GuildPrices("Neutral"))
for i=1,7800 do
  local p,browse,guild=a:LatestPrice(i,"Alliance")
  assert(guild and not browse and p[1]==first and p[2]==100+i and p[3]==200+i and p[4]==i)
end
print("7800 items, 2 receivers, one dropped packet, messages",sent,"saved bytes",#part(a).data)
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
assert(not part(a) and not a:GuildPrices("Alliance"))
c.guild=nil
c.events.PLAYER_GUILD_UPDATE()
assert(c:GuildStatus()=="Waiting for guild" and not part(c))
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
local expired=part(a)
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
assert(part(y) and part(y).name=="Seller")
assert(not y:MarketFresh("Alliance") and not y:MarketFresh("Neutral"))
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
assert(part(y).ts==t)
y.combat=false
y.raid=true
advance(10)
assert(y.guildStats.last:match("^Delta"),y.guildStats.last)
assert(y.char.guildTransfers[1].text:find("Delta Trade goods complete") and y.char.guildTransfers[1].text:find("saved"))
assert(y:Diagnostics():find("First guild offer") and x:Diagnostics():find("Upload"))
y.raid=false
assert(y:LatestPrice(123,"Alliance")[2]==7 and y:LatestPrice(123,"Alliance")[4]==42)
assert(not y:LatestPrice(1500,"Alliance") and y:LatestPrice(1600,"Alliance")[3]==55)
assert(y:LatestPrice(100,"Alliance")[1]==nextTS)
y:untrustCmd("sELLeR")
assert(not y:MarketFresh("Alliance") and not part(y))
advance(85)
assert(not part(y))
x.latency=.75
y:unblockCmd("Seller")
advance(125)
assert(x.guildStats.peak>=.75 and x.guildStats.queue>10)
assert(x:Diagnostics():find("0.75s peak",1,true))
assert(not y:Diagnostics():find("Seller"))
assert(part(y) and y.guildStats.last:match("^Full"))
advance(600)
assert(not y:MarketFresh("Alliance"))
print("delta, block, throttle adapter, combat, raid and freshness checks passed")
now=now+86401
local late=client("Late",{guildPrices=true,guildCache=expired})
late:enable(true)
assert(not part(late) and not late:GuildPrices("Alliance"))
print("secondary scan and expiration checks passed")

local function member(name,group)
  local v=client(name)
  v.guild=group
  v.house="Alliance"
  v:enable(true)
  return v
end
local old,new,receiver=member("Old","Failover"),member("New","Failover"),member("Reader","Failover")
old:scan(100,math.floor(now)-80)
new:scan(7800,math.floor(now)-10)
advance(7)
assert(receiver.guildStats.rx>0 and not part(receiver))
new.closed=true
advance(21)
assert(part(receiver) and part(receiver).name=="Old")
print("section failover passed")

-- A newer announcement must not discard a healthy final window.
local main,later,viewer=member("Main","Finish"),member("Later","Finish"),member("Viewer","Finish")
local stamp=math.floor(now)
main:scan(7800,stamp)
for i=1,80 do
  advance(1)
  if viewer.guildStats.rx>=125 then break end
end
assert(viewer.guildStats.rx>=125 and not part(viewer))
later:scan(100,math.floor(now))
local sawFirst=false
for i=1,50 do
  advance(.5)
  if part(viewer) and part(viewer).name=="Main" then sawFirst=true end
end
assert(sawFirst and part(viewer).name=="Later")
-- A stalled commodity pass publishes a first version, then corrects it.
local pub,sub=member("Pub","Totals"),member("Sub","Totals")
local t=math.floor(now)
pub.h.scans={{t}}
pub.h.items={}
for i=1,400 do pub.h.items[i]=t..",100,150,20" end
pub.scanState="totals"
pub:Fire("SCAN_DATA",{house=pub.h,ts=t})
advance(25)
assert(not part(sub))
advance(15)
assert(sub:LatestPrice(1,"Alliance")[4]==20)
pub.h.items[1]=t..",100,150,45"
pub:Fire("SCAN_TOTALS",{house=pub.h,ts=t})
advance(12)
assert(sub:LatestPrice(1,"Alliance")[4]==45 and sub.guildStats.last:find("^Delta"))
print("late replacement and delayed commodity update passed")
-- Resume the same snapshot after a short outage, with no second full send.
local source,sink=member("Source","Resume"),member("Sink","Resume")
source:scan(7800,math.floor(now))
advance(8)
assert(sink.guildStats.rx>0 and not part(sink))
source.raid,source.combat=true,true
advance(16)
assert(sink.guildStats.stopped>0)
source.raid,source.combat=false,false
advance(110)
assert(part(sink) and source.guildStats.repeated==0)
print("partial transfer resumed without duplicate packets")

sink.events.PLAYER_LOGOUT(sink)
local saved=sink.char.lastGuildDiagnostics
assert(saved.text:find(sink.guildStats.last,1,true))
local reloaded=client("Reloaded",sink.char)
function reloaded:ShowBug(_,text) self.report=text end
reloaded:diagnosticsCmd("last")
assert(reloaded.report:find(saved.text,1,true) and reloaded.guildStats.rx==0)
reloaded.events.PLAYER_LOGOUT(reloaded)
assert(reloaded.char.lastGuildDiagnostics==saved)
print("guild diagnostics survived reload and idle logout")

local writer,reader=member("Publisher","Diagnostics"),member("Subscriber","Diagnostics")
writer:scan(7800,math.floor(now)-2)
advance(8)
assert(reader:GuildProgress():find("KiB/s") and reader:Diagnostics():find("left"))
reader.char.guildTransfers={}
for i=1,5 do reader.char.guildTransfers[i]={ts=math.floor(now)-i,text="old"..i} end
reader.events.PLAYER_LOGOUT(reader)
local report=reader.char.lastGuildDiagnostics.text
assert(#reader.char.guildTransfers==5 and not report:find("old5") and report:find("old4"))
assert(report:find("reload/logout") and report:find("first packet wait") and report:find("validation"))
assert(not report:find("Publisher") and not report:find("Subscriber"))
print("transfer timings, delta savings, history cap and interrupted logout passed")

-- Updated clients advertise independent sections and require protocol 4.
local function progressive(name,sv)
  local v=client(name,sv)
  v.guild="Progressive"
  v.env.C_Item={GetItemInfoInstant=function(id)
    return id,nil,nil,nil,nil,id<=400 and 7 or id<=1200 and 0 or id<=2000 and 9 or 4
  end}
  v:enable(true)
  return v
end
local publisher=progressive("Publisher")
local reader=progressive("Reader")
local start=math.floor(now)
publisher:scan(7600,start)
for i=1,400 do
  advance(.25)
  if reader.char.guildSections[1] then break end
end
assert(reader.char.guildSections[1] and not reader.char.guildSections[4])
assert(reader:GuildPrices("Alliance")[1][2]==101)
for i=1,600 do
  advance(.25)
  if reader:GuildProgress():find("Equipment") and reader.guildStats.rx>80 then break end
end
assert(reader:GuildProgress():find("Equipment"),reader:GuildProgress())
reader.events.PLAYER_LOGOUT(reader)
reader.closed=true
local checkpoint=assert(reader.char.guildPartial)
assert(checkpoint.section==4 and checkpoint.parts[1])
local resumed=progressive("Reader",reader.char)
resumed.env.GetNumGuildMembers=function() return 1 end
resumed.env.GetGuildRosterInfo=function() return "Publisher",nil,nil,nil,nil,nil,nil,nil,nil,nil,nil,nil,nil,nil,nil,nil,"Player-123" end
resumed.events.GUILD_ROSTER_UPDATE()
advance(160)
assert(resumed.char.guildSections[4] and resumed.char.guildSections[4].guid=="Player-123" and not resumed.char.guildPartial)
assert(resumed:GuildPrices("Alliance")[7600][3]==7800)
assert(resumed:Diagnostics():find("resumed %d+ packets"))
assert(resumed:MarketFresh("Alliance") and not resumed.char.guildCache)
local function quick(price)
  publisher.h.browsePrices={ts=math.floor(now),data="1,"..price..",10 620,120,22 1500,900,2"}
  publisher:Fire("BROWSE_PRICES","Alliance")
end
quick(350)
advance(30)
local p,_,guild=resumed:LatestPrice(1,"Alliance")
assert(guild and p[2]==350 and p[3]==0 and p[4]==10)
assert(resumed:LatestPrice(620,"Alliance")[2]==120)
assert(resumed:LatestPrice(1500,"Alliance")[2]==900)
assert(resumed:LatestPrice(7600,"Alliance")[3]==7800)
quick(360)
advance(30)
assert(resumed:LatestPrice(1,"Alliance")[2]==360)
assert(publisher.guildStats.ignoreReason~="cooldown")
resumed:BlockGuild("Publisher")
assert(not resumed:GuildPrices("Alliance") and not next(resumed.char.guildSections))
print("progressive prices, reload resume, quick refresh and blocking passed")

local qp=progressive("QuickOnly")
qp.guild="NoFull"
qp.events.PLAYER_GUILD_UPDATE(qp)
local qr=progressive("QuickReader")
qr.guild="NoFull"
qr.events.PLAYER_GUILD_UPDATE(qr)
local function quickBatch(price)
  local parts={}
  for i=1,400 do parts[i]=("%d,%d,5"):format(i,i==1 and price or 100+i) end
  qp.h.browsePrices={ts=math.floor(now),data=table.concat(parts," ")}
  qp:Fire("BROWSE_PRICES","Alliance")
  advance(20)
end
quickBatch(100)
assert(qr:LatestPrice(1,"Alliance")[2]==100)
local before=qr.guildStats.rx
quickBatch(350)
assert(qr:LatestPrice(1,"Alliance")[2]==350 and qr.guildStats.last:find("^Delta"))
assert(qr.guildStats.rx-before<before)
print("Quick Scan only: first",before,"packets, second",qr.guildStats.rx-before)
qr:enable(false)
assert(not qr:GuildPrices("Alliance") and not next(qr.char.guildSections or {}))
-- Migrate a valid RC11 full cache once, without publishing it as our scan.
local migration=client("Migrating")
migration.guild="Migration"
local stamp=math.floor(now)
local encoded
migration:CacheJob(function() return true end,function()
  return migration:EncodeMarket({[929]={stamp,100,150,5}})
end,function(out) encoded=out end)
advance(1)
migration.char.guildCache={scope="Migration:rp Alliance",version=3,ts=stamp,
  name="Original",corrected=1,hash=encoded.hash,data=encoded.data}
migration:enable(true)
advance(4)
assert(not migration.char.guildCache and part(migration).version==4)
assert(migration:LatestPrice(929,"Alliance")[2]==100 and not migration:LastPrice(929,"Alliance"))
assert(migration.guildStats.tx==0)
local before=migration:GuildStatus()
migration.events.CHAT_MSG_ADDON(migration,"AHDB","P;0;1/1;3,rp Alliance,0,0,0,0,0,0,0","GUILD","RC11")
assert(migration:GuildStatus()==before)
local wire=migration.GuildSync
assert(not wire.readPacket({section=1},string.rep("!",21)))
local cp={name="Original",guid="A",scope="Migration:rp Alliance",ts=stamp,n=2,section=1,baseID=0,hash=1,parts={string.rep("a",210)}}
migration.char.guildPartial=cp
local target={name=cp.name,ts=cp.ts,guid="B",n=2,section=1,baseID=0,hash=1,parts={},got=0,missing=1}
wire.resume(target,cp.scope)
assert(target.got==0)
target.guid=nil
wire.resume(target,cp.scope)
assert(target.got==1 and target.guid=="A")
print("RC11 cache migration, protocol isolation and GUID checks passed")
