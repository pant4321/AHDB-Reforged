-- Per-character targets. Never decrement a target when inventory changes.
local _, A = ...
local page, tracker, dialog
local function book()
  local char=AuctionDBForeverChar
  char.shopping=char.shopping or {active=1,lists={{name="Shopping",items={}}}}
  local db=char.shopping
  return db,db.lists[db.active]
end
-- Base crafting materials can be imported before the client has cached item names.
local materials={
  [2840]="Copper Bar",[3576]="Tin Bar",[2841]="Bronze Bar",[2842]="Silver Bar",
  [3575]="Iron Bar",[3577]="Gold Bar",[3859]="Steel Bar",[3860]="Mithril Bar",
  [6037]="Truesilver Bar",[12359]="Thorium Bar",[12360]="Arcanite Bar",
  [2835]="Rough Stone",[2836]="Coarse Stone",[2838]="Heavy Stone",
  [7912]="Solid Stone",[12365]="Dense Stone",
  [2589]="Linen Cloth",[2592]="Wool Cloth",[4306]="Silk Cloth",
  [4338]="Mageweave Cloth",[14047]="Runecloth",[14256]="Felcloth",
  [2996]="Bolt of Linen Cloth",[2997]="Bolt of Woolen Cloth",[4305]="Bolt of Silk Cloth",
  [4339]="Bolt of Mageweave",[14048]="Bolt of Runecloth",
  [2318]="Light Leather",[2319]="Medium Leather",[4234]="Heavy Leather",
  [4304]="Thick Leather",[8170]="Rugged Leather"
}
local materialIDs={}
for id,name in pairs(materials) do materialIDs[name:lower()]=id end
local function lookup(id)
  local name=C_Item.GetItemInfo(id)
  return name or (C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)) or materials[id]
end
local function itemName(id)
  return lookup(id) or ("#"..id)
end
local function snapshot(list)
  local rows,total,unknown={},0,false
  for id,target in pairs(list.items) do
    local owned=C_Item.GetItemCount(id,false,false,false) or 0
    local needed=math.max(0,target-owned)
    local p=(A.LatestPrice and A:LatestPrice(id,A:PlayerHouse())) or A:LastPrice(id,A:PlayerHouse())
    local cost=needed==0 and 0 or (p and p[2]>0 and p[2]*needed or nil)
    if cost then total=total+cost else unknown=true end
    rows[#rows+1]={id=id,name=itemName(id),owned=owned,target=target,needed=needed,cost=cost}
  end
  table.sort(rows,function(a,b)return a.name<b.name end)
  return rows,(unknown and "Known cost  " or "Remaining  ")..A:Money(total)
end
local function search(id)
  local ah=AuctionHouseFrame
  if not A.ahOpen or not ah then return A:Print("Open the auction house to search.") end
  local name=lookup(id)
  if not name then return A:Print("Item name is still loading.") end
  local bar=ah.SearchBar
  if not (bar and bar.SetSearchText and bar.StartSearch) then return A:Print("Auction search unavailable.") end
  if ah.SetDisplayMode and AuctionHouseFrameDisplayMode then ah:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy) end
  if ah.GetCategoriesList then ah:GetCategoriesList():SetSelectedCategory(nil) end
  bar:SetSearchText(name)
  bar:StartSearch()
  if page then page:GetParent():Hide() end
end

-- Only exact matches. Resolve all lines before applying the import.
local function clean(s)
  return (s:gsub("\226\129\160",""):gsub("\226\128\142",""):gsub("\194\160"," "):gsub("\226\128\175"," "):gsub("\226\128\139","")
    :gsub("\239\187\191",""):gsub("%s+"," "):match("^%s*(.-)%s*$"))
end
local function names()
  local sv=A.sv
  sv.shoppingNames=sv.shoppingNames or {}
  local locale=GetLocale()
  sv.shoppingNames[locale]=sv.shoppingNames[locale] or {}
  return sv.shoppingNames[locale]
end
function A:RememberShoppingItem(id,name)
  if name and self.sv then names()[name:lower()]=id end
