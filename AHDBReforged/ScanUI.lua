local _, ADB = ...
-- Scan button text and whether it can be clicked: "Scan", "Scanning" or the time left before the next scan.
function ADB:ScanButtonState()
  local browse=self:ActiveBrowse()
  if browse then return self:BrowsePauseReason() and "Paused" or (browse.e.fallback and "Browse" or "Totals"), false end
  if self.scanState == "saving_browse" or self.scanState == "saving_totals" then return "Saving", false end
  if self.scanState then return "Scanning", false end
  if not self.ahOpen then return "Scan", false end
  local left = self:ScanCooldownLeft()
  if left > 0 then return ("%d:%02d"):format(math.floor(left / 60), left % 60), false end
  return "Scan", true
end

-- "AHDB Scan" button above the AH frame, with the time left before the next scan.
ADB:Listen("AH_SHOW", function(self)
  if self.scanButton then return end
  local b = CreateFrame("Button", nil, AuctionHouseFrame, "UIPanelButtonTemplate")
  b:SetSize(110, 22)
  b:SetPoint("BOTTOMRIGHT", AuctionHouseFrame, "TOPRIGHT", 0, 2)
  b:SetScript("OnClick", function() self:Scan() end)
  local quick = CreateFrame("Button", nil, AuctionHouseFrame, "UIPanelButtonTemplate")
  quick:SetSize(110,22)
  quick:SetPoint("RIGHT",b,"LEFT",-4,0)
  quick:SetText("Quick Scan")
  quick:SetScript("OnClick",function() self:StartBrowseOnly() end)
  -- Cover the disabled button during scans, keeping its OnUpdate running.
  local bar = CreateFrame("StatusBar", nil, AuctionHouseFrame, "BackdropTemplate")
  bar:SetFrameLevel(b:GetFrameLevel() + 1)
  bar:SetSize(140, 18)
  bar:SetPoint("RIGHT", b, "RIGHT", -3, 0)
  bar:SetBackdrop({bgFile="Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile="Interface\\Tooltips\\UI-Tooltip-Border", edgeSize=12,
    insets={left=3, right=3, top=3, bottom=3}})
  bar:SetBackdropColor(0.08, 0.05, 0.02, 1)
  bar:SetBackdropBorderColor(0.95, 0.78, 0.43, 1)
  bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
  bar:SetStatusBarColor(0.14, 0.45, 0.21)
  bar:SetMinMaxValues(0, 1)
  local label = bar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  label:SetPoint("CENTER")
  label:SetShadowOffset(1, -1)
  bar:EnableMouse(true)
  local function detail()
    GameTooltip:SetText("AHDBReforged")
    GameTooltip:AddLine(self:ScanProgress() or self:ScanStatusText(), 1, 1, 1)
    GameTooltip:Show()
  end
  bar:SetScript("OnEnter", function()
    GameTooltip:SetOwner(bar, "ANCHOR_LEFT")
    detail()
  end)
  bar:SetScript("OnLeave", function() if GameTooltip:IsOwned(bar) then GameTooltip:Hide() end end)
  bar:Hide()
  local pauseBtn = CreateFrame("Button", nil, AuctionHouseFrame, "UIPanelButtonTemplate")
  pauseBtn:SetFrameLevel(b:GetFrameLevel() + 1)
  pauseBtn:SetSize(96, 22)
  pauseBtn:SetPoint("RIGHT", bar, "LEFT", -4, 0)
  pauseBtn:SetScript("OnClick", function()
    if self:BrowsePaused() then
      self:ResumeTotals()
    else
      self:PauseTotals()
    end
  end)
  pauseBtn:SetScript("OnEnter", function()
    GameTooltip:SetOwner(pauseBtn, "ANCHOR_LEFT")
    GameTooltip:SetText("AHDB Reforged")
    local browse=self:ActiveBrowse()
    if self:BrowsePaused() then
      if (browse.pendingPosts or 0) > 0 then
        GameTooltip:AddLine(("Waiting for %d auction post%s to finish before resuming."):format(
          browse.pendingPosts, browse.pendingPosts == 1 and "" or "s"), 1, 1, 1, true)
      else
        GameTooltip:AddLine(browse.pauseMode=="sell" and "Paused on the Sell tab. Click to resume now." or
          "Paused while posting. Click to resume.", 1, 1, 1, true)
      end
    else
      GameTooltip:AddLine("Pause scanning while you post auctions.", 1, 1, 1, true)
    end
    GameTooltip:Show()
  end)
  pauseBtn:SetScript("OnLeave", function() if GameTooltip:IsOwned(pauseBtn) then GameTooltip:Hide() end end)
  pauseBtn:Hide()
  local glow = bar:CreateTexture(nil, "ARTWORK")
  glow:SetTexture("Interface\\TargetingFrame\\UI-StatusBar")
  glow:SetSize(42, 10)
  glow:SetVertexColor(0.22, 0.65, 0.34, 0.55)
  local moving, throttleStart
  bar:SetScript("OnUpdate", function()
    if not moving then return end
    glow:ClearAllPoints()
    glow:SetPoint("CENTER", bar, "CENTER", 43 * math.sin(GetTime() * 2), 0)
  end)
  local function update()
    local status, fraction = self:ScanProgress()
    local text, enabled = self:ScanButtonState()
    local browse=self:ActiveBrowse()
    local reason = browse and self:BrowsePauseReason()
    if reason == "Throttled" then
      throttleStart = throttleStart or GetTime()
      if GetTime() - throttleStart < 3 then reason = nil end
    else
      throttleStart = nil
    end
    moving = browse ~= nil and not reason
    if moving then glow:Show() else glow:Hide() end
    b:SetEnabled(enabled)
    quick:SetShown(not status)
    quick:SetEnabled(self.ahOpen and not self.scanState)
    if browse then
      pauseBtn:SetText(self:BrowsePaused() and "Resume" or "Pause till sell")
      pauseBtn:Show()
    else
      if GameTooltip:IsOwned(pauseBtn) then GameTooltip:Hide() end
      pauseBtn:Hide()
    end
    if status then
      b:SetAlpha(0)
      bar:SetValue(fraction or 0)
      if browse then
        if (browse.pendingPosts or 0) > 0 then
          label:SetText(("Posting %d..."):format(browse.pendingPosts))
        else
          label:SetText(self:BrowsePaused() and "Paused" or (reason and "Paused" or "Updating prices..."))
        end
      elseif self.scanState == "saving_browse" or self.scanState == "saving_totals" then
        label:SetText("Saving prices...")
      elseif self.scanState == "waiting" and self.scanStart then
        label:SetText(("Waiting %ds..."):format(math.max(0, math.floor(GetTime() - self.scanStart))))
      elseif fraction then
        label:SetText(("Scanning %d%%"):format(math.floor(fraction * 100)))
      else
        label:SetText("Scanning...")
      end
      bar:Show()
      if GameTooltip:IsOwned(bar) then detail() end
    else
      if GameTooltip:IsOwned(bar) then GameTooltip:Hide() end
      bar:Hide()
      b:SetAlpha(1)
      b:SetText("Full " .. text)
    end
  end
  local elapsed = 1
  b:SetScript("OnUpdate", function(_, dt)
    elapsed = elapsed + dt
    if elapsed < 0.2 then return end
    elapsed = 0
    update()
  end)
  self.scanButton = b
  update()
end)
