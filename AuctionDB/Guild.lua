-- Guild discovery uses the guild channel. Only single-item quotes use whispers.
-- Guild members never enter the trusted history or live-search handlers.
local _, A = ...
local peers, quotes, pending, tried = {}, {}, {}, {}
local scope, nextAsk, nextReply, nextHello, scheduled = nil, 0, 0, 0, false
local MAX_AGE, LEASE = 86400, 180

local function current()
  if not A.myName or not AuctionDBForeverChar.guildPrices or not IsInGuild() then return end
  local guild = GetGuildInfo("player")
  if guild then return guild .. ":" .. A:HouseKey(A:PlayerHouse()) end
end

local function scan()
  local h = A:SavedHouse(A:PlayerHouse())
  local last = h and h.scans[#h.scans]
  local ts = last and last[1] or 0
  return ts >= GetServerTime()-MAX_AGE and ts or 0
end

local function announce(ask)
  if not scope or current() ~= scope then return end
  nextHello = GetTime()+10
  A:SendGroup("GUILD", "P", ("1,%s,%d,%d"):format(A:HouseKey(A:PlayerHouse()),scan(),ask and 1 or 0),
              "guild price availability", scope)
end

local function sync()
  local key = current()
  if scope == key then return end
  scope = key
  peers, quotes, pending, tried = {}, {}, {}, {}
  if scope then announce(true) end
end

function A:GuildSendAllowed(key, to)
  if not key or key ~= scope or current() ~= scope then return false end
  return not to or (peers[to] and peers[to].expires > GetTime())
end

A:OnGroupMessage("P", function(self, sender, channel, payload)
  if channel ~= "GUILD" or not scope or scope ~= current() or sender == self.myName then return end
  local house, ts, ask = payload:match("^1,([^,]+),(%d+),([01])$")
  ts = tonumber(ts)
  if house ~= self:HouseKey(self:PlayerHouse()) or ts > GetServerTime() then return end
  local old = peers[sender]
  peers[sender] = {ts=ts, expires=GetTime()+LEASE, reply=old and old.reply or 0}
  if ask == "1" and not scheduled then
    scheduled = true
    C_Timer.After(math.max(0,nextHello-GetTime())+math.random()*3,function()
      scheduled = false
      announce(false)
    end)
  end
end)

local function send(to, kind, token, payload)
  A:Send(to, kind, token, payload, "guild item price", scope)
end

function A:GuildMessage(sender, kind, token, payload)
  if not self:GuildSendAllowed(scope,sender) or not token:match("^%w+$") or #token>12 then return end
  local peer, now = peers[sender], GetTime()
  if kind == "U" then
    if not payload:match("^%d+$") or #payload>8 or now<peer.reply or now<nextReply then return end
    local id = tonumber(payload)
    if id<1 then return end
    peer.reply, nextReply = now+0.8, now+0.3
    local p = self:LastPrice(id,self:PlayerHouse())
    if not p or p[1]~=scan() or p[1]==0 or p[2]<=0 then return end
    send(sender,"V",token,("%d,%d,%.0f,%.0f,%d"):format(id,p[1],p[2],p[3],p[4]))
  elseif kind == "V" then
    local q = pending[token]
    if not q or q.name~=sender or now>q.expires then return end
    local id,ts,low,med,qty=payload:match("^(%d+),(%d+),(%d+),(%d+),(%d+)$")
    id,ts,low,med,qty=tonumber(id),tonumber(ts),tonumber(low),tonumber(med),tonumber(qty)
    if id~=q.id or ts~=q.ts or ts~=peer.ts or ts<GetServerTime()-MAX_AGE or
       low<1 or med<low or med>1000000000000 or qty<1 or qty>1000000000 then return end
    pending[token]=nil
    local old=quotes[id]
    if old and old[1]>=ts then return end
    quotes[id]={ts,low,med,qty}
    self:Fire("GUILD_QUOTE",id)
  end
end

local deferred
function A:GuildQuote(id)
  if not scope or current()~=scope then return end
  local now, cutoff = GetTime(), GetServerTime()-MAX_AGE
  local p = self:LatestPrice(id,self:PlayerHouse())
  local best = math.max(cutoff,p and p[1] or 0,scan())
  local quote=quotes[id]
  if quote and quote[1]>best then best=quote[1] else quote=nil end
  if now<nextAsk and not tried[id] and not deferred then
    -- If the cursor crosses several items, only retry the one still hovered.
    deferred=true
    C_Timer.After(nextAsk-now+0.05,function()
      deferred=nil
      if not scope or not GameTooltip:IsShown() then return end
      local _,_,shown=GameTooltip:GetItem()
      if shown then self:Fire("GUILD_QUOTE",shown) end
    end)
  elseif now>=nextAsk and (not tried[id] or tried[id]<=now) then
    local name
    for who,peer in pairs(peers) do
      if peer.expires>now and peer.ts>best then name,best=who,peer.ts end
    end
    if name then
      nextAsk, tried[id] = now+1, now+15
      local token=self:NewMessageID()
      pending[token]={name=name,id=id,ts=best,expires=now+10}
      send(name,"U",token,tostring(id))
    end
  end
  return quote
end

local function upkeep()
  sync()
  local now=GetTime()
  for name,p in pairs(peers) do if p.expires<=now then peers[name]=nil end end
  for k,q in pairs(pending) do if q.expires<=now then pending[k]=nil end end
  for id,t in pairs(tried) do if t<=now then tried[id]=nil end end
  for id,p in pairs(quotes) do if p[1]<GetServerTime()-MAX_AGE then quotes[id]=nil end end
  if scope and now>=nextHello then announce(false) end
  C_Timer.After(90,upkeep)
end
A:Listen("LOGIN",function() C_Timer.After(4,upkeep) end)
A:On("PLAYER_GUILD_UPDATE",sync)
A:Listen("SCAN_DATA",function() announce(false) end)
A:Listen("OPTION_CHANGED",function(_,key) if key=="guildPrices" then sync() end end)
function A:GuildStatus()
  if not AuctionDBForeverChar.guildPrices then return "Disabled" end
  if not IsInGuild() then return "Waiting for guild" end
  if not scope or scope~=current() then return "Looking for guildmates..." end
  local count,best=0,0
  for _,p in pairs(peers) do
    if p.expires>GetTime() then count=count+1 best=math.max(best,p.ts) end
  end
  if count==0 then return "On  -  No guildmates found yet" end
  local status=("Connected  -  %d guildmate%s"):format(count,count==1 and "" or "s")
  local latest=best>GetServerTime()-MAX_AGE and "Last scan "..self:Age(best).." ago" or "No scans in the last 24 hours"
  return status,latest
end

A:AddCommand("guild",function(self,rest)
  if rest~="" then
    local value=self:ParseOnOff(rest,AuctionDBForeverChar.guildPrices)
    if value==nil then return self:Print("Use /ahdb guild [on|off]") end
    self:SetOption("guildPrices",value)
  end
  sync()
  local status,latest=self:GuildStatus()
  self:Print("Guild prices   "..status..(latest and "   "..latest or ""))
end,"guild [on|off] - share prices or check guild status")
