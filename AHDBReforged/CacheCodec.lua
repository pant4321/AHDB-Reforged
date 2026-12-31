-- Sorted IDs and separate columns keep similar values together for deflate.
-- Deltas use a three-bit field mask, zero for deletion, and signed differences.
local _,A=...
local C=C_EncodingUtil
local floor,char,concat=math.floor,string.char,table.concat
local MAX_ROWS,MAX_RAW,BLOCK=32000,360000,4096
local function put(col,n)
  while n>=128 do
    col[#col+1]=char(128+n%128)
    n=floor(n/128)
  end
  col[#col+1]=char(n)
end
local function reader(data)
  local pos=1
  return function()
    local n,scale=0,1
    for _=1,6 do
      local byte=assert(data:byte(pos))
      pos=pos+1
      n=n+(byte%128)*scale
      if byte<128 then return n end
      scale=scale*128
    end
    error("invalid integer")
  end,function() assert(pos==#data+1) end
end

-- Keep work off the hot path and discard stale jobs between frames.
local BUDGET_MS = 5
local sliceDeadline
function A:CachePause(i)
  local prof = debugprofilestop
  if prof and sliceDeadline then
    if i % 64 == 0 and prof() >= sliceDeadline then coroutine.yield() end
  elseif i % 500 == 0 then
    coroutine.yield()
  end
end
local function pause(i) A:CachePause(i) end
function A:CacheJob(valid,work,done)
  local thread=coroutine.create(work)
  local function step()
    if not valid() then return end
    local prof = debugprofilestop
    sliceDeadline = prof and (prof() + BUDGET_MS) or nil
    local ok,result=coroutine.resume(thread)
    sliceDeadline = nil
    if not ok then
      self:Debug("guild codec: %s",tostring(result))
      done(nil)
    elseif coroutine.status(thread)=="dead" then done(result)
    else C_Timer.After(0,step) end
  end
  step()
end
local function encode(rows,base)
  local ids,cols={},{ {},{},{},{} }
  for id in pairs(rows) do ids[#ids+1]=id end
  if base then
    for id in pairs(base) do if not rows[id] then ids[#ids+1]=id end end
  end
  table.sort(ids)
  local last,count=0,0
  for i,id in ipairs(ids) do
    local p,old=rows[id],base and base[id]
    local mask=0
    if p then
      for j=2,4 do
        local diff=p[j]-(old and old[j] or 0)
        if not base and j==3 then diff=p[3]-p[2] end
        if not old or diff~=0 then
          mask=mask+2^(j-2)
          put(cols[j],base and (diff<0 and -diff*2-1 or diff*2) or diff)
        end
      end
    end
    if not p or mask>0 then
      put(cols[1],base and (id-last)*8+mask or id-last)
      last,count=id,count+1
    end
    pause(i)
  end
  local head={}
  put(head,count)
  for j=1,4 do cols[j]=concat(cols[j]) end
  local raw=concat(head)..concat(cols)
  assert(#raw<=MAX_RAW)
  return raw,count
end
local function decode(raw,base,ts)
  local read,finish=reader(raw)
  local n=read()
  assert(n<=MAX_ROWS*2)
  local ids,masks,rows={}, {}, {}
  if base then
    local i=0
    for id,p in pairs(base) do
      rows[id]={ts,p[2],p[3],p[4]}
      i=i+1
      pause(i)
    end
  end
  local id=0
  for i=1,n do
    local code=read()
    local gap=base and floor(code/8) or code
    local mask=base and code%8 or 7
    id=id+gap
    assert(gap>0 and id<=9999999 and (mask==7 or rows[id]))
    ids[i],masks[i]=id,mask
    if mask==0 then rows[id]=nil else rows[id]=rows[id] or {ts,0,0,0} end
    pause(i)
  end
  for j=2,4 do
    local bit=2^(j-2)
    for i=1,n do
      if floor(masks[i]/bit)%2==1 then
        local value=read()
        local row=rows[ids[i]]
        if base then value=row[j]+(value%2==0 and value/2 or -(value+1)/2) end
        if not base and j==3 then value=value+row[2] end
        row[j]=value
      end
      pause(i)
    end
  end
  finish()
  local count=0
  for _,p in pairs(rows) do
    assert(p[2]>0 and p[2]<=p[3] and p[3]<=1000000000000 and p[4]>0 and p[4]<=1000000000)
    count=count+1
    pause(count)
  end
  assert(count>0 and count<=MAX_ROWS)
  return rows
end

-- Independent length-bounded blocks. Validate before allocating a market.
local function pack(raw)
  local out,n={},0
  for i=1,#raw,BLOCK do
    local part=raw:sub(i,i+BLOCK-1)
    local z=C.CompressString(part)
    out[#out+1]=#z<#part and "Z"..C.EncodeBase64(z) or "R"..C.EncodeBase64(part)
    n=n+1
    if debugprofilestop and sliceDeadline then
      if debugprofilestop()>=sliceDeadline then coroutine.yield() end
    elseif n%4==0 then coroutine.yield() end
  end
  return concat(out,".")
end
local function unpackData(data)
  local parts,size={},0
  for part in (data.."."):gmatch("(.-)%.") do
    assert(#part<=5465 and part:match("^[ZR][%w+/=]+$") and #parts<math.ceil(MAX_RAW/BLOCK))
    local bytes=C.DecodeBase64(part:sub(2))
    assert(#bytes<=BLOCK)
    if part:sub(1,1)=="Z" then bytes=C.DecompressString(bytes) end
    assert(#bytes>0 and #bytes<=BLOCK)
    size=size+#bytes
    assert(size<=MAX_RAW)
    parts[#parts+1]=bytes
    if debugprofilestop and sliceDeadline then
      if debugprofilestop()>=sliceDeadline then coroutine.yield() end
    elseif #parts%4==0 then coroutine.yield() end
  end
  return concat(parts)
end
local function fingerprint(raw)
  local sum=0
  for i=1,#raw do
    sum=(sum*31+raw:byte(i))%2147483647
    if i%4096==0 then
      if debugprofilestop and sliceDeadline then
        if debugprofilestop()>=sliceDeadline then coroutine.yield() end
      elseif i%16000==0 then coroutine.yield() end
    end
  end
  return sum+1
end
function A:EncodeMarket(rows,base)
  local raw,count=encode(rows)
  assert(count>0 and count<=MAX_ROWS)
  local out={rows=rows,count=count,hash=fingerprint(raw),data=pack(raw)}
  if base and base.hash and base.hash>0 then
    local diff,changes=encode(rows,base.rows)
    local delta=pack(diff)
    if #delta<#out.data then
      out.delta,out.base,out.changes=delta,base.hash,changes
    end
  end
  return out
end
function A:DecodeMarket(data,base,ts,hash)
  local rows=decode(unpackData(data),base and base.rows,ts)
  local out=self:EncodeMarket(rows)
  assert(out.hash==hash,"guild snapshot mismatch")
  return out
end
