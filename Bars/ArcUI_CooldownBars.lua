-- ===================================================================
-- ArcUI_CooldownBars.lua
-- v3.0.1: Added charge count display for cooldown duration bars
--   - Duration bars for charge spells now show currentText/maxText
--   - Uses same showText/showMaxText settings as charge bars
--   - Positioning via chargeTextAnchor and offsets
-- v3.0.0: Spell Catalog + Bar Type Tracking
-- Step 1: Catalog system only - bar rendering added later
-- ===================================================================

local ADDON, ns = ...
ns.CooldownBars = ns.CooldownBars or {}

-- Physical-pixel-aware snap: matches the rounding used by CDMGroups icon sizing
-- (GetSlotDimensions) so bar widths align exactly with icon grid widths.
-- Formula: floor(n / pmult + 0.5) * pmult  where pmult = (768/screenH) / UIScale
local function PixelSnap(n, effectiveScale)
  local _, h = GetPhysicalScreenSize()
  local s = effectiveScale or UIParent:GetScale()
  if h and h > 0 and s and s > 0 then
    local pmult = (768 / h) / s
    return math.floor(n / pmult + 0.5) * pmult
  end
  return math.floor(n + 0.5)
end

-- Same 1-pixel rounding grid CDMGroups uses for _slotAreaW.
local function SnapToGroupPx(n)
  if ns.BarGroupAlign and ns.BarGroupAlign.SnapToGroupPx then
    return ns.BarGroupAlign.SnapToGroupPx(n)
  end
  local _, h = GetPhysicalScreenSize()
  local s = UIParent:GetScale()
  if h and h > 0 and s and s > 0 then
    local pmult = (768 / h) / s
    return math.floor(n / pmult + 0.5) * pmult
  end
  return math.floor(n + 0.5)
end

-- Live X inset from container BOTTOMLEFT to first icon left edge.
local function GetActualIconInset(group)
  if ns.BarGroupAlign and ns.BarGroupAlign.GetIconInsetX then
    return ns.BarGroupAlign.GetIconInsetX(group)
  end
  return 0
end

-- Live Y inset from container TOP to first icon top edge.
local function GetActualIconInsetY(group)
  if ns.BarGroupAlign and ns.BarGroupAlign.GetIconInsetY then
    return ns.BarGroupAlign.GetIconInsetY(group)
  end
  return 0
end

-- ===================================================================
-- DEBUG LOGGING
-- ===================================================================
ns.CooldownBars.debugLog = {}
ns.CooldownBars.maxLogLines = 100

local function SafeToString(val)
  if val == nil then return "nil" end
  if issecretvalue and issecretvalue(val) then return "** SECRET **" end
  local t = type(val)
  if t == "string" then return val end
  if t == "number" or t == "boolean" then return tostring(val) end
  -- Other types can carry a __tostring metamethod, which is the only thing that makes
  -- tostring throw. This is a debug logger, so report the type rather than pcall-guard it.
  return "<" .. t .. ">"
end

-- OFF BY DEFAULT AND FREE WHEN OFF. This had no gate at all: 62 call sites,
-- several on per-refresh paths, each doing a tostring + a date() + a table
-- insert (plus an O(n) table.remove once the ring filled) for every player,
-- forever, with nobody ever reading it. Turn it on with
-- /run ArcUI_NS.CooldownBars.debug = true  when a report needs it.
ns.CooldownBars.debug = false
local function Log(msg)
  if not ns.CooldownBars.debug then return end
  local safeMsg = SafeToString(msg)
  table.insert(ns.CooldownBars.debugLog, date("%H:%M:%S") .. " " .. safeMsg)
  if #ns.CooldownBars.debugLog > ns.CooldownBars.maxLogLines then
    table.remove(ns.CooldownBars.debugLog, 1)
  end
end
ns.CooldownBars.Log = Log

-- ===================================================================
-- MULTI-INSTANCE BAR ID HELPERS
-- barID = spellID (number) for instance 1, "spellID_N" (string) for N>1
-- barTypeKey = "cooldown" for instance 1, "cooldown_2" for instance 2, etc.
-- ===================================================================
local function MakeBarID(spellID, instance)
  if not instance or instance <= 1 then return spellID end
  return tostring(spellID) .. "_" .. instance
end

local function ParseBarID(barID)
  if type(barID) == "number" then return barID, 1 end
  local sid, inst = tostring(barID):match("^(%d+)_(%d+)$")
  if sid then return tonumber(sid), tonumber(inst) end
  return tonumber(tostring(barID)), 1
end

-- Get the config key for a barType + instance (e.g. "cooldown", "cooldown_2")
local function GetBarTypeKey(barType, instance)
  if not instance or instance <= 1 then return barType end
  return barType .. "_" .. instance
end

-- Get base barType from a possibly-suffixed key (e.g. "cooldown_2" -> "cooldown")
local function GetBaseBarType(barTypeKey)
  return barTypeKey:match("^(%a+)") or barTypeKey
end

-- Count how many instances of a given barType exist for a spellID
local function CountInstances(spellID, barType)
  local trackingTable
  if barType == "cooldown" then
    trackingTable = ns.CooldownBars.activeCooldowns
  elseif barType == "charge" then
    trackingTable = ns.CooldownBars.activeCharges
  elseif barType == "resource" then
    trackingTable = ns.CooldownBars.activeResources
  else
    return 0
  end
  if not trackingTable then return 0 end
  
  local count = 0
  for barID in pairs(trackingTable) do
    local sid = ParseBarID(barID)
    if sid == spellID then
      count = count + 1
    end
  end
  return count
end

-- Get next available instance number for a spell+barType
local function GetNextInstance(spellID, barType)
  local trackingTable
  if barType == "cooldown" then
    trackingTable = ns.CooldownBars.activeCooldowns
  elseif barType == "charge" then
    trackingTable = ns.CooldownBars.activeCharges
  elseif barType == "resource" then
    trackingTable = ns.CooldownBars.activeResources
  else
    return 1
  end
  if not trackingTable then return 1 end
  
  local maxInst = 0
  for barID in pairs(trackingTable) do
    local sid, inst = ParseBarID(barID)
    if sid == spellID and inst > maxInst then
      maxInst = inst
    end
  end
  return maxInst + 1
end

-- Expose helpers for options
ns.CooldownBars.MakeBarID = MakeBarID
ns.CooldownBars.ParseBarID = ParseBarID
ns.CooldownBars.GetBarTypeKey = GetBarTypeKey
ns.CooldownBars.GetBaseBarType = GetBaseBarType
ns.CooldownBars.CountInstances = CountInstances
ns.CooldownBars.GetNextInstance = GetNextInstance

-- ===================================================================
-- HELPER: CONFIGURE STATUSBAR FOR CRISP RENDERING
-- Prevents pixel snapping artifacts
-- ===================================================================
local function ConfigureStatusBar(bar)
  if not bar then return end
  -- Note: SetRotatesTexture is set later when orientation is known
  local tex = bar:GetStatusBarTexture()
  if tex then
    tex:SetSnapToPixelGrid(false)
    tex:SetTexelSnappingBias(0)
  end
end

-- ===================================================================
-- DATABASE DEFAULTS (merged into ArcUI's defaults)
-- ===================================================================
ns.CooldownBars.dbDefaults = {
  -- Active bars (saved as lists of spellIDs)
  cooldownBars = {},      -- { spellID1, spellID2, ... } Duration bars
  chargeBars = {},        -- { spellID1, spellID2, ... } Charge bars
  resourceBars = {},      -- { [spellID] = true or customMax } Resource bars
  -- Manually added spells (not from scan)
  manualSpells = {},      -- { spellID1, spellID2, ... }
  -- Removed/hidden spells (excluded from scan)
  hiddenSpells = {},      -- { [spellID] = true }
  -- Per-bar settings
  barSettings = {},       -- { [spellID] = { color, thresholds, etc } }
}

-- ===================================================================
-- SPELL CATALOG (matches CDT.config.testSpells structure)
-- ===================================================================
ns.CooldownBars.spellCatalog = {}

-- Active bar tracking (spellID -> barIndex, or timerID -> barIndex for timers)
ns.CooldownBars.activeCooldowns = {}  -- Duration bars
ns.CooldownBars.activeCharges = {}    -- Charge bars
ns.CooldownBars.activeResources = {}  -- Resource bars
ns.CooldownBars.activeTimers = {}     -- Timer bars (timerID -> barIndex)

-- Flag to prevent SaveBarConfig from running during RestoreBarConfig
-- (AddCooldownBar/AddChargeBar call SaveBarConfig, which would overwrite the DB mid-restore)
local isRestoring = false

-- Forward declaration for UpdateTimerBar (defined later, called by ForceUpdate)
local UpdateTimerBar

-- Flag to track if RestoreBarConfig has completed at least once
-- Prevents SaveBarConfig from overwriting saved bars if reload happened mid-combat
local hasRestoredBars = false

-- ===================================================================
-- DATABASE ACCESS HELPERS
-- ===================================================================
local function GetDB()
  -- ns.db is set by ArcUI_DB.lua after AceDB initializes
  -- Store our data in char.cooldownBarSetup (separate from existing cooldownBars structure)
  if ns.db and ns.db.char then
    if not ns.db.char.cooldownBarSetup then
      ns.db.char.cooldownBarSetup = {}
    end
    return ns.db.char.cooldownBarSetup
  end
  return nil
end

local function EnsureDBStructure()
  local db = GetDB()
  if not db then return end
  
  db.activeCooldowns = db.activeCooldowns or {}
  db.activeCharges = db.activeCharges or {}
  db.activeResources = db.activeResources or {}
  db.manualSpells = db.manualSpells or {}
  db.hiddenSpells = db.hiddenSpells or {}
end

-- ===================================================================
-- PREVIEW MODE HELPERS
-- ===================================================================
-- Preview opacity for bars that would be hidden but options panel is open
local PREVIEW_OPACITY = 0.4

-- ===================================================================
-- HIDE CONDITION EVALUATOR
-- Reads CDMGroups state variables (already event-driven via CDMGroupsInitFrame)
-- to evaluate "Hide When..." conditions. Same table format as CDMGroups visibility.
-- Zero cost: CDMGroups already tracks all state, we just read the booleans.
-- ===================================================================

ns.CooldownBars = ns.CooldownBars or {}

-- Base condition labels (shared by all classes)
local HIDE_CONDITIONS_BASE = {
  hideOOC          = "Out of Combat",
  hideInCombat     = "In Combat",
  hideMounted      = "Mounted",
  hideInVehicle    = "In Vehicle / Taxi",
  hideDead         = "Dead / Ghost",
  hideResting      = "Resting (City/Inn)",
  hideSolo         = "Solo (Not in Group)",
  hideInGroup      = "In Group",
  hideInRaid       = "In Raid",
  hideInInstance   = "In Instance",
  hideInEncounter  = "Boss Encounter",
  hideInPetBattle  = "In Pet Battle",
  hidePvP          = "PvP Flagged",
  hideDragonriding = "Skyriding",
  hideNoTarget     = "No Target",
  hideHasTarget    = "Has Target",
  hideNoFocus      = "No Focus Target",
  hideHasFocus     = "Has Focus Target",
  hideNotCasting   = "Not Casting",
  hideCasting      = "While Casting",
  hideStealthed    = "Stealthed",
  hideFlying       = "Flying",
  hideSwimming     = "Swimming",
}
local HIDE_CONDITION_ORDER_BASE = {
  "hideOOC", "hideInCombat", "hideMounted", "hideInVehicle",
  "hideDead", "hideResting", "hideSolo", "hideInGroup",
  "hideInRaid", "hideInInstance", "hideInEncounter",
  "hideInPetBattle", "hidePvP", "hideDragonriding",
  "hideNoTarget", "hideHasTarget", "hideNoFocus", "hideHasFocus", "hideNotCasting", "hideCasting",
  "hideStealthed", "hideFlying", "hideSwimming",
}

-- Class-specific form/stance labels and order
local FORM_STANCE_CONDITIONS = {
  DRUID = {
    labels = {
      hideInCasterForm  = "|cff00cc66Form:|r Caster / No Form",
      hideInCatForm     = "|cff00cc66Form:|r Cat",
      hideInBearForm    = "|cff00cc66Form:|r Bear",
      hideInMoonkinForm = "|cff00cc66Form:|r Moonkin",
      hideInTravelForm  = "|cff00cc66Form:|r Travel / Flight",
      hideInTreeForm    = "|cff00cc66Form:|r Tree of Life",
    },
    order = {
      "hideInCasterForm", "hideInCatForm", "hideInBearForm",
      "hideInMoonkinForm", "hideInTravelForm", "hideInTreeForm",
    },
  },
  WARRIOR = {
    labels = {
      hideInNoStance        = "|cffC79C6EStance:|r No Stance",
      hideInBattleStance    = "|cffC79C6EStance:|r Battle Stance",
      hideInDefensiveStance = "|cffC79C6EStance:|r Defensive Stance",
    },
    order = { "hideInNoStance", "hideInBattleStance", "hideInDefensiveStance" },
  },
  PRIEST = {
    labels = {
      hideInNoStance   = "|cff69CCF0Form:|r No Shadowform",
      hideInShadowform = "|cff69CCF0Form:|r Shadowform",
    },
    order = { "hideInNoStance", "hideInShadowform" },
  },
  ROGUE = {
    labels = {
      hideInNoStance = "|cffFFF468State:|r Not Stealthed",
      hideInStealth  = "|cffFFF468State:|r Stealthed",
    },
    order = { "hideInNoStance", "hideInStealth" },
  },
}

-- Build class-appropriate conditions table (cached per class)
local cachedConditions = nil
local cachedConditionsClass = nil

function ns.CooldownBars.GetHideConditions()
  local _, playerClass = UnitClass("player")
  if cachedConditions and cachedConditionsClass == playerClass then
    return cachedConditions
  end
  -- Start with base conditions
  local merged = {}
  for k, v in pairs(HIDE_CONDITIONS_BASE) do merged[k] = v end
  -- Add class-specific form/stance conditions
  local classData = FORM_STANCE_CONDITIONS[playerClass]
  if classData then
    for k, v in pairs(classData.labels) do merged[k] = v end
  end
  cachedConditions = merged
  cachedConditionsClass = playerClass
  return merged
end

function ns.CooldownBars.GetHideConditionOrder()
  local _, playerClass = UnitClass("player")
  local order = {}
  for _, v in ipairs(HIDE_CONDITION_ORDER_BASE) do order[#order + 1] = v end
  local classData = FORM_STANCE_CONDITIONS[playerClass]
  if classData then
    for _, v in ipairs(classData.order) do order[#order + 1] = v end
  end
  return order
end

-- Keep legacy HIDE_CONDITIONS as the base table for backward compat
ns.CooldownBars.HIDE_CONDITIONS = HIDE_CONDITIONS_BASE
ns.CooldownBars.HIDE_CONDITION_ORDER = HIDE_CONDITION_ORDER_BASE

-- Evaluate hide conditions against CDMGroups state (or direct API fallback)
-- Returns true if bar should be HIDDEN
-- hideLogic: "any" (default) = hide if ANY condition matches, "all" = hide only when ALL match
local function EvaluateHideConditions(hideWhen, hideLogic)
  if not hideWhen or type(hideWhen) ~= "table" then return false end
  if not next(hideWhen) then return false end  -- Empty table = no conditions
  
  local useMatchAll = (hideLogic == "all")
  
  -- Read from CDMGroups state (already event-driven, zero-cost reads)
  local G = ns.CDMGroups
  if G then
    if useMatchAll then
      -- Match All: hide only when EVERY checked condition is currently true
      local hasAnyCondition = false
      local allConditionsMet = true
      
      if hideWhen.hideOOC then hasAnyCondition = true; if G.inCombat then allConditionsMet = false end end
      if hideWhen.hideInCombat then hasAnyCondition = true; if not G.inCombat then allConditionsMet = false end end
      if hideWhen.hideMounted then hasAnyCondition = true; if not G.isMounted then allConditionsMet = false end end
      if hideWhen.hideInVehicle then hasAnyCondition = true; if not G.inVehicle then allConditionsMet = false end end
      if hideWhen.hideDead then hasAnyCondition = true; if not G.isDead then allConditionsMet = false end end
      if hideWhen.hideResting then hasAnyCondition = true; if not G.isResting then allConditionsMet = false end end
      if hideWhen.hideSolo then hasAnyCondition = true; if G.inGroup then allConditionsMet = false end end
      if hideWhen.hideInGroup then hasAnyCondition = true; if not G.inGroup then allConditionsMet = false end end
      if hideWhen.hideInRaid then hasAnyCondition = true; if not G.inRaid then allConditionsMet = false end end
      if hideWhen.hideInInstance then hasAnyCondition = true; if not G.inInstance then allConditionsMet = false end end
      if hideWhen.hideInEncounter then hasAnyCondition = true; if not G.inEncounter then allConditionsMet = false end end
      if hideWhen.hideInPetBattle then hasAnyCondition = true; if not G.inPetBattle then allConditionsMet = false end end
      if hideWhen.hidePvP then hasAnyCondition = true; if not G.isPvP then allConditionsMet = false end end
      if hideWhen.hideDragonriding then hasAnyCondition = true; if not G.isDragonriding then allConditionsMet = false end end
      if hideWhen.hideNoTarget then hasAnyCondition = true; if G.hasTarget then allConditionsMet = false end end
      if hideWhen.hideHasTarget then hasAnyCondition = true; if not G.hasTarget then allConditionsMet = false end end
      if hideWhen.hideNoFocus then hasAnyCondition = true; if G.hasFocus then allConditionsMet = false end end
      if hideWhen.hideHasFocus then hasAnyCondition = true; if not G.hasFocus then allConditionsMet = false end end
      if hideWhen.hideNotCasting then hasAnyCondition = true; if G.isCasting then allConditionsMet = false end end
      if hideWhen.hideCasting then hasAnyCondition = true; if not G.isCasting then allConditionsMet = false end end
      if hideWhen.hideStealthed then hasAnyCondition = true; if not G.isStealthed then allConditionsMet = false end end
      if hideWhen.hideFlying then hasAnyCondition = true; if not G.isFlying then allConditionsMet = false end end
      if hideWhen.hideSwimming then hasAnyCondition = true; if not G.isSwimming then allConditionsMet = false end end
      -- Form/stance conditions (Druid)
      local df = G.druidForm
      if hideWhen.hideInCasterForm then hasAnyCondition = true; if df ~= "caster" then allConditionsMet = false end end
      if hideWhen.hideInCatForm then hasAnyCondition = true; if df ~= "cat" then allConditionsMet = false end end
      if hideWhen.hideInBearForm then hasAnyCondition = true; if df ~= "bear" then allConditionsMet = false end end
      if hideWhen.hideInMoonkinForm then hasAnyCondition = true; if df ~= "moonkin" then allConditionsMet = false end end
      if hideWhen.hideInTravelForm then hasAnyCondition = true; if df ~= "travel" then allConditionsMet = false end end
      if hideWhen.hideInTreeForm then hasAnyCondition = true; if df ~= "tree" then allConditionsMet = false end end
      -- Stance conditions (Warrior/Priest/Rogue)
      local cs = G.currentStance
      if hideWhen.hideInBattleStance then hasAnyCondition = true; if cs ~= "battleStance" then allConditionsMet = false end end
      if hideWhen.hideInDefensiveStance then hasAnyCondition = true; if cs ~= "defensiveStance" then allConditionsMet = false end end
      if hideWhen.hideInShadowform then hasAnyCondition = true; if cs ~= "shadowform" then allConditionsMet = false end end
      if hideWhen.hideInStealth then hasAnyCondition = true; if cs ~= "stealth" then allConditionsMet = false end end
      if hideWhen.hideInNoStance then hasAnyCondition = true; if not (cs == "none" and df == "caster") then allConditionsMet = false end end
      
      return hasAnyCondition and allConditionsMet
    else
      -- Match Any (default): hide if ANY checked condition is true
    if hideWhen.hideOOC and not G.inCombat then return true end
    if hideWhen.hideInCombat and G.inCombat then return true end
    if hideWhen.hideMounted and G.isMounted then return true end
    if hideWhen.hideInVehicle and G.inVehicle then return true end
    if hideWhen.hideDead and G.isDead then return true end
    if hideWhen.hideResting and G.isResting then return true end
    if hideWhen.hideSolo and not G.inGroup then return true end
    if hideWhen.hideInGroup and G.inGroup then return true end
    if hideWhen.hideInRaid and G.inRaid then return true end
    if hideWhen.hideInInstance and G.inInstance then return true end
    if hideWhen.hideInEncounter and G.inEncounter then return true end
    if hideWhen.hideInPetBattle and G.inPetBattle then return true end
    if hideWhen.hidePvP and G.isPvP then return true end
    if hideWhen.hideDragonriding and G.isDragonriding then return true end
    if hideWhen.hideNoTarget and not G.hasTarget then return true end
    if hideWhen.hideHasTarget and G.hasTarget then return true end
    if hideWhen.hideNoFocus and not G.hasFocus then return true end
    if hideWhen.hideHasFocus and G.hasFocus then return true end
    if hideWhen.hideNotCasting and not G.isCasting then return true end
    if hideWhen.hideCasting and G.isCasting then return true end
    if hideWhen.hideStealthed and G.isStealthed then return true end
    if hideWhen.hideFlying and G.isFlying then return true end
    if hideWhen.hideSwimming and G.isSwimming then return true end
    -- Form/stance conditions (Druid)
    local df = G.druidForm
    if hideWhen.hideInCasterForm and df == "caster" then return true end
    if hideWhen.hideInCatForm and df == "cat" then return true end
    if hideWhen.hideInBearForm and df == "bear" then return true end
    if hideWhen.hideInMoonkinForm and df == "moonkin" then return true end
    if hideWhen.hideInTravelForm and df == "travel" then return true end
    if hideWhen.hideInTreeForm and df == "tree" then return true end
    -- Stance conditions (Warrior/Priest/Rogue)
    local cs = G.currentStance
    if hideWhen.hideInBattleStance and cs == "battleStance" then return true end
    if hideWhen.hideInDefensiveStance and cs == "defensiveStance" then return true end
    if hideWhen.hideInShadowform and cs == "shadowform" then return true end
    if hideWhen.hideInStealth and cs == "stealth" then return true end
    if hideWhen.hideInNoStance and cs == "none" and df == "caster" then return true end
    end
  else
    -- Fallback: direct API calls (CDMGroups not loaded) - always uses "match any"
    if hideWhen.hideOOC and not UnitAffectingCombat("player") then return true end
    if hideWhen.hideInCombat and InCombatLockdown() then return true end
    if hideWhen.hideMounted and IsMounted() then return true end
    if hideWhen.hideInVehicle and (UnitInVehicle("player") or UnitOnTaxi("player")) then return true end
    if hideWhen.hideDead and UnitIsDeadOrGhost("player") then return true end
    if hideWhen.hideResting and IsResting() then return true end
    if hideWhen.hideSolo and not IsInGroup() then return true end
    if hideWhen.hideInGroup and IsInGroup() then return true end
    if hideWhen.hideInRaid and IsInRaid() then return true end
    if hideWhen.hideInInstance and IsInInstance() then return true end
    if hideWhen.hideInEncounter then --[[ Can't detect without CDMGroups ]] end
    if hideWhen.hideInPetBattle and C_PetBattles and C_PetBattles.IsInBattle() then return true end
    if hideWhen.hidePvP and (UnitIsPVP("player") or UnitIsPVPFreeForAll("player")) then return true end
    if hideWhen.hideDragonriding and UnitPowerBarID("player") == 631 then return true end
    if hideWhen.hideNoTarget and not UnitExists("target") then return true end
    if hideWhen.hideHasTarget and UnitExists("target") then return true end
    if hideWhen.hideNoFocus and not UnitExists("focus") then return true end
    if hideWhen.hideHasFocus and UnitExists("focus") then return true end
    -- Casting: no reliable non-secret API fallback, skip in fallback
    -- (events won't be tracked without CDMGroups, so these won't fire)
    if hideWhen.hideStealthed and IsStealthed() then return true end
    if hideWhen.hideFlying and IsFlying() then return true end
    if hideWhen.hideSwimming and IsSwimming() then return true end
  end
  return false
end

-- Get hideWhen table from cfg, with backward compat migration from old hideOutOfCombat
local function GetHideWhen(cfg)
  if not cfg or not cfg.behavior then return nil end
  -- New format
  if cfg.behavior.hideWhen and type(cfg.behavior.hideWhen) == "table" then
    -- Migrate old hideOutOfCombat if it's still set alongside new table
    if cfg.behavior.hideOutOfCombat then
      cfg.behavior.hideWhen.hideOOC = true
      cfg.behavior.hideOutOfCombat = nil
    end
    return cfg.behavior.hideWhen
  end
  -- Migrate old hideOutOfCombat → hideWhen table
  if cfg.behavior.hideOutOfCombat then
    cfg.behavior.hideWhen = { hideOOC = true }
    cfg.behavior.hideOutOfCombat = nil
    return cfg.behavior.hideWhen
  end
  return nil
end

-- Expose for Display bars, Resources, and other modules
ns.CooldownBars.EvaluateHideConditions = EvaluateHideConditions
ns.CooldownBars.GetHideWhen = GetHideWhen

-- Returns the alpha to use when hideWhen conditions trigger (0 = fully hidden, >0 = faded)
function ns.CooldownBars.GetHideWhenAlpha(cfg)
  if not cfg or not cfg.behavior then return 0 end
  return cfg.behavior.hideWhenAlpha or 0
end

-- Check if ArcUI options panel is currently open
local function IsOptionsPanelOpen()
  local AceConfigDialog = LibStub and LibStub("AceConfigDialog-3.0", true)
  if AceConfigDialog and AceConfigDialog.OpenFrames then
    return AceConfigDialog.OpenFrames["ArcUI"] ~= nil
  end
  return false
end

-- ===================================================================
-- SPELL EXCLUSIONS (matches CDT)
-- ===================================================================
local EXCLUDED_SPELLS = {
  -- Dragonriding/Skyriding
  [372608] = true, [361584] = true, [372610] = true, [358267] = true,
  [361469] = true, [404468] = true,
  -- Generic/Utility
  [125439] = true, [6603] = true,
  -- DH Passive Talents
  [339924] = true, [320415] = true, [258881] = true, [206416] = true,
  [258876] = true, [258860] = true, [343311] = true, [347461] = true,
  [388114] = true, [389694] = true, [390163] = true, [442688] = true,
  [388116] = true, [382197] = true,
}

local RACIAL_SPELLS = {
  [58984] = true, [20594] = true, [20589] = true, [59752] = true,
  [7744] = true, [255654] = true, [312411] = true,
}

local function ShouldExclude(spellID, spellName)
  if EXCLUDED_SPELLS[spellID] then return true end
  if RACIAL_SPELLS[spellID] then return true end
  if not spellName then return true end
  
  -- Check user-hidden spells from database
  local db = GetDB()
  if db and db.hiddenSpells and db.hiddenSpells[spellID] then
    return true
  end
  
  local lowerName = spellName:lower()
  if lowerName:find("passive") then return true end
  if lowerName:find("dragonriding") or lowerName:find("skyriding") then return true end
  if lowerName:find("skyward") or lowerName:find("surge forward") then return true end
  if lowerName:find("whirling") or lowerName:find("bronze timelock") then return true end
  if lowerName:find("aerial halt") then return true end
  if lowerName:find("battle pet") or lowerName:find("revive pet") then return true end
  
  return false
end

-- ===================================================================
-- SCAN SPELLBOOK (matches CDT.ScanSpellbook)
-- ===================================================================
function ns.CooldownBars.ScanPlayerSpells()
  wipe(ns.CooldownBars.spellCatalog)
  
  if InCombatLockdown() then
    Log("Cannot scan during combat")
    return 0
  end
  
  Log("=== Starting Spell Scan ===")
  
  local seenSpellIDs = {}
  
  -- Helper to add a spell
  local function AddSpell(spellID, source)
    if not spellID or spellID == 0 then return end
    if seenSpellIDs[spellID] then return end
    
    local spellName = C_Spell.GetSpellName(spellID)
    if not spellName then return end
    
    -- Skip passives
    if C_Spell.IsSpellPassive(spellID) then
      Log("  PASSIVE: " .. spellName .. " (ID:" .. spellID .. ")")
      return
    end
    
    -- Check subtext for "Passive"
    local subtext = C_Spell.GetSpellSubtext(spellID)
    if subtext and subtext:lower():find("passive") then
      Log("  PASSIVE SUBTEXT: " .. spellName .. " (ID:" .. spellID .. ")")
      return
    end
    
    -- Skip excluded spells
    if ShouldExclude(spellID, spellName) then
      Log("  EXCLUDED: " .. spellName .. " (ID:" .. spellID .. ")")
      return
    end
    
    -- Check if spell has info
    local spellInfo = C_Spell.GetSpellInfo(spellID)
    if not spellInfo then
      Log("  NO INFO: " .. spellName .. " (ID:" .. spellID .. ")")
      return
    end
    
    local chargeInfo = C_Spell.GetSpellCharges(spellID)
    -- Only MULTI-charge spells (maxCharges > 1) are charge spells. Single-charge
    -- spells (maxCharges == 1, e.g. Evoker Fire Breath) return non-nil chargeInfo but
    -- behave as normal cooldowns -- treating them as charge spells kept them OUT of the
    -- cooldown-bar picker and made a cooldown bar render the 0/1 charge count.
    local hasCharges = (chargeInfo ~= nil and chargeInfo.maxCharges ~= nil and chargeInfo.maxCharges > 1)
    local maxCharges = 0

    if hasCharges and chargeInfo.maxCharges then
      maxCharges = chargeInfo.maxCharges
    end
    
    -- Check if it has cooldown API
    local hasCooldown = true
    if not hasCharges then
      local cdInfo = C_Spell.GetSpellCooldown(spellID)
      if not cdInfo then
        Log("  NO COOLDOWN API: " .. spellName .. " (ID:" .. spellID .. ")")
        hasCooldown = false
      end
    end
    
    -- Check if it's a talent spell
    local isTalent = false
    isTalent = C_Spell.IsClassTalentSpell(spellID) or C_Spell.IsPvPTalentSpell(spellID)
    
    -- Check for resource cost
    local costInfo = C_Spell.GetSpellPowerCost(spellID)
    local hasResourceCost = costInfo and #costInfo > 0
    local resourceCost = 0
    local resourceType = nil
    local resourceName = nil
    if hasResourceCost then
      resourceCost = costInfo[1].cost or costInfo[1].minCost or 0
      resourceType = costInfo[1].type
      resourceName = costInfo[1].name
    end
    
    -- Get texture
    local texture = C_Spell.GetSpellTexture(spellID) or 134400
    
    seenSpellIDs[spellID] = true
    
    table.insert(ns.CooldownBars.spellCatalog, {
      spellID = spellID,
      name = spellName,
      texture = texture,
      hasCharges = hasCharges,
      maxCharges = maxCharges,
      hasCooldown = hasCooldown,
      hasResourceCost = hasResourceCost,
      resourceCost = resourceCost,
      resourceType = resourceType,
      resourceName = resourceName,
      source = source,
      isTalent = isTalent,
    })
    
    local chargeStr = hasCharges and ("charges=" .. maxCharges) or ""
    local resStr = hasResourceCost and (" res=" .. resourceCost) or ""
    Log(string.format("  + %s (ID:%d) %s%s [%s]",
      spellName, spellID, chargeStr, resStr, source))
  end
  
  -- SOURCE 1: CDM Cooldown Categories (Essential + Utility)
  Log("-- Scanning CDM Categories --")
  if C_CooldownViewer and C_CooldownViewer.GetCooldownViewerCategorySet then
    for category = 0, 1 do
      local cooldownIDs = C_CooldownViewer.GetCooldownViewerCategorySet(category, false)
      if cooldownIDs then
        for _, cdID in ipairs(cooldownIDs) do
          local cdInfo = C_CooldownViewer.GetCooldownViewerCooldownInfo(cdID)
          if cdInfo and cdInfo.spellID then
            AddSpell(cdInfo.spellID, category == 0 and "Essential" or "Utility")
          end
        end
      end
    end
  end
  
  -- SOURCE 2: Action Bars
  Log("-- Scanning Action Bars --")
  for slot = 1, 180 do
    local actionType, id = GetActionInfo(slot)
    if actionType == "spell" and id then
      AddSpell(id, "ActionBar")
    elseif actionType == "macro" then
      local spellID = GetMacroSpell(id)
      if spellID then
        AddSpell(spellID, "Macro")
      end
    end
  end
  
  -- SOURCE 3: Talent Tree
  Log("-- Scanning Talent Tree --")
  if C_ClassTalents and C_Traits then
    local configID = C_ClassTalents.GetActiveConfigID()
    if configID then
      local specID = GetSpecializationInfo(GetSpecialization() or 1)
      local treeID = specID and C_ClassTalents.GetTraitTreeForSpec(specID)
      
      if treeID then
        local nodeIDs = C_Traits.GetTreeNodes(treeID)
        if nodeIDs then
          for _, nodeID in ipairs(nodeIDs) do
            local nodeInfo = C_Traits.GetNodeInfo(configID, nodeID)
            if nodeInfo and nodeInfo.activeRank and nodeInfo.activeRank > 0 then
              local activeEntryID = nodeInfo.activeEntry and nodeInfo.activeEntry.entryID
              if activeEntryID then
                local entryInfo = C_Traits.GetEntryInfo(configID, activeEntryID)
                if entryInfo and entryInfo.definitionID then
                  local defInfo = C_Traits.GetDefinitionInfo(entryInfo.definitionID)
                  if defInfo and defInfo.spellID then
                    AddSpell(defInfo.spellID, "Talent")
                  end
                end
              end
            end
          end
        end
      end
    end
  end
  
  -- SOURCE 4: Spellbook
  Log("-- Scanning Spellbook --")
  local numSkillLines = C_SpellBook.GetNumSpellBookSkillLines()
  
  for skillIndex = 1, numSkillLines do
    local skillInfo = C_SpellBook.GetSpellBookSkillLineInfo(skillIndex)
    if skillInfo then
      local isGeneral = skillInfo.name == "General"
      if not skillInfo.isGuild and not skillInfo.shouldHide and not isGeneral then
        if skillInfo.specID ~= nil or skillInfo.offSpecID == nil then
          local startIndex = skillInfo.itemIndexOffset + 1
          local endIndex = startIndex + skillInfo.numSpellBookItems - 1
          
          for i = startIndex, endIndex do
            local spellBookItemInfo = C_SpellBook.GetSpellBookItemInfo(i, Enum.SpellBookSpellBank.Player)
            if spellBookItemInfo then
              local spellID = spellBookItemInfo.actionID or spellBookItemInfo.spellID
              if spellID and not spellBookItemInfo.isPassive and not spellBookItemInfo.isOffSpec then
                AddSpell(spellID, "Spellbook")
              end
            end
          end
        end
      end
    end
  end
  
  -- Sort: charges first, then talent spells, then alphabetically
  table.sort(ns.CooldownBars.spellCatalog, function(a, b)
    if a.hasCharges ~= b.hasCharges then
      return a.hasCharges
    end
    if a.isTalent ~= b.isTalent then
      return a.isTalent
    end
    return (a.name or "") < (b.name or "")
  end)
  
  Log("=== Scan Complete: " .. #ns.CooldownBars.spellCatalog .. " spells ===")
  
  return #ns.CooldownBars.spellCatalog
end

-- ===================================================================
-- CATALOG HELPERS (used by Options panel)
-- ===================================================================
function ns.CooldownBars.GetSpellData(spellID)
  for _, data in ipairs(ns.CooldownBars.spellCatalog) do
    if data.spellID == spellID then
      return data
    end
  end
  return nil
end

-- Add a spell by ID manually (user input)
function ns.CooldownBars.AddSpellByID(spellID)
  if not spellID then
    return false, "No spell ID provided"
  end
  
  -- Check if already in catalog
  for _, data in ipairs(ns.CooldownBars.spellCatalog) do
    if data.spellID == spellID then
      return true, data.name  -- Already exists, return success
    end
  end
  
  -- Validate spell exists
  local spellName = C_Spell.GetSpellName(spellID)
  if not spellName then
    return false, "Spell not found"
  end
  
  -- Get spell info
  local spellInfo = C_Spell.GetSpellInfo(spellID)
  if not spellInfo then
    return false, "Cannot get spell info"
  end
  
  -- A spell is a CHARGE spell only when it has more than one charge. Single-charge
  -- spells (maxCharges == 1, e.g. Evoker Fire Breath) report non-nil chargeInfo but
  -- are normal cooldowns (see the catalog scan above for why this matters).
  local chargeInfo = C_Spell.GetSpellCharges(spellID)
  local hasCharges = (chargeInfo ~= nil and chargeInfo.maxCharges ~= nil and chargeInfo.maxCharges > 1)
  local maxCharges = 0

  if hasCharges and chargeInfo.maxCharges then
    maxCharges = chargeInfo.maxCharges
  end
  
  -- Check for cooldown
  local hasCooldown = true
  if not hasCharges then
    local cdInfo = C_Spell.GetSpellCooldown(spellID)
    if not cdInfo then
      hasCooldown = false
    end
  end
  
  -- Check for resource cost
  local costInfo = C_Spell.GetSpellPowerCost(spellID)
  local hasResourceCost = costInfo and #costInfo > 0
  local resourceCost = 0
  local resourceType = nil
  local resourceName = nil
  if hasResourceCost then
    resourceCost = costInfo[1].cost or costInfo[1].minCost or 0
    resourceType = costInfo[1].type
    resourceName = costInfo[1].name
  end
  
  -- Check if talent
  local isTalent = false
  isTalent = C_Spell.IsClassTalentSpell(spellID) or C_Spell.IsPvPTalentSpell(spellID)
  
  -- Get texture
  local texture = C_Spell.GetSpellTexture(spellID) or 134400
  
  -- Add to catalog
  table.insert(ns.CooldownBars.spellCatalog, {
    spellID = spellID,
    name = spellName,
    texture = texture,
    hasCharges = hasCharges,
    maxCharges = maxCharges,
    hasCooldown = hasCooldown,
    hasResourceCost = hasResourceCost,
    resourceCost = resourceCost,
    resourceType = resourceType,
    resourceName = resourceName,
    source = "Manual",
    isTalent = isTalent,
  })
  
  Log("Manually added: " .. spellName .. " (ID:" .. spellID .. ")")
  
  -- Save to database
  ns.CooldownBars.SaveBarConfig()
  
  return true, spellName
end

-- Remove a spell from the catalog (and hide from future scans)
function ns.CooldownBars.RemoveSpellByID(spellID, permanent)
  if not spellID then
    return false, "No spell ID provided"
  end
  
  -- Find and remove from catalog
  local removed = false
  local removedName = nil
  for i = #ns.CooldownBars.spellCatalog, 1, -1 do
    if ns.CooldownBars.spellCatalog[i].spellID == spellID then
      removedName = ns.CooldownBars.spellCatalog[i].name
      table.remove(ns.CooldownBars.spellCatalog, i)
      removed = true
      break
    end
  end
  
  if not removed then
    return false, "Spell not in catalog"
  end
  
  -- Also remove any active bars for this spell (all instances)
  local toRemove = {}
  for barID in pairs(ns.CooldownBars.activeCooldowns) do
    local sid = ParseBarID(barID)
    if sid == spellID then table.insert(toRemove, barID) end
  end
  for _, barID in ipairs(toRemove) do
    local _, inst = ParseBarID(barID)
    ns.CooldownBars.RemoveCooldownBar(spellID, inst)
    Log("Removed cooldown bar for: " .. (removedName or spellID) .. " (instance " .. inst .. ")")
  end
  
  if ns.CooldownBars.activeResources[spellID] then
    ns.CooldownBars.activeResources[spellID] = nil
    Log("Removed resource bar for: " .. (removedName or spellID))
  end
  
  toRemove = {}
  for barID in pairs(ns.CooldownBars.activeCharges) do
    local sid = ParseBarID(barID)
    if sid == spellID then table.insert(toRemove, barID) end
  end
  for _, barID in ipairs(toRemove) do
    local _, inst = ParseBarID(barID)
    ns.CooldownBars.RemoveChargeBar(spellID, inst)
    Log("Removed charge bar for: " .. (removedName or spellID) .. " (instance " .. inst .. ")")
  end
  
  -- Add to hidden spells so it won't come back on rescan (default behavior)
  if permanent ~= false then
    local db = GetDB()
    if db then
      EnsureDBStructure()
      db.hiddenSpells[spellID] = true
      Log("Added to hidden spells: " .. (removedName or spellID))
    end
  end
  
  Log("Removed from catalog: " .. (removedName or spellID) .. " (ID:" .. spellID .. ")")
  
  -- Save to database
  ns.CooldownBars.SaveBarConfig()
  
  return true, removedName
end

-- Unhide a spell (allow it to be scanned again)
function ns.CooldownBars.UnhideSpellByID(spellID)
  if not spellID then
    return false, "No spell ID provided"
  end
  
  local db = GetDB()
  if db and db.hiddenSpells then
    db.hiddenSpells[spellID] = nil
    Log("Unhid spell: " .. spellID)
    return true
  end
  return false, "No database"
end

-- Get list of hidden spells
function ns.CooldownBars.GetHiddenSpells()
  local result = {}
  local db = GetDB()
  if db and db.hiddenSpells then
    for spellID in pairs(db.hiddenSpells) do
      local name = C_Spell.GetSpellName(spellID) or "Unknown"
      table.insert(result, { spellID = spellID, name = name })
    end
  end
  table.sort(result, function(a, b) return a.name < b.name end)
  return result
end

function ns.CooldownBars.FilterCatalog(searchText, filterType)
  local results = {}
  local lower = searchText and searchText:lower() or ""
  
  for _, data in ipairs(ns.CooldownBars.spellCatalog) do
    local matchesSearch = (lower == "" or (data.name and data.name:lower():find(lower, 1, true)))
    local matchesFilter = true
    
    if filterType == "cooldown" then
      matchesFilter = data.hasCooldown and not data.hasCharges
    elseif filterType == "charges" then
      matchesFilter = data.hasCharges
    elseif filterType == "resource" then
      matchesFilter = data.hasResourceCost
    end
    
    if matchesSearch and matchesFilter then
      table.insert(results, data)
    end
  end
  
  return results
end

-- ===================================================================
-- BAR STATE HELPERS
-- ===================================================================
function ns.CooldownBars.GetBarStates(spellID)
  local cdCount = CountInstances(spellID, "cooldown")
  local chgCount = CountInstances(spellID, "charge")
  return {
    hasCooldownBar = cdCount > 0,
    hasChargeBar = chgCount > 0,
    hasResourceBar = ns.CooldownBars.activeResources[spellID] ~= nil,
    cooldownCount = cdCount,
    chargeCount = chgCount,
  }
end

-- ===================================================================
-- SAVE/RESTORE BAR CONFIGURATION
-- ===================================================================
-- Version counter: increments when bar settings change.
-- UpdateCooldownBar/UpdateChargeBar cache cfg on barData and skip GetBarConfig
-- when their cached version matches — avoids a DB lookup every 0.1s tick.
local barConfigVersion = 1

function ns.CooldownBars.BumpConfigVersion()
  barConfigVersion = barConfigVersion + 1
end

function ns.CooldownBars.GetConfigVersion()
  return barConfigVersion
end

function ns.CooldownBars.SaveBarConfig()
  -- Bump version so per-bar caches are invalidated on next tick
  barConfigVersion = barConfigVersion + 1
  -- Skip save if we're in the middle of restoring (prevents mid-restore overwrites)
  if isRestoring then
    return
  end
  
  -- CRITICAL: Don't save if RestoreBarConfig hasn't run yet
  -- This prevents overwriting saved bars when reloading during combat
  if not hasRestoredBars then
    Log("SaveBarConfig: Skipping - bars not yet restored (combat reload protection)")
    return
  end
  
  local db = GetDB()
  if not db then
    Log("SaveBarConfig: No database available yet")
    return
  end
  
  EnsureDBStructure()
  
  -- Save cooldown bars (duration bars) — includes multi-instance
  db.activeCooldowns = {}
  for barID in pairs(ns.CooldownBars.activeCooldowns) do
    local spellID, instance = ParseBarID(barID)
    if instance <= 1 then
      table.insert(db.activeCooldowns, spellID)
    else
      table.insert(db.activeCooldowns, { spellID = spellID, instance = instance })
    end
  end
  
  -- Save charge bars — includes multi-instance
  db.activeCharges = {}
  for barID in pairs(ns.CooldownBars.activeCharges) do
    local spellID, instance = ParseBarID(barID)
    if instance <= 1 then
      table.insert(db.activeCharges, spellID)
    else
      table.insert(db.activeCharges, { spellID = spellID, instance = instance })
    end
  end
  
  -- Save resource bars
  db.activeResources = {}
  for spellID in pairs(ns.CooldownBars.activeResources) do
    db.activeResources[spellID] = true
  end
  
  -- Save manually added spells
  db.manualSpells = {}
  for _, data in ipairs(ns.CooldownBars.spellCatalog) do
    if data.source == "Manual" then
      table.insert(db.manualSpells, data.spellID)
    end
  end
  
  local cdCount = #db.activeCooldowns
  local chgCount = #db.activeCharges
  local resCount = 0
  for _ in pairs(db.activeResources) do resCount = resCount + 1 end
  
  Log(string.format("Saved: %d Duration, %d Charge, %d Resource bars, %d manual spells",
    cdCount, chgCount, resCount, #db.manualSpells))
end

-- Migrate old text level defaults (13) to new defaults (35) so text renders above borders
local function MigrateTextLevelsAboveBorder()
  local OLD_LEVEL = 13
  local NEW_LEVEL = 35
  
  local function MigrateDisplay(display)
    if not display then return end
    if display.nameTextLevel == OLD_LEVEL then display.nameTextLevel = NEW_LEVEL end
    if display.durationTextLevel == OLD_LEVEL then display.durationTextLevel = NEW_LEVEL end
    if display.stackTextLevel == OLD_LEVEL then display.stackTextLevel = NEW_LEVEL end
  end
  
  -- Migrate cooldown/charge/resource bar configs
  if ns.db and ns.db.char and ns.db.char.cooldownBarConfigs then
    for spellID, configs in pairs(ns.db.char.cooldownBarConfigs) do
      for barType, cfg in pairs(configs) do
        if type(cfg) == "table" then
          MigrateDisplay(cfg.display)
        end
      end
    end
  end
  
  -- Migrate timer bar configs
  if ns.db and ns.db.char and ns.db.char.timerBarConfigs then
    for timerID, cfg in pairs(ns.db.char.timerBarConfigs) do
      if type(cfg) == "table" then
        MigrateDisplay(cfg.display)
      end
    end
  end
end

function ns.CooldownBars.RestoreBarConfig()
  local db = GetDB()
  if not db then
    Log("RestoreBarConfig: No database available")
    return
  end
  
  -- Set flag to prevent SaveBarConfig from running during restore
  isRestoring = true
  
  EnsureDBStructure()
  
  -- Migrate text levels from old default (13) to new default (35) so text renders above borders
  MigrateTextLevelsAboveBorder()
  
  local restored = { cd = 0, chg = 0, res = 0, manual = 0 }
  local skipped = { cd = 0, chg = 0, res = 0 }
  
  -- Restore manually added spells first (so they're in catalog)
  if db.manualSpells then
    for _, spellID in ipairs(db.manualSpells) do
      local success = ns.CooldownBars.AddSpellByID(spellID)
      if success then
        restored.manual = restored.manual + 1
      end
    end
  end
  
  -- Restore ALL cooldown bars (create them even if spell is currently unavailable)
  -- Spell might become available again when spec/talents change
  if db.activeCooldowns then
    for _, entry in ipairs(db.activeCooldowns) do
      local spellID, instance
      if type(entry) == "table" then
        spellID = entry.spellID
        instance = entry.instance or 1
      elseif type(entry) == "number" and entry > 0 then
        spellID = entry
        instance = 1
      end
      if spellID and spellID > 0 then
        ns.CooldownBars.AddCooldownBar(spellID, instance)
        restored.cd = restored.cd + 1
      else
        skipped.cd = skipped.cd + 1
      end
    end
  end
  
  -- Restore ALL charge bars (create them even if spell is currently unavailable)
  if db.activeCharges then
    for _, entry in ipairs(db.activeCharges) do
      local spellID, instance
      if type(entry) == "table" then
        spellID = entry.spellID
        instance = entry.instance or 1
      elseif type(entry) == "number" and entry > 0 then
        spellID = entry
        instance = 1
      end
      if spellID and spellID > 0 then
        ns.CooldownBars.AddChargeBar(spellID, instance)
        restored.chg = restored.chg + 1
      else
        skipped.chg = skipped.chg + 1
      end
    end
  end
  
  -- Restore ALL resource bars (create them even if spell is currently unavailable)
  if db.activeResources then
    for spellID in pairs(db.activeResources) do
      if type(spellID) == "number" and spellID > 0 then
        ns.CooldownBars.AddResourceBar(spellID)
        restored.res = restored.res + 1
      else
        skipped.res = skipped.res + 1
      end
    end
  end
  
  -- Clear restore flag now that all bars are loaded
  isRestoring = false
  
  -- Mark that restore has completed (allows SaveBarConfig to work)
  hasRestoredBars = true
  
  -- Defer spec visibility so all C_Timer.After(0.01) slot-creation blocks finish first
  C_Timer.After(0.05, function()
    ns.CooldownBars.UpdateBarVisibilityForSpec()
  end)
  
  if restored.cd > 0 or restored.chg > 0 or restored.res > 0 then
    Log(string.format("Restored: %d Duration, %d Charge, %d Resource bars",
      restored.cd, restored.chg, restored.res))
  end
  
  if restored.manual > 0 then
    Log("Restored " .. restored.manual .. " manual spells to catalog")
  end
end

-- ===================================================================
-- BAR FRAME CREATION
-- ===================================================================

-- Configuration for bar layout
local BAR_CONFIG = {
  barWidth = 200,      -- Default for cooldown duration bars (ArcUI style)
  barHeight = 26,
  barSpacing = 32,
  anchorPoint = "CENTER",
  anchorX = 0,
  anchorY = 100,
}

-- Frame pools
ns.CooldownBars.bars = {}          -- Duration bars
ns.CooldownBars.chargeBars = {}    -- Charge bars
ns.CooldownBars.resourceBars = {}  -- Resource bars
ns.CooldownBars.timerBars = {}     -- Timer bars

-- Cooldown bar frames are click-through during normal play and only become
-- mouse-interactive (draggable) while the options panel is open. Called on
-- panel open/close; respects each bar's movable flag (locked bars stay
-- click-through). The per-frame creation/apply paths also seed EnableMouse
-- from ns._arcUIOptionsOpen so new bars start correct.
function ns.CooldownBars.RefreshMouseInteractivity()
  local open = (ns._arcUIOptionsOpen == true)
  local function apply(tbl)
    if type(tbl) ~= "table" then return end
    for _, barData in pairs(tbl) do
      local f = barData and barData.frame
      if f and f.EnableMouse then
        -- Always interactive while the panel is open (so right-click opens its
        -- options, even for locked bars); fully click-through when closed.
        f:EnableMouse(open)
      end
    end
  end
  apply(ns.CooldownBars.bars)
  apply(ns.CooldownBars.chargeBars)
  apply(ns.CooldownBars.resourceBars)
  apply(ns.CooldownBars.timerBars)
end

-- Default per-slot colors (shared constant)
local SLOT_DEFAULT_COLORS = {
  [1] = {r = 0.8, g = 0.2, b = 0.2, a = 1},  -- Red
  [2] = {r = 0.8, g = 0.8, b = 0.2, a = 1},  -- Yellow
  [3] = {r = 0.2, g = 0.8, b = 0.2, a = 1},  -- Green
  [4] = {r = 0.2, g = 0.6, b = 0.8, a = 1},  -- Cyan
  [5] = {r = 0.6, g = 0.2, b = 0.8, a = 1},  -- Purple
}

-- Curves for ready state detection
local readyAlphaCurve100, onCooldownAlphaCurve, outOfChargesCurve

-- Slot visibility curves: slotVisibilityCurves[threshold] returns 1 when value >= threshold
-- Used for instant slot visibility via SetAlphaFromBoolean
local slotVisibilityCurves = {}

-- Get or create a visibility curve for a given threshold
-- Returns 1 when charge count >= threshold, 0 otherwise
local function GetSlotVisibilityCurve(threshold)
  if slotVisibilityCurves[threshold] then
    return slotVisibilityCurves[threshold]
  end
  
  -- Create step curve: 0 below threshold, 1 at/above threshold
  local curve = C_CurveUtil.CreateCurve()
  curve:SetType(Enum.LuaCurveType.Step)
  -- For max 10 charges, we need points from 0 to 10
  -- Step at threshold: value < threshold = 0, value >= threshold = 1
  curve:AddPoint(0, 0)
  curve:AddPoint(threshold - 0.01, 0)
  curve:AddPoint(threshold, 1)
  curve:AddPoint(10, 1)  -- Max reasonable charges
  
  slotVisibilityCurves[threshold] = curve
  return curve
end

local function InitCurves()
  if readyAlphaCurve100 then return end
  
  -- Shows at 0% (ready) and 100% (covers charge spell animation glitch)
  readyAlphaCurve100 = C_CurveUtil.CreateCurve()
  readyAlphaCurve100:SetType(Enum.LuaCurveType.Step)
  readyAlphaCurve100:AddPoint(0, 1)
  readyAlphaCurve100:AddPoint(0.005, 0)
  readyAlphaCurve100:AddPoint(0.995, 0)
  readyAlphaCurve100:AddPoint(1, 1)
  
  -- Inverse: returns 1 when on cooldown, 0 at ready
  onCooldownAlphaCurve = C_CurveUtil.CreateCurve()
  onCooldownAlphaCurve:SetType(Enum.LuaCurveType.Step)
  onCooldownAlphaCurve:AddPoint(0, 0)
  onCooldownAlphaCurve:AddPoint(0.005, 1)
  onCooldownAlphaCurve:AddPoint(0.995, 1)
  onCooldownAlphaCurve:AddPoint(1, 0)
  
  -- For progressive charge bars: 0% remaining → show, >0% → hide
  outOfChargesCurve = C_CurveUtil.CreateCurve()
  outOfChargesCurve:AddPoint(0.0, 1)
  outOfChargesCurve:AddPoint(0.01, 0)
  outOfChargesCurve:AddPoint(1.0, 0)
end

-- ===================================================================
-- COOLDOWN COLOR CURVE SYSTEM (for duration threshold colors)
-- Changes bar color based on remaining cooldown time
-- ===================================================================
local cooldownColorCurves = {}  -- [spellID..barType] = { curve, settingsHash }
local cachedMaxDurations = {}   -- [spellID] = maxDuration (cached when non-secret)

-- Default threshold colors
local CD_THRESHOLD_DEFAULT_COLORS = {
  [2] = {r = 0.8, g = 0.8, b = 0, a = 1},   -- Yellow
  [3] = {r = 1, g = 0.5, b = 0, a = 1},     -- Orange
  [4] = {r = 1, g = 0.3, b = 0, a = 1},     -- Red-Orange
  [5] = {r = 1, g = 0, b = 0, a = 1},       -- Red
}
local CD_THRESHOLD_DEFAULT_VALUES = {
  [2] = 10,  -- 10 seconds
  [3] = 5,   -- 5 seconds
  [4] = 3,   -- 3 seconds
  [5] = 1,   -- 1 second
}

-- Helper: Create hash of threshold settings for cache invalidation
local function GetCooldownThresholdHash(cfg, baseColor)
  local parts = {}
  local bc = baseColor or {r = 0.2, g = 0.6, b = 0.2, a = 1}
  table.insert(parts, string.format("bc:%.2f,%.2f,%.2f", bc.r, bc.g, bc.b))
  for i = 2, 5 do
    local enabled = cfg["durationThreshold" .. i .. "Enabled"]
    local value = cfg["durationThreshold" .. i .. "Value"] or CD_THRESHOLD_DEFAULT_VALUES[i]
    local color = cfg["durationThreshold" .. i .. "Color"] or CD_THRESHOLD_DEFAULT_COLORS[i]
    if enabled then
      table.insert(parts, string.format("t%d:%d,%.2f,%.2f,%.2f", i, value, color.r, color.g, color.b))
    end
  end
  table.insert(parts, cfg.durationThresholdAsSeconds and "sec" or "pct")
  table.insert(parts, tostring(cfg.durationThresholdMaxDuration or 30))
  return table.concat(parts, "|")
end

-- Cache max cooldown duration when non-secret
-- Call this when spell info is available (out of combat, on events)
local function CacheMaxCooldownDuration(spellID)
  if not spellID then return end
  -- maxCharges is non-secret; use it as proxy to confirm spell has a real cooldown
  -- We can't compare duration (SECRET), so we only cache via charge duration path below
end

-- Also cache from charge info for charge spells
local function CacheMaxChargeDuration(spellID)
  -- cooldownDuration from GetSpellCharges is SECRET — cannot compare or cache.
  -- Color curve threshold "seconds mode" will use durationThresholdMaxDuration fallback.
end

-- Get cached max duration for a spell
local function GetCachedMaxDuration(spellID)
  return cachedMaxDurations[spellID]
end

-- Create or get cached ColorCurve for cooldown bar
-- ColorCurves use linear interpolation - we create step transitions with epsilon gaps
local function GetCooldownColorCurve(spellID, barType, barConfig)
  if not barConfig or not barConfig.display then return nil end
  
  local cfg = barConfig.display
  if not cfg.durationColorCurveEnabled then return nil end
  
  -- Check if ColorCurve API exists (WoW 12.0+)
  if not C_CurveUtil or not C_CurveUtil.CreateColorCurve then
    return nil
  end
  
  -- Get base bar color (used above all thresholds)
  local baseColor = cfg.barColor or {r = 0.2, g = 0.6, b = 0.2, a = 1}
  
  -- Cache key
  local cacheKey = tostring(spellID) .. "_" .. barType
  
  -- Check if we need to rebuild the curve
  local currentHash = GetCooldownThresholdHash(cfg, baseColor)
  local cached = cooldownColorCurves[cacheKey]
  
  if cached and cached.settingsHash == currentHash then
    return cached.curve
  end
  
  -- Build threshold points from UI settings
  local thresholds = {}
  
  for i = 2, 5 do
    local enabled = cfg["durationThreshold" .. i .. "Enabled"]
    local value = cfg["durationThreshold" .. i .. "Value"] or CD_THRESHOLD_DEFAULT_VALUES[i]
    local color = cfg["durationThreshold" .. i .. "Color"] or CD_THRESHOLD_DEFAULT_COLORS[i]
    
    if enabled then
      table.insert(thresholds, { value = value, color = color })
    end
  end
  
  -- If no thresholds enabled, return nil (use base color only)
  if #thresholds == 0 then
    cooldownColorCurves[cacheKey] = nil
    return nil
  end
  
  -- Sort thresholds by value DESCENDING (highest time first)
  -- e.g., [{10s, Yellow}, {5s, Orange}, {1s, Red}]
  -- At 100% remaining (full CD), use base color
  -- As time decreases, hit thresholds in order
  table.sort(thresholds, function(a, b) return a.value > b.value end)
  
  -- Create the ColorCurve
  local curve = C_CurveUtil.CreateColorCurve()
  
  -- Mode settings
  local asSeconds = cfg.durationThresholdAsSeconds
  local maxDuration = cfg.durationThresholdMaxDuration or 30
  
  -- For seconds mode, try to get actual max duration
  if asSeconds then
    local cachedMax = GetCachedMaxDuration(spellID)
    if cachedMax and cachedMax > 0 then
      maxDuration = cachedMax
    end
  end
  
  local EPSILON = 0.0001
  
  -- Build curve: 0% = ready (no CD), 100% = full cooldown just started
  -- We want: high remaining% = base color, low remaining% = threshold colors
  -- 
  -- Example: thresholds = [{10s, Yellow}, {5s, Orange}, {1s, Red}], maxDuration = 30s, base = Green
  -- At 33% (10s remaining): switch to Yellow
  -- At 16% (5s remaining): switch to Orange  
  -- At 3% (1s remaining): switch to Red
  --
  -- Points (low to high percentage):
  -- 0.0 = Red (lowest threshold - almost ready)
  -- 3% = Red -> Orange transition
  -- 16% = Orange -> Yellow transition
  -- 33% = Yellow -> Green transition
  -- 100% = Green (base color)
  
  -- Start at 0% with the lowest (most urgent) threshold color
  local lowestThreshold = thresholds[#thresholds]
  curve:AddPoint(0.0, CreateColor(lowestThreshold.color.r, lowestThreshold.color.g, lowestThreshold.color.b, lowestThreshold.color.a or 1))
  
  -- Add transition points for each threshold (going from lowest time to highest)
  for i = #thresholds, 1, -1 do
    local t = thresholds[i]
    local pct
    if asSeconds then
      pct = t.value / maxDuration
    else
      pct = t.value / 100
    end
    pct = math.max(0, math.min(1, pct))
    
    -- Determine next color (above this threshold / more time remaining)
    local nextColor
    if i == 1 then
      -- Highest threshold - above this use base color
      nextColor = baseColor
    else
      -- Use next higher threshold's color
      nextColor = thresholds[i - 1].color
    end
    
    local currentColor = t.color
    
    -- Add point just before threshold (current color)
    if pct > EPSILON then
      curve:AddPoint(pct - EPSILON, CreateColor(currentColor.r, currentColor.g, currentColor.b, currentColor.a or 1))
    end
    
    -- Add point at threshold (next color begins)
    curve:AddPoint(pct, CreateColor(nextColor.r, nextColor.g, nextColor.b, nextColor.a or 1))
  end
  
  -- End with base color at 100%
  curve:AddPoint(1.0, CreateColor(baseColor.r, baseColor.g, baseColor.b, baseColor.a or 1))
  
  -- Cache
  cooldownColorCurves[cacheKey] = { curve = curve, settingsHash = currentHash }
  return curve
end

-- Clear cached curve (called when settings change)
function ns.CooldownBars.ClearCooldownColorCurve(spellID, barType)
  local cacheKey = tostring(spellID) .. "_" .. barType
  cooldownColorCurves[cacheKey] = nil
end

-- Clear all cached curves
function ns.CooldownBars.ClearAllCooldownColorCurves()
  wipe(cooldownColorCurves)
end



-- Check and update max charges for all charge bars using API
-- Called after talent/spec changes to detect new max charge counts
local function RefreshAllChargeBarMaxCharges()
  Log("RefreshAllChargeBarMaxCharges: Checking max charges for all charge bars")
  
  for barID, barIndex in pairs(ns.CooldownBars.activeCharges) do
    local spellID, instance = ParseBarID(barID)
    local barTypeKey = GetBarTypeKey("charge", instance)
    local barData = ns.CooldownBars.chargeBars[barIndex]
    if barData and barData.frame then
      local chargeInfo = C_Spell.GetSpellCharges(spellID)
      if chargeInfo and chargeInfo.maxCharges then
        local newMax = chargeInfo.maxCharges
        local oldMax = barData.maxCharges
        if oldMax ~= newMax then
          Log("Max charges changed for " .. spellID .. ": " .. (oldMax or 0) .. " -> " .. newMax)
          barData.maxCharges = newMax
          -- Update text display
          if barData.maxText then
            barData.maxText:SetText("/" .. barData.maxCharges)
          end
          if barData.stackMaxText then
            barData.stackMaxText:SetText("/" .. barData.maxCharges)
          end
          -- Recreate slots with new count
          C_Timer.After(0.01, function()
            ns.CooldownBars.ApplyAppearance(spellID, barTypeKey)
          end)
        end
      end
    end
  end
end

-- Export for use by event handlers
ns.CooldownBars.RefreshAllChargeBarMaxCharges = RefreshAllChargeBarMaxCharges

-- ===================================================================
-- COOLDOWN READY SHADOW FRAME (replaces StatusBar ready detector)
-- Invisible Cooldown frame fed with SetCooldown(startTime, duration).
-- shadow:IsShown() = non-secret bool: true=on CD, false=ready.
-- Same pattern as ArcUI_CooldownState shadow architecture.
-- ===================================================================

-- Forward declaration — UpdateCooldownBar/UpdateChargeBar defined later in this file
local UpdateCooldownBar
local UpdateChargeBar

local function CreateReadyShadowForBar(barData)
  local cd = CreateFrame("Cooldown", nil, barData.frame, "CooldownFrameTemplate")
  cd:SetAllPoints(barData.frame)
  cd:SetDrawSwipe(false)
  cd:SetDrawEdge(false)
  cd:SetDrawBling(false)
  cd:SetHideCountdownNumbers(true)
  cd:SetAlpha(0)
  -- OnHide fires immediately when cooldown expires — use for instant hide response
  -- OnCooldownDone is deferred 0.1s (IsShown not updated yet) so we skip it.
  -- Hooked on a child driver: a scripted Cooldown refuses secret durations.
  ns.CooldownScripts.Hook(cd, "OnHide", function()
    if barData._arcFeedingReadyShadow and barData._arcFeedingReadyShadow > 0 then return end
    if barData.chargeSlots then
      -- Charge bar
      if UpdateChargeBar then UpdateChargeBar(barData) end
    else
      -- Cooldown duration bar
      if UpdateCooldownBar and barData.frame then UpdateCooldownBar(barData) end
    end
  end)
  return cd
end

local function GetReadyShadowForBar(barData)
  if not barData.readyShadow then
    barData.readyShadow = CreateReadyShadowForBar(barData)
  end
  return barData.readyShadow
end

-- Feed shadow from live spell cooldown data (GCD filtered).
-- Returns true=READY, false=on CD.
-- Uses isActive directly (non-secret per 12.0.1) — no shadow frames needed for detection.
-- Charge spells (maxCharges>1): use GetSpellCharges.isActive — no GCD filter needed.
-- Regular/1-charge spells: use GetSpellCooldown.isActive + GCD filter.
local function IsCooldownReadyForBar(barData, spellID, isGCDTracker)
  if isGCDTracker then
    local cdInfo = C_Spell.GetSpellCooldown(spellID)
    return not (cdInfo and cdInfo.isOnGCD == true)
  end
  local chargeInfo = C_Spell.GetSpellCharges(spellID)
  if chargeInfo and chargeInfo.maxCharges and chargeInfo.maxCharges > 1 then
    return chargeInfo.isActive ~= true
  end
  local cdInfo = C_Spell.GetSpellCooldown(spellID)
  return not (cdInfo and cdInfo.isActive == true and cdInfo.isOnGCD ~= true)
end

-- Charge-specific shadow: fed from GetSpellChargeDuration.
-- IsShown()=true  → recharge timer running = has depleted charges = show bar
-- IsShown()=false → all charges full = ready = hide when hideWhenReady enabled
local function CreateChargeShadowForBar(barData)
  local cd = CreateFrame("Cooldown", nil, barData.frame, "CooldownFrameTemplate")
  cd:SetAllPoints(barData.frame)
  cd:SetDrawSwipe(false)
  cd:SetDrawEdge(false)
  cd:SetDrawBling(false)
  cd:SetHideCountdownNumbers(true)
  cd:SetAlpha(0)
  -- CHARGE BARS ONLY. This hook is a charge bar's recharge-boundary refresh.
  -- A cooldown duration bar must never be driven from here: it has no
  -- chargeSlots, so it used to fall into UpdateChargeBar's no-slots early-out
  -- and get HIDDEN the moment a charge finished recharging, and routing it to
  -- UpdateCooldownBar instead turned every transition into a full bar rebuild
  -- (which re-armed this same shadow) and burned the frame rate. Cooldown bars
  -- no longer create a shadow at all; this guard keeps it that way.
  local function OnShadowStateChanged()
    if not barData.chargeSlots then return end
    if barData._arcFeedingChargeShadow and barData._arcFeedingChargeShadow > 0 then return end
    if UpdateChargeBar then UpdateChargeBar(barData) end
  end
  ns.CooldownScripts.Hook(cd, "OnShow", OnShadowStateChanged)
  ns.CooldownScripts.Hook(cd, "OnHide", OnShadowStateChanged)
  return cd
end

local function GetChargeShadowForBar(barData)
  if not barData.chargeShadow then
    barData.chargeShadow = CreateChargeShadowForBar(barData)
  end
  return barData.chargeShadow
end

local function CreateCooldownBar(index)
  InitCurves()
  local config = BAR_CONFIG
  
  local frame = CreateFrame("Frame", "ArcUICooldownBar"..index, UIParent, "BackdropTemplate")
  frame:SetSize(config.barWidth, config.barHeight)
  frame:SetPoint(config.anchorPoint, UIParent, config.anchorPoint,
                 config.anchorX, config.anchorY - (index - 1) * config.barSpacing)
  frame:SetBackdrop({
    bgFile = "Interface\\Buttons\\WHITE8x8",
    edgeFile = "Interface\\Buttons\\WHITE8x8",
    edgeSize = 1,
  })
  frame:SetBackdropColor(0, 0, 0, 0.8)
  frame:SetBackdropBorderColor(0.4, 0.4, 0.4, 1)
  frame:EnableMouse(ns._arcUIOptionsOpen == true)  -- click-through unless options panel open
  frame:SetMovable(true)
  frame:RegisterForDrag("LeftButton")
  
  -- Drag start - only on left button without shift
  frame:SetScript("OnDragStart", function(self)
    if not InCombatLockdown() then
      self:StartMoving()
    end
  end)
  
  -- Drag stop / right-click handler
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    -- Save position as CENTER-based so scaling grows from center
    local barData = self.barData
    if barData and barData.spellID then
      local cfg = ns.CooldownBars.GetBarConfig(barData.spellID, GetBarTypeKey("cooldown", barData.instance or 1))
      if cfg and cfg.display then
        local centerX, centerY = self:GetCenter()
        if centerX and centerY then
          local uiCenterX, uiCenterY = UIParent:GetCenter()
          cfg.display.barPosition = {
            point = "CENTER",
            relPoint = "CENTER",
            x = centerX - uiCenterX,
            y = centerY - uiCenterY,
          }
        else
          -- Fallback
          local point, _, relPoint, x, y = self:GetPoint()
          cfg.display.barPosition = {
            point = point,
            relPoint = relPoint,
            x = x,
            y = y,
          }
        end
      end
    end
  end)
  
  -- Right-click to open appearance options
  frame:SetScript("OnMouseUp", function(self, button)
    if button == "RightButton" or (button == "LeftButton" and IsShiftKeyDown()) then
      local barData = self.barData
      if barData and barData.spellID then
        -- Open appearance options for this cooldown bar (include instance suffix for duplicates)
        if ns.CooldownBars.OpenOptionsForBar then
          local barTypeKey = GetBarTypeKey("cooldown", barData.instance or 1)
          ns.CooldownBars.OpenOptionsForBar(barTypeKey, barData.spellID)
        end
      end
    end
  end)
  
  -- Icon border/background (drawn behind icon)
  local iconBorder = frame:CreateTexture(nil, "BORDER")
  iconBorder:SetColorTexture(0, 0, 0, 1)
  iconBorder:SetSnapToPixelGrid(false)
  iconBorder:SetTexelSnappingBias(0)
  iconBorder:Hide()  -- Hidden by default
  
  -- Icon
  local icon = frame:CreateTexture(nil, "ARTWORK")
  icon:SetSize(config.barHeight - 4, config.barHeight - 4)
  icon:SetPoint("LEFT", frame, "LEFT", 2, 0)
  icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  icon:SetSnapToPixelGrid(false)
  icon:SetTexelSnappingBias(0)
  
  -- Status bar
  local bar = CreateFrame("StatusBar", nil, frame)
  bar:SetPoint("LEFT", icon, "RIGHT", 4, 0)
  bar:SetPoint("RIGHT", frame, "RIGHT", -4, 0)
  bar:SetPoint("TOP", frame, "TOP", 0, -3)
  bar:SetPoint("BOTTOM", frame, "BOTTOM", 0, 3)
  bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
  bar:SetStatusBarColor(1, 1, 1, 1)
  bar:SetMinMaxValues(0, 1)
  bar:SetValue(1)
  ConfigureStatusBar(bar)  -- Prevent pixel snapping, keep texture pattern stable
  
  -- Bar background
  local barBg = bar:CreateTexture(nil, "BACKGROUND")
  barBg:SetAllPoints()
  barBg:SetTexture("Interface\\TargetingFrame\\UI-StatusBar")
  barBg:SetVertexColor(0.15, 0.15, 0.15, 0.9)
  barBg:SetSnapToPixelGrid(false)
  barBg:SetTexelSnappingBias(0)
  
  -- Ready fill (shows when cooldown ready) - StatusBar for proper vertical orientation
  local readyFill = CreateFrame("StatusBar", nil, bar)
  readyFill:SetAllPoints()
  readyFill:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
  readyFill:SetStatusBarColor(1, 1, 1, 1)
  readyFill:SetMinMaxValues(0, 1)
  readyFill:SetValue(1)  -- Always full when shown
  readyFill:SetAlpha(0)
  ConfigureStatusBar(readyFill)
  
  -- Name text container (allows independent frame level)
  local nameTextContainer = CreateFrame("Frame", nil, bar)
  nameTextContainer:SetSize(150, 20)
  nameTextContainer:SetPoint("LEFT", bar, "LEFT", 4, 0)
  local nameText = nameTextContainer:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  nameText:SetAllPoints()
  nameText:SetJustifyH("LEFT")
  nameText:SetTextColor(1, 1, 1, 1)
  nameText:SetShadowOffset(1, -1)
  
  -- Duration text container (allows independent frame level)
  local durationTextContainer = CreateFrame("Frame", nil, bar)
  durationTextContainer:SetSize(60, 20)
  durationTextContainer:SetPoint("RIGHT", bar, "RIGHT", -4, 0)
  local text = durationTextContainer:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  text:SetAllPoints()
  text:SetJustifyH("RIGHT")
  text:SetTextColor(1, 1, 0.5, 1)
  text:SetShadowOffset(1, -1)
  
  -- Ready text (shown when ready) - in same container as duration
  local readyText = durationTextContainer:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  readyText:SetAllPoints()
  readyText:SetJustifyH("RIGHT")
  readyText:SetTextColor(1, 1, 1, 1)
  readyText:SetShadowOffset(1, -1)
  readyText:SetText("Ready")
  readyText:SetAlpha(0)
  
  -- Charge text container (for charge spells - shows currentText and maxText)
  -- Parent to bar (same as duration text container) for consistent anchoring
  local chargeTextContainer = CreateFrame("Frame", nil, bar)
  chargeTextContainer:SetSize(60, 25)
  chargeTextContainer:SetPoint("LEFT", bar, "LEFT", 4, 0)
  
  -- Max charges text (right side) - shows "/2"
  local maxText = chargeTextContainer:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  maxText:SetPoint("RIGHT", chargeTextContainer, "RIGHT", 0, 0)
  maxText:SetJustifyH("RIGHT")
  maxText:SetTextColor(0.6, 0.6, 0.6, 1)
  maxText:SetShadowOffset(1, -1)
  
  -- Current charges text (left of max) - shows "2"
  local currentText = chargeTextContainer:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  currentText:SetPoint("RIGHT", maxText, "LEFT", 0, 0)
  currentText:SetJustifyH("RIGHT")
  currentText:SetTextColor(0.5, 1, 0.8, 1)
  currentText:SetShadowOffset(1, -1)
  
  chargeTextContainer:Hide()  -- Hidden by default, shown only for charge spells
  
  -- Bar border frame (border around the actual bar, not the frame)
  -- Uses 4 manual textures for pixel-perfect borders
  local barBorderFrame = CreateFrame("Frame", nil, frame)
  barBorderFrame:SetAllPoints(frame)
  barBorderFrame:SetFrameLevel(frame:GetFrameLevel() + 23)  -- Match aura bar border level
  
  barBorderFrame.top = barBorderFrame:CreateTexture(nil, "OVERLAY")
  barBorderFrame.top:SetSnapToPixelGrid(false)
  barBorderFrame.top:SetTexelSnappingBias(0)
  
  barBorderFrame.bottom = barBorderFrame:CreateTexture(nil, "OVERLAY")
  barBorderFrame.bottom:SetSnapToPixelGrid(false)
  barBorderFrame.bottom:SetTexelSnappingBias(0)
  
  barBorderFrame.left = barBorderFrame:CreateTexture(nil, "OVERLAY")
  barBorderFrame.left:SetSnapToPixelGrid(false)
  barBorderFrame.left:SetTexelSnappingBias(0)
  
  barBorderFrame.right = barBorderFrame:CreateTexture(nil, "OVERLAY")
  barBorderFrame.right:SetSnapToPixelGrid(false)
  barBorderFrame.right:SetTexelSnappingBias(0)
  
  barBorderFrame:Hide()  -- Hidden by default
  
  local barData = {
    frame = frame,
    bar = bar,
    barBg = barBg,
    barBorderFrame = barBorderFrame,
    readyFill = readyFill,
    icon = icon,
    iconBorder = iconBorder,
    nameTextContainer = nameTextContainer,
    nameText = nameText,
    durationTextContainer = durationTextContainer,
    text = text,
    readyText = readyText,
    -- Charge text (for charge spells on duration bars)
    chargeTextContainer = chargeTextContainer,
    currentText = currentText,
    maxText = maxText,
    spellID = nil,
    barIndex = index,
    -- Optimization state
    hiddenBySpec = false,
    lastUsableState = nil,
    cachedIsReady = nil,
  }
  
  -- Store barData on frame for event handler access
  frame.barData = barData
  
  frame:Hide()
  ns.CooldownBars.bars[index] = barData
  return barData
end

-- ===================================================================
-- CHARGE BAR (shows charge count + recharge progress)
-- ===================================================================
local function CreateChargeBar(index)
  local frame = CreateFrame("Frame", "ArcUIChargeBar"..index, UIParent, "BackdropTemplate")
  frame:SetSize(280, 38)  -- Initial size, will be adjusted by ApplyAppearance
  frame:SetPoint("TOP", UIParent, "TOP", 300, -100 - (index-1) * 46)
  frame:SetBackdrop({
    bgFile = "Interface\\Buttons\\WHITE8x8",
    edgeFile = "Interface\\Buttons\\WHITE8x8",
    edgeSize = 1,
  })
  frame:SetBackdropColor(0, 0, 0, 0.7)
  frame:SetBackdropBorderColor(0.8, 0.6, 0.2, 1)  -- Gold border
  frame:EnableMouse(ns._arcUIOptionsOpen == true)  -- click-through unless options panel open
  frame:SetMovable(true)
  frame:RegisterForDrag("LeftButton")
  
  -- Drag start - only on left button without shift
  frame:SetScript("OnDragStart", function(self)
    if not InCombatLockdown() then
      self:StartMoving()
    end
  end)
  
  -- Drag stop / position saving
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    -- Save position as CENTER-based so scaling grows from center
    local barData = self.barData
    if barData and barData.spellID then
      local cfg = ns.CooldownBars.GetBarConfig(barData.spellID, GetBarTypeKey("charge", barData.instance or 1))
      if cfg and cfg.display then
        local centerX, centerY = self:GetCenter()
        if centerX and centerY then
          local uiCenterX, uiCenterY = UIParent:GetCenter()
          cfg.display.barPosition = {
            point = "CENTER",
            relPoint = "CENTER",
            x = centerX - uiCenterX,
            y = centerY - uiCenterY,
          }
        else
          -- Fallback
          local point, _, relPoint, x, y = self:GetPoint()
          cfg.display.barPosition = {
            point = point,
            relPoint = relPoint,
            x = x,
            y = y,
          }
        end
      end
    end
  end)
  
  -- Right-click to open appearance options
  frame:SetScript("OnMouseUp", function(self, button)
    if button == "RightButton" or (button == "LeftButton" and IsShiftKeyDown()) then
      local barData = self.barData
      if barData and barData.spellID then
        -- Open appearance options for this charge bar (include instance suffix for duplicates)
        if ns.CooldownBars.OpenOptionsForBar then
          local barTypeKey = GetBarTypeKey("charge", barData.instance or 1)
          ns.CooldownBars.OpenOptionsForBar(barTypeKey, barData.spellID)
        end
      end
    end
  end)
  
  -- Icon border/background (drawn behind icon)
  local iconBorder = frame:CreateTexture(nil, "BORDER")
  iconBorder:SetColorTexture(0, 0, 0, 1)
  iconBorder:Hide()  -- Hidden by default
  
  -- Icon (left side, vertically centered)
  local icon = frame:CreateTexture(nil, "ARTWORK")
  icon:SetSize(30, 30)
  icon:SetPoint("LEFT", frame, "LEFT", 2, 0)
  icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  
  -- Container for per-charge slots (left of icon, vertically centered)
  local slotsContainer = CreateFrame("Frame", nil, frame)
  slotsContainer:SetPoint("LEFT", icon, "RIGHT", 4, 0)
  slotsContainer:SetSize(180, 14)  -- Default slots area size

  -- Invisible tracker bar — spans full slots width, SetValue(secretCurrentCharges).
  -- Its fill right-edge lands at the boundary between the last full charge and the
  -- actively recharging slot.
  local chargeTrackerBar = CreateFrame("StatusBar", nil, slotsContainer)
  chargeTrackerBar:SetPoint("TOPLEFT", slotsContainer, "TOPLEFT", 0, 0)
  chargeTrackerBar:SetSize(180, 14)  -- Resized in CreateChargeSlots to totalSize + spacing
  chargeTrackerBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
  chargeTrackerBar:SetStatusBarColor(1, 1, 1, 1)
  chargeTrackerBar:SetAlpha(0)
  local chargeTrackerTex = chargeTrackerBar:GetStatusBarTexture()
  chargeTrackerTex:SetSnapToPixelGrid(false)
  chargeTrackerTex:SetTexelSnappingBias(0)

  -- refreshBar anchored LEFT to chargeTrackerTex RIGHT — auto-follows as tracker fills.
  -- One slot wide (sized in CreateChargeSlots). Duration text lives inside it.
  local refreshBar = CreateFrame("Frame", nil, slotsContainer)
  refreshBar:SetPoint("LEFT", chargeTrackerTex, "RIGHT", 0, 0)
  refreshBar:SetSize(40, 14)
  local dynamicTimerText = refreshBar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  dynamicTimerText:SetPoint("CENTER", refreshBar, "CENTER", 0, 0)
  dynamicTimerText:SetJustifyH("CENTER")
  dynamicTimerText:SetTextColor(1, 1, 0.5, 1)
  dynamicTimerText:SetShadowOffset(1, -1)
  refreshBar:Hide()
  
  -- Name text container (allows independent frame level)
  local nameTextContainer = CreateFrame("Frame", nil, frame)
  nameTextContainer:SetSize(150, 20)
  nameTextContainer:SetPoint("TOPLEFT", icon, "TOPRIGHT", 4, 0)
  local nameText = nameTextContainer:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  nameText:SetAllPoints()
  nameText:SetTextColor(1, 1, 1, 1)
  nameText:SetShadowOffset(1, -1)
  nameText:SetJustifyH("LEFT")
  
  -- Charge text container (for currentText and maxText together)
  local chargeTextContainer = CreateFrame("Frame", nil, frame)
  chargeTextContainer:SetSize(60, 25)
  chargeTextContainer:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -4, 0)
  
  -- Max charges text (right side) - shows "/2"
  local maxText = chargeTextContainer:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  maxText:SetPoint("RIGHT", chargeTextContainer, "RIGHT", 0, 0)
  maxText:SetJustifyH("RIGHT")
  maxText:SetTextColor(0.6, 0.6, 0.6, 1)
  maxText:SetShadowOffset(1, -1)
  
  -- Current charges text (left of max) - shows "2"
  local currentText = chargeTextContainer:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  currentText:SetPoint("RIGHT", maxText, "LEFT", 0, 0)
  currentText:SetJustifyH("RIGHT")
  currentText:SetTextColor(0.5, 1, 0.8, 1)
  currentText:SetShadowOffset(1, -1)
  
  -- Timer text container (allows independent frame level)
  local timerTextContainer = CreateFrame("Frame", nil, frame)
  timerTextContainer:SetSize(60, 20)
  timerTextContainer:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -4, 2)
  local timerText = timerTextContainer:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  timerText:SetAllPoints()
  timerText:SetJustifyH("RIGHT")
  timerText:SetTextColor(1, 1, 0.5, 1)
  timerText:SetShadowOffset(1, -1)
  
  -- Bar border frame (4-texture pixel-perfect border, same as cooldown/timer bars)
  local barBorderFrame = CreateFrame("Frame", nil, frame)
  barBorderFrame:SetAllPoints(frame)
  barBorderFrame:SetFrameLevel(frame:GetFrameLevel() + 23)
  
  barBorderFrame.top = barBorderFrame:CreateTexture(nil, "OVERLAY")
  barBorderFrame.top:SetSnapToPixelGrid(false)
  barBorderFrame.top:SetTexelSnappingBias(0)
  
  barBorderFrame.bottom = barBorderFrame:CreateTexture(nil, "OVERLAY")
  barBorderFrame.bottom:SetSnapToPixelGrid(false)
  barBorderFrame.bottom:SetTexelSnappingBias(0)
  
  barBorderFrame.left = barBorderFrame:CreateTexture(nil, "OVERLAY")
  barBorderFrame.left:SetSnapToPixelGrid(false)
  barBorderFrame.left:SetTexelSnappingBias(0)
  
  barBorderFrame.right = barBorderFrame:CreateTexture(nil, "OVERLAY")
  barBorderFrame.right:SetSnapToPixelGrid(false)
  barBorderFrame.right:SetTexelSnappingBias(0)
  
  barBorderFrame:Hide()
  
  local barData = {
    frame = frame,
    slotsContainer = slotsContainer,
    chargeTrackerBar = chargeTrackerBar,
    chargeTrackerTex = chargeTrackerTex,
    refreshBar = refreshBar,
    dynamicTimerText = dynamicTimerText,
    icon = icon,
    iconBorder = iconBorder,
    barBorderFrame = barBorderFrame,
    nameTextContainer = nameTextContainer,
    nameText = nameText,
    chargeTextContainer = chargeTextContainer,
    currentText = currentText,
    maxText = maxText,
    timerTextContainer = timerTextContainer,
    timerText = timerText,
    chargeSlots = {},
    spellID = nil,
    maxCharges = 0,
    -- Optimization state
    cachedChargeDurObj = nil,
    lastUsableState = nil,
    cachedChargeInfo = nil,
    needsChargeRefresh = true,
    needsDurationRefresh = true,
  }
  
  -- Store barData on frame for event handler access
  frame.barData = barData
  
  -- Register for charge and cooldown update events
  frame:RegisterEvent("SPELL_UPDATE_CHARGES")
  frame:RegisterEvent("SPELL_UPDATE_COOLDOWN")
  frame:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
  frame:SetScript("OnEvent", function(self, event, a1, a2, a3)
    local bd = self.barData
    if not bd or not bd.spellID then return end
    local spellID = bd.spellID

    if event == "SPELL_UPDATE_CHARGES" then
      bd.needsChargeRefresh = true
      bd.needsDurationRefresh = true
      -- Feed charge shadow (same guard pattern as UpdateCooldownBar)
      local chargeShadow = GetChargeShadowForBar(bd)
      bd._arcFeedingChargeShadow = (bd._arcFeedingChargeShadow or 0) + 1
      CooldownFrame_Clear(chargeShadow)
      local durObj = C_Spell.GetSpellChargeDuration(spellID)
      if durObj then chargeShadow:SetCooldownFromDurationObject(durObj, true) end
      bd._arcFeedingChargeShadow = bd._arcFeedingChargeShadow - 1
      UpdateChargeBar(bd)
    elseif event == "SPELL_UPDATE_COOLDOWN" then
      local matches = (a1 == nil) or (a1 == spellID) or (a2 == spellID)
      if not matches then return end
      bd.needsChargeRefresh = true
      bd.needsDurationRefresh = true
      UpdateChargeBar(bd)
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
      if a3 ~= spellID then return end
      bd.needsChargeRefresh = true
      bd.needsDurationRefresh = true
      local chargeShadow = GetChargeShadowForBar(bd)
      bd._arcFeedingChargeShadow = (bd._arcFeedingChargeShadow or 0) + 1
      CooldownFrame_Clear(chargeShadow)
      local durObj = C_Spell.GetSpellChargeDuration(spellID)
      if durObj then chargeShadow:SetCooldownFromDurationObject(durObj, true) end
      bd._arcFeedingChargeShadow = bd._arcFeedingChargeShadow - 1
      UpdateChargeBar(bd)
    end
  end)
  
  frame:Hide()
  ns.CooldownBars.chargeBars[index] = barData
  return barData
end

-- ═══════════════════════════════════════════════════════════════════════════
-- HELPER: Rotate StatusBar Texture for Vertical Bars
-- Create a single charge slot with background, recharge bar, full bar, and optional border
local function CreateChargeSlot(parent, slotIndex, slotWidth, slotHeight, offset, isVertical, displayCfg)
  local slot = {}
  
  -- Dimensions and positioning depend on orientation
  -- Horizontal: wide & short bars, arranged left-to-right, fill left-to-right
  -- Vertical: narrow & tall bars, arranged bottom-to-top, fill bottom-to-top
  local w, h, anchorPoint, xOff, yOff
  
  if isVertical then
    -- Vertical mode: bars are narrow and tall, stacked from bottom going up
    -- slotWidth is the thickness, slotHeight is the length
    w = slotWidth - 2   -- Bar thickness (narrow)
    h = slotHeight      -- Bar length (tall)
    anchorPoint = "BOTTOMLEFT"
    xOff = 0
    yOff = offset  -- Positive Y to go upward from bottom
  else
    -- Horizontal mode: bars are wide and short, stacked from left going right
    w = slotWidth - 2   -- Bar length (wide)
    h = slotHeight      -- Bar thickness (short)
    anchorPoint = "BOTTOMLEFT"
    xOff = offset
    yOff = 0
  end
  
  -- Get colors from display config or use defaults
  local slotBgColor = displayCfg and displayCfg.slotBackgroundColor or {r = 0.08, g = 0.08, b = 0.08, a = 1}
  local barColor = displayCfg and displayCfg.barColor or {r = 0.6, g = 0.5, b = 0.2, a = 1}
  local opacity = displayCfg and displayCfg.opacity or 1.0
  
  -- Full charge color: use different color if enabled, otherwise same as bar color
  local fullColor = barColor
  if displayCfg and displayCfg.useDifferentFullColor then
    fullColor = displayCfg.fullChargeColor or {r = 0.8, g = 0.6, b = 0.2, a = 1}
  end
  
  -- Slot border settings
  local showSlotBorder = displayCfg and displayCfg.showSlotBorder
  local slotBorderColor = displayCfg and displayCfg.slotBorderColor or {r = 0, g = 0, b = 0, a = 1}
  local slotBorderThickness = displayCfg and displayCfg.slotBorderThickness or 1
  
  -- Background (dark, always visible)
  slot.background = parent:CreateTexture(nil, "BACKGROUND", nil, -1)
  slot.background:SetSize(w, h)
  slot.background:SetPoint(anchorPoint, parent, anchorPoint, xOff, yOff)
  slot.background:SetColorTexture(slotBgColor.r, slotBgColor.g, slotBgColor.b, (slotBgColor.a or 1) * opacity)
  slot.background:SetSnapToPixelGrid(false)
  slot.background:SetTexelSnappingBias(0)
  
  -- Recharge progress bar (shows recharge animation - fills up)
  slot.rechargeBar = CreateFrame("StatusBar", nil, parent)
  slot.rechargeBar:SetSize(w, h)
  slot.rechargeBar:SetPoint(anchorPoint, parent, anchorPoint, xOff, yOff)
  slot.rechargeBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
  slot.rechargeBar:SetStatusBarColor(barColor.r, barColor.g, barColor.b, (barColor.a or 1) * opacity)
  slot.rechargeBar:SetMinMaxValues(0, 1)
  slot.rechargeBar:SetValue(0)
  slot.rechargeBar:SetFrameLevel(parent:GetFrameLevel() + 1)
  -- Set fill orientation based on bar orientation
  slot.rechargeBar:SetOrientation(isVertical and "VERTICAL" or "HORIZONTAL")
  -- Rotate texture only when vertical (keeps texture pattern correct for horizontal)
  local rotTex = displayCfg and displayCfg.rotateTexture
  slot.rechargeBar:SetRotatesTexture((rotTex == true) or (rotTex ~= false and isVertical))
  -- Prevent pixel snapping
  local rechargeTex = slot.rechargeBar:GetStatusBarTexture()
  if rechargeTex then
    rechargeTex:SetSnapToPixelGrid(false)
    rechargeTex:SetTexelSnappingBias(0)
  end
  
  -- Full bar (shows when charge is complete)
  slot.fullBar = CreateFrame("StatusBar", nil, parent)
  slot.fullBar:SetSize(w, h)
  slot.fullBar:SetPoint(anchorPoint, parent, anchorPoint, xOff, yOff)
  slot.fullBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
  slot.fullBar:SetStatusBarColor(fullColor.r, fullColor.g, fullColor.b, (fullColor.a or 1) * opacity)
  slot.fullBar:SetFrameLevel(parent:GetFrameLevel() + 2)
  -- Key trick: min/max range so it fills when charges >= slotIndex
  slot.fullBar:SetMinMaxValues(slotIndex - 0.5, slotIndex)
  slot.fullBar:SetValue(0)
  slot.fullBar:SetOrientation(isVertical and "VERTICAL" or "HORIZONTAL")
  slot.fullBar:SetRotatesTexture((rotTex == true) or (rotTex ~= false and isVertical))
  local fullTex = slot.fullBar:GetStatusBarTexture()
  if fullTex then
    fullTex:SetSnapToPixelGrid(false)
    fullTex:SetTexelSnappingBias(0)
  end

  -- Offscreen 1px detector — same min/max as fullBar but no on-screen rendering artifacts
  -- GetWidth() on offscreen bars drops to near-zero when empty (no minimum pixel rendering)
  slot.detector = CreateFrame("StatusBar", nil, UIParent)
  slot.detector:SetSize(1, 10)
  slot.detector:SetPoint("TOPLEFT", UIParent, "TOPLEFT", -500, 500)
  slot.detector:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
  slot.detector:SetStatusBarColor(1, 1, 1, 1)
  slot.detector:SetAlpha(0)
  slot.detector:SetMinMaxValues(slotIndex - 0.5, slotIndex)
  slot.detector:SetValue(0)
  slot.detector:Show()
  slot.detectorTex = slot.detector:GetStatusBarTexture()
  
  -- Slot border (4 manual textures for pixel-perfect borders)
  -- Position relative to the slot's background texture
  slot.borderFrame = CreateFrame("Frame", nil, parent)
  slot.borderFrame:SetSize(w, h)
  slot.borderFrame:SetPoint(anchorPoint, parent, anchorPoint, xOff, yOff)
  slot.borderFrame:SetFrameLevel(parent:GetFrameLevel() + 3)
  
  slot.borderFrame.top = slot.borderFrame:CreateTexture(nil, "OVERLAY")
  slot.borderFrame.top:SetSnapToPixelGrid(false)
  slot.borderFrame.top:SetTexelSnappingBias(0)
  
  slot.borderFrame.bottom = slot.borderFrame:CreateTexture(nil, "OVERLAY")
  slot.borderFrame.bottom:SetSnapToPixelGrid(false)
  slot.borderFrame.bottom:SetTexelSnappingBias(0)
  
  slot.borderFrame.left = slot.borderFrame:CreateTexture(nil, "OVERLAY")
  slot.borderFrame.left:SetSnapToPixelGrid(false)
  slot.borderFrame.left:SetTexelSnappingBias(0)
  
  slot.borderFrame.right = slot.borderFrame:CreateTexture(nil, "OVERLAY")
  slot.borderFrame.right:SetSnapToPixelGrid(false)
  slot.borderFrame.right:SetTexelSnappingBias(0)
  
  if showSlotBorder then
    local bt = PixelUtil.GetNearestPixelSize(slotBorderThickness, slot.borderFrame:GetEffectiveScale(), 1)
    local bc = slotBorderColor
    local alpha = (bc.a or 1) * opacity
    
    -- Enable pixel grid snapping on border textures
    slot.borderFrame.top:SetSnapToPixelGrid(true)
    slot.borderFrame.top:SetTexelSnappingBias(1)
    slot.borderFrame.bottom:SetSnapToPixelGrid(true)
    slot.borderFrame.bottom:SetTexelSnappingBias(1)
    slot.borderFrame.left:SetSnapToPixelGrid(true)
    slot.borderFrame.left:SetTexelSnappingBias(1)
    slot.borderFrame.right:SetSnapToPixelGrid(true)
    slot.borderFrame.right:SetTexelSnappingBias(1)
    
    -- Top border
    slot.borderFrame.top:SetPoint("TOPLEFT", slot.borderFrame, "TOPLEFT", 0, 0)
    slot.borderFrame.top:SetPoint("TOPRIGHT", slot.borderFrame, "TOPRIGHT", 0, 0)
    slot.borderFrame.top:SetHeight(bt)
    slot.borderFrame.top:SetColorTexture(bc.r, bc.g, bc.b, alpha)
    slot.borderFrame.top:Show()
    
    -- Bottom border
    slot.borderFrame.bottom:SetPoint("BOTTOMLEFT", slot.borderFrame, "BOTTOMLEFT", 0, 0)
    slot.borderFrame.bottom:SetPoint("BOTTOMRIGHT", slot.borderFrame, "BOTTOMRIGHT", 0, 0)
    slot.borderFrame.bottom:SetHeight(bt)
    slot.borderFrame.bottom:SetColorTexture(bc.r, bc.g, bc.b, alpha)
    slot.borderFrame.bottom:Show()
    
    -- Left border
    slot.borderFrame.left:SetPoint("TOPLEFT", slot.borderFrame, "TOPLEFT", 0, -bt)
    slot.borderFrame.left:SetPoint("BOTTOMLEFT", slot.borderFrame, "BOTTOMLEFT", 0, bt)
    slot.borderFrame.left:SetWidth(bt)
    slot.borderFrame.left:SetColorTexture(bc.r, bc.g, bc.b, alpha)
    slot.borderFrame.left:Show()
    
    -- Right border
    slot.borderFrame.right:SetPoint("TOPRIGHT", slot.borderFrame, "TOPRIGHT", 0, -bt)
    slot.borderFrame.right:SetPoint("BOTTOMRIGHT", slot.borderFrame, "BOTTOMRIGHT", 0, bt)
    slot.borderFrame.right:SetWidth(bt)
    slot.borderFrame.right:SetColorTexture(bc.r, bc.g, bc.b, alpha)
    slot.borderFrame.right:Show()
    
    slot.borderFrame:Show()
  else
    slot.borderFrame:Hide()
  end
  
  slot.slotIndex = slotIndex

  -- Per-slot timer text parented to rechargeBar
  -- Cascade hides the right slot so only the active recharging slot's text shows
  slot.timerText = slot.rechargeBar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  slot.timerText:SetPoint("CENTER", slot.rechargeBar, "CENTER", 0, 0)
  slot.timerText:SetTextColor(1, 1, 1, 1)
  slot.timerText:SetText("")

  return slot
end

-- Create all charge slots for a bar
-- For horizontal: slotsTotalWidth = total width for all bars arranged side-by-side
-- For vertical: slotsTotalWidth = width of all bars, slotHeight = height of each bar
-- For both modes: slots are arranged LEFT TO RIGHT, but bar fill direction changes
-- Vertical mode: bars fill BOTTOM TO TOP (same as aura bars)
local function CreateChargeSlots(barData, maxCharges, slotsTotalWidth, slotHeight, slotSpacing, isVertical, displayCfg)
  -- Clean up old slots - FIX: Also hide borderFrame to prevent ghost borders on spacing change
  for _, slot in ipairs(barData.chargeSlots or {}) do
    if slot.background then slot.background:Hide() end
    if slot.rechargeBar then slot.rechargeBar:Hide() end
    if slot.fullBar then slot.fullBar:Hide() end
    if slot.borderFrame then slot.borderFrame:Hide() end
    if slot.detector then slot.detector:Hide() end
  end
  barData.chargeSlots = {}
  if maxCharges < 1 then return end
  
  local container = barData.slotsContainer
  local totalSize = slotsTotalWidth or 160
  local barThickness = slotHeight or 12
  local spacing = slotSpacing or 3
  
  -- For BOTH modes: slots arranged left-to-right
  -- The difference is:
  -- - Horizontal: bars fill left-to-right (horizontal fill)
  -- - Vertical: bars fill bottom-to-top (vertical fill)
  local barLength = (totalSize - (maxCharges - 1) * spacing) / maxCharges
  
  if isVertical then
    -- Vertical mode: container is TALL and NARROW (swapped from horizontal)
    -- Bars are arranged left-to-right but fill bottom-to-top
    container:SetSize(barThickness, totalSize)  -- Swap: width=thickness, height=totalSize
    
    for i = 1, maxCharges do
      local yOffset = (i - 1) * (barLength + spacing)
      -- Each slot is narrow and tall, positioned from bottom
      local slot = CreateChargeSlot(container, i, barThickness, barLength, yOffset, true, displayCfg)
      barData.chargeSlots[i] = slot
    end
  else
    -- Horizontal mode: container is WIDE and SHORT
    -- Bars arranged left-to-right, fill left-to-right
    container:SetSize(totalSize, barThickness)
    
    for i = 1, maxCharges do
      local xOffset = (i - 1) * (barLength + spacing)
      local slot = CreateChargeSlot(container, i, barLength + 2, barThickness, xOffset, false, displayCfg)
      barData.chargeSlots[i] = slot
    end
  end
  
  -- Store orientation for later use
  barData.isVertical = isVertical

  -- Tracker width = totalSize + spacing so each charge unit = barLength + spacing exactly.
  -- This ensures the fill right-edge lands at the inter-slot boundary for every charge count,
  -- regardless of spacing. refreshBar width = barLength (one slot) so its CENTER = slot center.
  -- Math: tracker advances (barLength+spacing) per charge. refreshBar center offset = barLength/2.
  -- → CENTER of refreshBar = currentCharges*(barLength+spacing) + barLength/2 = center of recharging slot ✓
  if barData.chargeTrackerBar then
    local trackerSize = totalSize + spacing  -- one extra spacing unit for correct per-slot alignment
    barData.chargeTrackerBar:SetMinMaxValues(0, maxCharges)
    barData.chargeTrackerBar:SetValue(0)
    barData.chargeTrackerBar:SetOrientation(isVertical and "VERTICAL" or "HORIZONTAL")
    if isVertical then
      -- Vertical: tracker fills BOTTOM→TOP, anchor to BOTTOMLEFT so fill grows upward.
      -- refreshBar sits ABOVE the fill top edge → anchor BOTTOM to TOP of tracker texture.
      barData.chargeTrackerBar:SetSize(barThickness, trackerSize)
      barData.chargeTrackerBar:ClearAllPoints()
      barData.chargeTrackerBar:SetPoint("BOTTOMLEFT", barData.slotsContainer, "BOTTOMLEFT", 0, 0)
      barData.refreshBar:SetSize(barThickness, barLength)
      barData.refreshBar:ClearAllPoints()
      barData.refreshBar:SetPoint("BOTTOM", barData.chargeTrackerTex, "TOP", 0, 0)
    else
      -- Horizontal: tracker fills LEFT→RIGHT, anchor TOPLEFT. refreshBar sits RIGHT of fill.
      barData.chargeTrackerBar:SetSize(trackerSize, barThickness)
      barData.chargeTrackerBar:ClearAllPoints()
      barData.chargeTrackerBar:SetPoint("TOPLEFT", barData.slotsContainer, "TOPLEFT", 0, 0)
      barData.refreshBar:SetSize(barLength, barThickness)
      barData.refreshBar:ClearAllPoints()
      barData.refreshBar:SetPoint("LEFT", barData.chargeTrackerTex, "RIGHT", 0, 0)
    end
  end
end


-- ===================================================================
-- RESOURCE BAR
-- ===================================================================
local function CreateResourceBar(index)
  local config = BAR_CONFIG
  
  local frame = CreateFrame("Frame", "ArcUIResourceBar"..index, UIParent, "BackdropTemplate")
  frame:SetSize(config.barWidth, config.barHeight)
  frame:SetPoint(config.anchorPoint, UIParent, config.anchorPoint,
                 config.anchorX + config.barWidth + 10, config.anchorY - (index - 1) * config.barSpacing)
  frame:SetBackdrop({
    bgFile = "Interface\\Buttons\\WHITE8x8",
    edgeFile = "Interface\\Buttons\\WHITE8x8",
    edgeSize = 1,
  })
  frame:SetBackdropColor(0.05, 0.05, 0.05, 0.9)
  frame:SetBackdropBorderColor(0.6, 0.2, 0.6, 1)
  frame:EnableMouse(ns._arcUIOptionsOpen == true)  -- click-through unless options panel open
  frame:SetMovable(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
  
  local icon = frame:CreateTexture(nil, "ARTWORK")
  icon:SetSize(config.barHeight - 6, config.barHeight - 6)
  icon:SetPoint("LEFT", frame, "LEFT", 3, 0)
  icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  
  local bar = CreateFrame("StatusBar", nil, frame)
  bar:SetPoint("LEFT", icon, "RIGHT", 4, 0)
  bar:SetPoint("RIGHT", frame, "RIGHT", -4, 0)
  bar:SetPoint("TOP", frame, "TOP", 0, -3)
  bar:SetPoint("BOTTOM", frame, "BOTTOM", 0, 3)
  bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
  bar:SetStatusBarColor(0.8, 0.2, 0.8, 1)
  bar:SetMinMaxValues(0, 100)
  bar:SetValue(0)
  
  local barBg = bar:CreateTexture(nil, "BACKGROUND")
  barBg:SetAllPoints()
  barBg:SetTexture("Interface\\TargetingFrame\\UI-StatusBar")
  barBg:SetVertexColor(0.15, 0.15, 0.15, 0.9)
  
  local nameText = bar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  nameText:SetPoint("LEFT", bar, "LEFT", 4, 0)
  nameText:SetJustifyH("LEFT")
  nameText:SetTextColor(1, 1, 1, 1)
  nameText:SetShadowOffset(1, -1)
  
  local costText = bar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  costText:SetPoint("RIGHT", bar, "RIGHT", -4, 0)
  costText:SetJustifyH("RIGHT")
  costText:SetTextColor(0.7, 0.7, 0.7, 1)
  costText:SetShadowOffset(1, -1)
  
  local valueText = bar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  valueText:SetPoint("RIGHT", costText, "LEFT", 0, 0)
  valueText:SetJustifyH("RIGHT")
  valueText:SetTextColor(1, 1, 0.5, 1)
  valueText:SetShadowOffset(1, -1)
  
  -- Bar border frame (4-texture pixel-perfect border)
  local barBorderFrame = CreateFrame("Frame", nil, frame)
  barBorderFrame:SetAllPoints(frame)
  barBorderFrame:SetFrameLevel(frame:GetFrameLevel() + 23)
  
  barBorderFrame.top = barBorderFrame:CreateTexture(nil, "OVERLAY")
  barBorderFrame.top:SetSnapToPixelGrid(false)
  barBorderFrame.top:SetTexelSnappingBias(0)
  
  barBorderFrame.bottom = barBorderFrame:CreateTexture(nil, "OVERLAY")
  barBorderFrame.bottom:SetSnapToPixelGrid(false)
  barBorderFrame.bottom:SetTexelSnappingBias(0)
  
  barBorderFrame.left = barBorderFrame:CreateTexture(nil, "OVERLAY")
  barBorderFrame.left:SetSnapToPixelGrid(false)
  barBorderFrame.left:SetTexelSnappingBias(0)
  
  barBorderFrame.right = barBorderFrame:CreateTexture(nil, "OVERLAY")
  barBorderFrame.right:SetSnapToPixelGrid(false)
  barBorderFrame.right:SetTexelSnappingBias(0)
  
  barBorderFrame:Hide()
  
  local barData = {
    frame = frame,
    bar = bar,
    barBg = barBg,
    barBorderFrame = barBorderFrame,
    icon = icon,
    nameText = nameText,
    valueText = valueText,
    costText = costText,
    spellID = nil,
    powerType = nil,
    cost = 0,
  }
  
  frame:Hide()
  ns.CooldownBars.resourceBars[index] = barData
  return barData
end

-- ===================================================================
-- ICON OVERRIDE HELPER
-- Resolves icon override for any bar type. Returns texture or nil.
-- ===================================================================
local function ResolveIconOverride(spellID, barType)
  local cfg = ns.CooldownBars.GetBarConfig and ns.CooldownBars.GetBarConfig(spellID, barType)
  if cfg and cfg.tracking and cfg.tracking.iconOverride and cfg.tracking.iconOverride > 0 then
    return C_Spell.GetSpellTexture(cfg.tracking.iconOverride) or cfg.tracking.iconOverride
  end
  return nil
end

-- ===================================================================
-- BAR UPDATE FUNCTIONS
-- ===================================================================
UpdateCooldownBar = function(barData)
  if not barData or not barData.spellID then
    barData.frame:Hide()
    return
  end
  
  -- Note: hiddenBySpec is checked later with preview mode logic
  
  local spellID = barData.spellID
  local baseColor = barData.customColor or { r = 1, g = 0.5, b = 0.2, a = 1 }
  
  -- Get spell info
  local spellName = C_Spell.GetSpellName(spellID)
  local spellTexture = C_Spell.GetSpellTexture(spellID)
  
  -- If spell is completely unavailable (no name = talent not taken, etc.), hide bar but don't remove
  if not spellName then
    barData.frame:Hide()
    if barData.durationTextFrame then
      barData.durationTextFrame:Hide()
      barData.durationTextFrame:EnableMouse(false)
    end
    if barData.readyTextFrame then
      barData.readyTextFrame:Hide()
      barData.readyTextFrame:EnableMouse(false)
    end
    return  -- Bar stays in activeCooldowns, will show again when spell becomes available
  end
  
  -- Get config — cached on barData, only re-fetched when settings version changes
  local barTypeKey = GetBarTypeKey("cooldown", barData.instance or 1)
  if barData._cfgVersion ~= barConfigVersion then
    barData._cfg = ns.CooldownBars.GetBarConfig and ns.CooldownBars.GetBarConfig(spellID, barTypeKey)
    barData._cfgVersion = barConfigVersion
  end
  local cfg = barData._cfg

  -- Hard disable: Show toggle off = hide when panel closed; still previews when panel is open
  if cfg and cfg.tracking and cfg.tracking.enabled == false and not IsOptionsPanelOpen() then
    barData.frame:Hide()
    if barData.durationTextFrame then barData.durationTextFrame:Hide(); barData.durationTextFrame:EnableMouse(false) end
    if barData.readyTextFrame then barData.readyTextFrame:Hide(); barData.readyTextFrame:EnableMouse(false) end
    if barData.bar then barData.bar:SetScript("OnUpdate", nil) end
    return
  end

  local hideWhenReady = cfg and cfg.behavior and cfg.behavior.hideWhenReady
  local hideWhen = cfg and GetHideWhen(cfg)
  
  -- Get duration objects
  local chargeDurObj = C_Spell.GetSpellChargeDuration(spellID)
  local cooldownDurObj = C_Spell.GetSpellCooldownDuration(spellID)
  local cdInfo = C_Spell.GetSpellCooldown(spellID)
  local chargeInfo = C_Spell.GetSpellCharges(spellID)
  
  -- Determine which duration object to use
  local durObj = nil
  
  -- Check if this bar is configured for GCD tracking (spell 61304 or trackGCD enabled)
  local isGCDTracker = spellID == 61304 or (cfg and cfg.tracking and cfg.tracking.trackGCD)
  
  if chargeInfo and chargeInfo.maxCharges and chargeInfo.maxCharges > 1 then
    -- TRUE MULTI-CHARGE SPELL (maxCharges > 1): use the charge/recharge duration.
    -- IMPORTANT: single-charge spells (maxCharges == 1) must NOT use this -- their
    -- GetSpellChargeDuration reads 0, while GetSpellCooldownDuration carries the real
    -- remaining cooldown. They fall through to the cooldown-duration branch below.
    durObj = chargeDurObj
  elseif isGCDTracker then
    -- GCD TRACKER: Use duration object when GCD is active (opposite of normal behavior)
    -- For GCD tracking, we WANT to show when isOnGCD is true
    if cdInfo and cdInfo.isOnGCD == true then
      durObj = cooldownDurObj
    end
  else
    -- NORMAL COOLDOWN: Filter out GCD-only
    if cdInfo and cdInfo.isOnGCD ~= true then
      durObj = cooldownDurObj
    end
  end
  
  -- NO CHARGE SHADOW HERE. A cooldown duration bar used to feed one every tick
  -- "so IsCooldownReadyForBar can read it" -- it never did: readiness comes from
  -- GetSpellCharges().isActive / GetSpellCooldown().isActive, both NeverSecret.
  -- The shadow was write-only, cost a Clear + an API call + a widget re-arm 10
  -- times a second per bar, and its show/hide transitions (including the ones
  -- from Show/Hide on the parent bar frame, which land outside the feed guard)
  -- re-entered this function. Cooldown bars are driven by the update loop.

  -- Visibility check - isActive / isOnGCD are non-secret
  local isReady = IsCooldownReadyForBar(barData, spellID, isGCDTracker)

  -- GCD-RACE DEBOUNCE: cooldown reads taken during GCD event bursts can report
  -- a transient phantom state (isActive=true / isOnGCD=false for a spell that
  -- is not on a real cooldown - the same race EllesmereUI documents). Under
  -- high haste this flickered low-CD bars on/off while spamming. Never flip
  -- the bar's ready state on a single read: require two consecutive agreeing
  -- reads. Real transitions confirm within the same SPELL_UPDATE_COOLDOWN
  -- burst (several events per cast), so the added latency is one update call;
  -- phantom reads never repeat, so they never confirm. GCD-tracker bars are
  -- exempt - they intentionally flip every GCD.
  if not isGCDTracker then
    if barData._shownReadyState == nil or isReady == barData._shownReadyState then
      barData._shownReadyState = isReady
      barData._pendingReadyState = nil
    elseif barData._pendingReadyState == isReady then
      barData._shownReadyState = isReady   -- second consecutive read agrees: accept
      barData._pendingReadyState = nil
    else
      barData._pendingReadyState = isReady -- first sighting: hold previous state
      isReady = barData._shownReadyState
    end
  end

  local shouldShow = true
  local isPreviewMode = false
  local hideWhenFadeAlpha = 1.0
  if hideWhenReady and isReady then shouldShow = false end
  if EvaluateHideConditions(hideWhen, cfg and cfg.behavior and cfg.behavior.hideLogic) then
    local hAlpha = ns.CooldownBars.GetHideWhenAlpha(cfg)
    if hAlpha <= 0 then
      shouldShow = false
    else
      hideWhenFadeAlpha = hAlpha
    end
  end
  
  -- Check if hidden by spec/talent
  if barData.hiddenBySpec then shouldShow = false end
  
  -- If would be hidden but options panel is open, show at preview opacity instead
  if not shouldShow and IsOptionsPanelOpen() then
    isPreviewMode = true
    shouldShow = true  -- Override to show
  end
  
  if not shouldShow then
    barData.frame:Hide()
    -- Hide FREE text frames (parented to UIParent, won't auto-hide with frame)
    if barData.durationTextFrame then
      barData.durationTextFrame:Hide()
      barData.durationTextFrame:EnableMouse(false)
    end
    if barData.readyTextFrame then
      barData.readyTextFrame:Hide()
      barData.readyTextFrame:EnableMouse(false)
    end
    -- Clear any OnUpdate handlers to save CPU
    barData.bar:SetScript("OnUpdate", nil)
    return
  end
  
  barData.frame:Show()
  -- Apply preview opacity or restore full opacity, with hideWhen alpha multiplier
  local frameOpacity = isPreviewMode and PREVIEW_OPACITY or (cfg and cfg.display and cfg.display.opacity or 1.0)
  barData.frame:SetAlpha(frameOpacity * hideWhenFadeAlpha)
  
  -- Show FREE text frames if they exist and are in use
  if barData.durationTextFrame and barData.useFreeDurationText then
    barData.durationTextFrame:Show()
    barData.durationTextFrame:SetAlpha(frameOpacity)
    barData.durationTextFrame:EnableMouse(true)
  end
  if barData.readyTextFrame and barData.useFreeReadyText then
    barData.readyTextFrame:Show()
    barData.readyTextFrame:SetAlpha(frameOpacity)
    barData.readyTextFrame:EnableMouse(true)
  end
  
  if spellTexture then
    barData.icon:SetTexture(ResolveIconOverride(spellID, "cooldown") or spellTexture)
  end
  
  barData.nameText:SetText(spellName or ("Spell " .. spellID))
  
  -- Update charge count display for charge spells (only TRUE multi-charge spells; a
  -- single-charge spell is a normal cooldown and must not show a 0/1 charge count)
  if chargeInfo and chargeInfo.maxCharges and chargeInfo.maxCharges > 1 and barData.currentText then
    local showText = cfg and cfg.display and cfg.display.showText
    if showText ~= false then
      -- Show current charges (secret value passthrough via SetText)
      barData.currentText:SetText(chargeInfo.currentCharges)
      
      -- Show/hide max text based on showMaxText setting
      local showMaxText = cfg and cfg.display and cfg.display.showMaxText
      if showMaxText and barData.maxText then
        local maxCharges = chargeInfo.maxCharges
        if maxCharges then
          barData.maxText:SetText("/" .. maxCharges)
          barData.maxText:Show()
        end
      elseif barData.maxText then
        barData.maxText:Hide()
      end
      
      if barData.chargeTextContainer then
        barData.chargeTextContainer:Show()
      end
    elseif barData.chargeTextContainer then
      barData.chargeTextContainer:Hide()
    end
  elseif barData.chargeTextContainer then
    -- Not a charge spell - hide charges display
    barData.chargeTextContainer:Hide()
  end
  
  -- Try to cache max duration when non-secret (for color curve percentage calculations)
  -- Cache both cooldown and charge durations - charge spells need the charge duration
  CacheMaxCooldownDuration(spellID)
  CacheMaxChargeDuration(spellID)
  
  -- Get color curve if enabled
  local colorCurve = GetCooldownColorCurve(spellID, "cooldown", cfg)
  local useColorCurve = colorCurve ~= nil and cfg and cfg.display and cfg.display.durationColorCurveEnabled
  
  if durObj then
    -- (EXACT COPY FROM CDT.UpdateBar) - with enableSmoothing toggle support
    local smoothing = (cfg.display.enableSmoothing ~= false)  -- Default true
    local interpolation = smoothing and Enum.StatusBarInterpolation.ExponentialEaseOut or Enum.StatusBarInterpolation.None
    
    -- Get fill direction setting (default Drain = RemainingTime)
    local direction = Enum.StatusBarTimerDirection.RemainingTime
    local fillMode = cfg and cfg.display and cfg.display.durationBarFillMode
    if fillMode == "fill" then
      direction = Enum.StatusBarTimerDirection.ElapsedTime
    end
    
    -- Get StatusBar texture reference for color application
    local barTexture = barData.bar:GetStatusBarTexture()
    
    -- Use SetTimerDuration for automatic smooth bar updates (EXACT COPY FROM CDT)
    barData.bar:SetMinMaxValues(0, 1)
    barData.bar:SetTimerDuration(durObj, interpolation, direction)
    
    -- CRITICAL FIX: Snap to target value to avoid 0→100% animation on charge spells (EXACT COPY FROM CDT)
    barData.bar:SetToTargetValue()
    
    -- Apply color (with curve if enabled)
    if useColorCurve then
      -- Determine which duration source this bar is actually using -- it MUST match the
      -- durObj chosen above. Only TRUE multi-charge spells (maxCharges > 1) use
      -- GetSpellChargeDuration; everything else (including single-charge spells, whose
      -- charge duration reads 0) uses GetSpellCooldownDuration. Storing this once at setup
      -- time prevents the OnUpdate from alternating between two slightly-out-of-sync
      -- duration objects, which caused rapid color flickering for maxCharges == 1 spells.
      local useChargeDur = chargeInfo and chargeInfo.maxCharges and chargeInfo.maxCharges > 1

      -- Store data for OnUpdate handler
      barData.bar.colorCurveData = {
        spellID = spellID,
        colorCurve = colorCurve,
        baseColor = baseColor,
        elapsed = 0,
        useChargeDur = useChargeDur,
      }
      
      -- Set up OnUpdate handler for continuous color updates (throttled to 20fps)
      barData.bar:SetScript("OnUpdate", function(self, elapsed)
        local data = self.colorCurveData
        if not data then return end
        
        data.elapsed = data.elapsed + elapsed
        if data.elapsed < 0.05 then return end  -- 20fps for color updates
        data.elapsed = 0
        
        -- Use the same duration source that the bar itself uses (set at setup time).
        -- Never fall back to the other source mid-run; that is what caused the flicker.
        local freshDurObj
        if data.useChargeDur then
          freshDurObj = C_Spell.GetSpellChargeDuration(data.spellID)
        else
          freshDurObj = C_Spell.GetSpellCooldownDuration(data.spellID)
        end
        if freshDurObj then
          local colorResult = freshDurObj:EvaluateRemainingPercent(data.colorCurve)
          if colorResult then
            barTexture:SetVertexColor(colorResult:GetRGBA())
          else
            barTexture:SetVertexColor(data.baseColor.r, data.baseColor.g, data.baseColor.b, data.baseColor.a or 1)
          end
        end
      end)
      
      -- Apply initial color
      local colorResult = durObj:EvaluateRemainingPercent(colorCurve)
      if colorResult then
        barTexture:SetVertexColor(colorResult:GetRGBA())
      else
        barTexture:SetVertexColor(baseColor.r, baseColor.g, baseColor.b, baseColor.a or 1)
      end
    else
      -- No color curve - clear OnUpdate and use base color
      barData.bar.colorCurveData = nil
      barData.bar:SetScript("OnUpdate", nil)
      barTexture:SetVertexColor(baseColor.r, baseColor.g, baseColor.b, baseColor.a or 1)
    end
    
    -- Duration text: SetFormattedText accepts secret values and applies format directly
    local durationDecimals = cfg and cfg.display and cfg.display.durationDecimals or 1
    local DURATION_FMT = { [0] = "%.0f", [1] = "%.1f", [2] = "%.2f", [3] = "%.3f" }
    local fmt = DURATION_FMT[durationDecimals] or "%.1f"
    local remaining = durObj:GetRemainingDuration()
    barData.text:SetFormattedText(fmt, remaining)
    if barData.freeDurationText then barData.freeDurationText:SetFormattedText(fmt, remaining) end
    
    -- Use 0%+100% curve for ready fill (covers charge spell animation glitch) (EXACT COPY FROM CDT)
    local readyAlpha = durObj:EvaluateRemainingPercent(readyAlphaCurve100)
    local onCDAlpha = durObj:EvaluateRemainingPercent(onCooldownAlphaCurve)
    
    -- Only show duration text if showDuration is enabled (set by ApplyAppearance)
    if barData.showDuration ~= false then
      -- If showZeroWhenReady is enabled, don't fade out - keep text visible
      -- so it smoothly shows "0" when ready instead of fading then popping back
      if barData.showZeroWhenReady then
        barData.text:SetAlpha(1)
        if barData.freeDurationText then
          barData.freeDurationText:SetAlpha(1)
        end
        -- Hide ready text when showing duration (which will become "0")
        barData.readyText:SetAlpha(0)
        if barData.freeReadyText then
          barData.freeReadyText:SetAlpha(0)
        end
      else
        -- Original behavior: fade out duration, fade in ready text
        barData.text:SetAlpha(onCDAlpha)
        if barData.freeDurationText then
          barData.freeDurationText:SetAlpha(onCDAlpha)
        end
        -- Use stored readyColor (set by ApplyAppearance), don't override with baseColor
        barData.readyText:SetAlpha(readyAlpha)
        if barData.freeReadyText then
          barData.freeReadyText:SetAlpha(readyAlpha)
        end
      end
    end
    barData.readyFill:SetStatusBarColor(baseColor.r, baseColor.g, baseColor.b, baseColor.a or 1)
    barData.readyFill:SetAlpha(readyAlpha)
  else
    -- No duration (ready state) - clear color curve OnUpdate
    barData.bar.colorCurveData = nil
    barData.bar:SetScript("OnUpdate", nil)
    
    local barTexture = barData.bar:GetStatusBarTexture()
    barTexture:SetVertexColor(baseColor.r, baseColor.g, baseColor.b, baseColor.a or 1)
    barData.bar:SetMinMaxValues(0, 1)
    barData.bar:SetValue(1)
    
    -- FIX: Show "0" when ready if showZeroWhenReady is enabled
    local showZeroWhenReady = barData.showZeroWhenReady
    if barData.showDuration ~= false then
      if showZeroWhenReady then
        -- Show "0" instead of hiding duration text
        barData.text:SetText("0")
        barData.text:SetAlpha(1)
        if barData.freeDurationText then
          barData.freeDurationText:SetText("0")
          barData.freeDurationText:SetAlpha(1)
        end
        -- Hide ready text when showing "0"
        barData.readyText:SetAlpha(0)
        if barData.freeReadyText then
          barData.freeReadyText:SetAlpha(0)
        end
      else
        -- Original behavior: hide duration, show ready text
        barData.text:SetAlpha(0)
        if barData.freeDurationText then
          barData.freeDurationText:SetAlpha(0)
        end
        -- Use stored readyColor (set by ApplyAppearance), don't override with baseColor
        barData.readyText:SetAlpha(1)
        if barData.freeReadyText then
          barData.freeReadyText:SetAlpha(1)
        end
      end
    end
    barData.readyFill:SetStatusBarColor(baseColor.r, baseColor.g, baseColor.b, baseColor.a or 1)
    barData.readyFill:SetAlpha(1)
  end
end

-- A charge bar that can't render (no slots, or the spell has no charge info on
-- this spec/talent build) must not linger on screen as an empty black frame —
-- the early-outs below run BEFORE the hiddenBySpec/hideWhen visibility logic,
-- so without this the scaffold stays in whatever shown state it was left in.
-- Options panel open keeps it visible for preview/editing.
local function HideUnrenderableChargeBar(barData)
  if IsOptionsPanelOpen() then return end
  barData.frame:Hide()
  if barData.stackTextFrame then barData.stackTextFrame:Hide() end
  if barData.timerTextFrame then barData.timerTextFrame:Hide() end
end

UpdateChargeBar = function(barData)
  if not barData or not barData.spellID then return end
  -- nil chargeSlots = NOT a charge bar (a cooldown duration bar reached us by
  -- mistake). Never touch its visibility. Only a real charge bar with zero
  -- built slots gets hidden as unrenderable.
  if not barData.chargeSlots then return end
  if #barData.chargeSlots == 0 then
    HideUnrenderableChargeBar(barData)
    return
  end

  -- Note: hiddenBySpec is checked later with preview mode logic

  local spellID = barData.spellID
  local maxCharges = barData.maxCharges

  -- Event-based: Only fetch chargeInfo when SPELL_UPDATE_CHARGES fires
  if barData.needsChargeRefresh then
    barData.cachedChargeInfo = C_Spell.GetSpellCharges(spellID)
    barData.needsChargeRefresh = false
  end

  local chargeInfo = barData.cachedChargeInfo
  if not chargeInfo then
    -- Spell not known on this spec/talent build (e.g. Healing Stream Totem
    -- untalented on Elemental): hide instead of leaving a black box.
    HideUnrenderableChargeBar(barData)
    return
  end
  local secretCurrentCharges = chargeInfo.currentCharges
  
  -- Update charge detectors
  
  -- Get exact charge count
  
  -- Check hide behavior config — cached on barData, only re-fetched when settings version changes
  if barData._chargeCfgVersion ~= barConfigVersion then
    barData._chargeCfg = ns.CooldownBars.GetBarConfig and ns.CooldownBars.GetBarConfig(spellID, GetBarTypeKey("charge", barData.instance or 1))
    barData._chargeCfgVersion = barConfigVersion
  end
  local cfg = barData._chargeCfg

  -- Hard disable: Show toggle off = hide when panel closed; still previews when panel is open
  if cfg and cfg.tracking and cfg.tracking.enabled == false and not IsOptionsPanelOpen() then
    barData.frame:Hide()
    if barData.chargeTrackerBar then barData.chargeTrackerBar:SetScript("OnUpdate", nil) end
    return
  end

  local hideWhen = cfg and GetHideWhen(cfg)
  
  -- Determine visibility
  local shouldShow = true
  local isPreviewMode = false
  local hideWhenFadeAlpha = 1.0
  -- Both hideWhenReady and hideWhenFull use the same shadow check:
  -- all charges full = GetSpellCharges().isActive false = IsCooldownReadyForBar returns true
  -- (this reads the API directly, NOT the charge shadow -- the shadow is only a
  -- refresh trigger for this bar, nothing ever reads its shown state)
  local hideWhenReady = cfg and cfg.behavior and cfg.behavior.hideWhenReady
  local hideWhenFull  = cfg and cfg.behavior and cfg.behavior.hideWhenFullCharges
  if (hideWhenReady or hideWhenFull) and IsCooldownReadyForBar(barData, spellID, isGCDTracker) then
    shouldShow = false
  end
  if EvaluateHideConditions(hideWhen, cfg and cfg.behavior and cfg.behavior.hideLogic) then
    local hAlpha = ns.CooldownBars.GetHideWhenAlpha(cfg)
    if hAlpha <= 0 then
      shouldShow = false
    else
      hideWhenFadeAlpha = hAlpha
    end
  end
  
  -- Check if hidden by spec/talent
  if barData.hiddenBySpec then shouldShow = false end
  
  -- If would be hidden but options panel is open, show at preview opacity instead
  if not shouldShow and IsOptionsPanelOpen() then
    isPreviewMode = true
    shouldShow = true  -- Override to show
  end
  
  if shouldShow then
    barData.frame:Show()
    -- Apply preview opacity or restore full opacity, with hideWhen alpha multiplier
    local frameOpacity = isPreviewMode and PREVIEW_OPACITY or (cfg and cfg.display and cfg.display.opacity or 1.0)
    barData.frame:SetAlpha(frameOpacity * hideWhenFadeAlpha)
    
    -- Show FREE text frames if they exist and are in use
    if barData.stackTextFrame and barData.useStackTextFrame then
      barData.stackTextFrame:Show()
      barData.stackTextFrame:SetAlpha(frameOpacity)
    end
    if barData.timerTextFrame and barData.useFreeTimerText and barData.showDuration ~= false then
      barData.timerTextFrame:Show()
      barData.timerTextFrame:SetAlpha(frameOpacity)
    end
  else
    barData.frame:Hide()
    -- Hide FREE text frames (parented to UIParent, won't auto-hide)
    if barData.stackTextFrame then
      barData.stackTextFrame:Hide()
    end
    if barData.timerTextFrame then
      barData.timerTextFrame:Hide()
    end
    -- Clear color curve OnUpdate when hidden (on first recharge bar, not frame)
    if barData.chargeSlots and #barData.chargeSlots > 0 then
      local firstRechargeBar = barData.chargeSlots[1].rechargeBar
      firstRechargeBar.colorCurveData = nil
      firstRechargeBar:SetScript("OnUpdate", nil)
    end
    barData.usingColorCurve = false
    return  -- Don't update hidden bars
  end
  
  -- Event-based: Update duration on SPELL_UPDATE_CHARGES or SPELL_UPDATE_COOLDOWN
  if barData.needsDurationRefresh then
    barData.needsDurationRefresh = false
    
    -- Re-fetch duration object (CDR may have changed it)
    barData.cachedChargeDurObj = C_Spell.GetSpellChargeDuration(spellID)
    
    -- Set timer on all recharge bars - auto-animates until next refresh
    -- No comparison needed - just pass the duration object to SetTimerDuration
    if barData.cachedChargeDurObj then
      local smoothing = (cfg and cfg.display and cfg.display.enableSmoothing ~= false)  -- Default true
      local interpolation = smoothing and Enum.StatusBarInterpolation.ExponentialEaseOut or Enum.StatusBarInterpolation.None
      
      -- Get fill direction setting (default Fill = ElapsedTime for charge bars)
      -- Charge bars default to "fill" behavior (bar fills up as charge regenerates)
      -- "drain" means bar drains down as time passes (inverted for charge bars)
      local direction = Enum.StatusBarTimerDirection.ElapsedTime  -- Default: Fill (bar grows)
      local fillMode = cfg and cfg.display and cfg.display.durationBarFillMode
      if fillMode == "drain" then
        direction = Enum.StatusBarTimerDirection.RemainingTime  -- Drain (bar shrinks)
      end
      
      for _, slot in ipairs(barData.chargeSlots) do
        -- SetMinMaxValues and SetTimerDuration accept secret values
        slot.rechargeBar:SetMinMaxValues(0, barData.cachedChargeInfo.cooldownDuration)
        slot.rechargeBar:SetTimerDuration(barData.cachedChargeDurObj, interpolation, direction)
        slot.rechargeBar:SetToTargetValue()  -- Snap to avoid 0→100% animation glitch
      end
    end
  end
  
  -- Feed tracker — must happen before text logic so refreshBar is positioned correctly
  if barData.chargeTrackerBar then
    barData.chargeTrackerBar:SetValue(secretCurrentCharges)
  end

  -- Update display text (both normal and FREE mode if exists)
  barData.currentText:SetText(secretCurrentCharges)
  if barData.stackCurrentText then
    barData.stackCurrentText:SetText(secretCurrentCharges)
  end
  
  -- Timer text uses cached duration object with decimals formatting
  -- Use same pattern as CooldownDurationTest.FormatDuration
  local durationDecimals = cfg and cfg.display and cfg.display.durationDecimals or 1
  local dynamicTextOnSlot = barData.dynamicTextOnSlot
  
  -- rechargingSlotIndex: use charge shadow IsShown() (non-secret)
  local chargeInfoForRecharge = C_Spell.GetSpellCharges(spellID)
  local isRecharging = chargeInfoForRecharge and chargeInfoForRecharge.isActive == true or false
  local rechargingSlotIndex = isRecharging and 1 or (maxCharges + 1)
  
  if barData.showDuration ~= false then
    if barData.cachedChargeDurObj and isRecharging then
      local remaining = barData.cachedChargeDurObj:GetRemainingDuration()
      local DURATION_FMT = { [0] = "%.0f", [1] = "%.1f", [2] = "%.2f", [3] = "%.3f" }
      local fmt = DURATION_FMT[durationDecimals] or "%.1f"

      if dynamicTextOnSlot and barData.refreshBar then
        -- Dynamic mode: text lives in refreshBar which auto-follows chargeTrackerTex RIGHT edge
        barData.dynamicTimerText:SetFormattedText(fmt, remaining)
        barData.refreshBar:Show()
        -- Suppress normal timer text
        barData.timerText:SetText("")
        if barData.freeTimerText then barData.freeTimerText:SetText("") end
        if barData.timerTextContainer then barData.timerTextContainer:Hide() end
        if barData.timerTextFrame then barData.timerTextFrame:Hide() end
      else
        barData.timerText:SetFormattedText(fmt, remaining)
        if barData.freeTimerText then barData.freeTimerText:SetFormattedText(fmt, remaining) end
        if barData.timerText then barData.timerText:Show() end
        if barData.timerTextContainer then barData.timerTextContainer:Show() end
        if barData.timerTextFrame then barData.timerTextFrame:Show() end
      end
    else
      -- Not recharging — hide dynamic refreshBar
      if barData.refreshBar then
        barData.refreshBar:Hide()
        if barData.dynamicTimerText then barData.dynamicTimerText:SetText("") end
      end
      -- Clear per-slot timer texts
      if barData.chargeSlots then
        for _, slot in ipairs(barData.chargeSlots) do
          if slot.timerText then slot.timerText:SetText("") end
        end
      end
      if barData.showZeroWhenReady then
        if dynamicTextOnSlot and barData.refreshBar then
          -- Dynamic mode: show "0" on last slot via refreshBar
          -- Position tracker at max so refreshBar sits on last slot
          barData.chargeTrackerBar:SetValue(maxCharges - 1)
          barData.dynamicTimerText:SetText("0")
          barData.refreshBar:Show()
          barData.timerText:SetText("")
          if barData.timerTextContainer then barData.timerTextContainer:Hide() end
        else
          barData.timerText:SetText("0")
          if barData.freeTimerText then barData.freeTimerText:SetText("0") end
          if barData.timerText then barData.timerText:Show() end
          if barData.timerTextContainer then barData.timerTextContainer:Show() end
          if barData.timerTextFrame and barData.useFreeTimerText then barData.timerTextFrame:Show() end
        end
      else
        -- Not recharging, no zero — hide everything
        barData.timerText:SetText("")
        if barData.freeTimerText then barData.freeTimerText:SetText("") end
        if barData.timerText then barData.timerText:Hide() end
        if barData.timerTextContainer then barData.timerTextContainer:Hide() end
        if barData.timerTextFrame then barData.timerTextFrame:Hide() end
        -- Preview: options panel open → show "0" on last slot as preview
        if IsOptionsPanelOpen() and dynamicTextOnSlot and barData.refreshBar then
          barData.chargeTrackerBar:SetValue(maxCharges - 1)
          barData.dynamicTimerText:SetText("0")
          barData.refreshBar:Show()
        end
      end
    end  -- end if cachedChargeDurObj and isRecharging
  else
    -- showDuration disabled — hide all timer text including per-slot and refreshBar
    if barData.timerText then barData.timerText:SetText("") barData.timerText:Hide() end
    if barData.timerTextContainer then barData.timerTextContainer:Hide() end
    if barData.timerTextFrame then barData.timerTextFrame:Hide() end
    if barData.refreshBar then
      barData.refreshBar:Hide()
      if barData.dynamicTimerText then barData.dynamicTimerText:SetText("") end
    end
    if barData.chargeSlots then
      for _, slot in ipairs(barData.chargeSlots) do
        if slot.timerText then slot.timerText:SetText("") slot.timerText:SetAlpha(0) end
      end
    end
  end
  
  -- Try to cache max charge duration when non-secret (for color curve calculations)
  CacheMaxChargeDuration(spellID)
  
  -- Get color curve if enabled
  local colorCurve = GetCooldownColorCurve(spellID, "charge", cfg)
  local useColorCurve = colorCurve ~= nil and cfg and cfg.display and cfg.display.durationColorCurveEnabled
  
  -- Get colors for this bar
  local barColor = barData.customColor or {r = 0.6, g = 0.5, b = 0.2}
  local fullColor = barData.fullColor or barColor  -- Use fullColor if set, otherwise same as barColor
  
  -- Set up color curve for recharge bars - EXACTLY match duration bar pattern
  -- Use first slot's rechargeBar for OnUpdate, capture all textures in closure
  if useColorCurve and barData.chargeSlots and #barData.chargeSlots > 0 then
    -- Capture all recharge bar textures in closure (like duration bar captures barTexture)
    local rechargeTextures = {}
    for _, slot in ipairs(barData.chargeSlots) do
      table.insert(rechargeTextures, slot.rechargeBar:GetStatusBarTexture())
    end
    
    -- Use first recharge bar for OnUpdate (like duration bar uses barData.bar)
    local firstRechargeBar = barData.chargeSlots[1].rechargeBar
    
    -- Store data for OnUpdate handler on the bar itself (not parent frame)
    firstRechargeBar.colorCurveData = {
      spellID = spellID,
      colorCurve = colorCurve,
      baseColor = barColor,
      elapsed = 0,
    }
    
    -- Set up OnUpdate handler - EXACT same pattern as duration bar
    firstRechargeBar:SetScript("OnUpdate", function(self, elapsed)
      local data = self.colorCurveData
      if not data then return end
      
      data.elapsed = data.elapsed + elapsed
      if data.elapsed < 0.05 then return end  -- 20fps for color updates
      data.elapsed = 0
      
      -- Get fresh duration object for current remaining time
      local freshDurObj = C_Spell.GetSpellChargeDuration(data.spellID)
      if freshDurObj then
        local colorResult = freshDurObj:EvaluateRemainingPercent(data.colorCurve)
        if colorResult then
          for _, tex in ipairs(rechargeTextures) do
            tex:SetVertexColor(colorResult:GetRGBA())
          end
        else
          for _, tex in ipairs(rechargeTextures) do
            tex:SetVertexColor(data.baseColor.r, data.baseColor.g, data.baseColor.b, data.baseColor.a or 1)
          end
        end
      end
    end)
    
    -- Apply initial color from curve (if durObj available)
    local chargeDurObj = C_Spell.GetSpellChargeDuration(spellID)
    if chargeDurObj then
      local colorResult = chargeDurObj:EvaluateRemainingPercent(colorCurve)
      if colorResult then
        for _, tex in ipairs(rechargeTextures) do
          tex:SetVertexColor(colorResult:GetRGBA())
        end
      else
        for _, tex in ipairs(rechargeTextures) do
          tex:SetVertexColor(barColor.r, barColor.g, barColor.b, barColor.a or 1)
        end
      end
    else
      -- No active recharge - use base color
      for _, tex in ipairs(rechargeTextures) do
        tex:SetVertexColor(barColor.r, barColor.g, barColor.b, barColor.a or 1)
      end
    end
    
    -- Mark that we're using color curve (for slot update loop to skip color setting)
    barData.usingColorCurve = true
  else
    -- No color curve - clear OnUpdate on first recharge bar if it exists
    if barData.chargeSlots and #barData.chargeSlots > 0 then
      local firstRechargeBar = barData.chargeSlots[1].rechargeBar
      firstRechargeBar.colorCurveData = nil
      firstRechargeBar:SetScript("OnUpdate", nil)
    end
    barData.usingColorCurve = false
  end
  
  -- Check if per-slot colors are enabled
  local usePerSlotColors = cfg and cfg.display and cfg.display.usePerSlotColors
  
  -- Helper to get slot fill color (per-slot or default)
  -- Per-slot colors set the color for each slot's rechargeBar (fill/progress texture)
  local function GetSlotFillColor(slotIndex)
    if usePerSlotColors then
      local slotColorKey = "chargeSlot" .. slotIndex .. "Color"
      local slotColor = cfg and cfg.display and cfg.display[slotColorKey]
      -- Return explicit color, or default per-slot color, or barColor
      return slotColor or SLOT_DEFAULT_COLORS[slotIndex] or barColor
    end
    -- Fallback to standard barColor (for recharge progress)
    return barColor
  end
  
  -- Check if user wants different full color (overrides per-slot for fullBar)
  local useDifferentFullColor = cfg and cfg.display and cfg.display.useDifferentFullColor
  
  -- Update each slot
  for i, slot in ipairs(barData.chargeSlots) do
    -- Get color for this slot's recharge fill texture (per-slot or default)
    local slotFillColor = GetSlotFillColor(i)
    
    -- Full bar (available/complete charge):
    -- - If Different Full Color enabled: use fullColor
    -- - Else if per-slot enabled: use per-slot color (same as rechargeBar)
    -- - Else: use fullColor
    local fullBarColor = fullColor
    if usePerSlotColors and not useDifferentFullColor then
      fullBarColor = slotFillColor
    end
    
    slot.fullBar:SetValue(secretCurrentCharges)
    if slot.detector then slot.detector:SetValue(secretCurrentCharges) end
    slot.fullBar:SetStatusBarColor(fullBarColor.r, fullBarColor.g, fullBarColor.b, fullBarColor.a or 1)
    
    -- Recharge bar (progress fill texture) - uses per-slot color if enabled
    -- Skip color setting when color curve is active (it handles colors via OnUpdate)
    if not barData.usingColorCurve then
      slot.rechargeBar:SetStatusBarColor(slotFillColor.r, slotFillColor.g, slotFillColor.b, slotFillColor.a or 1)
    end
    
    -- Slot visibility: slot 1 always visible, others only if previous slot is full
    -- NEW: pipe prevSlot.fullBar tex:GetWidth() directly to SetAlpha — no IsShown() read
    slot.background:SetAlpha(1)
    
    if i == 1 then
      slot.rechargeBar:SetAlpha(1)
      slot.fullBar:SetAlpha(1)
      if slot.timerText then slot.timerText:SetAlpha(1) end
    else
      local prevSlot = barData.chargeSlots[i - 1]
      if prevSlot then
        local w = prevSlot.detectorTex and prevSlot.detectorTex:GetWidth() or prevSlot.fullBar:GetStatusBarTexture():GetWidth()
        slot.rechargeBar:SetAlpha(w)
        slot.fullBar:SetAlpha(w)
        if slot.timerText then slot.timerText:SetAlpha(w) end
      end
    end
  end
  
  -- Update border color when usable state changes (gold when usable)
  local usable = C_Spell.IsSpellUsable(spellID)
  if usable ~= barData.lastUsableState then
    barData.lastUsableState = usable
    if barData.barBorderFrame and barData.barBorderFrame:IsShown() then
      local br, bg, bb, ba
      if usable then
        br, bg, bb, ba = 0.8, 0.7, 0.2, 1  -- Gold border
      else
        br, bg, bb, ba = 0.5, 0.3, 0.3, 1
      end
      barData.barBorderFrame.top:SetColorTexture(br, bg, bb, ba)
      barData.barBorderFrame.bottom:SetColorTexture(br, bg, bb, ba)
      barData.barBorderFrame.left:SetColorTexture(br, bg, bb, ba)
      barData.barBorderFrame.right:SetColorTexture(br, bg, bb, ba)
    end
    -- Stack text color: only apply state-based coloring if enabled
    local displayCfg = cfg and cfg.display
    local colorByState = displayCfg and displayCfg.textColorByState
    if colorByState then
      local tr, tg, tb, ta
      if usable then
        local c = displayCfg.textUsableColor or {r = 0.5, g = 1, b = 0.8, a = 1}
        tr, tg, tb, ta = c.r, c.g, c.b, c.a or 1
      else
        local c = displayCfg.textUnusableColor or {r = 1, g = 0.4, b = 0.4, a = 1}
        tr, tg, tb, ta = c.r, c.g, c.b, c.a or 1
      end
      barData.currentText:SetTextColor(tr, tg, tb, ta)
      if barData.stackCurrentText then
        barData.stackCurrentText:SetTextColor(tr, tg, tb, ta)
      end
    end
    -- When colorByState is off, text color is set only by ApplyAppearance (display.textColor)
  end
end


-- Helper: Set barBorderFrame color (if border is visible)
local function SetBarBorderColor(barData, r, g, b, a)
  if barData.barBorderFrame and barData.barBorderFrame:IsShown() then
    barData.barBorderFrame.top:SetColorTexture(r, g, b, a)
    barData.barBorderFrame.bottom:SetColorTexture(r, g, b, a)
    barData.barBorderFrame.left:SetColorTexture(r, g, b, a)
    barData.barBorderFrame.right:SetColorTexture(r, g, b, a)
  end
end

local function UpdateResourceBar(barData)
  if not barData or not barData.spellID then return end
  
  -- Check visibility with preview mode support
  local shouldShow = true
  local isPreviewMode = false
  
  if barData.hiddenBySpec then
    shouldShow = false
  end
  
  -- Check hide conditions
  local cfg = ns.CooldownBars.GetBarConfig and ns.CooldownBars.GetBarConfig(barData.spellID, "resource")

  -- Hard disable: Show toggle off = hide when panel closed; still previews when panel is open
  if cfg and cfg.tracking and cfg.tracking.enabled == false and not IsOptionsPanelOpen() then
    barData.frame:Hide()
    return
  end

  local hideWhen = cfg and GetHideWhen(cfg)
  local hideWhenFadeAlpha = 1.0
  if EvaluateHideConditions(hideWhen, cfg and cfg.behavior and cfg.behavior.hideLogic) then
    local hAlpha = ns.CooldownBars.GetHideWhenAlpha(cfg)
    if hAlpha <= 0 then
      shouldShow = false
    else
      hideWhenFadeAlpha = hAlpha
    end
  end
  
  -- If would be hidden but options panel is open, show at preview opacity
  if not shouldShow and IsOptionsPanelOpen() then
    isPreviewMode = true
    shouldShow = true
  end
  
  if not shouldShow then
    barData.frame:Hide()
    return
  end
  
  barData.frame:Show()
  local frameOpacity = isPreviewMode and PREVIEW_OPACITY or (cfg and cfg.display and cfg.display.opacity or 1.0)
  barData.frame:SetAlpha(frameOpacity * hideWhenFadeAlpha)
  
  local currentPower = UnitPower("player", barData.powerType)
  
  barData.bar:SetValue(currentPower)
  barData.valueText:SetText(currentPower)
  
  local usable, insufficientPower = C_Spell.IsSpellUsable(barData.spellID)
  
  -- Use custom color if set
  if barData.customColor then
    if usable then
      barData.bar:SetStatusBarColor(barData.customColor.r, barData.customColor.g, barData.customColor.b, 1)
      SetBarBorderColor(barData, 0.2, 0.8, 0.2, 1)
      barData.valueText:SetTextColor(0.5, 1, 0.5, 1)
    elseif insufficientPower then
      barData.bar:SetStatusBarColor(barData.customColor.r * 0.6, barData.customColor.g * 0.6, barData.customColor.b * 0.6, 1)
      SetBarBorderColor(barData, 0.6, 0.2, 0.6, 1)
      barData.valueText:SetTextColor(1, 0.8, 0.2, 1)
    else
      barData.bar:SetStatusBarColor(barData.customColor.r * 0.4, barData.customColor.g * 0.4, barData.customColor.b * 0.4, 1)
      SetBarBorderColor(barData, 0.4, 0.4, 0.4, 1)
      barData.valueText:SetTextColor(0.7, 0.7, 0.7, 1)
    end
  else
    -- Default colors
    if usable then
      barData.bar:SetStatusBarColor(0.2, 0.8, 0.2, 1)
      SetBarBorderColor(barData, 0.2, 0.8, 0.2, 1)
      barData.valueText:SetTextColor(0.5, 1, 0.5, 1)
    elseif insufficientPower then
      barData.bar:SetStatusBarColor(0.8, 0.2, 0.8, 1)
      SetBarBorderColor(barData, 0.6, 0.2, 0.6, 1)
      barData.valueText:SetTextColor(1, 0.8, 0.2, 1)
    else
      barData.bar:SetStatusBarColor(0.5, 0.5, 0.5, 1)
      SetBarBorderColor(barData, 0.4, 0.4, 0.4, 1)
      barData.valueText:SetTextColor(0.7, 0.7, 0.7, 1)
    end
  end
end

-- ===================================================================
-- ADD/REMOVE BAR FUNCTIONS
-- ===================================================================
function ns.CooldownBars.AddCooldownBar(spellID, instance)
  instance = instance or 1
  local barID = MakeBarID(spellID, instance)
  if ns.CooldownBars.activeCooldowns[barID] then return end
  
  local barIndex = 1
  for i = 1, 500 do
    local inUse = false
    for sid, idx in pairs(ns.CooldownBars.activeCooldowns) do
      if idx == i then inUse = true break end
    end
    if not inUse then barIndex = i break end
  end
  
  if not ns.CooldownBars.bars[barIndex] then
    CreateCooldownBar(barIndex)
  end
  
  ns.CooldownBars.bars[barIndex].spellID = spellID
  ns.CooldownBars.bars[barIndex].instance = instance
  ns.CooldownBars.bars[barIndex].barID = barID
  ns.CooldownBars.activeCooldowns[barID] = barIndex
  UpdateCooldownBar(ns.CooldownBars.bars[barIndex])
  
  -- Apply saved settings (use instance-aware barType key)
  local barTypeKey = GetBarTypeKey("cooldown", instance)
  C_Timer.After(0.01, function()
    ns.CooldownBars.ApplyBarSettings(spellID, barTypeKey)
  end)
  
  -- Save immediately to persist across character switches
  ns.CooldownBars.SaveBarConfig()
  
  Log("Added cooldown bar: " .. (C_Spell.GetSpellName(spellID) or spellID) .. " (instance " .. instance .. ")")
end

function ns.CooldownBars.RemoveCooldownBar(spellID, instance)
  instance = instance or 1
  local barID = MakeBarID(spellID, instance)
  local barIndex = ns.CooldownBars.activeCooldowns[barID]
  if not barIndex then return end
  
  local barData = ns.CooldownBars.bars[barIndex]
  if barData then
    barData.frame:Hide()
    -- Hide FREE text frames (parented to UIParent, won't auto-hide)
    if barData.durationTextFrame then
      barData.durationTextFrame:Hide()
      barData.durationTextFrame:EnableMouse(false)
    end
    if barData.readyTextFrame then
      barData.readyTextFrame:Hide()
      barData.readyTextFrame:EnableMouse(false)
    end
    barData.spellID = nil
    barData.instance = nil
    barData.barID = nil
  end
  
  ns.CooldownBars.activeCooldowns[barID] = nil
  
  -- Wipe settings entirely so a new bar starts fresh with defaults
  local barTypeKey = GetBarTypeKey("cooldown", instance)
  if ns.db and ns.db.char and ns.db.char.cooldownBarConfigs
     and ns.db.char.cooldownBarConfigs[spellID] then
    ns.db.char.cooldownBarConfigs[spellID][barTypeKey] = nil
    -- Clean up the spell entry if it's now empty
    local hasAny = false
    for _ in pairs(ns.db.char.cooldownBarConfigs[spellID]) do hasAny = true; break end
    if not hasAny then
      ns.db.char.cooldownBarConfigs[spellID] = nil
    end
  end
  
  -- Save immediately to persist removal across character switches
  ns.CooldownBars.SaveBarConfig()
  
  Log("Removed cooldown bar: " .. spellID .. " (instance " .. instance .. ")")
end

function ns.CooldownBars.AddChargeBar(spellID, instance)
  instance = instance or 1
  local barID = MakeBarID(spellID, instance)
  if ns.CooldownBars.activeCharges[barID] then return end
  
  local spellName = C_Spell.GetSpellName(spellID)
  local spellTexture = C_Spell.GetSpellTexture(spellID)
  local chargeInfo = C_Spell.GetSpellCharges(spellID)
  
  -- FIX: Don't return early if spell isn't available in current spec
  -- The bar should persist and become active when spec changes
  -- If chargeInfo is nil, we still create the bar but mark it as "spec unavailable"
  local isCurrentlyAvailable = chargeInfo ~= nil
  
  -- Get maxCharges (non-secret since patch 12.0.1)
  local maxCharges = 2  -- Default for charge spells
  if chargeInfo and chargeInfo.maxCharges then
    maxCharges = chargeInfo.maxCharges
  end
  
  -- If no spell name, try to get it from spell info (works even for unavailable spells)
  if not spellName then
    local spellInfo = C_Spell.GetSpellInfo(spellID)
    spellName = spellInfo and spellInfo.name or ("Spell " .. spellID)
  end
  
  -- If no texture, use question mark (spell may become available later)
  if not spellTexture then
    spellTexture = "Interface\\Icons\\INV_Misc_QuestionMark"
  end
  
  local barIndex = 1
  for i = 1, 500 do
    local inUse = false
    for sid, idx in pairs(ns.CooldownBars.activeCharges) do
      if idx == i then inUse = true break end
    end
    if not inUse then barIndex = i break end
  end
  
  if not ns.CooldownBars.chargeBars[barIndex] then
    CreateChargeBar(barIndex)
  end
  
  local barData = ns.CooldownBars.chargeBars[barIndex]
  if not barData then
    Log("ERROR: barData is nil after CreateChargeBar for spellID " .. spellID)
    return
  end
  
  barData.spellID = spellID
  barData.maxCharges = maxCharges
  barData.isCurrentlyAvailable = isCurrentlyAvailable  -- Track availability state
  barData.instance = instance
  barData.barID = barID
  -- Note: cooldownDuration is secret, stored in cachedChargeInfo instead
  
  -- Reset optimization state for new spell
  barData.cachedChargeDurObj = nil
  barData.lastUsableState = nil
  barData.cachedChargeInfo = nil
  barData.needsChargeRefresh = true
  barData.needsDurationRefresh = true
  
  barData.icon:SetTexture(ResolveIconOverride(spellID, "charge") or spellTexture)
  barData.nameText:SetText(spellName)
  barData.maxText:SetText("/" .. barData.maxCharges)
  
  -- Show bar (visibility will be controlled by spec check in UpdateChargeBar)
  barData.frame:Show()
  ns.CooldownBars.activeCharges[barID] = barIndex
  
  local barTypeKey = GetBarTypeKey("charge", instance)
  C_Timer.After(0.01, function()
    -- Create per-charge slots with default dimensions (160 wide, 12 tall)
    CreateChargeSlots(barData, barData.maxCharges, 160, 12)
    -- Apply saved settings (will recreate slots with proper dimensions)
    ns.CooldownBars.ApplyBarSettings(spellID, barTypeKey)
    
    -- If spell not available, hide the bar (will show when spec changes)
    if not isCurrentlyAvailable then
      barData.frame:Hide()
      Log("Charge bar created but hidden (spell unavailable): " .. (spellName or spellID))
    end
  end)
  
  -- Save immediately to persist across character switches
  ns.CooldownBars.SaveBarConfig()
  
  Log("Added charge bar: " .. (spellName or spellID) .. " (instance " .. instance .. ")" .. (isCurrentlyAvailable and "" or " (currently unavailable)"))
end

function ns.CooldownBars.RemoveChargeBar(spellID, instance)
  instance = instance or 1
  local barID = MakeBarID(spellID, instance)
  local barIndex = ns.CooldownBars.activeCharges[barID]
  if not barIndex then return end
  
  local barData = ns.CooldownBars.chargeBars[barIndex]
  if barData then
    barData.frame:Hide()
    -- Hide FREE text frames (parented to UIParent, won't auto-hide)
    if barData.stackTextFrame then
      barData.stackTextFrame:Hide()
      barData.stackTextFrame:EnableMouse(false)
    end
    if barData.timerTextFrame then
      barData.timerTextFrame:Hide()
      barData.timerTextFrame:EnableMouse(false)
    end
    barData.spellID = nil
    barData.instance = nil
    barData.barID = nil
  end
  
  ns.CooldownBars.activeCharges[barID] = nil
  
  -- Wipe settings entirely so a new bar starts fresh with defaults
  local barTypeKey = GetBarTypeKey("charge", instance)
  if ns.db and ns.db.char and ns.db.char.cooldownBarConfigs
     and ns.db.char.cooldownBarConfigs[spellID] then
    ns.db.char.cooldownBarConfigs[spellID][barTypeKey] = nil
    -- Clean up the spell entry if it's now empty
    local hasAny = false
    for _ in pairs(ns.db.char.cooldownBarConfigs[spellID]) do hasAny = true; break end
    if not hasAny then
      ns.db.char.cooldownBarConfigs[spellID] = nil
    end
  end
  
  -- Save immediately to persist removal across character switches
  ns.CooldownBars.SaveBarConfig()
  
  Log("Removed charge bar: " .. spellID .. " (instance " .. instance .. ")")
end


function ns.CooldownBars.AddResourceBar(spellID)
  if ns.CooldownBars.activeResources[spellID] then return end
  
  local spellName = C_Spell.GetSpellName(spellID)
  local spellTexture = C_Spell.GetSpellTexture(spellID)
  local costInfo = C_Spell.GetSpellPowerCost(spellID)
  
  if not costInfo or #costInfo == 0 then
    Log("No resource cost for: " .. (spellName or spellID))
    return
  end
  
  local barIndex = 1
  for i = 1, 500 do
    local inUse = false
    for sid, idx in pairs(ns.CooldownBars.activeResources) do
      if idx == i then inUse = true break end
    end
    if not inUse then barIndex = i break end
  end
  
  if not ns.CooldownBars.resourceBars[barIndex] then
    CreateResourceBar(barIndex)
  end
  
  local barData = ns.CooldownBars.resourceBars[barIndex]
  barData.spellID = spellID
  barData.powerType = costInfo[1].type
  barData.powerName = costInfo[1].name
  
  local cost = costInfo[1].cost
  if not cost or cost <= 0 then
    cost = costInfo[1].minCost or 0
  end
  if not cost or cost <= 0 then
    cost = UnitPowerMax("player", barData.powerType) or 100
  end
  barData.cost = cost
  
  barData.icon:SetTexture(ResolveIconOverride(spellID, "resource") or spellTexture)
  barData.nameText:SetText(spellName)
  barData.costText:SetText("/ " .. barData.cost)
  barData.bar:SetMinMaxValues(0, barData.cost)
  
  barData.frame:Show()
  ns.CooldownBars.activeResources[spellID] = barIndex
  
  -- Apply saved settings
  C_Timer.After(0.01, function()
    ns.CooldownBars.ApplyBarSettings(spellID, "resource")
  end)
  
  -- Save immediately to persist across character switches
  ns.CooldownBars.SaveBarConfig()
  
  Log("Added resource bar: " .. spellName .. " max=" .. barData.cost)
end

function ns.CooldownBars.RemoveResourceBar(spellID)
  local barIndex = ns.CooldownBars.activeResources[spellID]
  if not barIndex then return end
  
  local barData = ns.CooldownBars.resourceBars[barIndex]
  if barData then
    barData.frame:Hide()
    barData.spellID = nil
  end
  
  ns.CooldownBars.activeResources[spellID] = nil
  
  -- Save immediately to persist removal across character switches
  ns.CooldownBars.SaveBarConfig()
  
  Log("Removed resource bar: " .. spellID)
end

-- ===================================================================
-- UPDATE LOOP
-- ===================================================================
local updateFrame = CreateFrame("Frame")
local updateInterval = 0.1
local timeSinceUpdate = 0

updateFrame:SetScript("OnUpdate", function(self, elapsed)
  timeSinceUpdate = timeSinceUpdate + elapsed
  if timeSinceUpdate < updateInterval then return end
  timeSinceUpdate = 0
  
  -- Update cooldown bars
  for barID, barIndex in pairs(ns.CooldownBars.activeCooldowns) do
    local barData = ns.CooldownBars.bars[barIndex]
    if barData then
      UpdateCooldownBar(barData)
    end
  end
  
  -- Update charge bars
  for barID, barIndex in pairs(ns.CooldownBars.activeCharges) do
    local barData = ns.CooldownBars.chargeBars[barIndex]
    if barData then
      UpdateChargeBar(barData)
    end
  end
  
  -- Update resource bars
  for spellID, barIndex in pairs(ns.CooldownBars.activeResources) do
    local barData = ns.CooldownBars.resourceBars[barIndex]
    if barData then
      UpdateResourceBar(barData)
    end
  end
end)

-- ===================================================================
-- SETTINGS STRUCTURE (matches DB.lua bars[] format)
-- ===================================================================
local LSM = LibStub and LibStub("LibSharedMedia-3.0", true)

-- Default display settings (matches DB.lua bars[].display)
local DISPLAY_DEFAULTS = {
  enabled = true,
  -- For cooldown/resource bars: width/height = frame size
  -- For charge bars: frameWidth/frameHeight = outer frame, width = slots fill width (independent)
  width = 178,                        -- Cooldown bar width / Slots Width for charge bars
  height = 26,                        -- Cooldown bar height
  frameWidth = 250,                   -- Charge bar outer frame width
  frameHeight = 33,                   -- Charge bar outer frame height
  barScale = 1.0,                    -- Multiplies dimensions (not SetScale)
  opacity = 1.0,
  barPadding = 0,
  
  -- Charge bar specific
  chargeDisplayMode = "slots",       -- "slots" = progressive slots, "unified" = single bar (noprog style)
  slotHeight = 25,                   -- Height of charge slot bars
  slotSpacing = 3,                   -- Gap between slots
  slotOffsetX = 0,                   -- Horizontal offset for slots within frame
  slotOffsetY = 0,                   -- Vertical offset for slots within frame
  
  -- Fill/Orientation (matches aura bars)
  texture = "Blizzard",
  barOrientation = "horizontal",    -- "horizontal" or "vertical"
  barReverseFill = false,           -- Reverse fill direction
  durationBarFillMode = "drain",    -- "drain" (shrinks) or "fill" (grows) - for duration bars only
  enableSmoothing = true,           -- Smooth interpolation on bar fill (ExponentialEaseOut)
  useGradient = false,
  
  -- Colors
  barColor = {r = 0.2, g = 0.6, b = 0.2, a = 1},              -- Green bar color
  useDifferentFullColor = false,                               -- No different full color
  fullChargeColor = {r = 0.3, g = 0.8, b = 0.3, a = 1},       -- Brighter green for full charges
  showSlotBackground = true,                                   -- Slot background enabled by default
  slotBackgroundTexture = "Solid",                             -- Slot background texture
  slotBackgroundColor = {r = 0.08, g = 0.08, b = 0.08, a = 1}, -- Charge bar slot background
  
  -- Per-Slot Colors (Charge Bars Only)
  -- When enabled, each charge slot can have its own color
  usePerSlotColors = false,                                    -- Toggle for per-slot coloring
  chargeSlot1Color = {r = 0.8, g = 0.2, b = 0.2, a = 1},      -- Red (1st charge)
  chargeSlot2Color = {r = 0.8, g = 0.8, b = 0.2, a = 1},      -- Yellow (2nd charge)
  chargeSlot3Color = {r = 0.2, g = 0.8, b = 0.2, a = 1},      -- Green (3rd charge)
  chargeSlot4Color = {r = 0.2, g = 0.6, b = 0.8, a = 1},      -- Cyan (4th charge)
  chargeSlot5Color = {r = 0.6, g = 0.2, b = 0.8, a = 1},      -- Purple (5th charge)
  
  -- Slot Borders (Charge Bars Only)
  showSlotBorder = false,                                      -- Show border on each slot
  slotBorderColor = {r = 0, g = 0, b = 0, a = 1},             -- Black slot border
  slotBorderThickness = 1,                                     -- Slot border thickness
  
  -- Dynamic Text Positioning (Charge Bars Only)
  dynamicTextOnSlot = false,                                   -- Show text centered on recharging slot
  dynamicTextOffsetX = 0,                                      -- Fine-tune X offset for dynamic timer text
  dynamicTextOffsetY = 0,                                      -- Fine-tune Y offset for dynamic timer text
  
  -- Background
  showBackground = true,
  backgroundTexture = "Solid",
  backgroundColor = {r = 0.07, g = 0.07, b = 0.07, a = 1},  -- #121212
  
  -- Border (frame border - for charge bars)
  showBorder = true,
  useClassColorBorder = true,                -- Use class colors for border
  borderColor = {r = 0.8, g = 0.6, b = 0.2, a = 1},
  drawnBorderThickness = 1,
  
  -- Bar border (around the actual bar - for cooldown duration bars)
  showBarBorder = false,
  barBorderColor = {r = 0, g = 0, b = 0, a = 1},
  barBorderThickness = 1,
  
  -- Bar background (the background inside the bar itself)
  showBarBackground = true,
  barBackgroundColor = {r = 0.15, g = 0.15, b = 0.15, a = 0.9},
  
  -- Tick marks (for charge bars = dividers, for timer bars = time intervals)
  showTickMarks = false,
  tickThickness = 2,
  tickColor = {r = 0, g = 0, b = 0, a = 0.8},
  tickMarkInterval = 1,  -- Seconds between tick marks (timer bars only)
  
  -- Stack/Charge text (shows charge count)
  showText = true,
  showMaxText = false,                 -- Don't show "/2" max value
  font = "2002 Bold",
  fontSize = 24,
  textColor = {r = 1, g = 1, b = 1, a = 1},  -- White for charge count
  textOutline = "THICKOUTLINE",
  textShadow = false,
  chargeTextAnchor = "CENTER",         -- Anchor for charge count text
  chargeTextOffsetX = -22,
  chargeTextOffsetY = 25,
  
  -- Duration/Timer text (shows recharge time)
  showDuration = true,
  durationFont = "2002 Bold",
  durationFontSize = 15,
  durationColor = {r = 1, g = 1, b = 1, a = 1},  -- White for timer
  durationOutline = "THICKOUTLINE",
  durationShadow = false,
  durationDecimals = 1,
  showDurationWhenReady = false,       -- Don't show timer when ready
  showZeroWhenReady = false,           -- Show "0" instead of hiding timer when ready
  timerTextAnchor = "BOTTOMRIGHT",     -- Anchor for timer text
  timerTextOffsetX = -4,
  timerTextOffsetY = 7,
  
  -- Ready text (cooldown bars only - shows when ready)
  showReadyText = false,
  readyText = "Ready",
  readyColor = {r = 0.3, g = 1, b = 0.3, a = 1},  -- Green for ready
  
  -- Name text
  showName = true,
  nameFont = "2002 Bold",
  nameFontSize = 14,
  nameColor = {r = 1, g = 1, b = 1, a = 1},
  nameOutline = "THICKOUTLINE",
  nameShadow = false,
  nameAnchor = "TOP",
  nameOffsetX = -35,
  nameOffsetY = 4,
  
  -- Bar icon
  showBarIcon = true,
  barIconSize = 29,
  iconBarSpacing = 0,               -- Gap between icon and fill texture (Bar Gap)
  barIconAnchor = "LEFT",           -- Left (Start) position
  barIconShowBorder = false,
  barIconBorderColor = {r = 0, g = 0, b = 0, a = 1},
  iconOffsetX = 0,                  -- Horizontal offset for icon within frame
  iconOffsetY = 0,                  -- Vertical offset for icon within frame
  
  -- Frame Strata options
  -- Valid values: BACKGROUND, LOW, MEDIUM, HIGH, DIALOG, FULLSCREEN, FULLSCREEN_DIALOG, TOOLTIP
  barFrameStrata = "HIGH",         -- Frame strata for the main bar frame (HIGH so it's above most UI)
  barFrameLevel = 10,              -- Frame level within the strata
  -- Per-text strata (all default to same strata, but 3 levels higher than bar textures)
  stackTextStrata = "HIGH",        -- Strata for charge count text
  stackTextLevel = 35,             -- Level for stack text (above border at +23)
  durationTextStrata = "HIGH",     -- Strata for duration/timer text
  durationTextLevel = 35,          -- Level for duration text (above border at +23)
  nameTextStrata = "HIGH",         -- Strata for name text
  nameTextLevel = 35,              -- Level for name text (above border at +23)
  -- Lock toggles for FREE mode dragging
  stackTextLocked = false,         -- When true, FREE text can't be dragged
  durationTextLocked = false,
  nameTextLocked = false,
  -- Frame widths for FREE mode text frames
  stackTextFrameWidth = 80,        -- Width of draggable stack text frame
  durationTextFrameWidth = 60,     -- Width of draggable duration text frame
  
  -- Position
  barMovable = true,
  barPosition = {
    point = "CENTER",
    relPoint = "CENTER",
    x = 0,
    y = 100,
  },
  
  -- Color Thresholds (for duration/recharge countdown)
  -- When remaining time falls below threshold, bar changes to that color
  -- Example: threshold2Value = 10 means "at 10 seconds and below, use threshold2Color"
  durationColorCurveEnabled = false,    -- Master toggle for color thresholds
  durationThresholdAsSeconds = true,    -- true = seconds remaining, false = percentage
  durationThresholdMaxDuration = 30,    -- Used for percentage mode calculation
  -- Threshold 2 (first color change - e.g., 10 seconds = yellow/warning)
  durationThreshold2Enabled = false,
  durationThreshold2Value = 10,         -- Seconds (or %) remaining
  durationThreshold2Color = {r = 0.8, g = 0.8, b = 0, a = 1},  -- Yellow
  -- Threshold 3 (second color change - e.g., 5 seconds = orange)
  durationThreshold3Enabled = false,
  durationThreshold3Value = 5,
  durationThreshold3Color = {r = 1, g = 0.5, b = 0, a = 1},    -- Orange
  -- Threshold 4 (third color change - e.g., 3 seconds = red-orange)
  durationThreshold4Enabled = false,
  durationThreshold4Value = 3,
  durationThreshold4Color = {r = 1, g = 0.3, b = 0, a = 1},    -- Red-Orange
  -- Threshold 5 (final color change - e.g., 1 second = red/urgent)
  durationThreshold5Enabled = false,
  durationThreshold5Value = 1,
  durationThreshold5Color = {r = 1, g = 0, b = 0, a = 1},      -- Red
}

-- Expose for DataRepair compaction (strips/restores defaults on logout/login)
ns.CooldownBars.DISPLAY_DEFAULTS = DISPLAY_DEFAULTS

-- Preset variations
local PRESETS = {
  simple = {
    -- Simple style: Just slot bars, no frame, no name, minimal
    width = 180,
    height = 22,
    frameWidth = 180,                                        -- Match slots width (no extra frame)
    frameHeight = 22,                                        -- Match slots height (no extra frame)
    barPadding = 0,                                          -- No padding around slots
    showBorder = false,                                      -- No outer frame border
    drawnBorderThickness = 0,
    borderColor = {r = 0.3, g = 0.3, b = 0.3, a = 0},       -- Transparent
    useGradient = false,
    showBarIcon = false,                                     -- No icon
    barColor = {r = 0.3, g = 0.6, b = 0.9, a = 1},          -- Blue
    showBackground = false,                                  -- No outer frame background
    backgroundTexture = "Solid",
    backgroundColor = {r = 0, g = 0, b = 0, a = 0.8},         -- Dark with visible alpha
    showName = false,                                        -- No name text
    nameFontSize = 11,
    nameColor = {r = 1, g = 1, b = 1, a = 1},
    showDuration = true,
    durationFontSize = 12,
    durationColor = {r = 1, g = 1, b = 1, a = 1},           -- White timer
    durationBarFillMode = "fill",                            -- Fill mode for charge bars
    showReadyText = false,
    readyText = "Ready",
    readyColor = {r = 0.3, g = 1, b = 0.3, a = 1},          -- Green
    -- Charge bar specifics
    chargeDisplayMode = "slots",                             -- Progressive slot-based display
    slotHeight = 22,
    slotSpacing = 2,
    showTickMarks = false,
    showText = true,
    textColor = {r = 1, g = 1, b = 1, a = 1},
    -- Slot borders ON by default for simple
    showSlotBorder = true,
    slotBorderColor = {r = 0, g = 0, b = 0, a = 1},         -- Black
    slotBorderThickness = 1,
    -- Slot background ON for simple
    showSlotBackground = true,
    slotBackgroundTexture = "Solid",
    slotBackgroundColor = {r = 0.08, g = 0.08, b = 0.08, a = 1},
    -- Dynamic text positioning
    dynamicTextOnSlot = true,                                -- Text follows recharging slot
  },
  arcui = {
    -- ArcUI style: CD Charges default settings
    -- Frame dimensions
    width = 178,                         -- Slots Width
    height = 26,
    frameWidth = 250,
    frameHeight = 33,
    barScale = 1.0,
    opacity = 1.0,
    
    -- Border
    showBorder = true,
    useClassColorBorder = true,              -- Use class colors
    drawnBorderThickness = 1,
    borderColor = {r = 0.8, g = 0.6, b = 0.2, a = 1},
    
    -- Fill
    texture = "Blizzard",
    useGradient = false,
    
    -- Colors
    barColor = {r = 0.2, g = 0.6, b = 0.2, a = 1},      -- Green bar color
    useDifferentFullColor = false,
    fullChargeColor = {r = 0.3, g = 0.8, b = 0.3, a = 1},
    showSlotBackground = true,
    slotBackgroundTexture = "Solid",
    slotBackgroundColor = {r = 0.08, g = 0.08, b = 0.08, a = 1},
    
    -- Background
    showBackground = true,
    backgroundTexture = "Solid",
    backgroundColor = {r = 0.07, g = 0.07, b = 0.07, a = 1},  -- #121212
    
    -- Bar Icon
    showBarIcon = true,
    barIconSize = 29,
    iconBarSpacing = 0,                  -- Bar Gap = 0
    barIconAnchor = "LEFT",              -- Left (Start)
    barIconShowBorder = false,
    
    -- Stack/Charge text
    showText = true,
    showMaxText = false,
    font = "2002 Bold",
    fontSize = 24,
    textColor = {r = 1, g = 1, b = 1, a = 1},       -- White
    textOutline = "THICKOUTLINE",
    textShadow = false,
    chargeTextAnchor = "CENTER",
    chargeTextOffsetX = -22,
    chargeTextOffsetY = 25,
    stackTextStrata = "HIGH",
    stackTextLevel = 35,
    
    -- Duration text
    showDuration = true,
    durationFont = "2002 Bold",
    durationFontSize = 15,
    durationColor = {r = 1, g = 1, b = 1, a = 1},   -- White
    durationOutline = "THICKOUTLINE",
    durationShadow = false,
    durationDecimals = 1,
    durationBarFillMode = "fill",                    -- Fill mode for charge bars
    showDurationWhenReady = false,
    timerTextAnchor = "BOTTOMRIGHT",
    timerTextOffsetX = -4,
    timerTextOffsetY = 7,
    durationTextStrata = "HIGH",
    durationTextLevel = 35,
    
    -- Ready text
    showReadyText = false,
    readyText = "Ready",
    readyColor = {r = 0.3, g = 1, b = 0.3, a = 1},
    
    -- Name text
    showName = true,
    nameFont = "2002 Bold",
    nameFontSize = 14,
    nameColor = {r = 1, g = 1, b = 1, a = 1},
    nameOutline = "THICKOUTLINE",
    nameShadow = false,
    nameAnchor = "TOP",
    nameOffsetX = -35,
    nameOffsetY = 4,
    nameTextStrata = "HIGH",
    nameTextLevel = 35,
    
    -- Charge bar specifics
    chargeDisplayMode = "slots",         -- Progressive slot-based display
    slotHeight = 25,
    slotSpacing = 3,
    slotOffsetX = 20,                    -- Push slots right to make room for icon on left
    slotOffsetY = 0,
    showTickMarks = false,
  },
  noprog = {
    -- No Prog style: Classic ArcUI aura bar style (like legacy cooldownBars)
    -- Single solid bar with tick marks for charge divisions
    -- This style mimics the original cooldownBars from ArcUI_Display
    width = 200,
    height = 20,
    frameWidth = 200,
    frameHeight = 20,
    showBorder = true,
    drawnBorderThickness = 2,
    borderColor = {r = 0, g = 0, b = 0, a = 1},
    useGradient = false,
    showBarIcon = true,
    barIconSize = 20,
    barIconAnchor = "LEFT",
    barIconShowBorder = true,
    barIconBorderColor = {r = 0, g = 0, b = 0, a = 1},
    barColor = {r = 0.2, g = 0.8, b = 1, a = 1},      -- Cyan (classic ArcUI)
    useDifferentFullColor = false,
    backgroundColor = {r = 0.2, g = 0.2, b = 0.2, a = 0.8},
    showName = false,
    showDuration = false,
    showReadyText = false,
    -- Charge bar specifics - unified bar with tick marks
    chargeDisplayMode = "unified",   -- Single bar, not progressive slots
    slotHeight = 20,
    slotSpacing = 0,
    showTickMarks = true,
    tickThickness = 1,
    tickColor = {r = 0, g = 0, b = 0, a = 1},
    showText = true,
    fontSize = 18,
    textColor = {r = 1, g = 1, b = 1, a = 1},
    textAnchor = "CENTER",
  },
}

-- Helper to deep copy a table
local function DeepCopy(orig)
  if type(orig) ~= "table" then return orig end
  local copy = {}
  for k, v in pairs(orig) do
    if type(v) == "table" then
      copy[k] = DeepCopy(v)
    else
      copy[k] = v
    end
  end
  return copy
end

-- Get or create cooldown bar config (matches ns.API.GetBarConfig pattern)
-- barType can be "cooldown", "charge", "resource", or instance-suffixed like "cooldown_2", "charge_3"
function ns.CooldownBars.GetBarConfig(spellID, barType)
  if not ns.db or not ns.db.char then return nil end
  
  -- Ensure structure exists
  ns.db.char.cooldownBarConfigs = ns.db.char.cooldownBarConfigs or {}
  ns.db.char.cooldownBarConfigs[spellID] = ns.db.char.cooldownBarConfigs[spellID] or {}
  
  local configs = ns.db.char.cooldownBarConfigs[spellID]
  local baseType = GetBaseBarType(barType)
  
  if not configs[barType] then
    -- Create default config structure matching DB.lua format
    configs[barType] = {
      tracking = {
        enabled = true,
        spellID = spellID,
        barType = barType,  -- "cooldown", "charge", "cooldown_2", etc.
        baseBarType = baseType,  -- Always the base: "cooldown", "charge", "resource"
        preset = "arcui",   -- "simple" or "arcui" - ArcUI style is default
      },
      display = DeepCopy(DISPLAY_DEFAULTS),
      behavior = {
        hideWhen = {},
        hideWhenReady = false,
        showOnSpecs = { GetSpecialization() or 1 },  -- Default to current spec only
      },
    }
    
    -- Apply preset defaults
    local preset = PRESETS.arcui
    for k, v in pairs(preset) do
      if type(v) == "table" then
        configs[barType].display[k] = DeepCopy(v)
      else
        configs[barType].display[k] = v
      end
    end
    
    -- Adjust defaults based on BASE bar type
    if baseType == "charge" then
      -- Charge bar defaults are now in PRESETS.arcui
      -- No additional overrides needed
    elseif baseType == "cooldown" then
      -- Cooldown duration bars: charge text positioned on left side of bar
      configs[barType].display.chargeTextAnchor = "LEFT"
      configs[barType].display.chargeTextOffsetX = 4
      configs[barType].display.chargeTextOffsetY = 0
      -- Name text centered with no offset
      configs[barType].display.nameAnchor = "CENTER"
      configs[barType].display.nameOffsetX = 0
      configs[barType].display.nameOffsetY = 0
    elseif baseType == "resource" then
      configs[barType].display.barColor = {r = 0.8, g = 0.2, b = 0.8, a = 1}
    end
  end
  
  -- Ensure behavior.showOnSpecs exists for older configs
  if not configs[barType].behavior then
    configs[barType].behavior = {}
  end
  if not configs[barType].behavior.showOnSpecs then
    configs[barType].behavior.showOnSpecs = {}
  end
  
  return configs[barType]
end

-- Apply preset to a bar
function ns.CooldownBars.ApplyPreset(spellID, barType, presetName)
  local cfg = ns.CooldownBars.GetBarConfig(spellID, barType)
  if not cfg then return end
  
  local preset = PRESETS[presetName]
  if not preset then return end
  
  cfg.tracking.preset = presetName
  
  for k, v in pairs(preset) do
    if type(v) == "table" then
      cfg.display[k] = DeepCopy(v)
    else
      cfg.display[k] = v
    end
  end
  
  ns.CooldownBars.ApplyAppearance(spellID, barType)
end

-- Get available preset names for dropdown
function ns.CooldownBars.GetPresetNames()
  return {
    ["simple"] = "Simple",
    ["arcui"] = "ArcUI",
  }
end

-- Get current preset for a bar
function ns.CooldownBars.GetPreset(spellID, barType)
  local cfg = ns.CooldownBars.GetBarConfig(spellID, barType)
  if cfg and cfg.tracking and cfg.tracking.preset then
    return cfg.tracking.preset
  end
  return "arcui"  -- Default
end

-- Check if bar should show for current spec (matches TrackingOptions pattern)
function ns.CooldownBars.ShouldShowForCurrentSpec(spellID, barType)
  local cfg = ns.CooldownBars.GetBarConfig(spellID, barType)
  if not cfg then return true end  -- No config = show

  -- Force show override bypasses all spec/talent filtering
  if cfg.behavior and cfg.behavior.forceShow then return true end

  -- Check spec conditions
  local showOnSpecs = cfg.behavior and cfg.behavior.showOnSpecs
  if showOnSpecs and #showOnSpecs > 0 then
    local currentSpec = GetSpecialization() or 1
    local specAllowed = false
    for _, spec in ipairs(showOnSpecs) do
      if spec == currentSpec then
        specAllowed = true
        break
      end
    end
    if not specAllowed then
      return false
    end
  end
  
  -- Check talent conditions
  if cfg.behavior and cfg.behavior.talentConditions and #cfg.behavior.talentConditions > 0 then
    if ns.TalentPicker and ns.TalentPicker.CheckTalentConditions then
      local matchMode = cfg.behavior.talentMatchMode or "all"
      if not ns.TalentPicker.CheckTalentConditions(cfg.behavior.talentConditions, matchMode) then
        return false
      end
    end
  end
  
  return true
end

-- Check if timer bar should show (spec + talent conditions)
function ns.CooldownBars.ShouldShowForTimer(timerID)
  local cfg = ns.CooldownBars.GetTimerConfig(timerID)
  if not cfg then return true end  -- No config = show
  
  -- Check spec conditions
  local showOnSpecs = cfg.behavior and cfg.behavior.showOnSpecs
  if showOnSpecs and #showOnSpecs > 0 then
    local currentSpec = GetSpecialization() or 1
    local specAllowed = false
    for _, spec in ipairs(showOnSpecs) do
      if spec == currentSpec then
        specAllowed = true
        break
      end
    end
    if not specAllowed then
      return false
    end
  end
  
  -- Check talent conditions
  if cfg.behavior and cfg.behavior.talentConditions and #cfg.behavior.talentConditions > 0 then
    if ns.TalentPicker and ns.TalentPicker.CheckTalentConditions then
      local matchMode = cfg.behavior.talentMatchMode or "all"
      if not ns.TalentPicker.CheckTalentConditions(cfg.behavior.talentConditions, matchMode) then
        return false
      end
    end
  end
  
  return true
end

-- Update bar visibility when spec changes - just shows/hides, doesn't destroy
function ns.CooldownBars.UpdateBarVisibilityForSpec()
  local currentSpec = GetSpecialization() or 1
  Log("UpdateBarVisibilityForSpec: spec " .. currentSpec)
  
  -- Update cooldown bars
  for barID, barIndex in pairs(ns.CooldownBars.activeCooldowns) do
    local spellID, instance = ParseBarID(barID)
    local barTypeKey = GetBarTypeKey("cooldown", instance)
    local barData = ns.CooldownBars.bars[barIndex]
    if barData and barData.frame then
      local shouldShow = ns.CooldownBars.ShouldShowForCurrentSpec(spellID, barTypeKey)
      barData.hiddenBySpec = not shouldShow  -- Flag for update functions
      -- Trigger update which handles preview mode logic
      UpdateCooldownBar(barData)
    end
  end
  
  -- Update charge bars
  for barID, barIndex in pairs(ns.CooldownBars.activeCharges) do
    local spellID, instance = ParseBarID(barID)
    local barTypeKey = GetBarTypeKey("charge", instance)
    local barData = ns.CooldownBars.chargeBars[barIndex]
    if barData and barData.frame then
      local shouldShow = ns.CooldownBars.ShouldShowForCurrentSpec(spellID, barTypeKey)
      barData.hiddenBySpec = not shouldShow  -- Flag for update functions
      
      -- Re-query charge info (spell may have become available/unavailable with spec change)
      local chargeInfo = C_Spell.GetSpellCharges(spellID)
      local wasAvailable = barData.isCurrentlyAvailable
      barData.isCurrentlyAvailable = chargeInfo ~= nil
      
      -- If spell just became available, update bar data
      if chargeInfo and not wasAvailable then
        Log("Charge spell became available: " .. spellID)
        -- Update texture/name if they were placeholder
        local spellName = C_Spell.GetSpellName(spellID)
        local spellTexture = C_Spell.GetSpellTexture(spellID)
        if spellName then barData.nameText:SetText(spellName) end
        if spellTexture then barData.icon:SetTexture(ResolveIconOverride(spellID, "charge") or spellTexture) end
        barData.needsChargeRefresh = true
        barData.needsDurationRefresh = true
      end
      
      -- Update max charges if spec changed
      if chargeInfo then
        local newMax = chargeInfo.maxCharges or barData.maxCharges or 2
        local oldMax = barData.maxCharges
        barData.maxCharges = newMax
        barData.maxText:SetText("/" .. barData.maxCharges)
        
        if oldMax and oldMax ~= newMax then
          Log("Charge count changed for " .. spellID .. ": " .. (oldMax or 0) .. " -> " .. barData.maxCharges)
          C_Timer.After(0.01, function()
            ns.CooldownBars.ApplyAppearance(spellID, barTypeKey)
          end)
        end
      end
      
      -- Trigger update which handles preview mode logic. Call unconditionally:
      -- UpdateChargeBar itself hides bars that can't render (no slots / spell
      -- unavailable on this spec), so the old slots-only guard would strand an
      -- unavailable bar on screen as an empty black frame.
      barData.needsChargeRefresh = true
      UpdateChargeBar(barData)
    end
  end
  
  -- Update resource bars
  for spellID, barIndex in pairs(ns.CooldownBars.activeResources) do
    local barData = ns.CooldownBars.resourceBars[barIndex]
    if barData and barData.frame then
      local shouldShow = ns.CooldownBars.ShouldShowForCurrentSpec(spellID, "resource")
      barData.hiddenBySpec = not shouldShow  -- Flag for update functions
      -- Trigger update which handles preview mode logic
      UpdateResourceBar(barData)
    end
  end
  
  -- Update timer bars
  for timerID, barIndex in pairs(ns.CooldownBars.activeTimers) do
    local barData = ns.CooldownBars.timerBars[barIndex]
    if barData and barData.frame then
      local shouldShow = ns.CooldownBars.ShouldShowForTimer(timerID)
      local wasHidden = barData.hiddenByTalent
      barData.hiddenByTalent = not shouldShow  -- Flag for update functions
      
      -- If options panel is open, always refresh via ApplyAppearance for preview mode
      if IsOptionsPanelOpen() then
        ns.CooldownBars.ApplyAppearance(timerID, "timer")
      elseif not shouldShow then
        barData.frame:Hide()
        -- Hide ALL FREE text frames (parented to UIParent, won't auto-hide)
        if barData.nameTextFrame then
          barData.nameTextFrame:Hide()
        end
        if barData.durationTextFrame then
          barData.durationTextFrame:Hide()
        end
        if barData.readyTextFrame then
          barData.readyTextFrame:Hide()
        end
      elseif wasHidden then
        -- Was hidden by talent, now should show - refresh appearance
        ns.CooldownBars.ApplyAppearance(timerID, "timer")
      end
    end
  end
  
  -- Also refresh max charges using arc detectors (catches talent changes)
  C_Timer.After(0.1, function()
    if ns.CooldownBars.RefreshAllChargeBarMaxCharges then
      ns.CooldownBars.RefreshAllChargeBarMaxCharges()
    end
  end)
  
  Log("UpdateBarVisibilityForSpec complete")
end

-- Alias for compatibility
ns.CooldownBars.RefreshBarsForSpec = ns.CooldownBars.UpdateBarVisibilityForSpec

-- Helper for outline flags (matches Display.lua)
local function GetOutlineFlag(outlineSetting)
  if outlineSetting == "NONE" or outlineSetting == "" then
    return ""
  elseif outlineSetting == "OUTLINE" then
    return "OUTLINE"
  elseif outlineSetting == "THICKOUTLINE" then
    return "THICKOUTLINE"
  elseif outlineSetting == "MONOCHROME" then
    return "MONOCHROME"
  else
    return "THICKOUTLINE"
  end
end

-- Helper for text shadow (matches Display.lua)
local function ApplyTextShadow(fontString, enabled)
  if enabled then
    fontString:SetShadowColor(0, 0, 0, 1)
    fontString:SetShadowOffset(1, -1)
  else
    fontString:SetShadowOffset(0, 0)
  end
end

-- Helper to get texture path (for statusbars/fills)
local function GetTexturePath(textureName)
  if LSM then
    local path = LSM:Fetch("statusbar", textureName)
    if path then return path end
  end
  if textureName == "Blizzard" then
    return "Interface\\TargetingFrame\\UI-StatusBar"
  elseif textureName == "Smooth" then
    return "Interface\\Buttons\\WHITE8x8"
  end
  return "Interface\\TargetingFrame\\UI-StatusBar"
end

-- Helper to get background texture path (for frame backgrounds)
local function GetBackgroundTexturePath(textureName)
  if not textureName or textureName == "Solid" then
    return "Interface\\Buttons\\WHITE8x8"
  end
  if LSM then
    local path = LSM:Fetch("background", textureName)
    if path then return path end
  end
  return "Interface\\Buttons\\WHITE8x8"
end

-- Helper to convert custom anchor names to valid WoW anchor points
local function GetValidAnchor(anchor)
  local anchorMap = {
    -- Custom names to valid WoW anchors
    ["CENTERLEFT"] = "LEFT",
    ["CENTERRIGHT"] = "RIGHT",
    ["OUTERTOP"] = "TOP",
    ["OUTERBOTTOM"] = "BOTTOM",
    ["OUTERLEFT"] = "LEFT",
    ["OUTERRIGHT"] = "RIGHT",
    ["OUTERCENTERLEFT"] = "LEFT",
    ["OUTERCENTERRIGHT"] = "RIGHT",
    ["OUTERTOPLEFT"] = "TOPLEFT",
    ["OUTERTOPRIGHT"] = "TOPRIGHT",
    ["OUTERBOTTOMLEFT"] = "BOTTOMLEFT",
    ["OUTERBOTTOMRIGHT"] = "BOTTOMRIGHT",
    -- FREE is handled specially - don't pass to SetPoint
    ["FREE"] = nil,
  }
  return anchorMap[anchor] or anchor
end

-- ===================================================================
-- APPLY APPEARANCE (matches Display.lua pattern)
-- ===================================================================
function ns.CooldownBars.ApplyAppearance(spellID, barType)
  local cfg = ns.CooldownBars.GetBarConfig(spellID, barType)
  if not cfg then return end
  
  local display = cfg.display
  local barData = nil
  local baseType = GetBaseBarType(barType)
  
  -- Get instance from barType suffix (e.g. "cooldown_2" -> instance 2)
  local _, inst = barType:match("^(%a+)_(%d+)$")
  local instance = inst and tonumber(inst) or 1
  local barID = MakeBarID(spellID, instance)
  
  -- CRITICAL: Normalize barType to base type for all downstream checks
  -- "charge_2" -> "charge", "cooldown_3" -> "cooldown", etc.
  -- The instance-aware key was only needed for config lookup above
  barType = baseType
  
  -- Get the bar frame data using barID
  if baseType == "cooldown" then
    local barIndex = ns.CooldownBars.activeCooldowns[barID]
    if barIndex then barData = ns.CooldownBars.bars[barIndex] end
  elseif baseType == "charge" then
    local barIndex = ns.CooldownBars.activeCharges[barID]
    if barIndex then barData = ns.CooldownBars.chargeBars[barIndex] end
  elseif baseType == "resource" then
    local barIndex = ns.CooldownBars.activeResources[spellID]
    if barIndex then barData = ns.CooldownBars.resourceBars[barIndex] end
  elseif barType == "timer" then
    -- Timer bars: spellID parameter is actually a timerID
    local barIndex = ns.CooldownBars.activeTimers[spellID]
    if barIndex then barData = ns.CooldownBars.timerBars[barIndex] end
  end
  
  if not barData or not barData.frame then return end
  
  local frame = barData.frame
  local isVertical = (display.barOrientation == "vertical")
  
  -- Update stored isVertical for charge slot updates
  barData.isVertical = isVertical
  
  -- ═══════════════════════════════════════════════════════════════
  -- SCALE - Apply to SIZE instead of SetScale() to prevent position drift
  -- (Same pattern as ArcUI_Display.lua aura bars)
  -- ═══════════════════════════════════════════════════════════════
  local scale = display.barScale or 1.0
  -- NOTE: We do NOT use SetScale() - it causes position drift when scale changes
  -- Instead, we multiply all dimensions by scale below
  
  -- ═══════════════════════════════════════════════════════════════
  -- FRAME STRATA - Set bar frame strata (default HIGH)
  -- ═══════════════════════════════════════════════════════════════
  local barStrata = display.barFrameStrata or "HIGH"
  frame:SetFrameStrata(barStrata)
  local barLevel = display.barFrameLevel or 10
  frame:SetFrameLevel(barLevel)
  
  -- Refresh border frame level to stay above bar content (matches aura bar behavior)
  if barData.barBorderFrame then
    barData.barBorderFrame:SetFrameStrata(barStrata)
    barData.barBorderFrame:SetFrameLevel(barLevel + 23)
  end
  
  if barType == "charge" then
    -- CRITICAL: Always refresh maxCharges from API (may have changed with spec/talents)
    local chargeInfo = C_Spell.GetSpellCharges(barData.spellID)
    if chargeInfo then
      if chargeInfo.maxCharges then
        barData.maxCharges = chargeInfo.maxCharges
      end
      if barData.maxText and barData.maxCharges then
        barData.maxText:SetText("/" .. barData.maxCharges)
      end
      if barData.stackMaxText and barData.maxCharges then
        barData.stackMaxText:SetText("/" .. barData.maxCharges)
      end
    end
    
    -- Base dimensions (before scale)
    local iconSize = (display.barIconSize or 30) * scale
    local padding = (display.barPadding or 0) * scale
    local slotHeight = (display.slotHeight or 14) * scale  -- Thickness of each slot bar
    local slotSpacing = (display.slotSpacing or 3) * scale
    local slotsWidth = (display.width or 100) * scale      -- Width of the slot fills (independent)
    
    -- Frame dimensions are independent of slots (like frameHeight)
    local frameWidth = (display.frameWidth or 200) * scale
    local frameHeight = (display.frameHeight or 38) * scale
    
    -- Size - SWAP width and height for vertical bars (SAME AS AURA BARS)
    if isVertical then
      frame:SetSize(frameHeight, frameWidth)  -- Swap dimensions!
    else
      frame:SetSize(frameWidth, frameHeight)  -- Normal horizontal
    end
    
    -- Icon positioning - supports LEFT, RIGHT, TOP, BOTTOM anchors
    local iconAnchor = display.barIconAnchor or "LEFT"
    local iconBarSpacing = (display.iconBarSpacing or 0) * scale  -- Bar Gap
    local iconOffsetX = display.iconOffsetX or 0
    local iconOffsetY = display.iconOffsetY or 0
    
    if barData.icon then
      barData.icon:SetSize(iconSize, iconSize)
      barData.icon:ClearAllPoints()
      
      if iconAnchor == "TOP" then
        -- Icon at top
        barData.icon:SetPoint("TOP", frame, "TOP", iconOffsetX, -iconBarSpacing + iconOffsetY)
      elseif iconAnchor == "BOTTOM" then
        -- Icon at bottom
        barData.icon:SetPoint("BOTTOM", frame, "BOTTOM", iconOffsetX, iconBarSpacing + iconOffsetY)
      elseif iconAnchor == "RIGHT" then
        -- Icon at right
        barData.icon:SetPoint("RIGHT", frame, "RIGHT", -iconBarSpacing + iconOffsetX, iconOffsetY)
      else
        -- Icon at left (default)
        barData.icon:SetPoint("LEFT", frame, "LEFT", iconBarSpacing + iconOffsetX, iconOffsetY)
      end
      
      -- Icon border (background behind icon)
      if barData.iconBorder then
        local borderPadding = 2  -- How much bigger the border is than the icon
        barData.iconBorder:SetSize(iconSize + borderPadding * 2, iconSize + borderPadding * 2)
        barData.iconBorder:ClearAllPoints()
        barData.iconBorder:SetPoint("CENTER", barData.icon, "CENTER", 0, 0)
        
        if display.barIconShowBorder then
          local bc = display.barIconBorderColor or {r = 0, g = 0, b = 0, a = 1}
          barData.iconBorder:SetColorTexture(bc.r, bc.g, bc.b, bc.a)
          barData.iconBorder:Show()
        else
          barData.iconBorder:Hide()
        end
      end
    end
    
    -- Slots container positioning - relative to icon with Bar Gap support
    -- Also supports slot offset for positioning within frame
    local slotOffsetX = display.slotOffsetX or 0
    local slotOffsetY = display.slotOffsetY or 0
    
    if barData.slotsContainer then
      barData.slotsContainer:ClearAllPoints()
      -- Always anchor slots to frame CENTER with offsets
      -- For vertical mode, swap offsets so X offset becomes Y and vice versa
      if isVertical then
        -- Swap offsets for vertical: X becomes Y, Y becomes X
        barData.slotsContainer:SetPoint("CENTER", frame, "CENTER", slotOffsetY, slotOffsetX)
        -- Container is narrow and tall for vertical (swapped)
        barData.slotsContainer:SetSize(slotHeight, slotsWidth)
      else
        barData.slotsContainer:SetPoint("CENTER", frame, "CENTER", slotOffsetX, slotOffsetY)
        barData.slotsContainer:SetSize(slotsWidth, slotHeight)
      end
    end
    
    -- Position name text (using container frame for independent frame level)
    local nameContainer = barData.nameTextContainer
    if nameContainer and barData.nameText then
      nameContainer:ClearAllPoints()
      local nameOffsetX = display.nameOffsetX or 0
      local nameOffsetY = display.nameOffsetY or 0
      local nameAnchor = display.nameAnchor or (isVertical and "TOP" or "BOTTOMLEFT")
      local validAnchor = GetValidAnchor(nameAnchor)
      
      if validAnchor then
        if isVertical then
          -- Vertical: name at top (was at bottom when horizontal)
          nameContainer:SetPoint("BOTTOM", frame, "TOP", nameOffsetX, 2 + nameOffsetY)
          nameContainer:SetSize(frameHeight - 4, 20)  -- Use swapped width
          barData.nameText:SetJustifyH("CENTER")
        else
          -- Map anchor to appropriate point on slots container
          if nameAnchor == "TOPLEFT" or nameAnchor == "TOP" or nameAnchor == "TOPRIGHT" then
            if barData.slotsContainer then
              nameContainer:SetPoint("BOTTOMLEFT", barData.slotsContainer, "TOPLEFT", nameOffsetX, 2 + nameOffsetY)
            else
              nameContainer:SetPoint("TOPLEFT", frame, "TOPLEFT", padding + nameOffsetX, -2 + nameOffsetY)
            end
          elseif nameAnchor == "BOTTOMLEFT" or nameAnchor == "BOTTOM" or nameAnchor == "BOTTOMRIGHT" then
            if barData.slotsContainer then
              nameContainer:SetPoint("TOPLEFT", barData.slotsContainer, "BOTTOMLEFT", nameOffsetX, -2 + nameOffsetY)
            else
              nameContainer:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", padding + nameOffsetX, 2 + nameOffsetY)
            end
          else
            -- Default: above slots
            if barData.slotsContainer then
              nameContainer:SetPoint("BOTTOMLEFT", barData.slotsContainer, "TOPLEFT", nameOffsetX, 2 + nameOffsetY)
            else
              nameContainer:SetPoint("TOPLEFT", frame, "TOPLEFT", padding + nameOffsetX, -2 + nameOffsetY)
            end
          end
          nameContainer:SetSize(slotsWidth - 10, 20)
          barData.nameText:SetJustifyH("LEFT")
        end
        nameContainer:Show()
      end
    end
    
    -- Recreate slots with appropriate dimensions and orientation
    if barData.maxCharges and barData.maxCharges > 0 then
      CreateChargeSlots(barData, barData.maxCharges, slotsWidth, slotHeight, slotSpacing, isVertical, display)
    end
    
    -- Position charge count text using settings (works for both orientations)
    local chargeAnchor = display.chargeTextAnchor or "TOPRIGHT"
    local chargeOffsetX = display.chargeTextOffsetX or -4
    local chargeOffsetY = display.chargeTextOffsetY or -2
    
    -- Get strata settings for stack text
    local stackStrata = display.stackTextStrata or display.barFrameStrata or "HIGH"
    local stackLevel = display.stackTextLevel or (display.barFrameLevel or 10) + 25
    
    -- maxText shows "/2", currentText shows "2"
    -- showText controls both, showMaxText controls just the "/2" part
    
    -- Check if FREE mode - handle separately
    if chargeAnchor == "FREE" then
      -- Create or use container frame for dragging both texts together
      if not barData.stackTextFrame then
        barData.stackTextFrame = CreateFrame("Frame", nil, UIParent)  -- Parent to UIParent for independent movement
        barData.stackTextFrame:SetMovable(true)
        barData.stackTextFrame:SetClampedToScreen(true)
        barData.stackTextFrame:RegisterForDrag("LeftButton")
        
        -- Create new FontStrings parented to this frame
        barData.stackCurrentText = barData.stackTextFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        barData.stackMaxText = barData.stackTextFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
      end
      
      -- Apply configurable frame width
      local stackFrameWidth = display.stackTextFrameWidth or 80
      barData.stackTextFrame:SetSize(stackFrameWidth, 30)
      
      -- Store display reference for drag scripts to access lock state dynamically
      barData.stackTextFrame.displayRef = display
      barData.stackTextFrame:SetScript("OnDragStart", function(self)
        local locked = self.displayRef and self.displayRef.stackTextLocked
        if not locked then
          self:StartMoving()
        end
      end)
      barData.stackTextFrame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, relPoint, x, y = self:GetPoint()
        if self.displayRef then
          self.displayRef.chargeTextPosition = { point = point, relPoint = relPoint, x = x, y = y }
        end
      end)
      
      -- Enable mouse (lock state checked in OnDragStart)
      barData.stackTextFrame:EnableMouse(true)
      
      -- Position from saved or default
      barData.stackTextFrame:ClearAllPoints()
      if display.chargeTextPosition then
        barData.stackTextFrame:SetPoint(display.chargeTextPosition.point, UIParent, display.chargeTextPosition.relPoint, display.chargeTextPosition.x, display.chargeTextPosition.y)
      else
        -- Default: position relative to frame
        local fX, fY = frame:GetCenter()
        if fX and fY then
          local fW = frame:GetWidth() / 2
          barData.stackTextFrame:SetPoint("CENTER", UIParent, "BOTTOMLEFT", fX + fW - 20, fY + 10)
        else
          barData.stackTextFrame:SetPoint("TOPRIGHT", frame, "TOPRIGHT", chargeOffsetX, chargeOffsetY)
        end
      end
      
      barData.stackTextFrame:SetFrameStrata(stackStrata)
      barData.stackTextFrame:SetFrameLevel(stackLevel)
      barData.stackTextFrame:Show()
      
      -- Position text within the draggable frame
      barData.stackMaxText:ClearAllPoints()
      barData.stackMaxText:SetPoint("RIGHT", barData.stackTextFrame, "RIGHT", 0, 0)
      barData.stackCurrentText:ClearAllPoints()
      if display.showMaxText == false then
        barData.stackCurrentText:SetPoint("RIGHT", barData.stackTextFrame, "RIGHT", 0, 0)
      else
        barData.stackCurrentText:SetPoint("RIGHT", barData.stackMaxText, "LEFT", 0, 0)
      end
      
      -- Hide original texts, use stack frame texts instead
      if barData.maxText then barData.maxText:Hide() end
      if barData.currentText then barData.currentText:Hide() end
      if barData.chargeTextContainer then barData.chargeTextContainer:Hide() end
      
      -- Flag to use stack frame texts in update
      barData.useStackTextFrame = true
    else
      -- Normal anchored mode - hide stack frame if it exists
      if barData.stackTextFrame then 
        barData.stackTextFrame:Hide()
        barData.useStackTextFrame = false
      end
      
      -- Show original texts via their container
      if barData.chargeTextContainer then
        barData.chargeTextContainer:Show()
      end
      if barData.maxText then barData.maxText:Show() end
      if barData.currentText then barData.currentText:Show() end
      
      -- Get valid WoW anchor point
      local validChargeAnchor = GetValidAnchor(chargeAnchor) or "TOPRIGHT"
      
      -- Position the chargeTextContainer (contains both currentText and maxText)
      if barData.chargeTextContainer then
        barData.chargeTextContainer:ClearAllPoints()
        barData.chargeTextContainer:SetPoint(validChargeAnchor, frame, validChargeAnchor, chargeOffsetX, chargeOffsetY)
        
        -- Update internal text positioning based on showMaxText
        if barData.maxText then
          barData.maxText:ClearAllPoints()
          barData.maxText:SetPoint("RIGHT", barData.chargeTextContainer, "RIGHT", 0, 0)
        end
        if barData.currentText then
          barData.currentText:ClearAllPoints()
          if display.showMaxText == false or display.showText == false then
            -- When max is hidden, current text takes right position
            barData.currentText:SetPoint("RIGHT", barData.chargeTextContainer, "RIGHT", 0, 0)
          else
            -- Normal: current text to left of max text
            barData.currentText:SetPoint("RIGHT", barData.maxText, "LEFT", 0, 0)
          end
        end
      else
        -- Fallback: direct positioning (legacy bars without container)
        if barData.maxText then
          barData.maxText:ClearAllPoints()
          barData.maxText:SetPoint(validChargeAnchor, frame, validChargeAnchor, chargeOffsetX, chargeOffsetY)
        end
        if barData.currentText then
          barData.currentText:ClearAllPoints()
          if display.showMaxText == false or display.showText == false then
            barData.currentText:SetPoint(validChargeAnchor, frame, validChargeAnchor, chargeOffsetX, chargeOffsetY)
          else
            barData.currentText:SetPoint("RIGHT", barData.maxText, "LEFT", 0, 0)
          end
        end
      end
    end
    
    -- Position timer text using settings (only if showDuration is enabled)
    local timerAnchor = display.timerTextAnchor or "BOTTOMRIGHT"
    local timerOffsetX = display.timerTextOffsetX or -4
    local timerOffsetY = display.timerTextOffsetY or 2
    
    -- Get strata settings for duration text
    local durationStrata = display.durationTextStrata or display.barFrameStrata or "HIGH"
    local durationLevel = display.durationTextLevel or (display.barFrameLevel or 10) + 25

    -- Apply strata/level to refreshBar so dynamicTimerText renders above bar content
    if barData.refreshBar then
      barData.refreshBar:SetFrameStrata(durationStrata)
      barData.refreshBar:SetFrameLevel(durationLevel)
    end
    
    if barData.timerText then
      -- Only position and show timer text if showDuration is enabled
      if display.showDuration then
        -- Set up FREE mode dragging for timer text
        if timerAnchor == "FREE" then
        -- Create wrapper frame if needed
        if not barData.timerTextFrame then
          barData.timerTextFrame = CreateFrame("Frame", nil, UIParent)  -- Parent to UIParent
          barData.timerTextFrame:SetMovable(true)
          barData.timerTextFrame:SetClampedToScreen(true)
          barData.timerTextFrame:RegisterForDrag("LeftButton")
          
          -- Create new FontString for this frame
          barData.freeTimerText = barData.timerTextFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
          barData.freeTimerText:SetPoint("CENTER", barData.timerTextFrame, "CENTER", 0, 0)
        end
        
        -- Apply configurable frame width
        local durationFrameWidth = display.durationTextFrameWidth or 60
        barData.timerTextFrame:SetSize(durationFrameWidth, 25)
        
        -- Check if locked to bar
        local durationLocked = display.durationTextLocked
        
        -- Store display reference and bar reference for drag scripts
        barData.timerTextFrame.displayRef = display
        barData.timerTextFrame.barFrame = frame
        barData.timerTextFrame:SetScript("OnDragStart", function(self)
          if not self.displayRef or self.displayRef.durationTextLocked then
            return -- Can't drag when locked
          end
          self:StartMoving()
        end)
        barData.timerTextFrame:SetScript("OnDragStop", function(self)
          self:StopMovingOrSizing()
          local point, _, relPoint, x, y = self:GetPoint()
          if self.displayRef then
            self.displayRef.timerTextPosition = { point = point, relPoint = relPoint, x = x, y = y }
          end
        end)
        
        -- Enable mouse (for dragging when unlocked)
        barData.timerTextFrame:EnableMouse(not durationLocked)
        
        -- Disable clamping when locked (bar handles its own clamping)
        barData.timerTextFrame:SetClampedToScreen(not durationLocked)
        
        barData.timerTextFrame:ClearAllPoints()
        if durationLocked then
          -- LOCKED: Anchor to bar frame with relative offset
          barData.timerTextFrame:SetParent(frame)
          local offset = display.durationTextLockedOffset or { point = "LEFT", relPoint = "RIGHT", x = 5, y = 0 }
          barData.timerTextFrame:SetPoint(offset.point, frame, offset.relPoint, offset.x, offset.y)
        elseif display.timerTextPosition then
          -- UNLOCKED with saved position: Anchor to UIParent
          barData.timerTextFrame:SetParent(UIParent)
          barData.timerTextFrame:SetPoint(display.timerTextPosition.point, UIParent, display.timerTextPosition.relPoint, display.timerTextPosition.x, display.timerTextPosition.y)
        else
          -- UNLOCKED no saved position: Default position relative to frame
          barData.timerTextFrame:SetParent(UIParent)
          local fX, fY = frame:GetCenter()
          if fX and fY then
            local fW = frame:GetWidth() / 2
            barData.timerTextFrame:SetPoint("CENTER", UIParent, "BOTTOMLEFT", fX + fW - 20, fY - 10)
          else
            barData.timerTextFrame:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", timerOffsetX, timerOffsetY)
          end
        end
        barData.timerTextFrame:SetFrameStrata(durationStrata)
        barData.timerTextFrame:SetFrameLevel(durationLevel)
        barData.timerTextFrame:Show()
        
        -- Hide original timer text and container, use free timer text
        barData.timerText:Hide()
        if barData.timerTextContainer then barData.timerTextContainer:Hide() end
        barData.useFreeTimerText = true
      else
        -- Hide timer frame if it exists
        if barData.timerTextFrame then 
          barData.timerTextFrame:Hide()
          barData.useFreeTimerText = false
        end
        -- Show original timer text
        barData.timerText:Show()
        -- Get valid anchor
        local validTimerAnchor = GetValidAnchor(timerAnchor) or "BOTTOMRIGHT"
        -- Position the container frame (which contains the timerText)
        if barData.timerTextContainer then
          barData.timerTextContainer:ClearAllPoints()
          barData.timerTextContainer:SetPoint(validTimerAnchor, frame, validTimerAnchor, timerOffsetX, timerOffsetY)
          barData.timerTextContainer:Show()
        else
          barData.timerText:ClearAllPoints()
          barData.timerText:SetPoint(validTimerAnchor, frame, validTimerAnchor, timerOffsetX, timerOffsetY)
        end
      end
    else
      -- showDuration is false - hide all timer text elements
      barData.timerText:Hide()
      if barData.timerTextContainer then barData.timerTextContainer:Hide() end
      if barData.timerTextFrame then barData.timerTextFrame:Hide() end
      barData.useFreeTimerText = false
    end
  end
    
    -- Get strata settings for name text  
    local nameStrata = display.nameTextStrata or display.barFrameStrata or "HIGH"
    local nameLevel = display.nameTextLevel or (display.barFrameLevel or 10) + 25
    
    -- ═══════════════════════════════════════════════════════════════
    -- SET FRAME STRATA/LEVEL for text container frames
    -- Container frames allow independent frame level even when anchored
    -- ═══════════════════════════════════════════════════════════════
    
    -- Duration/timer text - use container frame for level control
    if barData.timerTextContainer then
      barData.timerTextContainer:SetFrameStrata(durationStrata)
      barData.timerTextContainer:SetFrameLevel(durationLevel)
    end
    if barData.timerText then
      barData.timerText:SetDrawLayer("OVERLAY", 7)
    end
    -- FREE mode timer frame (separate from timerTextContainer)
    if barData.timerTextFrame then
      barData.timerTextFrame:SetFrameStrata(durationStrata)
      barData.timerTextFrame:SetFrameLevel(durationLevel)
    end
    if barData.freeTimerText then
      barData.freeTimerText:SetDrawLayer("OVERLAY", 7)
    end
    
    -- Name text - use container frame for level control
    if barData.nameTextContainer then
      barData.nameTextContainer:SetFrameStrata(nameStrata)
      barData.nameTextContainer:SetFrameLevel(nameLevel)
    end
    if barData.nameText then 
      barData.nameText:SetDrawLayer("OVERLAY", 7)
    end
    
    -- Charge text (currentText + maxText) - use container frame for level control
    if barData.chargeTextContainer then
      barData.chargeTextContainer:SetFrameStrata(stackStrata)
      barData.chargeTextContainer:SetFrameLevel(stackLevel)
    end
    if barData.currentText then barData.currentText:SetDrawLayer("OVERLAY", 7) end
    if barData.maxText then barData.maxText:SetDrawLayer("OVERLAY", 7) end
    -- FREE mode stack text frame
    if barData.stackTextFrame then
      barData.stackTextFrame:SetFrameStrata(stackStrata)
      barData.stackTextFrame:SetFrameLevel(stackLevel)
    end
    if barData.stackCurrentText then barData.stackCurrentText:SetDrawLayer("OVERLAY", 7) end
    if barData.stackMaxText then barData.stackMaxText:SetDrawLayer("OVERLAY", 7) end
    
  else
    -- For cooldown/resource bars: frame contains just the bar
    -- Icon positions beside/outside the frame (like aura bars)
    local barLength = (display.width or 200) * scale   -- The "length" of the bar
    local barThickness = (display.height or 20) * scale  -- The "thickness" of the bar
    local padding = (display.barPadding or 0) * scale
    
    -- Simple swap for vertical orientation
    if isVertical then
      frame:SetSize(barThickness + 2 * padding, barLength + 2 * padding)
    else
      frame:SetSize(barLength + 2 * padding, barThickness + 2 * padding)
    end
  end
  
  frame:SetAlpha(display.opacity or 1.0)
  
  -- ═══════════════════════════════════════════════════════════════
  -- CDM GROUP ANCHOR
  -- ═══════════════════════════════════════════════════════════════
  local anchoredToGroup = false
  if display.anchorToGroup and display.anchorGroupName then
    local group = ns.CDMGroups and ns.CDMGroups.groups and ns.CDMGroups.groups[display.anchorGroupName]
    if group and group.container then
      local container = group.container
      local anchorPoint = display.anchorPoint or "BOTTOM"
      local offsetX = display.anchorOffsetX or 0
      local offsetY = display.anchorOffsetY or 0
      
      local effScale = container:GetEffectiveScale()
      local isSideAnchor = (anchorPoint == "LEFT" or anchorPoint == "RIGHT")

      -- Compute barWidth first so anchor can center over slot area.
      -- _slotAreaW is plain WoW units — no _pmult conversion needed.
      local barWidth, barHeight
      if display.matchGroupWidth then
        local matchDimension
        -- Charge bars: always use _slotArea dimensions so each slot aligns with an icon.
        -- Using container dimensions (which include rawBase padding) makes the bar too tall/wide.
        -- Non-charge bars: respect matchSlotsOnly toggle.
        local forceSlots = (barType == "charge") and group._slotAreaW
        if (display.matchSlotsOnly or forceSlots) and group._slotAreaW then
          matchDimension = isSideAnchor and (group._slotAreaHRaw or group._slotAreaH) or (group._slotAreaWRaw or group._slotAreaW)
        else
          local cW, cH = container:GetWidth(), container:GetHeight()
          matchDimension = isSideAnchor and cH or cW
        end
        if matchDimension and matchDimension > 0 then
          local sizeAdjust = display.matchWidthAdjust or 0
          barWidth = SnapToGroupPx(matchDimension + sizeAdjust)
          if barType == "charge" then
            barHeight = (display.frameHeight or 38) * scale
          else
            barHeight = display.height * scale
          end
          if isVertical then
            frame:SetSize(barHeight, barWidth)
          else
            frame:SetSize(barWidth, barHeight)
          end
        end
      end

      -- Anchor: when matchGroupWidth is on, align bar to the icon area using
      -- GetActualIconInset (X) and GetActualIconInsetY (Y) so slots land exactly
      -- over the icon row/column. slotsContainer is at frame CENTER, so anchoring
      -- frame BOTTOMLEFT at alignInset correctly centers slots over the icon area.
      -- Non-matched bars fall back to simple container edge anchors.
      local useInsetAnchor = display.matchGroupWidth and barWidth
      local alignInset  = useInsetAnchor and GetActualIconInset(group) or 0
      local alignInsetY = useInsetAnchor and GetActualIconInsetY(group) or 0
      frame:ClearAllPoints()
      if anchorPoint == "TOP" then
        if useInsetAnchor then
          frame:SetPoint("BOTTOMLEFT", container, "TOPLEFT", alignInset + offsetX, offsetY)
        else
          frame:SetPoint("BOTTOMLEFT", container, "TOPLEFT", offsetX, offsetY)
        end
      elseif anchorPoint == "BOTTOM" then
        if useInsetAnchor then
          frame:SetPoint("TOPLEFT", container, "BOTTOMLEFT", alignInset + offsetX, offsetY)
        else
          frame:SetPoint("TOPLEFT", container, "BOTTOMLEFT", offsetX, offsetY)
        end
      elseif anchorPoint == "LEFT" then
        if useInsetAnchor then
          frame:SetPoint("TOPRIGHT", container, "TOPLEFT", offsetX, -(alignInsetY + offsetY))
        else
          frame:SetPoint("RIGHT", container, "LEFT", offsetX, offsetY)
        end
      elseif anchorPoint == "RIGHT" then
        if useInsetAnchor then
          frame:SetPoint("TOPLEFT", container, "TOPRIGHT", offsetX, -(alignInsetY + offsetY))
        else
          frame:SetPoint("LEFT", container, "RIGHT", offsetX, offsetY)
        end
      end

      if display.matchGroupWidth then
        if barWidth then
          -- For charge bars: also resize the slots container and recreate slots
          if barType == "charge" and barData.slotsContainer then
            local slotHeight = (display.slotHeight or 14) * scale
            local slotSpacing = (display.slotSpacing or 3) * scale
            -- In matchGroupWidth mode, slots must span exactly the group's slot area.
            -- Ignore slotOffsetX/Y — any offset shifts the slots off the group edge.
            -- The icon (if shown) sits independently; users position it via iconOffsetX/Y.
            
            barData.slotsContainer:ClearAllPoints()
            if isVertical then
              barData.slotsContainer:SetPoint("CENTER", frame, "CENTER", 0, 0)
              barData.slotsContainer:SetSize(slotHeight, barWidth)
            else
              barData.slotsContainer:SetPoint("CENTER", frame, "CENTER", 0, 0)
              barData.slotsContainer:SetSize(barWidth, slotHeight)
            end
            
            -- Recreate slots with new width
            if barData.maxCharges and barData.maxCharges > 0 then
              barData._lastMatchedBarWidth = barWidth  -- Cache so OnSizeChanged skips redundant recreate
              CreateChargeSlots(barData, barData.maxCharges, barWidth, slotHeight, slotSpacing, isVertical, display)
              local texturePath = GetTexturePath(ns.API.BarTextureName(display, display.texture) or "Blizzard")
              for _, slot in ipairs(barData.chargeSlots) do
                if slot.fullBar then slot.fullBar:SetStatusBarTexture(texturePath) end
                if slot.rechargeBar then slot.rechargeBar:SetStatusBarTexture(texturePath) end
              end
            end
          end
          
          -- Hook the container's OnSizeChanged event
          frame._anchoredGroupName = display.anchorGroupName
          frame._anchoredBarType = barType
          frame._anchoredBarID = spellID
          if ns.CooldownBars.HookContainerForAnchoredBars then
            ns.CooldownBars.HookContainerForAnchoredBars(display.anchorGroupName)
          end
        end
      else
        frame._anchoredGroupName = nil
      end
      
      anchoredToGroup = true
    end
  end
  
  -- ═══════════════════════════════════════════════════════════════
  -- POSITION (fallback if not anchored to group)
  -- ═══════════════════════════════════════════════════════════════
  if not anchoredToGroup and display.barPosition then
    frame:ClearAllPoints()
    frame:SetPoint(
      display.barPosition.point or "CENTER",
      UIParent,
      display.barPosition.relPoint or "CENTER",
      display.barPosition.x or 0,
      display.barPosition.y or 100
    )
  end
  
  -- Mouse on while the options panel is open (drag if movable, right-click for
  -- options); fully click-through when closed.
  frame:SetMovable(display.barMovable ~= false)
  frame:EnableMouse(ns._arcUIOptionsOpen == true)
  if display.barMovable ~= false then
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(self)
      if not InCombatLockdown() and self:IsMovable() then
        self:StartMoving()
      end
    end)
    frame:SetScript("OnDragStop", function(self)
      self:StopMovingOrSizing()
      -- Save position as CENTER-based so scaling grows from center
      local centerX, centerY = self:GetCenter()
      if centerX and centerY then
        local uiCenterX, uiCenterY = UIParent:GetCenter()
        display.barPosition = {
          point = "CENTER",
          relPoint = "CENTER",
          x = centerX - uiCenterX,
          y = centerY - uiCenterY,
        }
      else
        -- Fallback to direct GetPoint if GetCenter fails
        local point, _, relPoint, x, y = self:GetPoint()
        display.barPosition = {
          point = point,
          relPoint = relPoint,
          x = x,
          y = y,
        }
      end
    end)
  else
    -- Clear drag scripts when not movable (frame reuse cleanup)
    frame:RegisterForDrag()
    frame:SetScript("OnDragStart", nil)
    frame:SetScript("OnDragStop", nil)
  end
  
  -- ═══════════════════════════════════════════════════════════════
  -- FRAME BACKGROUND (border is handled by 4-texture barBorderFrame below)
  -- ═══════════════════════════════════════════════════════════════
  local showFrameBg = display.showBackground
  
  if showFrameBg then
    local bgTexturePath = GetBackgroundTexturePath(display.backgroundTexture)
    
    frame:SetBackdrop({
      bgFile = bgTexturePath,
    })
    
    local bgColor = display.backgroundColor or {r = 0.1, g = 0.1, b = 0.1, a = 0.8}
    frame:SetBackdropColor(bgColor.r or 0.1, bgColor.g or 0.1, bgColor.b or 0.1, bgColor.a or 0.8)
    frame:SetBackdropBorderColor(0, 0, 0, 0)
  else
    frame:SetBackdrop(nil)
  end
  
  -- ═══════════════════════════════════════════════════════════════
  -- BAR TEXTURE, COLOR, AND ORIENTATION
  -- ═══════════════════════════════════════════════════════════════
  if barData.bar then
    local texturePath = GetTexturePath(ns.API.BarTextureName(display, display.texture) or "Blizzard")
    barData.bar:SetStatusBarTexture(texturePath)

    -- USE TEXTURE COLORS: claim (or release) the fill tint. Set AFTER the
    -- texture so the guard binds the current texture object.
    ns.API.SetNaturalFill(barData.bar, ns.API.IsNaturalFill(display))

    local barColor = display.barColor or {r = 1, g = 0.5, b = 0.2, a = 1}
    local r = barColor.r or 1
    local g = barColor.g or 0.5
    local b = barColor.b or 0.2
    local a = barColor.a or 1
    barData.bar:SetStatusBarColor(r, g, b, a)
    barData.customColor = {r = r, g = g, b = b, a = a}  -- Store for update functions
    
    -- Set orientation (matches Display.lua pattern)
    local barOrientation = isVertical and "VERTICAL" or "HORIZONTAL"
    barData.bar:SetOrientation(barOrientation)
    -- Rotate texture only when vertical (keeps texture pattern correct for horizontal)
    barData.bar:SetRotatesTexture((display.rotateTexture == true) or (display.rotateTexture ~= false and isVertical))
    
    -- Set reverse fill
    barData.bar:SetReverseFill(display.barReverseFill or false)
    
    -- Store fill mode for duration bars (used by update function)
    barData.fillMode = display.durationBarFillMode or "drain"
    
    -- Bar background texture (the background inside the bar itself)
    if barData.barBg then
      if display.showBarBackground ~= false then
        barData.barBg:SetTexture(texturePath)
        local bgColor = display.barBackgroundColor or {r = 0.15, g = 0.15, b = 0.15, a = 0.9}
        barData.barBg:SetVertexColor(bgColor.r or 0.15, bgColor.g or 0.15, bgColor.b or 0.15, bgColor.a or 0.9)
        barData.barBg:Show()
      else
        barData.barBg:Hide()
      end
    end
    
    -- Border (4-texture pixel-perfect, same as aura duration bars)
    -- Driven by showBorder / useClassColorBorder / borderColor / drawnBorderThickness
    if barData.barBorderFrame then
      if display.showBorder then
        local bt = PixelUtil.GetNearestPixelSize(display.drawnBorderThickness or 2, frame:GetEffectiveScale(), 1)
        local br, bg, bb, ba
        
        -- Resolve border color (class color or custom)
        if display.useClassColorBorder then
          local _, playerClass = UnitClass("player")
          local classColor = RAID_CLASS_COLORS[playerClass]
          if classColor then
            br, bg, bb, ba = classColor.r, classColor.g, classColor.b, 1
          else
            br, bg, bb, ba = 0.3, 0.3, 0.3, 1
          end
        else
          local bc = display.borderColor or {r = 0.3, g = 0.3, b = 0.3, a = 1}
          br = bc.r or 0.3
          bg = bc.g or 0.3
          bb = bc.b or 0.3
          ba = bc.a or 1
        end
        
        -- Enable pixel grid snapping on border textures
        barData.barBorderFrame.top:SetSnapToPixelGrid(true)
        barData.barBorderFrame.top:SetTexelSnappingBias(1)
        barData.barBorderFrame.bottom:SetSnapToPixelGrid(true)
        barData.barBorderFrame.bottom:SetTexelSnappingBias(1)
        barData.barBorderFrame.left:SetSnapToPixelGrid(true)
        barData.barBorderFrame.left:SetTexelSnappingBias(1)
        barData.barBorderFrame.right:SetSnapToPixelGrid(true)
        barData.barBorderFrame.right:SetTexelSnappingBias(1)
        
        barData.barBorderFrame.top:ClearAllPoints()
        barData.barBorderFrame.top:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
        barData.barBorderFrame.top:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
        barData.barBorderFrame.top:SetHeight(bt)
        barData.barBorderFrame.top:SetColorTexture(br, bg, bb, ba)
        barData.barBorderFrame.top:Show()
        
        barData.barBorderFrame.bottom:ClearAllPoints()
        barData.barBorderFrame.bottom:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
        barData.barBorderFrame.bottom:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
        barData.barBorderFrame.bottom:SetHeight(bt)
        barData.barBorderFrame.bottom:SetColorTexture(br, bg, bb, ba)
        barData.barBorderFrame.bottom:Show()
        
        barData.barBorderFrame.left:ClearAllPoints()
        barData.barBorderFrame.left:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -bt)
        barData.barBorderFrame.left:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, bt)
        barData.barBorderFrame.left:SetWidth(bt)
        barData.barBorderFrame.left:SetColorTexture(br, bg, bb, ba)
        barData.barBorderFrame.left:Show()
        
        barData.barBorderFrame.right:ClearAllPoints()
        barData.barBorderFrame.right:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -bt)
        barData.barBorderFrame.right:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, bt)
        barData.barBorderFrame.right:SetWidth(bt)
        barData.barBorderFrame.right:SetColorTexture(br, bg, bb, ba)
        barData.barBorderFrame.right:Show()
        
        barData.barBorderFrame:Show()
      else
        if barData.barBorderFrame.top then barData.barBorderFrame.top:Hide() end
        if barData.barBorderFrame.bottom then barData.barBorderFrame.bottom:Hide() end
        if barData.barBorderFrame.left then barData.barBorderFrame.left:Hide() end
        if barData.barBorderFrame.right then barData.barBorderFrame.right:Hide() end
        barData.barBorderFrame:Hide()
      end
    end
  end
  
  -- ═══════════════════════════════════════════════════════════════
  -- BAR ICON
  -- ═══════════════════════════════════════════════════════════════
  if barData.icon then
    local iconSize = display.barIconSize or 30
    barData.icon:SetSize(iconSize, iconSize)
    
    -- Icon border (background behind icon)
    if barData.iconBorder then
      local borderPadding = 2  -- How much bigger the border is than the icon
      barData.iconBorder:SetSize(iconSize + borderPadding * 2, iconSize + borderPadding * 2)
      
      if display.barIconShowBorder then
        local bc = display.barIconBorderColor or {r = 0, g = 0, b = 0, a = 1}
        barData.iconBorder:SetColorTexture(bc.r, bc.g, bc.b, bc.a)
        barData.iconBorder:Show()
      else
        barData.iconBorder:Hide()
      end
    end
    
    if display.showBarIcon then
      barData.icon:Show()
      
      -- Set icon texture for timer bars (cooldown bars get this from Update function)
      if barType == "timer" and barData.timerID then
        local timerCfg = ns.CooldownBars.GetTimerConfig(barData.timerID)
        if timerCfg and timerCfg.tracking then
          local iconTexture = timerCfg.tracking.iconTextureID or 134400
          if timerCfg.tracking.iconOverride and timerCfg.tracking.iconOverride > 0 then
            iconTexture = C_Spell.GetSpellTexture(timerCfg.tracking.iconOverride) or timerCfg.tracking.iconOverride
          elseif timerCfg.tracking.triggerSpellID and timerCfg.tracking.triggerSpellID > 0 then
            iconTexture = C_Spell.GetSpellTexture(timerCfg.tracking.triggerSpellID) or iconTexture
          elseif timerCfg.tracking.triggerAuraID and timerCfg.tracking.triggerAuraID > 0 then
            iconTexture = C_Spell.GetSpellTexture(timerCfg.tracking.triggerAuraID) or iconTexture
          end
          barData.icon:SetTexture(iconTexture)
        end
      elseif barData.spellID then
        -- Cooldown/Charge/Resource bars: apply icon override if set
        local overrideTex = ResolveIconOverride(barData.spellID, barType)
        if overrideTex then
          barData.icon:SetTexture(overrideTex)
        end
      end
      
      if barType == "charge" then
        -- Charge bars: positioning already handled in SIZE section
        -- Just ensure icon is visible
      elseif barData.bar then
        -- Cooldown/Resource bars: icon positioned OUTSIDE frame, bar fills frame
        local padding = display.barPadding or 0
        local iconBarSpacing = display.iconBarSpacing or 4
        local iconAnchor = display.barIconAnchor or "LEFT"
        
        barData.bar:ClearAllPoints()
        barData.icon:ClearAllPoints()
        if barData.iconBorder then barData.iconBorder:ClearAllPoints() end
        
        -- Bar always fills the frame
        barData.bar:SetPoint("TOPLEFT", frame, "TOPLEFT", padding, -padding)
        barData.bar:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -padding, padding)
        
        -- Icon positioned OUTSIDE the frame based on anchor
        if isVertical then
          -- VERTICAL BAR
          if iconAnchor == "TOP" then
            -- Icon above frame
            barData.icon:SetPoint("BOTTOM", frame, "TOP", 0, iconBarSpacing)
          elseif iconAnchor == "BOTTOM" then
            -- Icon below frame
            barData.icon:SetPoint("TOP", frame, "BOTTOM", 0, -iconBarSpacing)
          elseif iconAnchor == "RIGHT" then
            -- Icon to right of frame (centered vertically)
            barData.icon:SetPoint("LEFT", frame, "RIGHT", iconBarSpacing, 0)
          else
            -- Icon to left of frame (default)
            barData.icon:SetPoint("RIGHT", frame, "LEFT", -iconBarSpacing, 0)
          end
        else
          -- HORIZONTAL BAR
          if iconAnchor == "TOP" then
            -- Icon above frame
            barData.icon:SetPoint("BOTTOM", frame, "TOP", 0, iconBarSpacing)
          elseif iconAnchor == "BOTTOM" then
            -- Icon below frame
            barData.icon:SetPoint("TOP", frame, "BOTTOM", 0, -iconBarSpacing)
          elseif iconAnchor == "RIGHT" then
            -- Icon to right of frame
            barData.icon:SetPoint("LEFT", frame, "RIGHT", iconBarSpacing, 0)
          else
            -- Icon to left of frame (default)
            barData.icon:SetPoint("RIGHT", frame, "LEFT", -iconBarSpacing, 0)
          end
        end
        
        -- Icon border follows icon
        if barData.iconBorder then
          barData.iconBorder:SetPoint("CENTER", barData.icon, "CENTER", 0, 0)
        end
      end
    else
      barData.icon:Hide()
      if barData.iconBorder then barData.iconBorder:Hide() end
      
      if barType == "charge" then
        -- Charge bars: name text repositioning when icon hidden (slots already anchored to frame)
        local slotOffsetX = display.slotOffsetX or 0
        local slotOffsetY = display.slotOffsetY or 0
        -- Reposition name text container when icon hidden (with offsets)
        local nameContainer = barData.nameTextContainer
        if nameContainer then
          local nameOffsetX = display.nameOffsetX or 0
          local nameOffsetY = display.nameOffsetY or 0
          nameContainer:ClearAllPoints()
          if barData.slotsContainer then
            nameContainer:SetPoint("BOTTOMLEFT", barData.slotsContainer, "TOPLEFT", nameOffsetX, 2 + nameOffsetY)
          else
            nameContainer:SetPoint("TOPLEFT", frame, "TOPLEFT", slotOffsetX + nameOffsetX, -2 + nameOffsetY)
          end
        elseif barData.nameText then
          -- Fallback for legacy bars without container
          local nameOffsetX = display.nameOffsetX or 0
          local nameOffsetY = display.nameOffsetY or 0
          barData.nameText:ClearAllPoints()
          if barData.slotsContainer then
            barData.nameText:SetPoint("BOTTOMLEFT", barData.slotsContainer, "TOPLEFT", nameOffsetX, 2 + nameOffsetY)
          else
            barData.nameText:SetPoint("TOPLEFT", frame, "TOPLEFT", slotOffsetX + nameOffsetX, -2 + nameOffsetY)
          end
        end
      elseif barData.bar then
        -- Cooldown/Resource bars: bar fills frame
        local padding = display.barPadding or 0
        barData.bar:ClearAllPoints()
        barData.bar:SetPoint("TOPLEFT", frame, "TOPLEFT", padding, -padding)
        barData.bar:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -padding, padding)
      end
    end
  end
  
  -- ═══════════════════════════════════════════════════════════════
  -- NAME TEXT
  -- ═══════════════════════════════════════════════════════════════
  if barData.nameText then
    if display.showName then
      barData.nameText:Show()
      if barData.nameTextContainer then barData.nameTextContainer:Show() end
      
      local fontPath = "Fonts\\FRIZQT__.TTF"
      if LSM and display.nameFont then
        local f = LSM:Fetch("font", display.nameFont)
        if f then fontPath = f end
      end
      
      barData.nameText:SetFont(fontPath, display.nameFontSize or 12, GetOutlineFlag(display.nameOutline))
      
      local nameColor = display.nameColor or {r = 1, g = 1, b = 1, a = 1}
      local nr = nameColor.r or 1
      local ng = nameColor.g or 1
      local nb = nameColor.b or 1
      local na = nameColor.a or 1
      barData.nameText:SetTextColor(nr, ng, nb, na)
      ApplyTextShadow(barData.nameText, display.nameShadow)
      
      -- Set name text for timer bars (cooldown bars get this from Update function)
      if barType == "timer" and barData.timerID then
        local timerCfg = ns.CooldownBars.GetTimerConfig(barData.timerID)
        if timerCfg and timerCfg.tracking then
          barData.nameText:SetText(timerCfg.tracking.barName or "Timer")
        end
      end
    else
      barData.nameText:Hide()
      if barData.nameTextContainer then barData.nameTextContainer:Hide() end
    end
  end
  
  -- ═══════════════════════════════════════════════════════════════
  -- DURATION TEXT
  -- ═══════════════════════════════════════════════════════════════
  if barData.text then
    if display.showDuration then
      local fontPath = "Fonts\\FRIZQT__.TTF"
      if LSM and display.durationFont then
        local f = LSM:Fetch("font", display.durationFont)
        if f then fontPath = f end
      end
      
      local outlineFlag = GetOutlineFlag(display.durationOutline)
      barData.text:SetFont(fontPath, display.durationFontSize or 14, outlineFlag)
      
      local durColor = display.durationColor or {r = 1, g = 1, b = 0.5, a = 1}
      local dr = durColor.r or 1
      local dg = durColor.g or 1
      local db = durColor.b or 0.5
      local da = durColor.a or 1
      barData.text:SetTextColor(dr, dg, db, da)
      ApplyTextShadow(barData.text, display.durationShadow)
      
      -- Style FREE mode duration text if it exists (for cooldown bars)
      if barData.freeDurationText then
        barData.freeDurationText:SetFont(fontPath, display.durationFontSize or 14, outlineFlag)
        barData.freeDurationText:SetTextColor(dr, dg, db, da)
        ApplyTextShadow(barData.freeDurationText, display.durationShadow)
      end
    end
  end
  
  -- ═══════════════════════════════════════════════════════════════
  -- COOLDOWN BAR CHARGE TEXT (for charge spells on duration bars)
  -- ═══════════════════════════════════════════════════════════════
  if barType == "cooldown" and barData.currentText then
    if display.showText then
      local fontPath = "Fonts\\FRIZQT__.TTF"
      if LSM and display.font then
        local f = LSM:Fetch("font", display.font)
        if f then fontPath = f end
      end
      local textColor = display.textColor or {r = 0.5, g = 1, b = 0.8, a = 1}
      local outlineFlag = GetOutlineFlag(display.textOutline)
      
      -- Style current text
      barData.currentText:SetFont(fontPath, display.fontSize or 14, outlineFlag)
      barData.currentText:SetTextColor(textColor.r, textColor.g, textColor.b, textColor.a or 1)
      ApplyTextShadow(barData.currentText, display.textShadow)
      
      -- Style max text
      if barData.maxText then
        barData.maxText:SetFont(fontPath, display.fontSize or 14, outlineFlag)
        barData.maxText:SetTextColor(0.6, 0.6, 0.6, 1)  -- Dimmer
        ApplyTextShadow(barData.maxText, display.textShadow)
      end
      
      -- Position charge text container
      if barData.chargeTextContainer then
        -- Re-parent to bar (same as duration text container)
        barData.chargeTextContainer:SetParent(barData.bar)
        
        local chargeAnchor = display.chargeTextAnchor or "LEFT"
        local chargeOffsetX = display.chargeTextOffsetX or 4
        local chargeOffsetY = display.chargeTextOffsetY or 0
        
        -- Handle FREE mode specially (skip for now - duration bars don't need draggable charge text)
        if chargeAnchor == "FREE" then
          chargeAnchor = "LEFT"  -- Fallback to LEFT for FREE mode
        end
        
        local validAnchor = GetValidAnchor(chargeAnchor) or "LEFT"
        
        barData.chargeTextContainer:ClearAllPoints()
        barData.chargeTextContainer:SetPoint(validAnchor, barData.bar, validAnchor, chargeOffsetX, chargeOffsetY)
        
        -- Update internal positioning based on showMaxText and anchor
        if barData.maxText then
          barData.maxText:ClearAllPoints()
          barData.maxText:SetPoint("RIGHT", barData.chargeTextContainer, "RIGHT", 0, 0)
        end
        if barData.currentText then
          barData.currentText:ClearAllPoints()
          if display.showMaxText == false then
            -- When max is hidden, center the current text if anchor is CENTER, otherwise RIGHT align
            if validAnchor == "CENTER" then
              barData.currentText:SetPoint("CENTER", barData.chargeTextContainer, "CENTER", 0, 0)
              barData.currentText:SetJustifyH("CENTER")
            else
              barData.currentText:SetPoint("RIGHT", barData.chargeTextContainer, "RIGHT", 0, 0)
              barData.currentText:SetJustifyH("RIGHT")
            end
          else
            -- Normal: current text to left of max text
            barData.currentText:SetPoint("RIGHT", barData.maxText, "LEFT", 0, 0)
            barData.currentText:SetJustifyH("RIGHT")
          end
        end
      end
      
      -- Frame strata/level for charge text
      local stackStrata = display.stackTextStrata or display.barFrameStrata or "HIGH"
      local stackLevel = display.stackTextLevel or (display.barFrameLevel or 10) + 25
      if barData.chargeTextContainer then
        barData.chargeTextContainer:SetFrameStrata(stackStrata)
        barData.chargeTextContainer:SetFrameLevel(stackLevel)
      end
      if barData.currentText then barData.currentText:SetDrawLayer("OVERLAY", 7) end
      if barData.maxText then barData.maxText:SetDrawLayer("OVERLAY", 7) end
    end
  end
  
  -- ═══════════════════════════════════════════════════════════════
  -- CHARGE BAR SPECIFIC: Per-slot styling
  -- ═══════════════════════════════════════════════════════════════
  if barType == "charge" and barData.chargeSlots then
    local barColor = display.barColor or {r = 0.6, g = 0.5, b = 0.2, a = 1}  -- Base bar color
    local slotBgColor = display.slotBackgroundColor or {r = 0.08, g = 0.08, b = 0.08, a = 1}
    local showSlotBackground = display.showSlotBackground ~= false  -- Default true
    local slotBgTexture = display.slotBackgroundTexture or "Solid"
    
    -- Full charge color: use different color if enabled, otherwise same as bar color
    local fullColor = barColor
    if display.useDifferentFullColor then
      fullColor = display.fullChargeColor or {r = 0.8, g = 0.6, b = 0.2, a = 1}
    end
    
    -- Store colors for UpdateChargeBar to use
    barData.customColor = barColor
    barData.fullColor = fullColor  -- Store full color (may be same as barColor)
    
    -- Store showDuration, showZeroWhenReady, and dynamicTextOnSlot settings for UpdateChargeBar to respect
    barData.showDuration = display.showDuration ~= false  -- Default true
    barData.showZeroWhenReady = display.showZeroWhenReady or false
    barData.dynamicTextOnSlot = display.dynamicTextOnSlot or false
    
    -- Check if per-slot colors are enabled
    local usePerSlotColors = display.usePerSlotColors
    
    -- Helper to get slot fill color (applies to rechargeBar - progress/fill texture)
    local function GetSlotFillColor(slotIndex)
      if usePerSlotColors then
        local slotColorKey = "chargeSlot" .. slotIndex .. "Color"
        local slotColor = display[slotColorKey]
        return slotColor or SLOT_DEFAULT_COLORS[slotIndex] or barColor
      end
      return barColor
    end
    
    -- Apply texture and colors to each slot (with opacity)
    local texturePath = GetTexturePath(ns.API.BarTextureName(display, display.texture) or "Blizzard")
    local opacity = display.opacity or 1.0
    local useDifferentFullColor = display.useDifferentFullColor
    local reverseFill = display.barReverseFill or false
    
    -- Slot border settings
    local showSlotBorder = display.showSlotBorder
    local slotBorderColor = display.slotBorderColor or {r = 0, g = 0, b = 0, a = 1}
    local slotBorderThickness = display.slotBorderThickness or 1
    
    -- Get slot background texture path
    local slotBgTexturePath = GetTexturePath(slotBgTexture)
    
    for i, slot in ipairs(barData.chargeSlots) do
      -- Get per-slot color for rechargeBar
      local slotFillColor = GetSlotFillColor(i)
      
      -- Full bar color:
      -- - If Different Full Color enabled: use fullColor
      -- - Else if per-slot enabled: use per-slot color (same as rechargeBar)
      -- - Else: use fullColor
      local fullBarColor = fullColor
      if usePerSlotColors and not useDifferentFullColor then
        fullBarColor = slotFillColor
      end
      
      -- USE TEXTURE COLORS: charge slots are fills too -- claim them the same
      -- way (set after each SetStatusBarTexture so the guard binds the object)
      local slotNatural = ns.API.IsNaturalFill(display)
      if slot.fullBar then
        slot.fullBar:SetStatusBarTexture(texturePath)
        ns.API.SetNaturalFill(slot.fullBar, slotNatural)
        slot.fullBar:SetStatusBarColor(fullBarColor.r, fullBarColor.g, fullBarColor.b, (fullBarColor.a or 1) * opacity)
        slot.fullBar:SetReverseFill(reverseFill)
        -- Update orientation when settings change
        slot.fullBar:SetOrientation(barData.isVertical and "VERTICAL" or "HORIZONTAL")
        -- Rotate texture only when vertical (keeps texture pattern correct for horizontal)
        slot.fullBar:SetRotatesTexture((display.rotateTexture == true) or (display.rotateTexture ~= false and barData.isVertical))
      end
      if slot.rechargeBar then
        slot.rechargeBar:SetStatusBarTexture(texturePath)
        ns.API.SetNaturalFill(slot.rechargeBar, slotNatural)
        slot.rechargeBar:SetStatusBarColor(slotFillColor.r, slotFillColor.g, slotFillColor.b, (slotFillColor.a or 1) * opacity)
        slot.rechargeBar:SetReverseFill(reverseFill)
        -- Update orientation when settings change
        slot.rechargeBar:SetOrientation(barData.isVertical and "VERTICAL" or "HORIZONTAL")
        -- Rotate texture only when vertical (keeps texture pattern correct for horizontal)
        slot.rechargeBar:SetRotatesTexture((display.rotateTexture == true) or (display.rotateTexture ~= false and barData.isVertical))
      end
      if slot.background then
        if showSlotBackground then
          -- Apply texture if not "Solid", otherwise use ColorTexture
          if slotBgTexture == "Solid" then
            slot.background:SetColorTexture(slotBgColor.r, slotBgColor.g, slotBgColor.b, (slotBgColor.a or 1) * opacity)
          else
            slot.background:SetTexture(slotBgTexturePath)
            slot.background:SetVertexColor(slotBgColor.r, slotBgColor.g, slotBgColor.b, (slotBgColor.a or 1) * opacity)
          end
          slot.background:Show()
        else
          slot.background:Hide()
        end
      end
      
      -- Slot border styling (4 manual textures)
      if slot.borderFrame then
        if showSlotBorder then
          local bt = PixelUtil.GetNearestPixelSize(slotBorderThickness, slot.borderFrame:GetEffectiveScale(), 1)
          local bc = slotBorderColor
          local alpha = (bc.a or 1) * opacity
          
          -- Enable pixel grid snapping on border textures
          slot.borderFrame.top:SetSnapToPixelGrid(true)
          slot.borderFrame.top:SetTexelSnappingBias(1)
          slot.borderFrame.bottom:SetSnapToPixelGrid(true)
          slot.borderFrame.bottom:SetTexelSnappingBias(1)
          slot.borderFrame.left:SetSnapToPixelGrid(true)
          slot.borderFrame.left:SetTexelSnappingBias(1)
          slot.borderFrame.right:SetSnapToPixelGrid(true)
          slot.borderFrame.right:SetTexelSnappingBias(1)
          
          -- Top border
          slot.borderFrame.top:ClearAllPoints()
          slot.borderFrame.top:SetPoint("TOPLEFT", slot.borderFrame, "TOPLEFT", 0, 0)
          slot.borderFrame.top:SetPoint("TOPRIGHT", slot.borderFrame, "TOPRIGHT", 0, 0)
          slot.borderFrame.top:SetHeight(bt)
          slot.borderFrame.top:SetColorTexture(bc.r, bc.g, bc.b, alpha)
          slot.borderFrame.top:Show()
          
          -- Bottom border
          slot.borderFrame.bottom:ClearAllPoints()
          slot.borderFrame.bottom:SetPoint("BOTTOMLEFT", slot.borderFrame, "BOTTOMLEFT", 0, 0)
          slot.borderFrame.bottom:SetPoint("BOTTOMRIGHT", slot.borderFrame, "BOTTOMRIGHT", 0, 0)
          slot.borderFrame.bottom:SetHeight(bt)
          slot.borderFrame.bottom:SetColorTexture(bc.r, bc.g, bc.b, alpha)
          slot.borderFrame.bottom:Show()
          
          -- Left border
          slot.borderFrame.left:ClearAllPoints()
          slot.borderFrame.left:SetPoint("TOPLEFT", slot.borderFrame, "TOPLEFT", 0, -bt)
          slot.borderFrame.left:SetPoint("BOTTOMLEFT", slot.borderFrame, "BOTTOMLEFT", 0, bt)
          slot.borderFrame.left:SetWidth(bt)
          slot.borderFrame.left:SetColorTexture(bc.r, bc.g, bc.b, alpha)
          slot.borderFrame.left:Show()
          
          -- Right border
          slot.borderFrame.right:ClearAllPoints()
          slot.borderFrame.right:SetPoint("TOPRIGHT", slot.borderFrame, "TOPRIGHT", 0, -bt)
          slot.borderFrame.right:SetPoint("BOTTOMRIGHT", slot.borderFrame, "BOTTOMRIGHT", 0, bt)
          slot.borderFrame.right:SetWidth(bt)
          slot.borderFrame.right:SetColorTexture(bc.r, bc.g, bc.b, alpha)
          slot.borderFrame.right:Show()
          
          slot.borderFrame:Show()
        else
          if slot.borderFrame.top then slot.borderFrame.top:Hide() end
          if slot.borderFrame.bottom then slot.borderFrame.bottom:Hide() end
          if slot.borderFrame.left then slot.borderFrame.left:Hide() end
          if slot.borderFrame.right then slot.borderFrame.right:Hide() end
          slot.borderFrame:Hide()
        end
      end
    end
    
    -- Timer text styling
    if barData.timerText then
      if display.showDuration then
        local fontPath = "Fonts\\FRIZQT__.TTF"
        if LSM and display.durationFont then
          local f = LSM:Fetch("font", display.durationFont)
          if f then fontPath = f end
        end
        local durColor = display.durationColor or {r = 1, g = 1, b = 0.5, a = 1}
        local outlineFlag = GetOutlineFlag(display.durationOutline)
        
        -- Style original timer text
        barData.timerText:SetFont(fontPath, display.durationFontSize or 14, outlineFlag)
        barData.timerText:SetTextColor(durColor.r, durColor.g, durColor.b, durColor.a or 1)
        ApplyTextShadow(barData.timerText, display.durationShadow)

        -- Style dynamic tracker text (dynamicTextOnSlot mode)
        if barData.dynamicTimerText then
          barData.dynamicTimerText:SetFont(fontPath, display.durationFontSize or 14, outlineFlag)
          barData.dynamicTimerText:SetTextColor(durColor.r, durColor.g, durColor.b, durColor.a or 1)
          ApplyTextShadow(barData.dynamicTimerText, display.durationShadow)
          -- Apply offset inside refreshBar
          local offsetX = display.dynamicTextOffsetX or 0
          local offsetY = display.dynamicTextOffsetY or 0
          barData.dynamicTimerText:ClearAllPoints()
          barData.dynamicTimerText:SetPoint("CENTER", barData.refreshBar, "CENTER", offsetX, offsetY)
        end

        -- Style per-slot timerText (dynamic text on slot mode)
        if barData.chargeSlots then
          for _, slot in ipairs(barData.chargeSlots) do
            if slot.timerText then
              slot.timerText:SetFont(fontPath, display.durationFontSize or 14, outlineFlag)
              slot.timerText:SetTextColor(durColor.r, durColor.g, durColor.b, durColor.a or 1)
              ApplyTextShadow(slot.timerText, display.durationShadow)
            end
          end
        end
        
        -- Style FREE mode timer text if it exists
        if barData.freeTimerText then
          barData.freeTimerText:SetFont(fontPath, display.durationFontSize or 14, outlineFlag)
          barData.freeTimerText:SetTextColor(durColor.r, durColor.g, durColor.b, durColor.a or 1)
          ApplyTextShadow(barData.freeTimerText, display.durationShadow)
        end
        
        -- Show appropriate text based on mode
        if barData.useFreeTimerText then
          barData.timerText:Hide()
          if barData.timerTextContainer then barData.timerTextContainer:Hide() end
          if barData.timerTextFrame then barData.timerTextFrame:Show() end
        else
          barData.timerText:Show()
          if barData.timerTextContainer then barData.timerTextContainer:Show() end
          if barData.timerTextFrame then barData.timerTextFrame:Hide() end
        end
      else
        barData.timerText:Hide()
        if barData.timerTextContainer then barData.timerTextContainer:Hide() end
        if barData.timerTextFrame then barData.timerTextFrame:Hide() end
      end
    end
    
    -- Current charge count text styling
    if display.showText then
      local fontPath = "Fonts\\FRIZQT__.TTF"
      if LSM and display.font then
        local f = LSM:Fetch("font", display.font)
        if f then fontPath = f end
      end
      local textColor = display.textColor or {r = 0.5, g = 1, b = 0.8, a = 1}
      local outlineFlag = GetOutlineFlag(display.textOutline)
      
      -- Style original current text
      if barData.currentText then
        barData.currentText:SetFont(fontPath, display.fontSize or 14, outlineFlag)
        barData.currentText:SetTextColor(textColor.r, textColor.g, textColor.b, textColor.a or 1)
        ApplyTextShadow(barData.currentText, display.textShadow)
      end
      
      -- Style FREE mode current text if it exists
      if barData.stackCurrentText then
        barData.stackCurrentText:SetFont(fontPath, display.fontSize or 14, outlineFlag)
        barData.stackCurrentText:SetTextColor(textColor.r, textColor.g, textColor.b, textColor.a or 1)
        ApplyTextShadow(barData.stackCurrentText, display.textShadow)
      end
      
      -- Style original max text
      if barData.maxText then
        barData.maxText:SetFont(fontPath, display.fontSize or 14, outlineFlag)
        barData.maxText:SetTextColor(0.6, 0.6, 0.6, 1)  -- Dimmer
        ApplyTextShadow(barData.maxText, display.textShadow)
      end
      
      -- Style FREE mode max text if it exists
      if barData.stackMaxText then
        barData.stackMaxText:SetFont(fontPath, display.fontSize or 14, outlineFlag)
        barData.stackMaxText:SetTextColor(0.6, 0.6, 0.6, 1)  -- Dimmer
        ApplyTextShadow(barData.stackMaxText, display.textShadow)
      end
      
      -- Show/hide based on mode and showMaxText setting
      if barData.useStackTextFrame then
        -- FREE mode - use stack frame texts
        if barData.currentText then barData.currentText:Hide() end
        if barData.maxText then barData.maxText:Hide() end
        if barData.chargeTextContainer then barData.chargeTextContainer:Hide() end
        if barData.stackTextFrame then barData.stackTextFrame:Show() end
        if display.showMaxText == false then
          if barData.stackMaxText then barData.stackMaxText:Hide() end
        else
          if barData.stackMaxText then barData.stackMaxText:Show() end
        end
      else
        -- Normal anchored mode
        if barData.stackTextFrame then barData.stackTextFrame:Hide() end
        if barData.chargeTextContainer then barData.chargeTextContainer:Show() end
        if barData.currentText then barData.currentText:Show() end
        if display.showMaxText == false then
          if barData.maxText then barData.maxText:Hide() end
        else
          if barData.maxText then barData.maxText:Show() end
        end
      end
    else
      -- Hide all stack text
      if barData.currentText then barData.currentText:Hide() end
      if barData.maxText then barData.maxText:Hide() end
      if barData.chargeTextContainer then barData.chargeTextContainer:Hide() end
      if barData.stackTextFrame then barData.stackTextFrame:Hide() end
    end
  end
  
  -- ═══════════════════════════════════════════════════════════════
  -- COOLDOWN/TIMER BAR SPECIFIC: Text positioning, strata/level and ready text
  -- ═══════════════════════════════════════════════════════════════
  if barType == "cooldown" or barType == "timer" then
    -- Store display settings for UpdateCooldownBar/UpdateTimerBar to use
    barData.showDuration = display.showDuration ~= false  -- Default true
    barData.showZeroWhenReady = display.showZeroWhenReady or false
    
    -- For timer bars, store maxDuration for tick marks (user's custom duration)
    if barType == "timer" and barData.timerID then
      local timerCfg = ns.CooldownBars.GetTimerConfig(barData.timerID)
      if timerCfg and timerCfg.tracking then
        barData.maxDuration = timerCfg.tracking.customDuration or 10
      end
    end
    
    -- Get strata settings for text containers
    local nameStrata = display.nameTextStrata or display.barFrameStrata or "HIGH"
    local nameLevel = display.nameTextLevel or (display.barFrameLevel or 10) + 25
    local durationStrata = display.durationTextStrata or display.barFrameStrata or "HIGH"
    local durationLevel = display.durationTextLevel or (display.barFrameLevel or 10) + 25
    
    -- Name text container strata/level
    if barData.nameTextContainer then
      barData.nameTextContainer:SetFrameStrata(nameStrata)
      barData.nameTextContainer:SetFrameLevel(nameLevel)
    end
    if barData.nameText then
      barData.nameText:SetDrawLayer("OVERLAY", 7)
    end
    
    -- ═══════════════════════════════════════════════════════════════
    -- NAME TEXT POSITIONING (COOLDOWN DURATION BARS)
    -- ═══════════════════════════════════════════════════════════════
    if barType == "cooldown" and barData.nameText and barData.nameTextContainer then
      local nameAnchor = display.nameAnchor or "CENTER"
      local nameOffsetX = display.nameOffsetX or 0
      local nameOffsetY = display.nameOffsetY or 0
      
      if display.showName ~= false then
        barData.nameTextContainer:ClearAllPoints()
        barData.nameText:ClearAllPoints()
        
        -- Get valid anchor point
        local validAnchor = GetValidAnchor(nameAnchor) or "CENTER"
        
        -- Position based on anchor (similar to duration text)
        if nameAnchor:find("OUTER") then
          -- Outer anchors - position container outside bar (5px gap)
          if nameAnchor == "OUTERTOP" then
            barData.nameTextContainer:SetPoint("BOTTOM", barData.bar, "TOP", nameOffsetX, 5 + nameOffsetY)
          elseif nameAnchor == "OUTERBOTTOM" then
            barData.nameTextContainer:SetPoint("TOP", barData.bar, "BOTTOM", nameOffsetX, -5 + nameOffsetY)
          elseif nameAnchor == "OUTERLEFT" then
            barData.nameTextContainer:SetPoint("RIGHT", barData.bar, "LEFT", -5 + nameOffsetX, nameOffsetY)
          elseif nameAnchor == "OUTERRIGHT" then
            barData.nameTextContainer:SetPoint("LEFT", barData.bar, "RIGHT", 5 + nameOffsetX, nameOffsetY)
          elseif nameAnchor == "OUTERCENTERLEFT" then
            barData.nameTextContainer:SetPoint("RIGHT", barData.bar, "LEFT", -5 + nameOffsetX, nameOffsetY)
          elseif nameAnchor == "OUTERCENTERRIGHT" then
            barData.nameTextContainer:SetPoint("LEFT", barData.bar, "RIGHT", 5 + nameOffsetX, nameOffsetY)
          elseif nameAnchor == "OUTERTOPLEFT" then
            barData.nameTextContainer:SetPoint("BOTTOMLEFT", barData.bar, "TOPLEFT", nameOffsetX, 5 + nameOffsetY)
          elseif nameAnchor == "OUTERTOPRIGHT" then
            barData.nameTextContainer:SetPoint("BOTTOMRIGHT", barData.bar, "TOPRIGHT", nameOffsetX, 5 + nameOffsetY)
          elseif nameAnchor == "OUTERBOTTOMLEFT" then
            barData.nameTextContainer:SetPoint("TOPLEFT", barData.bar, "BOTTOMLEFT", nameOffsetX, -5 + nameOffsetY)
          elseif nameAnchor == "OUTERBOTTOMRIGHT" then
            barData.nameTextContainer:SetPoint("TOPRIGHT", barData.bar, "BOTTOMRIGHT", nameOffsetX, -5 + nameOffsetY)
          else
            barData.nameTextContainer:SetPoint("LEFT", barData.bar, "LEFT", nameOffsetX, nameOffsetY)
          end
        else
          -- Inner anchors - position inside bar
          barData.nameTextContainer:SetPoint(validAnchor, barData.bar, validAnchor, nameOffsetX, nameOffsetY)
        end
        
        -- Position text within container
        barData.nameText:SetPoint("LEFT", barData.nameTextContainer, "LEFT", 0, 0)
        barData.nameTextContainer:Show()
      else
        barData.nameTextContainer:Hide()
      end
    end
    
    -- ═══════════════════════════════════════════════════════════════
    -- NAME TEXT POSITIONING (TIMER BARS ONLY - exact same pattern as duration text)
    -- ═══════════════════════════════════════════════════════════════
    if barType == "timer" then
      local nameAnchor = display.nameAnchor or "LEFT"
      local nameOffsetX = display.nameOffsetX or 4
      local nameOffsetY = display.nameOffsetY or 0
      
      if barData.nameText then
        -- Only proceed if showName is enabled
        if display.showName ~= false then
          if nameAnchor == "FREE" then
            -- Create wrapper frame for FREE mode if needed
            if not barData.nameTextFrame then
              barData.nameTextFrame = CreateFrame("Frame", nil, UIParent)
              barData.nameTextFrame:SetMovable(true)
              barData.nameTextFrame:SetClampedToScreen(true)
              barData.nameTextFrame:RegisterForDrag("LeftButton")
              
              -- Create new FontString for this frame
              barData.freeNameText = barData.nameTextFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
              barData.freeNameText:SetPoint("CENTER", barData.nameTextFrame, "CENTER", 0, 0)
            end
            
            -- Apply configurable frame width
            local nameFrameWidth = display.nameTextFrameWidth or 150
            barData.nameTextFrame:SetSize(nameFrameWidth, 25)
            
            -- Check if locked to bar
            local nameLocked = display.nameTextLocked
            
            -- Store display reference and bar reference for drag scripts
            barData.nameTextFrame.displayRef = display
            barData.nameTextFrame.barFrame = barData.frame
            barData.nameTextFrame:SetScript("OnDragStart", function(self)
              if not self.displayRef or self.displayRef.nameTextLocked then
                return -- Can't drag when locked
              end
              self:StartMoving()
            end)
            barData.nameTextFrame:SetScript("OnDragStop", function(self)
              self:StopMovingOrSizing()
              local point, _, relPoint, x, y = self:GetPoint()
              if self.displayRef then
                self.displayRef.nameTextPosition = { point = point, relPoint = relPoint, x = x, y = y }
              end
            end)
            
            -- Enable mouse (for dragging when unlocked)
            barData.nameTextFrame:EnableMouse(not nameLocked)
            
            -- Disable clamping when locked (bar handles its own clamping)
            barData.nameTextFrame:SetClampedToScreen(not nameLocked)
            
            barData.nameTextFrame:ClearAllPoints()
            if nameLocked then
              -- LOCKED: Anchor to bar frame with relative offset
              barData.nameTextFrame:SetParent(barData.frame)
              local offset = display.nameTextLockedOffset or { point = "RIGHT", relPoint = "LEFT", x = -5, y = 0 }
              barData.nameTextFrame:SetPoint(offset.point, barData.frame, offset.relPoint, offset.x, offset.y)
            elseif display.nameTextPosition then
              -- UNLOCKED with saved position: Anchor to UIParent
              barData.nameTextFrame:SetParent(UIParent)
              barData.nameTextFrame:SetPoint(display.nameTextPosition.point, UIParent, display.nameTextPosition.relPoint, display.nameTextPosition.x, display.nameTextPosition.y)
            else
              -- UNLOCKED no saved position: Default position relative to bar
              barData.nameTextFrame:SetParent(UIParent)
              barData.nameTextFrame:SetPoint("RIGHT", barData.bar, "LEFT", -5, 0)
            end
            barData.nameTextFrame:SetFrameStrata(nameStrata)
            barData.nameTextFrame:SetFrameLevel(nameLevel)
            barData.nameTextFrame:Show()
            
            -- Apply font settings to free name text
            local fontPath = "Fonts\\FRIZQT__.TTF"
            if LSM and display.nameFont then
              local f = LSM:Fetch("font", display.nameFont)
              if f then fontPath = f end
            end
            barData.freeNameText:SetFont(fontPath, display.nameFontSize or display.fontSize or 14, GetOutlineFlag(display.nameOutline or display.textOutline))
            local nameColor = display.nameColor or {r = 1, g = 1, b = 1, a = 1}
            barData.freeNameText:SetTextColor(nameColor.r or 1, nameColor.g or 1, nameColor.b or 1, nameColor.a or 1)
            barData.freeNameText:SetJustifyH("CENTER")
            ApplyTextShadow(barData.freeNameText, display.nameShadow)
            
            -- Set initial text content so it's visible immediately
            local timerCfg = ns.CooldownBars.GetTimerConfig(barData.timerID)
            local nameStr = (timerCfg and timerCfg.tracking and timerCfg.tracking.barName) or "Timer"
            barData.freeNameText:SetText(nameStr)
            
            -- Hide original name text, use free text
            barData.nameText:Hide()
            if barData.nameTextContainer then barData.nameTextContainer:Hide() end
            barData.useFreeNameText = true
          else
            -- Hide free text frame if it exists
            if barData.nameTextFrame then
              barData.nameTextFrame:Hide()
              barData.nameTextFrame:EnableMouse(false)
              barData.useFreeNameText = false
            end
            -- Show original name text
            barData.nameText:Show()
            if barData.nameTextContainer then barData.nameTextContainer:Show() end
            -- Get valid anchor
            local validAnchor = GetValidAnchor(nameAnchor) or "LEFT"
            -- Position the text (same pattern as duration text)
            barData.nameText:ClearAllPoints()
            barData.nameText:SetPoint(validAnchor, barData.nameTextContainer or barData.bar, validAnchor, nameOffsetX, nameOffsetY)
          end
        else
          -- showName is false - hide everything
          barData.nameText:Hide()
          if barData.nameTextContainer then barData.nameTextContainer:Hide() end
          if barData.nameTextFrame then
            barData.nameTextFrame:Hide()
            barData.nameTextFrame:EnableMouse(false)
          end
          barData.useFreeNameText = false
        end
      end
    end
    
    -- ═══════════════════════════════════════════════════════════════
    -- DURATION TEXT POSITIONING (same pattern as charge bar timer text)
    -- ═══════════════════════════════════════════════════════════════
    local durationAnchor = display.durationAnchor or "RIGHT"
    local durationOffsetX = display.durationAnchorOffsetX or -4
    local durationOffsetY = display.durationAnchorOffsetY or 0
    
    if barData.text then
      -- Only proceed if showDuration is enabled
      if display.showDuration ~= false then
        if durationAnchor == "FREE" then
          -- Create wrapper frame for FREE mode if needed
          if not barData.durationTextFrame then
            barData.durationTextFrame = CreateFrame("Frame", nil, UIParent)
            barData.durationTextFrame:SetMovable(true)
            barData.durationTextFrame:SetClampedToScreen(true)
            barData.durationTextFrame:RegisterForDrag("LeftButton")
            
            -- Create new FontString for this frame
            barData.freeDurationText = barData.durationTextFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            barData.freeDurationText:SetPoint("CENTER", barData.durationTextFrame, "CENTER", 0, 0)
          end
          
          -- Apply configurable frame width
          local durationFrameWidth = display.durationTextFrameWidth or 60
          barData.durationTextFrame:SetSize(durationFrameWidth, 25)
          
          -- Check if locked to bar
          local durationLocked = display.durationTextLocked
          
          -- Store display reference and bar reference for drag scripts
          barData.durationTextFrame.displayRef = display
          barData.durationTextFrame.barFrame = barData.frame
          barData.durationTextFrame:SetScript("OnDragStart", function(self)
            if not self.displayRef or self.displayRef.durationTextLocked then
              return -- Can't drag when locked
            end
            self:StartMoving()
          end)
          barData.durationTextFrame:SetScript("OnDragStop", function(self)
            self:StopMovingOrSizing()
            local point, _, relPoint, x, y = self:GetPoint()
            if self.displayRef then
              self.displayRef.durationTextPosition = { point = point, relPoint = relPoint, x = x, y = y }
            end
          end)
          
          -- Enable mouse (for dragging when unlocked)
          barData.durationTextFrame:EnableMouse(not durationLocked)
          
          -- Disable clamping when locked (bar handles its own clamping)
          barData.durationTextFrame:SetClampedToScreen(not durationLocked)
          
          barData.durationTextFrame:ClearAllPoints()
          if durationLocked then
            -- LOCKED: Anchor to bar frame with relative offset
            barData.durationTextFrame:SetParent(barData.frame)
            local offset = display.durationTextLockedOffset or { point = "LEFT", relPoint = "RIGHT", x = 5, y = 0 }
            barData.durationTextFrame:SetPoint(offset.point, barData.frame, offset.relPoint, offset.x, offset.y)
          elseif display.durationTextPosition then
            -- UNLOCKED with saved position: Anchor to UIParent
            barData.durationTextFrame:SetParent(UIParent)
            barData.durationTextFrame:SetPoint(display.durationTextPosition.point, UIParent, display.durationTextPosition.relPoint, display.durationTextPosition.x, display.durationTextPosition.y)
          else
            -- UNLOCKED no saved position: Default position relative to bar
            barData.durationTextFrame:SetParent(UIParent)
            barData.durationTextFrame:SetPoint("LEFT", barData.bar, "RIGHT", 5, 0)
          end
          barData.durationTextFrame:SetFrameStrata(durationStrata)
          barData.durationTextFrame:SetFrameLevel(durationLevel)
          barData.durationTextFrame:Show()
          
          -- Apply font settings to free duration text
          local fontPath = "Fonts\\FRIZQT__.TTF"
          if LSM and display.durationFont then
            local f = LSM:Fetch("font", display.durationFont)
            if f then fontPath = f end
          end
          barData.freeDurationText:SetFont(fontPath, display.durationFontSize or 14, GetOutlineFlag(display.durationOutline))
          local durColor = display.durationColor or {r = 1, g = 1, b = 0.5, a = 1}
          barData.freeDurationText:SetTextColor(durColor.r or 1, durColor.g or 1, durColor.b or 0.5, durColor.a or 1)
          barData.freeDurationText:SetJustifyH("CENTER")
          ApplyTextShadow(barData.freeDurationText, display.durationShadow)
          
          -- Set initial "0" text so it's visible immediately in options panel
          barData.freeDurationText:SetText("0")
          
          -- Hide original duration text, use free text
          barData.text:Hide()
          if barData.durationTextContainer then barData.durationTextContainer:Hide() end
          barData.useFreeDurationText = true
        else
          -- Hide free text frame if it exists
          if barData.durationTextFrame then
            barData.durationTextFrame:Hide()
            barData.durationTextFrame:EnableMouse(false)
            barData.useFreeDurationText = false
          end
          -- Show original duration text
          barData.text:Show()
          if barData.durationTextContainer then barData.durationTextContainer:Show() end
          -- Get valid anchor
          local validAnchor = GetValidAnchor(durationAnchor) or "RIGHT"
          -- Position the text (same as before)
          barData.text:ClearAllPoints()
          barData.text:SetPoint(validAnchor, barData.durationTextContainer or barData.bar, validAnchor, durationOffsetX, durationOffsetY)
          -- Also position readyText at same location
          if barData.readyText then
            barData.readyText:ClearAllPoints()
            barData.readyText:SetPoint(validAnchor, barData.durationTextContainer or barData.bar, validAnchor, durationOffsetX, durationOffsetY)
          end
        end
      else
        -- showDuration is false - hide everything
        barData.text:Hide()
        if barData.durationTextContainer then barData.durationTextContainer:Hide() end
        if barData.durationTextFrame then
          barData.durationTextFrame:Hide()
          barData.durationTextFrame:EnableMouse(false)
        end
        barData.useFreeDurationText = false
      end
    end
    
    -- Duration text container strata/level
    if barData.durationTextContainer then
      barData.durationTextContainer:SetFrameStrata(durationStrata)
      barData.durationTextContainer:SetFrameLevel(durationLevel)
    end
    if barData.text then
      barData.text:SetDrawLayer("OVERLAY", 7)
    end
    if barData.readyText then
      barData.readyText:SetDrawLayer("OVERLAY", 7)
    end
    -- FREE mode duration frame
    if barData.durationTextFrame then
      barData.durationTextFrame:SetFrameStrata(durationStrata)
      barData.durationTextFrame:SetFrameLevel(durationLevel)
    end
    if barData.freeDurationText then
      barData.freeDurationText:SetDrawLayer("OVERLAY", 7)
    end
    
    -- Ready text styling (same font as duration but can have different color)
    if barData.readyText then
      local fontPath = "Fonts\\FRIZQT__.TTF"
      if LSM and display.durationFont then
        local f = LSM:Fetch("font", display.durationFont)
        if f then fontPath = f end
      end
      barData.readyText:SetFont(fontPath, display.durationFontSize or 14, GetOutlineFlag(display.durationOutline))
      -- Ready text color: use readyColor if set, otherwise use bar color
      local readyColor = display.readyColor or display.barColor or {r = 0.3, g = 1, b = 0.3, a = 1}
      barData.readyText:SetTextColor(readyColor.r or 0.3, readyColor.g or 1, readyColor.b or 0.3, readyColor.a or 1)
      ApplyTextShadow(barData.readyText, display.durationShadow)
      
      -- Show/hide ready text based on setting
      -- For timer bars, default to hidden (showReadyText must be explicitly true)
      local showReady = display.showReadyText
      if barType == "timer" then
        showReady = (showReady == true)  -- Must be explicitly true for timer bars
      end
      
      if not showReady then
        barData.readyText:SetText("")  -- Clear text instead of hiding (alpha is controlled by curves)
        barData.readyText:SetAlpha(0)  -- Also hide immediately
      else
        barData.readyText:SetText(display.readyText or "Ready")
      end
      
      -- ═══════════════════════════════════════════════════════════════
      -- READY TEXT POSITIONING
      -- ═══════════════════════════════════════════════════════════════
      local readyAnchor = display.readyTextAnchor or "RIGHT"
      local readyOffsetX = display.readyTextOffsetX or 0
      local readyOffsetY = display.readyTextOffsetY or 0
      
      if readyAnchor == "FREE" then
        -- Create wrapper frame for FREE mode if needed
        if not barData.readyTextFrame then
          barData.readyTextFrame = CreateFrame("Frame", nil, UIParent)
          barData.readyTextFrame:SetMovable(true)
          barData.readyTextFrame:SetClampedToScreen(true)
          barData.readyTextFrame:RegisterForDrag("LeftButton")
          
          -- Create new FontString for this frame
          barData.freeReadyText = barData.readyTextFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
          barData.freeReadyText:SetPoint("CENTER", barData.readyTextFrame, "CENTER", 0, 0)
        end
        
        -- Apply size
        barData.readyTextFrame:SetSize(80, 25)
        
        -- Store display reference for drag scripts
        barData.readyTextFrame.displayRef = display
        barData.readyTextFrame:SetScript("OnDragStart", function(self)
          local locked = self.displayRef and self.displayRef.readyTextLocked
          if not locked then
            self:StartMoving()
          end
        end)
        barData.readyTextFrame:SetScript("OnDragStop", function(self)
          self:StopMovingOrSizing()
          local point, _, relPoint, x, y = self:GetPoint()
          if self.displayRef then
            self.displayRef.readyTextPosition = { point = point, relPoint = relPoint, x = x, y = y }
          end
        end)
        
        -- Enable mouse
        barData.readyTextFrame:EnableMouse(true)
        
        barData.readyTextFrame:ClearAllPoints()
        if display.readyTextPosition then
          barData.readyTextFrame:SetPoint(display.readyTextPosition.point, UIParent, display.readyTextPosition.relPoint, display.readyTextPosition.x, display.readyTextPosition.y)
        else
          -- Default: position relative to bar
          local fX, fY = barData.bar:GetCenter()
          if fX and fY then
            barData.readyTextFrame:SetPoint("CENTER", UIParent, "BOTTOMLEFT", fX, fY)
          else
            barData.readyTextFrame:SetPoint("RIGHT", frame, "RIGHT", -4, 0)
          end
        end
        -- Use ready text specific strata/level, falling back to duration settings
        local readyStrata = display.readyTextStrata or durationStrata
        local readyLevel = display.readyTextLevel or durationLevel
        barData.readyTextFrame:SetFrameStrata(readyStrata)
        barData.readyTextFrame:SetFrameLevel(readyLevel)
        barData.readyTextFrame:Show()
        
        -- Style and setup free ready text
        barData.freeReadyText:SetFont(fontPath, display.durationFontSize or 14, GetOutlineFlag(display.durationOutline))
        barData.freeReadyText:SetTextColor(readyColor.r or 0.3, readyColor.g or 1, readyColor.b or 0.3, readyColor.a or 1)
        ApplyTextShadow(barData.freeReadyText, display.durationShadow)
        if display.showReadyText == false then
          barData.freeReadyText:SetText("")
        else
          barData.freeReadyText:SetText(display.readyText or "Ready")
        end
        
        -- Hide original ready text, use free
        barData.readyText:Hide()
        barData.useFreeReadyText = true
      else
        -- Hide free ready text frame if it exists
        if barData.readyTextFrame then
          barData.readyTextFrame:Hide()
          barData.readyTextFrame:EnableMouse(false)
          barData.useFreeReadyText = false
        end
        -- Show original ready text and position it
        barData.readyText:Show()
        barData.readyText:ClearAllPoints()
        local validAnchor = GetValidAnchor(readyAnchor) or "RIGHT"
        if barData.durationTextContainer then
          barData.readyText:SetPoint(validAnchor, barData.durationTextContainer, validAnchor, readyOffsetX, readyOffsetY)
          -- Apply strata to container if specified
          local readyStrata = display.readyTextStrata or durationStrata
          local readyLevel = display.readyTextLevel or durationLevel
          barData.durationTextContainer:SetFrameStrata(readyStrata)
          barData.durationTextContainer:SetFrameLevel(readyLevel)
        else
          barData.readyText:SetPoint(validAnchor, barData.bar, validAnchor, readyOffsetX, readyOffsetY)
        end
        barData.readyText:SetDrawLayer("OVERLAY", 7)
      end
    end
    
    -- Ready fill color AND texture (matches bar settings when ready)
    if barData.readyFill then
      local texturePath = GetTexturePath(ns.API.BarTextureName(display, display.texture) or "Blizzard")
      barData.readyFill:SetStatusBarTexture(texturePath)
      local barColor = display.barColor or {r = 1, g = 0.5, b = 0.2, a = 1}
      barData.readyFill:SetStatusBarColor(barColor.r or 1, barColor.g or 0.5, barColor.b or 0.2, barColor.a or 1)
      -- Set orientation to match main bar (for proper vertical texture rotation)
      barData.readyFill:SetOrientation(isVertical and "VERTICAL" or "HORIZONTAL")
      barData.readyFill:SetRotatesTexture((display.rotateTexture == true) or (display.rotateTexture ~= false and isVertical))
      
      -- For timer bars, hide readyFill unless showReadyText is explicitly true
      if barType == "timer" and display.showReadyText ~= true then
        barData.readyFill:SetAlpha(0)
      end
    end
    
    -- ═══════════════════════════════════════════════════════════════
    -- TICK MARKS (for timer bars - time interval dividers)
    -- Uses Line objects like ArcUI_Display.lua aura bars
    -- ═══════════════════════════════════════════════════════════════
    if barType == "timer" and barData.tickOverlay and barData.tickMarks then
      -- Hide all existing tick marks first
      for _, tick in ipairs(barData.tickMarks) do
        tick:Hide()
      end
      
      if display.showTickMarks then
        local maxDuration = barData.maxDuration or 10
        local tickColor = display.tickColor or {r = 0, g = 0, b = 0, a = 0.8}
        local tickThickness = (display.tickThickness or 2) * scale
        local tickMode = display.tickMode or "all"
        
        -- Get bar dimensions for positioning
        -- For vertical bars, width/height are swapped in frame size
        local barLength = (display.width or 200) * scale   -- The long dimension
        local barThickness = (display.height or 20) * scale -- The short dimension
        
        -- Build list of tick positions (as fraction 0-1)
        local tickPositions = {}
        
        -- STACK BAR AUTO-TICKS: divides bar evenly at each stack boundary
        local isStackBar = cfg.tracking and cfg.tracking.barMode == "stack"
        local useAutoStackTicks = isStackBar and (display.autoStackTicks ~= false)  -- default true for stack bars
        
        if useAutoStackTicks and isStackBar then
          -- Stack mode: one tick per stack boundary
          local maxStacks = cfg.tracking.maxStacks or 4
          for i = 1, maxStacks - 1 do
            table.insert(tickPositions, i / maxStacks)
          end
        elseif tickMode == "custom" then
          -- Custom mode: use specific values from abilityThresholds or customTickValues
          local customAsPercent = display.customTicksAsPercent
          if cfg.abilityThresholds then
            for _, threshold in ipairs(cfg.abilityThresholds) do
              if threshold.enabled and threshold.cost then
                local pos
                if customAsPercent then
                  pos = threshold.cost / 100
                else
                  pos = threshold.cost / maxDuration
                end
                if pos > 0 and pos < 1 then
                  table.insert(tickPositions, pos)
                end
              end
            end
          end
        elseif tickMode == "percent" then
          -- Percent mode: ticks at percentage intervals
          local tickPercent = display.tickPercent or 10
          local numTicks = math.floor(100 / tickPercent) - 1
          for i = 1, numTicks do
            local pos = (i * tickPercent) / 100
            if pos > 0 and pos < 1 then
              table.insert(tickPositions, pos)
            end
          end
        else  -- "all" mode (default)
          -- All mode: one tick per second
          local tickInterval = display.tickMarkInterval or 1
          local numTicks = math.floor(maxDuration / tickInterval) - 1
          for i = 1, numTicks do
            local pos = (i * tickInterval) / maxDuration
            if pos > 0 and pos < 1 then
              table.insert(tickPositions, pos)
            end
          end
        end
        
        -- Sort positions
        table.sort(tickPositions)
        
        -- Limit to 30 ticks max (we pre-created 30 lines)
        local numTicks = math.min(#tickPositions, 30)
        
        -- Render ticks using SetStartPoint/SetEndPoint (like aura bars)
        for i = 1, numTicks do
          local tick = barData.tickMarks[i]
          if tick then
            local position = tickPositions[i]
            
            if isVertical then
              -- Vertical bar: horizontal tick marks across the bar
              -- barLength is the height, barThickness is the width
              local yPos = -(barLength * position)
              tick:SetStartPoint("TOPLEFT", barData.tickOverlay, 0, yPos)
              tick:SetEndPoint("TOPLEFT", barData.tickOverlay, barThickness, yPos)
            else
              -- Horizontal bar: vertical tick marks across the bar
              local xPos = barLength * position
              tick:SetStartPoint("TOPLEFT", barData.tickOverlay, xPos, 0)
              tick:SetEndPoint("TOPLEFT", barData.tickOverlay, xPos, -barThickness)
            end
            
            -- Use PixelUtil for crisp tick width
            local pixelThickness = PixelUtil.GetNearestPixelSize(tickThickness, barData.tickOverlay:GetEffectiveScale(), tickThickness)
            tick:SetThickness(pixelThickness)
            tick:SetColorTexture(tickColor.r or 0, tickColor.g or 0, tickColor.b or 0, tickColor.a or 0.8)
            tick:Show()
          end
        end
        
        -- Hide unused ticks
        for i = numTicks + 1, 30 do
          if barData.tickMarks[i] then
            barData.tickMarks[i]:Hide()
          end
        end
      end
    end
  end
  
  -- Timer bars have no update loop, so their hide rules are checked here.
  if barType == "timer" then
    UpdateTimerBar(barData)
  elseif cfg.tracking.enabled then
    frame:Show()
  else
    frame:Hide()
  end
end

-- Legacy compatibility wrapper
function ns.CooldownBars.ApplyBarSettings(spellID, barType)
  ns.CooldownBars.ApplyAppearance(spellID, barType)
end

-- ===================================================================
-- FORCE UPDATE (re-evaluates visibility and state)
-- Called when behavior settings change (hideWhenReady, hideWhen conditions, etc.)
-- ===================================================================
function ns.CooldownBars.ForceUpdate(spellID, barType)
  if not spellID or not barType then return end
  
  local baseType = GetBaseBarType(barType)
  local _, inst = barType:match("^(%a+)_(%d+)$")
  local instance = inst and tonumber(inst) or 1
  local barID = MakeBarID(spellID, instance)
  
  -- Normalize for downstream checks
  barType = baseType
  
  if barType == "cooldown" then
    local barIndex = ns.CooldownBars.activeCooldowns[barID]
    if barIndex then
      local barData = ns.CooldownBars.bars[barIndex]
      if barData then
        UpdateCooldownBar(barData)
      end
    end
  elseif baseType == "charge" then
    local barIndex = ns.CooldownBars.activeCharges[barID]
    if barIndex then
      local barData = ns.CooldownBars.chargeBars[barIndex]
      if barData then
        -- Force charge info refresh before update
        barData.needsChargeRefresh = true
        UpdateChargeBar(barData)
      end
    end
  elseif baseType == "resource" then
    local barIndex = ns.CooldownBars.activeResources[spellID]
    if barIndex then
      local barData = ns.CooldownBars.resourceBars[barIndex]
      if barData then
        UpdateResourceBar(barData)
      end
    end
  elseif barType == "timer" then
    -- Timer bars: spellID parameter is actually timerID
    local barIndex = ns.CooldownBars.activeTimers[spellID]
    if barIndex then
      local barData = ns.CooldownBars.timerBars[barIndex]
      if barData then
        UpdateTimerBar(barData)
      end
    end
  end
end

-- ===================================================================
-- OPEN OPTIONS FOR BAR (right-click to edit)
-- Opens the options panel and selects the Appearance tab with this bar selected
-- ===================================================================
function ns.CooldownBars.OpenOptionsForBar(barType, spellID)
  local AceConfigDialog = LibStub("AceConfigDialog-3.0")
  
  -- Check if options panel is already open - if not, do nothing
  local panelIsOpen = AceConfigDialog.OpenFrames and AceConfigDialog.OpenFrames["ArcUI"]
  if not panelIsOpen then
    return  -- Don't open panel, just ignore the click
  end
  
  -- Set the selected bar in AppearanceOptions
  -- Format: "cd_barType_spellID" e.g. "cd_cooldown_12345" or "cd_charge_2_67890"
  -- For timer bars: "timer_timerID" e.g. "timer_1"
  if ns.AppearanceOptions and ns.AppearanceOptions.SetSelectedBar then
    if barType == "timer" then
      -- Timer bars use "timer_timerID" format
      ns.AppearanceOptions.SetSelectedBar("timer", spellID)
    else
      -- Cooldown/charge/resource bars use "cd_barType_spellID" format
      -- barType may include instance suffix like "cooldown_2"
      ns.AppearanceOptions.SetSelectedBar("cd_" .. barType, spellID)
    end
  end
  
  -- Refresh the options to show updated selection
  local AceConfigRegistry = LibStub("AceConfigRegistry-3.0")
  AceConfigRegistry:NotifyChange("ArcUI")
  
  -- Select the appearance tab (now under bars)
  AceConfigDialog:SelectGroup("ArcUI", "cooldowns", "appearance")
  
  if ns.devMode then
    print(string.format("|cff00FFFF[ArcUI Debug]|r CooldownBars.OpenOptionsForBar: %s %d", barType, spellID))
  end
end

-- ===================================================================
-- UPDATE TOGGLEBARTYPE TO USE NEW FUNCTIONS
-- ===================================================================
function ns.CooldownBars.ToggleBarType(spellID, barType, enable, instance)
  if not spellID then return end
  instance = instance or 1
  
  -- Extract base barType from potentially suffixed key (e.g. "cooldown_2" -> "cooldown")
  local baseType = GetBaseBarType(barType)
  -- If barType had a suffix, extract instance from it
  local _, suffixInst = barType:match("^(%a+)_(%d+)$")
  if suffixInst then
    instance = tonumber(suffixInst)
  end
  
  if baseType == "cooldown" then
    if enable then
      ns.CooldownBars.AddCooldownBar(spellID, instance)
    else
      ns.CooldownBars.RemoveCooldownBar(spellID, instance)
    end
  elseif baseType == "charge" then
    if enable then
      ns.CooldownBars.AddChargeBar(spellID, instance)
    else
      ns.CooldownBars.RemoveChargeBar(spellID, instance)
    end
  elseif baseType == "resource" then
    if enable then
      ns.CooldownBars.AddResourceBar(spellID)
    else
      ns.CooldownBars.RemoveResourceBar(spellID)
    end
  end
  
  ns.CooldownBars.SaveBarConfig()
end

-- ===================================================================
-- INITIALIZATION
-- ===================================================================
local initFrame = CreateFrame("Frame")
initFrame:RegisterEvent("PLAYER_LOGIN")
initFrame:RegisterEvent("PLAYER_LOGOUT")
initFrame:RegisterEvent("PLAYER_LEAVING_WORLD")  -- Fires when switching characters
initFrame:RegisterEvent("PLAYER_REGEN_ENABLED")  -- For processing pending scans queued during combat
initFrame:RegisterEvent("SPELLS_CHANGED")
initFrame:RegisterEvent("PLAYER_TALENT_UPDATE")
initFrame:RegisterEvent("PLAYER_SPECIALIZATION_CHANGED")
initFrame:RegisterEvent("TRAIT_CONFIG_UPDATED")  -- Fires when talents change (more reliable)
initFrame:SetScript("OnEvent", function(self, event)
  if event == "PLAYER_LOGIN" then
    C_Timer.After(1.5, function()
      -- ALWAYS restore saved bars first (even in combat)
      -- This prevents losing bars on combat reload
      ns.CooldownBars.RestoreBarConfig()
      
      -- Apply spec/talent visibility after restoration
      C_Timer.After(0.1, function()
        ns.CooldownBars.UpdateBarVisibilityForSpec()
      end)
      
      -- Only scan spells if not in combat (scan can wait, restore cannot)
      if not InCombatLockdown() then
        local count = ns.CooldownBars.ScanPlayerSpells()
        if ns.devMode then
          print("|cff00ff00[ArcUI CooldownBars]|r Found " .. count .. " spells. Use /cdbar to test.")
        end
      else
        -- Queue scan for when combat ends
        ns.CooldownBars._pendingScan = true
        Log("In combat - bars restored, spell scan queued for after combat")
      end
    end)
  elseif event == "PLAYER_LOGOUT" or event == "PLAYER_LEAVING_WORLD" then
    -- Save on both logout and character switch
    ns.CooldownBars.SaveBarConfig()
  elseif event == "PLAYER_REGEN_ENABLED" then
    -- Process pending scan queued during combat
    if ns.CooldownBars._pendingScan then
      ns.CooldownBars._pendingScan = nil
      C_Timer.After(0.5, function()
        if not InCombatLockdown() then
          ns.CooldownBars.ScanPlayerSpells()
        end
      end)
    end
  elseif event == "SPELLS_CHANGED" then
    if not InCombatLockdown() then
      C_Timer.After(1, function()
        if not InCombatLockdown() then
          ns.CooldownBars.ScanPlayerSpells()
        else
          ns.CooldownBars._pendingScan = true
        end
      end)
    else
      -- Queue scan for when combat ends
      ns.CooldownBars._pendingScan = true
    end
  elseif event == "PLAYER_TALENT_UPDATE" or event == "TRAIT_CONFIG_UPDATED" then
    -- Talents changed - need to check if max charges changed for charge bars
    -- Also update bar visibility based on talent conditions
    if not InCombatLockdown() then
      C_Timer.After(0.5, function()
        if not InCombatLockdown() then
          ns.CooldownBars.ScanPlayerSpells()
          -- Check max charges for all charge bars using arc detectors
          if ns.CooldownBars.RefreshAllChargeBarMaxCharges then
            ns.CooldownBars.RefreshAllChargeBarMaxCharges()
          end
          -- Update bar visibility (talent conditions may have changed)
          ns.CooldownBars.UpdateBarVisibilityForSpec()
        else
          ns.CooldownBars._pendingScan = true
        end
      end)
    else
      -- Queue scan for when combat ends
      ns.CooldownBars._pendingScan = true
    end
  elseif event == "PLAYER_SPECIALIZATION_CHANGED" then
    -- Update bar visibility based on new spec
    if not InCombatLockdown() then
      C_Timer.After(0.5, function()
        if not InCombatLockdown() then
          -- Rescan spells for new spec (some spells change between specs)
          ns.CooldownBars.ScanPlayerSpells()
          -- Update bar visibility (show/hide based on spec)
          ns.CooldownBars.UpdateBarVisibilityForSpec()
        else
          ns.CooldownBars._pendingScan = true
        end
      end)
    else
      -- Queue scan for when combat ends
      ns.CooldownBars._pendingScan = true
    end
  end
end)

-- ===================================================================
-- SLASH COMMAND
-- ===================================================================
SLASH_ARCUICDB1 = "/cdbar"
SlashCmdList["ARCUICDB"] = function(msg)
  msg = msg and msg:lower():trim() or ""
  
  if msg == "scan" then
    local count = ns.CooldownBars.ScanPlayerSpells()
    print("|cff00ff00[ArcUI]|r Scanned " .. count .. " spells")
    
  elseif msg == "list" then
    print("|cff00ff00[ArcUI]|r Spell Catalog (" .. #ns.CooldownBars.spellCatalog .. " spells):")
    for i, data in ipairs(ns.CooldownBars.spellCatalog) do
      if i <= 25 then
        local tags = ""
        if data.hasCharges then tags = tags .. " |cff00ccff[C" .. data.maxCharges .. "]|r" end
        if data.isTalent then tags = tags .. " |cff00ff00[T]|r" end
        if data.hasResourceCost then tags = tags .. " |cffcc33cc[R]|r" end
        print(string.format("  %d. %s (ID:%d)%s", i, data.name, data.spellID, tags))
      elseif i == 26 then
        print("  ... and " .. (#ns.CooldownBars.spellCatalog - 25) .. " more")
      end
    end
    
  elseif msg == "active" then
    print("|cff00ff00[ArcUI]|r Active Bars:")
    local count = 0
    for barID in pairs(ns.CooldownBars.activeCooldowns) do
      local sid, inst = ParseBarID(barID)
      local name = C_Spell.GetSpellName(sid) or "?"
      local instStr = inst > 1 and (" #" .. inst) or ""
      print("  |cffff8000CD:|r " .. name .. " (" .. sid .. ")" .. instStr)
      count = count + 1
    end
    for spellID in pairs(ns.CooldownBars.activeResources) do
      local name = C_Spell.GetSpellName(spellID) or "?"
      print("  |cffcc33ccRES:|r " .. name .. " (" .. spellID .. ")")
      count = count + 1
    end
    for barID in pairs(ns.CooldownBars.activeCharges) do
      local sid, inst = ParseBarID(barID)
      local name = C_Spell.GetSpellName(sid) or "?"
      local instStr = inst > 1 and (" #" .. inst) or ""
      print("  |cff00ccccCHG:|r " .. name .. " (" .. sid .. ")" .. instStr)
      count = count + 1
    end
    if count == 0 then
      print("  (none)")
    end
    
  elseif msg == "debug" then
    print("|cff00ff00[ArcUI]|r Debug Log (last 15):")
    local start = math.max(1, #ns.CooldownBars.debugLog - 14)
    for i = start, #ns.CooldownBars.debugLog do
      print("  " .. (ns.CooldownBars.debugLog[i] or ""))
    end
    
  elseif msg == "save" then
    ns.CooldownBars.SaveBarConfig()
    print("|cff00ff00[ArcUI]|r Saved cooldown bar configuration")
    
  elseif msg == "dbdump" then
    -- Debug: Dump both runtime and saved DB state
    print("|cff00ff00[ArcUI]|r === RUNTIME STATE ===")
    print("  activeCooldowns: " .. (function() local n = 0 for _ in pairs(ns.CooldownBars.activeCooldowns) do n = n + 1 end return n end)() .. " bars")
    for barID, idx in pairs(ns.CooldownBars.activeCooldowns) do
      print("    " .. tostring(barID) .. " -> slot " .. idx)
    end
    print("  activeCharges: " .. (function() local n = 0 for _ in pairs(ns.CooldownBars.activeCharges) do n = n + 1 end return n end)() .. " bars")
    for barID, idx in pairs(ns.CooldownBars.activeCharges) do
      print("    " .. tostring(barID) .. " -> slot " .. idx)
    end
    
    print("|cff00ccff[ArcUI]|r === SAVED DB STATE ===")
    local db = ns.db and ns.db.char and ns.db.char.cooldownBarSetup
    if db then
      print("  db.activeCooldowns: " .. (db.activeCooldowns and #db.activeCooldowns or "nil"))
      if db.activeCooldowns then
        for i, entry in ipairs(db.activeCooldowns) do
          if type(entry) == "table" then
            print("    [" .. i .. "] = " .. entry.spellID .. " (instance " .. (entry.instance or "?") .. ")")
          else
            print("    [" .. i .. "] = " .. tostring(entry))
          end
        end
      end
      print("  db.activeCharges: " .. (db.activeCharges and #db.activeCharges or "nil"))
      if db.activeCharges then
        for i, entry in ipairs(db.activeCharges) do
          if type(entry) == "table" then
            print("    [" .. i .. "] = " .. entry.spellID .. " (instance " .. (entry.instance or "?") .. ")")
          else
            print("    [" .. i .. "] = " .. tostring(entry))
          end
        end
      end
    else
      print("  |cffff0000cooldownBarSetup is nil!|r")
      print("  ns.db = " .. tostring(ns.db))
      print("  ns.db.char = " .. tostring(ns.db and ns.db.char))
    end
    
  elseif msg:find("^add%s+") then
    -- Add spell by ID: /cdbar add 12345
    local spellID = tonumber(msg:match("^add%s+(%d+)"))
    if spellID then
      local success, result = ns.CooldownBars.AddSpellByID(spellID)
      if success then
        print("|cff00ff00[ArcUI]|r Added to catalog: " .. result .. " (ID: " .. spellID .. ")")
      else
        print("|cffff0000[ArcUI]|r Failed: " .. (result or "Unknown error"))
      end
    else
      print("|cffff0000[ArcUI]|r Usage: /cdbar add <spellID>")
    end
    
  elseif msg:find("^remove%s+") or msg:find("^rm%s+") then
    -- Remove spell by ID: /cdbar remove 12345
    local spellID = tonumber(msg:match("^r[em]+ove?%s+(%d+)"))
    if spellID then
      local success, result = ns.CooldownBars.RemoveSpellByID(spellID)
      if success then
        print("|cff00ff00[ArcUI]|r Removed from catalog: " .. result .. " (ID: " .. spellID .. ")")
        print("|cff888888(Spell will not reappear on rescan. Use /cdbar unhide " .. spellID .. " to restore)|r")
      else
        print("|cffff0000[ArcUI]|r Failed: " .. (result or "Unknown error"))
      end
    else
      print("|cffff0000[ArcUI]|r Usage: /cdbar remove <spellID>")
    end
    
  elseif msg:find("^unhide%s+") then
    -- Unhide spell by ID: /cdbar unhide 12345
    local spellID = tonumber(msg:match("^unhide%s+(%d+)"))
    if spellID then
      local success = ns.CooldownBars.UnhideSpellByID(spellID)
      if success then
        local spellName = C_Spell.GetSpellName(spellID) or "Unknown"
        print("|cff00ff00[ArcUI]|r Unhid spell: " .. spellName .. " (ID: " .. spellID .. ")")
        print("|cff888888Use /cdbar scan to add it back to the catalog|r")
      else
        print("|cffff0000[ArcUI]|r Failed to unhide spell")
      end
    else
      print("|cffff0000[ArcUI]|r Usage: /cdbar unhide <spellID>")
    end
    
  elseif msg == "hidden" then
    local hidden = ns.CooldownBars.GetHiddenSpells()
    if #hidden == 0 then
      print("|cff00ff00[ArcUI]|r No hidden spells")
    else
      print("|cff00ff00[ArcUI]|r Hidden spells (" .. #hidden .. "):")
      for _, data in ipairs(hidden) do
        print("  " .. data.name .. " (ID: " .. data.spellID .. ")")
      end
      print("|cff888888Use /cdbar unhide <spellID> to restore|r")
    end
    
  elseif tonumber(msg) then
    -- Toggle cooldown bar by spell ID
    local spellID = tonumber(msg)
    local spellName = C_Spell.GetSpellName(spellID)
    if spellName then
      local states = ns.CooldownBars.GetBarStates(spellID)
      ns.CooldownBars.ToggleBarType(spellID, "cooldown", not states.hasCooldownBar)
    else
      print("|cffff0000[ArcUI]|r Invalid spell ID: " .. spellID)
    end
    
  else
    print("|cff00ff00[ArcUI CooldownBars]|r Commands:")
    print("  /cdbar scan - Rescan spellbook")
    print("  /cdbar list - Show spell catalog")
    print("  /cdbar active - Show active bars")
    print("  /cdbar add <spellID> - Add spell to catalog")
    print("  /cdbar remove <spellID> - Remove and hide spell")
    print("  /cdbar hidden - Show hidden spells")
    print("  /cdbar unhide <spellID> - Unhide a spell")
    print("  /cdbar save - Force save configuration")
    print("  /cdbar debug - Show debug log")
    print("  /cdbar <spellID> - Toggle cooldown bar")
  end
end

-- ===================================================================
-- INIT FUNCTION (called by ArcUI_Options.lua)
-- ===================================================================
function ns.CooldownBars.Init()
  -- Initialization is handled by event-based system above
  -- This function exists for consistency with other modules
  Log("CooldownBars.Init() called")
end

-- ===================================================================
-- TIMER BARS SUPPORT
-- Timer bars reuse the same display infrastructure as cooldown duration
-- bars, but with a custom duration source triggered by spell casts or auras
-- ===================================================================

local MAX_TIMER_BARS = 10
local TIMER_UPDATE_INTERVAL = 0.05  -- 20fps for text updates
local MAX_TIMER_DURATION = 86400    -- 24 hours - prevents integer overflow in export

-- ===================================================================
-- GET TIMER CONFIG (same structure as GetBarConfig)
-- ===================================================================
function ns.CooldownBars.GetTimerConfig(timerID)
  if not ns.db or not ns.db.char then return nil end
  
  ns.db.char.timerBarConfigs = ns.db.char.timerBarConfigs or {}
  
  if not ns.db.char.timerBarConfigs[timerID] then
    -- Use same structure as cooldown bar configs
    ns.db.char.timerBarConfigs[timerID] = {
      tracking = {
        enabled = true,
        timerID = timerID,
        barType = "timer",
        barMode = "timer",            -- "timer" or "stack"
        triggerType = "spellcast",    -- "spellcast", "Aura Gained", "Aura Lost"
        triggerSpellID = 0,           -- For spellcast triggers
        triggerCooldownID = 0,        -- CDM cooldownID for aura triggers
        auraType = "normal",          -- "normal" (buff/debuff) or "totem" (pet/totem/ground)
        customDuration = 10,
        barName = "Timer",
        iconTextureID = 134400,
        preset = "arcui",
        -- Stack bar settings (only used when barMode = "stack")
        maxStacks = 4,
        stackDuration = 20,
        stackExpireByDuration = true,
        stackResetOnDeath = true,
        resetOnDeath = true,          -- Timer/toggle: reset bar when player dies
        resetOnRetrigger = true,      -- Timer: restart timer if trigger fires while active
        generators = {},
        spenders = {},
        suppressors = {},
      },
      display = DeepCopy(DISPLAY_DEFAULTS),
      behavior = {
        hideWhenInactive = true,
        hideWhen = {},
        showOnSpecs = {},
      },
    }
    
    -- Apply timer-specific defaults
    local cfg = ns.db.char.timerBarConfigs[timerID]
    cfg.display.barColor = {r = 0.8, g = 0.4, b = 1, a = 1}  -- Purple for timers
    cfg.display.showReadyText = false
  else
    -- Ensure existing configs have showReadyText set (migration)
    local cfg = ns.db.char.timerBarConfigs[timerID]
    if cfg.display and cfg.display.showReadyText == nil then
      cfg.display.showReadyText = false
    end
    -- Migration: add barMode if missing
    if cfg.tracking and not cfg.tracking.barMode then
      cfg.tracking.barMode = "timer"
    end
    -- Migration: add stack fields if missing
    if cfg.tracking then
      if not cfg.tracking.maxStacks then cfg.tracking.maxStacks = 4 end
      if not cfg.tracking.stackDuration then cfg.tracking.stackDuration = 20 end
      -- Migrate from old stackExpiryMode to toggle-based fields
      if cfg.tracking.stackExpiryMode then
        local mode = cfg.tracking.stackExpiryMode
        cfg.tracking.stackExpireByDuration = (mode == "duration")
        cfg.tracking.stackResetOnDeath = (mode ~= "never")
        cfg.tracking.stackExpiryMode = nil  -- Remove old field
      end
      if cfg.tracking.stackExpireByDuration == nil then
        cfg.tracking.stackExpireByDuration = (cfg.tracking.stackDuration or 0) > 0
      end
      if cfg.tracking.stackResetOnDeath == nil then cfg.tracking.stackResetOnDeath = true end
      if cfg.tracking.resetOnDeath == nil then cfg.tracking.resetOnDeath = true end
      if cfg.tracking.resetOnRetrigger == nil then cfg.tracking.resetOnRetrigger = true end
      if not cfg.tracking.generators then cfg.tracking.generators = {} end
      if not cfg.tracking.spenders then cfg.tracking.spenders = {} end
      if not cfg.tracking.suppressors then cfg.tracking.suppressors = {} end
    end
  end
  
  return ns.db.char.timerBarConfigs[timerID]
end

-- Extend GetBarConfig to handle timer type
local originalGetBarConfig = ns.CooldownBars.GetBarConfig
function ns.CooldownBars.GetBarConfig(idOrTimerID, barType)
  if barType == "timer" then
    return ns.CooldownBars.GetTimerConfig(idOrTimerID)
  end
  return originalGetBarConfig(idOrTimerID, barType)
end

-- Clamp all timer durations on load to prevent integer overflow
-- Fixes broken configs where users entered values like 99999999
local function ClampAllTimerDurations()
  if not ns.db or not ns.db.char or not ns.db.char.timerBarConfigs then return end
  for timerID, cfg in pairs(ns.db.char.timerBarConfigs) do
    if cfg.tracking and cfg.tracking.customDuration then
      local d = cfg.tracking.customDuration
      if d > MAX_TIMER_DURATION or d < 0 then
        cfg.tracking.customDuration = math.min(math.max(d, 0.1), MAX_TIMER_DURATION)
      end
    end
  end
end
ns.CooldownBars.ClampAllTimerDurations = ClampAllTimerDurations

-- Migrate old text level defaults (13) to new defaults (35) so text renders above borders
-- ===================================================================
-- CREATE TIMER BAR (uses same structure as CreateCooldownBar)
-- ===================================================================
local function CreateTimerBar(index)
  InitCurves()
  local config = BAR_CONFIG
  
  local frame = CreateFrame("Frame", "ArcUITimerBar"..index, UIParent, "BackdropTemplate")
  frame:SetSize(config.barWidth, config.barHeight)
  frame:SetPoint("CENTER", UIParent, "CENTER", 0, -150 - (index - 1) * 35)
  frame:SetBackdrop({
    bgFile = "Interface\\Buttons\\WHITE8x8",
    edgeFile = "Interface\\Buttons\\WHITE8x8",
    edgeSize = 1,
  })
  frame:SetBackdropColor(0, 0, 0, 0.8)
  frame:SetBackdropBorderColor(0.4, 0.4, 0.4, 1)
  frame:EnableMouse(ns._arcUIOptionsOpen == true)  -- click-through unless options panel open
  frame:SetMovable(true)
  frame:RegisterForDrag("LeftButton")
  
  -- Drag handlers (same as cooldown bars)
  frame:SetScript("OnDragStart", function(self)
    if not InCombatLockdown() then
      self:StartMoving()
    end
  end)
  
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local barData = self.barData
    if barData and barData.timerID then
      local cfg = ns.CooldownBars.GetTimerConfig(barData.timerID)
      if cfg and cfg.display then
        local centerX, centerY = self:GetCenter()
        if centerX and centerY then
          local uiCenterX, uiCenterY = UIParent:GetCenter()
          cfg.display.barPosition = {
            point = "CENTER",
            relPoint = "CENTER",
            x = centerX - uiCenterX,
            y = centerY - uiCenterY,
          }
        end
      end
    end
  end)
  
  -- Right-click to open options
  frame:SetScript("OnMouseUp", function(self, button)
    if button == "RightButton" or (button == "LeftButton" and IsShiftKeyDown()) then
      local barData = self.barData
      if barData and barData.timerID then
        if ns.CooldownBars.OpenOptionsForBar then
          ns.CooldownBars.OpenOptionsForBar("timer", barData.timerID)
        end
      end
    end
  end)
  
  -- Icon border/background
  local iconBorder = frame:CreateTexture(nil, "BORDER")
  iconBorder:SetColorTexture(0, 0, 0, 1)
  iconBorder:SetSnapToPixelGrid(false)
  iconBorder:SetTexelSnappingBias(0)
  iconBorder:Hide()
  
  -- Icon
  local icon = frame:CreateTexture(nil, "ARTWORK")
  icon:SetSize(config.barHeight - 4, config.barHeight - 4)
  icon:SetPoint("LEFT", frame, "LEFT", 2, 0)
  icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  icon:SetSnapToPixelGrid(false)
  icon:SetTexelSnappingBias(0)
  
  -- Status bar
  local bar = CreateFrame("StatusBar", nil, frame)
  bar:SetPoint("LEFT", icon, "RIGHT", 4, 0)
  bar:SetPoint("RIGHT", frame, "RIGHT", -4, 0)
  bar:SetPoint("TOP", frame, "TOP", 0, -3)
  bar:SetPoint("BOTTOM", frame, "BOTTOM", 0, 3)
  bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
  bar:SetStatusBarColor(0.8, 0.4, 1, 1)
  bar:SetMinMaxValues(0, 1)
  bar:SetValue(1)
  ConfigureStatusBar(bar)
  
  -- Bar background
  local barBg = bar:CreateTexture(nil, "BACKGROUND")
  barBg:SetAllPoints()
  barBg:SetTexture("Interface\\TargetingFrame\\UI-StatusBar")
  barBg:SetVertexColor(0.15, 0.15, 0.15, 0.9)
  barBg:SetSnapToPixelGrid(false)
  barBg:SetTexelSnappingBias(0)
  
  -- Ready fill
  local readyFill = CreateFrame("StatusBar", nil, bar)
  readyFill:SetAllPoints()
  readyFill:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
  readyFill:SetStatusBarColor(0.3, 1, 0.3, 1)
  readyFill:SetMinMaxValues(0, 1)
  readyFill:SetValue(1)
  readyFill:SetAlpha(0)
  ConfigureStatusBar(readyFill)
  
  -- Bar border frame (4 textures like cooldown bars)
  local barBorderFrame = CreateFrame("Frame", nil, frame)
  barBorderFrame:SetAllPoints(frame)
  barBorderFrame:SetFrameLevel(frame:GetFrameLevel() + 23)  -- Match aura bar border level
  
  barBorderFrame.top = barBorderFrame:CreateTexture(nil, "OVERLAY")
  barBorderFrame.top:SetSnapToPixelGrid(false)
  barBorderFrame.top:SetTexelSnappingBias(0)
  
  barBorderFrame.bottom = barBorderFrame:CreateTexture(nil, "OVERLAY")
  barBorderFrame.bottom:SetSnapToPixelGrid(false)
  barBorderFrame.bottom:SetTexelSnappingBias(0)
  
  barBorderFrame.left = barBorderFrame:CreateTexture(nil, "OVERLAY")
  barBorderFrame.left:SetSnapToPixelGrid(false)
  barBorderFrame.left:SetTexelSnappingBias(0)
  
  barBorderFrame.right = barBorderFrame:CreateTexture(nil, "OVERLAY")
  barBorderFrame.right:SetSnapToPixelGrid(false)
  barBorderFrame.right:SetTexelSnappingBias(0)
  
  barBorderFrame:Hide()  -- Hidden by default
  
  -- Name text container - covers entire bar like SenseiClassResourceBar
  local nameTextContainer = CreateFrame("Frame", nil, bar)
  nameTextContainer:SetAllPoints(bar)
  nameTextContainer:SetFrameLevel(bar:GetFrameLevel() + 1)
  local nameText = nameTextContainer:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  nameText:SetPoint("LEFT", nameTextContainer, "LEFT", 4, 0)
  nameText:SetJustifyH("LEFT")
  nameText:SetTextColor(1, 1, 1, 1)
  nameText:SetShadowOffset(1, -1)
  
  -- Duration text container - covers entire bar like SenseiClassResourceBar
  local durationTextContainer = CreateFrame("Frame", nil, bar)
  durationTextContainer:SetAllPoints(bar)
  durationTextContainer:SetFrameLevel(bar:GetFrameLevel() + 1)
  local text = durationTextContainer:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  text:SetPoint("RIGHT", durationTextContainer, "RIGHT", -4, 0)
  text:SetJustifyH("RIGHT")
  text:SetTextColor(1, 1, 0.5, 1)
  text:SetShadowOffset(1, -1)
  
  -- Ready text (hidden by default for timer bars)
  local readyText = durationTextContainer:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  readyText:SetPoint("RIGHT", durationTextContainer, "RIGHT", -4, 0)
  readyText:SetJustifyH("RIGHT")
  readyText:SetTextColor(0.3, 1, 0.3, 1)
  readyText:SetShadowOffset(1, -1)
  readyText:SetText("")  -- Empty by default for timer bars
  readyText:SetAlpha(0)
  
  -- Tick overlay (for time interval markers) - same pattern as aura bars
  local tickOverlay = CreateFrame("Frame", nil, bar)
  tickOverlay:SetAllPoints(bar)
  tickOverlay:SetFrameLevel(bar:GetFrameLevel() + 2)
  
  -- Pre-create Line objects for tick marks (like ArcUI_Display.lua)
  local tickMarks = {}
  for i = 1, 30 do
    local tick = tickOverlay:CreateLine(nil, "OVERLAY")
    tick:SetDrawLayer("OVERLAY", 7)
    tick:SetColorTexture(0, 0, 0, 1)
    tick:SetThickness(2)
    tick:Hide()
    tickMarks[i] = tick
  end
  
  local barData = {
    frame = frame,
    bar = bar,
    barBg = barBg,
    readyFill = readyFill,
    barBorderFrame = barBorderFrame,
    icon = icon,
    iconBorder = iconBorder,
    nameTextContainer = nameTextContainer,
    nameText = nameText,
    durationTextContainer = durationTextContainer,
    text = text,
    readyText = readyText,
    tickOverlay = tickOverlay,
    tickMarks = tickMarks,
    -- Timer specific
    timerID = nil,
    barIndex = index,
    durObj = nil,
    startTime = nil,
    endTime = nil,
    isActive = false,
    -- Display tracking (set by ApplyAppearance)
    showDuration = true,
    showZeroWhenReady = false,
    customColor = nil,
    fillMode = "drain",
    isVertical = false,
    -- Stack bar state
    currentStacks = 0,
    stackMaxStacks = 0,
    stackExpiresAt = nil,
    isStackMode = false,
  }
  
  frame.barData = barData
  frame:Hide()
  
  ns.CooldownBars.timerBars[index] = barData
  return barData
end

local function GetOrCreateTimerBar(index)
  if not ns.CooldownBars.timerBars[index] then
    CreateTimerBar(index)
  end
  return ns.CooldownBars.timerBars[index]
end

-- ===================================================================
-- UPDATE TIMER BAR (similar to UpdateCooldownBar but with custom duration)
-- ===================================================================
UpdateTimerBar = function(barData)
  if not barData or not barData.timerID then
    if barData and barData.frame then barData.frame:Hide() end
    return
  end
  
  local timerID = barData.timerID
  local cfg = ns.CooldownBars.GetTimerConfig(timerID)
  if not cfg then return end
  
  -- Hard disable: Show toggle off = hide when panel closed; still previews when panel is open
  if not cfg.tracking.enabled and not IsOptionsPanelOpen() then
    barData.frame:Hide()
    barData.bar:SetScript("OnUpdate", nil)
    if barData.nameTextFrame then barData.nameTextFrame:Hide() end
    if barData.durationTextFrame then barData.durationTextFrame:Hide() end
    barData.isActive = false
    return
  end
  
  -- Check talent conditions
  local talentAllowed = ns.CooldownBars.ShouldShowForTimer(timerID)
  barData.hiddenByTalent = not talentAllowed
  
  local baseColor = barData.customColor or {r = 0.8, g = 0.4, b = 1, a = 1}
  
  -- Get behavior settings
  local hideWhenInactive = cfg.behavior and cfg.behavior.hideWhenInactive
  local hideWhen = GetHideWhen(cfg)
  local isStackMode = (cfg.tracking.barMode == "stack")
  barData.isStackMode = isStackMode
  
  -- For stack bars, check stack expiry (only when expire-by-duration is enabled)
  if isStackMode and barData.stackExpiresAt then
    if cfg.tracking.stackExpireByDuration ~= false then
      local stackDur = cfg.tracking.stackDuration or 0
      if stackDur > 0 and GetTime() >= barData.stackExpiresAt then
        barData.currentStacks = 0
        barData.stackExpiresAt = nil
      end
    end
  end

  -- Determine visibility
  local shouldShow = true
  if not talentAllowed then shouldShow = false end
  if isStackMode then
    -- Stack bars: "inactive" means 0 stacks
    if hideWhenInactive and barData.currentStacks <= 0 then shouldShow = false end
  else
    if hideWhenInactive and not barData.isActive then shouldShow = false end
  end
  local hideWhenFadeAlpha = 1.0
  if EvaluateHideConditions(hideWhen, cfg and cfg.behavior and cfg.behavior.hideLogic) then
    local hAlpha = ns.CooldownBars.GetHideWhenAlpha(cfg)
    if hAlpha <= 0 then
      shouldShow = false
    else
      hideWhenFadeAlpha = hAlpha
    end
  end
  
  -- Preview mode when options panel is open - only preview if bar wouldn't normally show
  local isPreviewMode = false
  if not shouldShow and IsOptionsPanelOpen() then
    shouldShow = true
    isPreviewMode = true
  end
  
  if not shouldShow then
    barData.frame:Hide()
    barData.bar:SetScript("OnUpdate", nil)
    -- Also hide FREE mode frames if they exist
    if barData.nameTextFrame then barData.nameTextFrame:Hide() end
    if barData.durationTextFrame then barData.durationTextFrame:Hide() end
    return
  end
  
  barData.frame:Show()
  local frameOpacity = isPreviewMode and PREVIEW_OPACITY or (cfg.display.opacity or 1.0)
  barData.frame:SetAlpha(frameOpacity * hideWhenFadeAlpha)
  
  -- Show FREE mode frames if in use
  if barData.useFreeNameText and barData.nameTextFrame then
    barData.nameTextFrame:Show()
    barData.nameTextFrame:SetAlpha(frameOpacity)
  end
  if barData.useFreeDurationText and barData.durationTextFrame then
    barData.durationTextFrame:Show()
    barData.durationTextFrame:SetAlpha(frameOpacity)
  end
  
  -- Set icon texture (user override > trigger spell > first generator)
  local iconTexture = cfg.tracking.iconTextureID or 134400
  if cfg.tracking.iconOverride and cfg.tracking.iconOverride > 0 then
    iconTexture = C_Spell.GetSpellTexture(cfg.tracking.iconOverride) or cfg.tracking.iconOverride
  elseif cfg.tracking.triggerSpellID and cfg.tracking.triggerSpellID > 0 then
    iconTexture = C_Spell.GetSpellTexture(cfg.tracking.triggerSpellID) or iconTexture
  elseif cfg.tracking.triggerAuraID and cfg.tracking.triggerAuraID > 0 then
    iconTexture = C_Spell.GetSpellTexture(cfg.tracking.triggerAuraID) or iconTexture
  elseif isStackMode and cfg.tracking.generators and cfg.tracking.generators[1] then
    local genID = cfg.tracking.generators[1].spellID
    if genID then iconTexture = C_Spell.GetSpellTexture(genID) or iconTexture end
  end
  barData.icon:SetTexture(iconTexture)
  
  -- Set name (update both original and free version if applicable)
  local nameStr = cfg.tracking.barName or "Timer"
  barData.nameText:SetText(nameStr)
  if barData.useFreeNameText and barData.freeNameText then
    barData.freeNameText:SetText(nameStr)
  end
  
  -- For timer bars, showReadyText must be explicitly true (default is off)
  local showReadyText = (cfg.display.showReadyText == true)
  
  -- Helper to set duration text on both original and free
  local function SetDurationText(txt)
    barData.text:SetText(txt)
    if barData.useFreeDurationText and barData.freeDurationText then
      barData.freeDurationText:SetText(txt)
    end
  end
  
  -- ===================================================================
  -- STACK BAR MODE: Direct value-based fill, no DurationObject
  -- ===================================================================
  if isStackMode then
    local maxStacks = cfg.tracking.maxStacks or 4
    local curStacks = barData.currentStacks or 0
    barData.stackMaxStacks = maxStacks
    
    -- No OnUpdate needed for stack bars (event-driven)
    barData.bar:SetScript("OnUpdate", nil)
    
    -- Set bar fill directly
    barData.bar:SetMinMaxValues(0, maxStacks)
    barData.bar:SetValue(curStacks)
    
    -- Set color
    local barTexture = barData.bar:GetStatusBarTexture()
    if barTexture then
      barTexture:SetVertexColor(baseColor.r, baseColor.g, baseColor.b, baseColor.a or 1)
    end
    
    -- Update text: show "N/M" stacks
    if barData.showDuration ~= false then
      if curStacks > 0 or isPreviewMode then
        SetDurationText(curStacks .. "/" .. maxStacks)
        barData.text:SetAlpha(1)
        if barData.freeDurationText then barData.freeDurationText:SetAlpha(1) end
        barData.readyText:SetAlpha(0)
      elseif barData.showZeroWhenReady then
        SetDurationText("0/" .. maxStacks)
        barData.text:SetAlpha(1)
        if barData.freeDurationText then barData.freeDurationText:SetAlpha(1) end
        barData.readyText:SetAlpha(0)
      else
        barData.text:SetAlpha(0)
        if barData.freeDurationText then barData.freeDurationText:SetAlpha(0) end
        if showReadyText then
          barData.readyText:SetAlpha(1)
        else
          barData.readyText:SetAlpha(0)
        end
      end
    else
      barData.text:SetAlpha(0)
      if barData.freeDurationText then barData.freeDurationText:SetAlpha(0) end
      barData.readyText:SetAlpha(0)
    end
    
    -- Ready fill: show when 0 stacks and readyText enabled
    if barData.readyFill then
      if curStacks <= 0 and showReadyText and not isPreviewMode then
        barData.readyFill:SetStatusBarColor(baseColor.r, baseColor.g, baseColor.b, baseColor.a or 1)
        barData.readyFill:SetAlpha(1)
      else
        barData.readyFill:SetAlpha(0)
      end
    end
    
    return  -- Stack bars handled completely, don't fall through to timer logic
  end
  
  -- If timer is not active, show as ready (full bar) or empty (unlimited toggle-off)
  if not barData.isActive then
    -- Unlimited timers toggled off should show EMPTY, not full
    local isUnlimitedConfig = cfg.tracking.unlimitedDuration == true
    
    if isUnlimitedConfig then
      -- EMPTY BAR: Use RemainingTime on a completed duration = 0 remaining = empty
      local emptyDur = C_DurationUtil.CreateDuration()
      emptyDur:SetTimeFromStart(GetTime() - 1, 1, 1)  -- completed
      barData.bar:SetMinMaxValues(0, 1)
      barData.bar:SetTimerDuration(emptyDur, Enum.StatusBarInterpolation.None, Enum.StatusBarTimerDirection.RemainingTime)
      barData.bar:SetToTargetValue()
    else
      -- FULL BAR: Normal ready state for timed timers
      local completedDur = C_DurationUtil.CreateDuration()
      completedDur:SetTimeFromStart(GetTime() - 1, 1, 1)  -- Started 1s ago, 1s duration = completed
      barData.bar:SetMinMaxValues(0, 1)
      barData.bar:SetTimerDuration(completedDur, Enum.StatusBarInterpolation.None, Enum.StatusBarTimerDirection.ElapsedTime)
      barData.bar:SetToTargetValue()
    end
    
    local barTexture = barData.bar:GetStatusBarTexture()
    if barTexture then
      barTexture:SetVertexColor(baseColor.r, baseColor.g, baseColor.b, baseColor.a or 1)
    end
    
    -- In preview mode, show duration text as "0" so user can see/position it (only if showDuration is enabled)
    if isPreviewMode and barData.showDuration then
      SetDurationText("0")
      -- Must Show() the text since ApplyAppearance may have hidden it
      barData.text:Show()
      barData.text:SetAlpha(1)
      if barData.durationTextContainer then barData.durationTextContainer:Show() end
      if barData.freeDurationText then 
        barData.freeDurationText:SetAlpha(1) 
      end
      if barData.durationTextFrame then
        barData.durationTextFrame:Show()
      end
      barData.readyText:SetAlpha(0)  -- Never show ready text in preview for timer bars
    elseif barData.showDuration then
      if barData.showZeroWhenReady then
        SetDurationText("0")
        barData.text:SetAlpha(1)
        if barData.freeDurationText then barData.freeDurationText:SetAlpha(1) end
        barData.readyText:SetAlpha(0)
      else
        barData.text:SetAlpha(0)
        if barData.freeDurationText then barData.freeDurationText:SetAlpha(0) end
        -- Only show ready text if explicitly enabled (default is false for timer bars)
        if showReadyText then
          barData.readyText:SetAlpha(1)
        else
          barData.readyText:SetAlpha(0)
        end
      end
    else
      -- showDuration is false - hide both texts
      barData.text:SetAlpha(0)
      if barData.freeDurationText then barData.freeDurationText:SetAlpha(0) end
      barData.readyText:SetAlpha(0)
    end
    -- Only show readyFill if showReadyText is explicitly enabled
    if barData.readyFill then
      if showReadyText and not isPreviewMode then
        barData.readyFill:SetStatusBarColor(baseColor.r, baseColor.g, baseColor.b, baseColor.a or 1)
        barData.readyFill:SetAlpha(1)
      else
        barData.readyFill:SetAlpha(0)
      end
    end
    return
  end
  
  -- Timer is active - use duration object
  local durObj = barData.durObj
  
  -- UNLIMITED: Bar stays full, no expiry check needed
  if barData.isUnlimited then
    -- Just keep showing the bar with current settings
    if barData.showDuration ~= false then
      barData.text:SetAlpha(1)
      if barData.freeDurationText then barData.freeDurationText:SetAlpha(1) end
    end
    barData.readyText:SetAlpha(0)
    if barData.readyFill then barData.readyFill:SetAlpha(0) end
    return
  end
  
  if not durObj then return end
  
  -- Bar fill is handled by SetTimerDuration (set in StartTimer)
  -- Just update the text
  local remaining = barData.endTime - GetTime()
  
  if remaining <= 0 then
    -- Timer completed
    barData.isActive = false
    barData.bar:SetScript("OnUpdate", nil)
    barData.durObj = nil
    
    -- If hideWhenInactive, hide immediately without showing full bar (prevents flash)
    if hideWhenInactive then
      barData.frame:Hide()
      if barData.nameTextFrame then barData.nameTextFrame:Hide() end
      if barData.durationTextFrame then barData.durationTextFrame:Hide() end
      return
    end
    
    -- Not hiding - show as ready (full bar)
    local completedDur = C_DurationUtil.CreateDuration()
    completedDur:SetTimeFromStart(GetTime() - 1, 1, 1)
    barData.bar:SetMinMaxValues(0, 1)
    barData.bar:SetTimerDuration(completedDur, Enum.StatusBarInterpolation.None, Enum.StatusBarTimerDirection.ElapsedTime)
    barData.bar:SetToTargetValue()
    
    local barTexture = barData.bar:GetStatusBarTexture()
    if barTexture then
      barTexture:SetVertexColor(baseColor.r, baseColor.g, baseColor.b, baseColor.a or 1)
    end
    
    if barData.showDuration and barData.showZeroWhenReady then
      SetDurationText("0")
      barData.text:SetAlpha(1)
      if barData.freeDurationText then barData.freeDurationText:SetAlpha(1) end
      barData.readyText:SetAlpha(0)
    else
      barData.text:SetAlpha(0)
      if barData.freeDurationText then barData.freeDurationText:SetAlpha(0) end
      if barData.showDuration and showReadyText then
        barData.readyText:SetAlpha(1)
      else
        barData.readyText:SetAlpha(0)
      end
    end
    
    if barData.readyFill then
      if showReadyText then
        barData.readyFill:SetStatusBarColor(baseColor.r, baseColor.g, baseColor.b, baseColor.a or 1)
        barData.readyFill:SetAlpha(1)
      else
        barData.readyFill:SetAlpha(0)
      end
    end
    
    return
  end
  
  -- Update duration text
  if barData.showDuration ~= false then
    local decimals = cfg.display.durationDecimals or 1
    local fmt
    if decimals == 0 then
      fmt = "%.0f"
    elseif decimals == 2 then
      fmt = "%.2f"
    else
      fmt = "%.1f"
    end
    SetDurationText(string.format(fmt, remaining))
    barData.text:SetAlpha(1)
    if barData.freeDurationText then barData.freeDurationText:SetAlpha(1) end
  end
  
  -- Hide ready elements while active
  barData.readyText:SetAlpha(0)
  if barData.readyFill then
    barData.readyFill:SetAlpha(0)
  end
end

-- Forward declarations for cancel method tracking (defined fully in aura scan section)
local timerAuraStates = {}    -- timerID -> { wasActive = bool, cdmFrame = frame }
local stackChangedAuraCache = {}  -- timerID -> last known auraInstanceID (for removedAuraInstanceIDs matching)

-- ===================================================================
-- START TIMER
-- ===================================================================
function ns.CooldownBars.StartTimer(timerID)
  local barIndex = ns.CooldownBars.activeTimers[timerID]
  if not barIndex then return end
  
  local barData = ns.CooldownBars.timerBars[barIndex]
  if not barData then return end
  
  local cfg = ns.CooldownBars.GetTimerConfig(timerID)
  if not cfg then return end
  
  -- Check talent conditions
  if not ns.CooldownBars.ShouldShowForTimer(timerID) then
    -- Talent condition not met - don't start timer
    return
  end
  
  local isUnlimited = cfg.tracking.unlimitedDuration == true
  
  -- TOGGLE BEHAVIOR for unlimited: if already active, cancel it on re-trigger
  -- Only toggle off when cancelMethod is "sameSpell" (default)
  local cancelMethod = cfg.tracking.cancelMethod or "sameSpell"
  if isUnlimited and barData.isActive and barData.isUnlimited and cancelMethod == "sameSpell" then
    barData.isActive = false
    barData.isUnlimited = false
    barData.durObj = nil
    barData.bar:SetScript("OnUpdate", nil)
    UpdateTimerBar(barData)
    Log("Timer toggled OFF (unlimited): " .. timerID)
    return
  end
  
  -- Clamp duration to prevent integer overflow in export/serialization
  local duration = cfg.tracking.customDuration or 10
  duration = math.min(math.max(duration, 0.1), MAX_TIMER_DURATION)
  
  local now = GetTime()
  
  if isUnlimited then
    -- UNLIMITED MODE: Show as permanently full bar, no countdown
    barData.durObj = nil
    barData.startTime = now
    barData.endTime = math.huge  -- Never expires naturally
    barData.isActive = true
    barData.isUnlimited = true
    barData.maxDuration = 1  -- Nominal value for tick marks
    
    -- Set bar to full using a completed duration (elapsed = full)
    local fullDur = C_DurationUtil.CreateDuration()
    fullDur:SetTimeFromStart(now - 1, 1, 1)
    barData.bar:SetMinMaxValues(0, 1)
    barData.bar:SetTimerDuration(fullDur, Enum.StatusBarInterpolation.None, Enum.StatusBarTimerDirection.ElapsedTime)
    barData.bar:SetToTargetValue()
    
    -- Show the bar
    barData.frame:Show()
    barData.frame:SetAlpha(cfg.display.opacity or 1)
    
    -- Hide ready elements
    if barData.readyFill then barData.readyFill:SetAlpha(0) end
    if barData.readyText then barData.readyText:SetAlpha(0) end
    
    -- Set color
    local baseColor = barData.customColor or cfg.display.barColor or {r = 0.8, g = 0.4, b = 1, a = 1}
    local barTexture = barData.bar:GetStatusBarTexture()
    if barTexture then
      barTexture:SetVertexColor(baseColor.r, baseColor.g, baseColor.b, baseColor.a or 1)
    end
    
    -- Clear any OnUpdate (no countdown needed)
    barData.bar:SetScript("OnUpdate", nil)
    
    -- Set duration text to infinity symbol or hide
    if barData.showDuration ~= false then
      barData.text:SetText("\226\136\158")  -- ∞ symbol (UTF-8)
      barData.text:SetAlpha(1)
      if barData.useFreeDurationText and barData.freeDurationText then
        barData.freeDurationText:SetText("\226\136\158")
        barData.freeDurationText:SetAlpha(1)
      end
    end
    
    Log("Timer started (unlimited): " .. timerID)
    
    -- auraLost/auraGained cancel methods are handled by UNIT_AURA event
    -- checking CDM frame's auraInstanceID via IsAuraActive(cooldownID)
    
    return
  end
  
  -- NORMAL MODE: Timed countdown
  barData.isUnlimited = false
  
  -- Create duration object
  local durObj = C_DurationUtil.CreateDuration()
  durObj:SetTimeFromStart(now, duration, 1)
  
  barData.durObj = durObj
  barData.startTime = now
  barData.endTime = now + duration
  barData.isActive = true
  barData.maxDuration = duration  -- Store for tick marks
  
  -- Apply to StatusBar
  local smoothing = (cfg.display.enableSmoothing ~= false)  -- Default true
  local interpolation = smoothing and Enum.StatusBarInterpolation.ExponentialEaseOut or Enum.StatusBarInterpolation.None
  local direction = Enum.StatusBarTimerDirection.RemainingTime
  if barData.fillMode == "fill" then
    direction = Enum.StatusBarTimerDirection.ElapsedTime
  end
  
  barData.bar:SetMinMaxValues(0, 1)
  barData.bar:SetTimerDuration(durObj, interpolation, direction)
  barData.bar:SetToTargetValue()
  
  -- Show the bar
  barData.frame:Show()
  barData.frame:SetAlpha(cfg.display.opacity or 1)
  
  -- Hide ready elements
  if barData.readyFill then barData.readyFill:SetAlpha(0) end
  if barData.readyText then barData.readyText:SetAlpha(0) end
  
  -- Get base color
  local baseColor = barData.customColor or cfg.display.barColor or {r = 0.8, g = 0.4, b = 1, a = 1}
  local barTexture = barData.bar:GetStatusBarTexture()
  
  -- Get color curve if enabled
  local colorCurve = GetCooldownColorCurve(timerID, "timer", cfg)
  local useColorCurve = colorCurve ~= nil and cfg and cfg.display and cfg.display.durationColorCurveEnabled
  
  if useColorCurve then
    -- Set up OnUpdate for color curve + text updates
    barData.bar.timerBarData = {
      barData = barData,
      cfg = cfg,
      colorCurve = colorCurve,
      baseColor = baseColor,
      barTexture = barTexture,
      elapsed = 0,
    }
    
    barData.bar:SetScript("OnUpdate", function(self, elapsed)
      local data = self.timerBarData
      if not data then return end
      
      -- Check expiry EVERY FRAME (no throttle) to prevent end-of-animation flash
      local remaining = data.barData.endTime - GetTime()
      if remaining <= 0 then
        UpdateTimerBar(data.barData)
        return
      end
      
      data.elapsed = data.elapsed + elapsed
      if data.elapsed < TIMER_UPDATE_INTERVAL then return end
      data.elapsed = 0
      
      -- Update color from curve
      if data.colorCurve and data.barData.durObj then
        local colorResult = data.barData.durObj:EvaluateRemainingPercent(data.colorCurve)
        if colorResult then
          data.barTexture:SetVertexColor(colorResult:GetRGBA())
        else
          data.barTexture:SetVertexColor(data.baseColor.r, data.baseColor.g, data.baseColor.b, data.baseColor.a or 1)
        end
      end
      
      UpdateTimerBar(data.barData)
    end)
    
    -- Apply initial color from curve
    local colorResult = durObj:EvaluateRemainingPercent(colorCurve)
    if colorResult then
      barTexture:SetVertexColor(colorResult:GetRGBA())
    else
      barTexture:SetVertexColor(baseColor.r, baseColor.g, baseColor.b, baseColor.a or 1)
    end
  else
    -- No color curve - use base color and standard OnUpdate
    barTexture:SetVertexColor(baseColor.r, baseColor.g, baseColor.b, baseColor.a or 1)
    
    barData.bar.timerBarData = {
      barData = barData,
      cfg = cfg,
      elapsed = 0,
    }
    
    barData.bar:SetScript("OnUpdate", function(self, elapsed)
      local data = self.timerBarData
      if not data then return end
      
      -- Check expiry EVERY FRAME (no throttle) to prevent end-of-animation flash
      local remaining = data.barData.endTime - GetTime()
      if remaining <= 0 then
        UpdateTimerBar(data.barData)
        return
      end
      
      data.elapsed = data.elapsed + elapsed
      if data.elapsed < TIMER_UPDATE_INTERVAL then return end
      data.elapsed = 0
      
      UpdateTimerBar(data.barData)
    end)
  end
  
  -- Set initial text
  if barData.showDuration ~= false then
    local decimals = cfg.display.durationDecimals or 1
    local fmt = decimals == 0 and "%.0f" or (decimals == 2 and "%.2f" or "%.1f")
    barData.text:SetText(string.format(fmt, duration))
  end
  
  Log("Timer started: " .. timerID .. " for " .. duration .. "s")
end

-- ===================================================================
-- ADD/REMOVE TIMER BAR
-- ===================================================================
function ns.CooldownBars.AddTimerBar(timerID)
  if ns.CooldownBars.activeTimers[timerID] then
    Log("Timer already exists: " .. timerID)
    return false
  end
  
  -- Find available slot
  local barIndex = nil
  for i = 1, MAX_TIMER_BARS do
    local inUse = false
    for _, idx in pairs(ns.CooldownBars.activeTimers) do
      if idx == i then
        inUse = true
        break
      end
    end
    if not inUse then
      barIndex = i
      break
    end
  end
  
  if not barIndex then
    Log("No available timer bar slots")
    return false
  end
  
  -- Create config
  ns.CooldownBars.GetTimerConfig(timerID)
  
  -- Create bar
  local barData = GetOrCreateTimerBar(barIndex)
  barData.timerID = timerID
  
  ns.CooldownBars.activeTimers[timerID] = barIndex
  
  -- Apply appearance
  ns.CooldownBars.ApplyAppearance(timerID, "timer")
  
  -- Update bar state (handles visibility based on hideWhenInactive etc)
  UpdateTimerBar(barData)
  
  -- Save
  ns.CooldownBars.SaveTimerConfig()
  
  Log("Added timer: " .. timerID .. " at slot " .. barIndex)
  return true
end

function ns.CooldownBars.RemoveTimerBar(timerID)
  local barIndex = ns.CooldownBars.activeTimers[timerID]
  
  -- Clean up runtime bar if it exists
  if barIndex then
    local barData = ns.CooldownBars.timerBars[barIndex]
    if barData then
      barData.frame:Hide()
      barData.bar:SetScript("OnUpdate", nil)
      barData.timerID = nil
      barData.isActive = false
      barData.durObj = nil
    end
    ns.CooldownBars.activeTimers[timerID] = nil
  end
  
  -- ALWAYS remove config (even if activeTimers entry was missing)
  local hadConfig = false
  if ns.db and ns.db.char and ns.db.char.timerBarConfigs then
    if ns.db.char.timerBarConfigs[timerID] then
      hadConfig = true
    end
    ns.db.char.timerBarConfigs[timerID] = nil
  end
  
  -- Only save if we actually removed something
  if barIndex or hadConfig then
    ns.CooldownBars.SaveTimerConfig()
    Log("Removed timer: " .. timerID)
    return true
  end
  
  return false
end

-- ===================================================================
-- TIMER BAR FRAME ACCESS (for editing indicator)
-- ===================================================================
function ns.CooldownBars.GetTimerBarFrame(timerID)
  local barIndex = ns.CooldownBars.activeTimers[timerID]
  if barIndex and ns.CooldownBars.timerBars[barIndex] then
    return ns.CooldownBars.timerBars[barIndex].frame
  end
  return nil
end

-- ===================================================================
-- SAVE/RESTORE TIMER CONFIG
-- ===================================================================
function ns.CooldownBars.SaveTimerConfig()
  if not ns.db or not ns.db.char then return end
  
  ns.db.char.timerBars = ns.db.char.timerBars or {}
  ns.db.char.timerBars.activeTimers = {}
  
  for timerID in pairs(ns.CooldownBars.activeTimers) do
    table.insert(ns.db.char.timerBars.activeTimers, timerID)
  end
  
  Log("Saved " .. #ns.db.char.timerBars.activeTimers .. " timer bars")
end

function ns.CooldownBars.RestoreTimerConfig()
  if not ns.db or not ns.db.char then return end
  
  -- CRITICAL: Clamp any broken durations before restoring
  -- Prevents integer overflow crash in export/options panel
  ClampAllTimerDurations()
  
  local db = ns.db.char.timerBars
  if not db or not db.activeTimers then return end
  
  for _, timerID in ipairs(db.activeTimers) do
    ns.CooldownBars.AddTimerBar(timerID)
  end
  
  Log("Restored " .. #db.activeTimers .. " timer bars")
end

-- ===================================================================
-- GENERATE UNIQUE TIMER ID
-- ===================================================================
function ns.CooldownBars.GenerateTimerID()
  local maxID = 0
  
  -- Check active timers
  for id in pairs(ns.CooldownBars.activeTimers) do
    if id > maxID then maxID = id end
  end
  
  -- Check saved timers
  if ns.db and ns.db.char and ns.db.char.timerBars and ns.db.char.timerBars.activeTimers then
    for _, id in ipairs(ns.db.char.timerBars.activeTimers) do
      if id > maxID then maxID = id end
    end
  end
  
  -- Check configs
  if ns.db and ns.db.char and ns.db.char.timerBarConfigs then
    for id in pairs(ns.db.char.timerBarConfigs) do
      if id > maxID then maxID = id end
    end
  end
  
  return maxID + 1
end

-- ===================================================================
-- TIMER AURA STATE TRACKING
-- Stores previous aura presence state to detect gained/lost transitions
-- (timerAuraStates is forward-declared above StartTimer)
-- ===================================================================

-- Helper: Find a player aura by spellID and return its auraInstanceID
-- REMOVED: Was comparing secret .spellId values in ForEachAura loops.
-- Aura presence is now detected via CDM frame's auraInstanceID (IsAuraActive).

-- Helper: Cancel an active unlimited timer
local function CancelUnlimitedTimer(timerID, reason)
  local barIndex = ns.CooldownBars.activeTimers[timerID]
  local barData = barIndex and ns.CooldownBars.timerBars[barIndex]
  if barData and barData.isActive and barData.isUnlimited then
    barData.isActive = false
    barData.isUnlimited = false
    barData.durObj = nil
    barData.bar:SetScript("OnUpdate", nil)
    UpdateTimerBar(barData)
    Log("Timer cancelled (" .. (reason or "unknown") .. "): " .. timerID)
  end
end

-- Find CDM frame by cooldownID using same pattern as Core.lua
-- Must check CDMEnhance, CDMGroups, and direct viewer scans
local function FindCDMFrameByCooldownID(cooldownID)
  if not cooldownID or cooldownID <= 0 then return nil end
  
  -- 1. Use CDMEnhance.FindFrameByCooldownID if available (handles reparented frames)
  if ns.CDMEnhance and ns.CDMEnhance.FindFrameByCooldownID then
    local frame = ns.CDMEnhance.FindFrameByCooldownID(cooldownID, "aura")
    if frame and frame.cooldownID == cooldownID then
      return frame
    end
    -- Also try cooldown type
    frame = ns.CDMEnhance.FindFrameByCooldownID(cooldownID, "cooldown")
    if frame and frame.cooldownID == cooldownID then
      return frame
    end
  end
  
  -- 2. Check CDMEnhance enhanced frames registry
  if ns.CDMEnhance and ns.CDMEnhance.GetEnhancedFrames then
    local enhancedFrames = ns.CDMEnhance.GetEnhancedFrames()
    if enhancedFrames then
      local data = enhancedFrames[cooldownID]
      if data and data.frame then
        local frameCdID = data.frame.cooldownID
        if not frameCdID and data.frame.cooldownInfo then
          frameCdID = data.frame.cooldownInfo.cooldownID
        end
        if frameCdID == cooldownID then
          return data.frame
        end
      end
      -- Fallback scan
      for _, frameData in pairs(enhancedFrames) do
        if frameData.frame and frameData.frame.cooldownID == cooldownID then
          return frameData.frame
        end
      end
    end
  end
  
  -- 3. Check CDMGroups (frames reparented for grouping)
  if ns.CDMGroups and ns.CDMGroups.GetAllGroupedFrames then
    local groupedFrames = ns.CDMGroups.GetAllGroupedFrames()
    if groupedFrames then
      local data = groupedFrames[cooldownID]
      if data and data.frame then
        local frameCdID = data.frame.cooldownID
        if not frameCdID and data.frame.cooldownInfo then
          frameCdID = data.frame.cooldownInfo.cooldownID
        end
        if frameCdID == cooldownID then
          return data.frame
        end
      end
    end
  end
  
  -- 4. Fallback: Direct scan of buff viewers
  local viewers = {
    _G["BuffIconCooldownViewer"],
    _G["BuffBarCooldownViewer"],
  }
  for _, viewer in ipairs(viewers) do
    if viewer then
      for _, child in ipairs({viewer:GetChildren()}) do
        local frameCdID = child.cooldownID
        if not frameCdID and child.cooldownInfo then
          frameCdID = child.cooldownInfo.cooldownID
        end
        if frameCdID == cooldownID then
          return child
        end
      end
    end
  end
  
  return nil
end

-- Check if aura is currently active using CDM frame pattern
local function IsAuraActive(cooldownID, auraType)
  local cdmFrame = FindCDMFrameByCooldownID(cooldownID)
  if not cdmFrame then return false, nil end
  
  if auraType == "totem" then
    -- Totem/pet/ground: check preferredTotemUpdateSlot
    -- totemData is a SECRET table in instances; only index it when non-secret (open world).
    local slot = cdmFrame.preferredTotemUpdateSlot
    if not slot then
      local td = cdmFrame.totemData
      if td and not issecretvalue(td) then slot = td.slot end
    end
    -- A secret slot can't be compared (slot > 0 would throw); treat it as valid and let the
    -- GetTotemInfo / issecretvalue path below decide.
    if slot and (issecretvalue(slot) or (type(slot) == "number" and slot > 0)) then
      local haveTotem = GetTotemInfo(slot)
      -- Secret value or truthy = totem exists
      if issecretvalue and issecretvalue(haveTotem) then
        return true, cdmFrame
      elseif haveTotem then
        return true, cdmFrame
      end
    end
    return false, cdmFrame
  else
    -- Normal buff/debuff: check auraInstanceID
    local auraInstanceID = cdmFrame.auraInstanceID
    if auraInstanceID then
      -- auraInstanceID exists = aura is active
      return true, cdmFrame
    end
    return false, cdmFrame
  end
end

-- ===================================================================
-- STACK ENTRY AURA STATE TRACKING
-- Tracks CDM frame presence per aura-based generator/spender entry
-- ===================================================================
local stackEntryAuraStates = {}  -- [timerID] = { gen = { [cooldownID] = wasActive }, sp = { [cooldownID] = wasActive } }

-- Helper: apply stack change from a matching entry
local function ApplyStackChange(timerID, barData, cfg, entry, isGenerator)
  local maxStacks = cfg.tracking.maxStacks or 4
  local count = entry.stacks or 1
  if isGenerator then
    barData.currentStacks = math.min(maxStacks, (barData.currentStacks or 0) + count)
    -- Set expiry timer only when expire-by-duration is enabled
    if cfg.tracking.stackExpireByDuration ~= false then
      local stackDur = cfg.tracking.stackDuration or 0
      if stackDur > 0 then
        barData.stackExpiresAt = GetTime() + stackDur
      else
        barData.stackExpiresAt = nil
      end
    else
      barData.stackExpiresAt = nil
    end
    UpdateTimerBar(barData)
    Log("Stack generated (" .. (entry.triggerType or "spellcast") .. "): " .. timerID .. " +" .. count .. " = " .. barData.currentStacks)
  else
    if (barData.currentStacks or 0) > 0 then
      barData.currentStacks = math.max(0, barData.currentStacks - count)
      if barData.currentStacks <= 0 then
        barData.stackExpiresAt = nil
      end
      UpdateTimerBar(barData)
      Log("Stack consumed (" .. (entry.triggerType or "spellcast") .. "): " .. timerID .. " -" .. count .. " = " .. barData.currentStacks)
    end
  end
end

-- Process event-based stack triggers (spellcast, glowShow, glowHide)
-- Called from event handlers with the matching spellID
local function ProcessEventStackTrigger(triggerType, spellID)
  for timerID in pairs(ns.CooldownBars.activeTimers) do repeat
    local cfg = ns.CooldownBars.GetTimerConfig(timerID)
    if not cfg or not cfg.tracking.enabled or cfg.tracking.barMode ~= "stack" then break end
    
    local barIndex = ns.CooldownBars.activeTimers[timerID]
    local barData = barIndex and ns.CooldownBars.timerBars[barIndex]
    if not barData then break end
    
    -- Check suppressors: spellcast type sets a timed suppression window
    for _, sup in ipairs(cfg.tracking.suppressors or {}) do
      local tt = sup.triggerType or "spellcast"
      if (tt == "spellcast" or tt == "spellcastSent") and tonumber(sup.spellID) == spellID then
        barData.spenderSuppressedUntil = GetTime() + (sup.duration or 2)
        Log("Suppressor triggered (" .. timerID .. "): spellID=" .. spellID .. " suppress for " .. (sup.duration or 2) .. "s")
      end
    end
    
    -- Check generators
    for _, gen in ipairs(cfg.tracking.generators or {}) do
      if (gen.triggerType or "spellcast") == triggerType and tonumber(gen.spellID) == spellID then
        if gen.requireHostileTarget then
          if not (UnitExists("target") and UnitCanAttack("player", "target") and not UnitIsDead("target")) then
            break
          end
        end
        ApplyStackChange(timerID, barData, cfg, gen, true)
        break
      end
    end
    
    -- Check spenders — skip if suppressed (timer or aura)
    local suppressed = (barData.spenderSuppressedUntil and GetTime() < barData.spenderSuppressedUntil)
                    or (barData.spenderSuppressedByAura)
    if not suppressed then
      for _, sp in ipairs(cfg.tracking.spenders or {}) do
        if (sp.triggerType or "spellcast") == triggerType and tonumber(sp.spellID) == spellID then
          ApplyStackChange(timerID, barData, cfg, sp, false)
          break
        end
      end
    end
  until true end
end

-- ===================================================================
-- HOOK-BASED AURA STACK TRIGGERS
-- Hooks CDM frame SetAuraInstanceInfo/ClearAuraInstanceInfo instead of polling.
-- Zero CPU when idle — hooks only fire when CDM updates frame aura state.
-- ===================================================================

-- Lookup: cooldownID → { {timerID, entry, isGenerator}, ... }
local stackAuraLookup = {}
-- Track which CDM frames we've hooked (frame ref → true)
local stackAuraHookedFrames = {}

-- Suppressor aura lookup: cooldownID → { {timerID, triggerType}, ... }
-- "auraActive": suppress while aura present. "auraMissing": suppress while aura absent.
local suppressorAuraLookup = {}

-- Rebuild lookup table from all active stack bar configs
local function RebuildStackAuraLookup()
  wipe(stackAuraLookup)
  wipe(suppressorAuraLookup)
  
  for timerID in pairs(ns.CooldownBars.activeTimers) do
    local cfg = ns.CooldownBars.GetTimerConfig(timerID)
    if not cfg or not cfg.tracking.enabled or cfg.tracking.barMode ~= "stack" then
      -- skip
    else
      -- Generators
      for _, gen in ipairs(cfg.tracking.generators or {}) do
        local tt = gen.triggerType
        if tt == "auraGained" or tt == "auraLost" then
          local cdID = tonumber(gen.cooldownID)
          if cdID and cdID > 0 then
            stackAuraLookup[cdID] = stackAuraLookup[cdID] or {}
            table.insert(stackAuraLookup[cdID], { timerID = timerID, entry = gen, isGenerator = true })
          end
        end
      end
      -- Spenders
      for _, sp in ipairs(cfg.tracking.spenders or {}) do
        local tt = sp.triggerType
        if tt == "auraGained" or tt == "auraLost" then
          local cdID = tonumber(sp.cooldownID)
          if cdID and cdID > 0 then
            stackAuraLookup[cdID] = stackAuraLookup[cdID] or {}
            table.insert(stackAuraLookup[cdID], { timerID = timerID, entry = sp, isGenerator = false })
          end
        end
      end
      -- Suppressors (auraActive / auraMissing types)
      for _, sup in ipairs(cfg.tracking.suppressors or {}) do
        local tt = sup.triggerType or "spellcast"
        if tt == "auraActive" or tt == "auraMissing" then
          local cdID = tonumber(sup.cooldownID)
          if cdID and cdID > 0 then
            suppressorAuraLookup[cdID] = suppressorAuraLookup[cdID] or {}
            table.insert(suppressorAuraLookup[cdID], { timerID = timerID, triggerType = tt })
          end
        end
      end
    end
  end
end

-- Dispatch aura state change to matching stack entries
local function OnCDMFrameAuraChanged(frame)
  local cooldownID = frame.cooldownID
  if not cooldownID then
    if frame.cooldownInfo then cooldownID = frame.cooldownInfo.cooldownID end
  end
  if not cooldownID then return end

  -- Read actual frame state — do NOT trust the event as "aura is up/down".
  -- The hook is just a trigger; the frame's auraInstanceID is the truth.
  local gained = (frame.auraInstanceID ~= nil)

  -- Handle suppressor aura state (auraActive / auraMissing types)
  local supEntries = suppressorAuraLookup[cooldownID]
  if supEntries then
    for _, info in ipairs(supEntries) do
      local barIndex = ns.CooldownBars.activeTimers[info.timerID]
      local barData = barIndex and ns.CooldownBars.timerBars[barIndex]
      if barData then
        -- auraActive: suppress while gained. auraMissing: suppress while NOT gained (inverted)
        local suppress = (info.triggerType == "auraActive") == gained
        barData.spenderSuppressedByAura = suppress or nil
        Log("Suppressor aura " .. (gained and "gained" or "lost") .. " (" .. info.timerID .. "/" .. info.triggerType .. "): cdID=" .. cooldownID .. " suppress=" .. tostring(suppress))
      end
    end
  end

  local entries = stackAuraLookup[cooldownID]
  if not entries then return end

  for _, info in ipairs(entries) do
    local cfg = ns.CooldownBars.GetTimerConfig(info.timerID)
    if not cfg or not cfg.tracking.enabled then
      -- skip disabled
    else
      local barIndex = ns.CooldownBars.activeTimers[info.timerID]
      local barData = barIndex and ns.CooldownBars.timerBars[barIndex]
      if barData then
        local tt = info.entry.triggerType
        if (tt == "auraGained" and gained) or (tt == "auraLost" and not gained) then
          ApplyStackChange(info.timerID, barData, cfg, info.entry, info.isGenerator)
        end
      end
    end
  end
end

-- Hook a CDM frame for aura state changes (safe to call multiple times)
local function HookCDMFrameForStackAura(frame)
  if not frame or stackAuraHookedFrames[frame] then return end
  stackAuraHookedFrames[frame] = true

  -- OnAuraInstanceInfoSet fires exactly once per real aura gain.
  -- OnAuraInstanceInfoCleared fires exactly once per real aura loss.
  -- Do NOT use SetAuraInstanceInfo/ClearAuraInstanceInfo — they fire on every
  -- CDM ~0.5s internal refresh cycle even when nothing changed (~30-60x per session).
  if frame.OnAuraInstanceInfoSet then
    hooksecurefunc(frame, "OnAuraInstanceInfoSet", function(self)
      OnCDMFrameAuraChanged(self)
    end)
  end

  if frame.OnAuraInstanceInfoCleared then
    hooksecurefunc(frame, "OnAuraInstanceInfoCleared", function(self)
      OnCDMFrameAuraChanged(self)
    end)
  end
end

-- Scan CDM frames and hook any that match our aura lookup
local function HookStackAuraCDMFrames()
  RebuildStackAuraLookup()
  
  -- Nothing to hook if no aura-based stack or suppressor entries
  if not next(stackAuraLookup) and not next(suppressorAuraLookup) then return end
  
  -- Hook all CDM frames matching our cooldownIDs
  for cooldownID in pairs(stackAuraLookup) do
    local cdmFrame = FindCDMFrameByCooldownID(cooldownID)
    if cdmFrame then
      HookCDMFrameForStackAura(cdmFrame)
    end
  end
  for cooldownID in pairs(suppressorAuraLookup) do
    local cdmFrame = FindCDMFrameByCooldownID(cooldownID)
    if cdmFrame then
      HookCDMFrameForStackAura(cdmFrame)
    end
  end
end

-- Re-hook when CDM scan completes (frames may be recycled)
local origOnCDMScanComplete = ns.CooldownBars.OnCDMScanComplete
ns.CooldownBars.OnCDMScanComplete = function()
  if origOnCDMScanComplete then origOnCDMScanComplete() end
  HookStackAuraCDMFrames()
end

-- Also hook when a stack bar config changes (called from AddStack* functions)
local function OnStackConfigChanged(timerID)
  stackEntryAuraStates[timerID] = nil
  stackChangedAuraCache[timerID] = nil
  HookStackAuraCDMFrames()
end

-- ===================================================================
-- TIMER EVENT HANDLING
-- ===================================================================

-- Cast GUID deduplication: prevents double-counting AoE/multi-hit casts
local seenCastGUIDs = {}
local seenCastGUIDCount = 0
local MAX_GUID_CACHE = 20

local function IsDuplicateCastGUID(guid)
  if not guid or guid == "" then return false end
  if seenCastGUIDs[guid] then return true end
  seenCastGUIDs[guid] = true
  seenCastGUIDCount = seenCastGUIDCount + 1
  if seenCastGUIDCount > MAX_GUID_CACHE then
    wipe(seenCastGUIDs)
    seenCastGUIDCount = 0
  end
  return false
end

local timerEventFrame = CreateFrame("Frame")
timerEventFrame:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
timerEventFrame:RegisterEvent("UNIT_SPELLCAST_SENT")
timerEventFrame:RegisterEvent("PLAYER_DEAD")
timerEventFrame:RegisterEvent("UNIT_AURA")
timerEventFrame:RegisterEvent("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW")
timerEventFrame:RegisterEvent("SPELL_ACTIVATION_OVERLAY_GLOW_HIDE")
timerEventFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
timerEventFrame:RegisterEvent("PLAYER_REGEN_ENABLED")

-- Aura detection uses polling since we need to check CDM frames
local AURA_CHECK_INTERVAL = 0.1  -- 10fps for aura checks
local auraCheckElapsed = 0

timerEventFrame:SetScript("OnEvent", function(self, event, ...)
  if event == "UNIT_SPELLCAST_SUCCEEDED" then
    local unit, castGUID, spellID = ...
    if unit ~= "player" then return end
    if IsDuplicateCastGUID(castGUID) then return end
    
    for timerID in pairs(ns.CooldownBars.activeTimers) do repeat
      local cfg = ns.CooldownBars.GetTimerConfig(timerID)
      if not cfg or not cfg.tracking.enabled then break end
      
      -- ===== STACK BAR MODE =====
      if cfg.tracking.barMode == "stack" then
        -- Spellcast triggers handled by ProcessEventStackTrigger (called below)
        break  -- stack mode handled, skip timer logic
      end
      
      -- ===== TIMER BAR MODE =====
      if cfg.tracking.triggerType == "spellcast" then
        if cfg.tracking.triggerSpellID == spellID then
          -- Check resetOnRetrigger: if false and timer already running, skip restart
          local barIdxRT = ns.CooldownBars.activeTimers[timerID]
          local barDataRT = barIdxRT and ns.CooldownBars.timerBars[barIdxRT]
          if barDataRT and barDataRT.isActive and not barDataRT.isUnlimited and cfg.tracking.resetOnRetrigger == false then
            -- Timer already running and retrigger disabled - let it finish
          else
            ns.CooldownBars.StartTimer(timerID)
          end
        end
      end
      
      -- Check for differentSpell cancel method
      if cfg.tracking.unlimitedDuration then
        local cancelMethod = cfg.tracking.cancelMethod
        if cancelMethod == "differentSpell" then
          local cancelSpellID = cfg.tracking.cancelSpellID
          if cancelSpellID and cancelSpellID > 0 and cancelSpellID == spellID then
            CancelUnlimitedTimer(timerID, "different spell")
          end
        end
      end
      
    until true end
    
    -- Process spellcast stack triggers for all stack bars
    ProcessEventStackTrigger("spellcast", spellID)
    
  elseif event == "UNIT_SPELLCAST_SENT" then
    -- SENT fires once for the player's cast initiation (args: unit, spellName, castGUID, spellID)
    local unit, spellName, castGUID, spellID = ...
    if unit ~= "player" then return end
    
    for timerID in pairs(ns.CooldownBars.activeTimers) do repeat
      local cfg = ns.CooldownBars.GetTimerConfig(timerID)
      if not cfg or not cfg.tracking.enabled then break end
      
      -- ===== STACK BAR MODE =====
      if cfg.tracking.barMode == "stack" then
        break  -- stack mode handled by ProcessEventStackTrigger below
      end
      
      -- ===== TIMER BAR MODE =====
      if cfg.tracking.triggerType == "spellcastSent" then
        if cfg.tracking.triggerSpellID == spellID then
          local barIdxRT = ns.CooldownBars.activeTimers[timerID]
          local barDataRT = barIdxRT and ns.CooldownBars.timerBars[barIdxRT]
          if barDataRT and barDataRT.isActive and not barDataRT.isUnlimited and cfg.tracking.resetOnRetrigger == false then
            -- Timer already running and retrigger disabled - let it finish
          else
            ns.CooldownBars.StartTimer(timerID)
          end
        end
      end
      
      -- Check for differentSpell cancel method
      if cfg.tracking.unlimitedDuration then
        local cancelMethod = cfg.tracking.cancelMethod
        if cancelMethod == "differentSpell" then
          local cancelSpellID = cfg.tracking.cancelSpellID
          if cancelSpellID and cancelSpellID > 0 and cancelSpellID == spellID then
            CancelUnlimitedTimer(timerID, "different spell")
          end
        end
      end
      
    until true end
    
    -- Process spellcastSent stack triggers for all stack bars
    ProcessEventStackTrigger("spellcastSent", spellID)
    
  elseif event == "SPELL_ACTIVATION_OVERLAY_GLOW_SHOW" then
    local spellID = ...
    if not spellID then return end
    -- Process glow show stack triggers for all stack bars
    ProcessEventStackTrigger("glowShow", spellID)
    
  elseif event == "SPELL_ACTIVATION_OVERLAY_GLOW_HIDE" then
    local spellID = ...
    if not spellID then return end
    -- Process glow hide stack triggers for all stack bars
    ProcessEventStackTrigger("glowHide", spellID)
    
    -- Also check unlimited timer cancel-on-glow-hide (existing logic)
    for timerID in pairs(ns.CooldownBars.activeTimers) do
      local cfg = ns.CooldownBars.GetTimerConfig(timerID)
      if cfg and cfg.tracking.enabled and cfg.tracking.unlimitedDuration then
        local cancelMethod = cfg.tracking.cancelMethod
        if cancelMethod == "overlayHide" then
          local cancelSpellID = cfg.tracking.cancelSpellID
          if not cancelSpellID or cancelSpellID <= 0 then
            cancelSpellID = cfg.tracking.triggerSpellID
          end
          if spellID == cancelSpellID then
            CancelUnlimitedTimer(timerID, "overlay glow hide")
          end
        end
      end
    end
    
  elseif event == "UNIT_AURA" then
    local unit, updateInfo = ...
    if unit ~= "player" or not updateInfo then return end
    -- 12.1: UNIT_AURA payload is fully secret in restricted content -- the id vectors are
    -- secret tables, so #/ipairs on them throw. Bail; Stack Changed triggers won't fire
    -- under secrecy. Inert on live (issecretvalue false -> normal path).
    if issecretvalue and issecretvalue(updateInfo.isFullUpdate) then return end

    -- ── STACK CHANGED TRIGGER ─────────────────────────────────────────
    -- updatedAuraInstanceIDs = stack gained/lost mid-aura
    -- removedAuraInstanceIDs = last stack consumed (aura fully gone)
    -- CDM clears auraInstanceID before our handler runs on removal,
    -- so we cache the last known ID per timerID to match removals.
    do
      local hasUpdated = updateInfo.updatedAuraInstanceIDs and #updateInfo.updatedAuraInstanceIDs > 0
      local hasRemoved = updateInfo.removedAuraInstanceIDs and #updateInfo.removedAuraInstanceIDs > 0

      if hasUpdated or hasRemoved then
        -- Build lookup sets (only if we have Stack Changed timers)
        local updatedSet, removedSet
        for timerID in pairs(ns.CooldownBars.activeTimers) do
          local cfg = ns.CooldownBars.GetTimerConfig(timerID)
          if cfg and cfg.tracking.enabled and cfg.tracking.triggerType == "Stack Changed" then
            local cooldownID = cfg.tracking.triggerCooldownID
            if cooldownID and cooldownID > 0 then
              local cdmFrame = FindCDMFrameByCooldownID(cooldownID)
              local fired = false

              -- Update cache while aura is still active
              if cdmFrame and cdmFrame.auraInstanceID then
                stackChangedAuraCache[timerID] = cdmFrame.auraInstanceID
              end

              -- Check mid-aura stack change
              if hasUpdated and cdmFrame and cdmFrame.auraInstanceID then
                if not updatedSet then
                  updatedSet = {}
                  for _, id in ipairs(updateInfo.updatedAuraInstanceIDs) do updatedSet[id] = true end
                end
                if updatedSet[cdmFrame.auraInstanceID] then fired = true end
              end

              -- Check last-stack removal (use cache since CDM already cleared the frame)
              if not fired and hasRemoved and stackChangedAuraCache[timerID] then
                if not removedSet then
                  removedSet = {}
                  for _, id in ipairs(updateInfo.removedAuraInstanceIDs) do removedSet[id] = true end
                end
                if removedSet[stackChangedAuraCache[timerID]] then
                  fired = true
                  stackChangedAuraCache[timerID] = nil  -- clear cache, aura is gone
                end
              end

              if fired then
                local barIdx = ns.CooldownBars.activeTimers[timerID]
                local barData = barIdx and ns.CooldownBars.timerBars[barIdx]
                if not (barData and barData.isActive and not barData.isUnlimited and cfg.tracking.resetOnRetrigger == false) then
                  ns.CooldownBars.StartTimer(timerID)
                  Log("Stack Changed trigger fired: " .. timerID)
                end
              end
            end
          end
        end
      end
    end
    
    -- Check for auraLost and auraGained cancels using CDM frame state.
    -- The CDM frame's auraInstanceID tells us if the aura is active or not —
    -- no secret value comparisons needed.
    for timerID in pairs(ns.CooldownBars.activeTimers) do
      local cfg = ns.CooldownBars.GetTimerConfig(timerID)
      if cfg and cfg.tracking.enabled and cfg.tracking.unlimitedDuration then
        local cancelMethod = cfg.tracking.cancelMethod
        if cancelMethod == "auraLost" or cancelMethod == "auraGained" then
          local cancelCdID = cfg.tracking.cancelCooldownID
          if not cancelCdID or cancelCdID <= 0 then
            cancelCdID = cfg.tracking.triggerCooldownID
          end
          if cancelCdID and cancelCdID > 0 then
            local isActive = IsAuraActive(cancelCdID)
            if cancelMethod == "auraLost" and not isActive then
              CancelUnlimitedTimer(timerID, "aura lost")
            elseif cancelMethod == "auraGained" and isActive then
              CancelUnlimitedTimer(timerID, "aura gained")
            end
          end
        end
      end
    end
    
  elseif event == "PLAYER_DEAD" then
    -- Cancel all unlimited timers and reset stack bars on death
    for timerID, barIndex in pairs(ns.CooldownBars.activeTimers) do
      local barData = ns.CooldownBars.timerBars[barIndex]
      if barData then
        -- Reset stack bars (respects stackResetOnDeath toggle)
        if barData.isStackMode then
          local cfg = ns.CooldownBars.GetTimerConfig(timerID)
          if not cfg or cfg.tracking.stackResetOnDeath ~= false then
            barData.currentStacks = 0
            barData.stackExpiresAt = nil
            -- Clear aura states so they re-init cleanly
            stackEntryAuraStates[timerID] = nil
            UpdateTimerBar(barData)
            Log("Stack bar reset on death: " .. timerID)
          end
        -- Cancel unlimited (toggle) timers - respects resetOnDeath
        elseif barData.isActive and barData.isUnlimited then
          local cfg = ns.CooldownBars.GetTimerConfig(timerID)
          if not cfg or cfg.tracking.resetOnDeath ~= false then
            barData.isActive = false
            barData.isUnlimited = false
            barData.durObj = nil
            barData.bar:SetScript("OnUpdate", nil)
            UpdateTimerBar(barData)
            Log("Timer cancelled on death (unlimited): " .. timerID)
          end
        -- Cancel regular countdown timers - respects resetOnDeath
        elseif barData.isActive and not barData.isUnlimited and not barData.isStackMode then
          local cfg = ns.CooldownBars.GetTimerConfig(timerID)
          if not cfg or cfg.tracking.resetOnDeath ~= false then
            barData.isActive = false
            barData.durObj = nil
            barData.bar:SetScript("OnUpdate", nil)
            UpdateTimerBar(barData)
            Log("Timer cancelled on death (countdown): " .. timerID)
          end
        end
      end
    end
  end
  
  -- Combat state change: refresh all bars for hide conditions
  -- NOTE: When CDMGroups is loaded, the hooksecurefunc on UpdateGroupVisibility
  -- handles this for ALL state changes. This is a fallback for combat-only
  -- in case CDMGroups isn't loaded, plus it handles timer bars immediately.
  if event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED" then
    for timerID, barIndex in pairs(ns.CooldownBars.activeTimers) do
      local barData = ns.CooldownBars.timerBars[barIndex]
      if barData then UpdateTimerBar(barData) end
    end
    -- Also refresh cooldown/charge/resource bars on combat change
    if not ns.CooldownBars._visHookInstalled then
      -- CDMGroups hook not installed, refresh manually
      if ns.CooldownBars.RefreshAllBarVisibility then
        ns.CooldownBars.RefreshAllBarVisibility()
      end
    end
  end
end)

-- OnUpdate for aura detection (CDM frame-based) AND visibility refresh
local lastOptionsPanelState = false

timerEventFrame:SetScript("OnUpdate", function(self, elapsed)
  auraCheckElapsed = auraCheckElapsed + elapsed
  if auraCheckElapsed < AURA_CHECK_INTERVAL then return end
  auraCheckElapsed = 0
  
  -- Check if options panel is open (for preview mode)
  local optionsPanelOpen = IsOptionsPanelOpen()
  local optionsPanelChanged = (optionsPanelOpen ~= lastOptionsPanelState)
  lastOptionsPanelState = optionsPanelOpen
  
  for timerID in pairs(ns.CooldownBars.activeTimers) do
    local cfg = ns.CooldownBars.GetTimerConfig(timerID)
    if cfg and cfg.tracking.enabled then repeat
      local triggerType = cfg.tracking.triggerType
      
      -- Stack bar expiry check (only when expire-by-duration is enabled)
      if cfg.tracking.barMode == "stack" then
        local barIndex = ns.CooldownBars.activeTimers[timerID]
        local barData = barIndex and ns.CooldownBars.timerBars[barIndex]
        if barData and barData.currentStacks > 0 and barData.stackExpiresAt then
          if cfg.tracking.stackExpireByDuration ~= false then
            local stackDur = cfg.tracking.stackDuration or 0
            if stackDur > 0 and GetTime() >= barData.stackExpiresAt then
              barData.currentStacks = 0
              barData.stackExpiresAt = nil
              UpdateTimerBar(barData)
              Log("Stack bar expired: " .. timerID)
            end
          end
        end
        -- Stack bars: still check visibility for panel changes
        if barData then
          if optionsPanelChanged or (optionsPanelOpen and not barData.frame:IsShown()) then
            UpdateTimerBar(barData)
          end
        end
        break  -- stack mode handled, skip timer logic
      end
      
      -- Aura trigger detection (timer mode only)
      if triggerType == "Aura Gained" or triggerType == "Aura Lost" then
        local cooldownID = cfg.tracking.triggerCooldownID
        local auraType = cfg.tracking.auraType or "normal"
        
        if cooldownID and cooldownID > 0 then
          local isActive, cdmFrame = IsAuraActive(cooldownID, auraType)
          
          -- Initialize state if needed
          if not timerAuraStates[timerID] then
            timerAuraStates[timerID] = { wasActive = isActive }
          end
          
          local wasActive = timerAuraStates[timerID].wasActive
          
          -- Detect transitions
          if triggerType == "Aura Gained" and isActive and not wasActive then
            -- Aura just appeared
            local barIdxRT = ns.CooldownBars.activeTimers[timerID]
            local barDataRT = barIdxRT and ns.CooldownBars.timerBars[barIdxRT]
            if not (barDataRT and barDataRT.isActive and not barDataRT.isUnlimited and cfg.tracking.resetOnRetrigger == false) then
              ns.CooldownBars.StartTimer(timerID)
            end
          elseif triggerType == "Aura Lost" and not isActive and wasActive then
            -- Aura just disappeared
            local barIdxRT = ns.CooldownBars.activeTimers[timerID]
            local barDataRT = barIdxRT and ns.CooldownBars.timerBars[barIdxRT]
            if not (barDataRT and barDataRT.isActive and not barDataRT.isUnlimited and cfg.tracking.resetOnRetrigger == false) then
              ns.CooldownBars.StartTimer(timerID)
            end
          end
          
          -- AUTO-CANCEL unlimited timers on reverse transition
          -- "Aura Gained" + unlimited: cancel when aura disappears
          -- "Aura Lost" + unlimited: cancel when aura reappears
          if cfg.tracking.unlimitedDuration then
            local barIndex2 = ns.CooldownBars.activeTimers[timerID]
            local barData2 = barIndex2 and ns.CooldownBars.timerBars[barIndex2]
            if barData2 and barData2.isActive and barData2.isUnlimited then
              local shouldCancel = false
              if triggerType == "Aura Gained" and not isActive and wasActive then
                shouldCancel = true
              elseif triggerType == "Aura Lost" and isActive and not wasActive then
                shouldCancel = true
              end
              if shouldCancel then
                barData2.isActive = false
                barData2.isUnlimited = false
                barData2.durObj = nil
                barData2.bar:SetScript("OnUpdate", nil)
                UpdateTimerBar(barData2)
              end
            end
          end
          
          -- Update state
          timerAuraStates[timerID].wasActive = isActive
          timerAuraStates[timerID].cdmFrame = cdmFrame
        end
      end
      
      -- Update visibility when options panel state changes OR when panel is open and bar is hidden
      -- This ensures hidden bars show in preview mode and hide again when panel closes
      local barIndex = ns.CooldownBars.activeTimers[timerID]
      local barData = barIndex and ns.CooldownBars.timerBars[barIndex]
      if barData then
        if optionsPanelChanged or (optionsPanelOpen and not barData.frame:IsShown()) then
          UpdateTimerBar(barData)
        end
      end
      
    until true end
  end
end)

-- Restore timers after login (delayed to ensure DB is ready)
local timerRestoreFrame = CreateFrame("Frame")
timerRestoreFrame:RegisterEvent("PLAYER_LOGIN")
timerRestoreFrame:SetScript("OnEvent", function(self, event)
  if event == "PLAYER_LOGIN" then
    C_Timer.After(3, function()
      ns.CooldownBars.RestoreTimerConfig()
      HookStackAuraCDMFrames()  -- Find and hook CDM frames for all suppressor/generator auras
      -- Apply talent visibility after restoration
      C_Timer.After(0.1, function()
        ns.CooldownBars.UpdateBarVisibilityForSpec()
      end)
    end)
    self:UnregisterAllEvents()
  end
end)

-- ===================================================================
-- HIDE CONDITION REFRESH - Hooks CDMGroups visibility updates
-- CDMGroups already tracks all world state (combat, mounted, dead, etc.)
-- via event-driven handlers. We hook UpdateGroupVisibility so when any
-- state changes, all bars re-evaluate their hide conditions instantly.
-- ===================================================================

do
  local _lastCBRefresh = 0
  function ns.CooldownBars.RefreshAllBarVisibility()
    -- Throttle: don't run on every spell cast, 4/s is enough for visibility changes
    local now = GetTime()
    if now - _lastCBRefresh < 0.25 then return end
    _lastCBRefresh = now
    -- Cooldown (duration) bars
  for barID, barIndex in pairs(ns.CooldownBars.activeCooldowns or {}) do
    local barData = ns.CooldownBars.bars and ns.CooldownBars.bars[barIndex]
    if barData then
      UpdateCooldownBar(barData)
    end
  end
  -- Charge bars
  for barID, barIndex in pairs(ns.CooldownBars.activeCharges or {}) do
    local barData = ns.CooldownBars.chargeBars and ns.CooldownBars.chargeBars[barIndex]
    if barData then
      barData.needsChargeRefresh = true
      UpdateChargeBar(barData)
    end
  end
  -- Resource bars
  for spellID, barIndex in pairs(ns.CooldownBars.activeResources or {}) do
    local barData = ns.CooldownBars.resourceBars and ns.CooldownBars.resourceBars[barIndex]
    if barData then
      UpdateResourceBar(barData)
    end
  end
  -- Timer bars
  for timerID, barIndex in pairs(ns.CooldownBars.activeTimers or {}) do
    local barData = ns.CooldownBars.timerBars and ns.CooldownBars.timerBars[barIndex]
    if barData then
      UpdateTimerBar(barData)
    end
  end
  end
end

-- ===================================================================
-- REAPPLY ALL APPEARANCE
-- Forces a full appearance redraw on all active bars.
-- Called on login after layout settles so pixel-snapped borders align.
-- ===================================================================
function ns.CooldownBars.ReapplyAllAppearance()
  -- Helper: nudge frame size to force layout engine recalculation,
  -- then reapply appearance so pixel-snapped borders align with fills.
  local function NudgeAndReapply(barData, id, barType)
    if barData and barData.frame then
      local w, h = barData.frame:GetSize()
      if w and h and w > 0 and h > 0 then
        barData.frame:SetSize(w + 0.01, h + 0.01)
        barData.frame:SetSize(w, h)
      end
    end
    ns.CooldownBars.ApplyAppearance(id, barType)
  end

  for barID, barIndex in pairs(ns.CooldownBars.activeCooldowns or {}) do
    local spellID, instance = ParseBarID(barID)
    NudgeAndReapply(ns.CooldownBars.bars and ns.CooldownBars.bars[barIndex], spellID, GetBarTypeKey("cooldown", instance))
  end
  for barID, barIndex in pairs(ns.CooldownBars.activeCharges or {}) do
    local spellID, instance = ParseBarID(barID)
    NudgeAndReapply(ns.CooldownBars.chargeBars and ns.CooldownBars.chargeBars[barIndex], spellID, GetBarTypeKey("charge", instance))
  end
  for spellID, barIndex in pairs(ns.CooldownBars.activeResources or {}) do
    NudgeAndReapply(ns.CooldownBars.resourceBars and ns.CooldownBars.resourceBars[barIndex], spellID, "resource")
  end
  for timerID, barIndex in pairs(ns.CooldownBars.activeTimers or {}) do
    NudgeAndReapply(ns.CooldownBars.timerBars and ns.CooldownBars.timerBars[barIndex], timerID, "timer")
  end
end

-- Install hook on CDMGroups.UpdateGroupVisibility so our bars update
-- in sync with group visibility (same events: combat, mount, death, etc.)
local function InstallVisibilityHook()
  if not ns.CDMGroups or not ns.CDMGroups.UpdateGroupVisibility then return end
  if ns.CooldownBars._visHookInstalled then return end
  ns.CooldownBars._visHookInstalled = true
  
  hooksecurefunc(ns.CDMGroups, "UpdateGroupVisibility", function()
    ns.CooldownBars.RefreshAllBarVisibility()
  end)
end

-- Install after a delay to ensure CDMGroups is initialized
local visHookFrame = CreateFrame("Frame")
visHookFrame:RegisterEvent("PLAYER_LOGIN")
visHookFrame:SetScript("OnEvent", function(self, event)
  C_Timer.After(4, function()
    InstallVisibilityHook()
  end)
  self:UnregisterAllEvents()
end)

-- ===================================================================
-- /timer slash command removed (conflicts with Blizzard's /timer)

-- ===================================================================
-- STACK BAR SLASH COMMAND
-- ===================================================================
SLASH_ARCUISTACKBAR1 = "/stackbar"
SlashCmdList["ARCUISTACKBAR"] = function(msg)
  msg = msg and msg:trim() or ""
  
  if msg == "list" then
    print("|cff00ccff[StackBars]|r Active stack bars:")
    local count = 0
    for timerID, barIndex in pairs(ns.CooldownBars.activeTimers) do
      local cfg = ns.CooldownBars.GetTimerConfig(timerID)
      if cfg and cfg.tracking.barMode == "stack" then
        local name = cfg.tracking.barName or "Stack Bar"
        local barData = ns.CooldownBars.timerBars[barIndex]
        local stacks = barData and barData.currentStacks or 0
        local maxS = cfg.tracking.maxStacks or 4
        local numGens = cfg.tracking.generators and #cfg.tracking.generators or 0
        local numSpenders = cfg.tracking.spenders and #cfg.tracking.spenders or 0
        print(string.format("  #%d: %s (%d/%d stacks) %dG/%dS", timerID, name, stacks, maxS, numGens, numSpenders))
        count = count + 1
      end
    end
    if count == 0 then print("  (none)") end
    
  elseif msg:match("^addgen%s+(%d+)%s+(%d+)%s*(%d*)") then
    local timerID, spellID, stacks = msg:match("^addgen%s+(%d+)%s+(%d+)%s*(%d*)")
    timerID = tonumber(timerID)
    spellID = tonumber(spellID)
    stacks = tonumber(stacks) or 1
    if timerID and spellID then
      ns.CooldownBars.AddStackGenerator(timerID, spellID, stacks)
      local name = C_Spell.GetSpellName(spellID) or "ID:" .. spellID
      print(string.format("|cff00ccff[StackBars]|r Added generator: %s (+%d) to bar #%d", name, stacks, timerID))
    end
    
  elseif msg:match("^addsp%s+(%d+)%s+(%d+)%s*(%d*)") then
    local timerID, spellID, stacks = msg:match("^addsp%s+(%d+)%s+(%d+)%s*(%d*)")
    timerID = tonumber(timerID)
    spellID = tonumber(spellID)
    stacks = tonumber(stacks) or 1
    if timerID and spellID then
      ns.CooldownBars.AddStackSpender(timerID, spellID, stacks)
      local name = C_Spell.GetSpellName(spellID) or "ID:" .. spellID
      print(string.format("|cff00ccff[StackBars]|r Added spender: %s (-%d) to bar #%d", name, stacks, timerID))
    end
    
  elseif msg:match("^set%s+(%d+)%s+(%d+)") then
    local timerID, count = msg:match("^set%s+(%d+)%s+(%d+)")
    timerID = tonumber(timerID)
    count = tonumber(count)
    if timerID and count then
      ns.CooldownBars.SetStacks(timerID, count)
      print(string.format("|cff00ccff[StackBars]|r Set bar #%d to %d stacks", timerID, count))
    end
    
  else
    print("|cff00ccff[StackBars]|r Commands:")
    print("  /stackbar list - List active stack bars")
    print("  /stackbar addgen <timerID> <spellID> [stacks] - Add generator")
    print("  /stackbar addsp <timerID> <spellID> [stacks] - Add spender")
    print("  /stackbar set <timerID> <count> - Set stacks manually")
  end
end

-- ===================================================================
-- CDM GROUP CONTAINER SIZE HOOK FOR COOLDOWN BARS
-- Hooks container's OnSizeChanged - fires only when size changes
-- Zero CPU overhead when nothing is happening
-- ===================================================================
local hookedContainersForCooldownBars = {}  -- [container] = true

local function OnContainerSizeChangedForCooldownBars(container, width, height)
  if not width or not height or width <= 0 or height <= 0 then return end
  -- Round to avoid sub-pixel noise triggering recreates
  width = math.floor(width + 0.5)
  height = math.floor(height + 0.5)
  
  -- Find which group this container belongs to
  local groupName
  if ns.CDMGroups and ns.CDMGroups.groups then
    for name, group in pairs(ns.CDMGroups.groups) do
      if group.container == container then
        groupName = name
        break
      end
    end
  end
  
  if not groupName then return end
  
  -- Update all cooldown/charge/resource/timer bars anchored to this group
  local barTypes = {
    { active = ns.CooldownBars.activeCooldowns, bars = ns.CooldownBars.bars, type = "cooldown" },
    { active = ns.CooldownBars.activeCharges, bars = ns.CooldownBars.chargeBars, type = "charge" },
    { active = ns.CooldownBars.activeResources, bars = ns.CooldownBars.resourceBars, type = "resource" },
    { active = ns.CooldownBars.activeTimers, bars = ns.CooldownBars.timerBars, type = "timer" },
  }
  
  for _, barInfo in ipairs(barTypes) do
    if barInfo.active and barInfo.bars then
      for id, barIndex in pairs(barInfo.active) do
        local cfg
        if barInfo.type == "timer" then
          cfg = ns.CooldownBars.GetTimerConfig(id)
        else
          -- id may be a barID (number for instance 1, string "spellID_N" for instance N)
          local spellID, instance = ParseBarID(id)
          local barTypeKey = GetBarTypeKey(barInfo.type, instance)
          cfg = ns.CooldownBars.GetBarConfig(spellID, barTypeKey)
        end
        if cfg and cfg.display and cfg.display.anchorToGroup and cfg.display.anchorGroupName == groupName then
          if cfg.display.matchGroupWidth then
            local barData = barInfo.bars[barIndex]
            if barData and barData.frame then
              local frame = barData.frame
              local scale = cfg.display.barScale or 1.0
              local isVertical = (cfg.display.barOrientation == "vertical")
              local anchorPoint = cfg.display.anchorPoint or "BOTTOM"
              local isSideAnchor = (anchorPoint == "LEFT" or anchorPoint == "RIGHT")

              local group = ns.CDMGroups and ns.CDMGroups.groups and ns.CDMGroups.groups[groupName]

              local effScale = container:GetEffectiveScale()

              -- matchSlotsOnly: _slotAreaW is plain WoW units — no _pmult needed.
              -- Charge bars: always use _slotArea so slots align per icon (not container+padding).
              local matchDimension
              local forceSlots = (barInfo.type == "charge") and group and group._slotAreaW
              if (cfg.display.matchSlotsOnly or forceSlots) and group and group._slotAreaW then
                matchDimension = isSideAnchor and (group._slotAreaHRaw or group._slotAreaH) or (group._slotAreaWRaw or group._slotAreaW)
              else
                local cW, cH = container:GetWidth(), container:GetHeight()
                matchDimension = isSideAnchor and cH or cW
              end

              local sizeAdjust = cfg.display.matchWidthAdjust or 0
              local barWidth = SnapToGroupPx(matchDimension + sizeAdjust)
              local barHeight

              if barInfo.type == "charge" then
                barHeight = (cfg.display.frameHeight or 38) * scale
              else
                barHeight = cfg.display.height * scale
              end

              -- Swap for vertical orientation (rotates the bar)
              if isVertical then
                frame:SetSize(barHeight, barWidth)
              else
                frame:SetSize(barWidth, barHeight)
              end

              -- Re-anchor frame using GetActualIconInset so slots align with icon area.
              local offsetX = cfg.display.anchorOffsetX or 0
              local offsetY = cfg.display.anchorOffsetY or 0
              local useInsetAnchor = barWidth ~= nil
              local alignInset  = useInsetAnchor and GetActualIconInset(group) or 0
              local alignInsetY = useInsetAnchor and GetActualIconInsetY(group) or 0
              frame:ClearAllPoints()
              if anchorPoint == "TOP" then
                if useInsetAnchor then
                  frame:SetPoint("BOTTOMLEFT", container, "TOPLEFT", alignInset + offsetX, offsetY)
                else
                  frame:SetPoint("BOTTOMLEFT", container, "TOPLEFT", offsetX, offsetY)
                end
              elseif anchorPoint == "BOTTOM" then
                if useInsetAnchor then
                  frame:SetPoint("TOPLEFT", container, "BOTTOMLEFT", alignInset + offsetX, offsetY)
                else
                  frame:SetPoint("TOPLEFT", container, "BOTTOMLEFT", offsetX, offsetY)
                end
              elseif anchorPoint == "LEFT" then
                if useInsetAnchor then
                  frame:SetPoint("TOPRIGHT", container, "TOPLEFT", offsetX, -(alignInsetY + offsetY))
                else
                  frame:SetPoint("RIGHT", container, "LEFT", offsetX, offsetY)
                end
              elseif anchorPoint == "RIGHT" then
                if useInsetAnchor then
                  frame:SetPoint("TOPLEFT", container, "TOPRIGHT", offsetX, -(alignInsetY + offsetY))
                else
                  frame:SetPoint("LEFT", container, "RIGHT", offsetX, offsetY)
                end
              end
              
              -- For charge bars: also resize the slots container and recreate slots
              if barInfo.type == "charge" and barData.slotsContainer then
                local slotHeight = (cfg.display.slotHeight or 14) * scale
                local slotSpacing = (cfg.display.slotSpacing or 3) * scale
                -- In matchGroupWidth mode, slots span exactly the group's slot area — no offset.
                
                barData.slotsContainer:ClearAllPoints()
                if isVertical then
                  barData.slotsContainer:SetPoint("CENTER", frame, "CENTER", 0, 0)
                  barData.slotsContainer:SetSize(slotHeight, barWidth)
                else
                  barData.slotsContainer:SetPoint("CENTER", frame, "CENTER", 0, 0)
                  barData.slotsContainer:SetSize(barWidth, slotHeight)
                end
                
                -- Recreate slots with new width only if width changed
                if barData.maxCharges and barData.maxCharges > 0 then
                  if barData._lastMatchedBarWidth ~= barWidth then
                    barData._lastMatchedBarWidth = barWidth
                    CreateChargeSlots(barData, barData.maxCharges, barWidth, slotHeight, slotSpacing, isVertical, cfg.display)
                    local texturePath = GetTexturePath(ns.API.BarTextureName(cfg.display, cfg.display.texture) or "Blizzard")
                    for _, slot in ipairs(barData.chargeSlots) do
                      if slot.fullBar then slot.fullBar:SetStatusBarTexture(texturePath) end
                      if slot.rechargeBar then slot.rechargeBar:SetStatusBarTexture(texturePath) end
                    end
                  end
                end
              end
            end
          end
        end
      end
    end
  end
end

-- Hook a container for size change events (CooldownBars)
function ns.CooldownBars.HookContainerForAnchoredBars(groupName)
  if not ns.CDMGroups or not ns.CDMGroups.groups then return end
  
  local group = ns.CDMGroups.groups[groupName]
  if not group or not group.container then return end
  
  local container = group.container
  if hookedContainersForCooldownBars[container] then return end  -- Already hooked
  
  hookedContainersForCooldownBars[container] = true
  container:HookScript("OnSizeChanged", OnContainerSizeChangedForCooldownBars)
  
  -- Fire immediately in case the container was already sized before we hooked
  local w, h = container:GetWidth(), container:GetHeight()
  if w and h and w > 0 and h > 0 then
    OnContainerSizeChangedForCooldownBars(container, w, h)
  end
end

-- ===================================================================
-- STACK BAR PUBLIC API
-- ===================================================================

-- Add a generator spell to a stack bar config
function ns.CooldownBars.AddStackGenerator(timerID, spellID, stacks, triggerType, cooldownID)
  local cfg = ns.CooldownBars.GetTimerConfig(timerID)
  if not cfg or cfg.tracking.barMode ~= "stack" then return false end
  cfg.tracking.generators = cfg.tracking.generators or {}
  
  triggerType = triggerType or "spellcast"
  local isAuraType = (triggerType == "auraGained" or triggerType == "auraLost")
  
  -- For aura types, cooldownID is the key; for others, spellID
  if isAuraType then
    cooldownID = tonumber(cooldownID)
    if not cooldownID or cooldownID <= 0 then return false end
    -- Check for duplicate
    for _, gen in ipairs(cfg.tracking.generators) do
      if gen.triggerType == triggerType and tonumber(gen.cooldownID) == cooldownID then
        gen.stacks = stacks or 1
        return true
      end
    end
    table.insert(cfg.tracking.generators, {
      triggerType = triggerType,
      cooldownID = cooldownID,
      stacks = stacks or 1,
    })
  else
    spellID = tonumber(spellID)
    if not spellID or spellID <= 0 then return false end
    -- Check for duplicate
    for _, gen in ipairs(cfg.tracking.generators) do
      if (gen.triggerType or "spellcast") == triggerType and tonumber(gen.spellID) == spellID then
        gen.stacks = stacks or 1
        return true
      end
    end
    table.insert(cfg.tracking.generators, {
      triggerType = triggerType ~= "spellcast" and triggerType or nil, -- nil = spellcast (backward compat)
      spellID = spellID,
      stacks = stacks or 1,
    })
  end
  -- Clear aura states so they re-init
  OnStackConfigChanged(timerID)
  return true
end

-- Remove a generator spell from a stack bar config
function ns.CooldownBars.RemoveStackGenerator(timerID, index)
  local cfg = ns.CooldownBars.GetTimerConfig(timerID)
  if not cfg or not cfg.tracking.generators then return false end
  if index > 0 and index <= #cfg.tracking.generators then
    table.remove(cfg.tracking.generators, index)
    return true
  end
  return false
end

-- Add a spender spell to a stack bar config
function ns.CooldownBars.AddStackSpender(timerID, spellID, stacks, triggerType, cooldownID)
  local cfg = ns.CooldownBars.GetTimerConfig(timerID)
  if not cfg or cfg.tracking.barMode ~= "stack" then return false end
  cfg.tracking.spenders = cfg.tracking.spenders or {}
  
  triggerType = triggerType or "spellcast"
  local isAuraType = (triggerType == "auraGained" or triggerType == "auraLost")
  
  if isAuraType then
    cooldownID = tonumber(cooldownID)
    if not cooldownID or cooldownID <= 0 then return false end
    for _, sp in ipairs(cfg.tracking.spenders) do
      if sp.triggerType == triggerType and tonumber(sp.cooldownID) == cooldownID then
        sp.stacks = stacks or 1
        return true
      end
    end
    table.insert(cfg.tracking.spenders, {
      triggerType = triggerType,
      cooldownID = cooldownID,
      stacks = stacks or 1,
    })
  else
    spellID = tonumber(spellID)
    if not spellID or spellID <= 0 then return false end
    for _, sp in ipairs(cfg.tracking.spenders) do
      if (sp.triggerType or "spellcast") == triggerType and tonumber(sp.spellID) == spellID then
        sp.stacks = stacks or 1
        return true
      end
    end
    table.insert(cfg.tracking.spenders, {
      triggerType = triggerType ~= "spellcast" and triggerType or nil,
      spellID = spellID,
      stacks = stacks or 1,
    })
  end
  OnStackConfigChanged(timerID)
  return true
end

-- Remove a spender spell from a stack bar config
function ns.CooldownBars.RemoveStackSpender(timerID, index)
  local cfg = ns.CooldownBars.GetTimerConfig(timerID)
  if not cfg or not cfg.tracking.spenders then return false end
  if index > 0 and index <= #cfg.tracking.spenders then
    table.remove(cfg.tracking.spenders, index)
    return true
  end
  return false
end

-- Add a suppressor to a stack bar config
-- triggerType "spellcast": sets a timed suppression window when spell is cast
-- triggerType "auraActive": suppresses spenders while a CDM-tracked aura is present
-- triggerType "auraMissing": suppresses spenders while a CDM-tracked aura is absent
function ns.CooldownBars.AddStackSuppressor(timerID, triggerType, spellID, cooldownID, duration)
  local cfg = ns.CooldownBars.GetTimerConfig(timerID)
  if not cfg or cfg.tracking.barMode ~= "stack" then return false end
  cfg.tracking.suppressors = cfg.tracking.suppressors or {}
  triggerType = triggerType or "spellcast"
  
  if triggerType == "auraActive" or triggerType == "auraMissing" then
    cooldownID = tonumber(cooldownID)
    if not cooldownID or cooldownID <= 0 then return false end
    for _, sup in ipairs(cfg.tracking.suppressors) do
      if sup.triggerType == triggerType and tonumber(sup.cooldownID) == cooldownID then
        return true  -- already exists
      end
    end
    table.insert(cfg.tracking.suppressors, { triggerType = triggerType, cooldownID = cooldownID })
  else
    spellID = tonumber(spellID)
    if not spellID or spellID <= 0 then return false end
    for _, sup in ipairs(cfg.tracking.suppressors) do
      local tt = sup.triggerType or "spellcast"
      if (tt == "spellcast" or tt == "spellcastSent") and tonumber(sup.spellID) == spellID then
        sup.duration = duration or 2
        return true
      end
    end
    table.insert(cfg.tracking.suppressors, { spellID = spellID, duration = duration or 2 })
  end
  OnStackConfigChanged(timerID)
  return true
end

function ns.CooldownBars.RemoveStackSuppressor(timerID, index)
  local cfg = ns.CooldownBars.GetTimerConfig(timerID)
  if not cfg or not cfg.tracking.suppressors then return false end
  if index > 0 and index <= #cfg.tracking.suppressors then
    table.remove(cfg.tracking.suppressors, index)
    OnStackConfigChanged(timerID)
    return true
  end
  return false
end

-- Manually set stacks (for testing/debugging)
function ns.CooldownBars.SetStacks(timerID, count)
  local barIndex = ns.CooldownBars.activeTimers[timerID]
  if not barIndex then return false end
  local barData = ns.CooldownBars.timerBars[barIndex]
  if not barData then return false end
  local cfg = ns.CooldownBars.GetTimerConfig(timerID)
  if not cfg or cfg.tracking.barMode ~= "stack" then return false end
  
  local maxStacks = cfg.tracking.maxStacks or 4
  barData.currentStacks = math.min(math.max(count or 0, 0), maxStacks)
  if barData.currentStacks > 0 then
    local stackDur = cfg.tracking.stackDuration or 0
    if stackDur > 0 then
      barData.stackExpiresAt = GetTime() + stackDur
    end
  else
    barData.stackExpiresAt = nil
  end
  UpdateTimerBar(barData)
  return true
end

-- ===================================================================
-- TIMER BARS NAMESPACE ALIASES
-- For compatibility with AppearanceOptions and other modules that
-- look for ns.TimerBars functions
-- ===================================================================
ns.TimerBars = ns.TimerBars or {}
ns.TimerBars.GetTimerConfig = ns.CooldownBars.GetTimerConfig
ns.TimerBars.GetBarFrame = ns.CooldownBars.GetTimerBarFrame
ns.TimerBars.ApplyAppearance = function(timerID)
  ns.CooldownBars.ApplyAppearance(timerID, "timer")
end
ns.TimerBars.AddTimer = ns.CooldownBars.AddTimerBar
ns.TimerBars.RemoveTimer = ns.CooldownBars.RemoveTimerBar
ns.TimerBars.StartTimer = ns.CooldownBars.StartTimer
ns.TimerBars.GenerateTimerID = ns.CooldownBars.GenerateTimerID
ns.TimerBars.activeTimers = ns.CooldownBars.activeTimers

-- ===================================================================
-- END OF ArcUI_CooldownBars.lua
-- ===================================================================