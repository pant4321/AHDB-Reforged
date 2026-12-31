local _,A=...
local function sectionID(id)
  local class=select(6,C_Item.GetItemInfoInstant(id))
  if class==7 then return 1 end
  if class==0 then return 2 end
  if class==2 or class==4 then return 4 end
  return 3
end
function A:EncodeGuildSections(source,quick,ts,corrected,published,sections)
  -- Quick sections use a zero median difference on the wire. Only the
  -- minimum and supply are exposed to price consumers.
  local groups,out,i={},{},0
  for id,p in pairs(source) do
    local k=sectionID(id)
    if p[2]>0 and p[4]>0 and not (quick and k==4) then
      if quick then k=k+4 end
      groups[k]=groups[k] or {}
      groups[k][id]=quick and {ts,p[2],p[2],p[4]} or p
    end
    i=i+1
    A:CachePause(i)
  end
  for k,rows in pairs(groups) do
    local base=published[k]
    if sections[k] and (not base or sections[k].ts>base.ts) then base=sections[k] end
    if base and (base.ts>ts or (base.ts==ts and (corrected or 0)<=base.corrected)) then base=nil end
    local s=A:EncodeMarket(rows,base)
    s.ts,s.corrected,s.section=ts,corrected or 0,k
    out[k]=s
  end
  return out
end

function A:MergeGuildSections(sections,fresh)
  local merged={}
  local function include(snapshot,quick)
    if not snapshot or not fresh(snapshot.ts) then return end
    for id,p in pairs(snapshot.rows) do
      if not merged[id] or merged[id][1]<p[1] then
        merged[id]=quick and {p[1],p[2],0,p[4]} or p
      end
    end
  end
  for k=1,7 do include(sections[k],k>4) end
  return merged
end
