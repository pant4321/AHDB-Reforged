local _, A = ...
local sections = {
  {"General", {"minimapButton","Show minimap button"}, {"shortcut","Enable /ah shortcut (reload required)"},
    {"sellWarning","Warn when selling below vendor price"}},
  {"Scanning", {"autoScan","Scan on open (hold Shift to skip)"}, {"recovery","Recover interrupted scans automatically"},
    {"conservative","Slow down background requests"}, {"scanSummary","Show scan results in chat"},
    {"scanReadyAlert","Tell me when another full scan is ready"}},
  {"Tooltips", {"tooltip","Show auction prices"}, {"showHistory","Show price history"}, {"showVendor","Show vendor prices"}},
  {"Shopping"},
  {"Professions", {"craftTips","Show crafting cost and minimum price"}, {"craftClick","Right-click to add to shopping list"}},
  {"Data", {"recordScans","Keep raw auction records (uses more space)"}},
  {"Advanced", {"guildPrices","Share guild tooltip prices (this character)"}, {"chatAnswers","Answer chat price requests"}, {"askPeers","Request prices from trusted characters"},
    {"answerLive","Run live searches for trusted characters"}},
  {"Diagnostics"}
}

function A:SetOption(key,value)
  if key=="guildPrices" then AuctionDBForeverChar.guildPrices=value else self.db[key]=value end
  if key=="logLevel" then self.db.debug=value=="developer" end
  self:Fire("OPTION_CHANGED",key)
end

local function button(parent,x,y,w,text,click)
  local b=CreateFrame("Button",nil,parent,"UIPanelButtonTemplate")
  b:SetPoint("TOPLEFT",x,-y)
  b:SetSize(w,25)
  b:SetText(text)
  b:SetScript("OnClick",click)
  return b
end

local function label(parent,x,y,font)
  local t=parent:CreateFontString(nil,"ARTWORK",font or "GameFontHighlight")
  t:SetPoint("TOPLEFT",x,-y)
  t:SetJustifyH("LEFT")
  return t
end

local function build()
  local panel=CreateFrame("Frame")
  panel:Hide()
  panel.name="AHDB Reforged"
  label(panel,16,16,"GameFontNormalLarge"):SetText(panel.name.."   "..A.version)
  local pages,nav={},{}
  local function selectPage(i)
    for j,page in ipairs(pages) do
      page:SetShown(i==j)
      nav[j]:SetEnabled(i~=j)
    end
  end
  for i,section in ipairs(sections) do
    local name=section[1]
    nav[i]=button(panel,14,58+30*(i-1),125,name,function() selectPage(i) end)
    local page=CreateFrame("Frame",nil,panel)
    pages[i]=page
    page:SetPoint("TOPLEFT",155,-58)
    page:SetPoint("BOTTOMRIGHT")
    label(page,0,4,"GameFontNormalLarge"):SetText(name)
    local checks={}
    for j=2,#section do
      local key,text=unpack(section[j])
      local c=CreateFrame("CheckButton",nil,page,"UICheckButtonTemplate")
      c:SetPoint("TOPLEFT",-4,-32*(j-1))
      c.Text:SetText(text)
      c:SetScript("OnClick",function(b) A:SetOption(key,b:GetChecked() and true or false) end)
      checks[key]=c
    end
    local info=label(page,0,32*#section+8)
    info:SetWidth(370)
    local function cycle(y,get,values,set)
      return button(page,0,y,275,"",function()
        for k,v in ipairs(values) do
          if get()==v then set(values[k%#values+1]) break end
        end
        page.refresh()
      end)

    end
    local choice
    if name=="Scanning" then
      choice=cycle(205,function() return A.db.scanWait end,{1,2,3,4,5,6},function(v) A:SetOption("scanWait",v) end)
    elseif name=="Shopping" then
      choice=cycle(42,function() return A:TrackerMode() end,{"Off","AH only","Always"},
        function(v) A:SetTrackerMode(v=="Always" and "always" or v=="AH only") end)
    elseif name=="Diagnostics" then
      choice=cycle(210,function() return A.db.logLevel end,{"normal","detailed","developer"},function(v) A:SetOption("logLevel",v) end)
      button(page,0,246,120,"Copy report",function() A:ShowBug() end)
      button(page,125,246,115,"View raw log",function() A:ShowBug(true) end)
      button(page,245,246,95,"Clear log",function() A.commands.clearlog.fn(A) end)
      label(page,0,285):SetText("Raw logs may include character names.")
    end
    function page.refresh()
      for key,c in pairs(checks) do
        local settings=key=="guildPrices" and AuctionDBForeverChar or A.db
        c:SetChecked(settings[key] or false)
      end
      if name=="Diagnostics" then
        info:SetText(A:Diagnostics())
        choice:SetText("Logging   "..A.db.logLevel)
      elseif name=="Shopping" then choice:SetText("Tracker   "..A:TrackerMode())
      elseif name=="Scanning" then choice:SetText("Full scan timeout   "..A.db.scanWait.." min")
      elseif name=="Advanced" then
        info:SetText("Guild prices share scan times with your guild and exchange hovered item IDs and prices by addon whisper. /ahdb guild shows status.")
      elseif name=="Data" then info:SetText(A:StorageSummary())
      elseif name=="General" then info:SetText("/ahreforged opens the database.   /ahdb help lists commands.") end
    end
    page:SetScript("OnShow",page.refresh)
    A:Listen("OPTION_CHANGED",function() if page:IsVisible() then page.refresh() end end)
  end
  selectPage(1)
  A.category=Settings.RegisterCanvasLayoutCategory(panel,panel.name)
  Settings.RegisterAddOnCategory(A.category)
end

A:Listen("LOGIN",build)
A:AddCommand("options",function(self) Settings.OpenToCategory(self.category:GetID()) end,"options - open settings")
