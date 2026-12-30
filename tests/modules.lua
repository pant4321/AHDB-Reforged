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
  assert(loadfile("AuctionDB/"..file..".lua"))("AuctionDB",a)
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
assert(loadfile("AuctionDB/Economy.lua"))("AuctionDB",a)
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
assert(loadfile("AuctionDB/Comm.lua"))("AuctionDB",a)
a:SendGroup("GUILD","K","payload",nil,"guild",function() end)
a:SendGroup("GUILD","D","request",nil,"guild")
a:Send("Friend","H","1",string.rep("x",300))
assert(table.concat(priority,",")=="BULK,NORMAL,NORMAL,NORMAL")
pending[1](nil,true)
print("CTL priorities and whisper splitting passed")
-- An interrupted request must not retry when a guild scan arrived while away.
UnitFactionGroup=function() return "Alliance" end
IsShiftKeyDown=function() return false end
a.db.autoScan=true
function a:MarketFresh(h) return h=="Alliance" end
for _,phase in ipairs({"retry","fallback"}) do
  a.sv.scanRequest={house="Alliance",key="Alliance",started=now-30,phase=phase}
  a.events.AUCTION_HOUSE_SHOW(a)
  assert(not a.sv.scanRequest and not a.scanState)
end
print("fresh scan supersedes interrupted recovery")
