-- Saved market browser. No auction queries.
local _, A = ...
local win, updateSidebar, closeDetail, panel
-- Keep names and ordering across opens. Prices stay in the authoritative history.
local cache
local function price(row)
  local p,isBrowse,isGuild=A:LatestPrice(row.id,cache.house)
  row.guild=isGuild
  row.ts,row.qty,row.browse=p and p[1],p and p[4],isBrowse or nil
  row.price=p and p[2]>0 and p[2] or nil
  row.median=(not isBrowse) and p and p[3]>0 and p[3] or nil
end
local function describe(r)
  if r.loaded or cache.pending[r.id] then return end
  local name,_,q,_,_,class,_,_,_,icon=C_Item.GetItemInfo(r.id)
  if name then
    if A.RememberShoppingItem then A:RememberShoppingItem(r.id,name) end
    class=class or r.class
    if class then cache.classes[class]=true end
    r.name,r.lower,r.quality,r.class,r.icon,r.loaded=name,name:lower(),q,class,icon,true
  else
    cache.pending[r.id]=r
  end
end
local modes={"Market","Sales","Professions","Shopping List"}
local columns={
  {{"Item","name"},{"Minimum","price"},{"Median","median"},{"Supply","qty"},{"Age","ts"}},
  {{"Item","name"},{"Net","net"},{"Fees","fee"},{"Sold","qty"},{"Seen","ts"}},
  {{"Recipe","name"},{"Materials","price"},{"AH Price","sell"},{"Profit","profit"},{"Skill","tier"}}
}
local widths={232,108,108,84,72}
local count=13
local function text(parent,x,y,width,font,align)
  local l=parent:CreateFontString(nil,"OVERLAY",font or "GameFontHighlight")
  l:SetPoint("TOPLEFT",x,y)
  l:SetWidth(width)
  l:SetWordWrap(false)
  l:SetJustifyH(align or "LEFT")
  return l
end
local function button(parent,x,y,w,title,fn)
  local b=CreateFrame("Button",nil,parent,"UIPanelButtonTemplate")
  b:SetSize(w,23)
  b:SetPoint("TOPLEFT",x,y)
  b:SetText(title)
  b:SetScript("OnClick",fn)
  return b
end
local function money(n)
  return n and (n==0 and "0" or A:Money(n)) or "-"
end
local function profitText(n)
  if not n then return "-" end
  local txt=A.MoneyText and A:MoneyText(math.abs(n)) or A:Money(math.abs(n))
  if n>0 then return "|cff40ff40+"..txt.."|r" end
  if n<0 then return "|cffff4040-"..txt.."|r" end
  return txt
end
-- Seller invoices contain a display name, not an item link. Resolve only the
-- icon from the base item so random gear never acquires a misleading link.
local function saleIcon(r)
  if not r.iconID then
    local names=A.sv.shoppingNames and A.sv.shoppingNames[GetLocale()]
    local key=r.name:lower()
    local id=names and names[key]
    if not id then
      local actual,link=C_Item.GetItemInfo(r.name)
      if actual and link and actual:lower()==key then id=tonumber(link:match("item:(%d+)")) end
    end
    if not id and names then
      local base=key:match("^(.+) of .+$")
      if base then id=names[base] end
    end
    r.iconID=id
  end
  if r.iconID then
    local icon=C_Item.GetItemIconByID(r.iconID)
    if icon and icon~=134400 then return icon end
    C_Item.RequestLoadItemDataByID(r.iconID)
  end
end

