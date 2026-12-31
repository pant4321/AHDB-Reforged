local _,A=...
local SECTION_WIDTH=210
local labels={"Trade goods","Consumables","Other","Equipment","Quick trade","Quick consumables","Quick other"}
local function length(data)
  return data and math.ceil(#data/SECTION_WIDTH) or 0
end
-- A fixed 15-byte header encodes to 20 printable characters, leaving 210
-- bytes in the existing 230-byte envelope. The section byte also identifies protocol 4.
local function word(n)
  return string.char(math.floor(n/16777216)%256,math.floor(n/65536)%256,math.floor(n/256)%256,n%256)
end
local function numberAt(raw,pos)
  local a,b,c,d=raw:byte(pos,pos+3)
  return ((a*256+b)*256+c)*256+d
end
local function packet(s,base,i,part)
  local header=word(s.ts)..word(s.hash)..word(base)..string.char(64+s.section,math.floor(i/256),i%256)
  return C_EncodingUtil.EncodeBase64(header)..part
end
local function readPacket(s,payload)
  local head=payload:sub(1,20)
  if #payload<=20 or head:find("[^%w+/]") then return end
  local ok,raw=pcall(C_EncodingUtil.DecodeBase64,head)
  if not ok or type(raw)~="string" or #raw~=15 or raw:byte(13)~=64+s.section then return end
  return numberAt(raw,1),numberAt(raw,5),numberAt(raw,9),raw:byte(14)*256+raw:byte(15),payload:sub(21)
end

local function partialMatch(p,s,scope)
  return p and p.scope==scope and p.name==s.name and (not p.guid or not s.guid or p.guid==s.guid) and p.ts==s.ts and p.hash==s.hash
    and p.section==s.section and p.n==s.n and p.baseID==s.baseID
end
local function resume(s,scope)
  local p=AuctionDBForeverChar.guildPartial
  if not partialMatch(p,s,scope) or type(p.parts)~="table" then return end
  s.guid=s.guid or p.guid
  AuctionDBForeverChar.guildPartial=nil
  local width=SECTION_WIDTH
  for i=1,s.n do
    local data=p.parts[i]
    if type(data)=="string" and #data>0 and #data<=width and (i==s.n or #data==width)
       and not data:find("[^%w%./+=]") and s.got<s.n-1 then
      s.resumedBytes=(s.resumedBytes or 0)+#data
      s.parts[i]=data
      s.got=s.got+1
    end
  end
  while s.parts[s.missing] do s.missing=s.missing+1 end
  s.resumed=s.got
end

local function choose(remote,incoming,wanted,now)
  local best
  local function priority(p)
    return p.section>4 and p.section-4 or p.section+3
  end
  local function consider(p)
    if not wanted(p) or (p.blocked and p.blocked>now) then return end
    if not best or priority(p)<priority(best) or (priority(p)==priority(best) and
       (p.ts>best.ts or (p.ts==best.ts and (p.corrected>best.corrected or
       (p.corrected==best.corrected and p.name<best.name))))) then best=p end
  end
  local newest={}
  for _,list in pairs(remote) do
    for k,p in pairs(list) do
      if k<=4 and p.expires>now and not (p.blocked and p.blocked>now) then
        newest[k]=math.max(newest[k] or 0,p.ts)
      end
    end
  end
  for name,list in pairs(remote) do
    for k,p in pairs(list) do
      if p.expires<=now then list[k]=nil
      else
        if k<=4 or (newest[k-4] or 0)<p.ts then consider(p) end
      end
    end
    if not next(list) then remote[name]=nil end
  end
  local active=incoming and (remote[incoming.name] or {})[incoming.section]
  if active and wanted(active) and active.ts==incoming.ts and active.hash==incoming.hash and active.corrected==incoming.corrected
     and incoming.got>=incoming.n*.75 and now-(incoming.progress or 0)<6 then best=active end
  return best
end

A.GuildSync={width=SECTION_WIDTH,labels=labels,length=length,packet=packet,
  readPacket=readPacket,resume=resume,choose=choose}
