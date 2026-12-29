-- AltLedger: Core
-- Database, the text format shared with the PC sync program, and helpers.
--
-- Saved variables (all live in WTF\Account\<ACCOUNT>\SavedVariables\AltLedger.lua):
--   AltLedgerDB      this account's own characters, as a normal Lua table
--   AltLedgerExport  the same characters as one plain-ASCII text string, written
--                    at logout/reload for the sync program to read
--   AltLedgerShared  every account's characters, written by the sync program.
--                    The addon merges it into AltLedgerDB.others at load (newest
--                    record per character wins) and clears it at logout, so the
--                    game never writes an old copy back over the sync's newer one.
--
-- Text format (records separated by "^", fields by "~"; JSON never contains
-- either because the encoder escapes them):
--   Export: ALX1~<account label>^<key>~<lastUpdate>~<json>^...
--   Shared: ALS1~<syncTime>~<this file's account>^<key>~<lastUpdate>~<account>~<json>^...

local ADDON_NAME, ns = ...
local AL = {}
ns.AL = AL
_G.AltLedger = AL

AL.version = "0.3.0"
AL.EXPORT_TAG = "ALX1"
AL.SHARED_TAG = "ALS1"

local strbyte, strchar, strformat, strsub, strfind = string.byte, string.char, string.format, string.sub, string.find
local floor, concat = math.floor, table.concat

-- Returns nil for "secret" values (WoW Forever hides some values from addons).
function AL.Safe(v)
  if v ~= nil and issecretvalue and issecretvalue(v) then return nil end
  return v
end

function AL.Print(msg)
  DEFAULT_CHAT_FRAME:AddMessage("|cff33ccffAltLedger:|r " .. tostring(msg))
end

------------------------------------------------------------------------
-- JSON encode (output is plain printable ASCII with no "^" or "~")
------------------------------------------------------------------------
local function u(cp) return strformat("\\u%04x", cp) end

local function cpEscape(cp)
  if cp < 0x10000 then return u(cp) end
  cp = cp - 0x10000
  return u(0xD800 + floor(cp / 1024)) .. u(0xDC00 + cp % 1024)
end

local asciiEsc = { ['"'] = '\\"', ['\\'] = '\\\\' }
local function escAscii(c) return asciiEsc[c] or u(strbyte(c)) end

