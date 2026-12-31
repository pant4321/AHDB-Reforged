local _,A=...
local SECTION_WIDTH,labels=A.GuildSync.width,A.GuildSync.labels
local stats={sent=0,received=0,tx=0,rx=0,retries=0,duplicates=0,repeated=0,
  failed=0,queue=0,peak=0,paused=0,rejected=0,stopped=0,slow=0,ignored=0}
local function tick(direction)
  local now=GetTime()
  local last=stats[direction.."Last"]
  if last and now-last<8 then
    local key=direction.."Seconds"
    stats[key]=(stats[key] or 0)+now-last
    stats[direction.."Intervals"]=(stats[direction.."Intervals"] or 0)+1
  end
  stats[direction.."Last"]=now
  stats[direction]=stats[direction]+1
end
-- Keep anonymous summaries only. Long gaps are measured silence, not proof
-- of sender throttling. Rates and elapsed times restart on reload.
local function transferSummary(s,result,fullBytes)
  local now=GetTime()
  local elapsed=now-s.started
  local finish=s.decoding or now
  local first=s.firstPacket or finish
  local wait=first-s.started
  local tail=s.progress and finish-s.progress or 0
  local gaps=s.gaps+(tail>=2 and tail or 0)
  local stream=math.max(0,finish-first-gaps)
  local kb=s.bytes/1024
  local rate=kb/math.max(.01,finish-s.started)
  local note=""
  if not result and s.got>0 and s.got<s.n and rate>0 then
    note=(" | ~%ds left"):format(math.ceil((s.n-s.got)*SECTION_WIDTH/1024/rate))
  elseif s.base and fullBytes then
    note=(" | full %.1f KiB, %.0f%% saved"):format(fullBytes/1024,100*(1-(s.bytes+(s.resumedBytes or 0))/fullBytes))
  end
  if s.resumed and s.resumed>0 then note=note.." | resumed "..s.resumed.." packets" end
  local hint
  if s.pausedSeconds>0 then hint="raid pause"
  elseif s.repeats>0 then hint="repeat requests"
  elseif now-finish>elapsed*.5 then hint="validation"
  elseif wait>elapsed*.5 then hint="first packet wait"
  elseif gaps>elapsed*.5 then hint="long packet gaps"
  else hint="packet delivery" end
  return ("%s %s | %d/%d packets, %.1f KiB, %.2f KiB/s%s\n"..
    "  %.1fs total: first packet wait %.1fs, stream %.1fs, gaps >=2s %.1fs, validation %.1fs\n"..
    "  Longest gap %.1fs, ~%ds paused, %d retries, %d duplicates | %s"):format(
    (s.base and "Delta" or "Full")..(" "..labels[s.section]),result or "receiving",s.got,s.n,kb,rate,note,
    elapsed,wait,stream,gaps,now-finish,math.max(s.maxGap,tail),s.pausedSeconds,s.repeats,s.dupes,hint)
end
local function record(s,reason,fullBytes)
  local history=AuctionDBForeverChar.guildTransfers or {}
  table.insert(history,1,{ts=GetServerTime(),text=transferSummary(s,reason,fullBytes)})
  history[6]=nil
  AuctionDBForeverChar.guildTransfers=history
end
function A:GuildReport(published,incoming)
  local lines={"Guild protocol 4"}
  if stats.txStart and stats.txLast>stats.txStart then
    lines[#lines+1]=("Upload %.2f KiB/s including gaps between requests"):format(
      stats.sent/1024/(stats.txLast-stats.txStart))
  end
  if stats.discovery then lines[#lines+1]=("First guild offer after %.1fs"):format(stats.discovery) end
  local bytes=0
  for _,v in pairs(published) do bytes=bytes+#v.data end
  if bytes>0 then lines[#lines+1]=("Published sections %.1f KiB"):format(bytes/1024) end
  if incoming then lines[#lines+1]=transferSummary(incoming) end
  for _,entry in ipairs(AuctionDBForeverChar.guildTransfers or {}) do
    lines[#lines+1]=("%dm ago | %s"):format(math.max(0,GetServerTime()-entry.ts)/60,entry.text)
  end
  return table.concat(lines,"\n")
end
A.guildStats,A.GuildTick,A.GuildRecord=stats,tick,record
