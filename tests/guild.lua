-- Two isolated clients, using real Comm.lua framing, dispatch and queues.
local now,wire=100000,{}
local function client(name,stamp)
  local timers={}
  local env=setmetatable({
    GetTime=function() return now end, GetServerTime=function() return now end,
    IsInGuild=function() return true end,GetGuildInfo=function() return "Guild" end,
    AuctionDBForeverChar={},Enum={SendAddonMessageResult={Success=0,AddonMessageThrottle=1}},
    C_Timer={After=function(delay,fn) timers[#timers+1]={delay,fn} end},
    C_ChatInfo={SendAddonMessage=function(prefix,text,channel,to)
      wire[#wire+1]={name,text,channel,to}
      return 0
    end}
  },{__index=_G})
  local a={myName=name,stamp=stamp,env=env,trusted={},events={},listeners={},B36=tostring}
  function a:On(k,fn) self.events[k]=fn end
  function a:Listen(k,fn) self.listeners[k]=fn end
  function a:Fire(k,...) if self.listeners[k] then self.listeners[k](self,...) end end
  function a:AddCommand() end
  function a:Debug() end
  function a:PlayerHouse() return "Alliance" end
  function a:HouseKey(h) return "rp "..h end
  function a:SavedHouse() return {scans={{self.stamp}}} end
  function a:LastPrice(id) if id==123 then return {self.stamp,100,150,9} end end
  a.LatestPrice=a.LastPrice
  function a:enable(value)
    env.AuctionDBForeverChar.guildPrices=value
    self:Fire("OPTION_CHANGED","guildPrices")
  end
  function a:receive(m) self.events.CHAT_MSG_ADDON(self,"AHDB",m[2],m[3],m[1]) end
  function a:pump()
    for i,t in ipairs(timers) do
      if t[1]==0.25 then table.remove(timers,i) t[2]() return end
    end
  end
  for _,file in ipairs({"Comm","Guild"}) do
    setfenv(assert(loadfile("AuctionDB/"..file..".lua")),env)("AuctionDB",a)
  end
  return a
end
local a,b=client("Alice",99000),client("Bob",99900)
a:enable(false)
assert(#wire==0)
a:enable(true)
b:enable(true)
assert(#wire==2 and wire[1][3]=="GUILD")
a:receive(wire[2])
b:receive(wire[1])
a:pump()
b:pump()
a:receive({"Other","P;0;1/1;1,rp Alliance,99500,0","GUILD"})
a:receive({"Wrong","P;0;1/1;1,rp Horde,99999,0","GUILD"})
a:receive({"Unknown","P;0;1/1;1,rp Alliance,99999,0","PARTY"})
assert(not a:GuildQuote(123))
assert(#wire==3 and wire[3][4]=="Bob" and wire[3][3]=="WHISPER")
b:receive({"Stranger",wire[3][2],"WHISPER"})
b:receive({"Alice","Q;1;1/1;123,Alliance:0:1","WHISPER"})
assert(#wire==3 and not next(b.peers))
b:receive(wire[3])
assert(#wire==4 and wire[4][4]=="Alice")
a:receive({"Other",wire[4][2],"WHISPER"})
a:receive({"Bob",wire[4][2]:gsub("100,150","200,100"),"WHISPER"})
assert(not a:GuildQuote(123))
a:receive(wire[4])
local p=a:GuildQuote(123)
assert(p[1]==99900 and p[2]==100 and p[3]==150 and p[4]==9)
assert(not next(a.peers) and a:LastPrice(123)[1]==99000)
a.stamp=99950
assert(not a:GuildQuote(123))
a.stamp=99000
now=now+2
a:GuildQuote(456)
a:enable(false)
a:pump()
assert(#wire==4 and not a:GuildQuote(123))
now=now+181
b:receive(wire[3])
b:pump()
assert(#wire==4)
print("guild network checks passed")
assert(a:GuildStatus()=="Disabled")
local c=client("Claire",99000)
local joined=false
c.env.IsInGuild=function() return joined end
function c:Age(ts) return tostring(now-ts).."s" end
c:enable(true)
assert(c:GuildStatus()=="Waiting for guild" and #wire==4)
joined=true
c.events.PLAYER_GUILD_UPDATE()
assert(#wire==5 and c:GuildStatus():find("No guildmates"))
c:receive(wire[2])
local status,latest=c:GuildStatus()
assert(status:find("1 guildmate$") and latest:find("Last scan"))
joined=false
c.events.PLAYER_GUILD_UPDATE()
assert(c:GuildStatus()=="Waiting for guild")
joined=true
c.events.PLAYER_GUILD_UPDATE()
assert(c:GuildStatus():find("No guildmates"))
print("guild status checks passed")