end
local function parse(raw)
  local counts,original={},{}
  raw=raw:gsub("|n","\n"):gsub("\226\128\168","\n"):gsub("\226\128\169","\n")
  -- Some clipboard paths flatten a multiline list into a single line.
  if raw:match("^%s*%d+%s") and not raw:find("[\r\n]") then
    raw=raw:gsub("(%a)%s*(%d+%s+%a)","%1\n%2")
  end
  for line in raw:gmatch("[^\r\n]+") do
    line=clean(line):gsub("\195\151","x")
    if line~="" then
      local n,name=line:match("^(%d+)%s*[xX]%s+(.+)$")
      if not n then n,name=line:match("^(%d+)%s+(.+)$") end
      if not n then name,n=line:match("^(.+)%s+[xX]%s*(%d+)$") end
      if not n then n,name="1",line end
      n=tonumber(n)
      if n<1 or n>999999 then return nil,"Invalid quantity" end
      name=name:match("^%[(.+)%]$") or name
      local k=name:lower()
      original[k]=name
      counts[k]=(counts[k] or 0)+n
    end
  end
  if not next(counts) then return nil,"Enter an item" end
  return counts,nil,original
end
local function add(list,amounts)
  for id,qty in pairs(amounts) do list.items[id]=(list.items[id] or 0)+qty end
