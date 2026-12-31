local addonName, A = ...

local frame

local function build()
  frame = CreateFrame("Frame", addonName .. "BugFrame", UIParent, "BackdropTemplate")
  frame:SetSize(640, 400)
  frame:SetPoint("CENTER")
  frame:SetFrameStrata("FULLSCREEN_DIALOG")
  frame:SetBackdrop({
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true,
    tileSize = 32,
    edgeSize = 32,
    insets = {left = 11, right = 11, top = 11, bottom = 11}
  })
  frame:EnableMouse(true)
  frame:SetMovable(true)
  frame:SetResizable(true)
  frame:SetResizeBounds(640, 200, UIParent:GetWidth(), UIParent:GetHeight()) -- the title needs the width
  frame:SetClampedToScreen(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
  tinsert(UISpecialFrames, addonName .. "BugFrame") -- Escape closes it

  local grip = CreateFrame("Button", nil, frame)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -7, 7)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function() frame:StartSizing("BOTTOMRIGHT") end)
  grip:SetScript("OnMouseUp", function() frame:StopMovingOrSizing() end)

  local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("TOP", 0, -16)
  frame.title=title


  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -6, -6)

  local scroll = CreateFrame("ScrollFrame", addonName .. "BugScroll", frame, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 20, -40)
  scroll:SetPoint("BOTTOMRIGHT", -40, 20)

  local edit = CreateFrame("EditBox", nil, scroll)
  edit:SetMultiLine(true)
  edit:SetAutoFocus(false)
  edit:SetFontObject("ChatFontNormal")
  edit:SetWidth(570)
  scroll:SetScript("OnSizeChanged", function(_, w) edit:SetWidth(w - 10) end) -- lines wrap at the window width
  edit:SetScript("OnEscapePressed", function() frame:Hide() end)
  -- Keep the cursor in view: drag-selecting past the top/bottom edge scrolls. Done in OnUpdate as
  -- the scroll range lags the edit box height by a frame after SetText.
  edit:SetScript("OnCursorChanged", function(self, _, y, _, h)
    self.cursorTop, self.cursorHeight = -y, h
    self.followCursor = true
    if self.pendingAnchor then self.anchor, self.pendingAnchor = self:GetCursorPosition(), false end
  end)
  edit:SetScript("OnUpdate", function(self)
    if not self.followCursor then return end
    self.followCursor = false
    local pos, view = scroll:GetVerticalScroll(), scroll:GetHeight()
    local top, bottom = self.cursorTop, self.cursorTop + self.cursorHeight
    if top < pos then
      scroll:SetVerticalScroll(math.max(top, 0))
    elseif bottom > pos + view then
      scroll:SetVerticalScroll(math.min(bottom - view, scroll:GetVerticalScrollRange()))
    end
  end)
  -- Shift-click extends the selection from the last plain click (or drag start).
  edit:SetScript("OnMouseDown", function(self)
    self.extend = IsShiftKeyDown() and self.anchor
    self.pendingAnchor = not self.extend
  end)
  edit:SetScript("OnMouseUp", function(self)
    local cur = self:GetCursorPosition()
    if self.pendingAnchor then -- click without cursor move
      self.anchor, self.pendingAnchor = cur, false
    end
    if self.extend then
      self:HighlightText(math.min(self.anchor, cur), math.max(self.anchor, cur))
      self.extend = false
    end
  end)
  scroll:SetScrollChild(edit)
  frame.edit = edit
end

