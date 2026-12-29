-- AltLedger: UI
-- The /alts window (characters, character details, item search),
-- item tooltip counts and slash commands.

local ADDON_NAME, ns = ...
local AL = ns.AL
local UI = {}
AL.UI = UI

local strformat, floor = string.format, math.floor
local ROW_H = 16
local MAX_LINES = 600

local frame, scroll, content, searchBox, backButton, statusText
local rows, lines = {}, {}
local detailKey

local GRAY, GOLD, WHITE = "|cff9d9d9d", "|cffffd100", "|cffffffff"

------------------------------------------------------------------------
-- Line building
------------------------------------------------------------------------
local function Add(text, opts)
  if #lines >= MAX_LINES then return end
  local l = opts or {}
  l.text = text
  lines[#lines + 1] = l
end

local function CharLabel(e)
  local d = e.data
  return AL.ClassColor(d.classFile) .. (d.name or e.key) .. "|r"
end

local function LocationSummary(pc)
  local parts = {}
  for _, loc in ipairs(AL.LOCATIONS) do
    if pc[loc] and pc[loc] > 0 then parts[#parts + 1] = AL.LOCATION_NAMES[loc] .. " " .. pc[loc] end
  end
  return table.concat(parts, ", ")
end

local function IsProfession(s)
  if s.cat == 11 or s.cat == 9 then return true end
  local h = s.h or ""
  return h:find("rofession") or h:find("econdary") or (TRADE_SKILLS and h == TRADE_SKILLS)
end

local function BuildCharacterList()
  local cache = AL.Characters()
  local byAccount, order = {}, {}
  for _, e in ipairs(cache.list) do
    if not byAccount[e.account] then byAccount[e.account] = { gold = 0, list = {} }; order[#order + 1] = e.account end
    local a = byAccount[e.account]
    a.gold = a.gold + (tonumber(e.data.money) or 0)
    a.list[#a.list + 1] = e
  end
  if #order == 0 then
    Add(GRAY .. "No characters recorded yet. Log in on each character once.|r")
    return
  end
  for _, acct in ipairs(order) do
    local a = byAccount[acct]
    Add(GOLD .. "Account: " .. acct .. "|r   " .. AL.FormatMoney(a.gold))
    for _, e in ipairs(a.list) do
      local d = e.data
      local text = strformat("   %s  %s%s %s|r  %s  %s  %s%s|r",
        CharLabel(e), WHITE, tostring(d.level or "?"), d.class or "",
        d.zone or "", AL.FormatMoney(d.money), GRAY, AL.TimeAgo(d.lastUpdate))
      local key = e.key
      Add(text, { onClick = function() UI.ShowCharacter(key) end, tip = "Click for details" })
    end
  end
end

local function AddItems(list, indent)
  table.sort(list, function(a, b) return (a.n or "") < (b.n or "") end)
  for _, it in ipairs(list) do
    local extra = ""
    if it.x then extra = GRAY .. "  (mail expires " .. date("%b %d", it.x) .. ")|r" end
    Add(indent .. (it.l or it.n or "?") .. WHITE .. " x" .. (it.c or 1) .. "|r" .. extra, { link = it.l, id = it.i })
  end
end

local function BuildCharacterDetail(key)
  local e = AL.Characters().byKey[key]
  if not e then Add(GRAY .. "That character is no longer recorded.|r"); return end
  local d = e.data
  Add(CharLabel(e) .. " - " .. (d.realm or "") .. GRAY .. "  (" .. e.account .. ")|r")
  Add(strformat("Level %s %s %s%s", tostring(d.level or "?"), d.race or "", d.class or "",
    d.zone and ("  -  " .. d.zone) or ""))
  if d.xpMax and d.xpMax > 0 and d.rested and d.rested > 0 then
    Add(strformat("Rested: %d%% of a level", floor(d.rested / d.xpMax * 100 + 0.5)))
  end
  Add("Gold: " .. AL.FormatMoney(d.money))
  if d.guild then Add("Guild: " .. d.guild) end
  Add(GRAY .. "Last updated " .. AL.TimeAgo(d.lastUpdate) .. "|r")
  Add(" ")

  Add(GOLD .. "Professions|r")
  local any = false
  for _, s in ipairs(d.skills or {}) do
    if IsProfession(s) then
      any = true
      local rec = d.recipes and d.recipes[s.n]
      local known = rec and rec.list and (GRAY .. "  (" .. #rec.list .. " recipes known)|r") or ""
      Add(strformat("   %s  %s/%s%s", s.n, tostring(s.r or "?"), tostring(s.m or "?"), known))
    end
  end
  for prof, rec in pairs(d.recipes or {}) do
    local listed = false
    for _, s in ipairs(d.skills or {}) do if s.n == prof then listed = true end end
    if not listed then
      any = true
      Add(strformat("   %s  %s/%s%s(%d recipes known)|r", prof, tostring(rec.r or "?"), tostring(rec.m or "?"), GRAY .. "  ", #(rec.list or {})))
    end
  end
  if not any then Add(GRAY .. "   None recorded yet.|r") end

  local hints = {
    equipped = "Log in on this character to record it.",
    bags = "Log in on this character to record it.",
    bank = "Not seen yet. Visit a banker on this character.",
    mail = "Not seen yet. Open a mailbox on this character.",
  }
  for _, loc in ipairs(AL.LOCATIONS) do
    Add(" ")
    local block = d.items and d.items[loc]
    local title = loc:sub(1, 1):upper() .. loc:sub(2)
    if block and block.list then
      local suffix = ""
      if block.slots then suffix = strformat(", %d of %d slots free", block.free or 0, block.slots) end
      Add(GOLD .. title .. "|r" .. GRAY .. "  (seen " .. AL.TimeAgo(block.t) .. suffix .. ")|r")
      if #block.list == 0 then Add(GRAY .. "   Empty.|r") end
      AddItems(block.list, "   ")
      if loc == "mail" and (block.money or 0) > 0 then Add("   Gold in mail: " .. AL.FormatMoney(block.money)) end
    else
      Add(GOLD .. title .. "|r  " .. GRAY .. hints[loc] .. "|r")
    end
  end
end

local function BuildSearch(query)
  local q = query:lower()
  local cache = AL.Characters()

  -- Characters whose name matches
  for _, e in ipairs(cache.list) do
    if (e.data.name or e.key):lower():find(q, 1, true) then
      local key = e.key
      Add("Character: " .. CharLabel(e) .. GRAY .. "  (" .. e.account .. ")|r",
        { onClick = function() UI.ShowCharacter(key) end, tip = "Click for details" })
    end
  end

  -- Items
  local results, order = {}, {}
  for _, e in ipairs(cache.list) do
    for _, loc in ipairs(AL.LOCATIONS) do
      local block = e.data.items and e.data.items[loc]
      for _, it in ipairs(block and block.list or {}) do
        local n = it.n or ""
        if n:lower():find(q, 1, true) then
          local r = results[n]
          if not r then r = { name = n, link = it.l, id = it.i, total = 0, per = {}, perOrder = {} }; results[n] = r; order[#order + 1] = r end
          if not r.link and it.l then r.link = it.l end
          local pc = r.per[e.key]
          if not pc then pc = { entry = e }; r.per[e.key] = pc; r.perOrder[#r.perOrder + 1] = pc end
          local c = it.c or 1
          pc[loc] = (pc[loc] or 0) + c
          r.total = r.total + c
        end
      end
    end
  end
  table.sort(order, function(a, b) return a.name < b.name end)
  for _, r in ipairs(order) do
    Add((r.link or r.name) .. GRAY .. "  (total " .. r.total .. ")|r", { link = r.link, id = r.id })
    for _, pc in ipairs(r.perOrder) do
      local key = pc.entry.key
      Add("      " .. CharLabel(pc.entry) .. GRAY .. " (" .. pc.entry.account .. ")|r: " .. LocationSummary(pc),
        { onClick = function() UI.ShowCharacter(key) end })
    end
  end

  -- Recipes
  local recipeHeader = false
  for _, e in ipairs(cache.list) do
    for prof, rec in pairs(e.data.recipes or {}) do
      for _, r in ipairs(rec.list or {}) do
        if (r.n or ""):lower():find(q, 1, true) then
          if not recipeHeader then Add(" "); Add(GOLD .. "Who can make it|r"); recipeHeader = true end
          local key = e.key
          Add("   " .. r.n .. GRAY .. "  -  |r" .. CharLabel(e) .. GRAY .. " (" .. prof .. ", " .. e.account .. ")|r",
            { onClick = function() UI.ShowCharacter(key) end })
        end
      end
    end
  end

  if #lines == 0 then Add(GRAY .. "Nothing found for \"" .. query .. "\".|r") end
  if #lines >= MAX_LINES then Add(GRAY .. "More results not shown. Type more letters to narrow the search.|r") end
end

------------------------------------------------------------------------
-- Rows
------------------------------------------------------------------------
local function ItemString(l)
  if l.link then
    local s = l.link:match("|H(item:[^|]+)|h")
    if s then return s end
  end
  if l.id then return "item:" .. l.id end
end

local function GetRow(i)
  local r = rows[i]
  if r then return r end
  r = CreateFrame("Button", nil, content)
  r:SetHeight(ROW_H)
  r:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -(i - 1) * ROW_H)
  r:SetPoint("RIGHT", content, "RIGHT", 0, 0)
  r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  r.text:SetPoint("LEFT", 4, 0)
  r.text:SetPoint("RIGHT", -4, 0)
  r.text:SetJustifyH("LEFT")
  if r.text.SetWordWrap then r.text:SetWordWrap(false) end
  local hl = r:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetColorTexture(1, 1, 1, 0.08)
  r:SetScript("OnEnter", function(self)
    local l = self.line
    if not l then return end
    local item = ItemString(l)
    if item then
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      pcall(GameTooltip.SetHyperlink, GameTooltip, item)
      GameTooltip:Show()
    elseif l.tip then
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText(l.tip)
      GameTooltip:Show()
    end
  end)
  r:SetScript("OnLeave", function() GameTooltip:Hide() end)
  r:SetScript("OnClick", function(self)
    if self.line and self.line.onClick then self.line.onClick() end
  end)
  rows[i] = r
  return r
end

local function Render()
  content:SetWidth(math.max(scroll:GetWidth(), 100))
  for i, l in ipairs(lines) do
    local r = GetRow(i)
    r.line = l
    r.text:SetText(l.text)
    r:Show()
  end
  for i = #lines + 1, #rows do rows[i]:Hide(); rows[i].line = nil end
  content:SetHeight(math.max(#lines * ROW_H, 1))
end

local function StatusLine()
  local cache = AL.Characters()
  local total = 0
  for _, e in ipairs(cache.list) do total = total + (tonumber(e.data.money) or 0) end
  local info = AL.sharedInfo or {}
  local sync
  if info.syncTime then
    sync = "other accounts synced " .. AL.TimeAgo(info.syncTime)
  else
    sync = "no data from other accounts yet (is AltLedger Sync running?)"
  end
  return strformat("Total %s on %d characters  |  %s%s|r", AL.FormatMoney(total), #cache.list, GRAY, sync)
end

function UI.Refresh()
  if not frame or not frame:IsShown() or not AL.db then return end
  wipe(lines)
  local query = searchBox and searchBox:GetText() or ""
  query = query:gsub("^%s+", ""):gsub("%s+$", "")
  if detailKey then
    backButton:Show()
    BuildCharacterDetail(detailKey)
  elseif #query >= 2 then
    backButton:Hide()
    BuildSearch(query)
  else
    backButton:Hide()
    BuildCharacterList()
  end
  Render()
  statusText:SetText(StatusLine())
end

local refreshPending = false
function UI.OnDataChanged()
  if not frame or not frame:IsShown() or refreshPending then return end
  refreshPending = true
  C_Timer.After(0.3, function() refreshPending = false; UI.Refresh() end)
end

function UI.ShowCharacter(key)
  detailKey = key
  if scroll then scroll:SetVerticalScroll(0) end
  UI.Refresh()
end

------------------------------------------------------------------------
-- Window
------------------------------------------------------------------------
local function CreateWindow()
  local ok, f = pcall(CreateFrame, "Frame", "AltLedgerFrame", UIParent, "BasicFrameTemplateWithInset")
  if not ok then
    f = CreateFrame("Frame", "AltLedgerFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    if f.SetBackdrop then
      f:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background", edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32, insets = { left = 8, right = 8, top = 8, bottom = 8 } })
    end
    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -4, -4)
  end
  frame = f
  f:SetSize(620, 480)
  f:SetPoint("CENTER")
  f:SetFrameStrata("HIGH")
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  f:SetClampedToScreen(true)
  f:Hide()
  tinsert(UISpecialFrames, "AltLedgerFrame")

  local title = f.TitleText
  if not title then
    title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    title:SetPoint("TOP", 0, -6)
  end
  title:SetText("AltLedger - all characters")

  local okSearch, sb = pcall(CreateFrame, "EditBox", "AltLedgerSearchBox", f, "SearchBoxTemplate")
  if not okSearch then sb = CreateFrame("EditBox", "AltLedgerSearchBox", f, "InputBoxTemplate") end
  searchBox = sb
  sb:SetSize(240, 20)
  sb:SetPoint("TOPLEFT", 20, -32)
  sb:SetAutoFocus(false)
  sb:HookScript("OnTextChanged", function()
    detailKey = nil
    scroll:SetVerticalScroll(0)
    UI.Refresh()
  end)
  sb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

  local hint = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  hint:SetPoint("LEFT", sb, "RIGHT", 10, 0)
  hint:SetText("Search items, recipes or characters")

  backButton = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  backButton:SetSize(80, 22)
  backButton:SetPoint("TOPRIGHT", -16, -30)
  backButton:SetText("Back")
  backButton:SetScript("OnClick", function() detailKey = nil; UI.Refresh() end)
  backButton:Hide()

  scroll = CreateFrame("ScrollFrame", "AltLedgerScroll", f, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 14, -60)
  scroll:SetPoint("BOTTOMRIGHT", -34, 32)
  content = CreateFrame("Frame", nil, scroll)
  content:SetSize(560, 1)
  scroll:SetScrollChild(content)
  scroll:SetScript("OnSizeChanged", function(self) content:SetWidth(self:GetWidth()) end)

  statusText = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  statusText:SetPoint("BOTTOMLEFT", 18, 12)
  statusText:SetPoint("BOTTOMRIGHT", -18, 12)
  statusText:SetJustifyH("LEFT")

  f:SetScript("OnShow", function() UI.Refresh() end)
end

function UI.Toggle()
  if not AL.db then AL.Print("still loading, try again in a moment.") return end
  if not frame then CreateWindow() end
  if frame:IsShown() then frame:Hide() else detailKey = nil; frame:Show() end
end

function AltLedger_OnCompartmentClick() UI.Toggle() end

------------------------------------------------------------------------
-- Tooltip counts
------------------------------------------------------------------------
local function AddTooltipCounts(tooltip, itemID)
  if not AL.db or not AL.db.settings.tooltip or not itemID then return end
  local per = AL.ItemCounts(itemID)
  if not per then return end
  local list = {}
  for _, pc in pairs(per) do list[#list + 1] = pc end
  if #list == 0 then return end
  table.sort(list, function(a, b) return a.total > b.total end)
  tooltip:AddLine(" ")
  local grand = 0
  for i, pc in ipairs(list) do
    grand = grand + pc.total
    if i <= 8 then
      tooltip:AddDoubleLine(CharLabel(pc.entry) .. GRAY .. " (" .. pc.entry.account .. ")|r",
        WHITE .. pc.total .. "|r " .. GRAY .. LocationSummary(pc) .. "|r")
    end
  end
  if #list > 8 then tooltip:AddLine(GRAY .. "...and " .. (#list - 8) .. " more characters|r") end
  if #list > 1 then tooltip:AddDoubleLine(GOLD .. "Total on all characters|r", WHITE .. grand .. "|r") end
end

local function HookTooltips()
  if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
      if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then return end
      pcall(function()
        local id = data and AL.Safe(data.id)
        AddTooltipCounts(tooltip, tonumber(id))
      end)
    end)
  elseif GameTooltip and GameTooltip.HookScript then
    pcall(GameTooltip.HookScript, GameTooltip, "OnTooltipSetItem", function(tooltip)
      pcall(function()
        local _, link = tooltip:GetItem()
        local id = link and tonumber(link:match("item:(%d+)"))
        AddTooltipCounts(tooltip, id)
      end)
    end)
  end
end

------------------------------------------------------------------------
-- Minimap button
-- AltLedger's own button is a child of the screen (UIParent), not of the
-- minimap. It is only anchored to the minimap's edge. That keeps minimap
-- button collectors (such as One For All) from taking it and hiding it.
--   /alts minimap free       drag it anywhere on screen instead
--   /alts minimap collector  hand it to LibDBIcon, so a collector can
--                            gather it (only if another addon loaded LibDBIcon)
-- Set up at PLAYER_LOGIN, after every addon has loaded.
------------------------------------------------------------------------
local ICON = "Interface\\Icons\\INV_Misc_Book_09"
local button
local usingLib, ldbObject
local launcherReady = false

local function S() return AL.db.settings end

-- LibDBIcon, only if some other addon already loaded it ------------------
local function Libs()
  if not LibStub then return end
  local ldb = LibStub("LibDataBroker-1.1", true)
  local icon = LibStub("LibDBIcon-1.0", true)
  if ldb and icon then return ldb, icon end
end

local function ShowTooltip(tt)
  tt:AddLine("AltLedger")
  tt:AddLine("Click to open or close your characters.", 1, 1, 1)
  tt:AddLine("Drag to move this button.", 1, 1, 1)
  tt:AddLine("/alts minimap - hide it", 0.6, 0.6, 0.6)
end

local function SetupLib()
  if usingLib ~= nil then return usingLib end
  local ldb, icon = Libs()
  if not ldb then usingLib = false return false end
  local ok, err = pcall(function()
    ldbObject = ldb:GetDataObjectByName("AltLedger") or ldb:NewDataObject("AltLedger", {
      type = "launcher",
      text = "AltLedger",
      icon = ICON,
      OnClick = function() UI.Toggle() end,
      OnTooltipShow = function(tt) ShowTooltip(tt) end,
    })
    icon:Register("AltLedger", ldbObject, S().ldbicon)
  end)
  usingLib = ok and true or false
  if not ok then UI.setupError = "LibDBIcon: " .. tostring(err) end
  return usingLib
end

-- Our own button ---------------------------------------------------------
local function IsSquareMinimap()
  local shape = GetMinimapShape and GetMinimapShape()
  if shape then return shape == "SQUARE" end
  local ok, mask = pcall(function() return Minimap.GetMaskTexture and Minimap:GetMaskTexture() end)
  if ok and type(mask) == "string" then
    local m = mask:lower()
    return (m:find("white8x8") or m:find("square") or m:find("chat%-bubble")) and true or false
  end
  return false
end

local function Layer()
  local b = button
  local strata = Minimap and Minimap:GetFrameStrata() or "MEDIUM"
  if strata == "BACKGROUND" or strata == "LOW" then strata = "MEDIUM" end
  b:SetFrameStrata(strata)
  b:SetFrameLevel(((Minimap and Minimap:GetFrameLevel()) or 0) + 20)
end

local function Place()
  local b = button
  if not b then return end
  b:ClearAllPoints()
  if S().minimapFree or not Minimap then
    local p = S().minimapFreePoint
    if p and p.x and p.y then
      b:SetPoint("CENTER", UIParent, "BOTTOMLEFT", p.x, p.y)
    else
      b:SetPoint("CENTER", UIParent, "CENTER", 0, 100)
    end
    return
  end
  local angle = math.rad(S().minimapAngle or 225)
  local x, y = math.cos(angle), math.sin(angle)
  local w = (Minimap:GetWidth() or 140) / 2
  local h = (Minimap:GetHeight() or 140) / 2
  if IsSquareMinimap() then
    local m = math.max(math.abs(x), math.abs(y))
    if m > 0 then x, y = x / m, y / m end
    w, h = w + 12, h + 12
  else
    w, h = w + 5, h + 5
  end
  b:SetPoint("CENTER", Minimap, "CENTER", x * w, y * h)
end

local function DragAround()
  local mx, my = Minimap:GetCenter()
  local px, py = GetCursorPosition()
  local scale = Minimap:GetEffectiveScale()
  if not mx or not px or not scale or scale == 0 then return end
  px, py = px / scale, py / scale
  S().minimapAngle = math.deg(math.atan2(py - my, px - mx))
  Place()
end

local function CreateButton()
  if button then return end
  -- A child of UIParent, and no "Minimap" in the name: collectors look for both.
  local b = CreateFrame("Button", "AltLedgerLauncherButton", UIParent)
  button = b
  b:SetSize(31, 31)
  b:SetMovable(true)
  b:SetClampedToScreen(true)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:RegisterForDrag("LeftButton")
  b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
  local bg = b:CreateTexture(nil, "BACKGROUND")
  bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
  bg:SetSize(20, 20)
  bg:SetPoint("TOPLEFT", 7, -5)
  local icon = b:CreateTexture(nil, "ARTWORK")
  icon:SetTexture(ICON)
  icon:SetSize(17, 17)
  icon:SetPoint("TOPLEFT", 7, -6)
  b.icon = icon
  local border = b:CreateTexture(nil, "OVERLAY")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  border:SetSize(53, 53)
  border:SetPoint("TOPLEFT")
  Layer()

  b:SetScript("OnClick", function() UI.Toggle() end)
  b:SetScript("OnDragStart", function(self)
    GameTooltip:Hide()
    self:LockHighlight()
    if S().minimapFree or not Minimap then
      self:StartMoving()
    else
      self:SetScript("OnUpdate", DragAround)
    end
  end)
  b:SetScript("OnDragStop", function(self)
    self:SetScript("OnUpdate", nil)
    self:UnlockHighlight()
    if S().minimapFree or not Minimap then
      self:StopMovingOrSizing()
      if self.SetUserPlaced then self:SetUserPlaced(false) end
      local x, y = self:GetCenter()
      local s = self:GetEffectiveScale() / UIParent:GetEffectiveScale()
      if x and y then S().minimapFreePoint = { x = x * s, y = y * s } end
      Place()
    end
  end)
  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    ShowTooltip(GameTooltip)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)

  if Minimap and Minimap.HookScript then
    -- Follow the minimap when a UI addon resizes, hides or shows it.
    Minimap:HookScript("OnSizeChanged", function() if not S().minimapFree then Place() end end)
    Minimap:HookScript("OnHide", function() if not S().minimapFree and button then button:Hide() end end)
    Minimap:HookScript("OnShow", function() UI.UpdateMinimapButton() end)
  end
  Place()
end

-- Showing and hiding -----------------------------------------------------
function UI.UpdateMinimapButton()
  if not launcherReady then return end
  local st = S()
  st.ldbicon = st.ldbicon or {}
  local wantLib = not st.minimapHide and st.minimapCollector and not st.minimapFree and Libs() and true or false
  local wantOwn = not st.minimapHide and not wantLib

  if wantLib or usingLib then
    st.ldbicon.hide = not wantLib
    if SetupLib() then
      local _, icon = Libs()
      pcall(function() if wantLib then icon:Show("AltLedger") else icon:Hide("AltLedger") end end)
    end
  end

  if wantOwn then
    CreateButton()
    Layer()
    Place()
    if not Minimap or st.minimapFree or Minimap:IsShown() then button:Show() end
  elseif button then
    button:Hide()
  end
end

-- Called at PLAYER_LOGIN, once every addon has loaded.
function UI.SetupLauncher()
  if launcherReady or not AL.db then return end
  launcherReady = true
  -- The button is on by default. Earlier test versions could leave it
  -- hidden, floating or handed to a collector, so start everyone from the
  -- default once.
  local st = S()
  if (st.launcherVersion or 0) < 3 then
    st.minimapHide, st.minimapFree, st.minimapCollector = nil, nil, nil
    st.launcherVersion = 3
  end
  local ok, err = pcall(UI.UpdateMinimapButton)
  if not ok then
    UI.setupError = (UI.setupError and UI.setupError .. "; " or "") .. tostring(err)
    AL.Print("had a problem making the minimap button. Type /alts debug for details.")
  end
end

-- Called a few seconds after entering the world.
function UI.RefreshMinimapButton()
  if not launcherReady then UI.SetupLauncher() return end
  UI.UpdateMinimapButton()
end

function UI.SetMinimapFree(on)
  S().minimapFree = on and true or nil
  S().minimapHide = nil
  launcherReady = true
  UI.UpdateMinimapButton()
end

function UI.SetMinimapCollector(on)
  S().minimapCollector = on and true or nil
  S().minimapHide = nil
  if on then S().minimapFree = nil end
  launcherReady = true
  UI.UpdateMinimapButton()
  return Libs() and true or false
end

function UI.ResetMinimapButton()
  local st = S()
  st.minimapHide, st.minimapFree, st.minimapFreePoint, st.minimapAngle, st.minimapCollector = nil, nil, nil, nil, nil
  launcherReady = true
  UI.UpdateMinimapButton()
end

local function Describe(label, b)
  if not b then return label .. " none" end
  local parent = b:GetParent()
  local pname = parent and parent.GetName and parent:GetName() or (parent and "unnamed frame" or "none")
  local x, y = b:GetCenter()
  return strformat("%s %s, parent %s, %s %d, at %s", label,
    b:IsVisible() and "visible" or (b:IsShown() and "shown but not visible" or "hidden"),
    tostring(pname), b:GetFrameStrata() or "?", b:GetFrameLevel() or 0,
    x and strformat("%d,%d", x, y) or "nowhere")
end

function UI.MinimapButtonReport()
  local st = S()
  local mode = st.minimapHide and "hidden" or (st.minimapFree and "free" or (st.minimapCollector and "collector" or "on minimap"))
  local lines = { strformat("button mode: %s. LibDBIcon: %s. Square minimap: %s.", mode,
    usingLib and "used" or (Libs() and "loaded, not used" or "not loaded"),
    (Minimap and IsSquareMinimap()) and "yes" or "no") }
  lines[#lines + 1] = Describe("AltLedger button:", button)
  if usingLib then
    local _, icon = Libs()
    local ok, lb = pcall(function() return icon:GetMinimapButton("AltLedger") end)
    lines[#lines + 1] = Describe("LibDBIcon button:", ok and lb or nil)
  end
  return lines
end

------------------------------------------------------------------------
-- Slash commands
------------------------------------------------------------------------
local function FindOwnKey(name)
  name = name:lower()
  for key, d in pairs(AL.db.chars) do
    if key:lower() == name or (d.name or ""):lower() == name then return key end
  end
end

local function Slash(msg)
  msg = (msg or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local cmd, rest = msg:match("^(%S*)%s*(.*)$")
  cmd = (cmd or ""):lower()
  if not AL.db then AL.Print("still loading, try again in a moment.") return end
  if cmd == "" then
    UI.Toggle()
  elseif cmd == "remove" and rest ~= "" then
    local key = FindOwnKey(rest)
    if key then
      AL.db.chars[key] = nil
      AL.MarkDirty()
      AL.Print("removed " .. key .. ". It disappears from your other accounts after you log out or /reload.")
    else
      AL.Print("no character named " .. rest .. " on this account. Characters can only be removed from the account they belong to.")
    end
  elseif cmd == "account" then
    AL.db.accountLabel = AL.CleanLabel(rest)
    AL.MarkDirty()
    if AL.db.accountLabel == "" then
      AL.Print("account name cleared. The sync program will use the folder name.")
    else
      AL.Print("this account is now called \"" .. AL.db.accountLabel .. "\". Other accounts see it after you log out or /reload.")
    end
  elseif cmd == "minimap" then
    local sub = rest:lower()
    if sub == "free" then
      UI.SetMinimapFree(not AL.db.settings.minimapFree)
      AL.Print(AL.db.settings.minimapFree
        and "the button is now free: drag it anywhere on screen. Type /alts minimap free again to put it back on the minimap edge."
        or "button is back on the minimap edge.")
    elseif sub == "collector" then
      local has = UI.SetMinimapCollector(not AL.db.settings.minimapCollector)
      if not AL.db.settings.minimapCollector then
        AL.Print("button is back on the minimap edge.")
      elseif has then
        AL.Print("button handed to LibDBIcon, so your minimap button collector can gather it. Type /alts minimap collector again to undo.")
      else
        AL.Print("no addon has loaded LibDBIcon, so the button stays on the minimap edge.")
      end
    elseif sub == "reset" then
      UI.ResetMinimapButton()
      AL.Print("button reset to the bottom-left of the minimap and shown.")
    else
      AL.db.settings.minimapHide = not AL.db.settings.minimapHide
      UI.UpdateMinimapButton()
      AL.Print("minimap button " .. (AL.db.settings.minimapHide and "hidden. Type /alts minimap to show it again." or "shown."))
    end
  elseif cmd == "tooltip" then
    AL.db.settings.tooltip = not AL.db.settings.tooltip
    AL.Print("item tooltip counts " .. (AL.db.settings.tooltip and "on" or "off") .. ".")
  elseif cmd == "debug" then
    AL.debug = not AL.debug
    local info = AL.sharedInfo or {}
    AL.Print(strformat("debug %s. Interface %s. Shared characters: %d. Synced: %s.",
      AL.debug and "on" or "off", tostring(select(4, GetBuildInfo())), info.count or 0, AL.TimeAgo(info.syncTime)))
    for _, line in ipairs(UI.MinimapButtonReport()) do AL.Print(line) end
    if UI.setupError then AL.Print("setup error: " .. UI.setupError) end
  else
    AL.Print("commands:")
    AL.Print("/alts - open or close the window")
    AL.Print("/alts account <name> - give this account a friendly name, like Main or Priest box")
    AL.Print("/alts remove <character> - forget a character on this account")
    AL.Print("/alts tooltip - turn item tooltip counts on or off")
    AL.Print("/alts minimap - show or hide the minimap button")
    AL.Print("/alts minimap free - let the button sit anywhere on screen (again to put it back)")
    AL.Print("/alts minimap collector - let a minimap button collector gather it (again to undo)")
    AL.Print("/alts minimap reset - put the button back on the minimap and show it")
  end
end

function UI.Setup()
  if UI.didSetup then return end
  UI.didSetup = true
  -- The minimap button waits for PLAYER_LOGIN (see UI.SetupLauncher).
  local ok, err = pcall(HookTooltips)
  if not ok then
    UI.setupError = tostring(err)
    AL.Print("had a problem starting up. Type /alts debug for details.")
  end
end

SLASH_ALTLEDGER1 = "/alts"
SLASH_ALTLEDGER2 = "/altledger"
SlashCmdList.ALTLEDGER = Slash