end
local function import(raw,done)
  local counts,err,original=parse(raw)
  if not counts then return done(nil,err) end
  local batch,missing={},{}
  local saved=names()
  local function take(id,name)
    if not name then return end
    local k=clean(name):lower()
    if counts[k] then
      batch[id]=(batch[id] or 0)+counts[k]
      counts[k]=nil
    end
  end
  for name in pairs(counts) do
    local id=materialIDs[name] or saved[name] or tonumber(name:match("^#?(%d+)$")) or tonumber(name:match("|hitem:(%d+)"))
    if id and id>0 and id<2147483648 then
      take(id,name)
    else
      local actual,link=C_Item.GetItemInfo(original[name])
      if actual and link and actual:lower()==name then
        local key=tonumber(link:match("item:(%d+)"))
        if key then take(key,name) end
      end
    end
  end
  if not next(counts) then return done(batch) end
  -- One time-sliced pass for all uncached names, even on a long paste.
  local ids,seen={},{}
  local function include(h)
    if not h then return end
    for _,source in ipairs({h.items,h.daily}) do
      for id in pairs(source) do
        if type(id)=="number" and not seen[id] then ids[#ids+1]=id seen[id]=true end
      end
    end
  end
  include(A:SavedHouse(A:PlayerHouse()))
  include({items=A:GuildPrices(A:PlayerHouse()) or {},daily={}})
  for _,h in pairs(A.sv.houses or {}) do include(h) end
  for _,spec in pairs(AuctionDBForeverChar.craftBook or {}) do
    for id in pairs(spec.needs or {}) do if not seen[id] then ids[#ids+1]=id seen[id]=true end end
  end
  local i=1
  local function step()
    local stop=math.min(i+39,#ids)
    while i<=stop and next(counts) do
      local id=ids[i]
      local name=lookup(id)
      if name then saved[name:lower()]=id take(id,name) else missing[id]=true end
      i=i+1
    end
    if not next(counts) then return done(batch) end
    if i<=#ids then return C_Timer.After(0,step) end
    local function finish()
      for id in pairs(missing) do
        local name=lookup(id)
        if name then saved[name:lower()]=id take(id,name) end
      end
      for key in pairs(counts) do if saved[key] then take(saved[key],key) end end
      local unknown={}
      for key in pairs(counts) do unknown[#unknown+1]=original[key] end
      if #unknown>0 then
        table.sort(unknown)
        done(nil,"Not found ("..#unknown.."): "..table.concat(unknown,", "),unknown)
      else done(batch) end
    end
    if next(missing) then A:LoadItems(missing,finish,3) else finish() end
  end
  step()
end
local function uiText(f,x,y,w,font,align)
  local l=f:CreateFontString(nil,"OVERLAY",font or "GameFontHighlight")
  l:SetPoint("TOPLEFT",x,y)
  l:SetWidth(w)
  l:SetJustifyH(align or "LEFT")
  l:SetWordWrap(false)
  return l
end
local function uiButton(f,x,y,w,title,action)
  local b=CreateFrame("Button",nil,f,"UIPanelButtonTemplate")
  b:SetSize(w,23)
  b:SetPoint("TOPLEFT",x,y)
  b:SetText(title)
  b:SetScript("OnClick",action)
  return b
end
local function box(name,w,h)
  local f=CreateFrame("Frame",name,UIParent,"BackdropTemplate")
  f:SetSize(w,h)
  f:SetFrameStrata("DIALOG")
  f:SetClampedToScreen(true)
  f:SetBackdrop({bgFile="Interface/Buttons/WHITE8X8",edgeFile="Interface/DialogFrame/UI-DialogBox-Border",edgeSize=20,
    insets={left=5,right=5,top=5,bottom=5}})
  f:SetBackdropColor(.06,.045,.03,1)
  f:EnableMouse(true)
  f:Hide()
  return f
end
local function editor()
  local d=box("AHDBShoppingEditor",354,335)
  d:SetPoint("CENTER")
  d:SetFrameStrata("FULLSCREEN_DIALOG")
  table.insert(UISpecialFrames,"AHDBShoppingEditor")
  d.title=uiText(d,19,-20,316,"GameFontNormalLarge")
  d.listLabel=uiText(d,20,-54,64,"GameFontNormal")
  d.listLabel:SetText("List")
  local menu=CreateFrame("Frame",nil,d,"BackdropTemplate")
  d.listMenu=menu
  menu:SetFrameLevel(d:GetFrameLevel()+15)
  menu:SetBackdrop({bgFile="Interface/Buttons/WHITE8X8",edgeFile="Interface/Tooltips/UI-Tooltip-Border",edgeSize=10})
  menu:SetBackdropColor(.06,.045,.03,1)
  menu:EnableMouse(true)
  menu:EnableMouseWheel(true)
  menu:Hide()
  local choices={}
  local function render()
    local lists=book().lists
    local n=math.min(8,#lists)
    menu:SetSize(256,12+24*n)
    for i,b in ipairs(choices) do
      b:SetShown(i<=n)
      if i<=n then
        b.index=menu.offset+i
        b:SetText((b.index==d.index and "|cff80ff80> |r" or "")..lists[b.index].name)
      end
    end
  end
  for i=1,8 do
    choices[i]=uiButton(menu,6,-6-24*(i-1),244,"",function(b)
      d.index=b.index
      d.target:SetText(book().lists[d.index].name)
      menu:Hide()
      d.edit:SetFocus()
    end)
  end
  menu:SetScript("OnMouseWheel",function(_,delta)
    menu.offset=math.max(0,math.min(#book().lists-8,menu.offset-delta))
    render()
  end)
  d.target=uiButton(d,80,-48,256,"",function()
    if menu:IsShown() then menu:Hide() return end
    menu.offset=math.max(0,math.min(d.index-4,#book().lists-8))
    render()
    d.edit:ClearFocus()
    menu:Show()
  end)
  menu:SetPoint("TOPLEFT",d.target,"BOTTOMLEFT",0,0)
  local arrow=d.target:CreateTexture(nil,"OVERLAY")
  arrow:SetTexture("Interface/ChatFrame/UI-ChatIcon-ScrollDown-Up")
  arrow:SetSize(19,19)
  arrow:SetPoint("RIGHT",-4,0)
  d.hint=uiText(d,20,-81,312,"GameFontHighlightSmall")
  local scroll=CreateFrame("ScrollFrame",nil,d,"UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT",22,-105)
  scroll:SetSize(279,102)
  local e=CreateFrame("EditBox",nil,scroll)
  e:SetSize(276,102)
  e:SetFontObject(ChatFontNormal)
  e:SetAutoFocus(false)
  e:SetMultiLine(true)
  e:SetMaxLetters(4000)
  e:SetScript("OnEscapePressed",function() d:Hide() end)
  scroll:SetScrollChild(e)
  d.scroll,d.multi=scroll,e
  d.single=CreateFrame("EditBox",nil,d,"InputBoxTemplate")
  d.single:SetSize(301,24)
  d.single:SetAutoFocus(false)
  d.single:SetScript("OnEscapePressed",function() d:Hide() end)
  d.single:SetScript("OnEnterPressed",function() d.ok:Click() end)
  local bg=d:CreateTexture(nil,"BACKGROUND",nil,1)
  bg:SetColorTexture(0,0,0,.55)
  bg:SetPoint("TOPLEFT",scroll,"TOPLEFT",-5,4)
  bg:SetPoint("BOTTOMRIGHT",scroll,"BOTTOMRIGHT",4,-4)
  d.pasteBG=bg
  d.error=uiText(d,20,-218,315,"GameFontRedSmall")
  d.error:SetWordWrap(true)
  d.error:SetHeight(60)
  d.ok=uiButton(d,17,-294,150,"Save",function()
    local db=book()
    d.listMenu:Hide()
    local list=db.lists[d.index]
    local token=d.token
    local raw=d.edit:GetText():match("^%s*(.-)%s*$")
    local function finish(amounts,err,unknown)
      if token~=d.token or not d:IsShown() then return end
      d.ok:Enable()
      d.target:Enable()
      if err then
        d.error:SetText(err)
        if unknown then
          for _,name in ipairs(unknown) do A:Print("Not found: %s",name) end
        end
        return
      end
      if amounts then add(list,amounts) end
      db.active=d.index
      d:Hide()
      if page then page.offset=0 page.start=math.max(0,db.active-13) end
      A:RefreshShopping()

    end
    if d.mode=="import" then
      d.ok:Disable()
      d.target:Disable()
      d.error:SetText("Looking up items...")
      import(raw,finish)
    elseif d.mode=="new" or d.mode=="rename" then
      if raw=="" or #raw>36 or raw:find("[|%c]") then return finish(nil,"Use a short list name") end
      for i,v in ipairs(db.lists) do
        if v.name:lower()==raw:lower() and (d.mode=="new" or i~=d.index) then return finish(nil,"Name already used") end
      end
      if d.mode=="new" then
        list={name=raw,items={}}
        table.insert(db.lists,list)
        d.index=#db.lists
      else list.name=raw end
      finish()
    elseif d.mode=="delete" then
      if #db.lists==1 then list.items={}
      else table.remove(db.lists,d.index) d.index=1 list=db.lists[1] end
      finish()
    else
      local qty=tonumber(raw)
      if not raw:match("^%d+$") or qty>999999 or qty==0 then
        return finish(nil,"Invalid quantity")
      end
      if d.mode=="edit" then
        list.items[d.id]=qty
        finish()
      elseif d.recipe then
        local amounts={}
        for id,n in pairs(d.recipe.needs) do amounts[id]=qty*n end
        finish(amounts)
      else finish({[d.id]=qty}) end
    end
  end)
  d.cancel=uiButton(d,184,-294,150,"Cancel",function() d:Hide() end)
  d.remove=uiButton(d,126,-294,102,"Delete",function()
    if d.mode~="edit" or not d:IsShown() then return end
    local db=book()
    db.lists[d.index].items[d.id]=nil
    d:Hide()
    A:RefreshShopping()
  end)
  d:SetScript("OnHide",function() d.token=nil e:ClearFocus() d.single:ClearFocus() end)
  return d
end
local function prompt(mode,title,hint,value,id,recipe)
  dialog=dialog or editor()
  local d=dialog
  local db,list=book()
  d.token,d.mode,d.index,d.id,d.recipe={},mode,db.active,id,recipe
  d.title:SetText(title)
  d.target:SetText(list.name)
  local paste,editing,deleting=mode=="import",mode=="edit",mode=="delete"
  local choose=(mode=="add" or paste) and #db.lists>1
  local top=choose and 81 or 48
  local height=deleting and 116 or top+(paste and 246 or 119)
  local function place(widget,x,y)
    widget:ClearAllPoints()
    widget:SetPoint("TOPLEFT",d,x,-y)
  end
  d:SetHeight(height)
  d.listMenu:Hide()
  d.listLabel:SetShown(choose)
  d.target:SetShown(choose)
  d.target:Enable()
  d.hint:SetText(hint)
  place(d.hint,20,top)
  d.scroll:SetShown(paste)
  d.pasteBG:SetShown(paste)
  d.single:SetShown(not paste and not deleting)
  d.edit=paste and d.multi or d.single
  if paste then
    place(d.scroll,23,top+24)
    d.scroll:SetVerticalScroll(0)
  else
    place(d.single,29,top+19)
    d.single:SetMaxLetters((editing or mode=="add") and 6 or 36)
  end
  d.error:SetText("")
  d.error:SetHeight(paste and 59 or 19)
  place(d.error,20,top+(paste and 134 or 48))
  d.ok:Enable()
  d.remove:SetShown(editing)
  d.ok:SetWidth(editing and 102 or 150)
  d.cancel:SetWidth(editing and 102 or 150)
  place(d.ok,17,height-41)
  place(d.remove,126,height-41)
  place(d.cancel,editing and 235 or 184,height-41)
  d.ok:SetText(deleting and (#db.lists==1 and "Clear" or "Delete") or "Save")
  d:Show()
  d.edit:SetText(value or "")
  if not deleting then d.edit:SetFocus() d.edit:HighlightText() end
end
function A:ShoppingPrompt(id,name,recipe)
  if recipe and (recipe.unknown>0 or not next(recipe.needs)) then return self:Print("Recipe materials incomplete.") end
  if not recipe and not id then return end
  prompt("add",name,recipe and "Crafts" or "Quantity to add","1",id,recipe)
end

local function buildTracker()
  local t=box("AHDBShoppingTracker",276,255)
  t:SetPoint("RIGHT",UIParent,"RIGHT",-32,0)
  t:SetMovable(true)
  t:RegisterForDrag("LeftButton")
  t:SetScript("OnDragStart",t.StartMoving)
  t:SetScript("OnDragStop",t.StopMovingOrSizing)
  t.title=uiText(t,16,-17,207,"GameFontNormal")
  uiButton(t,230,-11,30,"x",function() book().track=false A:RefreshShopping() end)
  t.rows={}
  for i=1,8 do
    local b=CreateFrame("Button",nil,t)
    b:SetSize(246,21)
    b:SetPoint("TOPLEFT",14,-38-(i-1)*21)
    b.name=uiText(b,3,-4,165,"GameFontHighlightSmall")
    b.qty=uiText(b,169,-4,73,"GameFontHighlightSmall","RIGHT")
    b:SetHighlightTexture("Interface/QuestFrame/UI-QuestTitleHighlight")
    b:SetScript("OnClick",function() search(b.id) end)
    t.rows[i]=b
  end
  t.total=uiText(t,16,-222,244,"GameFontNormalSmall")
  t.offset=0
  t:EnableMouseWheel(true)
  t:SetScript("OnMouseWheel",function(_,delta)
    t.offset=math.max(0,t.offset-delta)
    A:RefreshShopping()
  end)
  return t
end
function A:BuildShopping(parent,button,text,panel)
  local f=CreateFrame("Frame",nil,parent)
  page=f
  f:SetAllPoints()
  f.offset,f.start=0,0
  local rail=panel(f,13,-71,172,376)
  local body=panel(f,187,-71,618,376)
  f.new=button(f,77,-35,107,"New list",function() prompt("new","New list","Name") end)
  f.paste=button(f,195,-35,100,"Add / paste",function() prompt("import","Add items","60 Mithril Bar   /   one item per line") end)
  button(f,300,-35,85,"Rename",function() local _,l=book() prompt("rename","Rename","Name",l.name) end)
  f.remove=button(f,390,-35,85,"Delete",function()
    local db,l=book()
    prompt("delete",#db.lists==1 and "Clear list?" or "Delete list?",l.name)
  end)
  text(f,495,-40,70,"GameFontNormal"):SetText("Tracker")
  local function setMode(mode)
    book().track=mode
    A:RefreshShopping()
  end
  f.off=button(f,564,-35,54,"Off",function() setMode(false) end)
  f.track=button(f,620,-35,83,"AH only",function() setMode(true) end)
  f.always=button(f,705,-35,90,"Always",function() setMode("always") end)
  f.names={}
  for i=1,13 do
    local b=button(rail,8,-9-(i-1)*27,156,"",function(self)
      book().active=self.index
      f.offset=0
      A:RefreshShopping()
    end)
    f.names[i]=b
  end
  rail:EnableMouseWheel(true)
  rail:SetScript("OnMouseWheel",function(_,delta)
    f.start=math.max(0,f.start-delta)
    A:RefreshShopping()
  end)
  text(body,18,-14,200,"GameFontNormal"):SetText("Item")
  text(body,233,-14,105,"GameFontNormal","RIGHT"):SetText("Owned / goal")
  text(body,346,-14,72,"GameFontNormal","RIGHT"):SetText("Need")
  text(body,424,-14,117,"GameFontNormal","RIGHT"):SetText("Est. cost")
  f.rows={}
  for i=1,12 do
    local b=CreateFrame("Button",nil,body)
    b:SetSize(547,27)
    b:SetPoint("TOPLEFT",6,-34-(i-1)*27)
    b:SetHighlightTexture("Interface/QuestFrame/UI-QuestTitleHighlight")
    b.icon=b:CreateTexture(nil,"ARTWORK")
    b.icon:SetSize(22,22)
    b.icon:SetPoint("LEFT",4,0)
    b.name=text(b,32,-6,196)
    b.qty=text(b,230,-6,102,nil,"RIGHT")
    b.need=text(b,339,-6,73,nil,"RIGHT")
    b.cost=text(b,419,-6,116,"GameFontHighlightSmall","RIGHT")
    b:SetScript("OnClick",function() search(b.r.id) end)
    b.edit=button(body,556,-36-(i-1)*27,52,"Edit",function()
      prompt("edit",b.r.name,"Target quantity",tostring(b.r.target),b.r.id)
    end)
    f.rows[i]=b
  end
  body:EnableMouseWheel(true)
  body:SetScript("OnMouseWheel",function(_,delta)
    f.offset=math.max(0,f.offset-delta)
    A:RefreshShopping()
  end)
  f.total=text(f,205,-459,580,"GameFontNormal","RIGHT")
  f.empty=text(body,32,-160,550,"GameFontNormal","CENTER")
  return f
end
function A:RefreshShopping()
  local db,list=book()
  local show=db.track=="always" or (db.track and self.ahOpen)
  if not show and tracker then tracker:Hide() end
  if not show and not (page and page:IsVisible()) then return end
  local rows,total=snapshot(list)
  if page and page:IsVisible() then
    local f=page
    f.start=math.min(f.start,math.max(0,#db.lists-13))
    for i,b in ipairs(f.names) do
      b.index=i+f.start
      local l=db.lists[b.index]
      b:SetShown(l~=nil)
      if l then b:SetText(l.name) b:SetEnabled(b.index~=db.active) end
    end
    f.off:SetEnabled(not not db.track)
    f.track:SetEnabled(db.track~=true)
    f.always:SetEnabled(db.track~="always")
    f.remove:SetText(#db.lists==1 and "Clear" or "Delete")
    f.total:SetText(total)
    f.empty:SetText(#rows==0 and "Add items or paste a list" or "")
    f.offset=math.min(f.offset,math.max(0,#rows-12))
    for i,b in ipairs(f.rows) do
      local r=rows[f.offset+i]
      b.r=r
      b:SetShown(r~=nil)
      b.edit:SetShown(r~=nil)
      if r then
        b.icon:SetTexture(C_Item.GetItemIconByID(r.id) or 134400)
        b.name:SetText(r.name)
        b.qty:SetText(r.owned.." / "..r.target)
        b.need:SetText(r.needed==0 and "|cff44ff44Done|r" or r.needed)
        b.cost:SetText(r.cost==0 and "-" or r.cost and self:Money(r.cost) or "?")
      end
    end
  end
  if show then
    tracker=tracker or buildTracker()
    local t=tracker
    t:Show()
    if t.list~=list then t.offset=0 t.list=list end
    t.title:SetText(list.name)
    t.total:SetText(total)
    t.offset=math.min(t.offset,math.max(0,#rows-8))
    for i,b in ipairs(t.rows) do
      local r=rows[t.offset+i]
      b:SetShown(r~=nil)
      if r then
        b.id=r.id
        b.name:SetText(r.name)
        b.qty:SetText((r.needed==0 and "|cff44ff44" or "|cffffffff")..r.owned.."/"..r.target.."|r")
      end
    end
  end
end
function A:TrackerMode()
  local db=book()
  return db.track=="always" and "Always" or db.track and "AH only" or "Off"
end
function A:SetTrackerMode(value)
  book().track=value
  self:RefreshShopping()
end
local function refresh() A:RefreshShopping() end
A:On("BAG_UPDATE_DELAYED",refresh)
for _,event in ipairs({"LOGIN","AH_SHOW","AH_CLOSED","SCAN_DATA","SCAN_TOTALS","BROWSE_PRICES","GUILD_CACHE"}) do A:Listen(event,refresh) end
A:AddCommand("shopping",function() A:OpenShopping() end,"shopping - shopping lists")
