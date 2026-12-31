-- Run with Lua 5.1 from the repository root.
local a = {Print=function() end, Debug=function() end}
function a:On(_, fn) self.logout=fn end
function a:AddCommand(_,fn) self.command=fn end
assert(loadfile("AHDBReforged/Size.lua"))("AHDBReforged",a)
a:OpenHistory({})
assert(a:StorageSummary():find("New database"))
local h={items={},daily={},scans={{123,4,5}}}
for i=1,500 do
  h.items[i]="1000,1,3,20 1500,2,5,10"
  h.daily[i..":12721"]="900,1,2,3,4"
end
local original={houses={Alliance=h}}
a.sv=a:OpenHistory(original)
assert(a:StorageSummary():find("Legacy"))
a:logout()
local packed=AuctionDBForeverSaved
assert(packed.packedVersion==1 and #packed.houses.Alliance.packedItems.blocks==4)
a.sv=a:OpenHistory(packed)
local restored=a.sv.houses.Alliance
for _,field in ipairs({"items","daily"}) do
  for k,v in pairs(h[field]) do assert(restored[field][k]==v) end
end
restored.items[1]="2000,1,2,3"
a:command("legacy")
a:logout()
assert(AuctionDBForeverSaved.houses.Alliance.items[1]=="2000,1,2,3")
AuctionDBForeverSaved=packed
table.remove(packed.houses.Alliance.packedDaily.blocks)
a.sv=a:OpenHistory(packed)
a:logout()
assert(a.storageFailed and AuctionDBForeverSaved==packed)
