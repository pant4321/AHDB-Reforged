-- Run from the project root with Lua 5.1.
local A,events={},{}
function events:RegisterEvent() end
function events:SetScript(_,fn) self.run=fn end
function CreateFrame() return events end
C_AddOns={GetAddOnMetadata=function() return "1.0.0-rc.1" end}
SlashCmdList={}
date=os.date
for _,name in ipairs({"AHDBReforged","Options","Bug","Size"}) do
  assert(loadfile("AHDBReforged/"..name..".lua"))("AHDBReforged",A)
end
local function load(settings)
  AuctionDBForeverSaved={settings=settings}
  events:run("ADDON_LOADED","AHDBReforged")
end
load({})
assert(SLASH_AHDBMARKET2=="/ah")
assert(not A.db.chatAnswers and not A.db.askPeers and not A.db.answerLive and not A.db.scanReadyAlert)
local cmd=SlashCmdList.AHDB
cmd("autoscan invalid")
assert(A.db.autoScan)
cmd("autoscan off")
assert(not A.db.autoScan)
cmd("tooltip invalid")
assert(A.db.tooltip)
local n=#A.log
A:Debug("hidden")
A:Detail("hidden")
assert(#A.log==n)
cmd("debug detailed")
A:Detail("privateName")
A:Debug("hidden")
assert(#A.log==n+1 and not A.db.debug)
A.sv.lastPerformance={items=123,auctions=900,duration=3,wait=2}
assert(A:Diagnostics():find("123 items") and not A:Diagnostics():find("privateName"))
cmd("debug developer")
assert(A.db.debug)
cmd("debug bogus")
assert(A.db.debug)
cmd("debug off")
assert(not A.db.debug)
SLASH_AHDBMARKET2=nil
SLASH_OTHER1="/AH"
load({debug=true,chatAnswers=true,autoScan=false})
assert(not SLASH_AHDBMARKET2 and A.db.logLevel=="developer" and A.db.chatAnswers and not A.db.autoScan)
print("command checks passed")
-- Exercise panel construction and navigation with the WoW frame API stubbed.
local buttons={}
local dialog
local function noop() end
local methods={SetPoint=noop,SetSize=noop,SetJustifyH=noop,SetWidth=noop,SetEnabled=noop,
  SetChecked=noop,Hide=noop,IsVisible=function() return false end}
function methods:SetText(v) self.text=v end
function methods:SetScript(k,f) self[k]=f end
function methods:SetShown(v) if v and self.OnShow then self:OnShow() end end
function methods:CreateFontString() return CreateFrame("FontString") end
function CreateFrame(kind,name)
  local f=setmetatable({}, {__index=methods})
  if kind=="CheckButton" then f.Text=f:CreateFontString() end
  if name=="AHDBGuildSetup" then dialog=f end
  if kind=="Button" then table.insert(buttons,f) end
  return f
end
local opened
Settings={RegisterCanvasLayoutCategory=function() return {GetID=function() return 123 end} end,
  RegisterAddOnCategory=noop,OpenToCategory=function(id) opened=id end}
function A:TrackerMode() return "AH only" end
function A:GuildContributors() return {} end
function A:GuildStatus() return "Disabled" end
local delayed,combat
C_Timer={After=function(_,fn) delayed=fn end}
function InCombatLockdown() return combat end
function IsInGuild() return false end
A:Fire("LOGIN")
cmd("")
assert(opened==123)
local count=0
for _,b in ipairs(buttons) do
  if b.text and b.text:find("^%u%l+$") then b:OnClick() count=count+1 end
end
assert(count==8)
print("panel checks passed")
methods.SetFrameStrata=noop
methods.SetBackdrop=noop
methods.SetBackdropColor=noop
methods.EnableMouse=noop
methods.SetNormalFontObject=noop
function methods:Show() self.visible=true end
function methods:Hide() self.visible=false end
combat=true
delayed()
assert(not dialog)
combat=false
events:run("PLAYER_REGEN_ENABLED")
assert(dialog.visible and dialog.note.text:find("join a guild"))
events:run("PLAYER_REGEN_DISABLED")
assert(not dialog.visible)
events:run("PLAYER_REGEN_ENABLED")
assert(dialog.visible)
buttons[#buttons]:OnClick()
assert(AuctionDBForeverChar.guildPrices==false and not dialog.visible)
events:run("PLAYER_REGEN_ENABLED")
assert(not dialog.visible)
AuctionDBForeverChar.guildPrices=nil
events:run("PLAYER_REGEN_ENABLED")
buttons[#buttons-1]:OnClick()
assert(AuctionDBForeverChar.guildPrices==true and not dialog.visible)
for _,v in ipairs({true,false}) do
  AuctionDBForeverChar.guildPrices=v
  delayed=nil
  A:Fire("LOGIN")
  assert(not delayed and AuctionDBForeverChar.guildPrices==v)
end
print("setup checks passed")
