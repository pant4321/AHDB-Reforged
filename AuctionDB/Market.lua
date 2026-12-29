-- Saved market browser. No auction queries.
local _, A = ...
local win
-- Keep names and ordering across opens. Prices stay in the authoritative history.
local cache
local function price(row)
  local p=A:LastPrice(row.id,cache.house)
  row.ts,row.qty=p and p[1],p and p[4]
  row.price=p and p[2]>0 and p[2] or nil
  row.median=p and p[3]>0 and p[3] or nil
end
local function describe(r)
  if r.loaded or cache.pending[r.id] then return end
  local name,_,q,_,_,class,_,_,_,icon=C_Item.GetItemInfo(r.id)
  if name then
    r.name,r.lower,r.quality,r.class,r.icon,r.loaded=name,name:lower(),q,class,icon,true
  else
    cache.pending[r.id]=r
  end
end
local modes={"Market","Sales","Professions"}
local columns={
  {{"Item","name"},{"Minimum","price"},{"Median","median"},{"Supply","qty"},{"Age","ts"}},
  {{"Item","name"},{"Net","net"},{"Fees","fee"},{"Sold","qty"},{"Seen","ts"}},
  {{"Recipe","name"},{"Materials","price"},{"Missing","missing"},{"Skill","tier"}}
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
      b.icon:SetTexture(r.icon or (r.id and C_Item.GetItemIconByID(r.id)) or 134400)
      local q=r.quality and ITEM_QUALITY_COLORS[r.quality]
      b.name:SetTextColor(q and q.r or 1,q and q.g or .93,q and q.b or .78)
      b.name:SetText(r.name)
      b.val[2]:SetText(money(r.net or r.price))
      b.val[3]:SetText(money(r.fee or r.median or r.missing))
      b.val[4]:SetText(r.color or r.qty or "-")
      b.val[5]:SetText(r.ts and A:Age(r.ts) or "")
      b:Show()
    else b:Hide() end
  end
end
local function filter(f,reset)
  if reset then f.page=1 end
  local query=f.search:GetText():lower()
  local k,desc=f.sort,f.desc
  local market=f.mode==1 and cache
  local direct=market and query=="" and not f.class and not f.quality and k=="name" and not desc
  local matches=direct and f.items or {}
  f.net=0
  if not direct then
    for _,r in ipairs(f.items) do
      if (not f.class or r.class==f.class) and (not f.quality or r.quality==f.quality)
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
        if k=="tier" and a.price~=b.price then return (a.price or math.huge)<(b.price or math.huge) end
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
      h:SetText(col[1]..(k==col[2] and (desc and " v" or " ^") or ""))
      h:Show()
    else h:Hide() end
  end
  paint(f)
end

local function index(f)
  local house=A:PlayerHouse()
  local h=A:SavedHouse(house)
  if not h then cache=nil return end
  if not cache or cache.house~=house or cache.dirty then
    local previous=cache and cache.house==house and cache.lookup or {}
    local rows,lookup={},{}
    for _,source in ipairs({h.items,h.daily}) do
      for id in pairs(source) do
        if type(id)=="number" and not lookup[id] then
          local row=previous[id] or {id=id,name="#"..id}
          rows[#rows+1]=row
          lookup[id]=row
        end
      end
    end
    cache={house=house,items=rows,lookup=lookup,pending={},cursor=1}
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
  f.generation=f.generation+1
  f.loading=false
  f.mode=mode
  f.items={}
  if not keep then
    f.sort=({"name","ts","tier"})[mode]
    f.desc=mode==2
    f.class,f.quality=nil,nil
    f.classBtn:SetText("Category")
    f.qualityBtn:SetText("Quality")
    f.page=1
    f.search:SetText("")
  end
  for i,b in ipairs(f.tabs) do b:SetEnabled(i~=mode) end
  f.classBtn:SetShown(mode==1)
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
local function build()
  local f=CreateFrame("Frame","AHDBMarketFrame",UIParent,"BackdropTemplate")
  f:SetSize(650,510)
  f:SetPoint("CENTER")
  f:SetFrameStrata("HIGH")
  f:SetMovable(true)
  f:EnableMouse(true)
  f:SetClampedToScreen(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart",f.StartMoving)
  f:SetScript("OnDragStop",f.StopMovingOrSizing)
  local bg=f:CreateTexture(nil,"BACKGROUND")
  bg:SetPoint("TOPLEFT",7,-7)
  bg:SetPoint("BOTTOMRIGHT",-7,7)
  bg:SetColorTexture(.051,.042,.031,1)
  f:SetBackdrop({edgeFile="Interface/DialogFrame/UI-DialogBox-Border",edgeSize=24})
  table.insert(UISpecialFrames,"AHDBMarketFrame")
  f:Hide()
  f.generation=0
  local close=CreateFrame("Button",nil,f,"UIPanelCloseButton")
  close:SetPoint("TOPRIGHT",-4,-5)
  text(f,23,-20,270,"GameFontNormalLarge"):SetText("Auction Database")
  f.summary=text(f,300,-22,300,"GameFontNormal","RIGHT")
  f.tabs={}
  for i,title in ipairs(modes) do
    local mode=i
    f.tabs[i]=button(f,21+(i-1)*111,-46,109,title,function() selectMode(f,mode) end)
  end
  f.search=CreateFrame("EditBox",nil,f,"InputBoxTemplate")
  f.search:SetSize(215,22)
  f.search:SetPoint("TOPLEFT",370,-46)
  f.search:SetAutoFocus(false)
  f.search:SetMaxLetters(100)
  f.search:SetScript("OnEscapePressed",function(b) b:ClearFocus() end)
  f.search:SetScript("OnEnterPressed",function(b) b:ClearFocus() end)
  local hint=text(f,374,-51,174,"GameFontDisableSmall")
  hint:SetText("Search")
  f.search:SetScript("OnTextChanged",function(b,user)
    hint:SetShown(b:GetText()=="")
    if user then filter(f,true) end
  end)
  button(f,593,-46,33,"x",function() f.search:SetText("") filter(f,true) end)
  f.classBtn=button(f,21,-74,155,"Category",function(b) choose(f,"class","Category",b) end)
  f.qualityBtn=button(f,179,-74,113,"Quality",function(b) choose(f,"quality","Quality",b) end)
  f.headers={}
  local x=22
  for i,w in ipairs(widths) do
    local col=i
    f.headers[i]=button(f,x,-102,w,"",function()
      local key=columns[f.mode][col][2]
      if f.sort==key then f.desc=not f.desc else f.desc=key=="ts" or key=="qty" end
      f.sort=key
      filter(f,true)
    end)
    x=x+w
  end
  f.empty=text(f,25,-213,600,"GameFontNormal","CENTER")
  f.rows={}
  for i=1,count do
    local b=CreateFrame("Button",nil,f)
    b:SetPoint("TOPLEFT",22,-127-(i-1)*26)
    b:SetSize(604,26)
    local stripe=b:CreateTexture(nil,"BACKGROUND")
    stripe:SetAllPoints()
    stripe:SetColorTexture(.95,.75,.35,i%2==1 and .065 or .015)
    b:SetHighlightTexture("Interface/QuestFrame/UI-QuestTitleHighlight")
    b.icon=b:CreateTexture(nil,"ARTWORK")
    b.icon:SetSize(22,22)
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
    b:SetScript("OnClick",function(row)
      local r=row.item
      if not r or not r.id then return end
      local link=r.link or select(2,C_Item.GetItemInfo(r.id))
      if IsShiftKeyDown() and link then ChatEdit_InsertLink(link) else A:ShowItem(r.id,link) end
    end)
    f.rows[i]=b
  end
  local function page(delta) f.page=f.page+delta paint(f) end
  f.prev=button(f,22,-470,100,"Previous",function() page(-1) end)
  f.next=button(f,526,-470,100,"Next",function() page(1) end)
  f.pageText=text(f,240,-475,170,"GameFontNormal","CENTER")
  f:EnableMouseWheel(true)
  f:SetScript("OnMouseWheel",function(_,d) page(d>0 and -1 or 1) end)
  f:SetScript("OnHide",function() f.generation=f.generation+1 f.search:ClearFocus() end)
  return f
end
function A:ToggleMarket()
  win=win or build()
  if win:IsShown() then win:Hide() return end
  win:Show()
  selectMode(win,1)
end
SLASH_AHDBMARKET1="/ah"
SlashCmdList.AHDBMARKET=function() A:ToggleMarket() end
A:AddCommand("market",function() A:ToggleMarket() end,"market - saved auction prices")
local function refresh()
  if cache then cache.dirty=true end
  if win and win:IsShown() and win.mode==1 then selectMode(win,1,true) end
end
A:Listen("SCAN_DATA",refresh)
A:Listen("SCAN_TOTALS",refresh)
A:Listen("HISTORY_MERGED",function(_,id,house)
  if cache and cache.house==house and not cache.lookup[id] then cache.dirty=true end
end)
A:On("GET_ITEM_INFO_RECEIVED",function(_,id,ok)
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
