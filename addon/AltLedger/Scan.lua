-- AltLedger: Scan
-- Records the logged-in character whenever the game shows the data:
-- login, bags, bank, mailbox, equipment, skills and profession windows.

local ADDON_NAME, ns = ...
local AL = ns.AL
local Safe = AL.Safe
local floor = math.floor

local function try(fn, ...)
  local ok, err = pcall(fn, ...)
  if not ok and AL.debug then AL.Print("scan error: " .. tostring(err)) end
end

------------------------------------------------------------------------
-- This character's record
------------------------------------------------------------------------
function AL.MyKey()
  local name = Safe(UnitName("player"))
  local realm = GetRealmName and Safe(GetRealmName())
  if not name or not realm or name == "" or name == UNKNOWNOBJECT then return nil end
  return name .. "-" .. realm, name, realm
end

function AL.Me()
  if not AL.db then return nil end
  local key, name, realm = AL.MyKey()
  if not key then return nil end
  local c = AL.db.chars[key]
  if not c then
    c = { name = name, realm = realm }
    AL.db.chars[key] = c
  end
  c.items = c.items or {}
  c.recipes = c.recipes or {}
  return c, key
end

local function Touch(c)
  c.lastUpdate = time()
  AL.MarkDirty()
end

------------------------------------------------------------------------
-- Item collector: groups identical items and sums their counts
------------------------------------------------------------------------
local function Collector()
  local map, list = {}, {}
  local col = {}
  function col.add(id, link, count, quality, extra)
    id = Safe(id); link = Safe(link)
    if not id and not link then return end
    local name = type(link) == "string" and link:match("%[(.-)%]") or nil
    if (not name or name == "") and id and C_Item and C_Item.GetItemNameByID then
      name = Safe(C_Item.GetItemNameByID(id))
    end
    name = name or ("item:" .. tostring(id))
    local k = tostring(id) .. ":" .. name
    local e = map[k]
    if not e then
      e = { i = id, n = name, l = link, c = 0, q = Safe(quality) }
      map[k] = e
      list[#list + 1] = e
    end
    e.c = e.c + (Safe(count) or 1)
    if extra then extra(e) end
  end
  function col.result()
    table.sort(list, function(a, b) return a.n < b.n end)
    return list
  end
  return col
end

------------------------------------------------------------------------
-- Container IDs
------------------------------------------------------------------------
local function AccountBagIDs()
  local ex = {}
  local B = Enum and Enum.BagIndex
  if B then
    for name, id in pairs(B) do
      if type(name) == "string" and name:find("Account") then ex[id] = true end
    end
  end
  return ex
end

local function BagIDs()
  local ids, seen = {}, {}
  local function add(id)
    if type(id) == "number" and not seen[id] then seen[id] = true; ids[#ids + 1] = id end
  end
  local B = Enum and Enum.BagIndex
  if B then
    add(B.Backpack)
    for i = 1, 4 do add(B["Bag_" .. i]) end
    add(B.ReagentBag)
    add(B.Keyring)
  end
  add(BACKPACK_CONTAINER or 0)
  for i = 1, (NUM_BAG_SLOTS or 4) do add(i) end
  if NUM_REAGENTBAG_SLOTS and NUM_REAGENTBAG_SLOTS > 0 then add((NUM_BAG_SLOTS or 4) + 1) end
  add(KEYRING_CONTAINER)
  return ids, seen
end

local function BankIDs()
  local _, bagSeen = BagIDs()
  local exclude = AccountBagIDs()
  local ids, seen = {}, {}
  local function add(id)
    if type(id) == "number" and not seen[id] and not bagSeen[id] and not exclude[id] then
      seen[id] = true; ids[#ids + 1] = id
    end
  end
  local B = Enum and Enum.BagIndex
  if B then
    local names = {}
    for name in pairs(B) do
      if type(name) == "string" and name:find("Bank") and not name:find("Account") then names[#names + 1] = name end
    end
    table.sort(names)
    for _, name in ipairs(names) do add(B[name]) end
  end
  add(BANK_CONTAINER or -1)
  add(REAGENTBANK_CONTAINER)
  local first = (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) + 1
  for i = first, first + (NUM_BANKBAGSLOTS or 7) - 1 do add(i) end
  return ids
end

local function ScanContainers(ids, col)
  local slots, free = 0, 0
  for _, bag in ipairs(ids) do
    local n = Safe(C_Container.GetContainerNumSlots(bag)) or 0
    if n > 0 then
      slots = slots + n
      free = free + (Safe((C_Container.GetContainerNumFreeSlots(bag))) or 0)
      for slot = 1, n do
        local info = C_Container.GetContainerItemInfo(bag, slot)
        if info then col.add(info.itemID, info.hyperlink, info.stackCount, info.quality) end
      end
    end
  end
  return slots, free
end

------------------------------------------------------------------------
-- Scanners
------------------------------------------------------------------------
local S = {}
AL.Scan = S

function S.Basics(c)
  local className, classFile = UnitClass("player")
  c.class = Safe(className) or c.class
  c.classFile = Safe(classFile) or c.classFile
  c.race = Safe((UnitRace("player"))) or c.race
  c.faction = Safe((UnitFactionGroup("player"))) or c.faction
  c.level = Safe(UnitLevel("player")) or c.level
  local zone = GetRealZoneText and Safe(GetRealZoneText()) or (GetZoneText and Safe(GetZoneText()))
  if zone and zone ~= "" then c.zone = zone end
  c.xp = Safe(UnitXP("player")) or c.xp
  c.xpMax = Safe(UnitXPMax("player")) or c.xpMax
  if GetXPExhaustion then c.rested = Safe(GetXPExhaustion()) or 0 end
  c.money = Safe(GetMoney()) or c.money
  if IsInGuild and IsInGuild() and GetGuildInfo then
    c.guild = Safe((GetGuildInfo("player"))) or c.guild
  elseif IsInGuild then
    c.guild = nil
  end
  Touch(c)
end

function S.Bags(c)
  if not C_Container then return end
  local col = Collector()
  local slots, free = ScanContainers((BagIDs()), col)
  if slots == 0 then return end
  c.items.bags = { t = time(), list = col.result(), slots = slots, free = free }
  Touch(c)
end

function S.Bank(c)
  if not C_Container or not AL.bankOpen then return end
  local col = Collector()
  local slots, free = ScanContainers(BankIDs(), col)
  if slots == 0 then return end
  c.items.bank = { t = time(), list = col.result(), slots = slots, free = free }
  Touch(c)
end

function S.Equipped(c)
  local col = Collector()
  for slot = 0, 19 do
    local link = Safe(GetInventoryItemLink("player", slot))
    if link then
      local id = GetInventoryItemID and Safe(GetInventoryItemID("player", slot))
      local count = 1
      if slot == 0 and GetInventoryItemCount then count = Safe(GetInventoryItemCount("player", slot)) or 1 end
      col.add(id, link, count, nil)
    end
  end
  c.items.equipped = { t = time(), list = col.result() }
  Touch(c)
end

function S.Mail(c)
  if not AL.mailOpen or not GetInboxNumItems then return end
  local n = GetInboxNumItems() or 0
  local col, now, money = Collector(), time(), 0
  local maxAtt = ATTACHMENTS_MAX_RECEIVE or 16
  for i = 1, n do
    local _, _, _, _, m, _, daysLeft, hasItem = GetInboxHeaderInfo(i)
    money = money + (Safe(m) or 0)
    daysLeft = Safe(daysLeft)
    local expires = daysLeft and (now + floor(daysLeft * 86400)) or nil
    if hasItem then
      for a = 1, maxAtt do
        local name, itemID, _, count, quality = GetInboxItem(i, a)
        name = Safe(name)
        if name then
          local link = GetInboxItemLink and Safe(GetInboxItemLink(i, a))
          col.add(itemID, link or ("[" .. name .. "]"), count, quality, function(e)
            if expires and (not e.x or expires < e.x) then e.x = expires end
          end)
        end
      end
    end
  end
  c.items.mail = { t = now, list = col.result(), money = money }
  Touch(c)
end

function S.Skills(c)
  local skills = {}
  if C_SkillInfo and C_SkillInfo.GetNumSkillLines and C_SkillInfo.GetSkillLineInfo then
    local header
    for i = 1, (Safe(C_SkillInfo.GetNumSkillLines()) or 0) do
      local info = C_SkillInfo.GetSkillLineInfo(i)
      if info then
        if info.isHeader then
          header = Safe(info.name)
        elseif Safe(info.name) then
          skills[#skills + 1] = {
            n = Safe(info.name), r = Safe(info.rank), m = Safe(info.maxRank),
            h = header, cat = Safe(info.skillLineCategoryID), id = Safe(info.skillID),
          }
        end
      end
    end
  end
  if #skills == 0 and GetProfessions and GetProfessionInfo then
    local p = { GetProfessions() }
    for idx = 1, 5 do
      if p[idx] then
        local name, _, rank, maxRank = GetProfessionInfo(p[idx])
        if Safe(name) then
          skills[#skills + 1] = { n = Safe(name), r = Safe(rank), m = Safe(maxRank), h = "Professions", cat = 11 }
        end
      end
    end
  end
  if #skills > 0 then
    c.skills = skills
    c.skillsTime = time()
    Touch(c)
  end
end

local function SaveRecipes(c, prof, list, rank, maxRank)
  if not prof or prof == "" or prof == "UNKNOWN" or #list == 0 then return end
  table.sort(list, function(a, b) return a.n < b.n end)
  c.recipes[prof] = { t = time(), list = list, r = rank, m = maxRank }
  Touch(c)
end

function S.Recipes(c)
  local T = C_TradeSkillUI
  if T and T.GetAllRecipeIDs and T.GetRecipeInfo then
    -- Skip other players' or guild recipe lists.
    if (T.IsTradeSkillLinked and T.IsTradeSkillLinked())
      or (T.IsTradeSkillGuild and T.IsTradeSkillGuild())
      or (T.IsNPCCrafting and T.IsNPCCrafting()) then return end
    local base = T.GetBaseProfessionInfo and T.GetBaseProfessionInfo()
    local prof = base and Safe(base.professionName)
    if (not prof or prof == "") and T.GetChildProfessionInfo then
      local ch = T.GetChildProfessionInfo()
      prof = ch and Safe(ch.parentProfessionName or ch.professionName)
    end
    local ids = T.GetAllRecipeIDs()
    local list = {}
    for _, id in ipairs(ids or {}) do
      local r = T.GetRecipeInfo(id)
      if r and r.learned and Safe(r.name) then list[#list + 1] = { n = r.name, id = id } end
    end
    SaveRecipes(c, prof, list, base and Safe(base.skillLevel), base and Safe(base.maxSkillLevel))
    return
  end
  -- Older trade skill API, used only if the modern one is missing.
  if GetTradeSkillLine and GetNumTradeSkills and GetTradeSkillInfo then
    local prof, rank, maxRank = GetTradeSkillLine()
    local list = {}
    for i = 1, (GetNumTradeSkills() or 0) do
      local name, kind = GetTradeSkillInfo(i)
      if name and kind ~= "header" and kind ~= "subheader" then list[#list + 1] = { n = name } end
    end
    SaveRecipes(c, prof, list, rank, maxRank)
  end
end

function S.Crafts(c)
  if not (GetCraftDisplaySkillLine and GetNumCrafts and GetCraftInfo) then return end
  local prof, rank, maxRank = GetCraftDisplaySkillLine()
  local list = {}
  for i = 1, (GetNumCrafts() or 0) do
    local name, _, kind = GetCraftInfo(i)
    if name and kind ~= "header" then list[#list + 1] = { n = name } end
  end
  SaveRecipes(c, prof, list, rank, maxRank)
end

------------------------------------------------------------------------
-- Legacy: this character's spending in the three Legacy trees, and the
-- account's Legacy challenges (the game keeps them as achievements).
------------------------------------------------------------------------
local LC = Constants and Constants.LegacyConsts or {}
local LEGACY_TREES = {
  { id = LC.LEGACY_TREE_PROFESSIONS_ID or 1187, name = LEGACY_TREE_PROFESSIONS or "Professions" },
  { id = LC.LEGACY_TREE_ADVENTURE_ID or 1188, name = LEGACY_TREE_ADVENTURE or "Adventure" },
  { id = LC.LEGACY_TREE_PROGRESSION_ID or 1189, name = LEGACY_TREE_PROGRESSION or "Resourcefulness" },
}
local LEGACY_CURRENCY = LC.LEGACY_POINTS_TRAIT_CURRENCY_ID or 4225

local function NodeName(configID, info)
  local entryID = info.activeEntry and info.activeEntry.entryID or (info.entryIDs and info.entryIDs[1])
  if not entryID then return nil end
  local entry = C_Traits.GetEntryInfo(configID, entryID)
  local defID = entry and Safe(entry.definitionID)
  if not defID then return nil end
  local def = C_Traits.GetDefinitionInfo(defID)
  if not def then return nil end
  local name = Safe(def.overrideName)
  if (not name or name == "") and Safe(def.spellID) then
    if C_Spell and C_Spell.GetSpellName then name = Safe(C_Spell.GetSpellName(def.spellID))
    elseif GetSpellInfo then name = Safe((GetSpellInfo(def.spellID))) end
  end
  return name
end

function S.LegacyTrees(c)
  if not (C_Traits and C_Traits.GetConfigIDByTreeID and C_Traits.GetTreeNodes and C_Traits.GetNodeInfo) then return end
  local out = { t = time(), trees = {} }
  if C_LegacySystem and C_LegacySystem.GetCurrentLegacyPoints then
    out.points = Safe(C_LegacySystem.GetCurrentLegacyPoints())
  end
  local found = false
  for _, tree in ipairs(LEGACY_TREES) do
    local configID = Safe(C_Traits.GetConfigIDByTreeID(tree.id))
    if configID then
      found = true
      local t = { id = tree.id, n = tree.name, nodes = {} }
      if C_Traits.GetTreeCurrencyInfo then
        local cur = C_Traits.GetTreeCurrencyInfo(configID, tree.id, true)
        cur = cur and cur[1]
        if cur then
          t.spent = Safe(cur.spentInTree) or nil
          out.spent = Safe(cur.spent) or out.spent
          out.unspent = Safe(cur.quantity) or out.unspent
          out.max = Safe(cur.maxQuantity) or out.max
        end
      end
      local total = 0
      for _, nodeID in ipairs(C_Traits.GetTreeNodes(tree.id) or {}) do
        local info = C_Traits.GetNodeInfo(configID, nodeID)
        local rank = info and (Safe(info.ranksPurchased) or Safe(info.activeRank) or Safe(info.currentRank)) or 0
        if info and rank and rank > 0 then
          local name = NodeName(configID, info) or ("node " .. tostring(nodeID))
          t.nodes[#t.nodes + 1] = { n = name, r = rank, m = Safe(info.maxRanks) }
          total = total + rank
        end
      end
      table.sort(t.nodes, function(a, b) return a.n < b.n end)
      if not t.spent then t.spent = total end
      out.trees[#out.trees + 1] = t
    end
  end
  if not found then return end
  c.legacy = out
  Touch(c)
end

function S.LegacyChallenges(c)
  if not (GetCategoryList and GetCategoryNumAchievements and GetAchievementInfo) then return end
  local cats, list = {}, {}
  for _, catID in ipairs(GetCategoryList() or {}) do
    local catName, parentID
    if GetCategoryInfo then catName, parentID = GetCategoryInfo(catID) end
    cats[#cats + 1] = { id = catID, n = Safe(catName), p = Safe(parentID) }
    local num = Safe((GetCategoryNumAchievements(catID))) or 0
    for i = 1, num do
      local id, name, _, completed, month, day, year, _, _, _, _, _, mine, earnedBy = GetAchievementInfo(catID, i)
      id = Safe(id)
      if id then
        local a = { id = id, n = Safe(name), cat = catID, done = Safe(completed) and true or false,
          mine = Safe(mine) and true or false, by = Safe(earnedBy) }
        if a.done and Safe(year) then a.date = string.format("20%02d-%02d-%02d", Safe(year) or 0, Safe(month) or 0, Safe(day) or 0) end
        if C_Traits and C_Traits.GetTraitCurrencyForAchievement then
          a.pts = Safe(C_Traits.GetTraitCurrencyForAchievement(LEGACY_CURRENCY, id))
        end
        local nc = GetAchievementNumCriteria and Safe(GetAchievementNumCriteria(id)) or 0
        if nc and nc > 0 then
          a.crit = {}
          for k = 1, nc do
            local str, _, done, q, rq = GetAchievementCriteriaInfo(id, k)
            a.crit[k] = { n = Safe(str), done = Safe(done) and true or false, q = Safe(q), rq = Safe(rq) }
          end
        end
        list[#list + 1] = a
      end
    end
  end
  if #list == 0 then return end
  c.legacyChallenges = { t = time(), cats = cats, list = list }
  Touch(c)
end

------------------------------------------------------------------------
-- Talents: each talent group (primary and, once bought, secondary), with
-- the points in each of the class's trees and the talents taken.
------------------------------------------------------------------------
function S.Talents(c)
  if not (C_Traits and C_Traits.GetConfigInfo and C_Traits.GetTreeNodes and C_Traits.GetNodeInfo) then return end
  local SI = C_SpecializationInfo
  local active = SI and SI.GetActiveSpecGroup and Safe(SI.GetActiveSpecGroup()) or 1
  local numGroups = GetNumSpecGroups and Safe(GetNumSpecGroups()) or 1
  if not numGroups or numGroups < 1 then numGroups = 1 end
  local groupNames = { DUAL_SPEC_PRIMARY or "Primary", DUAL_SPEC_SECONDARY or "Secondary" }
  local out = { t = time(), active = active, specs = {} }
  for g = 1, numGroups do
    local configID = SI and SI.GetCombatConfigIDForSpecGroup and Safe(SI.GetCombatConfigIDForSpecGroup(g))
    if not configID and g == active and C_ClassTalents and C_ClassTalents.GetActiveConfigID then
      configID = Safe(C_ClassTalents.GetActiveConfigID())
    end
    local cfg = configID and C_Traits.GetConfigInfo(configID)
    local treeID = cfg and cfg.treeIDs and Safe(cfg.treeIDs[1])
    if treeID then
      local groups, order = {}, {}
      local infos = C_Traits.GetGroupDisplayInfoByTreeID and C_Traits.GetGroupDisplayInfoByTreeID(treeID) or {}
      for _, gi in ipairs(infos) do
        local gid = Safe(gi.groupID)
        if gid and not groups[gid] then
          groups[gid] = { n = Safe(gi.displayName), o = Safe(gi.orderIndex) or #order, spent = 0, nodes = {} }
          order[#order + 1] = gid
        end
      end
      local spec = { n = groupNames[g] or ("Group " .. g), trees = {}, total = 0 }
      local other = { n = "Other", o = 999, spent = 0, nodes = {} }
      for _, nodeID in ipairs(C_Traits.GetTreeNodes(treeID) or {}) do
        local info = C_Traits.GetNodeInfo(configID, nodeID)
        local rank = info and (Safe(info.ranksPurchased) or Safe(info.activeRank) or Safe(info.currentRank)) or 0
        if info and rank and rank > 0 then
          local home = other
          for _, gid in ipairs(info.groupIDs or {}) do
            if groups[Safe(gid)] then home = groups[Safe(gid)]; break end
          end
          home.nodes[#home.nodes + 1] = { n = NodeName(configID, info) or ("talent " .. tostring(nodeID)), r = rank, m = Safe(info.maxRanks) }
          home.spent = home.spent + rank
          spec.total = spec.total + rank
        end
      end
      table.sort(order, function(a, b) return (groups[a].o or 0) < (groups[b].o or 0) end)
      for _, gid in ipairs(order) do spec.trees[#spec.trees + 1] = groups[gid] end
      if #other.nodes > 0 then spec.trees[#spec.trees + 1] = other end
      for _, t in ipairs(spec.trees) do t.o = nil end
      if C_Traits.GenerateImportString then
        local ok, str = pcall(C_Traits.GenerateImportString, configID)
        if ok and type(Safe(str)) == "string" and str ~= "" then spec.code = str end
      end
      out.specs[#out.specs + 1] = spec
      if g == active then out.activeIndex = #out.specs end
    end
  end
  if #out.specs == 0 then return end
  c.talents = out
  Touch(c)
end

------------------------------------------------------------------------
-- Events
------------------------------------------------------------------------
local pending = {}
local function Schedule(name, delay)
  if pending[name] or not AL.db then return end
  pending[name] = true
  C_Timer.After(delay or 0.5, function()
    pending[name] = nil
    local c = AL.Me()
    if c and S[name] then try(S[name], c) end
  end)
end
AL.Schedule = Schedule

local function SetBank(open)
  AL.bankOpen = open
  if open then Schedule("Bank", 1) end
end

local function SetMail(open)
  AL.mailOpen = open
  if open then Schedule("Mail", 1) end
end

local handlers = {}

handlers.ADDON_LOADED = function(name)
  if name ~= ADDON_NAME then return end
  AL.Init()
end

handlers.PLAYER_LOGIN = function()
  if AL.UI and AL.UI.SetupLauncher then AL.UI.SetupLauncher() end
end

handlers.PLAYER_ENTERING_WORLD = function()
  Schedule("Basics", 2)
  Schedule("Bags", 3)
  Schedule("Equipped", 3)
  Schedule("Skills", 4)
  Schedule("LegacyTrees", 6)
  Schedule("Talents", 5)
  Schedule("LegacyChallenges", 8)
  if C_Timer and AL.UI and AL.UI.RefreshMinimapButton then
    C_Timer.After(3, function() pcall(AL.UI.RefreshMinimapButton) end)
  end
end

for _, ev in ipairs({ "PLAYER_LEVEL_UP", "PLAYER_XP_UPDATE", "UPDATE_EXHAUSTION", "PLAYER_MONEY",
  "ZONE_CHANGED_NEW_AREA", "PLAYER_GUILD_UPDATE" }) do
  handlers[ev] = function() Schedule("Basics", 1) end
end

handlers.BAG_UPDATE_DELAYED = function()
  Schedule("Bags", 0.5)
  Schedule("Basics", 1) -- also refreshes gold, in case it wasn't ready at login
  if AL.bankOpen then Schedule("Bank", 0.5) end
end
handlers.PLAYERBANKSLOTS_CHANGED = function() if AL.bankOpen then Schedule("Bank", 0.5) end end
handlers.PLAYERREAGENTBANKSLOTS_CHANGED = handlers.PLAYERBANKSLOTS_CHANGED
handlers.PLAYER_EQUIPMENT_CHANGED = function() Schedule("Equipped", 0.5) end

handlers.BANKFRAME_OPENED = function() SetBank(true) end
handlers.BANKFRAME_CLOSED = function() AL.bankOpen = false end
handlers.MAIL_SHOW = function() SetMail(true) end
handlers.MAIL_CLOSED = function() AL.mailOpen = false end
handlers.MAIL_INBOX_UPDATE = function() if AL.mailOpen then Schedule("Mail", 0.5) end end

local function InteractionType(name)
  return Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType[name]
end
handlers.PLAYER_INTERACTION_MANAGER_FRAME_SHOW = function(kind)
  if kind ~= nil and kind == InteractionType("Banker") then SetBank(true)
  elseif kind ~= nil and kind == InteractionType("MailInfo") then SetMail(true) end
end
handlers.PLAYER_INTERACTION_MANAGER_FRAME_HIDE = function(kind)
  if kind ~= nil and kind == InteractionType("Banker") then AL.bankOpen = false
  elseif kind ~= nil and kind == InteractionType("MailInfo") then AL.mailOpen = false end
end

handlers.SKILL_LINES_CHANGED = function() Schedule("Skills", 1) end
handlers.CHAT_MSG_SKILL = handlers.SKILL_LINES_CHANGED

for _, ev in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_DATA_SOURCE_CHANGED",
  "TRADE_SKILL_UPDATE", "NEW_RECIPE_LEARNED" }) do
  handlers[ev] = function() Schedule("Recipes", 1) end
end
handlers.CRAFT_SHOW = function() Schedule("Crafts", 1) end
for _, ev in ipairs({ "TRAIT_CONFIG_UPDATED", "TRAIT_TREE_CURRENCY_INFO_UPDATED", "TRAIT_NODE_CHANGED" }) do
  handlers[ev] = function() Schedule("LegacyTrees", 2); Schedule("Talents", 2) end
end
for _, ev in ipairs({ "PLAYER_TALENT_UPDATE", "ACTIVE_TALENT_GROUP_CHANGED", "TRAIT_CONFIG_LIST_UPDATED" }) do
  handlers[ev] = function() Schedule("Talents", 2) end
end
handlers.ACHIEVEMENT_EARNED = function() Schedule("LegacyChallenges", 3); Schedule("LegacyTrees", 3) end
-- Fires often (kills, loot), so wait a while; repeats within the wait are ignored.
handlers.CRITERIA_UPDATE = function() Schedule("LegacyChallenges", 15) end
handlers.CRAFT_UPDATE = handlers.CRAFT_SHOW

handlers.PLAYER_LOGOUT = function()
  -- Don't rescan here: while logging out the game already reports 0 gold
  -- (and no guild), which would overwrite the real values. Everything was
  -- recorded when it last changed, so just write the file.
  AL.WriteExport()
  -- The sync program owns AltLedgerShared. Clearing it here stops the game
  -- from saving this session's (older) copy over a newer one; what we read
  -- is kept in AltLedgerDB.others.
  AltLedgerShared = nil
end

local frame = CreateFrame("Frame")
for ev in pairs(handlers) do
  -- Some events may not exist on this client; skip those quietly.
  pcall(frame.RegisterEvent, frame, ev)
end
frame:SetScript("OnEvent", function(_, ev, ...)
  local h = handlers[ev]
  if h then try(h, ...) end
end)
