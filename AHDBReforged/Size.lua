-- The client limits distinct constants in SavedVariables. Pack only at the save boundary.
-- Price lookups and graphs keep using the original tables and never decompress on hover.
local _, ADB = ...

local LIMIT = 262143
local BUDGET = 250000

-- Constants of the saved file, as luac counts them (array parts are written without their keys).
local function countConstants(sv)
  local strings, numbers, n = {}, {}, 0
  local function add(v)
    if type(v) == "string" then
      if not strings[v] then
        strings[v] = true
        n = n + 1
      end
    elseif type(v) == "number" then
      if not numbers[v] then
        numbers[v] = true
        n = n + 1
      end
    end
  end
  local function walk(t)
    local len = #t
    for k, v in pairs(t) do
      if type(k) ~= "number" or k < 1 or k > len or k % 1 ~= 0 then add(k) end
      if type(v) == "table" then
        walk(v)
      else
        add(v)
      end
    end
  end
  walk(sv)
  return n
end

-- Drops the item DB entries no kept scan uses: each is 2 constants in the saved file, and WoW can't load one with more
-- than 262143 (#80).
local function pruneItemDB(idb, ah)
  local used = {}
  for _, scan in ipairs(ah) do for part in (scan.data or ""):gmatch("%S+") do used[part:match("^[^!]+")] = true end end
  local count, infoCount = 0, 0
  for key, value in pairs(idb) do
    if not key:match("^_.*_$") then
      if used[key] then
        count = count + 1
        if value:sub(1, 1) ~= "|" then infoCount = infoCount + 1 end
      else
        idb[key] = nil
      end
    end
  end
  idb._count_, idb._infoCount_ = count, infoCount
end

-- Drops the oldest recorded scans until under budget, returns the new estimated total and the number dropped.
local function dropScans(self, total)
  local ah, idb = self.sv.ah, self.sv.itemDB_2
  if not ah or #ah == 0 or not idb then return total, 0 end
  local refs = {}
  local function keys(scan, fn) for part in (scan.data or ""):gmatch("%S+") do fn(part:match("^[^!]+")) end end
  for _, scan in ipairs(ah) do keys(scan, function(k) refs[k] = (refs[k] or 0) + 1 end) end
  local dropped = 0
  while total > BUDGET and #ah > 0 do
    local scan = table.remove(ah, 1)
    dropped = dropped + 1
    total = total - 1 -- its data (the other fields are mostly shared)
    keys(scan, function(k)
      refs[k] = refs[k] - 1
      if refs[k] == 0 and idb[k] then total = total - 2 end -- the item DB entry's key and value
    end)
  end
  pruneItemDB(idb,ah)
  return total, dropped
end


local function copy(t)
  local out={}
  for k,v in pairs(t) do out[k]=v end
  return out
end

-- One tagged string per block. The key prefix distinguishes item IDs from suffix keys.
local codec=C_EncodingUtil
local function compress(raw)
  local bin=codec.CompressString(raw)
  local text=codec.EncodeBase64(bin)
  if #text<#raw and codec.DecompressString(codec.DecodeBase64(text))==raw then return text end
end

local function pack(rows,stats)
  local blocks,parts,bytes={}, {},0
  local function flush()
    if #parts==0 then return end
    local raw=table.concat(parts,"|")
    local encoded
    if stats.compress then
      local ok,result=pcall(compress,raw)
      if ok then encoded=result else stats.compress=false end
    end
    blocks[#blocks+1]=encoded and ("Z"..encoded) or ("R"..raw)
    stats.blocks=stats.blocks+1
    if encoded then stats.compressed=stats.compressed+1 end
    stats.bytes=stats.bytes+#blocks[#blocks]
    parts,bytes={},0
  end
  local count=0
  for id,value in pairs(rows) do
    local key=type(id)=="number" and ("N"..id) or ("S"..id)
    assert(not key:find("[=|]") and not value:find("|",1,true),"invalid history delimiter")
    local row=key.."="..value
    if #parts>=128 or bytes+#row>65536 then flush() end
    parts[#parts+1]=row
    bytes=bytes+#row+1
    count=count+1
  end
  flush()
  return {count=count,blocks=blocks}
end

local function unpackRows(data)
  local rows,count={},0
  for _,block in ipairs(data.blocks) do
    local flag,raw=block:sub(1,1),block:sub(2)
    if flag=="Z" then
      assert(codec and codec.DecompressString and codec.DecodeBase64,"compression API unavailable")
      raw=codec.DecompressString(codec.DecodeBase64(raw))
    else assert(flag=="R","unknown history encoding") end
    for row in raw:gmatch("[^|]+") do
      local kind,key,value=row:match("^([NS])([^=]+)=(.*)$")
      if kind=="N" then key=tonumber(key) end
      assert(key and not rows[key],"invalid or duplicate history key")
      rows[key]=value
      count=count+1
    end
  end
  assert(count==data.count,"incomplete history")
  return rows
end

function ADB:DecodeHistory(sv)
  if not sv.packedVersion then return sv end
  assert(sv.packedVersion==1,"unknown history version")
  local live=copy(sv)
  live.houses={}
  for name,h in pairs(sv.houses) do
    local house=copy(h)
    house.items=unpackRows(h.packedItems)
    house.daily=unpackRows(h.packedDaily)
    house.packedItems,house.packedDaily=nil,nil
    live.houses[name]=house
  end
  live.packedVersion=nil
  return live
end

function ADB:EncodeHistory()
  local out=copy(self.sv)
  local stats={blocks=0,bytes=0,compressed=0,compress=codec and codec.CompressString and
    codec.DecompressString and codec.EncodeBase64 and codec.DecodeBase64 and true or false}
  out.houses={}
  out.packedVersion=1
  for name,h in pairs(self.sv.houses) do
    local house=copy(h)
    house.packedItems=pack(h.items,stats)
    house.packedDaily=pack(h.daily,stats)
    house.items,house.daily=nil,nil
    out.houses[name]=house
  end
  return out,stats
end

-- Keep the original on-disk representation available until a replacement is ready.
local original
function ADB:OpenHistory(sv)
  self.newDatabase=not next(sv) and not self.lost
  original=sv
  local ok,live=pcall(self.DecodeHistory,self,sv)
  if ok then return live end
  self.storageFailed=true
  self:Print("History could not be opened (%s). Original save protected. Session changes will not persist.",tostring(live))
  return {}
end

function ADB:FitSavedData()
  -- Only the serialized size matters, never the live count.
  if self.storageFailed then return end
  if self.legacyExport and countConstants(self.sv)<=BUDGET then return self.sv end
  local ok,out,stats=pcall(self.EncodeHistory,self)
  if not ok then
    self:Print("History packing failed: %s",tostring(out))
    return
  end
  local total=countConstants(out)
  if total>BUDGET and out.ah then
    dropScans(self,total)
    out.ah,out.itemDB_2=self.sv.ah,self.sv.itemDB_2
    total=countConstants(out)
  end
  if total>LIMIT-100 then
    self:Print("Save exceeds safe size. Keeping prior history.")
    return
  end
  if self.Detail then self:Detail("saved data: %d constants, %d/%d compressed blocks, %d KB history",total,
    stats.compressed,stats.blocks,math.floor(stats.bytes/1024)) end
  return out
end

ADB:On("PLAYER_LOGOUT",function(self)
  if self.storageFailed then return end
  local ok,out=pcall(self.FitSavedData,self)
  if ok and out then
    AuctionDBForeverSaved=out
  elseif countConstants(self.sv)<=BUDGET then
    AuctionDBForeverSaved=self.sv
  elseif original then
    AuctionDBForeverSaved=original
  end
end)

function ADB:StorageSummary()
  if self.storageFailed then return "Read failure" end
  if not original then return "Unavailable" end
  if self.lost then return "Save failed to load" end
  if self.newDatabase then return "New database (first save pending)" end
  if not original.packedVersion then return "Legacy (migration pending)" end
  local bytes,compressed,n=0,0,0
  for _,h in pairs(original.houses) do
    for _,field in ipairs({h.packedItems,h.packedDaily}) do
      for _,v in ipairs(field.blocks) do
        bytes=bytes+#v
        n=n+1
        if v:sub(1,1)=="Z" then compressed=compressed+1 end
      end
    end
  end
  return ("%.1f MiB history, %d/%d compressed, %.1f%% capacity used"):format(
    bytes/1048576,compressed,n,100*countConstants(original)/LIMIT)
end

-- One-shot export for rollback. Recheck the budget when the client actually saves.
ADB:AddCommand("storage",function(self,rest)
  if self.storageFailed then return self:Print("Storage unavailable. Original save protected.") end
  if rest=="legacy" then
    if countConstants(self.sv)>BUDGET then return self:Print("Too large for safe legacy export.") end
    self.legacyExport=true
    return self:Print("Legacy export requested. Exit WoW now, then back up AHDBReforged.lua before switching versions.")
  end
  if rest=="packed" then self.legacyExport=nil end
  if not original or not original.packedVersion then
    return self:Print("%s. Next save: %s",self:StorageSummary(),self.legacyExport and "legacy" or "packed")
  end
  self:Print("Loaded history: %s. Next save: %s",self:StorageSummary(),
    self.legacyExport and "legacy" or "packed")
end,"storage [legacy|packed] - inspect storage or select next save format")
