-- AHDB crafting and sales. All prices come from saved history, never a live query.
local _, A = ...
local T = C_TradeSkillUI
local colors = {[0]="|cffff8040Orange", "|cffffff00Yellow", "|cff40ff40Green", "|cffaaaaaaGray"}
local function difficulty(info)
  local d = info.relativeDifficulty
  return d and (colors[d] or "Unknown").."|r" or "Unknown"
end

local function outputQty(spec)
  local qmin = math.max(1, tonumber(spec and spec.qmin) or 1)
  local qmax = math.max(qmin, tonumber(spec and spec.qmax) or qmin)
  return (qmin + qmax) / 2, qmin, qmax
end

local function qtySuffix(qmin, qmax)
  if qmax <= 1 then return "" end
  if qmin == qmax then return (" x%d"):format(qmin) end
  return (" x%d-%d"):format(qmin, qmax)
end

local function materials(id)
  if not T or not T.GetRecipeSchematic then return end
  local plan = T.GetRecipeSchematic(id, false)
  if not plan or not plan.reagentSlotSchematics then return end
  local needs, unknown = {}, 0
  for _, slot in ipairs(plan.reagentSlotSchematics) do
    if slot.required ~= false and (slot.quantityRequired or 0) > 0 then
      local choices = slot.reagents
      local item = choices and #choices == 1 and choices[1].itemID
      if item and item > 0 then
        needs[item] = (needs[item] or 0) + slot.quantityRequired
      else
        unknown = unknown + 1
      end
    end
  end
  if not next(needs) and unknown == 0 then return end
  local qmin = math.max(1, tonumber(plan.quantityMin) or 1)
  local qmax = math.max(qmin, tonumber(plan.quantityMax) or qmin)
  local spec = {needs=needs,unknown=unknown,output=plan.outputItemID}
  if qmax > 1 then spec.qmin, spec.qmax = qmin, qmax end
  return spec
end
local function estimate(id, saved)
  local spec=saved or materials(id)
  if not spec then return end
  local needs,unknown=spec.needs,spec.unknown
  local house = A:PlayerHouse()
  local total, missing, oldest, unpriced = 0, 0, nil, unknown
  for item, qty in pairs(needs) do
    local p = (A.LatestPrice and A:LatestPrice(item, house)) or A:LastPrice(item, house)
    local owned = C_Item.GetItemCount(item, false, false, false) or 0
    local need = math.max(0, qty - owned)
    if p and p[2] > 0 then
      total = total + qty * p[2]
      missing = missing + need * p[2]
      oldest = math.min(oldest or p[1], p[1])
    else
      unknown = unknown + 1
      if need > 0 then unpriced = unpriced + 1 end
    end
  end
  local outQty, qmin, qmax = outputQty(spec)
  return {total=unknown == 0 and total or nil, missing=unpriced == 0 and missing or nil,
    oldest=oldest, unknown=unknown, subtotal=total, output=spec.output,
    qty=outQty, qmin=qmin, qmax=qmax}
end

local function addCraft(tt, id, info)
  if A.db and A.db.craftTips==false then return end
  local cost = estimate(id)
  if not cost then return end
  tt:AddLine(" ")
  tt:AddDoubleLine("AHDB", difficulty(info), 1,.82,0, 1,1,1)
  if cost.qmax > 1 then
    tt:AddDoubleLine("Yields", qtySuffix(cost.qmin, cost.qmax):sub(2), .6,.9,1, 1,1,1)
  end
  if cost.total then
    tt:AddDoubleLine("AH materials", A:Money(cost.total), .6,.9,1, 1,1,1)
  else
    tt:AddDoubleLine("Known materials only", A:Money(cost.subtotal), .6,.9,1, 1,1,1)
    tt:AddLine(("%d material slots unpriced"):format(cost.unknown), 1,.6,.25)
  end
  if cost.missing then
    tt:AddDoubleLine("Missing from bags", cost.missing == 0 and "In bags" or A:Money(cost.missing),
      .6,.9,1, .5,1,.5)
  end
  if cost.oldest then tt:AddLine("Oldest AH price  "..A:Age(cost.oldest).." ago",.7,.7,.7) end
  return true
