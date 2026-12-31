local noop=function() end
local a={db={},sv={},cmd={},hooks={},events={}}
function a:AddCommand(k,f) self.cmd[k]=f end
function a:Listen(k,f)
  self.hooks[k]=self.hooks[k] or {}
  table.insert(self.hooks[k],f)
end
function a:Fire(k,...) for _,f in ipairs(self.hooks[k] or {}) do f(self,...) end end
function a:On(k,f) self.events[k]=f end
function a:HouseKey(h) return h end
function a:Debug() end
local now,timers=2000,{}
GetTime=function() return now end
GetServerTime=GetTime
C_Timer={After=function(d,f) timers[#timers+1]={d,f} end}
C_AuctionHouse={}
C_CVar={GetCVar=function() return "0" end}
local sell={visible=false}
function sell:IsVisible() return self.visible end
function sell:HookScript(k,f) self[k]=f end
AuctionHouseFrame={ItemSellFrame=sell}
for _,file in ipairs({"Scan","Browse","ScanUI"}) do
  assert(loadfile("AHDBReforged/"..file..".lua"))("AHDBReforged",a)
end
a:Fire("LOGIN")
a.ahOpen,a.house,a.scanButton=true,"Alliance",true
a:Fire("AH_SHOW")
assert(a:ScanButtonState()=="Scan")
a:BrowseTotals({ts=1999})
assert(a:ScanButtonState()=="Totals" and a:ScanProgress():find("Pages 0"))
sell.visible=true
sell.OnShow()
assert(a:BrowsePaused() and a:ScanButtonState()=="Paused")
a:ResumeTotals()
sell.OnShow()
assert(not a:BrowsePaused())
a:PauseTotals()
sell.visible=false
sell.OnHide()
timers[#timers][2]()
assert(a:BrowsePaused())
a:ResumeTotals()
assert(not a:BrowsePaused())
a:StopTotals("AH closed")
assert(a.sv.pendingTotals.Alliance==1999)
function a:SavedHouse() return {scans={{1999,100,10}}} end
a:RetryTotals(1999)
assert(a:ActiveBrowse() and not a.sv.pendingTotals.Alliance)
a:StopTotals("AH closed")
assert(a.cmd.partial and a.cmd.browse and a.cmd.scan)
CreateFrame=function() return {Hide=noop,SetScript=noop} end
TooltipDataProcessor={AddTooltipPostCall=noop}
Enum={TooltipDataType={Item=1}}
assert(loadfile("AHDBReforged/Economy.lua"))("AHDBReforged",a)
function a:OpenMarketTab(mode) self.mode=mode end
a.cmd.craft(a)
assert(a.mode==3)
a.cmd.sales(a)
assert(a.mode==2)
print("scan split, pause, totals recovery and market shortcuts passed")
-- The same CTL adapter handles trusted whispers and control traffic, even
-- while a snapshot packet is waiting on its callback.
local pending,priority={},{}
ChatThrottleLib={SendAddonMessage=function(_,prio,prefix,msg,channel,to,queue,cb)
  priority[#priority+1]=prio
  if channel=="WHISPER" then assert(to=="Friend") end
  if prio=="BULK" then pending[1]=cb else cb(nil,true) end
end}
function a:GuildSendAllowed() return true end
assert(loadfile("AHDBReforged/Comm.lua"))("AHDBReforged",a)
a:SendGroup("GUILD","K","payload",nil,"guild",function() end)
a:SendGroup("GUILD","D","request",nil,"guild")
a:Send("Friend","H","1",string.rep("x",300))
assert(table.concat(priority,",")=="BULK,NORMAL,NORMAL,NORMAL")
pending[1](nil,true)
print("CTL priorities and whisper splitting passed")
-- An interrupted request must not retry when a guild scan arrived while away.
UnitFactionGroup=function() return "Alliance" end
IsShiftKeyDown=function() return false end
local house={scans={{now,100,10}}}
function a:House() return house end
a.db.autoScan=true
function a:MarketFresh(h) return h=="Alliance" end
for _,phase in ipairs({"retry","fallback"}) do
  a.sv.scanRequest={house="Alliance",key="Alliance",started=now-30,phase=phase}
  a.events.AUCTION_HOUSE_SHOW(a)
  assert(not a.sv.scanRequest and not a.scanState)
end
print("fresh scan supersedes interrupted recovery")
do
  local query,tip
  Enum.ItemClass={Consumable=0,Container=1,Recipe=9,Reagent=5,Questitem=12,Miscellaneous=15,Weapon=2,Armor=4,Tradegoods=7}
  AuctionCategories={{filters={{classID=0},{classID=2},{classID=4}}}}
  C_AuctionHouse.SendBrowseQuery=function(q) query=q end
  local page=1
  C_AuctionHouse.RequestMoreBrowseResults=function() page=2 end
  C_AuctionHouse.HasFullBrowseResults=function() return page>1 end
  C_AuctionHouse.GetBrowseResults=function()
    if page==4 then return {{itemKey={itemID=4496},minPrice=200,totalQuantity=3}} end
    if page==6 then return {} end
    if page==7 then return {{itemKey={itemID=19275},minPrice=40,totalQuantity=4}} end
    if page==8 then return {{itemKey={itemID=17056},minPrice=10,totalQuantity=3}} end
    if page==5 then return {{itemKey={itemID=2406},minPrice=150,totalQuantity=2}} end
    if page==1 then return {{itemKey={itemID=6289},minPrice=74,totalQuantity=6}} end
    if page==2 then return {{itemKey={itemID=2589},minPrice=21,totalQuantity=5}} end
    return {
    {itemKey={itemID=929},minPrice=350,totalQuantity=7},
    {itemKey={itemID=929},minPrice=300,totalQuantity=3}} end
  a.Detail=noop
  a:StartBrowseOnly()
  timers[#timers][2]()
  assert(#query.itemClassFilters==1 and query.itemClassFilters[1].classID==7)
  for i=1,2 do
    a.events.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED(a)
    now=now+1
    timers[#timers][2]()
  end
  assert(#query.itemClassFilters==1 and query.itemClassFilters[1].classID==0)
  page=3
  a.events.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED(a)
  assert(a.scanState and not house.browsePrices)
  now=now+1
  timers[#timers][2]()
  for i,class in ipairs({1,9,5,12,15}) do
    assert(#query.itemClassFilters==1 and query.itemClassFilters[1].classID==class)
    page=i+3
    a.events.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED(a)
    if i<5 then
      assert(a.scanState and not house.browsePrices)
      now=now+1
      timers[#timers][2]()
    end
  end
  assert(house.browsePrices.data:find("19275,40,4"))
  assert(house.browsePrices.data:find("4496,200,3") and house.browsePrices.data:find("2406,150,2"))
  assert(house.browsePrices.data:find("929,300,10") and not a.scanState)
  assert(house.browsePrices.data:find("6289,74,6"))
  TooltipDataProcessor.AddTooltipPostCall=function(_,fn) tip=fn end
  assert(loadfile("AHDBReforged/Tooltip.lua"))("AHDBReforged",a)
  a.db.tooltip=true
  a.db.showHistory=false
  a.PlayerHouse=function() return "Neutral" end
  a.SellablePrice,a.SuffixKey,a.Asking,a.AskTarget=noop,noop,noop,noop
  a.LatestPrice=function() return {now,300,0,10},true,false end
  a.LastPrice=function() return {now-700,400,500,2} end
  a.Money=function(_,n) return n end
  local rows=0
  tip({AddDoubleLine=function(_,label,value)
    rows=rows+1
    assert(value==300 and label:find("10 listed"))
  end},{id=929})
  assert(rows==1)
  print("filtered potion scan and fresh tooltip passed")
end
a:PendingTotals().Alliance=nil
local full,quick,last=0,0,"0"
C_CVar.GetCVar=function() return last end
C_CVar.SetCVar=function(_,v) last=v end
C_AuctionHouse.ReplicateItems=function() full=full+1 end
a.Print,a.Detail=noop,noop
a.db.scanWait=2
function a:BrowseTotals(e)
  assert(e.fallback)
  quick=quick+1
  house.browsePrices={ts=now}
end
a.events.AUCTION_HOUSE_SHOW(a)
local tick=timers[#timers][2]
now=now+600
tick()
assert(quick==1 and full==0)
a.events.AUCTION_HOUSE_CLOSED(a)
a.events.AUCTION_HOUSE_SHOW(a)
assert(quick==1)
a:StartBrowseOnly()
assert(quick==2)
a.cmd.scan(a,"force")
assert(full==0)
a:Scan()
assert(full==1 and a:ScanCooldownLeft()==900)
local timeout=timers[#timers][2]
now=now+120
timeout()
a:Scan()
assert(full==1 and a:ScanCooldownLeft()==780)
now=now+780
assert(select(2,a:ScanButtonState()))
a.events.AUCTION_HOUSE_CLOSED(a)
IsShiftKeyDown=function() return true end
a.events.AUCTION_HOUSE_SHOW(a)
assert(quick==2 and full==1)
print("quick refresh, manual full scan, timeout and cooldown passed")