local function paint(f)
  local n=#f.matches
  local pages=math.max(1,math.ceil(n/count))
  f.page=math.max(1,math.min(pages,f.page))
  f.pageText:SetText(("%d / %d"):format(f.page,pages))
  f.prev:SetEnabled(f.page>1)
  f.next:SetEnabled(f.page<pages)
  f.summary:SetText(f.mode==2 and ("%d sales   %s"):format(n,money(f.net)) or
    ("%s   %d%s"):format(A:PlayerHouse(),n,f.loading and "..." or ""))
  f.empty:SetText(n>0 and "" or (f.loading and "Loading..." or
    (#f.items>0 and "No matches" or ({"No saved prices","No sales","Open a profession first"})[f.mode])))
  for i,b in ipairs(f.rows) do
    local r=f.matches[(f.page-1)*count+i]
    if b.item~=r and GameTooltip:IsOwned(b) then GameTooltip:Hide() end
    b.item=r
    if r then
      if f.mode==1 then describe(r) price(r) end
      b.icon:SetTexture(r.icon or (f.mode==2 and saleIcon(r)) or (r.id and C_Item.GetItemIconByID(r.id)) or 134400)
      local q=r.quality and ITEM_QUALITY_COLORS[r.quality]
      b.name:SetTextColor(q and q.r or 1,q and q.g or .93,q and q.b or .78)
      b.name:SetText(r.name)
      b.val[2]:SetText(money(r.net or r.price))
      if f.mode==3 then
        b.val[3]:SetText(money(r.sell))
        b.val[4]:SetText(profitText(r.profit))
        b.val[5]:SetText(r.color or "-")
      else
        b.val[3]:SetText(money(r.fee or r.median))
        b.val[4]:SetText(r.qty or "-")
        b.val[5]:SetText(r.ts and (A:Age(r.ts)..(r.guild and " G" or r.browse and "*" or "")) or "")
      end
      b:Show()
    else b:Hide() end
  end
end
local function filter(f,reset)
  if reset then closeDetail(f) f.page=1 end
  updateSidebar(f)
  local query=f.search:GetText():lower()
  local k,desc=f.sort,f.desc
  local market=f.mode==1 and cache
  local direct=market and query=="" and not f.class and not f.quality and k=="name" and not desc
  local cutoff=f.days and GetServerTime()-f.days*86400
  local matches=direct and f.items or {}
  f.net=0
  if not direct then
    for _,r in ipairs(f.items) do
      if (not f.class or r.class==f.class) and (not f.tier or r.tier==f.tier) and (not cutoff or r.ts>=cutoff) and (not f.quality or r.quality==f.quality)
         and (query=="" or (r.lower or r.name:lower()):find(query,1,true) or tostring(r.id)==query) then
        if market and k~="name" then price(r) end
        matches[#matches+1]=r
        f.net=f.net+(r.net or 0)
      end
    end
  end
  if (not direct and not (market and cache.sorted and k=="name" and not desc))
    or (direct and not cache.sorted and not f.loading) then
    table.sort(matches,function(a,b)
      local x,y=a[k],b[k]
      if x==y then
        if k=="tier" then
          if (x or 0)>=3 then
            local ap,bp=a.profit,b.profit
            if ap~=bp then
              if ap==nil then return false end
              if bp==nil then return true end
              return ap>bp
            end
          elseif a.price~=b.price then
            return (a.price or math.huge)<(b.price or math.huge)
          end
        end
        if a.name==b.name then return (a.id or 0)<(b.id or 0) end
        return a.name<b.name
      end
      if x==nil then return false end
      if y==nil then return true end
      if desc then return x>y end
      return x<y
    end)
    if direct then cache.sorted=true end
  end
  f.matches=matches
  for i,h in ipairs(f.headers) do
    local col=columns[f.mode][i]
    if col then
      h.caption:SetText(col[1])
      h.arrow:SetShown(k==col[2])
      h.arrow:SetRotation(desc and 0 or math.pi)
      h:Show()
    else h:Hide() end
  end
  paint(f)
end

local function index(f)
  local house=A:PlayerHouse()
  local h=A:SavedHouse(house)
  h=h or {items={},daily={}}
  if not cache or cache.house~=house or cache.dirty then
    local previous=cache and cache.house==house and cache.lookup or {}
    local rows,lookup,classes={},{},{}
    for _,source in ipairs({h.items,h.daily,A.BrowsePrices and A:BrowsePrices(house) or {},A:GuildPrices(house) or {}}) do
      for id in pairs(source) do
        if type(id)=="number" and not lookup[id] then
          local row=previous[id] or {id=id,name="#"..id}
          rows[#rows+1]=row
          lookup[id]=row
          -- Class is local even on a cold item cache. Build the filters before
          -- the first paint without waiting for names and quality to load.
          if not row.class and C_Item.GetItemInfoInstant then
            local _,class=C_Item.GetItemInfoInstant(id)
            if class and class~="" then row.class=class end
          end
          if row.class then classes[row.class]=true end
        end
      end
    end
    cache={house=house,classes=classes,items=rows,lookup=lookup,pending={},cursor=1}
  end
  f.items=cache.items
  if cache.cursor>#f.items then return end
  local generation=f.generation
  f.loading=true
  local function batch()
    if not f:IsShown() or generation~=f.generation then return end
    local start=debugprofilestop()
    local limit=math.min(#f.items,cache.cursor+39)
    while cache.cursor<=limit do
      describe(f.items[cache.cursor])
      cache.cursor=cache.cursor+1
      if debugprofilestop()-start>=1 then break end
    end
    if cache.cursor<=#f.items then
      C_Timer.After(0,batch)
    else
      f.loading=false
      filter(f,false)
    end
  end
  C_Timer.After(0,batch)
end
local function selectMode(f,mode,keep)
  if not keep then closeDetail(f) end
  f.generation=f.generation+1
  f.loading=false
  f.mode=mode
  f.items={}
  if not keep then
    f.sort=({"name","ts","tier"})[mode]
    f.desc=mode==2
    f.class,f.quality=nil,nil
    f.tier,f.days,f.sideOffset=nil,nil,0
    f.qualityBtn:SetText("Quality")
    f.page=1
    f.search:SetText("")
  end
  for i,b in ipairs(f.tabs) do
    b:SetEnabled(i~=mode)
    if i==mode then
      b.fill:SetColorTexture(.32,.17,.045,1)
      b:SetBackdropBorderColor(1,.81,.34,1)
    else
      b.fill:SetColorTexture(.09,.065,.04,1)
      b:SetBackdropBorderColor(.77,.63,.4,1)
    end
    b.caption:SetTextColor(1,i==mode and 1 or .82,i==mode and 1 or .25)
  end

  for _,widget in ipairs(f.browseWidgets) do widget:SetShown(mode~=4) end
  if f.shopping then f.shopping:Hide() end
  if mode==4 then
    f.search:ClearFocus()
    f.shopping=f.shopping or A:BuildShopping(f,button,text,panel)
    f.shopping:Show()
    A:RefreshShopping()
    return
  end
  f.hint:SetShown(f.search:GetText()=="")
  f.qualityBtn:SetShown(mode==1)
  if mode==1 then index(f)
  elseif mode==2 then f.items=A:MarketSales()
  else f.items=A:MarketRecipes() end
  filter(f,false)
end
local function choose(f,key,title,btn)
  local values,seen={},{}
  for _,r in ipairs(f.items) do
    local v=r[key]
    if v and not seen[v] then values[#values+1]=v seen[v]=true end
  end
  table.sort(values)
  local function apply(v)
    f[key]=v
    btn:SetText(v and (key=="quality" and _G["ITEM_QUALITY"..v.."_DESC"] or tostring(v)) or title)
    filter(f,true)
  end
  if MenuUtil and MenuUtil.CreateContextMenu then
    MenuUtil.CreateContextMenu(btn,function(_,root)
      root:CreateButton("All",function() apply(nil) end)
      for _,value in ipairs(values) do
        local v=value
        root:CreateButton(key=="quality" and _G["ITEM_QUALITY"..v.."_DESC"] or tostring(v),function() apply(v) end)
      end
    end)
  else
    local nextValue=values[1]
    for i,v in ipairs(values) do if f[key]==v then nextValue=values[i+1] end end
    apply(nextValue)
  end
end
-- Standard portrait window, auction-style category rail and sortable columns.
local function tile(f,x,y,w,h,fn)
  local b=CreateFrame("Button",nil,f,"BackdropTemplate")
  b:SetSize(w,h)
  b:SetPoint("TOPLEFT",x,y)
  b:SetBackdrop({edgeFile="Interface/Tooltips/UI-Tooltip-Border",edgeSize=9})
  b:SetBackdropBorderColor(.62,.51,.32,1)
  b.fill=b:CreateTexture(nil,"BACKGROUND")
  b.fill:SetAllPoints()
  b.fill:SetColorTexture(.21,.16,.09,1)
  b.caption=text(b,4,-math.floor((h-12)/2),w-8,"GameFontNormalSmall","CENTER")
  b:SetHighlightTexture("Interface/QuestFrame/UI-QuestTitleHighlight")
  b:SetScript("OnClick",fn)
  return b
end
panel=function(f,x,y,w,h)
  local box=CreateFrame("Frame",nil,f,"BackdropTemplate")
  box:SetSize(w,h)
  box:SetPoint("TOPLEFT",x,y)
  box:SetBackdrop({bgFile="Interface/Buttons/WHITE8X8",edgeFile="Interface/Tooltips/UI-Tooltip-Border",
    edgeSize=12,insets={left=3,right=3,top=3,bottom=3}})
  box:SetBackdropColor(.034,.029,.022,1)
  box:SetBackdropBorderColor(.59,.52,.4,1)
  return box
end
updateSidebar=function(f)
  local key=({"class","days","tier"})[f.mode]
  local entries={{"All"}}
  if f.mode==1 then
    local names={}
    for name in pairs(cache and cache.classes or {}) do names[#names+1]=name end
    table.sort(names)
    for _,name in ipairs(names) do entries[#entries+1]={name,name} end
  elseif f.mode==2 then
    entries={{"All"},{"Last 24 hours",1},{"Last 7 days",7},{"Last 30 days",30}}
  else
    entries={{"All"},{"|cffff8040Orange|r",0},{"|cffffff00Yellow|r",1},{"|cff40ff40Green|r",2},{"|cffaaaaaaGray|r",3}}
  end
  f.railTitle:SetText(({"Categories","Sales","Difficulty"})[f.mode])
  f.sideMax=math.max(0,#entries-#f.side)
  f.sideOffset=math.min(f.sideOffset,f.sideMax)
  for i,b in ipairs(f.side) do
    local entry=entries[i+f.sideOffset]
    b:SetShown(entry~=nil)
    if entry then
      b.caption:SetText(entry[1])
      b.selected:SetShown(f[key]==entry[2])
      b:SetScript("OnClick",function() f[key]=entry[2] filter(f,true) end)
    end
  end
end

-- Details occupy the same space as the list, leaving filters and tabs available.
closeDetail=function(f)
  if not f.detailID then return end
  f.detailID=nil
  f.detail:Hide()
  f.detail.back:Hide()
  f.results:Show()
  f.prev:Show()
  f.next:Show()
  f.pageText:Show()
end

local function showDetail(f,r,link)
  if not f.detail then
    local d=CreateFrame("Frame",nil,f)
    d:SetSize(618,376)
    d:SetPoint("TOPLEFT",187,-71)
    d.back=button(f,195,-454,100,"Back",function() closeDetail(f) end)
    f.detail=d
  end
  f.detailID=r.id
  f.results:Hide()
  f.prev:Hide()
  f.next:Hide()
  f.pageText:Hide()
  f.search:ClearFocus()
  GameTooltip:Hide()
  f.detail:Show()
  f.detail.back:Show()
  A:ShowMarketGraph(r.id,link,f.detail)
end

local function build()
  local f=CreateFrame("Frame","AHDBMarketFrame",UIParent,"ButtonFrameTemplate")
  f:SetSize(818,492)
  if f.Inset then f.Inset:Hide() end
  f:SetPoint("CENTER")
  f:SetFrameStrata("HIGH")
  f:SetMovable(true)
  f:EnableMouse(true)
  f:SetClampedToScreen(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart",f.StartMoving)
  f:SetScript("OnDragStop",f.StopMovingOrSizing)
  if f.SetTitle then f:SetTitle("AHDB Reforged")
  elseif f.TitleText then f.TitleText:SetText("AHDB Reforged")
  else text(f,194,-6,430,"GameFontNormal","CENTER"):SetText("AHDB Reforged") end
  local icon="Interface/Icons/INV_Misc_Coin_01"
  if f.SetPortraitToAsset then f:SetPortraitToAsset(icon)
  elseif f.portrait then f.portrait:SetTexture(icon) end
  table.insert(UISpecialFrames,"AHDBMarketFrame")
  f:Hide()
  f.generation=0
  f.summary=text(f,533,-41,259,"GameFontNormal","RIGHT")
  f.tabs={}
  for i,title in ipairs(modes) do
    local mode=i
    local b=tile(f,18+(i-1)*105,-488,104,29,function() selectMode(f,mode) end)
    b.caption:SetFontObject(GameFontNormal)
    b.caption:SetText(title)
    f.tabs[i]=b
  end
  local rail=panel(f,13,-71,172,376)
  f.railTitle=text(rail,13,-11,145,"GameFontNormal")
  f.side={}
  for i=1,16 do
    local b=CreateFrame("Button",nil,rail)
    b:SetPoint("TOPLEFT",6,-30-(i-1)*21)
    b:SetSize(160,21)
    b.selected=b:CreateTexture(nil,"BACKGROUND")
    b.selected:SetAllPoints()
    b.selected:SetColorTexture(.75,.46,.08,.38)
    b.caption=text(b,9,-4,147,"GameFontHighlightSmall")
    b:SetHighlightTexture("Interface/QuestFrame/UI-QuestTitleHighlight")
    f.side[i]=b
  end
  rail:EnableMouseWheel(true)
  rail:SetScript("OnMouseWheel",function(_,d)
    f.sideOffset=math.max(0,math.min(f.sideMax,f.sideOffset-d))
    updateSidebar(f)
  end)
  local results=panel(f,187,-71,618,376)
  f.results=results
  f.search=CreateFrame("EditBox",nil,f,"InputBoxTemplate")
  f.search:SetSize(236,22)
  f.search:SetPoint("TOPLEFT",86,-35)
  f.search:SetAutoFocus(false)
  f.search:SetMaxLetters(100)
  f.search:SetScript("OnEscapePressed",function(b) b:ClearFocus() end)
  f.search:SetScript("OnEnterPressed",function(b) b:ClearFocus() end)
  local hint=text(f,91,-40,174,"GameFontDisableSmall")
  hint:SetText("Search")
  f.search:SetScript("OnTextChanged",function(b,user)
    hint:SetShown(b:GetText()=="")
    if user then filter(f,true) end
  end)
  local clear=button(f,327,-35,26,"x",function() f.search:SetText("") filter(f,true) end)
  f.qualityBtn=button(f,367,-35,136,"Quality",function(b) choose(f,"quality","Quality",b) end)
  f.headers={}
  local x=7
  for i,w in ipairs(widths) do
    local col=i
    f.headers[i]=tile(results,x,-6,w,23,function()
      local key=columns[f.mode][col][2]
      if f.sort==key then f.desc=not f.desc else f.desc=key=="ts" or key=="qty" or key=="profit" end
      f.sort=key
      filter(f,true)
    end)
    local arrow=f.headers[i]:CreateTexture(nil,"OVERLAY")
    arrow:SetTexture("Interface/Buttons/UI-SortArrow")
    arrow:SetTexCoord(0,1,0,0.5)
    arrow:SetSize(13,13)
    arrow:SetPoint("RIGHT",-4,0)
    f.headers[i].arrow=arrow
    x=x+w
  end
  f.empty=text(results,9,-177,600,"GameFontNormal","CENTER")
  f.rows={}
  for i=1,count do
    local b=CreateFrame("Button",nil,results)
    b:SetPoint("TOPLEFT",7,-31-(i-1)*26)
    b:SetSize(604,26)
    local stripe=b:CreateTexture(nil,"BACKGROUND")
    stripe:SetAllPoints()
    stripe:SetColorTexture(.95,.75,.35,i%2==1 and .065 or .015)
    b:SetHighlightTexture("Interface/QuestFrame/UI-QuestTitleHighlight")
    b.icon=b:CreateTexture(nil,"ARTWORK")
    b.icon:SetSize(22,22)
    b.icon:SetTexCoord(.06,.94,.06,.94)
    b.icon:SetPoint("LEFT",3,0)
    b.name=text(b,31,-6,198)
    b.val={}
    local offset=widths[1]
    for j=2,5 do
      b.val[j]=text(b,offset,-6,widths[j]-7,"GameFontHighlightSmall","RIGHT")
      offset=offset+widths[j]
    end
    b:SetScript("OnEnter",function(row)
      local r=row.item
      if r and r.id then
        GameTooltip:SetOwner(row,"ANCHOR_RIGHT")
        GameTooltip:SetItemByID(r.id)
        GameTooltip:Show()
      end
    end)
    b:SetScript("OnLeave",function(row) if GameTooltip:IsOwned(row) then GameTooltip:Hide() end end)
    b:RegisterForClicks("LeftButtonUp","RightButtonUp")
    b:SetScript("OnClick",function(row,mouse)
      local r=row.item
      if not r then return end
      if mouse=="RightButton" and f.mode~=2 then
        A:ShoppingPrompt(r.id,r.name,r.recipe)
        return
      end
      if not r.id then return end
      local link=r.link or select(2,C_Item.GetItemInfo(r.id))
      if IsShiftKeyDown() and link then ChatEdit_InsertLink(link) else showDetail(f,r,link) end
    end)
    f.rows[i]=b
  end
  local function page(delta) if f.detailID or f.mode==4 then return end f.page=f.page+delta paint(f) end
  f.prev=button(f,195,-454,100,"Previous",function() page(-1) end)
  f.next=button(f,698,-454,100,"Next",function() page(1) end)
  f.pageText=text(f,411,-459,170,"GameFontNormal","CENTER")
  f.hint=hint
  f.browseWidgets={rail,results,f.search,hint,clear,f.qualityBtn,f.summary,f.prev,f.next,f.pageText}
  f:EnableMouseWheel(true)
  f:SetScript("OnMouseWheel",function(_,d) page(d>0 and -1 or 1) end)
  f:HookScript("OnHide",function() f.generation=f.generation+1 f.search:ClearFocus() end)
  return f
end
function A:ToggleMarket()
  win=win or build()
  if win:IsShown() then win:Hide() return end
  win:Show()
  selectMode(win,1)
end
function A:OpenMarketTab(mode)
  win=win or build()
  win:Show()
  selectMode(win,mode)
end
function A:RefreshMarketTab(mode)
  if win and win:IsShown() and win.mode==mode then selectMode(win,mode,true) end
end
function A:OpenShopping() self:OpenMarketTab(4) end
SLASH_AHDBMARKET1="/ahreforged"
SlashCmdList.AHDBMARKET=function() A:ToggleMarket() end
A:AddCommand("market",function() A:ToggleMarket() end,"market - saved auction prices")
local function refresh()
  if cache then cache.dirty=true end
  if win and win:IsShown() and win.mode==1 then
    selectMode(win,1,true)
  end
end
A:Listen("GUILD_CACHE",function()
  refresh()
  if win and win:IsShown() and win.mode==3 then selectMode(win,3,true) end
end)
A:Listen("SCAN_DATA",refresh)
A:Listen("SCAN_TOTALS",refresh)
A:Listen("BROWSE_PRICES",refresh)
A:Listen("HISTORY_MERGED",function(_,id,house)
  if cache and cache.house==house and not cache.lookup[id] then cache.dirty=true end
end)
A:On("GET_ITEM_INFO_RECEIVED",function(_,id,ok)
  if ok and win and win:IsShown() and win.mode==2 then
    local icon=C_Item.GetItemIconByID(id)
    if icon then
      for _,b in ipairs(win.rows) do
        if b.item and b.item.iconID==id then b.icon:SetTexture(icon) end
      end
    end
  end
  if not cache then return end
  local r=cache.pending[id]
  if not r then return end
  cache.pending[id]=nil
  if not ok then return end
  describe(r)
  if not r.loaded then return end
  cache.sorted=false
  if not win:IsShown() or win.mode~=1 or win.loading or win.refreshing then return end
  win.refreshing=true
  C_Timer.After(1,function()
    win.refreshing=nil
    if win:IsShown() and win.mode==1 and not win.loading then filter(win,false) end
  end)
end)