-- Turns a run of UTF-8 bytes into \uXXXX escapes.
local function escHigh(run)
  local out, i, n = {}, 1, #run
  while i <= n do
    local b1 = strbyte(run, i)
    local len, cp
    if b1 >= 0xF0 and b1 <= 0xF4 then len, cp = 4, b1 - 0xF0
    elseif b1 >= 0xE0 and b1 <= 0xEF then len, cp = 3, b1 - 0xE0
    elseif b1 >= 0xC2 and b1 <= 0xDF then len, cp = 2, b1 - 0xC0 end
    if cp and i + len - 1 <= n then
      for k = 1, len - 1 do
        local b = strbyte(run, i + k)
        if b < 0x80 or b > 0xBF then cp = nil; break end
        cp = cp * 64 + (b - 0x80)
      end
    else
      cp = nil
    end
    if cp then
      out[#out + 1] = cpEscape(cp); i = i + len
    else
      out[#out + 1] = u(b1); i = i + 1
    end
  end
  return concat(out)
end

local function escapeText(s)
  s = s:gsub('[%c"\\%^~]', escAscii)
  s = s:gsub("[\128-\255]+", escHigh)
  return s
end
AL.EscapeText = escapeText

local function isArray(t)
  local n = #t
  if n == 0 then return false end
  local count = 0
  for k in pairs(t) do
    if type(k) ~= "number" then return false end
    count = count + 1
  end
  return count == n
end

local encodeValue
encodeValue = function(v, out)
  local tv = type(v)
  if tv == "string" then
    out[#out + 1] = '"' .. escapeText(v) .. '"'
  elseif tv == "number" then
    if v ~= v or v == math.huge or v == -math.huge then
      out[#out + 1] = "0"
    elseif v == floor(v) and v > -1e15 and v < 1e15 then
      out[#out + 1] = strformat("%.0f", v)
    else
      out[#out + 1] = strformat("%.14g", v)
    end
  elseif tv == "boolean" then
    out[#out + 1] = v and "true" or "false"
  elseif tv == "table" then
    if isArray(v) then
      out[#out + 1] = "["
      for i = 1, #v do
        if i > 1 then out[#out + 1] = "," end
        encodeValue(v[i], out)
      end
      out[#out + 1] = "]"
    else
      out[#out + 1] = "{"
      local first = true
      for k, val in pairs(v) do
        local tk, tval = type(k), type(val)
        if (tk == "string" or tk == "number") and tval ~= "function" and tval ~= "userdata" and tval ~= "thread" then
          if not first then out[#out + 1] = "," end
          first = false
          out[#out + 1] = '"' .. escapeText(tostring(k)) .. '":'
          encodeValue(val, out)
        end
      end
      out[#out + 1] = "}"
    end
  else
    out[#out + 1] = "null"
  end
end

function AL.JSONEncode(v)
  local out = {}
  encodeValue(v, out)
  return concat(out)
end

------------------------------------------------------------------------
-- JSON decode
------------------------------------------------------------------------
local function cpToUtf8(cp)
  if cp < 0x80 then return strchar(cp)
  elseif cp < 0x800 then return strchar(0xC0 + floor(cp / 64), 0x80 + cp % 64)
  elseif cp < 0x10000 then return strchar(0xE0 + floor(cp / 4096), 0x80 + floor(cp / 64) % 64, 0x80 + cp % 64)
  else return strchar(0xF0 + floor(cp / 262144), 0x80 + floor(cp / 4096) % 64, 0x80 + floor(cp / 64) % 64, 0x80 + cp % 64) end
end

local simpleEsc = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", ['"'] = '"', ['\\'] = '\\', ['/'] = '/' }

local function skip(s, i)
  local _, e = strfind(s, "^[ \t\r\n]*", i)
  return e + 1
end

local function decodeString(s, i)
  local parts, j = {}, i + 1
  while true do
    local a = strfind(s, '["\\]', j)
    if not a then error("unterminated string") end
    if a > j then parts[#parts + 1] = strsub(s, j, a - 1) end
    if strbyte(s, a) == 34 then return concat(parts), a + 1 end
    local c = strsub(s, a + 1, a + 1)
    if c == "u" then
      local cp = tonumber(strsub(s, a + 2, a + 5), 16)
      if not cp then error("bad \\u escape") end
      local nx = a + 6
      if cp >= 0xD800 and cp <= 0xDBFF and strsub(s, nx, nx + 1) == "\\u" then
        local lo = tonumber(strsub(s, nx + 2, nx + 5), 16)
        if lo and lo >= 0xDC00 and lo <= 0xDFFF then
          cp = 0x10000 + (cp - 0xD800) * 1024 + (lo - 0xDC00)
          nx = nx + 6
        end
      end
      parts[#parts + 1] = cpToUtf8(cp)
      j = nx
    else
      parts[#parts + 1] = simpleEsc[c] or c
      j = a + 2
    end
  end
end

local decodeValue
decodeValue = function(s, i)
  i = skip(s, i)
  local c = strsub(s, i, i)
  if c == "{" then
    local t = {}
    i = skip(s, i + 1)
    if strsub(s, i, i) == "}" then return t, i + 1 end
    while true do
      if strsub(s, i, i) ~= '"' then error("expected key at " .. i) end
      local k
      k, i = decodeString(s, i)
      i = skip(s, i)
      if strsub(s, i, i) ~= ":" then error("expected ':' at " .. i) end
      local v
      v, i = decodeValue(s, i + 1)
      t[k] = v
      i = skip(s, i)
      local d = strsub(s, i, i)
      if d == "}" then return t, i + 1 end
      if d ~= "," then error("expected ',' at " .. i) end
      i = skip(s, i + 1)
    end
  elseif c == "[" then
    local t, n = {}, 0
    i = skip(s, i + 1)
    if strsub(s, i, i) == "]" then return t, i + 1 end
    while true do
      local v
      v, i = decodeValue(s, i)
      n = n + 1
      t[n] = v
      i = skip(s, i)
      local d = strsub(s, i, i)
      if d == "]" then return t, i + 1 end
      if d ~= "," then error("expected ',' at " .. i) end
      i = i + 1
    end
  elseif c == '"' then
    return decodeString(s, i)
  elseif strsub(s, i, i + 3) == "true" then return true, i + 4
  elseif strsub(s, i, i + 4) == "false" then return false, i + 5
  elseif strsub(s, i, i + 3) == "null" then return nil, i + 4
  else
    local a, b = strfind(s, "^-?%d+%.?%d*[eE]?[-+]?%d*", i)
    if not a then error("unexpected character at " .. i) end
    return tonumber(strsub(s, a, b)), b + 1
  end
end

function AL.JSONDecode(s)
  local v = decodeValue(s, 1)
  return v
end

local function unescapeText(s)
  return (decodeString('"' .. s .. '"', 1))
end

------------------------------------------------------------------------
-- Export and shared text
------------------------------------------------------------------------
function AL.CleanLabel(s)
  s = tostring(s or ""):gsub("[^%w _%-#]", ""):gsub("^%s+", ""):gsub("%s+$", "")
  return strsub(s, 1, 40)
end

function AL.BuildExport()
  local parts = { AL.EXPORT_TAG .. "~" .. AL.CleanLabel(AL.db.accountLabel) }
  for key, data in pairs(AL.db.chars) do
    local ok, json = pcall(AL.JSONEncode, data)
    if ok then
      parts[#parts + 1] = escapeText(key) .. "~" .. strformat("%.0f", data.lastUpdate or 0) .. "~" .. json
    end
  end
  return concat(parts, "^")
end

function AL.ParseShared(str)
  local chars, info = {}, {}
  if type(str) ~= "string" or str == "" then return chars, info end
  local first = true
  for rec in (str .. "^"):gmatch("([^%^]*)%^") do
    if first then
      first = false
      local tag, t, acct = rec:match("^(%w+)~([^~]*)~(.*)$")
      if tag ~= AL.SHARED_TAG then return chars, info end
      info.syncTime = tonumber(t)
      if acct and acct ~= "" then info.selfAccount = acct end
    elseif rec ~= "" then
      local k, t, acct, json = rec:match("^([^~]*)~([^~]*)~([^~]*)~(.*)$")
      if k then
        local okKey, key = pcall(unescapeText, k)
        local ok, data = pcall(AL.JSONDecode, json)
        if okKey and ok and type(data) == "table" then
          data.account = acct
          data.lastUpdate = tonumber(t) or data.lastUpdate
          chars[key] = data
        end
      end
    end
  end
  info.count = 0
  for _ in pairs(chars) do info.count = info.count + 1 end
  return chars, info
end

------------------------------------------------------------------------
-- Character list across all accounts
------------------------------------------------------------------------
AL.LOCATIONS = { "equipped", "bags", "bank", "mail" }
AL.LOCATION_NAMES = { equipped = "equipped", bags = "bags", bank = "bank", mail = "mail" }

function AL.MarkDirty()
  AL.cache = nil
  if AL.UI and AL.UI.OnDataChanged then AL.UI.OnDataChanged() end
end

function AL.Characters()
  if AL.cache then return AL.cache end
  local list, byKey = {}, {}
  local info = AL.sharedInfo or {}
  local selfAcct = info.selfAccount
  local myLabel = AL.db.accountLabel ~= "" and AL.db.accountLabel or nil
  for key, data in pairs(AL.db.chars) do
    local e = { key = key, data = data, own = true, account = myLabel or selfAcct or "This account" }
    list[#list + 1] = e
    byKey[key] = e
  end
  for key, data in pairs(AL.shared or {}) do
    -- Skip characters that belong to this account: AltLedgerDB is newer, and a
    -- character missing from it was removed on purpose.
    if not byKey[key] and not (selfAcct and data.account == selfAcct) then
      local e = { key = key, data = data, own = false, account = data.account or "?" }
      list[#list + 1] = e
      byKey[key] = e
    end
  end
  table.sort(list, function(a, b)
    if a.account ~= b.account then
      if a.own ~= b.own then return a.own end
      return a.account < b.account
    end
    local la, lb = a.data.level or 0, b.data.level or 0
    if la ~= lb then return la > lb end
    return a.key < b.key
  end)
  AL.cache = { list = list, byKey = byKey }
  return AL.cache
end

-- Per-character counts of one item ID, for tooltips.
function AL.ItemCounts(itemID)
  local cache = AL.Characters()
  if not cache.index then
    local index = {}
    for _, e in ipairs(cache.list) do
      for loc, block in pairs(e.data.items or {}) do
        if type(block) == "table" then
          for _, it in ipairs(block.list or {}) do
            local id = tonumber(it.i)
            if id then
              local per = index[id]
              if not per then per = {}; index[id] = per end
              local pc = per[e.key]
              if not pc then pc = { entry = e, total = 0 }; per[e.key] = pc end
              local n = it.c or 1
              pc[loc] = (pc[loc] or 0) + n
              pc.total = pc.total + n
            end
          end
        end
      end
    end
    cache.index = index
  end
  return cache.index[itemID]
end

------------------------------------------------------------------------
-- Formatting helpers
------------------------------------------------------------------------
function AL.FormatMoney(c)
  c = floor(tonumber(c) or 0)
  local g, s, cp = floor(c / 10000), floor(c / 100) % 100, c % 100
  local gs = BreakUpLargeNumbers and BreakUpLargeNumbers(g) or tostring(g)
  return strformat("|cffffd700%sg|r |cffc7c7cf%ds|r |cffeda55f%dc|r", gs, s, cp)
end

function AL.TimeAgo(t)
  t = tonumber(t)
  if not t or t <= 0 then return "never" end
  local d = time() - t
  if d < 60 then return "just now" end
  if d < 3600 then return strformat("%d min ago", floor(d / 60)) end
  if d < 86400 then return strformat("%d hr ago", floor(d / 3600)) end
  local days = floor(d / 86400)
  return strformat("%d day%s ago", days, days == 1 and "" or "s")
end

function AL.ClassColor(classFile)
  local c = classFile and RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile]
  if c then
    if c.colorStr then return "|c" .. c.colorStr end
    return strformat("|cff%02x%02x%02x", c.r * 255, c.g * 255, c.b * 255)
  end
  return "|cffffffff"
end

------------------------------------------------------------------------
-- Setup (called on ADDON_LOADED from Scan.lua)
------------------------------------------------------------------------
-- Keep the newest copy of every other character we have ever been sent.
-- A login that reads an older shared list (for example right after /reload)
-- then never shows older data than an earlier login did.
function AL.MergeShared(chars, info)
  local db = AL.db
  local stored = tonumber(db.othersSyncTime) or 0
  local fresh = info.syncTime and info.syncTime >= stored
  for key, data in pairs(chars) do
    local have = db.others[key]
    if not have or (tonumber(data.lastUpdate) or 0) >= (tonumber(have.lastUpdate) or 0) then
      db.others[key] = data
    end
  end
  if fresh then
    -- A list at least as new as what we hold: characters missing from it
    -- were removed on purpose.
    if info.count and info.count > 0 then
      for key in pairs(db.others) do
        if not chars[key] then db.others[key] = nil end
      end
    end
    db.othersSyncTime = info.syncTime
    if info.selfAccount then db.othersSelfAccount = info.selfAccount end
  end
  local merged = {}
  for k, v in pairs(info) do merged[k] = v end
  merged.syncTime = tonumber(db.othersSyncTime)
  merged.selfAccount = info.selfAccount or db.othersSelfAccount
  merged.count = 0
  for _ in pairs(db.others) do merged.count = merged.count + 1 end
  AL.shared, AL.sharedInfo = db.others, merged
end

function AL.Init()
  AltLedgerDB = type(AltLedgerDB) == "table" and AltLedgerDB or {}
  local db = AltLedgerDB
  db.version = 1
  db.chars = type(db.chars) == "table" and db.chars or {}
  db.settings = type(db.settings) == "table" and db.settings or {}
  if db.settings.tooltip == nil then db.settings.tooltip = true end
  db.accountLabel = AL.CleanLabel(db.accountLabel)
  AL.db = db

  db.others = type(db.others) == "table" and db.others or {}
  local ok, chars, info = pcall(AL.ParseShared, AltLedgerShared)
  if not ok then
    info = { error = chars }
    chars = {}
  end
  AL.MergeShared(chars, info)
  AL.cache = nil
  if AL.UI and AL.UI.Setup then AL.UI.Setup() end
end

function AL.WriteExport()
  if not AL.db then return end
  local ok, text = pcall(AL.BuildExport)
  if ok then AltLedgerExport = text end
end