end

-- A shared, paged window, independent of the auction house.
local panel
local function newPanel()
  local f = CreateFrame("Frame", "AHDBEconomyFrame", UIParent, "BackdropTemplate")
  f:SetSize(492, 396)
  f:SetPoint("CENTER", UIParent, "CENTER", 170, 0)
  f:SetFrameStrata("DIALOG")
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  local bg=f:CreateTexture(nil,"BACKGROUND")
  bg:SetPoint("TOPLEFT",7,-7)
  bg:SetPoint("BOTTOMRIGHT",-7,7)
  bg:SetColorTexture(0.055,0.044,0.035,1)
  f:SetBackdrop({edgeFile="Interface/DialogFrame/UI-DialogBox-Border", edgeSize=24})
  table.insert(UISpecialFrames, "AHDBEconomyFrame")
  local close = CreateFrame("Button",nil,f,"UIPanelCloseButton")
  close:SetPoint("TOPRIGHT",-5,-5)
  local function label(x,y,w,font,align,parent)
    local l=(parent or f):CreateFontString(nil,"OVERLAY",font or "GameFontHighlight")
    l:SetPoint("TOPLEFT",x,y)
    l:SetWidth(w)
    l:SetWordWrap(false)
    l:SetJustifyH(align or "LEFT")
    return l
  end
  f.title=label(22,-20,420,"GameFontNormalLarge")
  f.note=label(22,-46,450,"GameFontHighlightSmall")
  f.body=CreateFrame("Frame",nil,f)
  f.body:SetSize(492,340)
  local function row(y,font)
    return {label(30,y,187,font,nil,f.body),label(220,y,120,font,"RIGHT",f.body),label(344,y,124,font,"RIGHT",f.body)}
  end
  f.head=row(-72,"GameFontNormal")
  f.rows={}
  for i=1,11 do f.rows[i]=row(-76-22*i) end
  f.add={}
  for i=1,11 do
    local index=i
    local b=CreateFrame("Button",nil,f.body,"UIPanelButtonTemplate")
    b:SetSize(20,20)
    b:SetPoint("TOPLEFT",6,-72-22*i)
    b:SetText("+")
    b:SetScript("OnClick",function()
      local r=f.data[(f.page-1)*11+index]
      if r and r.recipe then A:ShoppingPrompt(nil,r.name,r.recipe) end
    end)
    f.add[i]=b
  end
  f.pageText=label(165,-359,160,"GameFontNormal","CENTER")
  local function nav(text,x,delta)
    local b=CreateFrame("Button",nil,f,"UIPanelButtonTemplate")
    b:SetSize(100,22)
    b:SetPoint("TOPLEFT",x,-353)
    b:SetText(text)
    b:SetScript("OnClick",function() f.page=f.page+delta f:Refresh() end)
    return b
  end
  f.prev=nav("Previous",20,-1)
  f.next=nav("Next",370,1)
  function f:Refresh()
    local pages=math.max(1,math.ceil(#self.data/11))
    self.page=math.max(1,math.min(self.page,pages))
    for i,cells in ipairs(self.rows) do
      local r=self.data[(self.page-1)*11+i]
      self.add[i]:SetShown(r and r.recipe~=nil or false)
      for j,l in ipairs(cells) do l:SetText(r and r[j] or "") end
    end
    self.prev:SetEnabled(self.page>1)
    self.next:SetEnabled(self.page<pages)
    self.pageText:SetText(("%d / %d"):format(self.page,pages))
  end
  return f
end
local function display(mode,title,note,head,data)
  panel=panel or newPanel()
  if panel.mode~=mode or not panel:IsShown() then panel.page=1 end
  panel.mode, panel.data=mode,data
  panel.title:SetText(title)
  panel.note:SetText(note)
  local offset=note=="" and 22 or 0

  panel.body:SetPoint("TOPLEFT",panel,"TOPLEFT",0,offset)
  for i,c in ipairs(panel.head) do c:SetText(head[i]) end
  panel:Refresh()
  panel:Show()
end

local open, byOutput, known = false, {}, {}
local function indexRecipes()
  byOutput,known={},{}
  if not open or not T or not T.GetAllRecipeIDs then return end
  for _,id in ipairs(T.GetAllRecipeIDs() or {}) do
    local info=T.GetRecipeInfo(id)
    if info and info.learned then
      known[id]=info
      local link=T.GetRecipeItemLink and T.GetRecipeItemLink(id)
      local item=link and tonumber(link:match("item:(%d+)"))
      if not item and T.GetRecipeSchematic then
        local schematic=T.GetRecipeSchematic(id,false)
        item=schematic and schematic.outputItemID
      end
      if item then
        if byOutput[item]==nil then byOutput[item]=id else byOutput[item]=false end
      end
    end
  end
end
local function saveRecipes()
  if not open or not next(known) or not AuctionDBForeverChar then return end
  if (T.IsTradeSkillLinked and T.IsTradeSkillLinked()) or (T.IsTradeSkillGuild and T.IsTradeSkillGuild()) then return end
  local db=AuctionDBForeverChar
  db.craftBook=db.craftBook or {}
  for id,info in pairs(known) do
    local d=info.relativeDifficulty
    if d and d>=0 and d<=3 then
      local spec=materials(id)
      if spec then
        if not spec.output or spec.output==0 then
          local link=T.GetRecipeItemLink and T.GetRecipeItemLink(id)
          spec.output=link and tonumber(link:match("item:(%d+)"))
        end
        spec.name,spec.relativeDifficulty=info.name,d
        db.craftBook[id]=spec
      end
    elseif d then db.craftBook[id]=nil end
  end
end
function A:MarketRecipes()
  if open then saveRecipes() end
  local house=A:PlayerHouse()
  local cut=A.AuctionCut and A:AuctionCut() or 0.05
  local rows={}
  for id,spec in pairs(AuctionDBForeverChar.craftBook or {}) do
    local c=estimate(id,spec)
    if c then
      local output=spec.output or c.output
      local point=output and output>0 and ((A.LatestPrice and A:LatestPrice(output,house)) or A:LastPrice(output,house))
      local unitSell=point and point[2]>0 and point[2] or nil
      local sell=unitSell and math.floor(unitSell*c.qty+0.5) or nil
      local profit=(sell and c.total) and (math.floor(sell*(1-cut))-c.total) or nil
      local suffix=qtySuffix(c.qmin,c.qmax)
      rows[#rows+1]={name=spec.name..suffix,id=output,recipe=spec,tier=spec.relativeDifficulty,
        color=difficulty(spec),price=c.total,missing=c.missing,sell=sell,profit=profit}
    end
  end
  return rows
end
function A:MarketSales() return AuctionDBForeverChar.saleHistory or {} end
local function crafts()
  if not open then return A:Print("Open a profession first.") end
  indexRecipes()
  saveRecipes()
  local rows={}
  for id,info in pairs(known) do
    local d=info.relativeDifficulty
    if d and d>=0 and d<3 then
      local c=estimate(id)
      if c then
        local output=c.output
        if not output or output==0 then
          local link=T.GetRecipeItemLink and T.GetRecipeItemLink(id)
          output=link and tonumber(link:match("item:(%d+)"))
        end
        local point=output and ((A.LatestPrice and A:LatestPrice(output,A:PlayerHouse())) or A:LastPrice(output,A:PlayerHouse()))
        local minimum=point and point[2]
        local totalMin=minimum and minimum>0 and math.floor(minimum*c.qty+0.5) or nil
        local label=info.name..qtySuffix(c.qmin,c.qmax)
        rows[#rows+1]={difficulty(info).."  "..label, c.total and A:Money(c.total) or "Incomplete",
          totalMin and A:Money(totalMin) or "-",
          recipe=materials(id),name=label,tier=d, price=c.total or math.huge}
      end
    end
  end
  table.sort(rows,function(a,b)
    if a.tier~=b.tier then return a.tier<b.tier end
    if a.price~=b.price then return a.price<b.price end
    return a[1]<b[1]
  end)
  display("craft","Profession leveling", #rows==0 and "No learned skill-up recipes with material data." or
    "",
    {"Recipe","Cost","Min price"},rows)
end
A:AddCommand("craft",crafts,"craft - compare skill-up recipes in the open profession")

-- Read completed seller invoices only. Identical sales in one batch retain multiplicity.
local mailOpen
local function ledger()
  local db=AuctionDBForeverChar
  db.saleHistory=db.saleHistory or {}
  return db.saleHistory
end
local function sales()
  local list,rows,net=ledger(),{},0
  for i=#list,1,-1 do
    local r=list[i]
    net=net+r.net
    rows[#rows+1]={r.name..(r.qty and " x"..r.qty or ""),date("%b %d %H:%M",r.ts),A:Money(r.net)}
  end
  display("sales","Auction sales",#rows==0 and "No sales recorded." or
    ("%d sales   -   %s net"):format(#rows,A:Money(net)),
    {"Item","First seen","Net sale"},rows)
end
A:AddCommand("sales",sales,"sales - this character's auction sale history")
local function invoices()
  if not mailOpen or not GetInboxInvoiceInfo then return end
  local list,seen=ledger(),{}
  local now=GetServerTime()
  local changed=false
  for i=1,GetInboxNumItems() do
    local _,_,_,subject,money,_,days=GetInboxHeaderInfo(i)
    if money and money>0 and days then
      local kind,name,buyer,bid,buyout,deposit,fee,_,_,_,qty=GetInboxInvoiceInfo(i)
      if kind=="seller" and name and deposit and fee then
        local expiry=now+math.floor(days*86400+.5)
        local key=table.concat({name,money,deposit,fee,qty or 0},"/")
        local found
        for j=#list,1,-1 do
          local r=list[j]
          if not seen[j] and r.key==key and math.abs(r.expiry-expiry)<=5 then found=j break end
        end
        if not found then
          list[#list+1]={name=name,qty=qty,ts=now,expiry=expiry,key=key,
            net=money-deposit,deposit=deposit,fee=fee,received=money}
          found=#list
          changed=true
        end
        seen[found]=true
      end
    end
  end
  if changed and panel and panel.mode=="sales" and panel:IsShown() then sales() end
end
local function shortcut(parent,text,fn)
  if not parent or parent.ahdbEconomy then return end
  local b=CreateFrame("Button",nil,parent,"UIPanelButtonTemplate")
  b:SetPoint("BOTTOMRIGHT",parent,"TOPRIGHT",0,2)
  b:SetSize(118,22)
  b:SetText(text)
  b:SetScript("OnClick",fn)
  parent.ahdbEconomy=b
end
A:On("MAIL_SHOW",function()
  mailOpen=true
  shortcut(MailFrame,"AHDB Sales",sales)
  invoices()
end)
A:On("MAIL_INBOX_UPDATE",invoices)
A:On("MAIL_CLOSED",function() mailOpen=false end)

local watcher=CreateFrame("Frame")
watcher:Hide()
local tip,hoverID,hoverFrame
local function clearHover()
  hoverID,hoverFrame=nil,nil
  if tip then tip:Hide() end
end
local function rowUnderMouse()
  local f
  if GetMouseFoci then f=GetMouseFoci()[1] elseif GetMouseFocus then f=GetMouseFocus() end
  for i=1,10 do
    if not f or f==UIParent then break end
    if f.GetElementData then
      local data=f:GetElementData()
      if type(data)=="table" and data.GetData and not data.recipeInfo then data=data:GetData() end
      if type(data)=="table" then
        local recipe=data.recipeInfo or data
        local id=type(recipe)=="table" and recipe.recipeID
        if id and known[id] then return f,id end
      end
    end
    if f.GetName and (f:GetName() or ""):match("^TradeSkillSkill%d+$") and GetTradeSkillItemLink then
      local link=GetTradeSkillItemLink(f:GetID())
      local id=link and byOutput[tonumber(link:match("item:(%d+)"))]
      if id then return f,id end
    end
    f=f.GetParent and f:GetParent()
  end
end
local elapsed=0
watcher:SetScript("OnUpdate",function(_,dt)
  elapsed=elapsed+dt
  if elapsed<.12 then return end
  elapsed=0
  local f,id=rowUnderMouse()
  if id==hoverID and f==hoverFrame then return end
  clearHover()
  if not id then return end
  hoverID,hoverFrame=id,f
  tip=tip or CreateFrame("GameTooltip","AHDBRecipeTip",UIParent,"GameTooltipTemplate")
  tip:SetOwner(f,"ANCHOR_NONE")
  tip:ClearAllPoints()
  if GameTooltip:IsShown() and GameTooltip:IsOwned(f) then
    tip:SetPoint("TOPLEFT",GameTooltip,"BOTTOMLEFT",0,-1)
  else
    tip:SetPoint("TOPLEFT",f,"TOPRIGHT",8,0)
  end
  tip:ClearLines()
  tip:AddLine(known[id].name,1,.82,0)
  if addCraft(tip,id,known[id]) then tip:Show() end
end)
local function inProfession(tt)
  local f=tt:GetOwner()
  for i=1,18 do
    if not f then return false end
    if f==ProfessionsFrame or f==TradeSkillFrame or f==ProfessionsBookFrame then return true end
    f=f.GetParent and f:GetParent()
  end
end
TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item,function(tt,data)
  if not open or tt~=GameTooltip or not data or not data.id or not inProfession(tt) then return end
  local id=byOutput[data.id]
  if id and known[id] and not rowUnderMouse() then addCraft(tt,id,known[id]) end
end)
-- Look up recycled recipe rows at click time without replacing Blizzard's handlers.
local pressedRecipe
local function clickedRecipe()
  local _,id=rowUnderMouse()
  if id then return id end
  if GameTooltip:IsShown() and inProfession(GameTooltip) and GameTooltip.GetItem then
    local _,link=GameTooltip:GetItem()
    local item=link and tonumber(link:match("item:(%d+)"))
    if item then return byOutput[item] end
  end
end
watcher:SetScript("OnEvent",function(_,event,button)
  if not open or (A.db and A.db.craftClick==false) or button~="RightButton" then return end
  if event=="GLOBAL_MOUSE_DOWN" then
    pressedRecipe=clickedRecipe()
    return
  end
  local id=pressedRecipe
  pressedRecipe=nil
  if not id or not known[id] or clickedRecipe()~=id then return end
  local spec=materials(id)
  if not spec then return A:Print("Recipe materials unavailable.") end
  clearHover()
  A:ShoppingPrompt(nil,known[id].name,spec)
end)
local scheduled
local function refresh()
  if not open or scheduled then return end
  scheduled=true
  C_Timer.After(.25,function()
    scheduled=nil
    if not open then return end
    clearHover()
    shortcut(ProfessionsFrame or TradeSkillFrame or ProfessionsBookFrame,"AHDB Leveling",crafts)
    if panel and panel.mode=="craft" and panel:IsShown() then crafts() else indexRecipes() saveRecipes() end
  end)
end
A:On("TRADE_SKILL_SHOW",function()
  open=true
  watcher:RegisterEvent("GLOBAL_MOUSE_DOWN")
  watcher:RegisterEvent("GLOBAL_MOUSE_UP")
  watcher:Show()
  refresh()
end)
A:Listen("GUILD_CACHE",refresh)
A:On("TRADE_SKILL_UPDATE",refresh)
A:On("TRADE_SKILL_CLOSE",function()
  open=false
  pressedRecipe=nil
  watcher:UnregisterEvent("GLOBAL_MOUSE_DOWN")
  watcher:UnregisterEvent("GLOBAL_MOUSE_UP")
  watcher:Hide()
  clearHover()
  if panel and panel.mode=="craft" then panel:Hide() end
end)
A:On("BAG_UPDATE_DELAYED",function()
  if open then
    clearHover()
    if panel and panel.mode=="craft" and panel:IsShown() then refresh() end
  end
end)