-- Only explicit metrics belong in the report. Never include free-form log lines.
function A:Diagnostics(compact)
  local p,b,r=self.sv.lastPerformance,self.sv.lastBrowse,self.sv.scanRequest
  local lines={"AHDB Reforged "..self.version.."  /  "..self.db.logLevel,
    "Last save: "..self:StorageSummary(),
    p and ("Full: %d auctions, %d items in %.1fs (wait %.1fs)"):format(p.auctions or 0,p.items or 0,p.duration or 0,p.wait or 0) or "Full: no timing yet",
    b and ("Browse: %d pages in %.1fs, %d throttle waits"):format(b.pages or 0,b.seconds or 0,b.throttles or 0) or "Browse: no timing yet",
    "Recovery: "..(self.db.recovery and "auto" or "manual").."  /  "..(r and GetServerTime()-r.started<900 and "unfinished request" or "idle")}
  local g=self.guildStats
  if g then
    lines[#lines+1]=("Guild this session: %.1f KiB sent, %.1f KiB received"):format(g.sent/1024,g.received/1024)
    if g.last then lines[#lines+1]=g.last end
    if not compact then
      local function rate(key)
        local elapsed=g[key.."Seconds"] or 0
        return elapsed>0 and ("%.2f"):format(g[key.."Intervals"]/elapsed) or "-"
      end
      local function add(fmt,...) lines[#lines+1]=fmt:format(...) end
      add("Guild packets: %d out (%s/s), %d in (%s/s)",g.tx,rate("tx"),g.rx,rate("rx"))
      add("Send queue: %.1fs total, %.2fs peak, %d failed",g.queue,g.peak,g.failed)
      if g.tx>0 and (g.fps or g.ctlAvail) then
        add("Throttle state: ~%s FPS, %s B CTL avail, window %d",
          g.fps and tostring(g.fps) or "?",g.ctlAvail and tostring(g.ctlAvail) or "?",g.window or 1)
      end
      add("Pacing: %d instance packets, ~%ds receiving paused",g.slow,g.paused)
      add("Recovery: %d repeat requests, %d resends, %d duplicates",g.retries,g.repeated,g.duplicates)
      add("Transfers: %d stopped, %d rejected",g.stopped,g.rejected)
      if (g.ignored or 0)>0 then add("Ignored requests: %d (%s)",g.ignored,g.ignoreReason or "?") end
      if g.reason then add("Last interruption: %s",g.reason) end
      add("Last encode: %.2fs, decode: %.2fs",g.encode or 0,g.decode or 0)
      if g.tx>0 and g.peak>=1 then add("Local send queue delayed packets up to %.1fs",g.peak) end
      if self.GuildTransferDetails then
        local details=self:GuildTransferDetails()
        if details~="" then add("%s",details) end
      end
      if self.GuildProgress then add("Guild sync: %s",self:GuildProgress(true)) end
    end
  end
  return table.concat(lines,"\n")
end

-- Preserve one anonymous report per character. Idle reloads leave it intact.
A:On("PLAYER_LOGOUT",function(self)
  local g=self.guildStats
  if not g or not AuctionDBForeverChar then return end
  local prior=AuctionDBForeverChar.guildTransfers and AuctionDBForeverChar.guildTransfers[1]
  if self.SaveInterruptedGuildTransfer then self:SaveInterruptedGuildTransfer() end
  local latest=AuctionDBForeverChar.guildTransfers and AuctionDBForeverChar.guildTransfers[1]
  if g.tx==0 and g.rx==0 and prior==latest and g.stopped==0 and g.rejected==0 then return end
  local ok,report=pcall(self.Diagnostics,self)
  if ok then AuctionDBForeverChar.lastGuildDiagnostics={ts=GetServerTime(),text=report} end
end)

function A:ShowBug(raw,previous)
  if not frame then build() end
  frame.title:SetText((previous and "Previous guild session" or raw and "Raw log (may contain names)" or "Diagnostics").."    Ctrl+C to copy    Escape to close")
  local edit=frame.edit
  edit:SetText(previous or raw and table.concat(self.log,"\n") or self:Diagnostics())
  edit.anchor=nil
  frame:Show()
  edit:SetFocus()
  edit:HighlightText()
end

A:AddCommand("diagnostics",function(self,rest)
  if rest~="last" then return self:ShowBug() end
  local saved=AuctionDBForeverChar.lastGuildDiagnostics
  if not saved then return self:Print("No previous guild transfer report saved yet.") end
  self:ShowBug(false,("Saved %d min ago\n"):format(math.max(0,math.floor((GetServerTime()-saved.ts)/60)))..saved.text)
end,"diagnostics [last] - current report or previous guild transfer session")
A:AddCommand("bug",function(self,rest) self:ShowBug(rest=="raw") end,"bug [raw] - report or private raw log")
A:AddCommand("clearlog",function(self)
  wipe(self.log)
  if frame then frame.edit:SetText("") frame:Hide() end
  print("AHDB log cleared")
end,"clearlog - empty the saved log")
