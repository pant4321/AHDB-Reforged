-- First paint with no cached names and no background timer callbacks.
local noop=function() end
local a={AddCommand=noop,Listen=noop,On=noop,GuildPrices=noop}
function a:PlayerHouse() return "Alliance" end
function a:SavedHouse() return {items={[929]="",[6289]=""},daily={}} end
SlashCmdList={}
C_Timer={After=noop}
C_Item={GetItemInfo=noop,GetItemInfoInstant=function(id)
  return id,id==929 and "Consumable" or "Trade Goods"
end}
assert(loadfile("AHDBReforged/Market.lua"))("AHDBReforged",a)
local function up(fn,key)
  for i=1,50 do
    local name,value=debug.getupvalue(fn,i)
    if name==key then return value end
  end
  error(key)
end
local selectMode=up(a.OpenMarketTab,"selectMode")
local function widget()
  return setmetatable({SetText=function(self,t) self.text=t end,
    SetScript=function(self,k,v) self[k]=v end},{__index=function() return noop end})
end
local f={generation=1,mode=1,sort="name",sideOffset=0,side={},page=1,
  search={GetText=function() return "" end},headers={},rows={}}
for _,key in ipairs({"railTitle","pageText","prev","next","summary","empty"}) do f[key]=widget() end
for i=1,3 do
  local b=widget()
  b.caption,b.selected=widget(),widget()
  f.side[i]=b
end
up(selectMode,"index")(f)
up(selectMode,"filter")(f,false)
assert(f.loading and f.side[2].caption.text=="Consumable" and f.side[3].caption.text=="Trade Goods")
f.side[3].OnClick()
assert(#f.matches==1 and f.matches[1].id==6289)
