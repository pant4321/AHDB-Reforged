local _, A = ...
local sections = {
  {"General", {"minimapButton","Show minimap button"}, {"shortcut","Enable /ah shortcut (reload required)"},
    {"sellWarning","Warn when selling below vendor price"}},
  {"Scanning", {"autoScan","Scan when the AH opens (Shift to skip)"}, {"recovery","Recover interrupted scans automatically"},
    {"conservative","Slow down background requests"}, {"scanSummary","Show scan results in chat"},
    {"scanReadyAlert","Tell me when another full scan is ready"}},
  {"Tooltips", {"tooltip","Show auction prices"}, {"showHistory","Show price history"}, {"showVendor","Show vendor prices"}},
  {"Shopping"},
  {"Professions", {"craftTips","Show crafting cost and minimum price"}, {"craftClick","Right-click to add to shopping list"}},
  {"Data", {"recordScans","Keep raw auction records (uses more space)"}},
  {"Advanced", {"guildPrices","Share AH prices with guildmates"}, {"chatAnswers","Answer chat price requests"}, {"askPeers","Ask trusted characters for prices"},
    {"answerLive","Let trusted characters request live searches"}},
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
    local choice,freshness,contributors
    if name=="Scanning" then
      freshness=cycle(241,function() return A.db.freshMinutes end,{10,15,30,0,5},function(v) A:SetOption("freshMinutes",v) end)
      choice=cycle(205,function() return A.db.scanWait end,{1,2,3,4,5,6},function(v) A:SetOption("scanWait",v) end)
    elseif name=="Shopping" then
      choice=cycle(42,function() return A:TrackerMode() end,{"Off","AH only","Always"},
        function(v) A:SetTrackerMode(v=="Always" and "always" or v=="AH only") end)
    elseif name=="Advanced" then
      local selected,index,rows=nil,1,{}
      local name=label(page,0,241,"GameFontNormal")
      name:SetWidth(340)
      local function move(offset)
        index=index+offset
        selected=nil
        page.refresh()
      end
      local prev=button(page,0,270,48,"<",function() move(-1) end)
      local nextBtn=button(page,52,270,48,">",function() move(1) end)
      local action=button(page,110,270,150,"Block prices",function()
        local row=rows[index]
        if not row then return end
        if row.blocked then A.commands.unblock.fn(A,row.name) else A:BlockGuild(row.name) end
        page.refresh()
      end)
      contributors=function()
        rows=A:GuildContributors()
        for i,row in ipairs(rows) do if row.name:lower()==selected then index=i break end end
        index=math.max(1,math.min(#rows,index))
        local row=rows[index]
        selected=row and row.name:lower()
        name:SetText(row and ("%d/%d   %s   %s"):format(index,#rows,row.name,row.age) or "No contributors")
        prev:SetEnabled(index>1)
        nextBtn:SetEnabled(index<#rows)
        action:SetEnabled(row~=nil)
        action:SetText(row and row.blocked and "Unblock prices" or "Block prices")
      end
      local elapsed=0
      page:SetScript("OnUpdate",function(_,dt)
        elapsed=elapsed+dt
        if elapsed>=2 then elapsed=0 page.refresh() end
      end)
    elseif name=="Diagnostics" then
      choice=cycle(210,function() return A.db.logLevel end,{"normal","detailed","developer"},function(v) A:SetOption("logLevel",v) end)
      button(page,0,246,120,"Copy report",function() A:ShowBug() end)
      button(page,125,246,115,"View raw log",function() A:ShowBug(true) end)
      button(page,245,246,95,"Clear log",function() A.commands.clearlog.fn(A) end)
      label(page,0,285):SetText("Copy report includes guild transfer details.\nRaw logs may include character names.")
    end
    function page.refresh()
      for key,c in pairs(checks) do
        local settings=key=="guildPrices" and AuctionDBForeverChar or A.db
        c:SetChecked(settings[key] or false)
      end
      if name=="Diagnostics" then
        info:SetText(A:Diagnostics(true))
        choice:SetText("Logging   "..A.db.logLevel)
      elseif name=="Shopping" then choice:SetText("Tracker   "..A:TrackerMode())
      elseif name=="Scanning" then
        local mins=A.db.freshMinutes
        freshness:SetText(mins==0 and "Always scan when ready" or "Skip scans newer than "..mins.." min")
        choice:SetText("Full scan timeout   "..A.db.scanWait.." min")
      elseif name=="Advanced" then
        local status,latest=A:GuildStatus()
        info:SetText("|cffffd100Guild prices|r   "..status..(latest and "\n"..latest or ""))
        contributors()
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

-- Only nil means the player has never answered. An explicit false is permanent.
local prompt, ready
local function offerGuildPrices()
  if not ready or AuctionDBForeverChar.guildPrices~=nil or InCombatLockdown() then return end
  if not prompt then
    prompt=CreateFrame("Frame","AHDBGuildSetup",UIParent,"BackdropTemplate")
    prompt:SetSize(370,224)
    prompt:SetPoint("CENTER",UIParent,"CENTER",0,85)
    prompt:SetFrameStrata("DIALOG")
    prompt:EnableMouse(true)
    prompt:SetBackdrop({
      bgFile="Interface\\DialogFrame\\UI-DialogBox-Background",
      edgeFile="Interface\\DialogFrame\\UI-DialogBox-Border",
      tile=true,tileSize=32,edgeSize=32,insets={left=11,right=11,top=11,bottom=11}
    })
    prompt:SetBackdropColor(0.12,0.1,0.08,1)
    local function line(y,font,text)
      local t=label(prompt,24,y,font)
      t:SetWidth(322)
      t:SetJustifyH("CENTER")
      t:SetText(text)
      return t
    end
    line(21,"GameFontNormalLarge","AHDB Reforged")
    line(49,"GameFontNormal","Share AH prices with your guild?")
    line(74,"GameFontHighlight","Share your latest scan with guildmates. Newer guild prices appear in tooltips, the AH browser, crafting costs and shopping lists.")
    prompt.note=line(140,"GameFontHighlightSmall","")
    local function choose(value)
      if AuctionDBForeverChar.guildPrices==nil then A:SetOption("guildPrices",value) end
      prompt:Hide()
    end
    local enable=button(prompt,30,174,153,"Enable Sharing",function() choose(true) end)
    enable:SetNormalFontObject(GameFontNormalLarge)
    button(prompt,191,174,149,"No Thanks",function() choose(false) end)
  end
  prompt.note:SetText(IsInGuild() and "Change this anytime in /ahdb > Advanced." or
    "Sharing starts when you join a guild.\nChange this anytime in /ahdb > Advanced.")
  prompt:Show()
end

A:Listen("LOGIN",function()
  if AuctionDBForeverChar.guildPrices==nil then
    C_Timer.After(5,function() ready=true offerGuildPrices() end)
  end
end)
A:On("PLAYER_REGEN_DISABLED",function() if prompt then prompt:Hide() end end)
A:On("PLAYER_REGEN_ENABLED",offerGuildPrices)
A:Listen("OPTION_CHANGED",function(_,key)
  if key=="guildPrices" and prompt then prompt:Hide() end
end)
