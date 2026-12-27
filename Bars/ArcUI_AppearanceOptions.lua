-- ===================================================================
-- ArcUI_AppearanceOptions.lua
-- Unified Appearance panel for ALL bar types
-- v2.8.1: Added charge text settings for cooldown duration bars
--   - showMaxText, chargeTextAnchor, offsets now available for duration bars
-- v2.8.0: Added ColorCurve threshold support for duration bars
-- Layout matches MWRB style
-- ===================================================================

local ADDON, ns = ...
ns.AppearanceOptions = ns.AppearanceOptions or {}
ns.selectedPerStack = ns.selectedPerStack or 1  -- For per-stack color editing

-- Safe r,g,b,a extraction from color tables (handles indexed arrays from migration)
local function SafeColor(c, dr, dg, db, da)
  if not c or type(c) ~= "table" then return dr or 0, dg or 0, db or 0, da or 1 end
  return (c.r or c[1] or dr or 0), (c.g or c[2] or dg or 0), (c.b or c[3] or db or 0), (c.a or c[4] or da or 1)
end

-- Collapsible section state (persists during session)
-- true = collapsed/closed, false = expanded/open
-- Default all to true (collapsed) for cleaner initial view
local collapsedSections = {
  iconDisplay = true,
  iconDuration = true,
  multiStackLayout = true,
  barSize = true,
  fill = true,
  colorOptions = true,
  background = true,
  border = true,
  frameStrata = true,
  tickMarks = true,
  cdText = true,
  prediction = true,
  forecastSpells = true,
  stackText = true,
  durationText = true,
  readyText = true,
  nameText = true,
  barIcon = true,
  position = true,
  groupAnchor = true,
  behavior = true,
  presets = true,
  autoSwitch = true,
  autoShare = true,
}

local AceConfig = LibStub("AceConfig-3.0")
local AceConfigDialog = LibStub("AceConfigDialog-3.0")
local AceGUI = LibStub("AceGUI-3.0")
local LSM = LibStub and LibStub("LibSharedMedia-3.0", true)
local forecastAddState = { spellID = "", gain = "" }

-- Custom widget ArcUI_EditBox is registered in Core.lua

-- ===================================================================
-- HELPERS
-- ===================================================================
local function GetStatusBarTextures()
  local textures = {["Blizzard"] = "Blizzard", ["Smooth"] = "Smooth"}
  if LSM then
    for _, name in pairs(LSM:List("statusbar")) do
      textures[name] = name
    end
  end
  return textures
end

local function GetBackgroundTextures()
  local textures = {["Solid"] = "Solid"}
  if LSM then
    -- Use background type from LSM for actual background textures
    for _, name in pairs(LSM:List("background")) do
      textures[name] = name
    end
  end
  return textures
end

local function GetFonts()
  local fonts = {["Friz Quadrata TT"] = "Friz Quadrata TT"}
  if LSM then
    for _, name in pairs(LSM:List("font")) do
      fonts[name] = name
    end
  end
  return fonts
end

-- Forward declarations for functions defined later
local IsIconMode
local IsBarMode
local IsDurationBar

local function GetBarOrientations()
  return {
    ["horizontal"] = "Horizontal",
    ["vertical"] = "Vertical"
  }
end

local function GetFillModes()
  return {
    ["drain"] = "Drain",
    ["fill"] = "Fill"
  }
end

-- ===================================================================
-- GET ALL BARS FOR SELECTOR (filtered by current spec)
-- ===================================================================

-- Power types that are spec-specific (Shaman Maelstrom is Elemental only)
local SPEC_RESTRICTED_POWERS = {
  ["SHAMAN"] = {
    [11] = {1},  -- Maelstrom only for Elemental (spec 1)
  }
}

-- All primary power types each class can use across any spec/form
-- Used by autoPrimary color pickers to show only relevant entries
local CLASS_PRIMARY_POWERS = {
  ["WARRIOR"]     = {1},
  ["PALADIN"]     = {0},
  ["HUNTER"]      = {2},
  ["ROGUE"]       = {3},
  ["PRIEST"]      = {0, 13},
  ["DEATHKNIGHT"] = {6},
  ["SHAMAN"]      = {0, 11},
  ["MAGE"]        = {0},
  ["WARLOCK"]     = {0},
  ["MONK"]        = {0, 3},
  ["DRUID"]       = {0, 1, 3, 8},
  ["DEMONHUNTER"] = {17},
  ["EVOKER"]      = {0},
}

local function IsPowerTypeValidForSpec(powerType)
  local _, playerClass = UnitClass("player")
  local currentSpec = GetSpecialization() or 0
  
  local classRestrictions = SPEC_RESTRICTED_POWERS[playerClass]
  if not classRestrictions then return true end
  
  local powerSpecs = classRestrictions[powerType]
  if not powerSpecs then return true end
  
  for _, allowedSpec in ipairs(powerSpecs) do
    if allowedSpec == currentSpec then
      return true
    end
  end
  
  return false
end

-- Check if the player's class uses multiple primary power types
-- (e.g., Druid: Mana/Rage/Energy/Astral Power across forms).
-- These classes use per-power-type profiles instead of per-spec profiles.
local function IsMultiPowerClass()
  local _, playerClass = UnitClass("player")
  local powers = CLASS_PRIMARY_POWERS[playerClass]
  return powers and #powers > 1
end

-- Get the friendly name for a power type ID
local function GetPowerTypeName(powerTypeId)
  if ns.Resources and ns.Resources.PowerTypes then
    for _, pt in ipairs(ns.Resources.PowerTypes) do
      if pt.id == powerTypeId then return pt.name end
    end
  end
  return "Power " .. tostring(powerTypeId)
end

local function GetAllBarsDropdown()
  local values = {}
  local currentSpec = GetSpecialization() or 0
  local db = ns.API and ns.API.GetDB and ns.API.GetDB()
  
  -- Iterate over existing buff/aura bars in database
  if db and db.bars then
    for i, cfg in pairs(db.bars) do
      if cfg and cfg.tracking and cfg.tracking.enabled then
        -- Check if bar should show on current spec
        local showOnSpecs = cfg.behavior and cfg.behavior.showOnSpecs
        local specAllowed = true
        
        if showOnSpecs and #showOnSpecs > 0 then
          specAllowed = false
          for _, spec in ipairs(showOnSpecs) do
            if spec == currentSpec then
              specAllowed = true
              break
            end
          end
        elseif cfg.behavior and cfg.behavior.showOnSpec and cfg.behavior.showOnSpec > 0 then
          specAllowed = (currentSpec == cfg.behavior.showOnSpec)
        end
        
        if specAllowed then
          -- Show label based on trackType: "Cooldown Bar/Icon" for cooldownCharge, "Buff Bar/Icon" for others
          local displayType = cfg.display.displayType or "bar"
          local trackType = cfg.tracking.trackType or "buff"
          local typeLabel
          if trackType == "cooldownCharge" then
            typeLabel = displayType == "icon" and "|cffff9900Cooldown Icon|r" or "|cffff9900Cooldown Bar|r"
          else
            typeLabel = displayType == "icon" and "|cff00ccffBuff Icon|r" or "|cff00ccffBuff Bar|r"
          end
          values["buff_" .. i] = string.format("%s %d: %s", typeLabel, i, cfg.tracking.buffName or cfg.tracking.spellName or "Unknown")
        end
      end
    end
  end
  
  -- Iterate over existing resource bars in database
  if db and db.resourceBars then
    for i, cfg in pairs(db.resourceBars) do
      if cfg and cfg.tracking and cfg.tracking.enabled then
        -- Check if power type is valid for current spec
        local powerType = cfg.tracking.powerType
        if IsPowerTypeValidForSpec(powerType) then
          -- Check if bar should show on current spec
          local showOnSpecs = cfg.behavior and cfg.behavior.showOnSpecs
          local specAllowed = true
          
          if showOnSpecs and #showOnSpecs > 0 then
            specAllowed = false
            for _, spec in ipairs(showOnSpecs) do
              if spec == currentSpec then
                specAllowed = true
                break
              end
            end
          elseif cfg.behavior and cfg.behavior.showOnSpec and cfg.behavior.showOnSpec > 0 then
            specAllowed = (currentSpec == cfg.behavior.showOnSpec)
          end
          
          if specAllowed then
            values["resource_" .. i] = string.format("|cff00ff00Resource|r %d: %s", i, cfg.tracking.powerName or "Unknown")
          end
        end
      end
    end
  end
  
  -- ═══════════════════════════════════════════════════════════════
  -- LEGACY COOLDOWN BARS (from ns.db.char.cooldownBars)
  -- Format: "cooldown_barIndex" e.g. "cooldown_1"
  -- These are the original charge bars rendered by ArcUI_Display
  -- ═══════════════════════════════════════════════════════════════
  if ns.db and ns.db.char and ns.db.char.cooldownBars then
    for i, cfg in pairs(ns.db.char.cooldownBars) do
      if cfg and cfg.tracking and cfg.tracking.enabled then
        local spellName = cfg.tracking.spellName or cfg.tracking.buffName or "Unknown"
        local spellID = cfg.tracking.spellID or 0
        -- Try to get updated spell name
        if spellID > 0 then
          local updatedName = C_Spell.GetSpellName(spellID)
          if updatedName then spellName = updatedName end
        end
        values["cooldown_" .. i] = string.format("|cffffcc00Legacy Charge|r %d: %s", i, spellName)
      end
    end
  end
  
  -- ═══════════════════════════════════════════════════════════════
  -- COOLDOWN BARS (from CooldownBars system)
  -- Format: "cd_barTypeKey_spellID" e.g. "cd_cooldown_12345", "cd_cooldown_2_12345"
  -- 3 bar types: Duration, Charge, Resource
  -- ═══════════════════════════════════════════════════════════════
  if ns.CooldownBars then
    local ParseBarID = ns.CooldownBars.ParseBarID
    local GetBarTypeKey = ns.CooldownBars.GetBarTypeKey
    
    -- Duration bars (all instances)
    for barID, _ in pairs(ns.CooldownBars.activeCooldowns or {}) do
      local spellID, instance = ParseBarID(barID)
      local barTypeKey = GetBarTypeKey("cooldown", instance)
      local name = C_Spell.GetSpellName(spellID) or "Unknown"
      local instLabel = instance > 1 and (" #" .. instance) or ""
      values["cd_" .. barTypeKey .. "_" .. spellID] = string.format("|cffff8800CD Duration%s|r: %s", instLabel, name)
    end
    
    -- Charge bars (all instances)
    for barID, _ in pairs(ns.CooldownBars.activeCharges or {}) do
      local spellID, instance = ParseBarID(barID)
      local barTypeKey = GetBarTypeKey("charge", instance)
      local name = C_Spell.GetSpellName(spellID) or "Unknown"
      local instLabel = instance > 1 and (" #" .. instance) or ""
      values["cd_" .. barTypeKey .. "_" .. spellID] = string.format("|cff00ccffCD Charges%s|r: %s", instLabel, name)
    end
    
    -- Resource bars (Coming Soon - grayed out)
    for spellID, _ in pairs(ns.CooldownBars.activeResources or {}) do
      local name = C_Spell.GetSpellName(spellID) or "Unknown"
      values["cd_resource_" .. spellID] = string.format("|cff666666CD Resource|r: %s |cff888888(Coming Soon)|r", name)
    end
  end
  
  -- ═══════════════════════════════════════════════════════════════
  -- TIMER BARS (from TimerBars/CooldownBars system)
  -- Format: "timer_timerID" e.g. "timer_1"
  -- Shows Timer/Toggle/Stack distinction based on bar mode
  -- Includes both active AND DB-saved configs (for bars not yet triggered)
  -- ═══════════════════════════════════════════════════════════════
  local seenTimerIDs = {}
  
  -- Helper: add a timer bar entry with mode-based label
  local function AddTimerEntry(timerID)
    if seenTimerIDs[timerID] then return end
    seenTimerIDs[timerID] = true
    local cfg = ns.CooldownBars and ns.CooldownBars.GetTimerConfig and ns.CooldownBars.GetTimerConfig(timerID)
    local name = cfg and cfg.tracking and cfg.tracking.barName or "Custom Bar"
    local barMode = cfg and cfg.tracking and cfg.tracking.barMode or "timer"
    local modeLabel, modeColor
    if barMode == "stack" then
      modeLabel = "Custom Stack"
      modeColor = "ffcc66ff"  -- Purple (matches all custom bar types)
    elseif cfg and cfg.tracking and cfg.tracking.unlimitedDuration then
      modeLabel = "Custom Toggle"
      modeColor = "ffcc66ff"  -- Purple
    else
      modeLabel = "Custom Timer"
      modeColor = "ffcc66ff"  -- Purple
    end
    values["timer_" .. timerID] = string.format("|c%s%s|r: %s", modeColor, modeLabel, name)
  end
  
  -- First: active runtime timers
  if ns.TimerBars and ns.TimerBars.activeTimers then
    for timerID in pairs(ns.TimerBars.activeTimers) do
      AddTimerEntry(timerID)
    end
  end
  
  -- Second: DB-saved timer configs (may not be active yet)
  if ns.db and ns.db.char and ns.db.char.timerBarConfigs then
    for timerID in pairs(ns.db.char.timerBarConfigs) do
      AddTimerEntry(timerID)
    end
  end
  
  if next(values) == nil then
    values["none"] = "No bars configured for this spec"
  end
  
  return values
end

-- Store selected bar
local selectedAppearanceBar = nil

-- Auto Primary: which power type profile is being edited in options
-- nil = editing base/current, number = editing that power type's profile
local editingAutoPowerProfile = nil

local function GetSelectedBarType()
  if not selectedAppearanceBar then return nil, nil end
  
  -- Handle timer bars: "timer_timerID" format
  local timerID = selectedAppearanceBar:match("timer_(%d+)")
  if timerID then
    return "timer", tonumber(timerID)
  end
  
  -- Handle cooldown bars: "cd_barTypeKey_spellID" format
  -- barTypeKey can include instance suffix like "cooldown_2"
  -- Use greedy (.+) to capture barTypeKey, anchored to end for spellID
  local cdType, spellID = selectedAppearanceBar:match("^cd_(.+)_(%d+)$")
  if cdType and spellID then
    return "cd_" .. cdType, tonumber(spellID)
  end
  
  -- Handle regular bars: "barType_barNum" format
  local barType, barNum = selectedAppearanceBar:match("(%w+)_(%d+)")
  return barType, tonumber(barNum)
end

-- Check if selected bar is a duration bar (tracks duration instead of stacks)
IsDurationBar = function()
  local barType, barNum = GetSelectedBarType()
  if not barType or not barNum then return false end
  
  -- Resource bars are never duration bars
  if barType == "resource" then return false end
  
  -- Timer bars ARE duration bars
  if barType == "timer" then return true end
  
  -- Cooldown bars from CooldownBars system ARE duration bars
  -- cd_cooldown = duration bar, cd_charge = recharge bar (both show time progression)
  -- Also matches instance-suffixed types like cd_cooldown_2, cd_charge_3
  if barType:find("^cd_cooldown") or barType:find("^cd_charge") then
    return true
  end
  
  -- Check buff bar config - ONLY useDurationBar flag determines if it's a duration bar
  local cfg = ns.API.GetBarConfig(barNum)
  if not cfg or not cfg.tracking then return false end
  -- Duration bar ONLY if useDurationBar is explicitly true
  return cfg.tracking.useDurationBar == true
end

local function GetSelectedConfig()
  local barType, barNum = GetSelectedBarType()
  if not barType or not barNum then return nil end
  
  if barType == "buff" then
    -- Regular bars (including cooldownCharge bars which now use regular bar config)
    return ns.API.GetBarConfig(barNum), "buff"
  elseif barType == "resource" then
    return ns.API.GetResourceBarConfig(barNum), "resource"
  elseif barType == "cooldown" then
    -- Legacy cooldown bars (from ns.db.char.cooldownBars)
    return ns.API.GetCooldownBarConfig(barNum), "cooldown"
  elseif barType == "timer" then
    -- Timer bars
    if ns.TimerBars and ns.TimerBars.GetTimerConfig then
      return ns.TimerBars.GetTimerConfig(barNum), "timer"
    end
  elseif barType:find("^cd_") then
    -- Cooldown bars: barType is "cd_cooldown", "cd_charge", etc.
    -- barNum is actually a spellID
    local cdBarType = barType:gsub("^cd_", "")  -- Remove "cd_" prefix
    local spellID = barNum
    
    -- CD Resource bars are "Coming Soon" - return nil to hide all options
    if cdBarType == "resource" then
      return nil, barType
    end
    
    if ns.CooldownBars and ns.CooldownBars.GetBarConfig then
      return ns.CooldownBars.GetBarConfig(spellID, cdBarType), barType
    end
  end
  return nil
end

-- Check if current bar is in icon display mode
IsIconMode = function()
  local cfg = GetSelectedConfig()
  return cfg and cfg.display and cfg.display.displayType == "icon"
end

-- Selected bar is driven by the CDM Timer Mirror (12.1 lane). The mirror
-- re-pushes the CD Manager bar item's OWN secret timer values into our bar,
-- so options that would need to COMPUTE on those values (fill direction,
-- smoothing interpolation, conditional color layers) cannot apply.
local function IsMirrorBar()
  if not (ns.API and ns.API.IS_121) then return false end
  local cfg = GetSelectedConfig()
  return (cfg and cfg.tracking and cfg.tracking.cdmMirror) and true or false
end

-- Check if current bar is in bar display mode (or no selection)
IsBarMode = function()
  local cfg = GetSelectedConfig()
  return not cfg or not cfg.display or cfg.display.displayType ~= "icon"
end

-- Zone helpers live on one table: Lua 5.1 caps a function at 60 upvalues,
-- and the options table closes over enough already that six separate
-- file-level locals push it past the limit.
local ZoneUtil = {}

function ZoneUtil.TextThresholdIsPercent(cfg)
  if not cfg then return true end
  if cfg.display.textColorThresholdAsPercent ~= nil then
    return cfg.display.textColorThresholdAsPercent
  end
  return not (cfg.tracking and cfg.tracking.resourceCategory == "secondary")
end

function ZoneUtil.ResourceBarPowerType(cfg)
  if not cfg or not cfg.tracking then return nil end
  if cfg.tracking.resourceCategory == "autoPrimary" then return (UnitPowerType("player")) end
  if cfg.tracking.resourceCategory == "secondary" then
    local st = cfg.tracking.secondaryType
    local info = st and ns.Resources and ns.Resources.SecondaryTypesLookup
                 and ns.Resources.SecondaryTypesLookup[st]
    return info and info.powerType or nil
  end
  return cfg.tracking.powerType
end

function ZoneUtil.ZoneSpells(cfg, i)
  if not cfg or not cfg.display then return nil end
  local set = cfg.display["textColorThresholdT" .. i .. "Spells"]
  if type(set) == "table" and next(set) then return set end
  local legacy = cfg.display["textColorThresholdT" .. i .. "Spell"]
  if legacy then return { [tostring(legacy)] = true } end
  return nil
end

function ZoneUtil.ZoneHasSpell(cfg, i)
  return ZoneUtil.ZoneSpells(cfg, i) ~= nil
end
function ZoneUtil.SpellIconMarkup(icon)
  if not icon then return "" end
  return string.format("|T%s:16:16:0:0:64:64:5:59:5:59|t ", tostring(icon))
end

function ZoneUtil.ZoneSpellChoices(cfg, i, keyBase)
  local out = { [""] = "|cff888888(fixed value)|r" }
  if not (ns.Resources and ns.Resources.GetResourceSpenders) then return out end
  for _, s in ipairs(ns.Resources.GetResourceSpenders(ZoneUtil.ResourceBarPowerType(cfg))) do
    if s.castable then
      out[tostring(s.spellID)] = string.format("%s%s |cff888888(%d)|r",
        ZoneUtil.SpellIconMarkup(s.icon), s.name, s.cost)
    else
      out[tostring(s.spellID)] = string.format("%s%s |cff888888(%d)|r |cffffcc00not talented|r",
        ZoneUtil.SpellIconMarkup(s.icon), s.name, s.cost)
    end
  end
  local set
  if keyBase then
    set = cfg and cfg.display and cfg.display[keyBase .. "Spells"]
  else
    set = ZoneUtil.ZoneSpells(cfg, i)
  end
  if set then
    for key in pairs(set) do
      if not out[key] then
        local si = C_Spell and C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(tonumber(key))
        out[key] = string.format("%s%s |cffff6b6b(unavailable)|r",
          ZoneUtil.SpellIconMarkup(si and si.iconID), (si and si.name) or ("Spell " .. key))
      end
    end
  end
  return out
end

-- Check if selected bar is a resource bar
local function IsResourceBar()
  local barType, _ = GetSelectedBarType()
  return barType == "resource"
end

-- Check if selected bar is an aura (buff/debuff) bar -- these render via
-- ns.Display.UpdateBar / UpdateDurationBar, the only path wired for per-side Fill Inset.
local function IsAuraBar()
  local barType, _ = GetSelectedBarType()
  return barType == "buff"
end

-- Check if the selected bar is a Maelstrom Weapon icons-mode resource bar
-- Used to unhide the Duration Text section for this specific bar type
local function IsMaelstromIconsBar()
  if not IsResourceBar() then return false end
  local cfg = GetSelectedConfig()
  if not cfg then return false end
  return (cfg.tracking and cfg.tracking.secondaryType == "maelstromWeapon")
     and (cfg.display and cfg.display.thresholdMode == "icons")
end

-- Check if selected bar is an autoPrimary resource bar
local function IsAutoPrimaryBar()
  if not IsResourceBar() then return false end
  local cfg = GetSelectedConfig()
  return cfg and cfg.tracking and cfg.tracking.resourceCategory == "autoPrimary"
end

-- Auto-initialize editingAutoPowerProfile when landing on an autoPrimary bar.
-- Single-power classes: auto-enable per-spec profiles.
-- Multi-power classes (Druid): always use per-power-type profiles.
local function SyncEditingAutoPower()
  if not IsAutoPrimaryBar() then return end
  local _, barNum = GetSelectedBarType()
  barNum = tonumber(barNum)
  if not barNum then return end
  
  local cfg = GetSelectedConfig()
  if not cfg or not cfg.tracking then return end
  
  if IsMultiPowerClass() then
    -- Multi-power classes (Druid, Monk, etc.) use per-POWER-TYPE profiles.
    -- If per-spec was erroneously enabled (from older version), revert it now.
    if cfg.tracking.usePerSpecProfiles then
      if ns.Resources and ns.Resources.DisablePerSpecProfiles then
        ns.Resources.DisablePerSpecProfiles(barNum)
      else
        cfg.tracking.usePerSpecProfiles = nil
      end
    end
    -- Ensure autoShareCategories exists with all-independent defaults
    -- (each power type gets its own look by default, user can opt-in to sharing)
    if not cfg.tracking.autoShareCategories then
      cfg.tracking.autoShareCategories = {
        colors = false, fill = false, text = false,
        background = false, border = false, tickMarks = false,
      }
    end
    -- Sync to current power type
    local currentPower = UnitPowerType("player")
    editingAutoPowerProfile = currentPower
    if ns.Resources and ns.Resources.SetEditingAutoPower then
      ns.Resources.SetEditingAutoPower(barNum, currentPower)
    end
  else
    -- Single-power classes: use per-SPEC profiles.
    if not cfg.tracking.usePerSpecProfiles then
      if ns.Resources and ns.Resources.EnablePerSpecProfiles then
        ns.Resources.EnablePerSpecProfiles(barNum)
      end
    end
    local currentKey
    if ns.Resources and ns.Resources.GetCurrentProfileKey then
      currentKey = ns.Resources.GetCurrentProfileKey(barNum)
    else
      currentKey = "spec" .. (GetSpecialization() or 1)
    end
    editingAutoPowerProfile = currentKey
    if ns.Resources and ns.Resources.SetEditingAutoPower then
      ns.Resources.SetEditingAutoPower(barNum, currentKey)
    end
  end
end

-- Check if selected bar supports CDM Group anchoring
-- Includes: resource bars, cooldown bars (cd_cooldown, cd_charge, cd_resource), timer bars
local function SupportsCDMGroupAnchor()
  local barType, _ = GetSelectedBarType()
  if not barType then return false end
  -- Aura bars (buff/debuff tracking)
  if barType == "buff" then return true end
  -- Resource bars
  if barType == "resource" then return true end
  -- CooldownBars system bars
  if barType:find("^cd_") then return true end
  -- Timer bars
  if barType == "timer" then return true end
  return false
end

-- Check if selected bar is a cooldown bar (from CooldownBars system)
local function IsCooldownBar()
  local barType, _ = GetSelectedBarType()
  return barType and barType:find("^cd_") ~= nil
end

-- Check if selected bar is a timer bar (from TimerBars system)
local function IsTimerBar()
  local barType, _ = GetSelectedBarType()
  return barType == "timer"
end

-- Check if selected bar is a legacy cooldown bar (from ns.db.char.cooldownBars)
local function IsLegacyCooldownBar()
  local barType, _ = GetSelectedBarType()
  return barType == "cooldown"
end

-- Get the cooldown bar type (cooldown, charge, resource)
local function GetCooldownBarType()
  local barType, _ = GetSelectedBarType()
  if barType and barType:find("^cd_") then
    local cdType = barType:gsub("^cd_", "")
    -- Strip instance suffix: "charge_2" -> "charge", "cooldown_3" -> "cooldown"
    return cdType:match("^(%a+)") or cdType
  end
  return nil
end

-- Check if selected bar is a charge bar (from CooldownBars system)
local function IsChargeBar()
  local cdType = GetCooldownBarType()
  return cdType == "charge"
end

-- Check if selected bar is a cooldown duration bar (from CooldownBars system)
local function IsCooldownDurationBar()
  local cdType = GetCooldownBarType()
  return cdType == "cooldown"
end

-- Check if selected bar is a CooldownBars resource bar (from CooldownBars system)
local function IsCooldownResourceBar()
  local cdType = GetCooldownBarType()
  return cdType == "resource"
end

-- Check if selected bar is a cooldown charge bar (by trackType in buff bars)
local function IsCooldownChargeBar()
  local barType, barNum = GetSelectedBarType()
  if barType == "buff" and barNum then
    local cfg = ns.API.GetBarConfig(barNum)
    if cfg and cfg.tracking and cfg.tracking.trackType == "cooldownCharge" then
      return true
    end
  end
  return false
end

-- Check if selected bar is a custom aura (trackType == "customAura")
local function IsCustomAura()
  local barType, barNum = GetSelectedBarType()
  if barType == "buff" and barNum then
    local cfg = ns.API.GetBarConfig(barNum)
    if cfg and cfg.tracking and cfg.tracking.trackType == "customAura" then
      return true
    end
  end
  return false
end

-- Check if selected bar is a custom cooldown (trackType == "customCooldown")
local function IsCustomCooldown()
  local barType, barNum = GetSelectedBarType()
  if barType == "buff" and barNum then
    local cfg = ns.API.GetBarConfig(barNum)
    if cfg and cfg.tracking and cfg.tracking.trackType == "customCooldown" then
      return true
    end
  end
  return false
end

-- Check if selected bar is any custom tracking type
local function IsCustomTracking()
  return IsCustomAura() or IsCustomCooldown()
end

-- Check if selected resource bar is in fragmented or icons display mode
local function IsFragmentedOrIconsMode()
  local cfg = GetSelectedConfig()
  if not cfg then return false end
  local mode = cfg.display and cfg.display.thresholdMode
  return mode == "fragmented" or mode == "icons"
end

-- Check if in any non-continuous display mode (segmented, fragmented, or icons)
local function IsNonContinuousMode()
  local cfg = GetSelectedConfig()
  if not cfg then return false end
  local mode = cfg.display and cfg.display.thresholdMode
  if not mode then return false end
  -- Primary/autoPrimary and secret secondary resource bars can NEVER be perStack/fragmented/icons.
  -- If a skin left an invalid mode, fix it now so the UI stays correct.
  if (mode == "fragmented" or mode == "icons" or mode == "perStack") and IsResourceBar() then
    local resCat = cfg.tracking and cfg.tracking.resourceCategory
    local secType = cfg.tracking and cfg.tracking.secondaryType
    local isSecretSecondary = resCat == "secondary" and secType
      and ns.Resources and ns.Resources.SecretSecondaryTypes and ns.Resources.SecretSecondaryTypes[secType]
    if resCat ~= "secondary" or isSecretSecondary then
      cfg.display.thresholdMode = "simple"
      return false
    end
  end
  return mode == "perStack" or mode == "fragmented" or mode == "icons"
end

-- Check if selected resource bar tracks a type with per-segment cooldowns (Runes, Essence)
local function HasCooldownSegments()
  if not IsResourceBar() then return false end
  local cfg = GetSelectedConfig()
  if not cfg or not cfg.tracking then return false end
  local st = cfg.tracking.secondaryType
  return st == "runes" or st == "essence"
end

-- Apply color ranges to stackColors array
local function ApplyColorRanges(cfg)
  if not cfg then return end
  local maxStacks = cfg.tracking.maxStacks or cfg.tracking.maxValue or 10
  
  -- Initialize stackColors if needed
  if not cfg.stackColors then cfg.stackColors = {} end
  
  -- Clear existing stack colors
  for i = 1, maxStacks do
    cfg.stackColors[i] = nil
  end
  
  -- Apply ranges in order (later ranges override earlier)
  local ranges = cfg.colorRanges or {}
  
  -- Range 1 is always active
  if ranges[1] then
    local r = ranges[1]
    local fromVal = r.from or 1
    local toVal = r.to or maxStacks
    local color = r.color or {r=0, g=0.5, b=1, a=1}
    for i = fromVal, math.min(toVal, maxStacks) do
      cfg.stackColors[i] = {r=color.r, g=color.g, b=color.b, a=color.a or 1}
    end
  end
  
  -- Range 2 if enabled
  if ranges[2] and ranges[2].enabled then
    local r = ranges[2]
    local fromVal = r.from or 5
    local toVal = r.to or 8
    local color = r.color or {r=1, g=1, b=0, a=1}
    for i = fromVal, math.min(toVal, maxStacks) do
      cfg.stackColors[i] = {r=color.r, g=color.g, b=color.b, a=color.a or 1}
    end
  end
  
  -- Range 3 if enabled
  if ranges[3] and ranges[3].enabled then
    local r = ranges[3]
    local fromVal = r.from or 9
    local toVal = r.to or 12
    local color = r.color or {r=0, g=1, b=0, a=1}
    for i = fromVal, math.min(toVal, maxStacks) do
      cfg.stackColors[i] = {r=color.r, g=color.g, b=color.b, a=color.a or 1}
    end
  end
  
  -- Fill any gaps with default color
  local defaultColor = {r=0.3, g=0.3, b=0.3, a=1}
  for i = 1, maxStacks do
    if not cfg.stackColors[i] then
      cfg.stackColors[i] = defaultColor
    end
  end
end

-- ===================================================================
-- LIVE PREVIEW SYSTEM
-- ===================================================================
local livePreviewEnabled = false
local livePreviewStatic = false  -- Static mode vs animated
local _presetSaveName = ""  -- Input field for save skin name
local _pushSelected = {}    -- [targetKey] = true — bars chosen in the Push Look picker
local _pushScope = "sameType"  -- "sameType" | "allTypes" | "custom" — Push Look target scope
local _presetSaveCategories = nil  -- Category toggles for saving (lazy init)

-- Initialize category toggles with defaults
local function EnsureSaveCategories()
  if not _presetSaveCategories then
    _presetSaveCategories = ns.Presets and ns.Presets.DefaultCategories() or {
      colors = true, fill = true, size = true, text = true,
      background = true, border = true, tickMarks = true,
    }
  end
  return _presetSaveCategories
end
local staticPreviewValue = 5
local previewTimer = nil
local previewValue = 0
local previewDirection = 1  -- 1 = filling, -1 = emptying
local ANIMATION_DURATION = 6.0  -- Full cycle takes 6 seconds (up and down)
local ANIMATION_TICK = 0.05  -- Update every 50ms for smooth animation

-- Forward declare
local ApplyPreviewValue

-- Helper: Clear color curve cache for the current selected bar
local function ClearSelectedBarColorCurve()
  local barType, barNum = GetSelectedBarType()
  if not barType or not barNum then return end
  
  if barType and barType:find("^cd_") then
    -- Cooldown bar - clear from CooldownBars system
    local cdBarType = barType:gsub("^cd_", "")
    local spellID = barNum
    if ns.CooldownBars and ns.CooldownBars.ClearCooldownColorCurve then
      ns.CooldownBars.ClearCooldownColorCurve(spellID, cdBarType)
    end
  else
    -- Aura bar - clear from Display system
    if ns.Display and ns.Display.ClearDurationColorCurve then
      ns.Display.ClearDurationColorCurve(barNum)
    end
  end
end

-- Throttle timer handle for RefreshBar (prevents flickering from rapid color picker changes)
local refreshBarTimer = nil

-- forType/forNum: a bar other than the selected one (the texture picker's
-- preview stays on the bar it opened for)
local function RefreshBarImmediate(forType, forNum)
  local barType, barNum = forType, forNum
  if not barType then barType, barNum = GetSelectedBarType() end
  if not barType or not barNum then return end
  
  -- Bump config version so Display's cached setup invalidates
  -- Without this, _configVersion gates skip SetOrientation/SetTexture/etc.
  if barType == "buff" and ns.Display and ns.Display.BumpConfigVersion then
    ns.Display.BumpConfigVersion(barNum)
  end
  
  if barType == "buff" then
    if ns.Display and ns.Display.ApplyAppearance then
      ns.Display.ApplyAppearance(barNum)
    end
    -- Force update to refresh tick marks and other dynamic elements
    if ns.API and ns.API.RefreshDisplay then
      ns.API.RefreshDisplay(barNum)
    end
  elseif barType == "resource" then
    if ns.Resources and ns.Resources.ApplyAppearance then
      ns.Resources.ApplyAppearance(barNum)
    end
    if ns.Resources and ns.Resources.UpdateBar then
      ns.Resources.UpdateBar(barNum)
    end
  elseif barType == "timer" then
    -- Timer bars
    if ns.TimerBars and ns.TimerBars.ApplyAppearance then
      ns.TimerBars.ApplyAppearance(barNum)
    end
    -- Force update to refresh text visibility (needed for preview mode)
    if ns.CooldownBars and ns.CooldownBars.ForceUpdate then
      ns.CooldownBars.ForceUpdate(barNum, "timer")
    end
  elseif barType:find("^cd_") then
    -- Cooldown bars: barType is "cd_cooldown", "cd_charge", etc.
    -- barNum is actually a spellID
    local cdBarType = barType:gsub("^cd_", "")  -- Remove "cd_" prefix
    local spellID = barNum
    if ns.CooldownBars and ns.CooldownBars.ApplyAppearance then
      ns.CooldownBars.ApplyAppearance(spellID, cdBarType)
    end
  end
  
  -- Re-apply preview value if static preview is active (delay to let ApplyAppearance complete)
  if livePreviewEnabled and livePreviewStatic then
    C_Timer.After(0.1, function()
      if livePreviewEnabled and livePreviewStatic then
        ApplyPreviewValue(staticPreviewValue)
      end
    end)
  end
end

-- Throttled RefreshBar: batches rapid calls (e.g. from color picker dragging) into a single update
-- Prevents flickering caused by ApplyAppearance recreating charge slots on every call
local function RefreshBar()
  if refreshBarTimer then
    refreshBarTimer:Cancel()
  end
  refreshBarTimer = C_Timer.NewTimer(0.03, function()
    refreshBarTimer = nil
    RefreshBarImmediate()
  end)
end

local updateBarTimer = nil

local function UpdateBarImmediate()
  local barType, barNum = GetSelectedBarType()
  if not barType or not barNum then return end
  
  if barType == "buff" then
    if ns.Display and ns.Display.UpdateBar then
      ns.Display.UpdateBar(barNum)
    end
  elseif barType == "resource" then
    if ns.Resources and ns.Resources.UpdateBar then
      ns.Resources.UpdateBar(barNum)
    end
  elseif barType == "timer" then
    -- Timer bars
    if ns.TimerBars and ns.TimerBars.ApplyAppearance then
      ns.TimerBars.ApplyAppearance(barNum)
    end
  elseif barType:find("^cd_") then
    -- Cooldown bars: ApplyAppearance for visual settings, ForceUpdate for behavior/visibility
    local cdBarType = barType:gsub("^cd_", "")
    local spellID = barNum
    if ns.CooldownBars then
      if ns.CooldownBars.ApplyAppearance then
        ns.CooldownBars.ApplyAppearance(spellID, cdBarType)
      end
      -- Also trigger visibility re-evaluation for behavior settings (hideWhenReady, etc.)
      if ns.CooldownBars.ForceUpdate then
        ns.CooldownBars.ForceUpdate(spellID, cdBarType)
      end
    end
  end
  
  -- Re-apply preview value if static preview is active (delay to let UpdateBar complete)
  if livePreviewEnabled and livePreviewStatic then
    C_Timer.After(0.1, function()
      if livePreviewEnabled and livePreviewStatic then
        ApplyPreviewValue(staticPreviewValue)
      end
    end)
  end
end

-- Throttled UpdateBar: batches rapid calls into a single update
local function UpdateBar()
  if updateBarTimer then
    updateBarTimer:Cancel()
  end
  updateBarTimer = C_Timer.NewTimer(0.03, function()
    updateBarTimer = nil
    UpdateBarImmediate()
  end)
end

-- Helper: Refresh bar + notify AceConfig to update color swatches
-- Use ONLY from color picker setters where other swatches need to visually update.
-- Do NOT use from sliders/ranges — NotifyChange re-renders the panel and steals slider focus.
local function RefreshBarAndSwatches()
  RefreshBar()
  LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI")
end

-- The texture picker's hook into the selected bar: it previews there without
-- saving, and refreshes without NotifyChange so the panel is not rebuilt.
local function TexturePreview()
  local cfg = GetSelectedConfig()
  if not (cfg and cfg.display) then return nil end
  local barType, barNum = GetSelectedBarType()
  return {
    owner = cfg.display,
    refresh = function() RefreshBarImmediate(barType, barNum) end,
    color = cfg.display.barColor or { r = 0, g = 0.5, b = 1 },
    barName = function()
      local label = GetAllBarsDropdown()[selectedAppearanceBar] or ""
      label = label:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
      return label:match(":%s*(.-)%s*$") or label
    end,
  }
end

local function StopPreview()
  livePreviewEnabled = false
  livePreviewStatic = false
  if previewTimer then
    previewTimer:Cancel()
    previewTimer = nil
  end
  previewValue = 0
  previewDirection = 1
  
  -- Disable preview mode in Display module
  if ns.Display and ns.Display.SetPreviewMode then
    ns.Display.SetPreviewMode(false)
  end
  
  -- Reset bar to actual value
  local barType, barNum = GetSelectedBarType()
  if barType and barNum then
    if barType == "buff" then
      -- Trigger a refresh which will use actual tracking data
      if ns.API and ns.API.RefreshDisplay then
        ns.API.RefreshDisplay(barNum)
      elseif ns.Display and ns.Display.UpdateBar then
        ns.Display.UpdateBar(barNum)
      end
    elseif barType == "resource" then
      if ns.Resources and ns.Resources.UpdateBar then
        ns.Resources.UpdateBar(barNum)
      end
    elseif barType == "cooldown" then
      -- Clear preview mode so tracking resumes
      if ns.CooldownBars and ns.CooldownBars.SetPreviewMode then
        ns.CooldownBars.SetPreviewMode(barNum, false)
      end
    end
  end
end

ApplyPreviewValue = function(value)
  local barType, barNum = GetSelectedBarType()
  if not barType or not barNum then return end
  
  -- Call UpdateBar directly with preview value - this handles all display modes correctly
  if barType == "buff" then
    local cfg = ns.API.GetBarConfig(barNum)
    if cfg then
      local useDurationBar = cfg.tracking.useDurationBar
      
      if useDurationBar then
        -- Duration bar - call UpdateDurationBar
        -- For duration bars, maxStacks is used to scale the preview
        -- Use maxDuration if set, otherwise default to 30
        local maxDuration = cfg.tracking.maxDuration or 30
        -- Ensure we have a valid max for the preview calculation
        local maxForPreview = math.max(1, maxDuration)
        if ns.Display and ns.Display.UpdateDurationBar then
          ns.Display.UpdateDurationBar(barNum, value, maxForPreview, true, nil, nil, nil)
        end
      else
        -- Stack bar - call UpdateBar
        local maxStacks = cfg.tracking.maxStacks or 10
        if ns.Display and ns.Display.UpdateBar then
          ns.Display.UpdateBar(barNum, value, maxStacks, true)
        end
      end
    end
  elseif barType == "resource" then
    if ns.Resources and ns.Resources.SetPreviewValue then
      ns.Resources.SetPreviewValue(barNum, value)
    end
  elseif barType == "cooldown" then
    if ns.CooldownBars and ns.CooldownBars.SetPreviewValue then
      ns.CooldownBars.SetPreviewValue(barNum, value)
    elseif ns.CooldownBars and ns.CooldownBars.UpdateBar then
      -- Fallback if SetPreviewValue not available
      local cfg = ns.API.GetBarConfig(barNum)
      local maxStacks = cfg and cfg.tracking and cfg.tracking.maxStacks or 3
      ns.CooldownBars.UpdateBar(barNum, value, maxStacks)
    end
  end
end

local function RunPreview()
  if not livePreviewEnabled then return end
  if livePreviewStatic then return end  -- Don't animate in static mode
  
  local barType, barNum = GetSelectedBarType()
  if not barType or not barNum then return end
  
  local cfg
  if barType == "buff" then
    cfg = ns.API.GetBarConfig(barNum)
  elseif barType == "resource" then
    cfg = ns.API.GetResourceBarConfig(barNum)
  elseif barType == "cooldown" then
    cfg = ns.API.GetBarConfig(barNum)
  end
  if not cfg then return end
  
  -- Get the appropriate max value based on bar type
  local maxVal
  if barType == "buff" and cfg.tracking.useDurationBar then
    -- Duration bar - use maxDuration (default to 30 for preview)
    maxVal = cfg.tracking.maxDuration or 30
  else
    -- Stack bar or resource bar
    maxVal = cfg.tracking.maxValue or cfg.tracking.maxStacks or 10
  end
  
  -- Ensure maxVal is at least 1 to avoid division issues
  maxVal = math.max(1, maxVal)
  
  -- Time-based animation: full cycle takes ANIMATION_DURATION seconds
  local stepSize = (maxVal * 2 * ANIMATION_TICK) / ANIMATION_DURATION
  
  -- Update preview value
  previewValue = previewValue + (previewDirection * stepSize)
  if previewValue >= maxVal then
    previewValue = maxVal
    previewDirection = -1
  elseif previewValue <= 0 then
    previewValue = 0
    previewDirection = 1
  end
  
  -- Update the global previewStacks decimal (0-1) in Display module
  local pct = previewValue / maxVal
  if ns.Display and ns.Display.SetPreviewStacks then
    ns.Display.SetPreviewStacks(pct)
  end
  
  ApplyPreviewValue(math.floor(previewValue + 0.5))
end

local function StartPreview()
  livePreviewEnabled = true
  livePreviewStatic = false
  previewValue = 0
  previewDirection = 1
  
  -- Enable preview mode in Display module for consistent detection
  if ns.Display and ns.Display.SetPreviewMode then
    ns.Display.SetPreviewMode(true)
  end
  
  if previewTimer then
    previewTimer:Cancel()
  end
  
  previewTimer = C_Timer.NewTicker(ANIMATION_TICK, RunPreview)
end

local function StartStaticPreview(value)
  livePreviewEnabled = true
  livePreviewStatic = true
  staticPreviewValue = value or 5
  
  -- Enable preview mode in Display module for consistent detection
  if ns.Display and ns.Display.SetPreviewMode then
    ns.Display.SetPreviewMode(true)
  end
  
  -- Calculate and set previewStacks decimal (0-1) in Display module
  local barType, barNum = GetSelectedBarType()
  if barType and barNum then
    local cfg
    if barType == "buff" then
      cfg = ns.API.GetBarConfig(barNum)
    elseif barType == "resource" then
      cfg = ns.API.GetResourceBarConfig(barNum)
    end
    if cfg then
      local maxVal
      if barType == "buff" and cfg.tracking.useDurationBar then
        maxVal = cfg.tracking.maxDuration or 30
      else
        maxVal = cfg.tracking.maxValue or cfg.tracking.maxStacks or 10
      end
      maxVal = math.max(1, maxVal)
      local pct = staticPreviewValue / maxVal
      if ns.Display and ns.Display.SetPreviewStacks then
        ns.Display.SetPreviewStacks(pct)
      end
    end
  end
  
  if previewTimer then
    previewTimer:Cancel()
    previewTimer = nil
  end
  
  ApplyPreviewValue(staticPreviewValue)
end

-- ===================================================================
-- EDITING INDICATOR
-- ===================================================================
local currentEditingFrame = nil

local function HideEditingIndicator()
  if currentEditingFrame and currentEditingFrame.editingText then
    currentEditingFrame.editingText:Hide()
  end
  currentEditingFrame = nil
end

local function ShowEditingIndicator()
  -- Hide previous indicator
  HideEditingIndicator()
  
  local barType, barNum = GetSelectedBarType()
  if not barType or not barNum then return end
  
  local frame = nil
  if barType == "buff" then
    frame = ns.Display and ns.Display.GetBarFrame and ns.Display.GetBarFrame(barNum)
  elseif barType == "resource" then
    frame = ns.Resources and ns.Resources.GetBarFrame and ns.Resources.GetBarFrame(barNum)
  elseif barType == "cooldown" then
    frame = ns.CooldownBars and ns.CooldownBars.GetBarFrame and ns.CooldownBars.GetBarFrame(barNum)
  elseif barType == "timer" then
    frame = ns.TimerBars and ns.TimerBars.GetBarFrame and ns.TimerBars.GetBarFrame(barNum)
  end
  
  if not frame then return end
  
  -- Create editing text if it doesn't exist
  if not frame.editingText then
    frame.editingText = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    frame.editingText:SetTextColor(1, 1, 0, 1)
    frame.editingText:SetText("Editing")
  end
  
  -- Position above the bar (BOTTOMLEFT of text anchored to TOPLEFT of bar)
  frame.editingText:ClearAllPoints()
  frame.editingText:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", 0, 2)
  frame.editingText:Show()
  currentEditingFrame = frame
end

-- Cleanup when options panel closes
local optionsCleanupFrame = CreateFrame("Frame")
optionsCleanupFrame:RegisterEvent("ADDON_LOADED")
optionsCleanupFrame:RegisterEvent("PLAYER_REGEN_DISABLED")  -- Hide when entering combat

local optionsFrameVisible = false

optionsCleanupFrame:SetScript("OnEvent", function(self, event, arg1)
  if event == "ADDON_LOADED" then
    -- Once only: every hook nests one call deeper, and enough of them overflow the stack.
    self:UnregisterEvent("ADDON_LOADED")
    -- Hook into AceConfigDialog to detect panel close
    C_Timer.After(3, function()
      local AceConfigDialog = LibStub and LibStub("AceConfigDialog-3.0", true)
      if AceConfigDialog then
        hooksecurefunc(AceConfigDialog, "Close", function(self, appName)
          if appName == "ArcUI" then
            if livePreviewEnabled then
              StopPreview()
            end
            -- Hide editing indicator
            HideEditingIndicator()
            optionsFrameVisible = false
            -- Restore autoPrimary profiles to actual current power type
            if editingAutoPowerProfile then
              local barType, barNum = GetSelectedBarType()
              if barType == "resource" and barNum then
                local num = tonumber(barNum)
                if num and ns.Resources and ns.Resources.RestoreActiveAutoPower then
                  ns.Resources.RestoreActiveAutoPower(num)
                end
              end
              editingAutoPowerProfile = nil
            end
          end
        end)
        
        -- Also hook Open to track when panel is opened
        hooksecurefunc(AceConfigDialog, "Open", function(self, appName)
          if appName == "ArcUI" then
            optionsFrameVisible = true
          end
        end)
      end
    end)
    
    -- Set up OnUpdate to check for hidden options frame
    self:SetScript("OnUpdate", function(self, elapsed)
      if optionsFrameVisible then
        -- Check if the ArcUI options frame still exists and is visible
        local AceConfigDialog = LibStub and LibStub("AceConfigDialog-3.0", true)
        if AceConfigDialog then
          local frame = AceConfigDialog.OpenFrames and AceConfigDialog.OpenFrames["ArcUI"]
          if not frame or not frame:IsShown() then
            HideEditingIndicator()
            optionsFrameVisible = false
            if editingAutoPowerProfile then
              editingAutoPowerProfile = nil
            end
          end
        end
      end
    end)
  elseif event == "PLAYER_REGEN_DISABLED" then
    -- Hide editing indicator when entering combat
    HideEditingIndicator()
  end
end)

-- ===================================================================
-- SET SELECTED BAR (for external access)
-- ===================================================================
function ns.AppearanceOptions.SetSelectedBar(barType, barNum)
  -- If we were editing a power profile on the previous bar, restore its actual power type
  if editingAutoPowerProfile then
    local prevBarType, prevBarNum = GetSelectedBarType()
    if prevBarType == "resource" and prevBarNum then
      local prevNum = tonumber(prevBarNum)
      if prevNum and ns.Resources and ns.Resources.RestoreActiveAutoPower then
        ns.Resources.RestoreActiveAutoPower(prevNum)
      end
    end
    editingAutoPowerProfile = nil
  end
  selectedAppearanceBar = barType .. "_" .. barNum
  -- Auto-init power profile editing for autoPrimary bars
  SyncEditingAutoPower()
  if ns.devMode then
    print(string.format("|cff00FFFF[ArcUI Debug]|r AppearanceOptions.SetSelectedBar: set to '%s'", 
      selectedAppearanceBar))
  end
end

-- ===================================================================
-- AUTO PRIMARY: Per-Power-Type Color Helpers
-- Used by both the Appearance Options table and TrackingOptions
-- ===================================================================

-- ===================================================================
-- APPEARANCE OPTIONS TABLE
-- ===================================================================
function ns.AppearanceOptions.GetOptionsTable()
  local appearanceOptions = {
    type = "group",
    name = "Appearance",
    order = 4,
    args = {
      -- ============================================================
      -- ITEM SELECTOR
      -- ============================================================
      selectorHeader = {
        type = "header",
        name = "Select Item to Edit",
        order = 1
      },
      selectorTip = {
        type = "description",
        name = "|cff888888Tip: Right-click on any bar or icon in-game to quickly select it here.|r",
        fontSize = "small",
        order = 1.5,
        width = "full"
      },
      barSelector = {
        type = "select",
        name = " ",
        desc = "Choose which item to customize",
        values = GetAllBarsDropdown,
        get = function()
          local bars = GetAllBarsDropdown()
          
          -- Check if current selection is still valid
          if selectedAppearanceBar and bars[selectedAppearanceBar] then
            -- Show editing indicator if not already showing for this bar
            if not currentEditingFrame then
              C_Timer.After(0.1, ShowEditingIndicator)
            end
            -- Auto-init power profile editing for autoPrimary bars (once per bar selection)
            if not editingAutoPowerProfile and IsAutoPrimaryBar() then
              C_Timer.After(0.05, SyncEditingAutoPower)
            end
            return selectedAppearanceBar
          end
          
          -- Debug: selectedAppearanceBar was set but not found in dropdown
          if ns.devMode and selectedAppearanceBar then
            print(string.format("|cffFF6600[ArcUI Debug]|r selectedAppearanceBar '%s' not found in dropdown!", 
              tostring(selectedAppearanceBar)))
            print("|cffFF6600[ArcUI Debug]|r Available bars:")
            for k, v in pairs(bars) do
              print(string.format("  - %s: %s", k, v))
            end
          end
          
          -- Current selection invalid - find first valid bar using SORTED order
          -- (pairs() order is not guaranteed, so we need to sort for consistency)
          selectedAppearanceBar = nil
          editingAutoPowerProfile = nil
          local sortedKeys = {}
          for k, v in pairs(bars) do
            if k ~= "none" then
              table.insert(sortedKeys, k)
            end
          end
          table.sort(sortedKeys)  -- Sort alphabetically for consistent order
          
          if #sortedKeys > 0 then
            selectedAppearanceBar = sortedKeys[1]
            -- Auto-init power profile editing if autoPrimary
            C_Timer.After(0.15, SyncEditingAutoPower)
          end
          
          -- Show editing indicator for newly selected bar
          if selectedAppearanceBar and not currentEditingFrame then
            C_Timer.After(0.1, ShowEditingIndicator)
          end
          
          return selectedAppearanceBar
        end,
        set = function(info, value)
          if value ~= "none" then
            if editingAutoPowerProfile then
              local prevBarType, prevBarNum = GetSelectedBarType()
              if prevBarType == "resource" and prevBarNum then
                local prevNum = tonumber(prevBarNum)
                if prevNum and ns.Resources and ns.Resources.RestoreActiveAutoPower then
                  ns.Resources.RestoreActiveAutoPower(prevNum)
                end
              end
              editingAutoPowerProfile = nil
            end
            selectedAppearanceBar = value
            SyncEditingAutoPower()
            ShowEditingIndicator()
          end
        end,
        order = 2,
        width = 1.4
      },
      presetSpacer = {
        type = "description",
        name = " ",
        order = 2.3,
        width = 0.1,
        hidden = function()
          return not IsCooldownBar()
        end
      },
      presetSelector = {
        type = "select",
        name = "Style",
        desc = "Apply a preset style to this bar. This will reset all appearance settings to the preset defaults.",
        values = function()
          if ns.CooldownBars and ns.CooldownBars.GetPresetNames then
            return ns.CooldownBars.GetPresetNames()
          end
          return { ["arcui"] = "ArcUI", ["simple"] = "Simple" }
        end,
        get = function()
          if not IsCooldownBar() then return "arcui" end
          local barType, spellID = GetSelectedBarType()
          if not barType or not spellID then return "arcui" end
          -- barType is "cd_cooldown" or "cd_charge", extract the cooldown bar type
          local cdBarType = barType:gsub("^cd_", "")
          if ns.CooldownBars and ns.CooldownBars.GetPreset then
            return ns.CooldownBars.GetPreset(spellID, cdBarType) or "arcui"
          end
          return "arcui"
        end,
        set = function(info, value)
          if not IsCooldownBar() then return end
          local barType, spellID = GetSelectedBarType()
          if not barType or not spellID then return end
          -- barType is "cd_cooldown" or "cd_charge", extract the cooldown bar type
          local cdBarType = barType:gsub("^cd_", "")
          if ns.CooldownBars and ns.CooldownBars.ApplyPreset then
            ns.CooldownBars.ApplyPreset(spellID, cdBarType, value)
          end
        end,
        order = 2.5,
        width = 0.6,
        hidden = function()
          return not IsCooldownBar()
        end
      },
      -- Multi-icon mode removed in v2.7.0 - was causing issues
      
      -- ============================================================
      -- AUTO PRIMARY: Profile Note (always visible above Auto Share)
      -- ============================================================
      profileNote = {
        type = "description",
        name = function()
          if editingAutoPowerProfile then
            local keyName = tostring(editingAutoPowerProfile)
            local isPowerKey = type(editingAutoPowerProfile) == "number"
            if isPowerKey then
              -- Power-type mode: show power name
              keyName = GetPowerTypeName(editingAutoPowerProfile)
            else
              -- Spec mode: show spec name
              local specNum = tonumber(tostring(editingAutoPowerProfile):match("spec(%d+)"))
              if specNum then
                local _, specName = GetSpecializationInfo(specNum)
                keyName = specName or keyName
              end
            end
            local contextWord = isPowerKey and "power type" or "spec"
            return "|cff00ff00Editing " .. keyName .. ".|r All settings below apply when this " .. contextWord .. " is active."
          end
          return ""
        end,
        fontSize = "small",
        order = 2.55,
        width = "full",
        hidden = function()
          if not IsAutoPrimaryBar() then return true end
          return not editingAutoPowerProfile
        end
      },
      -- ============================================================
      -- AUTO SHARE: Collapsible section (like Skins)
      -- Controls which appearance categories are shared across specs
      -- vs independent per spec.
      -- ============================================================
      autoShareHeader = {
        type = "toggle",
        name = "Auto Share",
        desc = "Click to expand/collapse",
        dialogControl = "CollapsibleHeader",
        get = function() return not collapsedSections.autoShare end,
        set = function(info, value) collapsedSections.autoShare = not value end,
        order = 2.56,
        width = "full",
        hidden = function()
          return not IsAutoPrimaryBar()
        end
      },
      autoShareDesc = {
        type = "description",
        name = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.tracking and not cfg.tracking.usePerSpecProfiles then
            return "Control which appearance categories are shared across all power types vs customized per power type."
          end
          return "Control which appearance categories are shared across all specs vs customized per spec."
        end,
        fontSize = "small",
        order = 2.561,
        hidden = function()
          return not IsAutoPrimaryBar() or collapsedSections.autoShare
        end
      },
      profileSelector = {
        type = "select",
        name = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.tracking and not cfg.tracking.usePerSpecProfiles then
            return "Power Type Profile"
          end
          return "Spec Profile"
        end,
        desc = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.tracking and not cfg.tracking.usePerSpecProfiles then
            return "Select which power type to edit. Each power type can have its own appearance when that form/power is active.\n\nWhen the panel closes, the bar auto-detects your current power type."
          end
          return "Select which specialization to edit. Each spec can have independent settings for unchecked categories below.\n\nWhen the panel closes, the bar auto-detects your current spec."
        end,
        values = function()
          local vals = {}
          local cfg = GetSelectedConfig()
          if cfg and cfg.tracking and not cfg.tracking.usePerSpecProfiles then
            -- Power-type mode (Druid/multi-power classes)
            local _, playerClass = UnitClass("player")
            local powers = CLASS_PRIMARY_POWERS[playerClass] or {}
            for _, ptId in ipairs(powers) do
              vals[tostring(ptId)] = GetPowerTypeName(ptId)
            end
          else
            -- Per-spec mode
            local numSpecs = GetNumSpecializations and GetNumSpecializations() or 4
            for i = 1, numSpecs do
              local _, specName = GetSpecializationInfo(i)
              vals["spec" .. i] = specName or ("Spec " .. i)
            end
          end
          return vals
        end,
        sorting = function()
          local sorted = {}
          local cfg = GetSelectedConfig()
          if cfg and cfg.tracking and not cfg.tracking.usePerSpecProfiles then
            local _, playerClass = UnitClass("player")
            local powers = CLASS_PRIMARY_POWERS[playerClass] or {}
            for _, ptId in ipairs(powers) do
              sorted[#sorted + 1] = tostring(ptId)
            end
          else
            local numSpecs = GetNumSpecializations and GetNumSpecializations() or 4
            for i = 1, numSpecs do
              sorted[#sorted + 1] = "spec" .. i
            end
          end
          return sorted
        end,
        get = function()
          if editingAutoPowerProfile then
            return tostring(editingAutoPowerProfile)
          end
          local _, barNum = GetSelectedBarType()
          barNum = tonumber(barNum)
          if barNum and ns.Resources and ns.Resources.GetCurrentProfileKey then
            return tostring(ns.Resources.GetCurrentProfileKey(barNum))
          end
          local cfg = GetSelectedConfig()
          if cfg and cfg.tracking and not cfg.tracking.usePerSpecProfiles then
            return tostring(UnitPowerType("player"))
          end
          return "spec" .. (GetSpecialization() or 1)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if not cfg then return end
          local _, barNum = GetSelectedBarType()
          barNum = tonumber(barNum)
          if not barNum then return end
          
          -- Convert string key back to integer for power-type mode
          local profileKey = value
          if cfg.tracking and not cfg.tracking.usePerSpecProfiles then
            profileKey = tonumber(value) or value
          end
          
          editingAutoPowerProfile = profileKey
          if ns.Resources and ns.Resources.SetEditingAutoPower then
            ns.Resources.SetEditingAutoPower(barNum, profileKey)
          end
          if LibStub and LibStub("AceConfigRegistry-3.0", true) then
            LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI")
          end
        end,
        order = 2.562,
        width = 1.2,
        hidden = function()
          return not IsAutoPrimaryBar() or collapsedSections.autoShare
        end
      },
      autoShareBreak = {
        type = "description",
        name = " ",
        order = 2.563,
        width = "full",
        hidden = function()
          return not IsAutoPrimaryBar() or collapsedSections.autoShare
        end
      },
      autoShareLabel = {
        type = "description",
        name = "|cffffd700Shared:|r",
        fontSize = "small",
        order = 2.564,
        width = 0.4,
        hidden = function()
          return not IsAutoPrimaryBar() or collapsedSections.autoShare
        end
      },
      autoShareColors = {
        type = "toggle", name = "Colors",
        desc = function()
          if IsMultiPowerClass() then
            return "When checked, colors are SHARED across all power types.\nWhen unchecked, each power type gets its own colors."
          end
          return "When checked, colors (bar color, thresholds, color curves, spec colors) are SHARED across all specs.\nWhen unchecked, each spec gets its own colors."
        end,
        get = function()
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.tracking then return true end
          local shared = cfg.tracking.autoShareCategories
          if not shared then return true end
          return shared.colors ~= false
        end,
        set = function(_, v)
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.tracking then return end
          if not cfg.tracking.autoShareCategories then
            cfg.tracking.autoShareCategories = {
              colors = true, fill = true, text = true,
              background = true, border = true, tickMarks = true,
            }
          end
          cfg.tracking.autoShareCategories.colors = v and true or false
          local _, barNum = GetSelectedBarType()
          barNum = tonumber(barNum)
          if barNum and ns.Resources then
            if not v and ns.Resources.SeedCategoryIntoProfiles then
              ns.Resources.SeedCategoryIntoProfiles(barNum, "colors")
            elseif ns.Resources.FlushActiveProfileToStorage then
              ns.Resources.FlushActiveProfileToStorage(barNum)
            end
          end
        end,
        order = 2.5650, width = 0.5,
        hidden = function()
          return not IsAutoPrimaryBar() or collapsedSections.autoShare
        end
      },
      autoShareFill = {
        type = "toggle", name = "Fill",
        desc = function()
          if IsMultiPowerClass() then
            return "When checked, fill settings are SHARED across all power types.\nWhen unchecked, each power type gets its own fill settings."
          end
          return "When checked, fill settings (texture, orientation, gradient) are SHARED across all specs.\nWhen unchecked, each spec gets its own fill settings."
        end,
        get = function()
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.tracking then return true end
          local shared = cfg.tracking.autoShareCategories
          if not shared then return true end
          return shared.fill ~= false
        end,
        set = function(_, v)
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.tracking then return end
          if not cfg.tracking.autoShareCategories then
            cfg.tracking.autoShareCategories = {
              colors = true, fill = true, text = true,
              background = true, border = true, tickMarks = true,
            }
          end
          cfg.tracking.autoShareCategories.fill = v and true or false
          local _, barNum = GetSelectedBarType()
          barNum = tonumber(barNum)
          if barNum and ns.Resources then
            if not v and ns.Resources.SeedCategoryIntoProfiles then
              ns.Resources.SeedCategoryIntoProfiles(barNum, "fill")
            elseif ns.Resources.FlushActiveProfileToStorage then
              ns.Resources.FlushActiveProfileToStorage(barNum)
            end
          end
        end,
        order = 2.5651, width = 0.4,
        hidden = function()
          return not IsAutoPrimaryBar() or collapsedSections.autoShare
        end
      },
      autoShareText = {
        type = "toggle", name = "Text",
        desc = function()
          if IsMultiPowerClass() then
            return "When checked, text settings are SHARED across all power types.\nWhen unchecked, each power type gets its own text settings."
          end
          return "When checked, text settings (fonts, sizes, formats, anchors) are SHARED across all specs.\nWhen unchecked, each spec gets its own text settings."
        end,
        get = function()
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.tracking then return true end
          local shared = cfg.tracking.autoShareCategories
          if not shared then return true end
          return shared.text ~= false
        end,
        set = function(_, v)
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.tracking then return end
          if not cfg.tracking.autoShareCategories then
            cfg.tracking.autoShareCategories = {
              colors = true, fill = true, text = true,
              background = true, border = true, tickMarks = true,
            }
          end
          cfg.tracking.autoShareCategories.text = v and true or false
          local _, barNum = GetSelectedBarType()
          barNum = tonumber(barNum)
          if barNum and ns.Resources then
            if not v and ns.Resources.SeedCategoryIntoProfiles then
              ns.Resources.SeedCategoryIntoProfiles(barNum, "text")
            elseif ns.Resources.FlushActiveProfileToStorage then
              ns.Resources.FlushActiveProfileToStorage(barNum)
            end
          end
        end,
        order = 2.5652, width = 0.4,
        hidden = function()
          return not IsAutoPrimaryBar() or collapsedSections.autoShare
        end
      },
      autoShareBG = {
        type = "toggle", name = "Background",
        desc = function()
          if IsMultiPowerClass() then
            return "When checked, background settings are SHARED across all power types.\nWhen unchecked, each power type gets its own background."
          end
          return "When checked, background settings are SHARED across all specs.\nWhen unchecked, each spec gets its own background."
        end,
        get = function()
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.tracking then return true end
          local shared = cfg.tracking.autoShareCategories
          if not shared then return true end
          return shared.background ~= false
        end,
        set = function(_, v)
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.tracking then return end
          if not cfg.tracking.autoShareCategories then
            cfg.tracking.autoShareCategories = {
              colors = true, fill = true, text = true,
              background = true, border = true, tickMarks = true,
            }
          end
          cfg.tracking.autoShareCategories.background = v and true or false
          local _, barNum = GetSelectedBarType()
          barNum = tonumber(barNum)
          if barNum and ns.Resources then
            if not v and ns.Resources.SeedCategoryIntoProfiles then
              ns.Resources.SeedCategoryIntoProfiles(barNum, "background")
            elseif ns.Resources.FlushActiveProfileToStorage then
              ns.Resources.FlushActiveProfileToStorage(barNum)
            end
          end
        end,
        order = 2.5653, width = 0.6,
        hidden = function()
          return not IsAutoPrimaryBar() or collapsedSections.autoShare
        end
      },
      autoShareBorder = {
        type = "toggle", name = "Border",
        desc = function()
          if IsMultiPowerClass() then
            return "When checked, border settings are SHARED across all power types.\nWhen unchecked, each power type gets its own border."
          end
          return "When checked, border settings are SHARED across all specs.\nWhen unchecked, each spec gets its own border."
        end,
        get = function()
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.tracking then return true end
          local shared = cfg.tracking.autoShareCategories
          if not shared then return true end
          return shared.border ~= false
        end,
        set = function(_, v)
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.tracking then return end
          if not cfg.tracking.autoShareCategories then
            cfg.tracking.autoShareCategories = {
              colors = true, fill = true, text = true,
              background = true, border = true, tickMarks = true,
            }
          end
          cfg.tracking.autoShareCategories.border = v and true or false
          local _, barNum = GetSelectedBarType()
          barNum = tonumber(barNum)
          if barNum and ns.Resources then
            if not v and ns.Resources.SeedCategoryIntoProfiles then
              ns.Resources.SeedCategoryIntoProfiles(barNum, "border")
            elseif ns.Resources.FlushActiveProfileToStorage then
              ns.Resources.FlushActiveProfileToStorage(barNum)
            end
          end
        end,
        order = 2.5654, width = 0.5,
        hidden = function()
          return not IsAutoPrimaryBar() or collapsedSections.autoShare
        end
      },
      autoShareTicks = {
        type = "toggle", name = "Tick Marks",
        desc = function()
          if IsMultiPowerClass() then
            return "When checked, tick marks are SHARED across all power types.\nWhen unchecked, each power type gets its own tick mark configuration."
          end
          return "When checked, tick marks and ability cost markers are SHARED across all specs.\nWhen unchecked, each spec gets its own tick mark configuration."
        end,
        get = function()
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.tracking then return true end
          local shared = cfg.tracking.autoShareCategories
          if not shared then return true end
          return shared.tickMarks ~= false
        end,
        set = function(_, v)
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.tracking then return end
          if not cfg.tracking.autoShareCategories then
            cfg.tracking.autoShareCategories = {
              colors = true, fill = true, text = true,
              background = true, border = true, tickMarks = true,
            }
          end
          cfg.tracking.autoShareCategories.tickMarks = v and true or false
          local _, barNum = GetSelectedBarType()
          barNum = tonumber(barNum)
          if barNum and ns.Resources then
            if not v and ns.Resources.SeedCategoryIntoProfiles then
              ns.Resources.SeedCategoryIntoProfiles(barNum, "tickMarks")
            elseif ns.Resources.FlushActiveProfileToStorage then
              ns.Resources.FlushActiveProfileToStorage(barNum)
            end
          end
        end,
        order = 2.5655, width = 0.55,
        hidden = function()
          return not IsAutoPrimaryBar() or collapsedSections.autoShare
        end
      },
      autoShareNote = {
        type = "description",
        name = function()
          if IsMultiPowerClass() then
            return "|cff888888Checked = shared across all power types. Unchecked = independent per power type.|r"
          end
          return "|cff888888Checked = shared across all specs. Unchecked = independent per spec.|r"
        end,
        fontSize = "small",
        order = 2.566,
        width = "full",
        hidden = function()
          return not IsAutoPrimaryBar() or collapsedSections.autoShare
        end
      },
      profileResetCurrent = {
        type = "execute",
        name = "Reset to Base",
        desc = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.tracking and not cfg.tracking.usePerSpecProfiles then
            return "Reset this power type's profile back to the base settings."
          end
          return "Reset this spec's profile back to the base settings."
        end,
        confirm = true,
        confirmText = "Reset this profile's visual settings to match the base?",
        func = function()
          if not editingAutoPowerProfile then return end
          local _, barNum = GetSelectedBarType()
          barNum = tonumber(barNum)
          if not barNum then return end
          
          if ns.Resources and ns.Resources.ResetAutoPowerProfile then
            ns.Resources.ResetAutoPowerProfile(barNum, editingAutoPowerProfile)
          end
          RefreshBar()
          if LibStub and LibStub("AceConfigRegistry-3.0", true) then
            LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI")
          end
        end,
        order = 2.567,
        width = 0.8,
        hidden = function()
          if not IsAutoPrimaryBar() or collapsedSections.autoShare then return true end
          return not editingAutoPowerProfile
        end
      },
      profileClearAll = {
        type = "execute",
        name = "Clear All Profiles",
        desc = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.tracking and not cfg.tracking.usePerSpecProfiles then
            return "Remove all profiles. The bar will use the same settings regardless of power type."
          end
          return "Remove all profiles. The bar will use the same settings regardless of spec."
        end,
        confirm = true,
        confirmText = "Remove all profiles? The bar will use a single set of settings.",
        func = function()
          local _, barNum = GetSelectedBarType()
          barNum = tonumber(barNum)
          if not barNum then return end
          editingAutoPowerProfile = nil
          if ns.Resources and ns.Resources.ClearAutoPowerProfiles then
            ns.Resources.ClearAutoPowerProfiles(barNum)
          end
          RefreshBar()
          if LibStub and LibStub("AceConfigRegistry-3.0", true) then
            LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI")
          end
        end,
        order = 2.568,
        width = 0.8,
        hidden = function()
          if not IsAutoPrimaryBar() or collapsedSections.autoShare then return true end
          local cfg = GetSelectedConfig()
          return not cfg or not cfg.autoPowerProfiles
        end
      },
      
      noBarWarning = {
        type = "description",
        name = "|cffff6b6bNo items configured. Go to Bars Setup or Icon Setup tab to add items.|r",
        fontSize = "medium",
        order = 3,
        hidden = function()
          if IsIconMode() then return true end
          local bars = GetAllBarsDropdown()
          return bars["none"] == nil
        end
      },
      resourceComingSoon = {
        type = "description",
        name = "\n|cff888888CD Resource bars are coming soon!|r\n\n|cffaaaaaa Appearance customization for resource bars is not yet available. The bar will display but cannot be customized at this time.|r\n",
        fontSize = "medium",
        order = 3.1,
        hidden = function()
          return not IsCooldownResourceBar()
        end
      },
      livePreviewLabel = {
        type = "description",
        name = "Preview:",
        order = 2.15,
        width = 0.4,
        hidden = function()
          if IsIconMode() then return true end
          return GetSelectedConfig() == nil
        end
      },
      livePreview = {
        type = "toggle",
        name = "Animate",
        desc = "Show animated fill preview cycling 0 to max",
        get = function()
          return livePreviewEnabled and not livePreviewStatic
        end,
        set = function(info, value)
          if value then
            StartPreview()
          else
            StopPreview()
          end
        end,
        order = 2.16,
        width = 0.5,
        hidden = function()
          if IsIconMode() then return true end
          return GetSelectedConfig() == nil
        end
      },
      staticPreview = {
        type = "toggle",
        name = "Static",
        desc = "Preview at a fixed value",
        get = function()
          return livePreviewEnabled and livePreviewStatic
        end,
        set = function(info, value)
          if value then
            StartStaticPreview(staticPreviewValue)
          else
            StopPreview()
          end
        end,
        order = 2.17,
        width = 0.5,
        hidden = function()
          if IsIconMode() then return true end
          return GetSelectedConfig() == nil
        end
      },
      staticPreviewValue = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "Value",
        desc = "Preview value (press Enter to apply)",
        get = function()
          return tostring(staticPreviewValue)
        end,
        set = function(info, value)
          local num = tonumber(value)
          if not num then return end
          
          -- Clamp to actual bar max
          local barType, barNum = GetSelectedBarType()
          local actualMax = 10
          if barType and barNum then
            local cfg
            if barType == "buff" then
              cfg = ns.API.GetBarConfig(barNum)
              -- For duration bars, use maxDuration; otherwise maxStacks
              if cfg and cfg.tracking.useDurationBar then
                actualMax = cfg.tracking.maxDuration or 30
              else
                actualMax = cfg and cfg.tracking.maxStacks or 10
              end
            else
              cfg = ns.API.GetResourceBarConfig(barNum)
              actualMax = cfg and cfg.tracking.maxValue or 100
            end
            num = math.max(0, math.min(actualMax, math.floor(num)))
          end
          staticPreviewValue = num
          if livePreviewEnabled and livePreviewStatic then
            -- Also update previewStacks decimal in Display module
            local pct = num / math.max(1, actualMax)
            if ns.Display and ns.Display.SetPreviewStacks then
              ns.Display.SetPreviewStacks(pct)
            end
            ApplyPreviewValue(num)
          end
        end,
        order = 2.18,
        width = 0.35,
        hidden = function()
          if IsIconMode() then return true end
          return not (livePreviewEnabled and livePreviewStatic)
        end
      },
      
      -- ============================================================
      -- ICON DISPLAY (collapsible sub-section)
      -- ============================================================
      iconDisplayHeader = {
        type = "toggle",
        name = "Icon Display",
        desc = "Click to expand/collapse",
        dialogControl = "CollapsibleHeader",
        get = function() return not collapsedSections.iconDisplay end,
        set = function(info, value) collapsedSections.iconDisplay = not value end,
        order = 9,
        width = "full",
        hidden = function() return GetSelectedConfig() == nil or IsBarMode() end
      },
      iconSize = {
        type = "range",
        name = "Size",
        desc = "Size of the icon frame",
        min = 8, max = 200, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconSize or 48
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconSize = value
            RefreshBar()
          end
        end,
        order = 9.11,
        width = 0.6,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay
        end
      },
      iconShowTexture = {
        type = "toggle",
        name = "Show Icon",
        desc = "Show the icon texture (disable to show only text)",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and (cfg.display.iconShowTexture ~= false)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconShowTexture = value
            RefreshBar()
          end
        end,
        order = 9.12,
        width = 0.8,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay
        end
      },
      iconShowBorder = {
        type = "toggle",
        name = "Show Border",
        desc = "Show border around icon",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconShowBorder
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconShowBorder = value
            RefreshBar()
          end
        end,
        order = 9.13,
        width = 1.0,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay
        end
      },
      iconBorderColor = {
        type = "color",
        name = "Color",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.iconBorderColor then
            local c = cfg.display.iconBorderColor
            return c.r, c.g, c.b, c.a or 1
          end
          return 0, 0, 0, 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconBorderColor = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 9.14,
        width = 0.45,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay or not cfg.display.iconShowBorder
        end
      },
      
      -- Stacks Text subsection
      iconStacksLabel = {
        type = "description",
        name = "\n|cffffd700Stacks Text|r",
        fontSize = "medium",
        order = 9.2,
        width = "full",
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay
        end
      },
      iconShowStacks = {
        type = "toggle",
        name = "Show Stacks",
        desc = "Show stack count on icon",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconShowStacks
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconShowStacks = value
            RefreshBar()
          end
        end,
        order = 9.21,
        width = 1.0,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay
        end
      },
      iconStackAnchor = {
        type = "select",
        name = "Position",
        desc = "Where to show stack count (FREE allows drag positioning)",
        values = {
          ["TOPRIGHT"] = "Top Right (Inner)",
          ["TOPLEFT"] = "Top Left (Inner)",
          ["BOTTOMRIGHT"] = "Bottom Right (Inner)",
          ["BOTTOMLEFT"] = "Bottom Left (Inner)",
          ["TOPRIGHT_OUTER"] = "Top Right (Outer)",
          ["TOPLEFT_OUTER"] = "Top Left (Outer)",
          ["BOTTOMRIGHT_OUTER"] = "Bottom Right (Outer)",
          ["BOTTOMLEFT_OUTER"] = "Bottom Left (Outer)",
          ["CENTER"] = "Center",
          ["FREE"] = "Free (Drag)"
        },
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconStackAnchor or "TOPRIGHT"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconStackAnchor = value
            RefreshBar()
          end
        end,
        order = 9.22,
        width = 1.5,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay or not cfg.display.iconShowStacks
        end
      },
      iconStackLocked = {
        type = "toggle",
        name = "Lock",
        desc = "Lock stack text position (prevents accidental dragging)",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconStackLocked
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconStackLocked = value
            RefreshBar()
          end
        end,
        order = 9.221,
        width = 0.4,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay or not cfg.display.iconShowStacks
        end
      },
      iconStackFont = {
        type = "select",
        dialogControl = "LSM30_Font",
        name = "Font",
        values = GetFonts,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconStackFont or "2002 Bold"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconStackFont = value
            RefreshBar()
          end
        end,
        order = 9.225,
        width = 0.8,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay or not cfg.display.iconShowStacks
        end
      },
      iconStackFontSize = {
        type = "range",
        name = "Font Size",
        min = 4, max = 64, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconStackFontSize or 16
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconStackFontSize = value
            RefreshBar()
          end
        end,
        order = 9.23,
        width = 0.9,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay or not cfg.display.iconShowStacks
        end
      },
      iconStackColor = {
        type = "color",
        name = "Color",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.iconStackColor then
            local c = cfg.display.iconStackColor
            return c.r, c.g, c.b, c.a or 1
          end
          return 1, 1, 1, 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconStackColor = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 9.24,
        width = 0.45,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay or not cfg.display.iconShowStacks
        end
      },
      iconStackOutline = {
        type = "select",
        name = "Outline",
        values = { NONE = "None", OUTLINE = "Thin", THICKOUTLINE = "Thick" },
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconStackOutline or "THICKOUTLINE"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconStackOutline = value
            RefreshBar()
          end
        end,
        order = 9.241,
        width = 0.6,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay or not cfg.display.iconShowStacks
        end
      },
      iconStackShadow = {
        type = "toggle",
        name = "Shadow",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconStackShadow
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconStackShadow = value
            RefreshBar()
          end
        end,
        order = 9.242,
        width = 0.8,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay or not cfg.display.iconShowStacks
        end
      },
      -- Icon stack strata
      iconStackStrata = {
        type = "select",
        name = "Strata",
        desc = "Frame strata for stacks text. Higher strata appears above lower strata.",
        values = {
          ["BACKGROUND"] = "BACKGROUND",
          ["LOW"] = "LOW",
          ["MEDIUM"] = "MEDIUM",
          ["HIGH"] = "HIGH",
          ["DIALOG"] = "DIALOG",
          ["TOOLTIP"] = "TOOLTIP",
        },
        sorting = {"BACKGROUND", "LOW", "MEDIUM", "HIGH", "DIALOG", "TOOLTIP"},
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconStackStrata or cfg.display.barFrameStrata or "MEDIUM"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconStackStrata = value
            RefreshBar()
          end
        end,
        order = 9.243,
        width = 0.9,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay or not cfg.display.iconShowStacks
        end
      },
      -- Icon stack level
      iconStackLevel = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "Level",
        desc = "Frame level (1-500). Higher level appears above lower level within same strata.",
        get = function()
          local cfg = GetSelectedConfig()
          local iconLevel = cfg and cfg.display.barFrameLevel or 10
          return tostring(cfg and cfg.display.iconStackLevel or (iconLevel + 20))
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            local num = tonumber(value)
            if num and num >= 1 and num <= 500 then
              cfg.display.iconStackLevel = num
              RefreshBar()
            end
          end
        end,
        order = 9.244,
        width = 0.4,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay or not cfg.display.iconShowStacks
        end
      },

      -- ============================================================
      -- MULTI-STACK LAYOUT (direction, spacing, free mode)
      -- ============================================================
      multiStackLayoutHeader = {
        type = "toggle",
        name = "Multi-Stack Layout",
        desc = "Click to expand/collapse layout options for multi-stack icons",
        dialogControl = "CollapsibleHeader",
        get = function() return not collapsedSections.multiStackLayout end,
        set = function(info, value) collapsedSections.multiStackLayout = not value end,
        order = 9.245,
        width = "full",
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay
        end
      },

      iconMultiDirection = {
        type = "select",
        name = "Direction",
        desc = "Which direction subsequent stack icons are laid out from the first",
        values = {
          ["RIGHT"] = "Right",
          ["LEFT"]  = "Left",
          ["UP"]    = "Up",
          ["DOWN"]  = "Down",
        },
        sorting = { "RIGHT", "LEFT", "UP", "DOWN" },
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconMultiDirection or "RIGHT"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconMultiDirection = value
            RefreshBar()
          end
        end,
        order = 9.2451,
        width = 0.8,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay or collapsedSections.multiStackLayout
        end
      },

      iconMultiSpacing = {
        type = "range",
        name = "Spacing",
        desc = "Gap in pixels between each stack icon",
        min = -50, max = 200, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconMultiSpacing or 4
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconMultiSpacing = value
            RefreshBar()
          end
        end,
        order = 9.2452,
        width = 1.0,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay or collapsedSections.multiStackLayout
        end
      },

      iconMultiFreeMode = {
        type = "toggle",
        name = "Free Position Mode",
        desc = "Allow each stack icon to be dragged to an independent screen position. When enabled, Direction and Spacing have no effect.",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconMultiFreeMode or false
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconMultiFreeMode = value
            RefreshBar()
          end
        end,
        order = 9.2453,
        width = 1.4,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay or collapsedSections.multiStackLayout
        end
      },

      iconMultiShowDurationOn = {
        type = "select",
        name = "Show Duration On",
        desc = "Which stack icon(s) show the duration timer text",
        values = {
          [0]  = "None",
          [1]  = "First Only",
          [-1] = "Last Only",
          [2]  = "First 2",
          [3]  = "First 3",
          [4]  = "First 4",
          [5]  = "First 5",
        },
        sorting = { 0, 1, -1, 2, 3, 4, 5 },
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconMultiShowDurationOn or 1
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconMultiShowDurationOn = value
            RefreshBar()
          end
        end,
        order = 9.2454,
        width = 1.0,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay or collapsedSections.multiStackLayout
        end
      },

      -- ============================================================
      -- CUSTOM ICON OPTIONS (for customAura and customCooldown only)
      -- ============================================================
      customIconLabel = {
        type = "description",
        name = "\n|cffffd700Custom Icon Options|r",
        fontSize = "medium",
        order = 9.25,
        width = "full",
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay or not IsCustomTracking()
        end
      },
      
      -- Icon Zoom (crop edges)
      iconZoom = {
        type = "range",
        name = "Icon Zoom",
        desc = "Crop icon edges (0 = none, 0.5 = max zoom)",
        min = 0, max = 0.75, step = 0.01,
        isPercent = true,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconZoom or 0
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconZoom = value
            RefreshBar()
          end
        end,
        order = 9.251,
        width = 1.0,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay or not IsCustomTracking()
        end
      },
      
      -- Desaturate options (different for auras vs cooldowns)
      iconDesaturateWhenInactive = {
        type = "toggle",
        name = "Gray When Inactive",
        desc = "Desaturate (gray out) the icon when the aura is not active",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconDesaturateWhenInactive
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconDesaturateWhenInactive = value
            RefreshBar()
          end
        end,
        order = 9.252,
        width = 1.4,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay or not IsCustomAura()
        end
      },
      
      -- Cooldown Swipe section (only for customCooldown)
      cooldownSwipeLabel = {
        type = "description",
        name = "\n|cffffd700Cooldown Swipe|r",
        fontSize = "medium",
        order = 9.26,
        width = "full",
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay or not IsCustomCooldown()
        end
      },
      iconShowCooldownSwipe = {
        type = "toggle",
        name = "Show Swipe",
        desc = "Show the animated cooldown swipe overlay",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and (cfg.display.iconShowCooldownSwipe ~= false)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconShowCooldownSwipe = value
            RefreshBar()
          end
        end,
        order = 9.261,
        width = 0.9,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay or not IsCustomCooldown()
        end
      },
      iconCooldownReverse = {
        type = "toggle",
        name = "Reverse",
        desc = "Reverse the swipe direction (fills instead of empties)",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconCooldownReverse
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconCooldownReverse = value
            RefreshBar()
          end
        end,
        order = 9.262,
        width = 0.7,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay or not IsCustomCooldown() or not cfg.display.iconShowCooldownSwipe
        end
      },
      iconCooldownDrawEdge = {
        type = "toggle",
        name = "Edge Glow",
        desc = "Show a glowing edge at the swipe position",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and (cfg.display.iconCooldownDrawEdge ~= false)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconCooldownDrawEdge = value
            RefreshBar()
          end
        end,
        order = 9.263,
        width = 0.8,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay or not IsCustomCooldown() or not cfg.display.iconShowCooldownSwipe
        end
      },
      iconCooldownDrawBling = {
        type = "toggle",
        name = "Bling",
        desc = "Show a bling effect when cooldown completes",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and (cfg.display.iconCooldownDrawBling ~= false)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconCooldownDrawBling = value
            RefreshBar()
          end
        end,
        order = 9.264,
        width = 0.5,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay or not IsCustomCooldown() or not cfg.display.iconShowCooldownSwipe
        end
      },
      iconDesaturateOnCooldown = {
        type = "toggle",
        name = "Gray on Cooldown",
        desc = "Desaturate (gray out) the icon while on cooldown",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and (cfg.display.iconDesaturateOnCooldown ~= false)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconDesaturateOnCooldown = value
            RefreshBar()
          end
        end,
        order = 9.265,
        width = 1.3,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDisplay or not IsCustomCooldown()
        end
      },
      
      -- ============================================================
      -- ICON DURATION TEXT (collapsible sub-section)
      -- ============================================================
      iconDurationHeader = {
        type = "toggle",
        name = "Duration Text",
        desc = "Click to expand/collapse",
        dialogControl = "CollapsibleHeader",
        get = function() return not collapsedSections.iconDuration end,
        set = function(info, value) collapsedSections.iconDuration = not value end,
        order = 9.3,
        width = "full",
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon"
        end
      },
      iconShowDuration = {
        type = "toggle",
        name = "Show Duration",
        desc = "Show remaining duration",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconShowDuration
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconShowDuration = value
            RefreshBar()
          end
        end,
        order = 9.31,
        width = 1.1,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDuration
        end
      },
      iconDurationFont = {
        type = "select",
        dialogControl = "LSM30_Font",
        name = "Font",
        values = GetFonts,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconDurationFont or "2002 Bold"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconDurationFont = value
            RefreshBar()
          end
        end,
        order = 9.315,
        width = 0.8,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDuration or not cfg.display.iconShowDuration
        end
      },
      iconDurationFontSize = {
        type = "range",
        name = "Font Size",
        min = 4, max = 64, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconDurationFontSize or 14
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconDurationFontSize = value
            RefreshBar()
          end
        end,
        order = 9.32,
        width = 0.9,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDuration or not cfg.display.iconShowDuration
        end
      },
      iconDurationDecimals = {
        type = "select",
        name = "Decimals",
        desc = "Round duration to X decimal places",
        values = {
          [0] = "0",
          [1] = "1",
          [2] = "2",
          [3] = "3"
        },
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.durationDecimals or 1
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationDecimals = value
            RefreshBar()
          end
        end,
        order = 9.325,
        width = 0.65,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDuration or not cfg.display.iconShowDuration
        end
      },
      iconDurationColor = {
        type = "color",
        name = "Color",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.iconDurationColor then
            local c = cfg.display.iconDurationColor
            return c.r, c.g, c.b, c.a or 1
          end
          return 1, 1, 1, 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconDurationColor = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 9.33,
        width = 0.45,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDuration or not cfg.display.iconShowDuration
        end
      },
      iconDurationOutline = {
        type = "select",
        name = "Outline",
        values = { NONE = "None", OUTLINE = "Thin", THICKOUTLINE = "Thick" },
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconDurationOutline or "THICKOUTLINE"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconDurationOutline = value
            RefreshBar()
          end
        end,
        order = 9.34,
        width = 0.6,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDuration or not cfg.display.iconShowDuration
        end
      },
      iconDurationShadow = {
        type = "toggle",
        name = "Shadow",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconDurationShadow
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconDurationShadow = value
            RefreshBar()
          end
        end,
        order = 9.35,
        width = 0.6,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.displayType ~= "icon" or collapsedSections.iconDuration or not cfg.display.iconShowDuration
        end
      },
      
      -- ============================================================
      -- BAR SIZE (collapsible)
      -- ============================================================
      sizeHeader = {
        type = "toggle",
        name = "Bar Size",
        desc = "Click to expand/collapse",
        dialogControl = "CollapsibleHeader",
        get = function() return not collapsedSections.barSize end,
        set = function(info, value) collapsedSections.barSize = not value end,
        order = 10,
        width = "full",
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() end
      },
      barScale = {
        type = "range",
        name = "Bar Scale",
        min = 0.25, max = 4, step = 0.05,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.barScale or 1.0
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.barScale = value
            RefreshBar()
          end
        end,
        order = 11,
        width = 1.0,
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() or collapsedSections.barSize end
      },
      fineTuningBarSize = {
        type = "toggle",
        name = "Fine Tuning",
        desc = "Switch to direct input boxes for pixel-precise bar width and height values.",
        order = 11.5,
        width = 1.0,
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() or collapsedSections.barSize end,
        get = function()
          return ns._fineTuningBarSize
        end,
        set = function(_, val)
          ns._fineTuningBarSize = val
          LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI")
        end,
      },
      barWidth = {
        type = "range",
        name = function()
          if IsChargeBar() then
            return "Slots Width"
          end
          return "Bar Width"
        end,
        desc = function()
          if IsChargeBar() then
            return "Width of the recharge fill textures (independent of frame width)"
          end
          return "Width of the bar"
        end,
        min = 10, max = 800, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.width or 100
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.width = value
            RefreshBar()
          end
        end,
        order = 12,
        width = 1.0,
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() or collapsedSections.barSize or ns._fineTuningBarSize end
      },
      barWidthInput = {
        type = "input",
        name = function()
          if IsChargeBar() then
            return "Slots Width"
          end
          return "Bar Width (px)"
        end,
        desc = "Type exact screen pixel width. Converted to UI units automatically for your resolution/scale.",
        order = 12,
        width = 0.4,
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() or collapsedSections.barSize or not ns._fineTuningBarSize end,
        get = function()
          local cfg = GetSelectedConfig()
          local w = cfg and cfg.display.width or 100
          local scale = cfg and cfg.display.barScale or 1.0
          local _, h = GetPhysicalScreenSize()
          local s = UIParent:GetScale()
          local pmult = (h and h > 0 and s and s > 0) and (768 / h) / s or 1
          return tostring(math.floor(w * scale / pmult + 0.5))
        end,
        set = function(_, val)
          local cfg = GetSelectedConfig()
          local px = tonumber(val)
          if cfg and px then
            local scale = cfg.display.barScale or 1.0
            local _, h = GetPhysicalScreenSize()
            local s = UIParent:GetScale()
            local pmult = (h and h > 0 and s and s > 0) and (768 / h) / s or 1
            cfg.display.width = (px * pmult) / scale
            RefreshBar()
          end
        end,
      },
      barHeight = {
        type = "range",
        name = "Bar Height",
        min = 1, max = 400, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.height or 20
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.height = value
            RefreshBar()
          end
        end,
        order = 13,
        width = 1.0,
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() or IsChargeBar() or collapsedSections.barSize or ns._fineTuningBarSize end
      },
      barHeightInput = {
        type = "input",
        name = "Bar Height (px)",
        desc = "Type exact screen pixel height. Converted to UI units automatically for your resolution/scale.",
        order = 13,
        width = 0.4,
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() or IsChargeBar() or collapsedSections.barSize or not ns._fineTuningBarSize end,
        get = function()
          local cfg = GetSelectedConfig()
          local h2 = cfg and cfg.display.height or 20
          local scale = cfg and cfg.display.barScale or 1.0
          local _, h = GetPhysicalScreenSize()
          local s = UIParent:GetScale()
          local pmult = (h and h > 0 and s and s > 0) and (768 / h) / s or 1
          return tostring(math.floor(h2 * scale / pmult + 0.5))
        end,
        set = function(_, val)
          local cfg = GetSelectedConfig()
          local px = tonumber(val)
          if cfg and px then
            local scale = cfg.display.barScale or 1.0
            local _, h = GetPhysicalScreenSize()
            local s = UIParent:GetScale()
            local pmult = (h and h > 0 and s and s > 0) and (768 / h) / s or 1
            cfg.display.height = (px * pmult) / scale
            RefreshBar()
          end
        end,
      },
      barOpacity = {
        type = "range",
        name = "Bar Opacity",
        min = 0, max = 1, step = 0.05,
        isPercent = true,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.opacity or 1.0
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.opacity = value
            RefreshBar()
          end
        end,
        order = 14,
        width = 1.0,
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() or collapsedSections.barSize end
      },
      
      -- Charge bar specific: Slot Height
      slotHeight = {
        type = "range",
        name = "Slot Height",
        desc = "Height of individual charge slots (charge bars only)",
        min = 4, max = 40, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.slotHeight or 14
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.slotHeight = value
            RefreshBar()
          end
        end,
        order = 15,
        width = 1.0,
        hidden = function() return GetSelectedConfig() == nil or not IsChargeBar() or collapsedSections.barSize end
      },
      
      -- Charge bar specific: Slot Spacing
      slotSpacing = {
        type = "range",
        name = "Slot Spacing",
        desc = "Gap between charge slots. Use negative values (e.g. -1) to overlap slots and create thin divider lines instead of gaps.",
        min = -5, max = 20, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.slotSpacing or 3
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.slotSpacing = value
            RefreshBar()
          end
        end,
        order = 15.1,
        width = 1.1,
        hidden = function() return GetSelectedConfig() == nil or not IsChargeBar() or collapsedSections.barSize end
      },
      
      -- Charge bar specific: Slot X Offset (position slots within frame)
      slotOffsetX = {
        type = "range",
        name = "Slot X Offset",
        desc = "Horizontal offset for slot positioning (charge bars only)",
        min = -100, max = 100, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.slotOffsetX or 0
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.slotOffsetX = value
            RefreshBar()
          end
        end,
        order = 15.2,
        width = 1.1,
        hidden = function() return GetSelectedConfig() == nil or not IsChargeBar() or collapsedSections.barSize end
      },
      
      -- Charge bar specific: Slot Y Offset (position slots within frame)
      slotOffsetY = {
        type = "range",
        name = "Slot Y Offset",
        desc = "Vertical offset for slot positioning (positive = up, negative = down)",
        min = -50, max = 50, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.slotOffsetY or 0
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.slotOffsetY = value
            RefreshBar()
          end
        end,
        order = 15.3,
        width = 1.1,
        hidden = function() return GetSelectedConfig() == nil or not IsChargeBar() or collapsedSections.barSize end
      },
      
      -- ============================================================
      -- FILL
      -- ============================================================
      fillHeader = {
        type = "toggle",
        name = "Fill",
        desc = "Click to expand/collapse",
        dialogControl = "CollapsibleHeader",
        get = function() return not collapsedSections.fill end,
        set = function(info, value) collapsedSections.fill = not value end,
        order = 20,
        width = "full",
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() end
      },
      barOrientation = {
        type = "select",
        name = "Orientation",
        desc = "Bar orientation: Horizontal or Vertical",
        values = GetBarOrientations,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.barOrientation or "horizontal"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.barOrientation = value
            RefreshBar()
          end
        end,
        order = 21,
        width = 0.85,
        hidden = function()
          if GetSelectedConfig() == nil or IsIconMode() or collapsedSections.fill then return true end
          -- Hide for fragmented/icons (they have their own layout/fill controls)
          if IsFragmentedOrIconsMode() then return true end
          return false
        end
      },
      
      rotateTexture = {
        type = "toggle",
        name = "Rotate Texture",
        desc = "Rotate the bar texture 90 degrees. Automatically enabled for vertical bars but can be toggled for any orientation.",
        get = function()
          local cfg = GetSelectedConfig()
          if not cfg then return false end
          return cfg.display.rotateTexture or false
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.rotateTexture = value
            RefreshBar()
          end
        end,
        order = 21.05,
        width = 0.75,
        hidden = function()
          return GetSelectedConfig() == nil or IsIconMode() or collapsedSections.fill
        end
      },
      
      -- Fragmented Layout Direction (how segments are arranged)
      fragmentedLayoutDirection = {
        type = "select",
        name = "Segment Layout",
        desc = "How segments are arranged: Horizontal (left-to-right) or Vertical (bottom-to-top)",
        values = {
          ["horizontal"] = "Horizontal",
          ["vertical"] = "Vertical",
        },
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.fragmentedLayoutDirection or "horizontal"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.fragmentedLayoutDirection = value
            RefreshBar()
          end
        end,
        order = 21.1,
        width = 1.0,
        hidden = function()
          if GetSelectedConfig() == nil or IsIconMode() or collapsedSections.fill then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "fragmented"
        end
      },
      
      -- Fragmented Fill Orientation (how each segment's StatusBar fills)
      fragmentedFillOrientation = {
        type = "select",
        name = "Segment Fill",
        desc = "How each segment fills: Horizontal (left-to-right) or Vertical (bottom-to-top)",
        values = {
          ["horizontal"] = "Horizontal",
          ["vertical"] = "Vertical",
        },
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.fragmentedFillOrientation or "horizontal"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.fragmentedFillOrientation = value
            RefreshBar()
          end
        end,
        order = 21.2,
        width = 0.9,
        hidden = function()
          if GetSelectedConfig() == nil or IsIconMode() or collapsedSections.fill then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "fragmented"
        end
      },
      
      -- Fragmented Spacing (gap between segments - Fill section)
      fragmentedSpacing = {
        type = "range",
        name = "Segment Gap",
        desc = "Space between each segment (pixels). Negative values overlap segments.",
        min = -10, max = 50, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.fragmentedSpacing or 2
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.fragmentedSpacing = value
            RefreshBar()
          end
        end,
        order = 21.3,
        width = 1.0,
        hidden = function()
          if GetSelectedConfig() == nil or IsIconMode() or collapsedSections.fill then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "fragmented"
        end
      },
      
      -- Segmented Spacing (gap between segments - Fill section)
      segmentedSpacing = {
        type = "range",
        name = "Segment Gap",
        desc = "Space between each segment (pixels)",
        min = -20, max = 20, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.segmentedSpacing or 1
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.segmentedSpacing = value
            RefreshBar()
          end
        end,
        order = 21.35,
        width = 1.1,
        hidden = function()
          if GetSelectedConfig() == nil or IsIconMode() or collapsedSections.fill then return true end
          local cfg = GetSelectedConfig()
          return not cfg or (cfg.display.thresholdMode ~= "perStack" and cfg.display.thresholdMode ~= "granular")
        end
      },
      barFillModeMirrorNote = {
        type = "description", fontSize = "small",
        name = "|cffff8800This bar uses CDM Timer Mirror: it repeats the Cooldown Manager's own timer. Fill Mode, Reverse Fill and Smooth Fill all work. Conditional Color still can't apply to a mirrored timer.|r",
        order = 21.45, width = "full",
        hidden = function()
          if GetSelectedConfig() == nil or IsIconMode() or collapsedSections.fill then return true end
          if not IsDurationBar() then return true end
          return not IsMirrorBar()
        end
      },
      barFillMode = {
        type = "select",
        name = "Fill Mode",
        -- Mirror bars support this now. The mirrored value is always REMAINING, so
        -- fill is painted as the gap the drain leaves rather than inverted (which
        -- would need arithmetic on a secret). See ApplyMirrorFillLayer in Display.
        desc = "Drain: bar shrinks as time passes. Fill: bar grows as time passes.\n\nWorks on CDM Timer Mirror bars too; pair it with Reverse Fill to pick which end it grows from.",
        values = GetFillModes,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.durationBarFillMode or "drain"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationBarFillMode = value
            RefreshBar()
          end
        end,
        order = 21.5,
        width = 0.75,
        hidden = function()
          if GetSelectedConfig() == nil or IsIconMode() or collapsedSections.fill then return true end
          if not IsDurationBar() then return true end  -- Only show for duration bars
          return false
        end
      },
      barMirrorStaticTexture = {
        type = "toggle",
        name = "Keep Texture Still",
        -- OPT-IN (default off): changes how an existing bar looks, so nobody
        -- gets a surprise restyle. Only meaningful for a MIRROR bar in FILL
        -- mode, which is the one combination that stretches art.
        desc = "Fill mode on a CDM Timer Mirror bar normally stretches the bar texture across the"
            .. " growing area, which distorts patterned textures like Diagonal, Rocks or Outline.\n\n"
            .. "With this on, the texture stays still at full size and the colour flows through it"
            .. " instead, the way bars behaved before 12.1. The unfilled part stays clear.",
        get = function()
          local cfg = GetSelectedConfig()
          return (cfg and cfg.display.mirrorStaticTexture) and true or false
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.mirrorStaticTexture = value or nil
            RefreshBar()
          end
        end,
        order = 21.6,
        width = 1.2,
        hidden = function()
          if GetSelectedConfig() == nil or IsIconMode() or collapsedSections.fill then return true end
          if not IsDurationBar() then return true end
          if not IsMirrorBar() then return true end
          local cfg = GetSelectedConfig()
          -- only relevant in FILL mode: drain never stretches (the drain half is
          -- a real StatusBar, which crops its texture instead of scaling it)
          return (cfg and cfg.display.durationBarFillMode) ~= "fill"
        end
      },
      barReverseFill = {
        type = "toggle",
        name = "Reverse Fill",
        desc = "Reverse fill direction (right-to-left for horizontal, top-to-bottom for vertical)",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.barReverseFill
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.barReverseFill = value
            RefreshBar()
          end
        end,
        order = 21.6,
        width = 1.0,
        hidden = function()
          if GetSelectedConfig() == nil or IsIconMode() or collapsedSections.fill then return true end
          if IsFragmentedOrIconsMode() then return true end
          return false
        end
      },
      barTexture = {
        type = "select",
        dialogControl = "ArcUI_TexturePicker",
        arg = { texturePreview = TexturePreview },
        name = "Bar Texture",
        values = GetStatusBarTextures,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.texture or "Blizzard"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.texture = value
            RefreshBar()
          end
        end,
        order = 22,
        width = 1.2,  -- Fits "Blizzard Raid Bar"
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() or collapsedSections.fill end
      },
      customTextureHelp = {
        type = "description",
        name = "|cff888888Want a custom texture? You can use any LibSharedMedia-registered statusbar texture.|r",
        fontSize = "small",
        order = 22.01,
        width = "full",
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() or collapsedSections.fill end
      },
      enableSmoothing = {
        type = "toggle",
        name = "Smooth Fill",
        -- Mirror bars support this now: SetValue's interpolation argument is
        -- NeverSecret, so we can hand it one even though the value is secret. The
        -- mirror simply never passed one. See BD.AttachMirror's interp.
        desc = "Smoothly animate bar fill changes.\n\n|cff00ff00Duration bars:|r Applies to Manual Max mode. Auto mode always uses smooth interpolation via SetTimerDuration.\n\nWorks on CDM Timer Mirror bars too.",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.enableSmoothing
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.enableSmoothing = value
            UpdateBar()
          end
        end,
        order = 23,
        width = 1.0,
        hidden = function()
          if IsIconMode() or collapsedSections.fill then return true end
          if IsCooldownBar() then return true end  -- Hide for cooldown charge bars
          return GetSelectedConfig() == nil
        end
      },
      -- GRADIENT OPTIONS
      useGradient = {
        type = "toggle",
        name = "Gradient",
        desc = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display and cfg.display.useTextureColor then
            return "|cffff9900Ignored while 'Use Texture Colors' is on|r - a gradient would tint the texture."
          end
          return "Apply a gradient effect to bar fill (darker/lighter edges).\n\n|cffff9900Note:|r Gradient is disabled when Conditional Color thresholds are active (WoW API limitation)."
        end,
        disabled = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display and cfg.display.useTextureColor == true
        end,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.useGradient
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.useGradient = value
            RefreshBar()
          end
        end,
        order = 23.1,
        width = "full",
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() or collapsedSections.fill end
      },
      gradientDirection = {
        type = "select",
        name = "Gradient Direction",
        desc = "Direction of the gradient effect",
        values = {
          ["VERTICAL"] = "Vertical",
          ["HORIZONTAL"] = "Horizontal"
        },
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.gradientDirection or "VERTICAL"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.gradientDirection = value
            RefreshBar()
          end
        end,
        order = 23.2,
        width = 1.3,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or IsIconMode() or collapsedSections.fill or not cfg.display.useGradient
        end
      },
      gradientSecondColor = {
        type = "color",
        name = "Gradient End",
        desc = "Second color for gradient (typically darker or lighter)",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.gradientSecondColor then
            local c = cfg.display.gradientSecondColor
            return c.r, c.g, c.b, c.a or 0.5
          end
          return 0, 0, 0, 0.5
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.gradientSecondColor = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 23.3,
        width = 0.45,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or IsIconMode() or collapsedSections.fill or not cfg.display.useGradient
        end
      },
      gradientIntensity = {
        type = "range",
        name = "Intensity",
        desc = "How strong the gradient effect is (0 = none, 1 = full blend to second color)",
        min = 0, max = 1, step = 0.05,
        isPercent = true,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.gradientIntensity or 0.5
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.gradientIntensity = value
            RefreshBar()
          end
        end,
        order = 23.4,
        width = 0.9,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not cfg or IsIconMode() or collapsedSections.fill or not cfg.display.useGradient
        end
      },
      barColorPrimary = {
        type = "color",
        name = "Bar Color",
        hasAlpha = true,
        get = function()
          local cfg, barType = GetSelectedConfig()
          if barType == "buff" then
            if cfg and cfg.display.barColor then
              return SafeColor(cfg.display.barColor, 0, 0.5, 1, 1)
            end
            return 0, 0.5, 1, 1
          else
            -- Resource bar - use first threshold color
            if cfg and cfg.thresholds and cfg.thresholds[1] then
              return SafeColor(cfg.thresholds[1].color, 0, 0.8, 1, 1)
            end
            return 0, 0.8, 1, 1
          end
        end,
        set = function(info, r, g, b, a)
          local cfg, barType = GetSelectedConfig()
          if cfg then
            if barType == "buff" then
              cfg.display.barColor = {r=r, g=g, b=b, a=a}
              -- Also update thresholds[1] for perStack/fragmented modes
              if not cfg.thresholds then cfg.thresholds = {} end
              if not cfg.thresholds[1] then
                local maxVal = cfg.tracking.maxStacks or 10
                cfg.thresholds[1] = { enabled = true, minValue = 0, maxValue = maxVal }
              end
              cfg.thresholds[1].color = {r=r, g=g, b=b, a=a}
            else
              if not cfg.thresholds then cfg.thresholds = {} end
              if not cfg.thresholds[1] then
                cfg.thresholds[1] = { enabled = true, minValue = 0, maxValue = 100 }
              end
              cfg.thresholds[1].color = {r=r, g=g, b=b, a=a}
              cfg.display.barColor = {r=r, g=g, b=b, a=a}
            end
            RefreshBar()
          end
        end,
        order = 23,
        width = 0.6,
        -- Hide this one - we use the one under Color Options header instead
        hidden = function() return true end
      },
      
      -- ============================================================
      -- COLOR OPTIONS (unified section)
      -- ============================================================
      colorOptionsHeader = {
        type = "toggle",
        name = "Color Options",
        desc = "Click to expand/collapse",
        dialogControl = "CollapsibleHeader",
        get = function() return not collapsedSections.colorOptions end,
        set = function(info, value) collapsedSections.colorOptions = not value end,
        order = 30,
        width = "full",
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() end
      },
      resetDisplayStyle = {
        type = "execute",
        name = "Reset Style",
        desc = "Clear stale display settings and reset to Continuous mode.\nUse this if the bar is stuck or color options are missing.",
        confirm = true,
        confirmText = "Reset this bar's display style to Continuous? This clears fragmented/icons settings that may be causing issues.",
        func = function()
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.display then return end
          -- Reset mode to simple
          cfg.display.thresholdMode = "simple"
          -- Clear stale fragmented/icons keys that can hide UI elements
          cfg.display.fragmentedSpecColors = nil
          cfg.display.fragmentedColors = nil
          cfg.display.fragmentedChargingColor = nil
          cfg.display.fragmentedSpacing = nil
          cfg.display.fragmentedFillOrientation = nil
          cfg.display.fragmentedShowSegmentText = nil
          cfg.display.fragmentedTextSize = nil
          cfg.display.fragmentedTextOffsetX = nil
          cfg.display.fragmentedTextOffsetY = nil
          cfg.display.iconsMode = nil
          cfg.display.iconsPositions = nil
          cfg.display.iconsShowCooldownText = nil
          -- Bust caches
          cfg.display.stackColors = nil
          cfg.stackColors = nil
          if ns.Resources and ns.Resources.ClearAllResourceColorCurves then
            ns.Resources.ClearAllResourceColorCurves()
          end
          RefreshBar()
          if LibStub and LibStub("AceConfigRegistry-3.0", true) then
            LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI")
          end
          print("|cff00ccffArcUI|r: Display style reset to Continuous.")
        end,
        order = 30.01,
        width = 0.7,
        hidden = function()
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.display then return true end
          if collapsedSections.colorOptions then return true end
          if IsIconMode() then return true end
          -- Show when bar has stale mode-specific keys that shouldn't be there
          local mode = cfg.display.thresholdMode or "simple"
          local resCat = cfg.tracking and cfg.tracking.resourceCategory
          -- Always show for primary/autoPrimary resource bars stuck in wrong mode
          if resCat and resCat ~= "secondary" and (mode == "fragmented" or mode == "icons" or mode == "perStack") then
            return false
          end
          -- Show if fragmentedSpecColors is enabled on a non-secondary resource bar
          if resCat and resCat ~= "secondary" and cfg.display.fragmentedSpecColors then
            return false
          end
          return true
        end
      },
      
      -- Display Style Dropdown (in Fill section, before Orientation)
      displayStyle = {
        type = "select",
        name = "Style",
        desc = "How the bar fills and displays",
        values = function()
          local cfg, barType = GetSelectedConfig()
          local vals = {
            ["continuous"] = "Continuous",
            ["segmented"] = "Segmented"
          }
          -- Add Fragmented and Icons options for all discrete secondary resources (non-secret only)
          if barType == "resource" and cfg and cfg.tracking then
            local secType = cfg.tracking.secondaryType
            local isSecret = secType and ns.Resources and ns.Resources.SecretSecondaryTypes and ns.Resources.SecretSecondaryTypes[secType]
            if not isSecret and secType and ns.Resources and ns.Resources.TickedSecondaryTypes and ns.Resources.TickedSecondaryTypes[secType] then
              vals["fragmented"] = "Fragmented"
              vals["icons"] = "Icons"
            end
          end
          return vals
        end,
        sorting = function()
          local cfg, barType = GetSelectedConfig()
          -- Only include fragmented/icons in sorting for discrete secondary resource bars (non-secret only)
          if barType == "resource" and cfg and cfg.tracking then
            local secType = cfg.tracking.secondaryType
            local isSecret = secType and ns.Resources and ns.Resources.SecretSecondaryTypes and ns.Resources.SecretSecondaryTypes[secType]
            if not isSecret and secType and ns.Resources and ns.Resources.TickedSecondaryTypes and ns.Resources.TickedSecondaryTypes[secType] then
              return {"continuous", "segmented", "fragmented", "icons"}
            end
          end
          return {"continuous", "segmented"}
        end,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg then
            if cfg.display.thresholdMode == "perStack" then
              return "segmented"
            elseif cfg.display.thresholdMode == "fragmented" then
              return "fragmented"
            elseif cfg.display.thresholdMode == "icons" then
              return "icons"
            end
          end
          return "continuous"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            -- ═══════════════════════════════════════════════════════════
            -- CLEANUP: Clear conflicting settings from previous style
            -- ═══════════════════════════════════════════════════════════
            local oldMode = cfg.display.thresholdMode or "simple"
            
            -- When leaving continuous modes, disable their specific features
            if oldMode == "simple" or oldMode == "folded" or oldMode == "colorCurve" then
              if value ~= "continuous" then
                cfg.display.colorCurveEnabled = false
                if oldMode == "folded" then
                  cfg.display.thresholdMode = "simple"  -- Reset folded
                end
              end
            end
            
            -- Clear stackColors cache when switching modes (force rebuild)
            cfg.stackColors = nil
            
            if value == "segmented" then
              cfg.display.thresholdMode = "perStack"
              local maxStacks = cfg.tracking.maxStacks or cfg.tracking.maxValue or 10
              if not cfg.tracking.maxStacks then
                cfg.tracking.maxStacks = maxStacks
              end
              if not cfg.colorRanges then
                local isSecondary = cfg.tracking and cfg.tracking.resourceCategory == "secondary"
                if isSecondary and maxStacks <= 10 then
                  local splitPoint = math.ceil(maxStacks * 0.5)
                  cfg.colorRanges = {
                    [1] = { from = 1, to = splitPoint, color = {r=0.2, g=0.6, b=1, a=1} },
                    [2] = { enabled = true, from = splitPoint + 1, to = maxStacks, color = {r=1, g=0.8, b=0, a=1} },
                    [3] = { enabled = false, from = 1, to = maxStacks, color = {r=0, g=1, b=0, a=1} }
                  }
                else
                  cfg.colorRanges = {
                    [1] = { from = 1, to = maxStacks, color = {r=0.2, g=0.6, b=1, a=1} },
                    [2] = { enabled = false, from = 5, to = math.min(8, maxStacks), color = {r=1, g=0.8, b=0, a=1} },
                    [3] = { enabled = false, from = 9, to = maxStacks, color = {r=0, g=1, b=0, a=1} }
                  }
                end
              end
              ApplyColorRanges(cfg)
            elseif value == "fragmented" then
              cfg.display.thresholdMode = "fragmented"
              if not cfg.display.fragmentedColors then
                cfg.display.fragmentedColors = {}
              end
            elseif value == "icons" then
              cfg.display.thresholdMode = "icons"
              if not cfg.display.fragmentedColors then
                cfg.display.fragmentedColors = {}
              end
              if not cfg.display.iconsPositions then
                cfg.display.iconsPositions = {}
              end
            else
              -- Continuous: reset to simple
              cfg.display.thresholdMode = "simple"
            end
            
            ns.Resources.ClearAllResourceColorCurves()
            RefreshBar()
          end
        end,
        order = 20.5,
        width = 0.9,
        hidden = function()
          if IsIconMode() or collapsedSections.fill then return true end
          if IsDurationBar() or IsChargeBar() or IsCooldownDurationBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg then return true end
          local maxVal = cfg.tracking.maxValue or cfg.tracking.maxStacks or 10
          return maxVal > 30
        end
      },
      
      
      -- (Fragmented Spacing moved to Fill section)
      -- (Segmented Spacing moved to Fill section)
      
      -- ============================================================
      -- ICONS MODE SETTINGS (for Runes/Essence as individual icons - resource bars only)
      -- ============================================================
      iconsLayoutMode = {
        type = "select",
        name = "Layout",
        desc = "How icons are arranged",
        values = {
          ["row"] = "Row",
          ["freeform"] = "Freeform"
        },
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconsMode or "row"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconsMode = value
            UpdateBar()
          end
        end,
        order = 30.16,
        width = 0.9,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end  -- Only for resource bars
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "icons"
        end
      },
      iconsSize = {
        type = "range",
        name = "Icon Size",
        min = 8, max = 128, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconsSize or 32
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconsSize = value
            RefreshBar()
          end
        end,
        order = 30.17,
        width = 0.9,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end  -- Only for resource bars
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "icons"
        end
      },
      iconsSpacing = {
        type = "range",
        name = "Spacing",
        desc = "Space between icons (Row mode)",
        min = 0, max = 50, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconsSpacing or 4
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconsSpacing = value
            RefreshBar()
          end
        end,
        order = 30.18,
        width = 0.8,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end  -- Only for resource bars
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "icons" or cfg.display.iconsMode == "freeform"
        end
      },
      iconsShape = {
        type = "select",
        name = "Shape",
        desc = "Shape of each icon\n\nSquare (Drawn): Flat color, pixel borders\nTexture shapes: .tga file rendering, crisp at any size\n'+Ring' variants have border baked into the texture",
        values = function()
          -- Use sorted order if available
          local order = ns.Resources and ns.Resources.ICON_SHAPE_ORDER
          local labels = ns.Resources and ns.Resources.ICON_SHAPE_OPTIONS or {}
          if order then
            local sorted = {}
            for i, key in ipairs(order) do
              sorted[key] = labels[key] or key
            end
            return sorted
          end
          return labels
        end,
        sorting = function()
          return ns.Resources and ns.Resources.ICON_SHAPE_ORDER or {}
        end,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconsShape or "square"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconsShape = value
            RefreshBar()
          end
        end,
        order = 30.185,
        width = 0.9,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "icons"
        end
      },
      iconsBorderStyle = {
        type = "select",
        name = "Border Style",
        desc = "Border style for circle shapes:\n\nDrawn (Ring): Ring-only texture tinted to your border color. Transparent center works with any background.\n\nTexture: Artistic border file overlay.\n\nSquare shapes use pixel-perfect 4-edge borders automatically.\nTriangles: Use the '+Ring' shape variant for built-in borders.",
        values = function()
          local cfg = GetSelectedConfig()
          local shape = cfg and cfg.display.iconsShape or "square"
          -- Both drawn and texture borders use ring-only textures (transparent center)
          -- Triangles have no ring texture, so no border options (use triangleBorder variant)
          local isTriangle = (shape == "triangle" or shape == "triangleBorder")
          if isTriangle then
            return { ["none"] = "None (use +Ring variant)" }
          end
          local hasTextureBorder = (shape ~= "square")
          local vals = { ["drawn"] = "Drawn (Ring)" }
          if hasTextureBorder then
            vals["texture"] = "Texture"
          end
          return vals
        end,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconsBorderStyle or "drawn"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconsBorderStyle = value
            RefreshBar()
          end
        end,
        order = 30.186,
        width = 0.9,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or cfg.display.thresholdMode ~= "icons" then return true end
          -- All shapes now use procedural borders (squares: 4-edge, triangles: vertex-offset, circles: mask)
          -- No border style choice needed anymore
          return true
        end
      },
      iconsShowCooldownText = {
        type = "toggle",
        name = "CD Text",
        desc = "Show cooldown time on each icon",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconsShowCooldownText
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconsShowCooldownText = value
            RefreshBar()
          end
        end,
        order = 30.19,
        width = 0.65,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if not IsResourceBar() or HasCooldownSegments() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "icons"
        end
      },
      iconsCDTextSize = {
        type = "range",
        name = "Size",
        desc = "Cooldown text font size",
        min = 4, max = 48, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconsCooldownTextSize or 12
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconsCooldownTextSize = value
            RefreshBar()
          end
        end,
        order = 30.191,
        width = 0.45,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if not IsResourceBar() or HasCooldownSegments() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "icons" or not cfg.display.iconsShowCooldownText
        end
      },
      iconsCDTextOffsetX = {
        type = "range",
        name = "X",
        desc = "Horizontal offset for cooldown text",
        min = -50, max = 50, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconsCDTextOffsetX or 0
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconsCDTextOffsetX = value
            RefreshBar()
          end
        end,
        order = 30.192,
        width = 0.45,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if not IsResourceBar() or HasCooldownSegments() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "icons" or not cfg.display.iconsShowCooldownText
        end
      },
      iconsCDTextOffsetY = {
        type = "range",
        name = "Y",
        desc = "Vertical offset for cooldown text",
        min = -50, max = 50, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconsCDTextOffsetY or 0
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconsCDTextOffsetY = value
            RefreshBar()
          end
        end,
        order = 30.193,
        width = 0.45,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if not IsResourceBar() or HasCooldownSegments() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "icons" or not cfg.display.iconsShowCooldownText
        end
      },
      iconsResetPositions = {
        type = "execute",
        name = "Reset Positions",
        desc = "Reset all icons to default positions (Freeform mode)",
        func = function()
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconsPositions = {}
            RefreshBar()
          end
        end,
        order = 30.195,
        width = 1.4,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end  -- Only for resource bars
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "icons" or cfg.display.iconsMode ~= "freeform"
        end
      },
      iconsBreak = {
        type = "description",
        name = "",
        order = 30.199,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end  -- Only for resource bars
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "icons"
        end
      },
      
      -- Base Color (for non-charge bars) / Recharge Color (for charge bars)
      barColor = {
        type = "color",
        name = function()
          if IsChargeBar() then
            return "Bar Color"
          end
          return "Base Bar Color"
        end,
        desc = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display and cfg.display.useTextureColor then
            return "|cffff9900Ignored while 'Use Texture Colors' is on|r - the fill renders the texture's own colors."
          end
          if IsChargeBar() then
            return "Color of the charge bars (both recharging and full unless 'Different Full Color' is enabled)"
          end
          return "Primary bar color"
        end,
        disabled = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display and cfg.display.useTextureColor == true
        end,
        hasAlpha = true,
        get = function()
          local cfg, barType = GetSelectedConfig()
          if barType == "resource" then
            -- Resource bar - use first threshold color
            if cfg and cfg.thresholds and cfg.thresholds[1] then
              return SafeColor(cfg.thresholds[1].color, 0, 0.8, 1, 1)
            end
            return 0, 0.8, 1, 1
          else
            -- Buff bar, Cooldown bar, or Charge bar
            if cfg and cfg.display.barColor then
              return SafeColor(cfg.display.barColor, 0, 0.5, 1, 1)
            end
            if barType == "charge" then
              return 0.6, 0.5, 0.2, 1  -- Default gold for charge bars
            end
            return 0, 0.5, 1, 1
          end
        end,
        set = function(info, r, g, b, a)
          local cfg, barType = GetSelectedConfig()
          if cfg then
            if barType == "resource" then
              -- Resource bar - update threshold[1] color AND display.barColor for ColorCurve
              if not cfg.thresholds then cfg.thresholds = {} end
              if not cfg.thresholds[1] then
                cfg.thresholds[1] = { enabled = true, minValue = 0, maxValue = 100 }
              end
              cfg.thresholds[1].color = {r=r, g=g, b=b, a=a}
              cfg.display.barColor = {r=r, g=g, b=b, a=a}
              -- Sync to active profile storage if autoPrimary with profiles
              if cfg.tracking.resourceCategory == "autoPrimary" and cfg.autoPowerProfiles then
                local _, bn = GetSelectedBarType()
                local activePower = ns.Resources and ns.Resources.GetActiveProfilePower and ns.Resources.GetActiveProfilePower(tonumber(bn))
                if activePower and cfg.autoPowerProfiles[activePower] then
                  local prof = cfg.autoPowerProfiles[activePower]
                  if not prof.display then prof.display = {} end
                  prof.display.barColor = {r=r, g=g, b=b, a=a}
                  if not prof.thresholds then prof.thresholds = {} end
                  if not prof.thresholds[1] then prof.thresholds[1] = { enabled = true, minValue = 0, maxValue = 100 } end
                  prof.thresholds[1].color = {r=r, g=g, b=b, a=a}
                end
              end
            else
              -- Buff bar, Cooldown bar, or Charge bar
              cfg.display.barColor = {r=r, g=g, b=b, a=a}
              -- Also update thresholds[1] for perStack/fragmented modes
              if not cfg.thresholds then cfg.thresholds = {} end
              if not cfg.thresholds[1] then
                local maxVal = cfg.tracking.maxStacks or 10
                cfg.thresholds[1] = { enabled = true, minValue = 0, maxValue = maxVal }
              end
              cfg.thresholds[1].color = {r=r, g=g, b=b, a=a}
            end
            if cfg.colorRanges and cfg.colorRanges[1] then
              cfg.colorRanges[1].color = {r=r, g=g, b=b, a=a}
            end
            if cfg.display.thresholdMode == "perStack" then
              ApplyColorRanges(cfg)
            end
            RefreshBar()  -- Use RefreshBarAndSwatches to apply appearance changes including colors
          end
        end,
        order = 30.2,
        width = 0.7,
        hidden = function()
          if GetSelectedConfig() == nil or IsIconMode() or collapsedSections.colorOptions then return true end
          if IsNonContinuousMode() then return true end  -- Segmented/fragmented/icons have their own color systems
          -- Hide for charge bars when per-slot colors is enabled
          if IsChargeBar() then
            local cfg = GetSelectedConfig()
            if cfg and cfg.display and cfg.display.usePerSlotColors then
              return true
            end
          end
          -- Hide when per-spec colors are active (ONLY for secondary resource bars)
          -- Primary/autoPrimary bars never use fragmentedSpecColors
          if IsResourceBar() then
            local cfg = GetSelectedConfig()
            if cfg and cfg.tracking and cfg.tracking.resourceCategory == "secondary" then
              local sc = cfg.display.fragmentedSpecColors
              if sc and sc.enabled then return true end
              if sc == nil and cfg.tracking.secondaryType == "runes" then return true end
            end
          end
          return false
        end
      },

      -- USE TEXTURE COLORS: stop tinting the fill so a colored texture renders
      -- as authored. ArcUI's color writes become white (the identity tint), so
      -- base color, gradient and threshold recoloring all step aside.
      useTextureColor = {
        type = "toggle",
        name = "Use Texture Colors",
        desc = "Show the fill texture's own colors instead of coloring it.\n\n"
          .. "Turn this ON for textures that are already colored (rainbows, gradients, artwork) so ArcUI leaves them exactly as they are.\n\n"
          .. "|cffff9900While this is on, Base Bar Color, Gradient and any threshold/conditional fill colors are ignored.|r",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display and cfg.display.useTextureColor == true
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            -- nil instead of false keeps SavedVariables clean (DataRepair strips defaults)
            cfg.display.useTextureColor = value or nil
            RefreshBar()
          end
        end,
        order = 30.205,
        width = 1.2,
        hidden = function()
          if GetSelectedConfig() == nil or IsIconMode() or collapsedSections.colorOptions then return true end
          -- segmented / fragmented / icon modes drive their own per-part colors
          if IsNonContinuousMode() then return true end
          return false
        end,
      },

      -- Per-Slot Colors toggle (Charge bars only - right of barColor)
      usePerSlotColors = {
        type = "toggle",
        name = "Per-Slot",
        desc = "Use different colors for each charge slot's fill texture",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.usePerSlotColors
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.usePerSlotColors = value
            RefreshBar()
          end
        end,
        order = 30.21,
        width = 0.75,
        hidden = function() return GetSelectedConfig() == nil or not IsChargeBar() or collapsedSections.colorOptions end
      },
      chargeSlot1Color = {
        type = "color",
        name = "1",
        desc = "Fill color for charge slot 1",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.chargeSlot1Color then
            local c = cfg.display.chargeSlot1Color
            return c.r, c.g, c.b, c.a or 1
          end
          return 0.8, 0.2, 0.2, 1  -- Default red
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.chargeSlot1Color = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 30.22,
        width = 0.25,
        hidden = function()
          local cfg = GetSelectedConfig()
          return cfg == nil or not IsChargeBar() or not cfg.display.usePerSlotColors or collapsedSections.colorOptions
        end
      },
      chargeSlot2Color = {
        type = "color",
        name = "2",
        desc = "Fill color for charge slot 2",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.chargeSlot2Color then
            local c = cfg.display.chargeSlot2Color
            return c.r, c.g, c.b, c.a or 1
          end
          return 0.8, 0.8, 0.2, 1  -- Default yellow
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.chargeSlot2Color = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 30.23,
        width = 0.25,
        hidden = function()
          local cfg = GetSelectedConfig()
          return cfg == nil or not IsChargeBar() or not cfg.display.usePerSlotColors or collapsedSections.colorOptions
        end
      },
      chargeSlot3Color = {
        type = "color",
        name = "3",
        desc = "Fill color for charge slot 3",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.chargeSlot3Color then
            local c = cfg.display.chargeSlot3Color
            return c.r, c.g, c.b, c.a or 1
          end
          return 0.2, 0.8, 0.2, 1  -- Default green
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.chargeSlot3Color = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 30.24,
        width = 0.25,
        hidden = function()
          local cfg = GetSelectedConfig()
          return cfg == nil or not IsChargeBar() or not cfg.display.usePerSlotColors or collapsedSections.colorOptions
        end
      },
      chargeSlot4Color = {
        type = "color",
        name = "4",
        desc = "Fill color for charge slot 4",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.chargeSlot4Color then
            local c = cfg.display.chargeSlot4Color
            return c.r, c.g, c.b, c.a or 1
          end
          return 0.2, 0.6, 0.8, 1  -- Default cyan
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.chargeSlot4Color = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 30.25,
        width = 0.25,
        hidden = function()
          local cfg = GetSelectedConfig()
          return cfg == nil or not IsChargeBar() or not cfg.display.usePerSlotColors or collapsedSections.colorOptions
        end
      },
      chargeSlot5Color = {
        type = "color",
        name = "5",
        desc = "Fill color for charge slot 5",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.chargeSlot5Color then
            local c = cfg.display.chargeSlot5Color
            return c.r, c.g, c.b, c.a or 1
          end
          return 0.6, 0.2, 0.8, 1  -- Default purple
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.chargeSlot5Color = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 30.26,
        width = 0.25,
        hidden = function()
          local cfg = GetSelectedConfig()
          return cfg == nil or not IsChargeBar() or not cfg.display.usePerSlotColors or collapsedSections.colorOptions
        end
      },
      colorOptionsLineBreak1 = {
        type = "description",
        name = "",
        order = 30.9,
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() or collapsedSections.colorOptions or IsNonContinuousMode() end
      },
      
      -- Toggle for different full charge color (Charge bars only)
      useDifferentFullColor = {
        type = "toggle",
        name = "Different Full Color",
        desc = "Use a different color when a charge is fully available",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.useDifferentFullColor
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.useDifferentFullColor = value
            RefreshBar()
          end
        end,
        order = 30.91,
        width = 1.5,
        hidden = function() return GetSelectedConfig() == nil or not IsChargeBar() or collapsedSections.colorOptions end
      },
      
      -- Full Charge Color (Charge bars only, when toggle enabled)
      fullChargeColor = {
        type = "color",
        name = "Full Charge Color",
        desc = "Color when a charge is fully available",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.fullChargeColor then
            local c = cfg.display.fullChargeColor
            return c.r, c.g, c.b, c.a or 1
          end
          return 0.8, 0.6, 0.2, 1  -- Default brighter gold
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.fullChargeColor = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 30.92,
        width = 0.7,
        hidden = function()
          local cfg = GetSelectedConfig()
          return cfg == nil or not IsChargeBar() or not cfg.display.useDifferentFullColor or collapsedSections.colorOptions
        end
      },
      
      -- MAX COLOR
      enableZeroColor = {
        type = "toggle",
        name = "At 0",
        desc = "Use a different color when the resource is empty",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.enableZeroColor
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.enableZeroColor = value
            local _, barNum = GetSelectedBarType()
            if barNum and ns.Resources and ns.Resources.ClearResourceColorCurve then
              ns.Resources.ClearResourceColorCurve(barNum)
            end
            RefreshBar()
          end
        end,
        order = 30.95,
        width = 0.6,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if IsDurationBar() then return true end
          if not IsResourceBar() then return true end
          if IsDurationBar() or IsChargeBar() or IsCooldownDurationBar() then return true end
          if IsNonContinuousMode() then return true end  -- Non-continuous modes have their own color systems
          return GetSelectedConfig() == nil
        end
      },
      zeroColor = {
        type = "color",
        name = "Color",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          local c = cfg and cfg.display.zeroColor or {r=1, g=0, b=0, a=1}
          return c.r or 1, c.g or 0, c.b or 0, c.a or 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.zeroColor = {r=r, g=g, b=b, a=a}
            local _, barNum = GetSelectedBarType()
            if barNum and ns.Resources and ns.Resources.ClearResourceColorCurve then
              ns.Resources.ClearResourceColorCurve(barNum)
            end
            RefreshBar()
          end
        end,
        order = 30.96,
        width = 0.5,
        hidden = function()
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.display.enableZeroColor then return true end
          return false
        end
      },
      enableMaxColor = {
        type = "toggle",
        name = "At Max",
        desc = "Use a different color when at maximum value",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.enableMaxColor
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.enableMaxColor = value
            -- Clear curve cache so max color step gets rebuilt
            local _, barNum = GetSelectedBarType()
            if barNum and ns.Resources and ns.Resources.ClearResourceColorCurve then
              ns.Resources.ClearResourceColorCurve(barNum)
            end
            RefreshBar()
          end
        end,
        order = 31,
        width = 0.6,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if IsDurationBar() or IsChargeBar() or IsCooldownDurationBar() then return true end
          if IsNonContinuousMode() then return true end  -- Non-continuous modes have their own color systems
          return GetSelectedConfig() == nil
        end
      },
      maxColor = {
        type = "color",
        name = "Max Color",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.maxColor then
            local c = cfg.display.maxColor
            return c.r, c.g, c.b, c.a or 1
          end
          return 0, 1, 0, 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.maxColor = {r=r, g=g, b=b, a=a}
            -- Clear curve cache so max color step gets rebuilt
            local _, barNum = GetSelectedBarType()
            if barNum and ns.Resources and ns.Resources.ClearResourceColorCurve then
              ns.Resources.ClearResourceColorCurve(barNum)
            end
            RefreshBar()
          end
        end,
        order = 31.1,
        width = 0.45,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if IsDurationBar() or IsChargeBar() or IsCooldownDurationBar() then return true end
          if IsNonContinuousMode() then return true end  -- Non-continuous modes have their own color systems
          local cfg = GetSelectedConfig()
          if not cfg then return true end
          return not cfg.display.enableMaxColor
        end
      },
      
      -- FOLDED COLORS
      enableFolded = {
        type = "toggle",
        name = "Folded",
        desc = "Bar shows half max value, second color after midpoint",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.thresholdMode == "folded"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            if value then
              cfg.display.thresholdMode = "folded"
              cfg.display.colorCurveEnabled = false  -- Folded and Thresholds are mutually exclusive
            else
              cfg.display.thresholdMode = "simple"
            end
            UpdateBar()
          end
        end,
        order = 32,
        width = 0.6,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if IsDurationBar() or IsChargeBar() or IsCooldownDurationBar() then return true end
          if IsNonContinuousMode() then return true end
          return GetSelectedConfig() == nil
        end
      },
      foldedColor1 = {
        type = "color",
        name = "Half 1",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.foldedColor1 then
            local c = cfg.display.foldedColor1
            return c.r, c.g, c.b, c.a or 1
          end
          return 0, 0.5, 1, 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.foldedColor1 = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 32.1,
        width = 0.45,
        hidden = function()
          if IsIconMode() then return true end
          local cfg = GetSelectedConfig()
          if not cfg then return true end
          return cfg.display.thresholdMode ~= "folded"
        end
      },
      foldedColor2 = {
        type = "color",
        name = "Half 2",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.foldedColor2 then
            local c = cfg.display.foldedColor2
            return c.r, c.g, c.b, c.a or 1
          end
          return 0, 1, 0, 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.foldedColor2 = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 32.2,
        width = 0.45,
        hidden = function()
          if IsIconMode() then return true end
          local cfg = GetSelectedConfig()
          if not cfg then return true end
          return cfg.display.thresholdMode ~= "folded"
        end
      },
      
      -- ═══════════════════════════════════════════════════════════════════
      -- BUFF BAR THRESHOLDS (changes entire bar color at stack thresholds)
      -- ═══════════════════════════════════════════════════════════════════
      buffThresholdsEnable = {
        type = "toggle",
        name = "Thresholds",
        desc = "Change bar color when stacks reach certain thresholds",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.thresholdMode == "granular"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            if value then
              cfg.display.thresholdMode = "granular"
              -- Initialize thresholds if needed
              if not cfg.thresholds then cfg.thresholds = {} end
            else
              cfg.display.thresholdMode = "simple"
            end
            RefreshBar()
          end
        end,
        order = 32.5,
        width = 0.9,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if IsDurationBar() or IsChargeBar() or IsCooldownDurationBar() then return true end
          if IsResourceBar() then return true end  -- Resource bars use ColorCurve thresholds instead
          local cfg = GetSelectedConfig()
          if not cfg then return true end
          -- Hide if using Segmented style (perStack mode has its own colors)
          if cfg.display.thresholdMode == "perStack" then return true end
          return false
        end
      },
      buffThresholdAsPercent = {
        type = "toggle",
        name = "As %",
        desc = "Interpret threshold values as percentages of max stacks instead of raw values",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.thresholdAsPercent
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.thresholdAsPercent = value
            RefreshBar()
          end
        end,
        order = 32.51,
        width = 0.4,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "granular"
        end
      },
      buffThreshold2Enable = {
        type = "toggle",
        name = "At",
        desc = "Enable color change at this stack threshold",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.thresholds and cfg.thresholds[2] and cfg.thresholds[2].enabled
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.thresholds then cfg.thresholds = {} end
            if not cfg.thresholds[2] then cfg.thresholds[2] = { enabled = false, minValue = 5, color = {r=1, g=1, b=0, a=1} } end
            cfg.thresholds[2].enabled = value
            RefreshBar()
          end
        end,
        order = 32.52,
        width = 0.25,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "granular"
        end
      },
      buffThreshold2Value = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "",
        desc = "Stack count (or percentage if 'As %' is enabled)",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.thresholds and cfg.thresholds[2] and cfg.thresholds[2].minValue or 5)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.thresholds then cfg.thresholds = {} end
            if not cfg.thresholds[2] then cfg.thresholds[2] = { enabled = true, minValue = 5, color = {r=1, g=1, b=0, a=1} } end
            cfg.thresholds[2].minValue = tonumber(value) or 5
            RefreshBar()
          end
        end,
        order = 32.53,
        width = 0.2,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "granular" or not (cfg.thresholds and cfg.thresholds[2] and cfg.thresholds[2].enabled)
        end
      },
      buffThreshold2Color = {
        type = "color",
        name = "Color",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.thresholds and cfg.thresholds[2] and cfg.thresholds[2].color then
            local c = cfg.thresholds[2].color
            return c.r, c.g, c.b, c.a or 1
          end
          return 1, 1, 0, 1  -- Yellow default
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.thresholds then cfg.thresholds = {} end
            if not cfg.thresholds[2] then cfg.thresholds[2] = { enabled = true, minValue = 5 } end
            cfg.thresholds[2].color = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 32.54,
        width = 0.45,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "granular" or not (cfg.thresholds and cfg.thresholds[2] and cfg.thresholds[2].enabled)
        end
      },
      buffThreshold3Enable = {
        type = "toggle",
        name = "At",
        desc = "Enable color change at this stack threshold",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.thresholds and cfg.thresholds[3] and cfg.thresholds[3].enabled
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.thresholds then cfg.thresholds = {} end
            if not cfg.thresholds[3] then cfg.thresholds[3] = { enabled = false, minValue = 8, color = {r=1, g=0.5, b=0, a=1} } end
            cfg.thresholds[3].enabled = value
            RefreshBar()
          end
        end,
        order = 32.55,
        width = 0.25,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "granular"
        end
      },
      buffThreshold3Value = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "",
        desc = "Stack count (or percentage if 'As %' is enabled)",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.thresholds and cfg.thresholds[3] and cfg.thresholds[3].minValue or 8)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.thresholds then cfg.thresholds = {} end
            if not cfg.thresholds[3] then cfg.thresholds[3] = { enabled = true, minValue = 8, color = {r=1, g=0.5, b=0, a=1} } end
            cfg.thresholds[3].minValue = tonumber(value) or 8
            RefreshBar()
          end
        end,
        order = 32.56,
        width = 0.2,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "granular" or not (cfg.thresholds and cfg.thresholds[3] and cfg.thresholds[3].enabled)
        end
      },
      buffThreshold3Color = {
        type = "color",
        name = "Color",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.thresholds and cfg.thresholds[3] and cfg.thresholds[3].color then
            local c = cfg.thresholds[3].color
            return c.r, c.g, c.b, c.a or 1
          end
          return 1, 0.5, 0, 1  -- Orange default
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.thresholds then cfg.thresholds = {} end
            if not cfg.thresholds[3] then cfg.thresholds[3] = { enabled = true, minValue = 8 } end
            cfg.thresholds[3].color = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 32.57,
        width = 0.45,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "granular" or not (cfg.thresholds and cfg.thresholds[3] and cfg.thresholds[3].enabled)
        end
      },
      buffThreshold4Enable = {
        type = "toggle",
        name = "At",
        desc = "Enable color change at this stack threshold",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.thresholds and cfg.thresholds[4] and cfg.thresholds[4].enabled
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.thresholds then cfg.thresholds = {} end
            if not cfg.thresholds[4] then cfg.thresholds[4] = { enabled = false, minValue = 10, color = {r=0, g=1, b=0, a=1} } end
            cfg.thresholds[4].enabled = value
            RefreshBar()
          end
        end,
        order = 32.58,
        width = 0.25,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "granular"
        end
      },
      buffThreshold4Value = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "",
        desc = "Stack count (or percentage if 'As %' is enabled)",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.thresholds and cfg.thresholds[4] and cfg.thresholds[4].minValue or 10)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.thresholds then cfg.thresholds = {} end
            if not cfg.thresholds[4] then cfg.thresholds[4] = { enabled = true, minValue = 10, color = {r=0, g=1, b=0, a=1} } end
            cfg.thresholds[4].minValue = tonumber(value) or 10
            RefreshBar()
          end
        end,
        order = 32.59,
        width = 0.2,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "granular" or not (cfg.thresholds and cfg.thresholds[4] and cfg.thresholds[4].enabled)
        end
      },
      buffThreshold4Color = {
        type = "color",
        name = "Color",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.thresholds and cfg.thresholds[4] and cfg.thresholds[4].color then
            local c = cfg.thresholds[4].color
            return c.r, c.g, c.b, c.a or 1
          end
          return 0, 1, 0, 1  -- Green default
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.thresholds then cfg.thresholds = {} end
            if not cfg.thresholds[4] then cfg.thresholds[4] = { enabled = true, minValue = 10 } end
            cfg.thresholds[4].color = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 32.6,
        width = 0.45,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "granular" or not (cfg.thresholds and cfg.thresholds[4] and cfg.thresholds[4].enabled)
        end
      },
      
      -- ═══════════════════════════════════════════════════════════════════
      -- RESOURCE BAR THRESHOLDS (uses ColorCurve API for secret-safe color changes)
      -- ═══════════════════════════════════════════════════════════════════
      enableThresholds = {
        type = "toggle",
        name = "Thresholds",
        desc = "Change bar color at different value thresholds (uses WoW's ColorCurve API, works with any resource including mana)",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.colorCurveEnabled
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.colorCurveEnabled = value
            if value then
              cfg.display.thresholdMode = "colorCurve"
              -- For secondary resources: auto-setup sensible defaults
              local isSecondary = cfg.tracking and cfg.tracking.resourceCategory == "secondary"
              if isSecondary then
                local maxVal = cfg.tracking.maxValue or 5
                -- Default to raw values (not percent) for small resources
                if cfg.display.colorCurveThresholdAsPercent == nil then
                  cfg.display.colorCurveThresholdAsPercent = false
                end
                -- Default to fills-to direction (building combo points etc.)
                if not cfg.display.colorCurveDirection then
                  cfg.display.colorCurveDirection = "fill"
                  cfg.display.colorCurveDirectionFilling = true
                end
                -- Auto-enable first threshold if none are enabled yet
                local anyEnabled = false
                for i = 2, 5 do
                  if cfg.display["colorCurveThreshold" .. i .. "Enabled"] then
                    anyEnabled = true
                    break
                  end
                end
                if not anyEnabled then
                  -- Set a sensible default: threshold at ~60% of max (rounded to whole number)
                  local defaultVal = math.max(1, math.floor(maxVal * 0.6))
                  cfg.display.colorCurveThreshold2Enabled = true
                  cfg.display.colorCurveThreshold2Value = defaultVal
                  cfg.display.colorCurveThreshold2Color = {r=1, g=1, b=0, a=1}  -- Yellow
                end
              end
            else
              -- Restore to folded if it was folded before, otherwise simple
              if not cfg.display.thresholdMode or cfg.display.thresholdMode == "colorCurve" then
                cfg.display.thresholdMode = "simple"
              end
            end
            ns.Resources.ClearAllResourceColorCurves()
            RefreshBar()
          end
        end,
        order = 33,
        width = 0.9,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if IsDurationBar() then return true end  -- Hide for duration bars
          if not IsResourceBar() then return true end  -- Only show for resource bars (buff bars use Segmented style)
          local cfg = GetSelectedConfig()
          if not cfg then return true end
          if cfg.display.thresholdMode == "perStack" or cfg.display.thresholdMode == "fragmented" or cfg.display.thresholdMode == "icons" then return true end
          return false
        end
      },
      resourceThresholdGroup = {
        type = "group",
        name = "Thresholds",
        inline = true,
        order = 33.005,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          if IsDurationBar() then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.display.colorCurveEnabled then return true end
          if cfg.display.thresholdMode == "perStack" or cfg.display.thresholdMode == "fragmented"
             or cfg.display.thresholdMode == "icons" then return true end
          return false
        end,
        args = {
        thresholdAsPercent = {
          type = "toggle",
          name = "As %",
          desc = "Interpret threshold values as percentages of max instead of raw values",
          get = function()
            local cfg = GetSelectedConfig()
            if not cfg then return false end
            -- If explicitly set, use that
            if cfg.display.colorCurveThresholdAsPercent ~= nil then
              return cfg.display.colorCurveThresholdAsPercent
            end
            -- Auto-default: OFF for secondary resources (small max), ON for primary (large max)
            local isSecondary = cfg.tracking and cfg.tracking.resourceCategory == "secondary"
            return not isSecondary
          end,
          set = function(info, value)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.colorCurveThresholdAsPercent = value
              ns.Resources.ClearAllResourceColorCurves()
              RefreshBar()
            end
          end,
          order = 33.01,
          width = 0.4,
          hidden = function()
            if IsIconMode() or collapsedSections.colorOptions then return true end
            if IsDurationBar() then return true end
            if not IsResourceBar() then return true end  -- Only show for resource bars
            local cfg = GetSelectedConfig()
            return not cfg or not cfg.display.colorCurveEnabled
          end
        },
        thresholdLineBreak = {
          type = "description",
          name = "",
          order = 33.06,
          hidden = function()
            if IsIconMode() or collapsedSections.colorOptions then return true end
            if IsDurationBar() then return true end
            if not IsResourceBar() then return true end  -- Only show for resource bars
            local cfg = GetSelectedConfig()
            return not cfg or not cfg.display.colorCurveEnabled
          end
        },
        thresholdDirection = {
          type = "select",
          name = "",
          desc = "Fills To: threshold colors activate as the resource builds up.\nDrains To: threshold colors activate as the resource depletes.",
          values = {
            ["fill"] = "Fills To",
            ["drain"] = "Drains To",
          },
          sorting = {"fill", "drain"},
          get = function()
            local cfg = GetSelectedConfig()
            if not cfg then return "drain" end
            if cfg.display.colorCurveDirection then
              return cfg.display.colorCurveDirection
            end
            -- Legacy fallback: old boolean field
            if cfg.display.colorCurveDirectionFilling then
              return "fill"
            end
            -- Auto-default: "fill" for secondary resources (build up combo points etc.)
            local isSecondary = cfg.tracking and cfg.tracking.resourceCategory == "secondary"
            return isSecondary and "fill" or "drain"
          end,
          set = function(info, value)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.colorCurveDirection = value
              -- Keep legacy field in sync
              cfg.display.colorCurveDirectionFilling = (value == "fill")
              ns.Resources.ClearAllResourceColorCurves()
              RefreshBar()
            end
          end,
          order = 33.09,
          width = 0.8,
          hidden = function()
            if IsIconMode() or collapsedSections.colorOptions then return true end
            if IsDurationBar() then return true end
            if not IsResourceBar() then return true end  -- Only show for resource bars
            local cfg = GetSelectedConfig()
            return not cfg or not cfg.display.colorCurveEnabled
          end
        },
        spthreshold2Enable = {
          type = "description",
          name = " ",
          width = "full",
          order = 33.095,
        },
        threshold2Enable = {
          type = "toggle",
          name = "At",
          get = function()
            local cfg = GetSelectedConfig()
            return cfg and cfg.display.colorCurveThreshold2Enabled
          end,
          set = function(info, value)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.colorCurveThreshold2Enabled = value
              ns.Resources.ClearAllResourceColorCurves()
              RefreshBar()
            end
          end,
          order = 33.1,
          width = 0.25,
          hidden = function()
            if IsIconMode() or collapsedSections.colorOptions then return true end
            if IsDurationBar() then return true end
            if not IsResourceBar() then return true end  -- Only show for resource bars
            local cfg = GetSelectedConfig()
            return not cfg or not cfg.display.colorCurveEnabled
          end
        },
        threshold2Min = {
          type = "input",
          dialogControl = "ArcUI_EditBox",
          name = "",
          get = function()
            local cfg = GetSelectedConfig()
            local v = cfg and cfg.display.colorCurveThreshold2Value
          if v == false then return "" end
          local set = cfg and cfg.display and cfg.display.colorCurveThreshold2Spells
          if v == nil and type(set) == "table" and next(set) then return "" end
          return tostring(v or 75)
          end,
          set = function(info, value)
            local cfg = GetSelectedConfig()
            if cfg then
              local num = tonumber(value)
              if num then
                cfg.display.colorCurveThreshold2Value = num
              elseif value == nil or value:trim() == "" then
                cfg.display.colorCurveThreshold2Value = false
              else
                cfg.display.colorCurveThreshold2Value = 75
              end
              ns.Resources.ClearAllResourceColorCurves()
              RefreshBar()
            end
          end,
          order = 33.2,
          width = 0.2,
          hidden = function()
            if IsIconMode() or collapsedSections.colorOptions then return true end
            if IsDurationBar() then return true end
            if not IsResourceBar() then return true end  -- Only show for resource bars
            local cfg = GetSelectedConfig()
            return not cfg or not cfg.display.colorCurveEnabled or not cfg.display.colorCurveThreshold2Enabled
          end
        },
        threshold2Spell = {
          type = "multiselect",
          dialogControl = "Dropdown",
          name = "Spell",
          desc = "Trigger this threshold at a spell's cost instead of a fixed number, so it "
              .. "follows talents and cost-reduction procs. Several can be selected: whichever "
              .. "the current build can cast prices the threshold.",
          order = 33.25,
          width = 1.15,
          values = function() return ZoneUtil.ZoneSpellChoices(GetSelectedConfig(), nil, "colorCurveThreshold2") end,
          get = function(_, key)
            local cfg = GetSelectedConfig()
            local set = cfg and cfg.display.colorCurveThreshold2Spells
            return type(set) == "table" and set[key] == true
          end,
          set = function(_, key, value)
            local cfg = GetSelectedConfig()
            if cfg then
              local set = cfg.display.colorCurveThreshold2Spells
              if type(set) ~= "table" then
                set = {}
                cfg.display.colorCurveThreshold2Spells = set
              end
              set[key] = value or nil
              local _, barNum = GetSelectedBarType()
              if barNum and ns.Resources and ns.Resources.ClearResourceColorCurve then
                ns.Resources.ClearResourceColorCurve(barNum)
              end
              RefreshBar()
            end
          end,
          hidden = function()
            if IsIconMode() or collapsedSections.colorOptions then return true end
            if IsDurationBar() then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            if not ZoneUtil.ResourceBarPowerType(cfg) then return true end
            return not cfg or not cfg.display.colorCurveEnabled
              or not cfg.display.colorCurveThreshold2Enabled
          end
        },
        threshold2Color = {
          type = "color",
          name = "Color",
          hasAlpha = true,
          get = function()
            local cfg = GetSelectedConfig()
            if cfg and cfg.display.colorCurveThreshold2Color then
                return SafeColor(cfg.display.colorCurveThreshold2Color, 1, 1, 0, 1)
            end
            return 1, 1, 0, 1  -- Yellow default
          end,
          set = function(info, r, g, b, a)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.colorCurveThreshold2Color = {r=r, g=g, b=b, a=a}
              ns.Resources.ClearAllResourceColorCurves()
              RefreshBar()
            end
          end,
          order = 33.3,
          width = 0.45,
          hidden = function()
            if IsIconMode() or collapsedSections.colorOptions then return true end
            if IsDurationBar() then return true end
            if not IsResourceBar() then return true end  -- Only show for resource bars
            local cfg = GetSelectedConfig()
            return not cfg or not cfg.display.colorCurveEnabled or not cfg.display.colorCurveThreshold2Enabled
          end
        },
        spthreshold3Enable = {
          type = "description",
          name = " ",
          width = "full",
          order = 33.39,
        },
        threshold3Enable = {
          type = "toggle",
          name = "At",
          get = function()
            local cfg = GetSelectedConfig()
            return cfg and cfg.display.colorCurveThreshold3Enabled
          end,
          set = function(info, value)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.colorCurveThreshold3Enabled = value
              ns.Resources.ClearAllResourceColorCurves()
              RefreshBar()
            end
          end,
          order = 33.4,
          width = 0.25,
          hidden = function()
            if IsIconMode() or collapsedSections.colorOptions then return true end
            if IsDurationBar() then return true end
            if not IsResourceBar() then return true end  -- Only show for resource bars
            local cfg = GetSelectedConfig()
            return not cfg or not cfg.display.colorCurveEnabled
          end
        },
        threshold3Min = {
          type = "input",
          dialogControl = "ArcUI_EditBox",
          name = "",
          get = function()
            local cfg = GetSelectedConfig()
            local v = cfg and cfg.display.colorCurveThreshold3Value
          if v == false then return "" end
          local set = cfg and cfg.display and cfg.display.colorCurveThreshold3Spells
          if v == nil and type(set) == "table" and next(set) then return "" end
          return tostring(v or 50)
          end,
          set = function(info, value)
            local cfg = GetSelectedConfig()
            if cfg then
              local num = tonumber(value)
              if num then
                cfg.display.colorCurveThreshold3Value = num
              elseif value == nil or value:trim() == "" then
                cfg.display.colorCurveThreshold3Value = false
              else
                cfg.display.colorCurveThreshold3Value = 50
              end
              ns.Resources.ClearAllResourceColorCurves()
              RefreshBar()
            end
          end,
          order = 33.5,
          width = 0.2,
          hidden = function()
            if IsIconMode() or collapsedSections.colorOptions then return true end
            if IsDurationBar() then return true end
            if not IsResourceBar() then return true end  -- Only show for resource bars
            local cfg = GetSelectedConfig()
            return not cfg or not cfg.display.colorCurveEnabled or not cfg.display.colorCurveThreshold3Enabled
          end
        },
        threshold3Spell = {
          type = "multiselect",
          dialogControl = "Dropdown",
          name = "Spell",
          desc = "Trigger this threshold at a spell's cost instead of a fixed number, so it "
              .. "follows talents and cost-reduction procs. Several can be selected: whichever "
              .. "the current build can cast prices the threshold.",
          order = 33.55,
          width = 1.15,
          values = function() return ZoneUtil.ZoneSpellChoices(GetSelectedConfig(), nil, "colorCurveThreshold3") end,
          get = function(_, key)
            local cfg = GetSelectedConfig()
            local set = cfg and cfg.display.colorCurveThreshold3Spells
            return type(set) == "table" and set[key] == true
          end,
          set = function(_, key, value)
            local cfg = GetSelectedConfig()
            if cfg then
              local set = cfg.display.colorCurveThreshold3Spells
              if type(set) ~= "table" then
                set = {}
                cfg.display.colorCurveThreshold3Spells = set
              end
              set[key] = value or nil
              local _, barNum = GetSelectedBarType()
              if barNum and ns.Resources and ns.Resources.ClearResourceColorCurve then
                ns.Resources.ClearResourceColorCurve(barNum)
              end
              RefreshBar()
            end
          end,
          hidden = function()
            if IsIconMode() or collapsedSections.colorOptions then return true end
            if IsDurationBar() then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            if not ZoneUtil.ResourceBarPowerType(cfg) then return true end
            return not cfg or not cfg.display.colorCurveEnabled
              or not cfg.display.colorCurveThreshold3Enabled
          end
        },
        threshold3Color = {
          type = "color",
          name = "Color",
          hasAlpha = true,
          get = function()
            local cfg = GetSelectedConfig()
            if cfg and cfg.display.colorCurveThreshold3Color then
                return SafeColor(cfg.display.colorCurveThreshold3Color, 1, 0.5, 0, 1)
            end
            return 1, 0.5, 0, 1  -- Orange default
          end,
          set = function(info, r, g, b, a)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.colorCurveThreshold3Color = {r=r, g=g, b=b, a=a}
              ns.Resources.ClearAllResourceColorCurves()
              RefreshBar()
            end
          end,
          order = 33.6,
          width = 0.45,
          hidden = function()
            if IsIconMode() or collapsedSections.colorOptions then return true end
            if IsDurationBar() then return true end
            if not IsResourceBar() then return true end  -- Only show for resource bars
            local cfg = GetSelectedConfig()
            return not cfg or not cfg.display.colorCurveEnabled or not cfg.display.colorCurveThreshold3Enabled
          end
        },
        spthreshold4Enable = {
          type = "description",
          name = " ",
          width = "full",
          order = 33.69,
        },
        threshold4Enable = {
          type = "toggle",
          name = "At",
          get = function()
            local cfg = GetSelectedConfig()
            return cfg and cfg.display.colorCurveThreshold4Enabled
          end,
          set = function(info, value)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.colorCurveThreshold4Enabled = value
              ns.Resources.ClearAllResourceColorCurves()
              RefreshBar()
            end
          end,
          order = 33.7,
          width = 0.25,
          hidden = function()
            if IsIconMode() or collapsedSections.colorOptions then return true end
            if IsDurationBar() then return true end
            if not IsResourceBar() then return true end  -- Only show for resource bars
            local cfg = GetSelectedConfig()
            return not cfg or not cfg.display.colorCurveEnabled
          end
        },
        threshold4Min = {
          type = "input",
          dialogControl = "ArcUI_EditBox",
          name = "",
          get = function()
            local cfg = GetSelectedConfig()
            local v = cfg and cfg.display.colorCurveThreshold4Value
          if v == false then return "" end
          local set = cfg and cfg.display and cfg.display.colorCurveThreshold4Spells
          if v == nil and type(set) == "table" and next(set) then return "" end
          return tostring(v or 25)
          end,
          set = function(info, value)
            local cfg = GetSelectedConfig()
            if cfg then
              local num = tonumber(value)
              if num then
                cfg.display.colorCurveThreshold4Value = num
              elseif value == nil or value:trim() == "" then
                cfg.display.colorCurveThreshold4Value = false
              else
                cfg.display.colorCurveThreshold4Value = 25
              end
              ns.Resources.ClearAllResourceColorCurves()
              RefreshBar()
            end
          end,
          order = 33.8,
          width = 0.2,
          hidden = function()
            if IsIconMode() or collapsedSections.colorOptions then return true end
            if IsDurationBar() then return true end
            if not IsResourceBar() then return true end  -- Only show for resource bars
            local cfg = GetSelectedConfig()
            return not cfg or not cfg.display.colorCurveEnabled or not cfg.display.colorCurveThreshold4Enabled
          end
        },
        threshold4Spell = {
          type = "multiselect",
          dialogControl = "Dropdown",
          name = "Spell",
          desc = "Trigger this threshold at a spell's cost instead of a fixed number, so it "
              .. "follows talents and cost-reduction procs. Several can be selected: whichever "
              .. "the current build can cast prices the threshold.",
          order = 33.85,
          width = 1.15,
          values = function() return ZoneUtil.ZoneSpellChoices(GetSelectedConfig(), nil, "colorCurveThreshold4") end,
          get = function(_, key)
            local cfg = GetSelectedConfig()
            local set = cfg and cfg.display.colorCurveThreshold4Spells
            return type(set) == "table" and set[key] == true
          end,
          set = function(_, key, value)
            local cfg = GetSelectedConfig()
            if cfg then
              local set = cfg.display.colorCurveThreshold4Spells
              if type(set) ~= "table" then
                set = {}
                cfg.display.colorCurveThreshold4Spells = set
              end
              set[key] = value or nil
              local _, barNum = GetSelectedBarType()
              if barNum and ns.Resources and ns.Resources.ClearResourceColorCurve then
                ns.Resources.ClearResourceColorCurve(barNum)
              end
              RefreshBar()
            end
          end,
          hidden = function()
            if IsIconMode() or collapsedSections.colorOptions then return true end
            if IsDurationBar() then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            if not ZoneUtil.ResourceBarPowerType(cfg) then return true end
            return not cfg or not cfg.display.colorCurveEnabled
              or not cfg.display.colorCurveThreshold4Enabled
          end
        },
        threshold4Color = {
          type = "color",
          name = "Color",
          hasAlpha = true,
          get = function()
            local cfg = GetSelectedConfig()
            if cfg and cfg.display.colorCurveThreshold4Color then
                return SafeColor(cfg.display.colorCurveThreshold4Color, 1, 0, 0, 1)
            end
            return 1, 0, 0, 1  -- Red default
          end,
          set = function(info, r, g, b, a)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.colorCurveThreshold4Color = {r=r, g=g, b=b, a=a}
              ns.Resources.ClearAllResourceColorCurves()
              RefreshBar()
            end
          end,
          order = 33.9,
          width = 0.45,
          hidden = function()
            if IsIconMode() or collapsedSections.colorOptions then return true end
            if IsDurationBar() then return true end
            if not IsResourceBar() then return true end  -- Only show for resource bars
            local cfg = GetSelectedConfig()
            return not cfg or not cfg.display.colorCurveEnabled or not cfg.display.colorCurveThreshold4Enabled
          end
        },
        spthreshold5Enable = {
          type = "description",
          name = " ",
          width = "full",
          order = 33.99,
        },
        threshold5Enable = {
          type = "toggle",
          name = "At",
          get = function()
            local cfg = GetSelectedConfig()
            return cfg and cfg.display.colorCurveThreshold5Enabled
          end,
          set = function(info, value)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.colorCurveThreshold5Enabled = value
              ns.Resources.ClearAllResourceColorCurves()
              RefreshBar()
            end
          end,
          order = 34.0,
          width = 0.25,
          hidden = function()
            if IsIconMode() or collapsedSections.colorOptions then return true end
            if IsDurationBar() then return true end
            if not IsResourceBar() then return true end  -- Only show for resource bars
            local cfg = GetSelectedConfig()
            return not cfg or not cfg.display.colorCurveEnabled
          end
        },
        threshold5Min = {
          type = "input",
          dialogControl = "ArcUI_EditBox",
          name = "",
          get = function()
            local cfg = GetSelectedConfig()
            local v = cfg and cfg.display.colorCurveThreshold5Value
          if v == false then return "" end
          local set = cfg and cfg.display and cfg.display.colorCurveThreshold5Spells
          if v == nil and type(set) == "table" and next(set) then return "" end
          return tostring(v or 10)
          end,
          set = function(info, value)
            local cfg = GetSelectedConfig()
            if cfg then
              local num = tonumber(value)
              if num then
                cfg.display.colorCurveThreshold5Value = num
              elseif value == nil or value:trim() == "" then
                cfg.display.colorCurveThreshold5Value = false
              else
                cfg.display.colorCurveThreshold5Value = 10
              end
              ns.Resources.ClearAllResourceColorCurves()
              RefreshBar()
            end
          end,
          order = 34.1,
          width = 0.2,
          hidden = function()
            if IsIconMode() or collapsedSections.colorOptions then return true end
            if IsDurationBar() then return true end
            if not IsResourceBar() then return true end  -- Only show for resource bars
            local cfg = GetSelectedConfig()
            return not cfg or not cfg.display.colorCurveEnabled or not cfg.display.colorCurveThreshold5Enabled
          end
        },
        threshold5Spell = {
          type = "multiselect",
          dialogControl = "Dropdown",
          name = "Spell",
          desc = "Trigger this threshold at a spell's cost instead of a fixed number, so it "
              .. "follows talents and cost-reduction procs. Several can be selected: whichever "
              .. "the current build can cast prices the threshold.",
          order = 34.15,
          width = 1.15,
          values = function() return ZoneUtil.ZoneSpellChoices(GetSelectedConfig(), nil, "colorCurveThreshold5") end,
          get = function(_, key)
            local cfg = GetSelectedConfig()
            local set = cfg and cfg.display.colorCurveThreshold5Spells
            return type(set) == "table" and set[key] == true
          end,
          set = function(_, key, value)
            local cfg = GetSelectedConfig()
            if cfg then
              local set = cfg.display.colorCurveThreshold5Spells
              if type(set) ~= "table" then
                set = {}
                cfg.display.colorCurveThreshold5Spells = set
              end
              set[key] = value or nil
              local _, barNum = GetSelectedBarType()
              if barNum and ns.Resources and ns.Resources.ClearResourceColorCurve then
                ns.Resources.ClearResourceColorCurve(barNum)
              end
              RefreshBar()
            end
          end,
          hidden = function()
            if IsIconMode() or collapsedSections.colorOptions then return true end
            if IsDurationBar() then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            if not ZoneUtil.ResourceBarPowerType(cfg) then return true end
            return not cfg or not cfg.display.colorCurveEnabled
              or not cfg.display.colorCurveThreshold5Enabled
          end
        },
        threshold5Color = {
          type = "color",
          name = "Color",
          hasAlpha = true,
          get = function()
            local cfg = GetSelectedConfig()
            if cfg and cfg.display.colorCurveThreshold5Color then
                return SafeColor(cfg.display.colorCurveThreshold5Color, 0.5, 0, 0.5, 1)
            end
            return 0.5, 0, 0.5, 1  -- Purple default
          end,
          set = function(info, r, g, b, a)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.colorCurveThreshold5Color = {r=r, g=g, b=b, a=a}
              ns.Resources.ClearAllResourceColorCurves()
              RefreshBar()
            end
          end,
          order = 34.2,
          width = 0.45,
          hidden = function()
            if IsIconMode() or collapsedSections.colorOptions then return true end
            if IsDurationBar() then return true end
            if not IsResourceBar() then return true end  -- Only show for resource bars
            local cfg = GetSelectedConfig()
            return not cfg or not cfg.display.colorCurveEnabled or not cfg.display.colorCurveThreshold5Enabled
          end
        },
        },
      },
      
      -- ============================================================
      -- FRAGMENTED MODE COLORS (inside Color Options, after Style - resource bars only)
      -- ============================================================
      fragmentedColorHeader = {
        type = "description",
        name = "|cff888888Segment Colors (Ready):|r",
        order = 30.31,
        width = 0.7,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end  -- Only for resource bars
          local cfg = GetSelectedConfig()
          return not cfg or (cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons")
        end
      },
      -- "Set All" color picker - sets all segment colors at once
      fragColorAll = {
        type = "color",
        name = "All",
        desc = "Set all segment colors to the same color at once",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          -- Show barColor or spec default as the "all" preview
          if cfg and cfg.display.barColor then
            local c = cfg.display.barColor
            return c.r, c.g, c.b, c.a or 1
          end
          local dc = (ns.Resources.GetSpecAwareBarColor and ns.Resources.GetSpecAwareBarColor(cfg)) or (ns.Resources.GetSecondaryResourceDefaultColor and ns.Resources.GetSecondaryResourceDefaultColor()) or {r=0.5,g=0.5,b=0.5,a=1}; return dc.r, dc.g, dc.b, dc.a or 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            local color = {r=r, g=g, b=b, a=a}
            cfg.display.barColor = color
            if not cfg.display.fragmentedColors then cfg.display.fragmentedColors = {} end
            local maxVal = cfg.tracking.maxValue or cfg.tracking.maxStacks or 10
            for i = 1, maxVal do
              cfg.display.fragmentedColors[i] = {r=r, g=g, b=b, a=a}
            end
            RefreshBar()
          end
        end,
        order = 30.315,
        width = 0.4,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or (cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons") then return true end
          -- Hide when per-spec colors are active (spec colors replace "All")
          local sc = cfg.display.fragmentedSpecColors
          if sc and sc.enabled then return true end
          if sc == nil and cfg.tracking and cfg.tracking.secondaryType == "runes" then return true end
          return false
        end
      },
      -- Segment 1 color
      fragColor1 = {
        type = "color",
        name = "1",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.fragmentedColors and cfg.display.fragmentedColors[1] then
            local c = cfg.display.fragmentedColors[1]
            return c.r, c.g, c.b, c.a or 1
          end
          local dc = (ns.Resources.GetSpecAwareBarColor and ns.Resources.GetSpecAwareBarColor(cfg)) or (ns.Resources.GetSecondaryResourceDefaultColor and ns.Resources.GetSecondaryResourceDefaultColor()) or {r=0.5,g=0.5,b=0.5,a=1}; return dc.r, dc.g, dc.b, dc.a or 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.display.fragmentedColors then cfg.display.fragmentedColors = {} end
            cfg.display.fragmentedColors[1] = {r=r, g=g, b=b, a=a}
            RefreshBar()
            -- Delayed notify so Clear Overrides button appears (skipped during drag)
            C_Timer.After(0.1, function() if not ColorPickerFrame:IsVisible() then LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI") end end)
          end
        end,
        order = 30.32,
        width = 0.25,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end  -- Only for resource bars
          local cfg = GetSelectedConfig()
          return not cfg or (cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons")
        end
      },
      -- Segment 2 color
      fragColor2 = {
        type = "color",
        name = "2",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.fragmentedColors and cfg.display.fragmentedColors[2] then
            local c = cfg.display.fragmentedColors[2]
            return c.r, c.g, c.b, c.a or 1
          end
          local dc = (ns.Resources.GetSpecAwareBarColor and ns.Resources.GetSpecAwareBarColor(cfg)) or (ns.Resources.GetSecondaryResourceDefaultColor and ns.Resources.GetSecondaryResourceDefaultColor()) or {r=0.5,g=0.5,b=0.5,a=1}; return dc.r, dc.g, dc.b, dc.a or 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.display.fragmentedColors then cfg.display.fragmentedColors = {} end
            cfg.display.fragmentedColors[2] = {r=r, g=g, b=b, a=a}
            RefreshBar()
            -- Delayed notify so Clear Overrides button appears (skipped during drag)
            C_Timer.After(0.1, function() if not ColorPickerFrame:IsVisible() then LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI") end end)
          end
        end,
        order = 30.33,
        width = 0.25,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end  -- Only for resource bars
          local cfg = GetSelectedConfig()
          return not cfg or (cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons")
        end
      },
      -- Segment 3 color
      fragColor3 = {
        type = "color",
        name = "3",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.fragmentedColors and cfg.display.fragmentedColors[3] then
            local c = cfg.display.fragmentedColors[3]
            return c.r, c.g, c.b, c.a or 1
          end
          local dc = (ns.Resources.GetSpecAwareBarColor and ns.Resources.GetSpecAwareBarColor(cfg)) or (ns.Resources.GetSecondaryResourceDefaultColor and ns.Resources.GetSecondaryResourceDefaultColor()) or {r=0.5,g=0.5,b=0.5,a=1}; return dc.r, dc.g, dc.b, dc.a or 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.display.fragmentedColors then cfg.display.fragmentedColors = {} end
            cfg.display.fragmentedColors[3] = {r=r, g=g, b=b, a=a}
            RefreshBar()
            -- Delayed notify so Clear Overrides button appears (skipped during drag)
            C_Timer.After(0.1, function() if not ColorPickerFrame:IsVisible() then LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI") end end)
          end
        end,
        order = 30.34,
        width = 0.25,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end  -- Only for resource bars
          local cfg = GetSelectedConfig()
          return not cfg or (cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons")
        end
      },
      -- Segment 4 color
      fragColor4 = {
        type = "color",
        name = "4",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.fragmentedColors and cfg.display.fragmentedColors[4] then
            local c = cfg.display.fragmentedColors[4]
            return c.r, c.g, c.b, c.a or 1
          end
          local dc = (ns.Resources.GetSpecAwareBarColor and ns.Resources.GetSpecAwareBarColor(cfg)) or (ns.Resources.GetSecondaryResourceDefaultColor and ns.Resources.GetSecondaryResourceDefaultColor()) or {r=0.5,g=0.5,b=0.5,a=1}; return dc.r, dc.g, dc.b, dc.a or 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.display.fragmentedColors then cfg.display.fragmentedColors = {} end
            cfg.display.fragmentedColors[4] = {r=r, g=g, b=b, a=a}
            RefreshBar()
            -- Delayed notify so Clear Overrides button appears (skipped during drag)
            C_Timer.After(0.1, function() if not ColorPickerFrame:IsVisible() then LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI") end end)
          end
        end,
        order = 30.35,
        width = 0.25,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end  -- Only for resource bars
          local cfg = GetSelectedConfig()
          return not cfg or (cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons")
        end
      },
      -- Segment 5 color
      fragColor5 = {
        type = "color",
        name = "5",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.fragmentedColors and cfg.display.fragmentedColors[5] then
            local c = cfg.display.fragmentedColors[5]
            return c.r, c.g, c.b, c.a or 1
          end
          local dc = (ns.Resources.GetSpecAwareBarColor and ns.Resources.GetSpecAwareBarColor(cfg)) or (ns.Resources.GetSecondaryResourceDefaultColor and ns.Resources.GetSecondaryResourceDefaultColor()) or {r=0.5,g=0.5,b=0.5,a=1}; return dc.r, dc.g, dc.b, dc.a or 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.display.fragmentedColors then cfg.display.fragmentedColors = {} end
            cfg.display.fragmentedColors[5] = {r=r, g=g, b=b, a=a}
            RefreshBar()
            -- Delayed notify so Clear Overrides button appears (skipped during drag)
            C_Timer.After(0.1, function() if not ColorPickerFrame:IsVisible() then LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI") end end)
          end
        end,
        order = 30.36,
        width = 0.25,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end  -- Only for resource bars
          local cfg = GetSelectedConfig()
          if not cfg or (cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons") then return true end
          -- Only show 5th+ color when resource has 5+ max segments
          local maxVal = cfg.tracking.maxValue or cfg.tracking.maxStacks or 4
          return maxVal < 5
        end
      },
      -- Segment 6 color (DK only)
      fragColor6 = {
        type = "color",
        name = "6",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.fragmentedColors and cfg.display.fragmentedColors[6] then
            local c = cfg.display.fragmentedColors[6]
            return c.r, c.g, c.b, c.a or 1
          end
          local dc = (ns.Resources.GetSpecAwareBarColor and ns.Resources.GetSpecAwareBarColor(cfg)) or (ns.Resources.GetSecondaryResourceDefaultColor and ns.Resources.GetSecondaryResourceDefaultColor()) or {r=0.5,g=0.5,b=0.5,a=1}; return dc.r, dc.g, dc.b, dc.a or 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.display.fragmentedColors then cfg.display.fragmentedColors = {} end
            cfg.display.fragmentedColors[6] = {r=r, g=g, b=b, a=a}
            RefreshBar()
            -- Delayed notify so Clear Overrides button appears (skipped during drag)
            C_Timer.After(0.1, function() if not ColorPickerFrame:IsVisible() then LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI") end end)
          end
        end,
        order = 30.37,
        width = 0.25,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end  -- Only for resource bars
          local cfg = GetSelectedConfig()
          if not cfg or (cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons") then return true end
          -- Only show 6th color when resource has 6+ max segments
          local maxVal = cfg.tracking.maxValue or cfg.tracking.maxStacks or 4
          return maxVal < 6
        end
      },
      -- Segment 7 color
      fragColor7 = {
        type = "color",
        name = "7",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.fragmentedColors and cfg.display.fragmentedColors[7] then
            local c = cfg.display.fragmentedColors[7]
            return c.r, c.g, c.b, c.a or 1
          end
          local dc = (ns.Resources.GetSpecAwareBarColor and ns.Resources.GetSpecAwareBarColor(cfg)) or (ns.Resources.GetSecondaryResourceDefaultColor and ns.Resources.GetSecondaryResourceDefaultColor()) or {r=0.5,g=0.5,b=0.5,a=1}; return dc.r, dc.g, dc.b, dc.a or 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.display.fragmentedColors then cfg.display.fragmentedColors = {} end
            cfg.display.fragmentedColors[7] = {r=r, g=g, b=b, a=a}
            RefreshBar()
            C_Timer.After(0.1, function() if not ColorPickerFrame:IsVisible() then LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI") end end)
          end
        end,
        order = 30.371,
        width = 0.25,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or (cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons") then return true end
          local maxVal = cfg.tracking.maxValue or cfg.tracking.maxStacks or 4
          return maxVal < 7
        end
      },
      -- Segment 8 color
      fragColor8 = {
        type = "color",
        name = "8",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.fragmentedColors and cfg.display.fragmentedColors[8] then
            local c = cfg.display.fragmentedColors[8]
            return c.r, c.g, c.b, c.a or 1
          end
          local dc = (ns.Resources.GetSpecAwareBarColor and ns.Resources.GetSpecAwareBarColor(cfg)) or (ns.Resources.GetSecondaryResourceDefaultColor and ns.Resources.GetSecondaryResourceDefaultColor()) or {r=0.5,g=0.5,b=0.5,a=1}; return dc.r, dc.g, dc.b, dc.a or 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.display.fragmentedColors then cfg.display.fragmentedColors = {} end
            cfg.display.fragmentedColors[8] = {r=r, g=g, b=b, a=a}
            RefreshBar()
            C_Timer.After(0.1, function() if not ColorPickerFrame:IsVisible() then LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI") end end)
          end
        end,
        order = 30.372,
        width = 0.25,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or (cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons") then return true end
          local maxVal = cfg.tracking.maxValue or cfg.tracking.maxStacks or 4
          return maxVal < 8
        end
      },
      -- Segment 9 color
      fragColor9 = {
        type = "color",
        name = "9",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.fragmentedColors and cfg.display.fragmentedColors[9] then
            local c = cfg.display.fragmentedColors[9]
            return c.r, c.g, c.b, c.a or 1
          end
          local dc = (ns.Resources.GetSpecAwareBarColor and ns.Resources.GetSpecAwareBarColor(cfg)) or (ns.Resources.GetSecondaryResourceDefaultColor and ns.Resources.GetSecondaryResourceDefaultColor()) or {r=0.5,g=0.5,b=0.5,a=1}; return dc.r, dc.g, dc.b, dc.a or 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.display.fragmentedColors then cfg.display.fragmentedColors = {} end
            cfg.display.fragmentedColors[9] = {r=r, g=g, b=b, a=a}
            RefreshBar()
            C_Timer.After(0.1, function() if not ColorPickerFrame:IsVisible() then LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI") end end)
          end
        end,
        order = 30.373,
        width = 0.25,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or (cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons") then return true end
          local maxVal = cfg.tracking.maxValue or cfg.tracking.maxStacks or 4
          return maxVal < 9
        end
      },
      -- Segment 10 color (Maelstrom Weapon max)
      fragColor10 = {
        type = "color",
        name = "10",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.fragmentedColors and cfg.display.fragmentedColors[10] then
            local c = cfg.display.fragmentedColors[10]
            return c.r, c.g, c.b, c.a or 1
          end
          local dc = (ns.Resources.GetSpecAwareBarColor and ns.Resources.GetSpecAwareBarColor(cfg)) or (ns.Resources.GetSecondaryResourceDefaultColor and ns.Resources.GetSecondaryResourceDefaultColor()) or {r=0.5,g=0.5,b=0.5,a=1}; return dc.r, dc.g, dc.b, dc.a or 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.display.fragmentedColors then cfg.display.fragmentedColors = {} end
            cfg.display.fragmentedColors[10] = {r=r, g=g, b=b, a=a}
            RefreshBar()
            C_Timer.After(0.1, function() if not ColorPickerFrame:IsVisible() then LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI") end end)
          end
        end,
        order = 30.374,
        width = 0.25,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or (cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons") then return true end
          local maxVal = cfg.tracking.maxValue or cfg.tracking.maxStacks or 4
          return maxVal < 10
        end
      },
      fragmentedColorLineBreak = {
        type = "description",
        name = "",
        order = 30.38,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end  -- Only for resource bars
          local cfg = GetSelectedConfig()
          return not cfg or (cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons")
        end
      },
      smartChargingColor = {
        type = "toggle",
        name = "Auto Charging",
        desc = "Automatically derive the charging color by dimming each segment's ready color.\n\nWhen enabled, the charging color updates automatically when you change the 'All' color or per-segment colors.",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.smartChargingColor
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.smartChargingColor = value
            RefreshBarAndSwatches()
          end
        end,
        order = 30.38,
        width = 1.0,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or (cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons")
        end
      },
      fragmentedChargingColor = {
        type = "color",
        name = "Charging",
        desc = "Color for segments that are recharging (not yet ready)",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.fragmentedChargingColor then
            local c = cfg.display.fragmentedChargingColor
            return c.r, c.g, c.b, c.a or 1
          end
          return 0.4, 0.4, 0.4, 1  -- Default gray
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.fragmentedChargingColor = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 30.39,
        width = 0.7,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end  -- Only for resource bars
          local cfg = GetSelectedConfig()
          if not cfg then return true end
          if cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons" then return true end
          -- Hide manual picker when smart mode is on
          return cfg.display.smartChargingColor == true
        end
      },
      -- Animacharged (Echoing Reprimand) combo point color — shown on ALL display styles
      chargedComboColor = {
        type = "color",
        name = "Anima Charge",
        desc = "Color for Animacharged combo points (from Echoing Reprimand / Shadow Techniques procs). Applies in all display styles.",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.chargedComboColor then
            local c = cfg.display.chargedComboColor
            return c.r, c.g, c.b, c.a or 1
          end
          return 0.169, 0.733, 0.992, 1  -- Default blue
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.chargedComboColor = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 30.395,
        width = 0.7,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg then return true end
          -- Only show for combo point resources (all display styles)
          local secType = cfg.tracking and cfg.tracking.secondaryType
          return secType ~= "comboPoints"
        end
      },
      -- ============================================================
      -- PER-SPEC COLORS (DK runes auto-color by spec)
      -- ============================================================
      specColorToggle = {
        type = "toggle",
        name = "Per-Spec Colors",
        desc = "Bar color changes by specialization. Works in all display modes.\n\nIn fragmented/icons mode, replaces the 'All' base color. Per-segment overrides (1-6) still work on top.",
        get = function()
          local cfg = GetSelectedConfig()
          if not cfg then return false end
          local sc = cfg.display.fragmentedSpecColors
          if sc == nil and cfg.tracking and cfg.tracking.secondaryType == "runes" then return true end
          return sc and sc.enabled or false
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.display.fragmentedSpecColors then cfg.display.fragmentedSpecColors = {} end
            cfg.display.fragmentedSpecColors.enabled = value
            RefreshBar()
          end
        end,
        order = 30.397,
        width = 1.2,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg then return true end
          return cfg.tracking.secondaryType ~= "runes"
        end
      },
      specColorBlood = {
        type = "color", name = "Blood", desc = "Bar color in Blood spec (specID 250)", hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if not cfg then return 0.77, 0.12, 0.23, 1 end
          local sc = cfg.display.fragmentedSpecColors
          if sc and sc[250] then
            return sc[250].r, sc[250].g, sc[250].b, sc[250].a or 1
          end
          local dk = ns.Resources.DK_SPEC_DEFAULT_COLORS[250]
          return dk.r, dk.g, dk.b, dk.a
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if not cfg then return end
          if not cfg.display.fragmentedSpecColors then
            cfg.display.fragmentedSpecColors = { enabled = true }
          end
          cfg.display.fragmentedSpecColors[250] = {r=r, g=g, b=b, a=a}
          RefreshBar()
        end,
        order = 30.398, width = 0.45,
        hidden = function()
          if collapsedSections.colorOptions or not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or cfg.tracking.secondaryType ~= "runes" then return true end
          local sc = cfg.display.fragmentedSpecColors
          if sc == nil then return false end  -- Auto-enabled for runes: show pickers
          return not sc.enabled
        end
      },
      specColorFrost = {
        type = "color", name = "Frost", desc = "Bar color in Frost spec (specID 251)", hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if not cfg then return 0.2, 0.6, 1.0, 1 end
          local sc = cfg.display.fragmentedSpecColors
          if sc and sc[251] then
            return sc[251].r, sc[251].g, sc[251].b, sc[251].a or 1
          end
          local dk = ns.Resources.DK_SPEC_DEFAULT_COLORS[251]
          return dk.r, dk.g, dk.b, dk.a
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if not cfg then return end
          if not cfg.display.fragmentedSpecColors then
            cfg.display.fragmentedSpecColors = { enabled = true }
          end
          cfg.display.fragmentedSpecColors[251] = {r=r, g=g, b=b, a=a}
          RefreshBar()
        end,
        order = 30.399, width = 0.45,
        hidden = function()
          if collapsedSections.colorOptions or not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or cfg.tracking.secondaryType ~= "runes" then return true end
          local sc = cfg.display.fragmentedSpecColors
          if sc == nil then return false end
          return not sc.enabled
        end
      },
      specColorUnholy = {
        type = "color", name = "Unholy", desc = "Bar color in Unholy spec (specID 252)", hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if not cfg then return 0.0, 0.8, 0.2, 1 end
          local sc = cfg.display.fragmentedSpecColors
          if sc and sc[252] then
            return sc[252].r, sc[252].g, sc[252].b, sc[252].a or 1
          end
          local dk = ns.Resources.DK_SPEC_DEFAULT_COLORS[252]
          return dk.r, dk.g, dk.b, dk.a
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if not cfg then return end
          if not cfg.display.fragmentedSpecColors then
            cfg.display.fragmentedSpecColors = { enabled = true }
          end
          cfg.display.fragmentedSpecColors[252] = {r=r, g=g, b=b, a=a}
          RefreshBar()
        end,
        order = 30.3995, width = 0.45,
        hidden = function()
          if collapsedSections.colorOptions or not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or cfg.tracking.secondaryType ~= "runes" then return true end
          local sc = cfg.display.fragmentedSpecColors
          if sc == nil then return false end
          return not sc.enabled
        end
      },
      -- Clear segment color overrides button
      clearSegmentOverrides = {
        type = "execute",
        name = "Clear Segment Overrides",
        desc = "Clear all per-segment color overrides so they inherit from spec colors (or bar color).",
        func = function()
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.fragmentedColors = {}
            cfg.stackColors = nil
            RefreshBar()
            LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI")
          end
        end,
        order = 30.3996,
        width = 1.4,
        hidden = function()
          if collapsedSections.colorOptions or not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or (cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons") then return true end
          -- Only show if there are actual overrides set
          local fc = cfg.display.fragmentedColors
          if not fc then return true end
          for _ in pairs(fc) do return false end
          return true
        end
      },
      fragmentedShowSegmentText = {
        type = "toggle",
        name = "CD Text",
        desc = "Show cooldown text on each segment",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.fragmentedShowSegmentText
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.fragmentedShowSegmentText = value
            RefreshBar()
          end
        end,
        order = 30.391,
        width = 0.65,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end
          if HasCooldownSegments() then return true end  -- Use new unified section instead
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "fragmented"
        end
      },
      fragmentedTextSize = {
        type = "range",
        name = "Size",
        min = 4, max = 48, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.fragmentedTextSize or 10
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.fragmentedTextSize = value
            RefreshBar()
          end
        end,
        order = 30.392,
        width = 0.6,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() or HasCooldownSegments() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "fragmented" or not cfg.display.fragmentedShowSegmentText
        end
      },
      fragmentedTextOffsetX = {
        type = "range",
        name = "X",
        desc = "Horizontal offset for cooldown text",
        min = -50, max = 50, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.fragmentedTextOffsetX or 0
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.fragmentedTextOffsetX = value
            RefreshBar()
          end
        end,
        order = 30.3921,
        width = 0.45,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() or HasCooldownSegments() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "fragmented" or not cfg.display.fragmentedShowSegmentText
        end
      },
      fragmentedTextOffsetY = {
        type = "range",
        name = "Y",
        desc = "Vertical offset for cooldown text",
        min = -50, max = 50, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.fragmentedTextOffsetY or 0
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.fragmentedTextOffsetY = value
            RefreshBar()
          end
        end,
        order = 30.3922,
        width = 0.45,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() or HasCooldownSegments() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "fragmented" or not cfg.display.fragmentedShowSegmentText
        end
      },
      fragmentedEndBreak = {
        type = "description",
        name = "",
        order = 30.393,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end  -- Only for resource bars
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "fragmented"
        end
      },
      
      -- ============================================================
      -- ACTIVE COUNT COLORS (recolor active segments by count)
      -- Opt-in system: enable toggle + up to 3 conditions
      -- Works with Segmented, Fragmented, and Icons modes
      -- ============================================================
      enableActiveCountColors = {
        type = "toggle",
        name = "|cffffd700Active Count Colors|r",
        desc = "Recolor active/ready segments based on how many are currently active. E.g. turn all active segments yellow when you have 3+ combo points.",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.enableActiveCountColors
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.enableActiveCountColors = value
            -- Initialize default conditions if enabling for first time
            if value and not cfg.display.activeCountColors then
              local maxVal = cfg.tracking.maxValue or cfg.tracking.maxStacks or 10
              cfg.display.activeCountColors = {
                [1] = { from = 1, to = maxVal, color = ns.Resources and ns.Resources.GetSecondaryResourceDefaultColor and ns.Resources.GetSecondaryResourceDefaultColor() or {r=0.2, g=0.6, b=1, a=1} },
                [2] = { enabled = false, from = math.ceil(maxVal * 0.6), to = maxVal - 1, color = {r=1, g=0.8, b=0, a=1} },
                [3] = { enabled = false, from = maxVal, to = maxVal, color = {r=0, g=1, b=0, a=1} },
              }
            end
            RefreshBar()
          end
        end,
        order = 30.5,
        width = "full",
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or (cfg.display.thresholdMode ~= "perStack" and cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons")
        end
      },
      -- Condition 1: always present when enabled
      activeCount1Label = {
        type = "description",
        name = "|cffccccccCondition 1:|r",
        order = 30.51,
        width = 0.45,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.display.enableActiveCountColors then return true end
          return cfg.display.thresholdMode ~= "perStack" and cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons"
        end
      },
      activeCount1From = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "From",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.display.activeCountColors and cfg.display.activeCountColors[1] and cfg.display.activeCountColors[1].from or 1)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.display.activeCountColors then cfg.display.activeCountColors = {} end
            if not cfg.display.activeCountColors[1] then cfg.display.activeCountColors[1] = { from = 1, to = 99, color = {r=0.2, g=0.6, b=1, a=1} } end
            cfg.display.activeCountColors[1].from = tonumber(value) or 1
            RefreshBar()
          end
        end,
        order = 30.52,
        width = 0.25,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.display.enableActiveCountColors then return true end
          return cfg.display.thresholdMode ~= "perStack" and cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons"
        end
      },
      activeCount1To = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "To",
        get = function()
          local cfg = GetSelectedConfig()
          local maxVal = cfg and (cfg.tracking.maxValue or cfg.tracking.maxStacks or 10)
          return tostring(cfg and cfg.display.activeCountColors and cfg.display.activeCountColors[1] and cfg.display.activeCountColors[1].to or maxVal)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.display.activeCountColors then cfg.display.activeCountColors = {} end
            if not cfg.display.activeCountColors[1] then cfg.display.activeCountColors[1] = { from = 1, to = 99, color = {r=0.2, g=0.6, b=1, a=1} } end
            cfg.display.activeCountColors[1].to = tonumber(value) or 99
            RefreshBar()
          end
        end,
        order = 30.53,
        width = 0.25,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.display.enableActiveCountColors then return true end
          return cfg.display.thresholdMode ~= "perStack" and cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons"
        end
      },
      activeCount1Color = {
        type = "color",
        name = "Color",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.activeCountColors and cfg.display.activeCountColors[1] and cfg.display.activeCountColors[1].color then
            local c = cfg.display.activeCountColors[1].color
            return c.r, c.g, c.b, c.a or 1
          end
          return 0.2, 0.6, 1, 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.display.activeCountColors then cfg.display.activeCountColors = {} end
            if not cfg.display.activeCountColors[1] then cfg.display.activeCountColors[1] = { from = 1, to = 99 } end
            cfg.display.activeCountColors[1].color = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 30.54,
        width = 0.45,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.display.enableActiveCountColors then return true end
          return cfg.display.thresholdMode ~= "perStack" and cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons"
        end
      },
      -- Condition 2: optional
      activeCount2Enable = {
        type = "toggle",
        name = "Condition 2",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.activeCountColors and cfg.display.activeCountColors[2] and cfg.display.activeCountColors[2].enabled
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.display.activeCountColors then cfg.display.activeCountColors = {} end
            if not cfg.display.activeCountColors[2] then
              local maxVal = cfg.tracking.maxValue or cfg.tracking.maxStacks or 10
              cfg.display.activeCountColors[2] = { enabled = false, from = math.ceil(maxVal * 0.6), to = maxVal - 1, color = {r=1, g=0.8, b=0, a=1} }
            end
            cfg.display.activeCountColors[2].enabled = value
            RefreshBar()
          end
        end,
        order = 30.55,
        width = 1.0,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.display.enableActiveCountColors then return true end
          return cfg.display.thresholdMode ~= "perStack" and cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons"
        end
      },
      activeCount2From = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "From",
        get = function()
          local cfg = GetSelectedConfig()
          local maxVal = cfg and (cfg.tracking.maxValue or cfg.tracking.maxStacks or 10)
          return tostring(cfg and cfg.display.activeCountColors and cfg.display.activeCountColors[2] and cfg.display.activeCountColors[2].from or math.ceil(maxVal * 0.6))
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.activeCountColors and cfg.display.activeCountColors[2] then
            cfg.display.activeCountColors[2].from = tonumber(value) or 1
            RefreshBar()
          end
        end,
        order = 30.56,
        width = 0.25,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.display.enableActiveCountColors then return true end
          if cfg.display.thresholdMode ~= "perStack" and cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons" then return true end
          return not (cfg.display.activeCountColors and cfg.display.activeCountColors[2] and cfg.display.activeCountColors[2].enabled)
        end
      },
      activeCount2To = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "To",
        get = function()
          local cfg = GetSelectedConfig()
          local maxVal = cfg and (cfg.tracking.maxValue or cfg.tracking.maxStacks or 10)
          return tostring(cfg and cfg.display.activeCountColors and cfg.display.activeCountColors[2] and cfg.display.activeCountColors[2].to or maxVal)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.activeCountColors and cfg.display.activeCountColors[2] then
            cfg.display.activeCountColors[2].to = tonumber(value) or 99
            RefreshBar()
          end
        end,
        order = 30.57,
        width = 0.25,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.display.enableActiveCountColors then return true end
          if cfg.display.thresholdMode ~= "perStack" and cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons" then return true end
          return not (cfg.display.activeCountColors and cfg.display.activeCountColors[2] and cfg.display.activeCountColors[2].enabled)
        end
      },
      activeCount2Color = {
        type = "color",
        name = "Color",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.activeCountColors and cfg.display.activeCountColors[2] and cfg.display.activeCountColors[2].color then
            local c = cfg.display.activeCountColors[2].color
            return c.r, c.g, c.b, c.a or 1
          end
          return 1, 0.8, 0, 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.display.activeCountColors then cfg.display.activeCountColors = {} end
            if not cfg.display.activeCountColors[2] then cfg.display.activeCountColors[2] = { enabled = true, from = 1, to = 99 } end
            cfg.display.activeCountColors[2].color = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 30.58,
        width = 0.45,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.display.enableActiveCountColors then return true end
          if cfg.display.thresholdMode ~= "perStack" and cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons" then return true end
          return not (cfg.display.activeCountColors and cfg.display.activeCountColors[2] and cfg.display.activeCountColors[2].enabled)
        end
      },
      -- Condition 3: optional
      activeCount3Enable = {
        type = "toggle",
        name = "Condition 3",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.activeCountColors and cfg.display.activeCountColors[3] and cfg.display.activeCountColors[3].enabled
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.display.activeCountColors then cfg.display.activeCountColors = {} end
            if not cfg.display.activeCountColors[3] then
              local maxVal = cfg.tracking.maxValue or cfg.tracking.maxStacks or 10
              cfg.display.activeCountColors[3] = { enabled = false, from = maxVal, to = maxVal, color = {r=0, g=1, b=0, a=1} }
            end
            cfg.display.activeCountColors[3].enabled = value
            RefreshBar()
          end
        end,
        order = 30.59,
        width = 1.0,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.display.enableActiveCountColors then return true end
          return cfg.display.thresholdMode ~= "perStack" and cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons"
        end
      },
      activeCount3From = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "From",
        get = function()
          local cfg = GetSelectedConfig()
          local maxVal = cfg and (cfg.tracking.maxValue or cfg.tracking.maxStacks or 10)
          return tostring(cfg and cfg.display.activeCountColors and cfg.display.activeCountColors[3] and cfg.display.activeCountColors[3].from or maxVal)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.activeCountColors and cfg.display.activeCountColors[3] then
            cfg.display.activeCountColors[3].from = tonumber(value) or 1
            RefreshBar()
          end
        end,
        order = 30.591,
        width = 0.25,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.display.enableActiveCountColors then return true end
          if cfg.display.thresholdMode ~= "perStack" and cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons" then return true end
          return not (cfg.display.activeCountColors and cfg.display.activeCountColors[3] and cfg.display.activeCountColors[3].enabled)
        end
      },
      activeCount3To = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "To",
        get = function()
          local cfg = GetSelectedConfig()
          local maxVal = cfg and (cfg.tracking.maxValue or cfg.tracking.maxStacks or 10)
          return tostring(cfg and cfg.display.activeCountColors and cfg.display.activeCountColors[3] and cfg.display.activeCountColors[3].to or maxVal)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.activeCountColors and cfg.display.activeCountColors[3] then
            cfg.display.activeCountColors[3].to = tonumber(value) or 99
            RefreshBar()
          end
        end,
        order = 30.592,
        width = 0.25,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.display.enableActiveCountColors then return true end
          if cfg.display.thresholdMode ~= "perStack" and cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons" then return true end
          return not (cfg.display.activeCountColors and cfg.display.activeCountColors[3] and cfg.display.activeCountColors[3].enabled)
        end
      },
      activeCount3Color = {
        type = "color",
        name = "Color",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.activeCountColors and cfg.display.activeCountColors[3] and cfg.display.activeCountColors[3].color then
            local c = cfg.display.activeCountColors[3].color
            return c.r, c.g, c.b, c.a or 1
          end
          return 0, 1, 0, 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.display.activeCountColors then cfg.display.activeCountColors = {} end
            if not cfg.display.activeCountColors[3] then cfg.display.activeCountColors[3] = { enabled = true, from = 1, to = 99 } end
            cfg.display.activeCountColors[3].color = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 30.593,
        width = 0.45,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.display.enableActiveCountColors then return true end
          if cfg.display.thresholdMode ~= "perStack" and cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons" then return true end
          return not (cfg.display.activeCountColors and cfg.display.activeCountColors[3] and cfg.display.activeCountColors[3].enabled)
        end
      },
      activeCountEndBreak = {
        type = "description",
        name = "",
        order = 30.599,
        hidden = function()
          if collapsedSections.colorOptions then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.display.enableActiveCountColors then return true end
          return cfg.display.thresholdMode ~= "perStack" and cfg.display.thresholdMode ~= "fragmented" and cfg.display.thresholdMode ~= "icons"
        end
      },
      
      -- ============================================================
      -- DURATION BAR THRESHOLDS (only for duration mode bars)
      durationThresholdHeader = {
        type = "description",
        name = "\n",
        order = 33.7,
        hidden = function()
          if not IsDurationBar() then return true end
          if IsIconMode() then return true end
          if collapsedSections.colorOptions then return true end
          return false
        end
      },
      
      -- ColorCurve Enable Toggle
      durationColorCurveEnabled = {
        type = "toggle",
        name = "Conditional Color",
        desc = "Change bar color based on remaining time. 100% uses Base Bar Color.\n\n|cffff9900Note:|r Enabling this disables gradient effect (WoW API limitation).\n\n|cffff8800Not available while CDM Timer Mirror is on: conditional colors are drawn by the aura engine, which mirror bars bypass (the mirror repeats the Cooldown Manager's own timer instead).|r",
        disabled = IsMirrorBar,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.durationColorCurveEnabled
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationColorCurveEnabled = value
            ClearSelectedBarColorCurve()
            RefreshBar()
          end
        end,
        order = 33.72,
        width = 1.4,
        hidden = function()
          if not IsDurationBar() then return true end
          if IsIconMode() then return true end
          if collapsedSections.colorOptions then return true end
          return false
        end
      },
      durationColorCurveNote121 = {
        type = "description",
        name = "|cff888888Seconds thresholds need Max Duration set to the aura's real length; percentages always match.|r",
        fontSize = "small",
        order = 33.721,
        hidden = function()
          if not IsDurationBar() then return true end
          if IsIconMode() then return true end
          if collapsedSections.colorOptions then return true end
          if not (ns.API and ns.API.IS_121) then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.durationColorCurveEnabled and cfg.display.durationThresholdAsSeconds)
        end
      },
      durationColorCurveMirrorNote = {
        type = "description",
        name = "|cffff8800This bar uses CDM Timer Mirror, so the settings below have no effect: the mirror repeats the Cooldown Manager's own timer and bypasses the aura engine that draws conditional colors.|r",
        fontSize = "small",
        order = 33.722, width = "full",
        hidden = function()
          if not IsDurationBar() then return true end
          if IsIconMode() then return true end
          if collapsedSections.colorOptions then return true end
          if not IsMirrorBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.durationColorCurveEnabled)
        end
      },

      -- As % vs Seconds toggle
      durationThresholdAsSeconds = {
        type = "toggle",
        name = "As Sec",
        desc = "Interpret threshold values as seconds instead of percentages",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.durationThresholdAsSeconds
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationThresholdAsSeconds = value
            ClearSelectedBarColorCurve()
            RefreshBar()
          end
        end,
        order = 33.73,
        width = 0.6,
        hidden = function()
          if not IsDurationBar() then return true end
          if IsIconMode() then return true end
          if collapsedSections.colorOptions then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.durationColorCurveEnabled)
        end
      },
      
      -- Max Duration Input (only shown when As Sec is enabled)
      durationThresholdMaxDuration = {
        type = "input",
        name = "Max",
        desc = "Maximum duration in seconds (required for seconds mode)",
        dialogControl = "ArcUI_EditBox",
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.durationThresholdMaxDuration and cfg.display.durationThresholdMaxDuration > 0 then
            return tostring(cfg.display.durationThresholdMaxDuration)
          end
          return ""
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            local num = tonumber(value)
            cfg.display.durationThresholdMaxDuration = num and num > 0 and num or nil
            ClearSelectedBarColorCurve()
            RefreshBar()
          end
        end,
        order = 33.74,
        width = 0.35,
        hidden = function()
          if not IsDurationBar() then return true end
          if IsIconMode() then return true end
          if collapsedSections.colorOptions then return true end
          local cfg = GetSelectedConfig()
          if not (cfg and cfg.display.durationColorCurveEnabled) then return true end
          return not cfg.display.durationThresholdAsSeconds
        end
      },
      
      durationThresholdLineBreak1 = {
        type = "description",
        name = "",
        order = 33.75,
        hidden = function()
          if not IsDurationBar() then return true end
          if IsIconMode() then return true end
          if collapsedSections.colorOptions then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.durationColorCurveEnabled)
        end
      },
      
      -- Threshold 2
      durationThreshold2Enable = {
        type = "toggle",
        name = "At",
        desc = "Enable threshold 2",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.durationThreshold2Enabled
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationThreshold2Enabled = value
            ClearSelectedBarColorCurve()
            RefreshBar()
          end
        end,
        order = 33.90,
        width = 0.25,
        hidden = function()
          if not IsDurationBar() then return true end
          if IsIconMode() then return true end
          if collapsedSections.colorOptions then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.durationColorCurveEnabled)
        end
      },
      durationThreshold2Value = {
        type = "input",
        name = "",
        desc = "Trigger this color when remaining time falls below this value",
        dialogControl = "ArcUI_EditBox",
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.durationThreshold2Value then
            return tostring(cfg.display.durationThreshold2Value)
          end
          return "75"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationThreshold2Value = tonumber(value) or 75
            ClearSelectedBarColorCurve()
            RefreshBar()
          end
        end,
        order = 33.91,
        width = 0.2,
        hidden = function()
          if not IsDurationBar() then return true end
          if IsIconMode() then return true end
          if collapsedSections.colorOptions then return true end
          local cfg = GetSelectedConfig()
          if not (cfg and cfg.display.durationColorCurveEnabled) then return true end
          return not cfg.display.durationThreshold2Enabled
        end
      },
      durationThreshold2Color = {
        type = "color",
        name = "Color",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.durationThreshold2Color then
            local c = cfg.display.durationThreshold2Color
            return c.r, c.g, c.b, c.a or 1
          end
          return 0.8, 0.8, 0, 1  -- Default yellow
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationThreshold2Color = {r=r, g=g, b=b, a=a}
            ClearSelectedBarColorCurve()
            RefreshBar()
          end
        end,
        order = 33.92,
        width = 0.45,
        hidden = function()
          if not IsDurationBar() then return true end
          if IsIconMode() then return true end
          if collapsedSections.colorOptions then return true end
          local cfg = GetSelectedConfig()
          if not (cfg and cfg.display.durationColorCurveEnabled) then return true end
          return not cfg.display.durationThreshold2Enabled
        end
      },
      
      -- Threshold 3
      durationThreshold3Enable = {
        type = "toggle",
        name = "At",
        desc = "Enable threshold 3",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.durationThreshold3Enabled
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationThreshold3Enabled = value
            ClearSelectedBarColorCurve()
            RefreshBar()
          end
        end,
        order = 34.00,
        width = 0.25,
        hidden = function()
          if not IsDurationBar() then return true end
          if IsIconMode() then return true end
          if collapsedSections.colorOptions then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.durationColorCurveEnabled)
        end
      },
      durationThreshold3Value = {
        type = "input",
        name = "",
        desc = "Trigger this color when remaining time falls below this value",
        dialogControl = "ArcUI_EditBox",
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.durationThreshold3Value then
            return tostring(cfg.display.durationThreshold3Value)
          end
          return "50"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationThreshold3Value = tonumber(value) or 50
            ClearSelectedBarColorCurve()
            RefreshBar()
          end
        end,
        order = 34.01,
        width = 0.2,
        hidden = function()
          if not IsDurationBar() then return true end
          if IsIconMode() then return true end
          if collapsedSections.colorOptions then return true end
          local cfg = GetSelectedConfig()
          if not (cfg and cfg.display.durationColorCurveEnabled) then return true end
          return not cfg.display.durationThreshold3Enabled
        end
      },
      durationThreshold3Color = {
        type = "color",
        name = "Color",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.durationThreshold3Color then
            local c = cfg.display.durationThreshold3Color
            return c.r, c.g, c.b, c.a or 1
          end
          return 1, 0.5, 0, 1  -- Default orange
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationThreshold3Color = {r=r, g=g, b=b, a=a}
            ClearSelectedBarColorCurve()
            RefreshBar()
          end
        end,
        order = 34.02,
        width = 0.45,
        hidden = function()
          if not IsDurationBar() then return true end
          if IsIconMode() then return true end
          if collapsedSections.colorOptions then return true end
          local cfg = GetSelectedConfig()
          if not (cfg and cfg.display.durationColorCurveEnabled) then return true end
          return not cfg.display.durationThreshold3Enabled
        end
      },
      
      -- Threshold 4
      durationThreshold4Enable = {
        type = "toggle",
        name = "At",
        desc = "Enable threshold 4",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.durationThreshold4Enabled
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationThreshold4Enabled = value
            ClearSelectedBarColorCurve()
            RefreshBar()
          end
        end,
        order = 34.10,
        width = 0.25,
        hidden = function()
          if not IsDurationBar() then return true end
          if IsIconMode() then return true end
          if collapsedSections.colorOptions then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.durationColorCurveEnabled)
        end
      },
      durationThreshold4Value = {
        type = "input",
        name = "",
        desc = "Trigger this color when remaining time falls below this value",
        dialogControl = "ArcUI_EditBox",
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.durationThreshold4Value then
            return tostring(cfg.display.durationThreshold4Value)
          end
          return "25"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationThreshold4Value = tonumber(value) or 25
            ClearSelectedBarColorCurve()
            RefreshBar()
          end
        end,
        order = 34.11,
        width = 0.2,
        hidden = function()
          if not IsDurationBar() then return true end
          if IsIconMode() then return true end
          if collapsedSections.colorOptions then return true end
          local cfg = GetSelectedConfig()
          if not (cfg and cfg.display.durationColorCurveEnabled) then return true end
          return not cfg.display.durationThreshold4Enabled
        end
      },
      durationThreshold4Color = {
        type = "color",
        name = "Color",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.durationThreshold4Color then
            local c = cfg.display.durationThreshold4Color
            return c.r, c.g, c.b, c.a or 1
          end
          return 1, 0.3, 0, 1  -- Default red-orange
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationThreshold4Color = {r=r, g=g, b=b, a=a}
            ClearSelectedBarColorCurve()
            RefreshBar()
          end
        end,
        order = 34.12,
        width = 0.45,
        hidden = function()
          if not IsDurationBar() then return true end
          if IsIconMode() then return true end
          if collapsedSections.colorOptions then return true end
          local cfg = GetSelectedConfig()
          if not (cfg and cfg.display.durationColorCurveEnabled) then return true end
          return not cfg.display.durationThreshold4Enabled
        end
      },
      
      -- Threshold 5 (lowest - critical)
      durationThreshold5Enable = {
        type = "toggle",
        name = "At",
        desc = "Enable threshold 5 (critical)",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.durationThreshold5Enabled
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationThreshold5Enabled = value
            ClearSelectedBarColorCurve()
            RefreshBar()
          end
        end,
        order = 34.20,
        width = 0.25,
        hidden = function()
          if not IsDurationBar() then return true end
          if IsIconMode() then return true end
          if collapsedSections.colorOptions then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.durationColorCurveEnabled)
        end
      },
      durationThreshold5Value = {
        type = "input",
        name = "",
        desc = "Trigger this color when remaining time falls below this value (critical)",
        dialogControl = "ArcUI_EditBox",
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.durationThreshold5Value then
            return tostring(cfg.display.durationThreshold5Value)
          end
          return "10"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationThreshold5Value = tonumber(value) or 10
            ClearSelectedBarColorCurve()
            RefreshBar()
          end
        end,
        order = 34.21,
        width = 0.2,
        hidden = function()
          if not IsDurationBar() then return true end
          if IsIconMode() then return true end
          if collapsedSections.colorOptions then return true end
          local cfg = GetSelectedConfig()
          if not (cfg and cfg.display.durationColorCurveEnabled) then return true end
          return not cfg.display.durationThreshold5Enabled
        end
      },
      durationThreshold5Color = {
        type = "color",
        name = "Color",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.durationThreshold5Color then
            local c = cfg.display.durationThreshold5Color
            return c.r, c.g, c.b, c.a or 1
          end
          return 1, 0, 0, 1  -- Default red
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationThreshold5Color = {r=r, g=g, b=b, a=a}
            ClearSelectedBarColorCurve()
            RefreshBar()
          end
        end,
        order = 34.22,
        width = 0.45,
        hidden = function()
          if not IsDurationBar() then return true end
          if IsIconMode() then return true end
          if collapsedSections.colorOptions then return true end
          local cfg = GetSelectedConfig()
          if not (cfg and cfg.display.durationColorCurveEnabled) then return true end
          return not cfg.display.durationThreshold5Enabled
        end
      },
      
      -- OLD DURATION THRESHOLDS (Removed - keeping for reference)
      -- Duration Threshold 2 (DISABLED)
      durThreshold2Enable = {
        type = "toggle",
        name = "When <=",
        desc = "Change color when time remaining is at or below this value",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.thresholds and cfg.thresholds[2] and cfg.thresholds[2].enabled
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.thresholds then cfg.thresholds = {} end
            if not cfg.thresholds[2] then cfg.thresholds[2] = { enabled = false, minValue = 10, color = {r=1, g=1, b=0, a=1} } end
            cfg.thresholds[2].enabled = value
            UpdateBar()
          end
        end,
        order = 33.72,
        width = 0.65,
        hidden = function()
          return true  -- Duration thresholds removed
        end
      },
      durThreshold2Value = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "",
        desc = "Time in seconds",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.thresholds and cfg.thresholds[2] and cfg.thresholds[2].minValue or 10)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg and cfg.thresholds and cfg.thresholds[2] then
            cfg.thresholds[2].minValue = tonumber(value) or 10
            UpdateBar()
          end
        end,
        order = 33.74,
        width = 0.2,
        hidden = function() return true end  -- Duration thresholds removed
      },
      durThreshold2Sec = {
        type = "description",
        name = "sec",
        order = 33.75,
        width = 0.15,
        hidden = function() return true end  -- Duration thresholds removed
      },
      durThreshold2Color = {
        type = "color",
        name = "",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.thresholds and cfg.thresholds[2] and cfg.thresholds[2].color then
            local c = cfg.thresholds[2].color
            return c.r, c.g, c.b, c.a or 1
          end
          return 1, 1, 0, 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg and cfg.thresholds and cfg.thresholds[2] then
            cfg.thresholds[2].color = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 33.76,
        width = 0.25,
        hidden = function() return true end  -- Duration thresholds removed
      },
      
      -- Duration Threshold 3
      durThreshold3Enable = {
        type = "toggle",
        name = "When <=",
        desc = "Change color when time remaining is at or below this value (higher priority)",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.thresholds and cfg.thresholds[3] and cfg.thresholds[3].enabled
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.thresholds then cfg.thresholds = {} end
            if not cfg.thresholds[3] then cfg.thresholds[3] = { enabled = false, minValue = 5, color = {r=1, g=0, b=0, a=1} } end
            cfg.thresholds[3].enabled = value
            UpdateBar()
          end
        end,
        order = 33.77,
        width = 0.65,
        hidden = function() return true end  -- Duration thresholds removed
      },
      durThreshold3Value = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "",
        desc = "Time in seconds",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.thresholds and cfg.thresholds[3] and cfg.thresholds[3].minValue or 5)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg and cfg.thresholds and cfg.thresholds[3] then
            cfg.thresholds[3].minValue = tonumber(value) or 5
            UpdateBar()
          end
        end,
        order = 33.79,
        width = 0.2,
        hidden = function() return true end  -- Duration thresholds removed
      },
      durThreshold3Sec = {
        type = "description",
        name = "sec",
        order = 33.791,
        width = 0.15,
        hidden = function() return true end  -- Duration thresholds removed
      },
      durThreshold3Color = {
        type = "color",
        name = "",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.thresholds and cfg.thresholds[3] and cfg.thresholds[3].color then
            local c = cfg.thresholds[3].color
            return c.r, c.g, c.b, c.a or 1
          end
          return 1, 0, 0, 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg and cfg.thresholds and cfg.thresholds[3] then
            cfg.thresholds[3].color = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 33.792,
        width = 0.25,
        hidden = function() return true end  -- Duration thresholds removed
      },
      
      -- COLOR RANGES (segmented)
      colorRangesHeader = {
        type = "description",
        name = "|cffffd700Color Ranges|r |cff888888(color by stack range)|r",
        order = 34,
        hidden = function()
          if IsIconMode() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "perStack"
        end
      },
      range1Label = {
        type = "description",
        name = "Range 1:",
        order = 34.1,
        width = 0.45,
        hidden = function()
          if IsIconMode() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "perStack"
        end
      },
      range1From = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "From",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.colorRanges and cfg.colorRanges[1] and cfg.colorRanges[1].from or 1)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.colorRanges then cfg.colorRanges = {} end
            if not cfg.colorRanges[1] then cfg.colorRanges[1] = { from = 1, to = 4, color = {r=0, g=0.5, b=1, a=1} } end
            cfg.colorRanges[1].from = tonumber(value) or 1
            ApplyColorRanges(cfg)
            UpdateBar()
          end
        end,
        order = 34.11,
        width = 0.25,
        hidden = function()
          if IsIconMode() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "perStack"
        end
      },
      range1To = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "To",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.colorRanges and cfg.colorRanges[1] and cfg.colorRanges[1].to or 4)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.colorRanges then cfg.colorRanges = {} end
            if not cfg.colorRanges[1] then cfg.colorRanges[1] = { from = 1, to = 4, color = {r=0, g=0.5, b=1, a=1} } end
            cfg.colorRanges[1].to = tonumber(value) or 4
            ApplyColorRanges(cfg)
            UpdateBar()
          end
        end,
        order = 34.12,
        width = 0.2,
        hidden = function()
          if IsIconMode() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "perStack"
        end
      },
      range1Color = {
        type = "color",
        name = "",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.colorRanges and cfg.colorRanges[1] and cfg.colorRanges[1].color then
            local c = cfg.colorRanges[1].color
            return c.r, c.g, c.b, c.a or 1
          end
          return 0, 0.5, 1, 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.colorRanges then cfg.colorRanges = {} end
            if not cfg.colorRanges[1] then cfg.colorRanges[1] = { from = 1, to = 4, color = {r=0, g=0.5, b=1, a=1} } end
            cfg.colorRanges[1].color = {r=r, g=g, b=b, a=a}
            ApplyColorRanges(cfg)
            RefreshBar()
          end
        end,
        order = 34.13,
        width = 0.25,
        hidden = function()
          if IsIconMode() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "perStack"
        end
      },
      range2Enable = {
        type = "toggle",
        name = "Range 2:",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.colorRanges and cfg.colorRanges[2] and cfg.colorRanges[2].enabled
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.colorRanges then cfg.colorRanges = {} end
            if not cfg.colorRanges[2] then cfg.colorRanges[2] = { enabled = false, from = 5, to = 8, color = {r=1, g=1, b=0, a=1} } end
            cfg.colorRanges[2].enabled = value
            ApplyColorRanges(cfg)
            UpdateBar()
          end
        end,
        order = 34.2,
        width = 0.7,
        hidden = function()
          if IsIconMode() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "perStack"
        end
      },
      range2From = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "From",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.colorRanges and cfg.colorRanges[2] and cfg.colorRanges[2].from or 5)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg and cfg.colorRanges and cfg.colorRanges[2] then
            cfg.colorRanges[2].from = tonumber(value) or 5
            ApplyColorRanges(cfg)
            UpdateBar()
          end
        end,
        order = 34.21,
        width = 0.25,
        hidden = function()
          if IsIconMode() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "perStack" or not (cfg.colorRanges and cfg.colorRanges[2] and cfg.colorRanges[2].enabled)
        end
      },
      range2To = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "To",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.colorRanges and cfg.colorRanges[2] and cfg.colorRanges[2].to or 8)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg and cfg.colorRanges and cfg.colorRanges[2] then
            cfg.colorRanges[2].to = tonumber(value) or 8
            ApplyColorRanges(cfg)
            UpdateBar()
          end
        end,
        order = 34.22,
        width = 0.2,
        hidden = function()
          if IsIconMode() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "perStack" or not (cfg.colorRanges and cfg.colorRanges[2] and cfg.colorRanges[2].enabled)
        end
      },
      range2Color = {
        type = "color",
        name = "",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.colorRanges and cfg.colorRanges[2] and cfg.colorRanges[2].color then
            local c = cfg.colorRanges[2].color
            return c.r, c.g, c.b, c.a or 1
          end
          return 1, 1, 0, 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg and cfg.colorRanges and cfg.colorRanges[2] then
            cfg.colorRanges[2].color = {r=r, g=g, b=b, a=a}
            ApplyColorRanges(cfg)
            RefreshBar()
          end
        end,
        order = 34.23,
        width = 0.25,
        hidden = function()
          if IsIconMode() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "perStack" or not (cfg.colorRanges and cfg.colorRanges[2] and cfg.colorRanges[2].enabled)
        end
      },
      range3Enable = {
        type = "toggle",
        name = "Range 3:",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.colorRanges and cfg.colorRanges[3] and cfg.colorRanges[3].enabled
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.colorRanges then cfg.colorRanges = {} end
            if not cfg.colorRanges[3] then cfg.colorRanges[3] = { enabled = false, from = 9, to = 12, color = {r=0, g=1, b=0, a=1} } end
            cfg.colorRanges[3].enabled = value
            ApplyColorRanges(cfg)
            UpdateBar()
          end
        end,
        order = 34.3,
        width = 0.7,
        hidden = function()
          if IsIconMode() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "perStack"
        end
      },
      range3From = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "From",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.colorRanges and cfg.colorRanges[3] and cfg.colorRanges[3].from or 9)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg and cfg.colorRanges and cfg.colorRanges[3] then
            cfg.colorRanges[3].from = tonumber(value) or 9
            ApplyColorRanges(cfg)
            UpdateBar()
          end
        end,
        order = 34.31,
        width = 0.25,
        hidden = function()
          if IsIconMode() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "perStack" or not (cfg.colorRanges and cfg.colorRanges[3] and cfg.colorRanges[3].enabled)
        end
      },
      range3To = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "To",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.colorRanges and cfg.colorRanges[3] and cfg.colorRanges[3].to or 12)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg and cfg.colorRanges and cfg.colorRanges[3] then
            cfg.colorRanges[3].to = tonumber(value) or 12
            ApplyColorRanges(cfg)
            UpdateBar()
          end
        end,
        order = 34.32,
        width = 0.2,
        hidden = function()
          if IsIconMode() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "perStack" or not (cfg.colorRanges and cfg.colorRanges[3] and cfg.colorRanges[3].enabled)
        end
      },
      range3Color = {
        type = "color",
        name = "",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.colorRanges and cfg.colorRanges[3] and cfg.colorRanges[3].color then
            local c = cfg.colorRanges[3].color
            return c.r, c.g, c.b, c.a or 1
          end
          return 0, 1, 0, 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg and cfg.colorRanges and cfg.colorRanges[3] then
            cfg.colorRanges[3].color = {r=r, g=g, b=b, a=a}
            ApplyColorRanges(cfg)
            RefreshBar()
          end
        end,
        order = 34.33,
        width = 0.25,
        hidden = function()
          if IsIconMode() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "perStack" or not (cfg.colorRanges and cfg.colorRanges[3] and cfg.colorRanges[3].enabled)
        end
      },
      
      -- PER STACK OVERRIDE
      perStackHeader = {
        type = "description",
        name = "|cffffd700Per Stack Override|r |cff888888(override individual stack colors)|r",
        order = 35,
        hidden = function()
          if IsIconMode() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "perStack"
        end
      },
      perStackSelector = {
        type = "select",
        name = "Stack #",
        style = "dropdown",
        values = function()
          local cfg = GetSelectedConfig()
          local maxStacks = cfg and cfg.tracking.maxStacks or 10
          local values = {}
          for i = 1, maxStacks do
            values[i] = tostring(i)
          end
          return values
        end,
        get = function()
          return ns.selectedPerStack or 1
        end,
        set = function(info, value)
          ns.selectedPerStack = value
        end,
        order = 35.1,
        width = 0.6,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "perStack"
        end
      },
      perStackColor = {
        type = "color",
        name = "Color",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          local stackNum = ns.selectedPerStack or 1
          if cfg and cfg.stackColors and cfg.stackColors[stackNum] then
            local c = cfg.stackColors[stackNum]
            return c.r, c.g, c.b, c.a or 1
          end
          return 0, 0.5, 1, 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            local stackNum = ns.selectedPerStack or 1
            if not cfg.stackColors then cfg.stackColors = {} end
            cfg.stackColors[stackNum] = {r=r, g=g, b=b, a=a}
            UpdateBar()
          end
        end,
        order = 35.2,
        width = 0.45,
        hidden = function()
          if IsIconMode() or collapsedSections.colorOptions then return true end
          local cfg = GetSelectedConfig()
          return not cfg or cfg.display.thresholdMode ~= "perStack"
        end
      },
      
      -- ============================================================
      -- BACKGROUND (collapsible)
      -- ============================================================
      backgroundHeader = {
        type = "toggle",
        name = "Background",
        desc = "Click to expand/collapse",
        dialogControl = "CollapsibleHeader",
        get = function() return not collapsedSections.background end,
        set = function(info, value) collapsedSections.background = not value end,
        order = 40,
        width = "full",
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() end
      },
      
      -- FRAME BACKGROUND
      showBackground = {
        type = "toggle",
        name = "Show Frame Background",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.showBackground
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.showBackground = value
            RefreshBar()
          end
        end,
        order = 41,
        width = "full",
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() or collapsedSections.background end
      },
      backgroundTexture = {
        type = "select",
        dialogControl = "LSM30_Background",
        name = "Texture",
        values = GetBackgroundTextures,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.backgroundTexture or "Solid"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.backgroundTexture = value
            RefreshBar()
          end
        end,
        order = 41.1,
        width = 1.0,
        hidden = function()
          if IsIconMode() or collapsedSections.background then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showBackground)
        end
      },
      backgroundColor = {
        type = "color",
        name = "Color",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.backgroundColor then
            local c = cfg.display.backgroundColor
            return c.r, c.g, c.b, c.a
          end
          return 0, 0, 0, 0.5
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.backgroundColor = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 41.2,
        width = 0.5,
        hidden = function()
          if IsIconMode() or collapsedSections.background then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showBackground)
        end
      },
      -- Per-side fill inset (aura bars only): insets the fill texture from each edge so
      -- custom fill textures need no baked-in transparent margins. Background stays full-size.
      fillInsetHeader = {
        type = "description",
        name = "|cffffd100Fill Inset|r  (insets the fill from each edge; the background stays full-size)",
        order = 41.24,
        fontSize = "medium",
        hidden = function()
          if collapsedSections.background or IsIconMode() then return true end
          return not IsAuraBar()
        end
      },
      barPaddingL = {
        type = "range",
        name = "Inset Left",
        desc = "Inset between the left edge and the bar fill texture. 0 = fill touches the edge.",
        min = 0, max = 50, softMax = 20, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.barPaddingL or 0
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.barPaddingL = value
            RefreshBar()
          end
        end,
        order = 41.25,
        width = 1.0,
        hidden = function()
          if collapsedSections.background or IsIconMode() then return true end
          return not IsAuraBar()
        end
      },
      barPaddingR = {
        type = "range",
        name = "Inset Right",
        desc = "Inset between the right edge and the bar fill texture. 0 = fill touches the edge.",
        min = 0, max = 50, softMax = 20, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.barPaddingR or 0
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.barPaddingR = value
            RefreshBar()
          end
        end,
        order = 41.26,
        width = 1.0,
        hidden = function()
          if collapsedSections.background or IsIconMode() then return true end
          return not IsAuraBar()
        end
      },
      barPaddingT = {
        type = "range",
        name = "Inset Top",
        desc = "Inset between the top edge and the bar fill texture. 0 = fill touches the edge.",
        min = 0, max = 50, softMax = 20, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.barPaddingT or 0
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.barPaddingT = value
            RefreshBar()
          end
        end,
        order = 41.27,
        width = 1.0,
        hidden = function()
          if collapsedSections.background or IsIconMode() then return true end
          return not IsAuraBar()
        end
      },
      barPaddingB = {
        type = "range",
        name = "Inset Bottom",
        desc = "Inset between the bottom edge and the bar fill texture. 0 = fill touches the edge.",
        min = 0, max = 50, softMax = 20, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.barPaddingB or 0
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.barPaddingB = value
            RefreshBar()
          end
        end,
        order = 41.28,
        width = 1.0,
        hidden = function()
          if collapsedSections.background or IsIconMode() then return true end
          return not IsAuraBar()
        end
      },
      -- Frame Width (only for charge bars when showBackground is enabled)
      frameWidth = {
        type = "range",
        name = "Frame Width",
        desc = "Width of the outer frame/background",
        min = 50, max = 800, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.frameWidth or 200
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.frameWidth = value
            RefreshBar()
          end
        end,
        order = 41.3,
        width = 1.0,
        hidden = function()
          if IsIconMode() or collapsedSections.background then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showBackground) or not IsChargeBar()
        end
      },
      -- Frame Height (only for charge bars when showBackground is enabled)
      frameHeight = {
        type = "range",
        name = "Frame Height",
        desc = "Height of the outer frame/background",
        min = 20, max = 400, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.frameHeight or 38
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.frameHeight = value
            RefreshBar()
          end
        end,
        order = 41.4,
        width = 1.1,
        hidden = function()
          if IsIconMode() or collapsedSections.background then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showBackground) or not IsChargeBar()
        end
      },
      
      -- SLOT BACKGROUND (Charge bars only)
      showSlotBackground = {
        type = "toggle",
        name = "Show Slot Background",
        desc = "Show background on each charge slot (charge bars only)",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.showSlotBackground ~= false  -- Default true
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.showSlotBackground = value
            RefreshBar()
          end
        end,
        order = 42,
        width = "full",
        hidden = function() return GetSelectedConfig() == nil or not IsChargeBar() or collapsedSections.background end
      },
      slotBackgroundTexture = {
        type = "select",
        dialogControl = "LSM30_Background",
        name = "Texture",
        desc = "Texture for charge slot backgrounds",
        values = GetBackgroundTextures,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.slotBackgroundTexture or "Solid"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.slotBackgroundTexture = value
            RefreshBar()
          end
        end,
        order = 42.1,
        width = 1.0,
        hidden = function()
          if collapsedSections.background then return true end
          local cfg = GetSelectedConfig()
          return cfg == nil or not IsChargeBar() or cfg.display.showSlotBackground == false
        end
      },
      slotBackgroundColor = {
        type = "color",
        name = "Color",
        desc = "Background color of charge slots",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.slotBackgroundColor then
            local c = cfg.display.slotBackgroundColor
            return c.r, c.g, c.b, c.a or 1
          end
          return 0.08, 0.08, 0.08, 1  -- Default dark
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.slotBackgroundColor = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 42.2,
        width = 0.5,
        hidden = function()
          if collapsedSections.background then return true end
          local cfg = GetSelectedConfig()
          return cfg == nil or not IsChargeBar() or cfg.display.showSlotBackground == false
        end
      },
      
      -- BAR FILL BACKGROUND (cooldown duration bars and timer bars only)
      showBarBackground = {
        type = "toggle",
        name = "Show Bar Fill Background",
        desc = "Show the background texture inside the bar (behind the fill)",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.showBarBackground ~= false
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.showBarBackground = value
            RefreshBar()
          end
        end,
        order = 43,
        width = "full",
        hidden = function()
          if IsIconMode() or collapsedSections.background then return true end
          -- Show for cooldown duration bars and timer bars (charge bars use slotBackgroundColor instead)
          return not (IsCooldownDurationBar() or IsTimerBar())
        end
      },
      barBackgroundColor = {
        type = "color",
        name = "Color",
        desc = "Color of the bar's internal background (behind the fill)",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.barBackgroundColor then
            local c = cfg.display.barBackgroundColor
            return c.r, c.g, c.b, c.a or 0.9
          end
          return 0.15, 0.15, 0.15, 0.9  -- Default dark gray
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.barBackgroundColor = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 43.1,
        width = 0.5,
        hidden = function()
          if IsIconMode() or collapsedSections.background then return true end
          if not (IsCooldownDurationBar() or IsTimerBar()) then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showBarBackground ~= false)
        end
      },
      
      -- ============================================================
      -- BORDER
      -- ============================================================
      borderHeader = {
        type = "toggle",
        name = "Border",
        desc = "Click to expand/collapse",
        dialogControl = "CollapsibleHeader",
        get = function() return not collapsedSections.border end,
        set = function(info, value) collapsedSections.border = not value end,
        order = 50,
        width = "full",
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() end
      },
      
      -- FRAME BORDER (4-texture pixel-perfect border for all bar types)
      showBorder = {
        type = "toggle",
        name = "Show Border",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.showBorder
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.showBorder = value
            RefreshBar()
          end
        end,
        order = 51,
        width = "full",
        hidden = function()
          if IsIconMode() or collapsedSections.border then return true end
          return GetSelectedConfig() == nil
        end
      },
      useClassColorBorder = {
        type = "toggle",
        name = "Class Color",
        desc = "Use your class color for the border",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.useClassColorBorder
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.useClassColorBorder = value
            RefreshBar()
          end
        end,
        order = 51.1,
        width = 1.0,
        hidden = function()
          if IsIconMode() or collapsedSections.border then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showBorder)
        end
      },
      borderColor = {
        type = "color",
        name = "Color",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.borderColor then
            local c = cfg.display.borderColor
            return c.r, c.g, c.b, c.a
          end
          return 0, 0, 0, 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.borderColor = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 51.2,
        width = 0.45,
        hidden = function()
          if IsIconMode() or collapsedSections.border then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showBorder) or (cfg and cfg.display.useClassColorBorder)
        end
      },
      borderThickness = {
        type = "range",
        name = "Thickness",
        min = 1, max = 20, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.drawnBorderThickness or 2
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.drawnBorderThickness = value
            RefreshBar()
          end
        end,
        order = 51.3,
        width = 0.9,
        hidden = function()
          if collapsedSections.border then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showBorder)
        end
      },
      barPadding = {
        type = "range",
        name = "Bar Inset",
        desc = "Padding between the border and the bar fill texture. 0 = fill touches border edge.",
        min = 0, max = 10, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.barPadding or 0
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.barPadding = value
            RefreshBar()
          end
        end,
        order = 51.4,
        width = 0.9,
        hidden = function()
          if IsIconMode() or collapsedSections.border then return true end
          if IsChargeBar() then return true end
          -- Aura bars use the per-side Fill Inset controls in the Background section instead.
          if IsAuraBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showBorder)
        end
      },

      -- BAR BORDER (deprecated - showBorder now handles all bar types via 4-texture system)
      showBarBorder = {
        type = "toggle",
        name = "Show Bar Border",
        order = 52,
        width = "full",
        hidden = function() return true end,
        get = function() local cfg = GetSelectedConfig(); return cfg and cfg.display.showBarBorder end,
        set = function(info, value) local cfg = GetSelectedConfig(); if cfg then cfg.display.showBarBorder = value; RefreshBar() end end,
      },
      barBorderColor = {
        type = "color",
        name = "Color",
        hasAlpha = true,
        order = 52.1,
        width = 0.5,
        hidden = function() return true end,
        get = function() return 0, 0, 0, 1 end,
        set = function() end,
      },
      barBorderThickness = {
        type = "range",
        name = "Thickness",
        min = 1, max = 10, step = 1,
        order = 52.2,
        width = 0.9,
        hidden = function() return true end,
        get = function() return 1 end,
        set = function() end,
      },
      
      -- SLOT BORDER (Charge bars only)
      showSlotBorder = {
        type = "toggle",
        name = "Show Slot Border",
        desc = "Show border on each charge slot (charge bars only)",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.showSlotBorder
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.showSlotBorder = value
            RefreshBar()
          end
        end,
        order = 52,
        width = "full",
        hidden = function() return GetSelectedConfig() == nil or not IsChargeBar() or collapsedSections.border end
      },
      slotBorderColor = {
        type = "color",
        name = "Color",
        desc = "Border color of charge slots",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.slotBorderColor then
            local c = cfg.display.slotBorderColor
            return c.r, c.g, c.b, c.a or 1
          end
          return 0, 0, 0, 1  -- Default black
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.slotBorderColor = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 52.1,
        width = 0.45,
        hidden = function()
          local cfg = GetSelectedConfig()
          return cfg == nil or not IsChargeBar() or not cfg.display.showSlotBorder or collapsedSections.border
        end
      },
      slotBorderThickness = {
        type = "range",
        name = "Thickness",
        desc = "Thickness of charge slot borders",
        min = 1, max = 10, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.slotBorderThickness or 1
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.slotBorderThickness = value
            RefreshBar()
          end
        end,
        order = 52.2,
        width = 0.9,
        hidden = function()
          local cfg = GetSelectedConfig()
          return cfg == nil or not IsChargeBar() or not cfg.display.showSlotBorder or collapsedSections.border
        end
      },
      
      -- ============================================================
      -- FRAME STRATA (controls layering/visibility)
      -- ============================================================
      strataHeader = {
        type = "toggle",
        name = "Frame Strata",
        desc = "Click to expand/collapse. Controls which UI elements appear on top of others.",
        dialogControl = "CollapsibleHeader",
        get = function() return not collapsedSections.frameStrata end,
        set = function(info, value) collapsedSections.frameStrata = not value end,
        order = 54,
        width = "full",
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() end
      },
      barFrameStrata = {
        type = "select",
        name = "Bar Strata",
        desc = "Frame strata for the entire bar frame.\n\nBACKGROUND - Lowest layer\nLOW - Above background\nMEDIUM - Default UI level\nHIGH - Above most UI\nDIALOG - Dialog level\nFULLSCREEN - Fullscreen elements\nFULLSCREEN_DIALOG - Above fullscreen\nTOOLTIP - Highest layer",
        values = {
          ["BACKGROUND"] = "BACKGROUND",
          ["LOW"] = "LOW",
          ["MEDIUM"] = "MEDIUM",
          ["HIGH"] = "HIGH",
          ["DIALOG"] = "DIALOG",
          ["FULLSCREEN"] = "FULLSCREEN",
          ["FULLSCREEN_DIALOG"] = "FULLSCREEN_DIALOG",
          ["TOOLTIP"] = "TOOLTIP",
        },
        sorting = {"BACKGROUND", "LOW", "MEDIUM", "HIGH", "DIALOG", "FULLSCREEN", "FULLSCREEN_DIALOG", "TOOLTIP"},
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.barFrameStrata or "HIGH"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.barFrameStrata = value
            RefreshBar()
          end
        end,
        order = 54.1,
        width = 1.3,
        hidden = function()
          return GetSelectedConfig() == nil or IsIconMode() or collapsedSections.frameStrata
        end
      },
      barFrameLevel = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "Bar Level",
        desc = "Frame level within the strata (1-500). Higher = on top.",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.display.barFrameLevel or 10)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            local num = tonumber(value)
            if num and num >= 1 and num <= 500 then
              cfg.display.barFrameLevel = num
              RefreshBar()
            end
          end
        end,
        order = 54.2,
        width = 0.5,
        hidden = function()
          return GetSelectedConfig() == nil or IsIconMode() or collapsedSections.frameStrata
        end
      },
      
      -- ============================================================
      -- TICK MARKS / DIVIDERS
      -- ============================================================
      tickHeader = {
        type = "toggle",
        name = "Tick Marks / Dividers",
        desc = "Click to expand/collapse",
        dialogControl = "CollapsibleHeader",
        get = function() return not collapsedSections.tickMarks end,
        set = function(info, value) collapsedSections.tickMarks = not value end,
        order = 60,
        width = "full",
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() or IsChargeBar() or IsFragmentedOrIconsMode() end  -- Hide for charge bars and fragmented/icons
      },
      enableTickMarks = {
        type = "toggle",
        name = "Enable Tick Marks",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.showTickMarks
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.showTickMarks = value
            if value and not cfg.display.tickMode then
              cfg.display.tickMode = "all"
            end
            RefreshBar()
          end
        end,
        order = 61,
        width = 1.4,
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() or IsChargeBar() or IsFragmentedOrIconsMode() or collapsedSections.tickMarks end  -- Hide for charge bars and fragmented/icons
      },
      maxTicksInput = {
        type = "input",
        name = "Max (Ticks)",
        desc = "Maximum duration for tick mark positioning (seconds). This determines where tick marks are placed on the bar.",
        dialogControl = "ArcUI_EditBox",
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.tracking then
            -- For timer bars, use customDuration
            if cfg.tracking.barType == "timer" then
              local val = cfg.tracking.customDuration
              return val and val > 0 and tostring(val) or ""
            end
            local val = cfg.tracking.maxDuration
            return val and val > 0 and tostring(val) or ""
          end
          return ""
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg and cfg.tracking then
            local numValue = tonumber(value)
            if numValue and numValue > 0 then
              -- For timer bars, set customDuration
              if cfg.tracking.barType == "timer" then
                cfg.tracking.customDuration = numValue
              else
                cfg.tracking.maxDuration = numValue
              end
              RefreshBar()
            end
          end
        end,
        order = 61.1,
        width = 0.7,
        hidden = function()
          if IsIconMode() or IsFragmentedOrIconsMode() or collapsedSections.tickMarks then return true end
          local cfg = GetSelectedConfig()
          -- Always show for duration bars (they need max duration for tick positioning)
          if IsDurationBar() then
            return not (cfg and cfg.display.showTickMarks)
          end
          -- Hide when tick mode is custom for non-duration bars (custom uses explicit positions)
          if cfg and cfg.display and cfg.display.tickMode == "custom" then return true end
          return true
        end
      },
      tickAllMode = {
        type = "toggle",
        name = "All",
        desc = "Show tick marks for every stack division",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.tickMode == "all"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg and value then
            cfg.display.tickMode = "all"
            RefreshBar()
          end
        end,
        order = 61.5,
        width = 0.35,
        hidden = function()
          if IsIconMode() or IsFragmentedOrIconsMode() or collapsedSections.tickMarks then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showTickMarks)
        end
      },
      tickPercentMode = {
        type = "toggle",
        name = "Per %",
        desc = "Show tick marks at percentage intervals",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.tickMode == "percent"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg and value then
            cfg.display.tickMode = "percent"
            if not cfg.display.tickPercent then
              cfg.display.tickPercent = 10
            end
            RefreshBar()
          end
        end,
        order = 62,
        width = 0.45,
        hidden = function()
          if IsIconMode() or IsFragmentedOrIconsMode() or collapsedSections.tickMarks then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showTickMarks)
        end
      },
      tickPercentValue = {
        type = "select",
        name = "",
        desc = "Tick interval percentage",
        values = {
          [1] = "1%",
          [2] = "2%",
          [5] = "5%",
          [10] = "10%",
          [20] = "20%",
          [25] = "25%",
          [50] = "50%"
        },
        sorting = {1, 2, 5, 10, 20, 25, 50},
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.tickPercent or 10
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.tickPercent = value
            RefreshBar()
          end
        end,
        order = 62.5,
        width = 0.45,
        hidden = function()
          if IsIconMode() or IsFragmentedOrIconsMode() or collapsedSections.tickMarks then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showTickMarks and cfg.display.tickMode == "percent")
        end
      },
      enableCustomTicks = {
        type = "toggle",
        name = "Custom",
        desc = "Define specific tick positions for ability costs",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.tickMode == "custom"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg and value then
            cfg.display.tickMode = "custom"
            RefreshBar()
          end
        end,
        order = 63,
        width = 0.55,
        hidden = function()
          if IsIconMode() or IsFragmentedOrIconsMode() or collapsedSections.tickMarks then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showTickMarks)
        end
      },
      customTicksAsPercent = {
        type = "toggle",
        name = "As %",
        desc = "Interpret custom tick values as percentages instead of actual values",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.customTicksAsPercent
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.customTicksAsPercent = value
            RefreshBar()
          end
        end,
        order = 63.5,
        width = 0.45,
        hidden = function()
          if IsIconMode() or IsFragmentedOrIconsMode() or collapsedSections.tickMarks then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showTickMarks and cfg.display.tickMode == "custom")
        end
      },
      tickColor = {
        type = "color",
        name = "Tick Color",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.tickColor then
            local c = cfg.display.tickColor
            return c.r, c.g, c.b, c.a
          end
          return 1, 1, 1, 0.8
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.tickColor = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 64,
        width = 0.6,
        hidden = function()
          if IsIconMode() or IsFragmentedOrIconsMode() or collapsedSections.tickMarks then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showTickMarks)
        end
      },
      tickThickness = {
        type = "range",
        name = "Tick Thickness",
        min = 1, max = 20, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.tickThickness or 2
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.tickThickness = value
            RefreshBar()
          end
        end,
        order = 65,
        width = 1.2,
        hidden = function()
          if IsIconMode() or IsFragmentedOrIconsMode() or collapsedSections.tickMarks then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showTickMarks)
        end
      },
      tickHeightPercent = {
        type = "range",
        name = "Tick Height %",
        desc = "How tall each tick mark is relative to the bar. 100% = full bar height, 50% = half height.",
        min = 10, max = 100, step = 5,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.tickHeightPercent or 100
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.tickHeightPercent = value
            RefreshBar()
          end
        end,
        order = 65.1,
        width = 1.2,
        hidden = function()
          if IsIconMode() or IsFragmentedOrIconsMode() or collapsedSections.tickMarks then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showTickMarks)
        end
      },
      tickHeightAnchor = {
        type = "select",
        name = "Height Anchor",
        desc = "Where the tick height is anchored. Center grows from the middle, Top/Bottom grows from that edge.",
        values = { center = "Center", top = "Top / Left", bottom = "Bottom / Right" },
        sorting = { "center", "top", "bottom" },
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.tickHeightAnchor or "center"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.tickHeightAnchor = value
            RefreshBar()
          end
        end,
        order = 65.2,
        width = 0.65,
        hidden = function()
          if IsIconMode() or IsFragmentedOrIconsMode() or collapsedSections.tickMarks then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showTickMarks)
        end
      },
      tickThicknessAnchor = {
        type = "select",
        name = "Thickness Anchor",
        desc = "How the tick thickness is drawn around its position. Center straddles the position, Start/End grows in one direction.",
        values = { center = "Center", start = "Start", ["end"] = "End" },
        sorting = { "center", "start", "end" },
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.tickThicknessAnchor or "center"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.tickThicknessAnchor = value
            RefreshBar()
          end
        end,
        order = 65.3,
        width = 0.65,
        hidden = function()
          if IsIconMode() or IsFragmentedOrIconsMode() or collapsedSections.tickMarks then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showTickMarks)
        end
      },
      customTickValues = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "Custom Tick Values",
        desc = "Comma-separated values (e.g., 30, 50, 80)",
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.abilityThresholds then
            local positions = {}
            for _, tick in ipairs(cfg.abilityThresholds) do
              if tick.enabled then
                table.insert(positions, tostring(tick.cost))
              end
            end
            return table.concat(positions, ", ")
          end
          return ""
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.abilityThresholds = {}
            for num in string.gmatch(value, "(%d+)") do
              local cost = tonumber(num)
              if cost and cost > 0 then
                table.insert(cfg.abilityThresholds, { enabled = true, name = "Tick", cost = cost })
              end
            end
            RefreshBar()
          end
        end,
        order = 66,
        width = 1.2,
        hidden = function()
          if IsIconMode() or IsFragmentedOrIconsMode() or collapsedSections.tickMarks then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showTickMarks and cfg.display.tickMode == "custom")
        end
      },
      
      
      -- ============================================================
      -- COOLDOWN TEXT (per-segment CD countdowns for Runes, Essence)
      -- Unified section for fragmented + icons modes
      -- ============================================================
      cdTextHeader = {
        type = "toggle",
        name = "Cooldown Text",
        desc = "Click to expand/collapse",
        dialogControl = "CollapsibleHeader",
        get = function() return not collapsedSections.cdText end,
        set = function(info, value) collapsedSections.cdText = not value end,
        order = 68,
        width = "full",
        hidden = function()
          return not HasCooldownSegments()
        end
      },
      cdTextShow = {
        type = "toggle",
        name = "Show CD Text",
        desc = "Show cooldown countdown on each segment/icon",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.cdTextShow
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.cdTextShow = value
            RefreshBar()
          end
        end,
        order = 68.1,
        width = 0.65,
        hidden = function()
          return collapsedSections.cdText or not HasCooldownSegments()
        end
      },
      cdTextFont = {
        type = "select",
        dialogControl = "LSM30_Font",
        name = "Font",
        values = GetFonts,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.cdTextFont or "2002 Bold"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.cdTextFont = value
            RefreshBar()
          end
        end,
        order = 68.2,
        width = 1.0,
        hidden = function()
          if collapsedSections.cdText or not HasCooldownSegments() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or not cfg.display.cdTextShow
        end
      },
      cdTextSize = {
        type = "range",
        name = "Size",
        min = 4, max = 48, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.cdTextSize or 10
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.cdTextSize = value
            RefreshBar()
          end
        end,
        order = 68.3,
        width = 0.6,
        hidden = function()
          if collapsedSections.cdText or not HasCooldownSegments() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or not cfg.display.cdTextShow
        end
      },
      cdTextOutline = {
        type = "select",
        name = "Outline",
        values = { NONE = "None", OUTLINE = "Thin", THICKOUTLINE = "Thick" },
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.cdTextOutline or "OUTLINE"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.cdTextOutline = value
            RefreshBar()
          end
        end,
        order = 68.4,
        width = 0.55,
        hidden = function()
          if collapsedSections.cdText or not HasCooldownSegments() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or not cfg.display.cdTextShow
        end
      },
      cdTextColor = {
        type = "color",
        name = "Color",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.cdTextColor then
            local c = cfg.display.cdTextColor
            return c.r or 1, c.g or 1, c.b or 1, c.a or 1
          end
          return 1, 1, 1, 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.cdTextColor = {r = r, g = g, b = b, a = a}
            RefreshBar()
          end
        end,
        order = 68.5,
        width = 0.45,
        hidden = function()
          if collapsedSections.cdText or not HasCooldownSegments() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or not cfg.display.cdTextShow
        end
      },
      cdTextDecimalPrecision = {
        type = "select",
        name = "Decimals",
        desc = "How many decimal places to show on cooldown text",
        values = {
          [0] = "0 (3s)",
          [1] = "1 (3.5s)",
          [2] = "2 (3.52s)",
        },
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.cdTextDecimalPrecision or 0
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.cdTextDecimalPrecision = value
            RefreshBar()
          end
        end,
        order = 68.6,
        width = 0.65,
        hidden = function()
          if collapsedSections.cdText or not HasCooldownSegments() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or not cfg.display.cdTextShow
        end
      },
      cdTextOffsetX = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "X Offset",
        desc = "Horizontal offset for cooldown text",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.display.cdTextOffsetX or 0)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            local num = tonumber(value)
            if num then
              cfg.display.cdTextOffsetX = num
              RefreshBar()
            end
          end
        end,
        order = 68.7,
        width = 0.45,
        hidden = function()
          if collapsedSections.cdText or not HasCooldownSegments() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or not cfg.display.cdTextShow
        end
      },
      cdTextOffsetY = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "Y Offset",
        desc = "Vertical offset for cooldown text",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.display.cdTextOffsetY or 0)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            local num = tonumber(value)
            if num then
              cfg.display.cdTextOffsetY = num
              RefreshBar()
            end
          end
        end,
        order = 68.8,
        width = 0.45,
        hidden = function()
          if collapsedSections.cdText or not HasCooldownSegments() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or not cfg.display.cdTextShow
        end
      },

      -- ============================================================
      -- SPELL PREDICTION (Soul Shards - Warlock)
      -- ============================================================
      predictionHeader = {
        type = "toggle",
        name = "Spell Prediction",
        desc = "Click to expand/collapse",
        dialogControl = "CollapsibleHeader",
        get = function() return not collapsedSections.prediction end,
        set = function(info, value) collapsedSections.prediction = not value end,
        order = 69,
        width = "full",
        hidden = function()
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or not cfg.tracking or cfg.tracking.secondaryType ~= "soulShards"
        end
      },
      showPrediction = {
        type = "toggle",
        name = "Show Overlay Prediction",
        desc = "Show a visual overlay on segments that will be spent or gained during a spell cast",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.showPrediction
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.showPrediction = value
            RefreshBar()
          end
        end,
        order = 69.1,
        width = 1.2,
        hidden = function()
          if collapsedSections.prediction or not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or not cfg.tracking or cfg.tracking.secondaryType ~= "soulShards"
        end
      },
      predCostColor = {
        type = "color",
        name = "Cost Overlay Color",
        desc = "Color shown over segments that will be consumed",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.predCostColor then
            local c = cfg.display.predCostColor
            return c.r or 0, c.g or 0, c.b or 0, c.a or 0.5
          end
          return 0, 0, 0, 0.5
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.predCostColor = {r = r, g = g, b = b, a = a}
            RefreshBar()
          end
        end,
        order = 69.2,
        width = 0.7,
        hidden = function()
          if collapsedSections.prediction or not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or not cfg.display.showPrediction or not cfg.tracking or cfg.tracking.secondaryType ~= "soulShards"
        end
      },
      predGainColor = {
        type = "color",
        name = "Gain Overlay Color",
        desc = "Color shown on segments that will be gained",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.predGainColor then
            local c = cfg.display.predGainColor
            return c.r or 1, c.g or 1, c.b or 1, c.a or 0.3
          end
          return 1, 1, 1, 0.3
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.predGainColor = {r = r, g = g, b = b, a = a}
            RefreshBar()
          end
        end,
        order = 69.3,
        width = 0.7,
        hidden = function()
          if collapsedSections.prediction or not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or not cfg.display.showPrediction or not cfg.tracking or cfg.tracking.secondaryType ~= "soulShards"
        end
      },
      predTextFormat = {
        type = "select",
        name = "Text Prediction Format",
        desc = "How the resource text displays predicted changes during a spell cast",
        values = {
          none = "None",
          arrow = "Arrow (3 -> 1)",
          delta = "Delta (3 (-2))",
          predicted = "Predicted Only (1)",
        },
        sorting = {"none", "arrow", "delta", "predicted"},
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.predTextFormat or "none"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.predTextFormat = value
            RefreshBar()
          end
        end,
        order = 69.5,
        width = 1.2,
        hidden = function()
          if collapsedSections.prediction or not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or not cfg.tracking or cfg.tracking.secondaryType ~= "soulShards"
        end
      },
      predTextCostColor = {
        type = "color",
        name = "Cost Text Color",
        desc = "Color for cost portion of prediction text",
        hasAlpha = false,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.predTextCostColor then
            local c = cfg.display.predTextCostColor
            return c.r or 1, c.g or 0.3, c.b or 0.3, 1
          end
          return 1, 0.3, 0.3, 1
        end,
        set = function(info, r, g, b)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.predTextCostColor = {r = r, g = g, b = b}
            RefreshBar()
          end
        end,
        order = 69.6,
        width = 0.65,
        hidden = function()
          if collapsedSections.prediction or not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.tracking or cfg.tracking.secondaryType ~= "soulShards" then return true end
          local fmt = cfg.display.predTextFormat or "none"
          return fmt == "none"
        end
      },
      predTextGainColor = {
        type = "color",
        name = "Gain Text Color",
        desc = "Color for gain portion of prediction text",
        hasAlpha = false,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.predTextGainColor then
            local c = cfg.display.predTextGainColor
            return c.r or 0.3, c.g or 1, c.b or 0.3, 1
          end
          return 0.3, 1, 0.3, 1
        end,
        set = function(info, r, g, b)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.predTextGainColor = {r = r, g = g, b = b}
            RefreshBar()
          end
        end,
        order = 69.7,
        width = 0.65,
        hidden = function()
          if collapsedSections.prediction or not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.tracking or cfg.tracking.secondaryType ~= "soulShards" then return true end
          local fmt = cfg.display.predTextFormat or "none"
          return fmt == "none"
        end
      },
      predResetDefaults = {
        type = "execute",
        name = "Reset Prediction Defaults",
        desc = "Reset all prediction options back to defaults",
        func = function()
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.predCostColor = {r=0, g=0, b=0, a=0.5}
            cfg.display.predGainColor = {r=1, g=1, b=1, a=0.3}
            cfg.display.predTextFormat = "none"
            cfg.display.predTextCostColor = {r=1, g=0.3, b=0.3}
            cfg.display.predTextGainColor = {r=0.3, g=1, b=0.3}
            RefreshBar()
          end
        end,
        order = 69.8,
        width = 1.1,
        hidden = function()
          if collapsedSections.prediction or not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or not cfg.tracking or cfg.tracking.secondaryType ~= "soulShards"
        end
      },
      forecastSpellsHeader = {
        type = "toggle", name = "Forecast Spell List",
        desc = "Configure which spells generate soul shards for the prediction overlay.",
        dialogControl = "CollapsibleHeader",
        get = function() return not collapsedSections.forecastSpells end,
        set = function(info, value) collapsedSections.forecastSpells = not value end,
        order = 69.81, width = "full",
        hidden = function()
          if collapsedSections.prediction or not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or not cfg.tracking or cfg.tracking.secondaryType ~= "soulShards"
        end
      },
      forecastSpellsDesc = {
        type = "description",
        name = "|cff888888Spells that generate soul shards (costs are detected automatically). Enter gain as shards (e.g. 0.4, 1, 2). Click an icon to edit or remove.|r",
        fontSize = "small", order = 69.82, width = "full",
        hidden = function()
          if collapsedSections.prediction or collapsedSections.forecastSpells or not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          return not cfg or not cfg.tracking or cfg.tracking.secondaryType ~= "soulShards"
        end
      },
      forecastAddSpellID = {
        type = "input", dialogControl = "ArcUI_EditBox", name = "Spell ID",
        get = function() return forecastAddState.spellID or "" end,
        set = function(info, value) forecastAddState.spellID = value end,
        order = 69.830, width = 0.5,
        hidden = function()
          if collapsedSections.prediction or collapsedSections.forecastSpells or not IsResourceBar() then return true end
          local cfg = GetSelectedConfig(); return not cfg or not cfg.tracking or cfg.tracking.secondaryType ~= "soulShards"
        end
      },
      forecastAddGain = {
        type = "input", dialogControl = "ArcUI_EditBox", name = "Shards",
        desc = "Soul shards generated (e.g. 0.4 for Incinerate, 2 for Demonbolt).",
        get = function() return forecastAddState.gain or "" end,
        set = function(info, value) forecastAddState.gain = value end,
        order = 69.831, width = 0.35,
        hidden = function()
          if collapsedSections.prediction or collapsedSections.forecastSpells or not IsResourceBar() then return true end
          local cfg = GetSelectedConfig(); return not cfg or not cfg.tracking or cfg.tracking.secondaryType ~= "soulShards"
        end
      },
      forecastAddBtn = {
        type = "execute", name = "Add", order = 69.832, width = 0.35,
        disabled = function() return (tonumber(forecastAddState.spellID) or 0) <= 0 end,
        func = function()
          local cfg = GetSelectedConfig(); if not cfg then return end
          if not cfg.prediction then cfg.prediction = {} end
          if not cfg.prediction.spells then cfg.prediction.spells = {} end
          local sid = tonumber(forecastAddState.spellID); local gain = tonumber(forecastAddState.gain)
          if not sid or sid <= 0 then print("|cffff6600ArcUI:|r Enter a valid spell ID."); return end
          if not gain or gain <= 0 then print("|cffff6600ArcUI:|r Enter shard gain (e.g. 0.4)."); return end
          for _, e in ipairs(cfg.prediction.spells) do if e.spellID == sid then print("|cffff6600ArcUI:|r Already in list."); return end end
          table.insert(cfg.prediction.spells, { spellID = sid, gain = gain, enabled = true })
          forecastAddState.spellID = ""; forecastAddState.gain = ""
          if ns.Resources._prediction then ns.Resources._prediction:InvalidateCache() end
          local CGB = LibStub("ArcUI-CatalogGridBuilder-1.0", true)
          if CGB then local g = CGB:GetGrid("forecastGrid"); if g then g:InvalidateCache() end end
          RefreshBar(); LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI")
        end,
        hidden = function()
          if collapsedSections.prediction or collapsedSections.forecastSpells or not IsResourceBar() then return true end
          local cfg = GetSelectedConfig(); return not cfg or not cfg.tracking or cfg.tracking.secondaryType ~= "soulShards"
        end
      },
      forecastResetDefaults = {
        type = "execute", name = "Reset to Defaults", order = 69.833, width = 0.55,
        confirm = true, confirmText = "Replace all forecast spells with defaults?",
        func = function()
          local cfg = GetSelectedConfig(); if not cfg then return end
          if not cfg.prediction then cfg.prediction = {} end; cfg.prediction.spells = {}
          for _, def in ipairs(ns.Resources.GetDefaultForecastSpells()) do
            table.insert(cfg.prediction.spells, { spellID = def.spellID, gain = def.gain, enabled = true })
          end
          if ns.Resources._prediction then ns.Resources._prediction:InvalidateCache() end
          local CGB = LibStub("ArcUI-CatalogGridBuilder-1.0", true)
          if CGB then local g = CGB:GetGrid("forecastGrid"); if g then g:ClearSelection(); g:InvalidateCache() end end
          RefreshBar(); LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI")
        end,
        hidden = function()
          if collapsedSections.prediction or collapsedSections.forecastSpells or not IsResourceBar() then return true end
          local cfg = GetSelectedConfig(); return not cfg or not cfg.tracking or cfg.tracking.secondaryType ~= "soulShards"
        end
      },
      forecastClearAll = {
        type = "execute", name = "Clear All", order = 69.834, width = 0.55,
        confirm = true, confirmText = "Remove all forecast spells?",
        func = function()
          local cfg = GetSelectedConfig(); if not cfg then return end
          if cfg.prediction then cfg.prediction.spells = {} end
          if ns.Resources._prediction then ns.Resources._prediction:InvalidateCache() end
          local CGB = LibStub("ArcUI-CatalogGridBuilder-1.0", true)
          if CGB then local g = CGB:GetGrid("forecastGrid"); if g then g:ClearSelection(); g:InvalidateCache() end end
          RefreshBar(); LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI")
        end,
        hidden = function()
          if collapsedSections.prediction or collapsedSections.forecastSpells or not IsResourceBar() then return true end
          local cfg = GetSelectedConfig(); return not cfg or not cfg.tracking or cfg.tracking.secondaryType ~= "soulShards"
        end
      },
      forecastGridLabel = {
        type = "description", order = 69.839, width = "full",
        name = function()
          local cfg = GetSelectedConfig(); local spells = cfg and cfg.prediction and cfg.prediction.spells
          return (not spells or #spells == 0) and "|cff666666No forecast spells.|r" or ""
        end,
        hidden = function()
          if collapsedSections.prediction or collapsedSections.forecastSpells or not IsResourceBar() then return true end
          local cfg = GetSelectedConfig(); return not cfg or not cfg.tracking or cfg.tracking.secondaryType ~= "soulShards"
        end
      },
      forecastSelectedLabel = {
        type = "description", fontSize = "medium", order = 69.861, width = "full",
        name = function()
          local CGB = LibStub("ArcUI-CatalogGridBuilder-1.0", true); if not CGB then return "" end
          local grid = CGB:GetGrid("forecastGrid"); if not grid or not grid:HasSelection() then return "" end
          local entry = grid:GetSelectedEntry(); if not entry then return "" end
          local n = C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(entry.spellID) or "Unknown"
          local t = C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(entry.spellID) or 134400
          local e = (entry.enabled ~= false) and "|cff00ff00On|r" or "|cffff4444Off|r"
          return string.format("|T%d:16:16:0:0|t |cffffd700%s|r  (ID: %d)  %s  |cff88ff88+%s shards|r", t, n, entry.spellID, e, tostring(entry.gain or 0))
        end,
        hidden = function()
          if collapsedSections.prediction or collapsedSections.forecastSpells or not IsResourceBar() then return true end
          local CGB = LibStub("ArcUI-CatalogGridBuilder-1.0", true); if not CGB then return true end
          local grid = CGB:GetGrid("forecastGrid"); return not grid or not grid:HasSelection()
        end
      },
      forecastEditEnabled = {
        type = "toggle", name = "Enabled", order = 69.862, width = 0.45,
        get = function()
          local CGB = LibStub("ArcUI-CatalogGridBuilder-1.0", true); if not CGB then return false end
          local grid = CGB:GetGrid("forecastGrid"); local e = grid and grid:GetSelectedEntry(); return e and e.enabled ~= false
        end,
        set = function(info, value)
          local CGB = LibStub("ArcUI-CatalogGridBuilder-1.0", true); if not CGB then return end
          local grid = CGB:GetGrid("forecastGrid"); local e = grid and grid:GetSelectedEntry()
          if e then e.enabled = value; grid:InvalidateCache()
            if ns.Resources._prediction then ns.Resources._prediction:InvalidateCache() end; RefreshBar() end
        end,
        hidden = function()
          if collapsedSections.prediction or collapsedSections.forecastSpells or not IsResourceBar() then return true end
          local CGB = LibStub("ArcUI-CatalogGridBuilder-1.0", true); if not CGB then return true end
          local grid = CGB:GetGrid("forecastGrid"); return not grid or not grid:HasSelection()
        end
      },
      forecastEditGain = {
        type = "input", dialogControl = "ArcUI_EditBox", name = "Shards",
        desc = "Soul shards generated per cast (e.g. 0.4, 1, 2, 3).",
        order = 69.863, width = 0.35,
        get = function()
          local CGB = LibStub("ArcUI-CatalogGridBuilder-1.0", true); if not CGB then return "0" end
          local grid = CGB:GetGrid("forecastGrid"); local e = grid and grid:GetSelectedEntry()
          return e and tostring(e.gain or 0) or "0"
        end,
        set = function(info, value)
          local CGB = LibStub("ArcUI-CatalogGridBuilder-1.0", true); if not CGB then return end
          local grid = CGB:GetGrid("forecastGrid"); local e = grid and grid:GetSelectedEntry()
          if e then e.gain = tonumber(value) or 0; grid:InvalidateCache()
            if ns.Resources._prediction then ns.Resources._prediction:InvalidateCache() end; RefreshBar() end
        end,
        hidden = function()
          if collapsedSections.prediction or collapsedSections.forecastSpells or not IsResourceBar() then return true end
          local CGB = LibStub("ArcUI-CatalogGridBuilder-1.0", true); if not CGB then return true end
          local grid = CGB:GetGrid("forecastGrid"); return not grid or not grid:HasSelection()
        end
      },
      forecastEditTalent = {
        type = "execute", order = 69.864, width = 0.45,
        name = function()
          local CGB = LibStub("ArcUI-CatalogGridBuilder-1.0", true); if not CGB then return "Talent" end
          local grid = CGB:GetGrid("forecastGrid"); local e = grid and grid:GetSelectedEntry()
          return (e and e.talentConditions and #e.talentConditions > 0) and "|cff00ff00Talent *|r" or "Talent"
        end,
        desc = "Restrict to specific talents.",
        func = function()
          local CGB = LibStub("ArcUI-CatalogGridBuilder-1.0", true); if not CGB then return end
          local grid = CGB:GetGrid("forecastGrid"); local e = grid and grid:GetSelectedEntry()
          if not e or not ns.TalentPicker or not ns.TalentPicker.OpenPicker then return end
          ns.TalentPicker.OpenPicker(e.talentConditions, e.talentMatchMode or "all", function(conds, mode)
            e.talentConditions = conds; e.talentMatchMode = mode; grid:InvalidateCache()
            if ns.Resources._prediction then ns.Resources._prediction:InvalidateCache() end
            RefreshBar(); LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI")
          end)
        end,
        hidden = function()
          if collapsedSections.prediction or collapsedSections.forecastSpells or not IsResourceBar() then return true end
          local CGB = LibStub("ArcUI-CatalogGridBuilder-1.0", true); if not CGB then return true end
          local grid = CGB:GetGrid("forecastGrid"); return not grid or not grid:HasSelection()
        end
      },
      forecastRemoveBtn = {
        type = "execute", name = "|cffff4444Remove|r", order = 69.865, width = 0.4,
        confirm = function()
          local CGB = LibStub("ArcUI-CatalogGridBuilder-1.0", true); if not CGB then return false end
          local grid = CGB:GetGrid("forecastGrid"); local e = grid and grid:GetSelectedEntry()
          return e and ("Remove: " .. (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(e.spellID) or ("ID:" .. e.spellID)) .. "?") or false
        end,
        func = function()
          local CGB = LibStub("ArcUI-CatalogGridBuilder-1.0", true); if not CGB then return end
          local grid = CGB:GetGrid("forecastGrid"); if not grid then return end
          local e = grid:GetSelectedEntry(); if not e then return end
          local cfg = GetSelectedConfig()
          if cfg and cfg.prediction and cfg.prediction.spells then
            for i, sp in ipairs(cfg.prediction.spells) do if sp.spellID == e.spellID then table.remove(cfg.prediction.spells, i); break end end
          end
          grid:ClearSelection(); grid:InvalidateCache()
          if ns.Resources._prediction then ns.Resources._prediction:InvalidateCache() end
          RefreshBar(); LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI")
        end,
        hidden = function()
          if collapsedSections.prediction or collapsedSections.forecastSpells or not IsResourceBar() then return true end
          local CGB = LibStub("ArcUI-CatalogGridBuilder-1.0", true); if not CGB then return true end
          local grid = CGB:GetGrid("forecastGrid"); return not grid or not grid:HasSelection()
        end
      },

      -- ============================================================
      -- STACK TEXT
      -- ============================================================
      textHeader = {
        type = "toggle",
        name = function()
          return IsResourceBar() and "Resource Text" or "Stack Text"
        end,
        desc = "Click to expand/collapse",
        dialogControl = "CollapsibleHeader",
        get = function() return not collapsedSections.stackText end,
        set = function(info, value) collapsedSections.stackText = not value end,
        order = 70,
        width = "full",
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() end
      },
      showText = {
        type = "toggle",
        name = function()
          return IsResourceBar() and "Show Text" or "Show Stack Text"
        end,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.showText
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.showText = value
            RefreshBar()
          end
        end,
        order = 71,
        width = 0.9,  -- Fits "Show Stack Text"
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() or collapsedSections.stackText end
      },
      stackHideAtZero = {
        type = "toggle",
        name = "Hide Stack Text at 0",
        desc = "Blank the stack number while the aura is not active, instead of showing 0. Cooldown Manager tracked bars only - custom spell ID bars never show a 0 (the game renders their count and stops at the aura's end).",
        order = 71.2,
        width = 1.1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.stackHideAtZero == true
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if not cfg then return end
          cfg.display.stackHideAtZero = value or nil
          RefreshBar()
        end,
        hidden = function()
          if GetSelectedConfig() == nil or IsIconMode() or collapsedSections.stackText then return true end
          if IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not (cfg and cfg.display.showText) then return true end
          return cfg.tracking and cfg.tracking.customAura == true
        end
      },
      textFormat = {
        type = "select",
        name = "Display As",
        desc = "Value shows the raw number (e.g. 45000). Abbreviated shortens large numbers (e.g. 45K). Percentage shows as percent (e.g. 72%).",
        values = {
          ["value"] = "Value",
          ["abbreviated"] = "Abbreviated",
          ["percent"] = "Percentage",
        },
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.textFormat or "value"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.textFormat = value
            RefreshBar()
          end
        end,
        order = 71.5,
        width = 0.8,
        hidden = function()
          if IsIconMode() or collapsedSections.stackText then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.display.showText then return true end
          -- Hide for secondary resources (percentage doesn't make sense for 5 combo points)
          -- Exception: stagger is continuous (0 to maxHealth) so percent is useful
          if cfg.tracking and cfg.tracking.resourceCategory == "secondary" then
            return cfg.tracking.secondaryType ~= "stagger"
          end
          return false
        end
      },
      textShowPercentSymbol = {
        type = "toggle",
        name = "Show %",
        desc = "Show the % symbol after the percentage value",
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.textShowPercentSymbol == false then return false end
          return true  -- Default: on
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.textShowPercentSymbol = value
            RefreshBar()
          end
        end,
        order = 71.6,
        width = 0.55,
        hidden = function()
          if IsIconMode() or collapsedSections.stackText then return true end
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.display.showText then return true end
          return cfg.display.textFormat ~= "percent"
        end
      },
      textColor = {
        type = "color",
        name = "Color",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.textColor then
            local c = cfg.display.textColor
            return c.r, c.g, c.b, c.a
          end
          return 1, 1, 1, 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.textColor = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 72,
        width = 0.45,
        hidden = function()
          local tcfg = GetSelectedConfig()
          if tcfg and tcfg.display.showText and tcfg.display.textColorThresholdEnabled
             and IsResourceBar() then return true end
          if IsIconMode() or collapsedSections.stackText then return true end
          local cfg = GetSelectedConfig()
          if not (cfg and cfg.display.showText) then return true end
          -- Hide static color when colorByState is active (usable/unusable colors take over)
          return cfg.display.textColorByState == true
        end
      },
      textColorByState = {
        type = "toggle",
        name = "Color by Usable State",
        desc = "Change text color based on whether the spell is currently usable (enough charges) or not",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.textColorByState
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.textColorByState = value
            -- Force usable state re-evaluation on next update
            local barType, barNum = GetSelectedBarType()
            if barType and barType:find("^cd_") then
              local cdBarType = barType:gsub("^cd_", "")
              local spellID = barNum
              -- Reset lastUsableState so colors re-apply immediately
              local baseType = cdBarType:match("^(%a+)") or cdBarType
              if baseType == "charge" and ns.CooldownBars then
                local _, inst = cdBarType:match("^(%a+)_(%d+)$")
                local instance = inst and tonumber(inst) or 1
                local barID = ns.CooldownBars.MakeBarID(spellID, instance)
                local barIndex = ns.CooldownBars.activeCharges[barID]
                if barIndex then
                  local barData = ns.CooldownBars.chargeBars[barIndex]
                  if barData then barData.lastUsableState = nil end
                end
              end
            end
            RefreshBar()
          end
        end,
        order = 72.1,
        width = 1.1,
        hidden = function()
          if IsIconMode() or collapsedSections.stackText then return true end
          if not IsChargeBar() then return true end  -- Only for charge bars
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showText)
        end
      },
      textUsableColor = {
        type = "color",
        name = "Usable",
        desc = "Text color when spell has charges available",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.textUsableColor then
            local c = cfg.display.textUsableColor
            return c.r, c.g, c.b, c.a
          end
          return 0.5, 1, 0.8, 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.textUsableColor = {r=r, g=g, b=b, a=a}
            -- Reset usable state so color re-applies
            local barType, barNum = GetSelectedBarType()
            if barType and barType:find("^cd_") then
              local cdBarType = barType:gsub("^cd_", "")
              local baseType = cdBarType:match("^(%a+)") or cdBarType
              if baseType == "charge" and ns.CooldownBars then
                local _, inst = cdBarType:match("^(%a+)_(%d+)$")
                local instance = inst and tonumber(inst) or 1
                local barID = ns.CooldownBars.MakeBarID(barNum, instance)
                local barIndex = ns.CooldownBars.activeCharges[barID]
                if barIndex then
                  local barData = ns.CooldownBars.chargeBars[barIndex]
                  if barData then barData.lastUsableState = nil end
                end
              end
            end
            RefreshBar()
          end
        end,
        order = 72.2,
        width = 0.45,
        hidden = function()
          if IsIconMode() or collapsedSections.stackText then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showText and cfg.display.textColorByState)
        end
      },
      textUnusableColor = {
        type = "color",
        name = "Unusable",
        desc = "Text color when spell has no charges available",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.textUnusableColor then
            local c = cfg.display.textUnusableColor
            return c.r, c.g, c.b, c.a
          end
          return 1, 0.4, 0.4, 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.textUnusableColor = {r=r, g=g, b=b, a=a}
            -- Reset usable state so color re-applies
            local barType, barNum = GetSelectedBarType()
            if barType and barType:find("^cd_") then
              local cdBarType = barType:gsub("^cd_", "")
              local baseType = cdBarType:match("^(%a+)") or cdBarType
              if baseType == "charge" and ns.CooldownBars then
                local _, inst = cdBarType:match("^(%a+)_(%d+)$")
                local instance = inst and tonumber(inst) or 1
                local barID = ns.CooldownBars.MakeBarID(barNum, instance)
                local barIndex = ns.CooldownBars.activeCharges[barID]
                if barIndex then
                  local barData = ns.CooldownBars.chargeBars[barIndex]
                  if barData then barData.lastUsableState = nil end
                end
              end
            end
            RefreshBar()
          end
        end,
        order = 72.3,
        width = 0.45,
        hidden = function()
          if IsIconMode() or collapsedSections.stackText then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showText and cfg.display.textColorByState)
        end
      },

      -- ══ Text Color Thresholds (resource bars only) ════════════════
      textColorThresholdEnabled = {
        type  = "toggle",
        name  = "Text Color Thresholds",
        desc  = "Change the text color based on the current resource value. Define up to 4 color zones below.",
        order = 72.4,
        width = 1.3,
        hidden = function()
          if IsIconMode() or collapsedSections.stackText then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showText)
        end,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.textColorThresholdEnabled
        end,
        set = function(_, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.textColorThresholdEnabled = value
            if ns.Resources and ns.Resources.ClearTextColorCurves then
              local _, barNum = GetSelectedBarType()
              ns.Resources.ClearTextColorCurves(tonumber(barNum))
            end
            RefreshBar()
          end
        end,
      },
      textColorThresholdGroup = {
        type = "group",
        name = "Text Color Thresholds",
        inline = true,
        order = 72.405,
        hidden = function()
          if IsIconMode() or collapsedSections.stackText then return true end
          if not IsResourceBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled)
        end,
        args = {
        textColorThresholdFill = {
          type  = "select",
          name  = "",
          desc  = "Fills To: a zone applies once the resource reaches its value, so colours build up as you gain.\n\n"
               .. "Drains To: a zone applies while the resource is below its value, so colours appear as you spend.",
          values  = { fill = "Fills To", drain = "Drains To" },
          sorting = { "fill", "drain" },
          order = 72.41,
          width = 1.1,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled)
          end,
          get = function()
            local cfg = GetSelectedConfig()
            return (cfg and cfg.display.textColorThresholdFill) and "fill" or "drain"
          end,
          set = function(_, value)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.textColorThresholdFill = (value == "fill")
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType()
                ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        textColorThresholdAsPercent = {
          type = "toggle",
          name = "As %",
          desc = "Interpret zone values as percentages of max instead of raw resource units.\n\n"
              .. "Defaults to off for secondary resources (combo points, Chi, Essence), whose max "
              .. "is too small for percentages to address individual points, and on for primary "
              .. "resources such as mana.",
          order = 72.42,
          width = 0.4,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled)
          end,
          get = function() return ZoneUtil.TextThresholdIsPercent(GetSelectedConfig()) end,
          set = function(_, v)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.textColorThresholdAsPercent = v
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType(); ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        tctSpacerColors = {
          type = "description",
          name = " ",
          width = "full",
          order = 72.44,
        },
        textColorThresholdBaseColor = {
          type     = "color",
          name     = "Base Color",
          desc     = "Text color when no threshold is active (below all thresholds in Fill mode; at full in Drain mode).",
          hasAlpha = true,
          order    = 72.45,
          width    = 0.7,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled)
          end,
          get = function()
            local cfg = GetSelectedConfig()
            local c = cfg and cfg.display.textColorThresholdBaseColor or {r=1, g=1, b=1, a=1}
            return c.r or 1, c.g or 1, c.b or 1, c.a or 1
          end,
          set = function(_, r, g, b, a)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.textColorThresholdBaseColor = {r=r, g=g, b=b, a=a}
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType()
                ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        tctSpacerEnds = {
          type = "description",
          name = " ",
          width = "full",
          order = 72.455,
        },
        textColorThresholdEnableZeroColor = {
          type = "toggle",
          name = "At 0",
          desc = "Use a dedicated color at exactly zero resource.\n\n"
              .. "Independent of the zones below, so an empty resource reads the same whether "
              .. "the zones are set in percent or raw units.",
          order = 72.46,
          width = 0.5,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled)
          end,
          get = function() local cfg = GetSelectedConfig(); return cfg and cfg.display.textColorThresholdEnableZeroColor end,
          set = function(_, v)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.textColorThresholdEnableZeroColor = v
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType(); ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        textColorThresholdZeroColor = {
          type     = "color",
          name     = "Color",
          hasAlpha = true,
          order    = 72.465,
          width    = 0.5,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled
              and cfg.display.textColorThresholdEnableZeroColor)
          end,
          get = function()
            local cfg = GetSelectedConfig()
            local c = cfg and cfg.display.textColorThresholdZeroColor or {r=1, g=0, b=0, a=1}
            return c.r or 1, c.g or 0, c.b or 0, c.a or 1
          end,
          set = function(_, r, g, b, a)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.textColorThresholdZeroColor = {r=r, g=g, b=b, a=a}
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType(); ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        textColorThresholdEnableMaxColor = {
          type = "toggle",
          name = "At Max",
          desc = "Use a dedicated color at exactly maximum resource.\n\n"
              .. "Independent of the zones below, so it stays correct when a talent changes max "
              .. "power -- unlike a percent zone, which silently moves.",
          order = 72.47,
          width = 0.5,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled)
          end,
          get = function() local cfg = GetSelectedConfig(); return cfg and cfg.display.textColorThresholdEnableMaxColor end,
          set = function(_, v)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.textColorThresholdEnableMaxColor = v
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType(); ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        textColorThresholdMaxColor = {
          type     = "color",
          name     = "Color",
          hasAlpha = true,
          order    = 72.48,
          width    = 0.5,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled
              and cfg.display.textColorThresholdEnableMaxColor)
          end,
          get = function()
            local cfg = GetSelectedConfig()
            local c = cfg and cfg.display.textColorThresholdMaxColor or {r=0, g=1, b=0, a=1}
            return c.r or 0, c.g or 1, c.b or 0, c.a or 1
          end,
          set = function(_, r, g, b, a)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.textColorThresholdMaxColor = {r=r, g=g, b=b, a=a}
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType(); ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        tctSpacerZone1 = {
          type = "description",
          name = " ",
          width = "full",
          order = 72.49,
        },
        -- T1
        textColorThresholdT1Enabled = {
          type  = "toggle", name = "Zone 1", order = 72.5, width = 0.55,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled)
          end,
          get = function() local cfg = GetSelectedConfig(); return cfg and cfg.display.textColorThresholdT1Enabled end,
          set = function(_, v)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.textColorThresholdT1Enabled = v
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType(); ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        textColorThresholdT1Value = {
          type = "range",
          name = function()
            local cfg = GetSelectedConfig()
            return (cfg and cfg.display.textColorThresholdFill) and "At % ≥" or "Below %"
          end,
          order = 72.51,
          min = 1, max = 100, step = 1, width = 0.85,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            if not ZoneUtil.TextThresholdIsPercent(cfg) then return true end
            if ZoneUtil.ZoneHasSpell(cfg, 1) then return true end
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled
              and cfg.display.textColorThresholdT1Enabled)
          end,
          get = function() local cfg = GetSelectedConfig(); return cfg and cfg.display.textColorThresholdT1Value or 15 end,
          set = function(_, v)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.textColorThresholdT1Value = v
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType(); ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        textColorThresholdT1Raw = {
          type = "input", dialogControl = "ArcUI_EditBox",
          name = function()
            local cfg = GetSelectedConfig()
            if ZoneUtil.ZoneHasSpell(cfg, 1) then return "Fallback" end
            return (cfg and cfg.display.textColorThresholdFill) and "At ≥" or "Below"
          end,
          desc = "Used when this zone has no spell, or when the chosen spell is unavailable in "
              .. "the current talent build.\n\nLeave empty to skip the zone entirely instead.",
          order = 72.511, width = 0.4,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            if ZoneUtil.TextThresholdIsPercent(cfg) and not ZoneUtil.ZoneHasSpell(cfg, 1) then
              return true
            end
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled
              and cfg.display.textColorThresholdT1Enabled)
          end,
          get = function()
            local cfg = GetSelectedConfig()
            local v = cfg and cfg.display.textColorThresholdT1Value
            if v == false then return "" end
            if v == nil and ZoneUtil.ZoneHasSpell(cfg, 1) then return "" end
            return tostring(v or 15)
          end,
          set = function(_, v)
            local cfg = GetSelectedConfig()
            if cfg then
              local num = tonumber(v)
            if num then
              cfg.display.textColorThresholdT1Value = num
            elseif v == nil or v:trim() == "" then
              cfg.display.textColorThresholdT1Value = false
            else
              cfg.display.textColorThresholdT1Value = 15
            end
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType(); ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        textColorThresholdT1Spell = {
          type = "multiselect",
          dialogControl = "Dropdown",
          name = "Spell", order = 72.512, width = 1.15,
          desc = "Trigger this zone at a spell's cost instead of a fixed number, so it follows "
              .. "talents and cost-reduction procs on its own. Only spells that cost this bar's "
              .. "resource are listed, with their current cost in brackets.",
          values = function() return ZoneUtil.ZoneSpellChoices(GetSelectedConfig(), 1) end,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            if not ZoneUtil.ResourceBarPowerType(cfg) then return true end
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled
              and cfg.display.textColorThresholdT1Enabled)
          end,
          get = function(_, key)
            local set = ZoneUtil.ZoneSpells(GetSelectedConfig(), 1)
            return set ~= nil and set[key] == true
          end,
          set = function(_, key, value)
            local cfg = GetSelectedConfig()
            if cfg then
              local set = cfg.display.textColorThresholdT1Spells
              if type(set) ~= "table" then
                set = {}
                local legacy = cfg.display.textColorThresholdT1Spell
                if legacy then set[tostring(legacy)] = true end
                cfg.display.textColorThresholdT1Spells = set
              end
              cfg.display.textColorThresholdT1Spell = nil
              set[key] = value or nil
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType(); ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        textColorThresholdT1Color = {
          type = "color", name = "Color", hasAlpha = true, order = 72.52, width = 0.45,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled
              and cfg.display.textColorThresholdT1Enabled)
          end,
          get = function()
            local cfg = GetSelectedConfig()
            local c = cfg and cfg.display.textColorThresholdT1Color or {r=1, g=0.6, b=0.8, a=1}
            return c.r or 1, c.g or 0.6, c.b or 0.8, c.a or 1
          end,
          set = function(_, r, g, b, a)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.textColorThresholdT1Color = {r=r, g=g, b=b, a=a}
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType(); ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        tctSpacerZone2 = {
          type = "description",
          name = " ",
          width = "full",
          order = 72.59,
        },
        -- T2
        textColorThresholdT2Enabled = {
          type  = "toggle", name = "Zone 2", order = 72.6, width = 0.55,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled)
          end,
          get = function() local cfg = GetSelectedConfig(); return cfg and cfg.display.textColorThresholdT2Enabled end,
          set = function(_, v)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.textColorThresholdT2Enabled = v
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType(); ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        textColorThresholdT2Value = {
          type = "range",
          name = function()
            local cfg = GetSelectedConfig()
            return (cfg and cfg.display.textColorThresholdFill) and "At % ≥" or "Below %"
          end,
          order = 72.61,
          min = 1, max = 100, step = 1, width = 0.85,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            if not ZoneUtil.TextThresholdIsPercent(cfg) then return true end
            if ZoneUtil.ZoneHasSpell(cfg, 2) then return true end
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled
              and cfg.display.textColorThresholdT2Enabled)
          end,
          get = function() local cfg = GetSelectedConfig(); return cfg and cfg.display.textColorThresholdT2Value or 30 end,
          set = function(_, v)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.textColorThresholdT2Value = v
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType(); ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        textColorThresholdT2Raw = {
          type = "input", dialogControl = "ArcUI_EditBox",
          name = function()
            local cfg = GetSelectedConfig()
            if ZoneUtil.ZoneHasSpell(cfg, 2) then return "Fallback" end
            return (cfg and cfg.display.textColorThresholdFill) and "At ≥" or "Below"
          end,
          desc = "Used when this zone has no spell, or when the chosen spell is unavailable in "
              .. "the current talent build.\n\nLeave empty to skip the zone entirely instead.",
          order = 72.611, width = 0.4,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            if ZoneUtil.TextThresholdIsPercent(cfg) and not ZoneUtil.ZoneHasSpell(cfg, 2) then
              return true
            end
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled
              and cfg.display.textColorThresholdT2Enabled)
          end,
          get = function()
            local cfg = GetSelectedConfig()
            local v = cfg and cfg.display.textColorThresholdT2Value
            if v == false then return "" end
            if v == nil and ZoneUtil.ZoneHasSpell(cfg, 2) then return "" end
            return tostring(v or 30)
          end,
          set = function(_, v)
            local cfg = GetSelectedConfig()
            if cfg then
              local num = tonumber(v)
            if num then
              cfg.display.textColorThresholdT2Value = num
            elseif v == nil or v:trim() == "" then
              cfg.display.textColorThresholdT2Value = false
            else
              cfg.display.textColorThresholdT2Value = 30
            end
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType(); ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        textColorThresholdT2Spell = {
          type = "multiselect",
          dialogControl = "Dropdown",
          name = "Spell", order = 72.612, width = 1.15,
          desc = "Trigger this zone at a spell's cost instead of a fixed number, so it follows "
              .. "talents and cost-reduction procs on its own. Only spells that cost this bar's "
              .. "resource are listed, with their current cost in brackets.",
          values = function() return ZoneUtil.ZoneSpellChoices(GetSelectedConfig(), 2) end,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            if not ZoneUtil.ResourceBarPowerType(cfg) then return true end
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled
              and cfg.display.textColorThresholdT2Enabled)
          end,
          get = function(_, key)
            local set = ZoneUtil.ZoneSpells(GetSelectedConfig(), 2)
            return set ~= nil and set[key] == true
          end,
          set = function(_, key, value)
            local cfg = GetSelectedConfig()
            if cfg then
              local set = cfg.display.textColorThresholdT2Spells
              if type(set) ~= "table" then
                set = {}
                local legacy = cfg.display.textColorThresholdT2Spell
                if legacy then set[tostring(legacy)] = true end
                cfg.display.textColorThresholdT2Spells = set
              end
              cfg.display.textColorThresholdT2Spell = nil
              set[key] = value or nil
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType(); ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        textColorThresholdT2Color = {
          type = "color", name = "Color", hasAlpha = true, order = 72.62, width = 0.45,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled
              and cfg.display.textColorThresholdT2Enabled)
          end,
          get = function()
            local cfg = GetSelectedConfig()
            local c = cfg and cfg.display.textColorThresholdT2Color or {r=0.5, g=1, b=0.5, a=1}
            return c.r or 0.5, c.g or 1, c.b or 0.5, c.a or 1
          end,
          set = function(_, r, g, b, a)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.textColorThresholdT2Color = {r=r, g=g, b=b, a=a}
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType(); ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        tctSpacerZone3 = {
          type = "description",
          name = " ",
          width = "full",
          order = 72.69,
        },
        -- T3
        textColorThresholdT3Enabled = {
          type  = "toggle", name = "Zone 3", order = 72.7, width = 0.55,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled)
          end,
          get = function() local cfg = GetSelectedConfig(); return cfg and cfg.display.textColorThresholdT3Enabled end,
          set = function(_, v)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.textColorThresholdT3Enabled = v
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType(); ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        textColorThresholdT3Value = {
          type = "range",
          name = function()
            local cfg = GetSelectedConfig()
            return (cfg and cfg.display.textColorThresholdFill) and "At % ≥" or "Below %"
          end,
          order = 72.71,
          min = 1, max = 100, step = 1, width = 0.85,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            if not ZoneUtil.TextThresholdIsPercent(cfg) then return true end
            if ZoneUtil.ZoneHasSpell(cfg, 3) then return true end
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled
              and cfg.display.textColorThresholdT3Enabled)
          end,
          get = function() local cfg = GetSelectedConfig(); return cfg and cfg.display.textColorThresholdT3Value or 90 end,
          set = function(_, v)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.textColorThresholdT3Value = v
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType(); ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        textColorThresholdT3Raw = {
          type = "input", dialogControl = "ArcUI_EditBox",
          name = function()
            local cfg = GetSelectedConfig()
            if ZoneUtil.ZoneHasSpell(cfg, 3) then return "Fallback" end
            return (cfg and cfg.display.textColorThresholdFill) and "At ≥" or "Below"
          end,
          desc = "Used when this zone has no spell, or when the chosen spell is unavailable in "
              .. "the current talent build.\n\nLeave empty to skip the zone entirely instead.",
          order = 72.711, width = 0.4,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            if ZoneUtil.TextThresholdIsPercent(cfg) and not ZoneUtil.ZoneHasSpell(cfg, 3) then
              return true
            end
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled
              and cfg.display.textColorThresholdT3Enabled)
          end,
          get = function()
            local cfg = GetSelectedConfig()
            local v = cfg and cfg.display.textColorThresholdT3Value
            if v == false then return "" end
            if v == nil and ZoneUtil.ZoneHasSpell(cfg, 3) then return "" end
            return tostring(v or 90)
          end,
          set = function(_, v)
            local cfg = GetSelectedConfig()
            if cfg then
              local num = tonumber(v)
            if num then
              cfg.display.textColorThresholdT3Value = num
            elseif v == nil or v:trim() == "" then
              cfg.display.textColorThresholdT3Value = false
            else
              cfg.display.textColorThresholdT3Value = 90
            end
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType(); ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        textColorThresholdT3Spell = {
          type = "multiselect",
          dialogControl = "Dropdown",
          name = "Spell", order = 72.712, width = 1.15,
          desc = "Trigger this zone at a spell's cost instead of a fixed number, so it follows "
              .. "talents and cost-reduction procs on its own. Only spells that cost this bar's "
              .. "resource are listed, with their current cost in brackets.",
          values = function() return ZoneUtil.ZoneSpellChoices(GetSelectedConfig(), 3) end,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            if not ZoneUtil.ResourceBarPowerType(cfg) then return true end
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled
              and cfg.display.textColorThresholdT3Enabled)
          end,
          get = function(_, key)
            local set = ZoneUtil.ZoneSpells(GetSelectedConfig(), 3)
            return set ~= nil and set[key] == true
          end,
          set = function(_, key, value)
            local cfg = GetSelectedConfig()
            if cfg then
              local set = cfg.display.textColorThresholdT3Spells
              if type(set) ~= "table" then
                set = {}
                local legacy = cfg.display.textColorThresholdT3Spell
                if legacy then set[tostring(legacy)] = true end
                cfg.display.textColorThresholdT3Spells = set
              end
              cfg.display.textColorThresholdT3Spell = nil
              set[key] = value or nil
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType(); ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        textColorThresholdT3Color = {
          type = "color", name = "Color", hasAlpha = true, order = 72.72, width = 0.45,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled
              and cfg.display.textColorThresholdT3Enabled)
          end,
          get = function()
            local cfg = GetSelectedConfig()
            local c = cfg and cfg.display.textColorThresholdT3Color or {r=1, g=0.3, b=0.3, a=1}
            return c.r or 1, c.g or 0.3, c.b or 0.3, c.a or 1
          end,
          set = function(_, r, g, b, a)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.textColorThresholdT3Color = {r=r, g=g, b=b, a=a}
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType(); ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        tctSpacerZone4 = {
          type = "description",
          name = " ",
          width = "full",
          order = 72.79,
        },
        -- T4
        textColorThresholdT4Enabled = {
          type  = "toggle", name = "Zone 4", order = 72.8, width = 0.55,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled)
          end,
          get = function() local cfg = GetSelectedConfig(); return cfg and cfg.display.textColorThresholdT4Enabled end,
          set = function(_, v)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.textColorThresholdT4Enabled = v
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType(); ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        textColorThresholdT4Value = {
          type = "range",
          name = function()
            local cfg = GetSelectedConfig()
            return (cfg and cfg.display.textColorThresholdFill) and "At % ≥" or "Below %"
          end,
          order = 72.81,
          min = 1, max = 100, step = 1, width = 0.85,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            if not ZoneUtil.TextThresholdIsPercent(cfg) then return true end
            if ZoneUtil.ZoneHasSpell(cfg, 4) then return true end
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled
              and cfg.display.textColorThresholdT4Enabled)
          end,
          get = function() local cfg = GetSelectedConfig(); return cfg and cfg.display.textColorThresholdT4Value or 100 end,
          set = function(_, v)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.textColorThresholdT4Value = v
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType(); ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        textColorThresholdT4Raw = {
          type = "input", dialogControl = "ArcUI_EditBox",
          name = function()
            local cfg = GetSelectedConfig()
            if ZoneUtil.ZoneHasSpell(cfg, 4) then return "Fallback" end
            return (cfg and cfg.display.textColorThresholdFill) and "At ≥" or "Below"
          end,
          desc = "Used when this zone has no spell, or when the chosen spell is unavailable in "
              .. "the current talent build.\n\nLeave empty to skip the zone entirely instead.",
          order = 72.811, width = 0.4,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            if ZoneUtil.TextThresholdIsPercent(cfg) and not ZoneUtil.ZoneHasSpell(cfg, 4) then
              return true
            end
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled
              and cfg.display.textColorThresholdT4Enabled)
          end,
          get = function()
            local cfg = GetSelectedConfig()
            local v = cfg and cfg.display.textColorThresholdT4Value
            if v == false then return "" end
            if v == nil and ZoneUtil.ZoneHasSpell(cfg, 4) then return "" end
            return tostring(v or 100)
          end,
          set = function(_, v)
            local cfg = GetSelectedConfig()
            if cfg then
              local num = tonumber(v)
            if num then
              cfg.display.textColorThresholdT4Value = num
            elseif v == nil or v:trim() == "" then
              cfg.display.textColorThresholdT4Value = false
            else
              cfg.display.textColorThresholdT4Value = 100
            end
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType(); ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        textColorThresholdT4Spell = {
          type = "multiselect",
          dialogControl = "Dropdown",
          name = "Spell", order = 72.812, width = 1.15,
          desc = "Trigger this zone at a spell's cost instead of a fixed number, so it follows "
              .. "talents and cost-reduction procs on its own. Only spells that cost this bar's "
              .. "resource are listed, with their current cost in brackets.",
          values = function() return ZoneUtil.ZoneSpellChoices(GetSelectedConfig(), 4) end,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            if not ZoneUtil.ResourceBarPowerType(cfg) then return true end
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled
              and cfg.display.textColorThresholdT4Enabled)
          end,
          get = function(_, key)
            local set = ZoneUtil.ZoneSpells(GetSelectedConfig(), 4)
            return set ~= nil and set[key] == true
          end,
          set = function(_, key, value)
            local cfg = GetSelectedConfig()
            if cfg then
              local set = cfg.display.textColorThresholdT4Spells
              if type(set) ~= "table" then
                set = {}
                local legacy = cfg.display.textColorThresholdT4Spell
                if legacy then set[tostring(legacy)] = true end
                cfg.display.textColorThresholdT4Spells = set
              end
              cfg.display.textColorThresholdT4Spell = nil
              set[key] = value or nil
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType(); ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        textColorThresholdT4Color = {
          type = "color", name = "Color", hasAlpha = true, order = 72.82, width = 0.45,
          hidden = function()
            if IsIconMode() or collapsedSections.stackText then return true end
            if not IsResourceBar() then return true end
            local cfg = GetSelectedConfig()
            return not (cfg and cfg.display.showText and cfg.display.textColorThresholdEnabled
              and cfg.display.textColorThresholdT4Enabled)
          end,
          get = function()
            local cfg = GetSelectedConfig()
            local c = cfg and cfg.display.textColorThresholdT4Color or {r=1, g=1, b=0.3, a=1}
            return c.r or 1, c.g or 1, c.b or 0.3, c.a or 1
          end,
          set = function(_, r, g, b, a)
            local cfg = GetSelectedConfig()
            if cfg then
              cfg.display.textColorThresholdT4Color = {r=r, g=g, b=b, a=a}
              if ns.Resources and ns.Resources.ClearTextColorCurves then
                local _, barNum = GetSelectedBarType(); ns.Resources.ClearTextColorCurves(tonumber(barNum))
              end
              RefreshBar()
            end
          end,
        },
        },
      },







      font = {
        type = "select",
        dialogControl = "LSM30_Font",
        name = "Font",
        values = GetFonts,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.font or "2002 Bold"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.font = value
            RefreshBar()
          end
        end,
        order = 73,
        width = 1.0,  -- Fits font names like "Friz Quadrata TT"
        hidden = function()
          if IsIconMode() or collapsedSections.stackText then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showText)
        end
      },
      fontSize = {
        type = "range",
        name = "Size",
        min = 4, max = 128, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.fontSize or 20
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.fontSize = value
            RefreshBar()
          end
        end,
        order = 74,
        width = 1.0,
        hidden = function()
          if IsIconMode() or collapsedSections.stackText then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showText)
        end
      },
      textOutline = {
        type = "select",
        name = "Outline",
        values = { NONE = "None", OUTLINE = "Thin", THICKOUTLINE = "Thick" },
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.textOutline or "THICKOUTLINE"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.textOutline = value
            RefreshBar()
          end
        end,
        order = 74.1,
        width = 0.55,
        hidden = function()
          if IsIconMode() or collapsedSections.stackText then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showText)
        end
      },
      textShadow = {
        type = "toggle",
        name = "Shadow",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.textShadow
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.textShadow = value
            RefreshBar()
          end
        end,
        order = 74.2,
        width = 0.6,
        hidden = function()
          if IsIconMode() or collapsedSections.stackText then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showText)
        end
      },
      textAnchor = {
        type = "select",
        name = "Text Anchor",
        desc = "Anchor text to bar position (FREE allows drag positioning)",
        values = {
          ["CENTER"] = "Center",
          ["CENTERLEFT"] = "Center Left",
          ["CENTERRIGHT"] = "Center Right",
          ["TOP"] = "Top",
          ["BOTTOM"] = "Bottom",
          ["LEFT"] = "Left",
          ["RIGHT"] = "Right",
          ["TOPLEFT"] = "Top Left",
          ["TOPRIGHT"] = "Top Right",
          ["BOTTOMLEFT"] = "Bottom Left",
          ["BOTTOMRIGHT"] = "Bottom Right",
          ["OUTERTOP"] = "Outer Top",
          ["OUTERBOTTOM"] = "Outer Bottom",
          ["OUTERLEFT"] = "Outer Left",
          ["OUTERRIGHT"] = "Outer Right",
          ["OUTERCENTERLEFT"] = "Outer Center Left",
          ["OUTERCENTERRIGHT"] = "Outer Center Right",
          ["OUTERTOPLEFT"] = "Outer Top Left",
          ["OUTERTOPRIGHT"] = "Outer Top Right",
          ["OUTERBOTTOMLEFT"] = "Outer Bottom Left",
          ["OUTERBOTTOMRIGHT"] = "Outer Bottom Right",
          ["FREE"] = "Free (Drag)"
        },
        sorting = {
          "CENTER", "CENTERLEFT", "CENTERRIGHT",
          "TOP", "BOTTOM", "LEFT", "RIGHT", 
          "TOPLEFT", "TOPRIGHT", "BOTTOMLEFT", "BOTTOMRIGHT",
          "OUTERTOP", "OUTERBOTTOM", "OUTERLEFT", "OUTERRIGHT",
          "OUTERCENTERLEFT", "OUTERCENTERRIGHT",
          "OUTERTOPLEFT", "OUTERTOPRIGHT", "OUTERBOTTOMLEFT", "OUTERBOTTOMRIGHT",
          "FREE"
        },
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.textAnchor or "OUTERTOP"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.textAnchor = value
            -- Reset offsets to 0 when anchor changes
            cfg.display.textAnchorOffsetX = 0
            cfg.display.textAnchorOffsetY = 0
            RefreshBar()
          end
        end,
        order = 74.5,
        width = 1.4,
        hidden = function()
          if IsIconMode() or collapsedSections.stackText then return true end
          if IsChargeBar() or IsCooldownDurationBar() then return true end  -- Hide for charge/duration bars (use Charge Text Anchor)
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showText)
        end
      },
      textLocked = {
        type = "toggle",
        name = "Lock Text",
        desc = "Lock resource text position (prevents accidental dragging)",
        get = function()
          local cfg = GetSelectedConfig()
          if not cfg then return true end
          if cfg.display.textLocked == nil then return true end
          return cfg.display.textLocked
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.textLocked = value
            RefreshBar()
          end
        end,
        order = 74.51,
        width = 0.55,
        hidden = function()
          if IsIconMode() or collapsedSections.stackText then return true end
          if IsChargeBar() or IsCooldownDurationBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showText)
        end
      },
      textAnchorOffsetX = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "X Offset",
        desc = "Horizontal offset from anchor point",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.display.textAnchorOffsetX or 0)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.textAnchorOffsetX = tonumber(value) or 0
            RefreshBar()
          end
        end,
        order = 74.6,
        width = 0.35,
        hidden = function()
          if IsIconMode() or collapsedSections.stackText then return true end
          if IsChargeBar() or IsCooldownDurationBar() then return true end  -- Hide for charge/duration bars
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showText)
        end
      },
      textAnchorOffsetY = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "Y Offset",
        desc = "Vertical offset from anchor point",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.display.textAnchorOffsetY or 0)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.textAnchorOffsetY = tonumber(value) or 0
            RefreshBar()
          end
        end,
        order = 74.7,
        width = 0.35,
        hidden = function()
          if IsIconMode() or collapsedSections.stackText then return true end
          if IsChargeBar() or IsCooldownDurationBar() then return true end  -- Hide for charge/duration bars
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showText)
        end
      },
      
      -- Charge bar specific: Show max value (/2)
      showMaxText = {
        type = "toggle",
        name = "Show Max",
        desc = "Show the maximum charges (e.g. '/2' in '2/2')",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.showMaxText ~= false  -- Default true
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.showMaxText = value
            RefreshBar()
          end
        end,
        order = 75.1,
        width = 1.1,
        hidden = function()
          if IsIconMode() or collapsedSections.stackText then return true end
          return not IsChargeBar() and not IsCooldownDurationBar()
        end
      },
      
      -- Charge bar specific: Charge text anchor
      chargeTextAnchor = {
        type = "select",
        name = "Charge Text Anchor",
        desc = "Position of the charge count text (e.g. 2/2)",
        values = {
          ["TOPRIGHT"] = "Top Right",
          ["TOPLEFT"] = "Top Left",
          ["BOTTOMRIGHT"] = "Bottom Right",
          ["BOTTOMLEFT"] = "Bottom Left",
          ["RIGHT"] = "Right",
          ["LEFT"] = "Left",
          ["CENTER"] = "Center",
        },
        sorting = {"TOPRIGHT", "TOPLEFT", "RIGHT", "LEFT", "CENTER", "BOTTOMRIGHT", "BOTTOMLEFT"},
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.chargeTextAnchor or "TOPRIGHT"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.chargeTextAnchor = value
            -- Reset offsets when anchor changes
            cfg.display.chargeTextOffsetX = 0
            cfg.display.chargeTextOffsetY = 0
            RefreshBar()
          end
        end,
        order = 75.2,
        width = 1.3,
        hidden = function()
          if IsIconMode() or collapsedSections.stackText then return true end
          local cfg = GetSelectedConfig()
          return (not IsChargeBar() and not IsCooldownDurationBar()) or not (cfg and cfg.display.showText)
        end
      },
      -- Stack text strata
      stackTextStrata = {
        type = "select",
        name = "Strata",
        desc = "Frame strata for charge/stack text. Higher strata appears above lower strata.",
        values = {
          ["BACKGROUND"] = "BACKGROUND",
          ["LOW"] = "LOW",
          ["MEDIUM"] = "MEDIUM",
          ["HIGH"] = "HIGH",
          ["DIALOG"] = "DIALOG",
          ["TOOLTIP"] = "TOOLTIP",
        },
        sorting = {"BACKGROUND", "LOW", "MEDIUM", "HIGH", "DIALOG", "TOOLTIP"},
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.stackTextStrata or cfg.display.barFrameStrata or "HIGH"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.stackTextStrata = value
            RefreshBar()
          end
        end,
        order = 75.22,
        width = 0.9,
        hidden = function()
          if IsIconMode() or collapsedSections.stackText then return true end
          local cfg = GetSelectedConfig()
          -- Show for any bar with text enabled
          return not (cfg and cfg.display.showText)
        end
      },
      -- Stack text level
      stackTextLevel = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "Level",
        desc = "Frame level (1-500). Text is 3 levels higher than bar by default.",
        get = function()
          local cfg = GetSelectedConfig()
          local barLevel = cfg and cfg.display.barFrameLevel or 10
          -- resource bars put their text at bar level + 100 by default
          -- (ns.Resources ApplyAppearance), other bars at + 3
          local default = barLevel + (IsResourceBar() and 100 or 3)
          return tostring(cfg and cfg.display.stackTextLevel or default)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            local num = tonumber(value)
            if num and num >= 1 and num <= 500 then
              cfg.display.stackTextLevel = num
              RefreshBar()
            end
          end
        end,
        order = 75.23,
        width = 0.35,
        hidden = function()
          if IsIconMode() or collapsedSections.stackText then return true end
          local cfg = GetSelectedConfig()
          -- Show for any bar with text enabled
          return not (cfg and cfg.display.showText)
        end
      },
      
      -- Charge bar specific: Charge text X offset
      chargeTextOffsetX = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "X Offset",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.display.chargeTextOffsetX or 0)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.chargeTextOffsetX = tonumber(value) or 0
            RefreshBar()
          end
        end,
        order = 75.3,
        width = 0.35,
        hidden = function()
          if IsIconMode() or collapsedSections.stackText then return true end
          local cfg = GetSelectedConfig()
          return (not IsChargeBar() and not IsCooldownDurationBar()) or not (cfg and cfg.display.showText)
        end
      },
      
      -- Charge bar specific: Charge text Y offset
      chargeTextOffsetY = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "Y Offset",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.display.chargeTextOffsetY or 0)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.chargeTextOffsetY = tonumber(value) or 0
            RefreshBar()
          end
        end,
        order = 75.4,
        width = 0.35,
        hidden = function()
          if IsIconMode() or collapsedSections.stackText then return true end
          local cfg = GetSelectedConfig()
          return (not IsChargeBar() and not IsCooldownDurationBar()) or not (cfg and cfg.display.showText)
        end
      },
      
      -- ============================================================
      -- DURATION TEXT
      -- ============================================================
      durationHeader = {
        type = "toggle",
        name = "Duration Text",
        desc = "Click to expand/collapse",
        dialogControl = "CollapsibleHeader",
        get = function() return not collapsedSections.durationText end,
        set = function(info, value) collapsedSections.durationText = not value end,
        order = 76,
        width = "full",
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() or (IsResourceBar() and not IsMaelstromIconsBar()) end
      },
      -- ---- Enable ----
      showDuration = {
        type = "toggle",
        name = "Show Duration",
        desc = "Display buff duration from CD Manager",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.showDuration
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.showDuration = value
            RefreshBar()
          end
        end,
        order = 76.10,
        width = 1.0,
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() or (IsResourceBar() and not IsMaelstromIconsBar()) or collapsedSections.durationText end
      },
      showZeroWhenReady = {
        type = "toggle",
        name = "Show 0 When Ready",
        desc = "Show '0' instead of hiding duration text when spell is ready",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.showZeroWhenReady
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.showZeroWhenReady = value
            RefreshBar()
          end
        end,
        order = 76.11,
        width = 1.6,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          -- Only show for cooldown bars (cd_cooldown and cd_charge), not aura bars
          if not IsCooldownBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration)
        end
      },
      durTextEnableBreak = { type = "description", name = "", width = "full", order = 76.12,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration)
        end },

      -- ---- Text style: glyph (font / size / outline) then look (color / shadow / decimals) ----
      durationFont = {
        type = "select",
        dialogControl = "LSM30_Font",
        name = "Font",
        values = GetFonts,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.durationFont or "2002 Bold"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationFont = value
            RefreshBar()
          end
        end,
        order = 76.20,
        width = 1.3,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration)
        end
      },
      durationFontSize = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "Size",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.display.durationFontSize or 18)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationFontSize = tonumber(value) or 18
            RefreshBar()
          end
        end,
        order = 76.21,
        width = 0.5,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration)
        end
      },
      durationOutline = {
        type = "select",
        name = "Outline",
        values = { NONE = "None", OUTLINE = "Thin", THICKOUTLINE = "Thick" },
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.durationOutline or "THICKOUTLINE"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationOutline = value
            RefreshBar()
          end
        end,
        order = 76.22,
        width = 0.8,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration)
        end
      },
      durTextStyleBreak1 = { type = "description", name = "", width = "full", order = 76.23,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration)
        end },
      durationColor = {
        type = "color",
        name = "Color",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.durationColor then
            local c = cfg.display.durationColor
            return c.r, c.g, c.b, c.a or 1
          end
          return 1, 1, 1, 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationColor = {r=r, g=g, b=b, a=a}
            UpdateBar()
          end
        end,
        order = 76.24,
        width = 0.7,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration)
        end
      },
      durationShadow = {
        type = "toggle",
        name = "Shadow",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.durationShadow
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationShadow = value
            RefreshBar()
          end
        end,
        order = 76.25,
        width = 0.7,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration)
        end
      },
      durationDecimals = {
        type = "select",
        name = "Decimals",
        desc = "Round duration to X decimal places",
        values = {
          [0] = "0 (27)",
          [1] = "1 (27.4)",
          [2] = "2 (27.44)",
          [3] = "3 (27.448)"
        },
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.durationDecimals or 1
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationDecimals = value
            RefreshBar()
          end
        end,
        order = 76.26,
        width = 1.0,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          if IsMaelstromIconsBar() then return true end  -- Native Cooldown frame has no decimal API
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration)
        end
      },
      durTextStyleBreak2 = { type = "description", name = "", width = "full", order = 76.27,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration)
        end },

      -- ---- Position & layering ----
      durationAnchor = {
        type = "select",
        name = "Anchor",
        desc = "Where to anchor duration text relative to bar",
        values = {
          ["CENTER"] = "Center",
          ["CENTERLEFT"] = "Center Left",
          ["CENTERRIGHT"] = "Center Right",
          ["TOP"] = "Top",
          ["BOTTOM"] = "Bottom",
          ["LEFT"] = "Left",
          ["RIGHT"] = "Right",
          ["TOPLEFT"] = "Top Left",
          ["TOPRIGHT"] = "Top Right",
          ["BOTTOMLEFT"] = "Bottom Left",
          ["BOTTOMRIGHT"] = "Bottom Right",
          ["OUTERTOP"] = "Outer Top",
          ["OUTERBOTTOM"] = "Outer Bottom",
          ["OUTERLEFT"] = "Outer Left",
          ["OUTERRIGHT"] = "Outer Right",
          ["OUTERCENTERLEFT"] = "Outer Center Left",
          ["OUTERCENTERRIGHT"] = "Outer Center Right",
          ["OUTERTOPLEFT"] = "Outer Top Left",
          ["OUTERTOPRIGHT"] = "Outer Top Right",
          ["OUTERBOTTOMLEFT"] = "Outer Bottom Left",
          ["OUTERBOTTOMRIGHT"] = "Outer Bottom Right"
        },
        sorting = {
          "CENTER", "CENTERLEFT", "CENTERRIGHT",
          "TOP", "BOTTOM", "LEFT", "RIGHT", 
          "TOPLEFT", "TOPRIGHT", "BOTTOMLEFT", "BOTTOMRIGHT",
          "OUTERTOP", "OUTERBOTTOM", "OUTERLEFT", "OUTERRIGHT",
          "OUTERCENTERLEFT", "OUTERCENTERRIGHT",
          "OUTERTOPLEFT", "OUTERTOPRIGHT", "OUTERBOTTOMLEFT", "OUTERBOTTOMRIGHT"
        },
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.durationAnchor or "CENTER"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationAnchor = value
            cfg.display.durationAnchorOffsetX = 0
            cfg.display.durationAnchorOffsetY = 0
            RefreshBar()
          end
        end,
        order = 76.30,
        width = 1.5,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if (IsResourceBar() and not IsMaelstromIconsBar()) or IsChargeBar() then return true end  -- Hide for resource/charge bars only
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration)
        end
      },
      durationAnchorOffsetX = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "X Offset",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.display.durationAnchorOffsetX or 0)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationAnchorOffsetX = tonumber(value) or 0
            RefreshBar()
          end
        end,
        order = 76.31,
        width = 0.5,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if (IsResourceBar() and not IsMaelstromIconsBar()) or IsChargeBar() then return true end  -- Hide for resource/charge bars only
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration)
        end
      },
      durationAnchorOffsetY = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "Y Offset",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.display.durationAnchorOffsetY or 0)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationAnchorOffsetY = tonumber(value) or 0
            RefreshBar()
          end
        end,
        order = 76.32,
        width = 0.5,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if (IsResourceBar() and not IsMaelstromIconsBar()) or IsChargeBar() then return true end  -- Hide for resource/charge bars only
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration)
        end
      },

      durTextPosBreak = { type = "description", name = "", width = "full", order = 76.36,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration)
        end },

      -- ============================================================
      -- CONDITIONAL COLOR -- recolor the countdown TEXT by seconds remaining,
      -- driven by the game (no per-frame updates), independent of the bar fill.
      -- One band per row so the Below / value / Color columns line up.
      -- ============================================================
      durationCondColorHeader = {
        type = "header", name = "Conditional Color", order = 76.40,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration)
        end,
      },
      durationTextColorEnabled = {
        type = "toggle",
        name = "Color by Remaining Time",
        desc = "Recolor the duration text as it runs down, using the seconds thresholds below. Above the highest threshold the Color above shows. Driven by the game with no per-frame updates.",
        get = function() local cfg = GetSelectedConfig(); return cfg and cfg.display.durationTextColorEnabled end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then cfg.display.durationTextColorEnabled = value; UpdateBar() end
        end,
        order = 76.41, width = 2.0,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration)
        end,
      },
      durationCondColorHint = {
        type = "description",
        name = "Recolor the countdown when fewer than this many seconds remain. The lowest value reached wins.",
        fontSize = "medium",
        order = 76.42,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration and cfg.display.durationTextColorEnabled)
        end,
      },

      durationTextThreshold2Enable = {
        type = "toggle", name = "Below", desc = "Enable this threshold band.",
        get = function() local cfg = GetSelectedConfig(); return cfg and cfg.display.durationTextThreshold2Enabled end,
        set = function(info, value) local cfg = GetSelectedConfig(); if cfg then cfg.display.durationTextThreshold2Enabled = value; UpdateBar() end end,
        order = 76.43, width = 0.5,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration and cfg.display.durationTextColorEnabled)
        end,
      },
      durationTextThreshold2Value = {
        type = "input", dialogControl = "ArcUI_EditBox", name = "",
        desc = "Recolor when fewer than this many seconds remain.",
        get = function() local cfg = GetSelectedConfig(); if cfg and cfg.display.durationTextThreshold2Value then return tostring(cfg.display.durationTextThreshold2Value) end return "75" end,
        set = function(info, value) local cfg = GetSelectedConfig(); if cfg then cfg.display.durationTextThreshold2Value = tonumber(value) or 75; UpdateBar() end end,
        order = 76.431, width = 0.5,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration and cfg.display.durationTextColorEnabled)
        end,
        disabled = function() local cfg = GetSelectedConfig(); return not (cfg and cfg.display.durationTextThreshold2Enabled) end,
      },
      durationTextThreshold2Color = {
        type = "color", name = "Color", hasAlpha = true,
        get = function() local cfg = GetSelectedConfig(); if cfg and cfg.display.durationTextThreshold2Color then local c = cfg.display.durationTextThreshold2Color; return c.r, c.g, c.b, c.a or 1 end return 0.8, 0.8, 0, 1 end,
        set = function(info, r, g, b, a) local cfg = GetSelectedConfig(); if cfg then cfg.display.durationTextThreshold2Color = {r=r, g=g, b=b, a=a}; UpdateBar() end end,
        order = 76.432, width = 0.8,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration and cfg.display.durationTextColorEnabled)
        end,
        disabled = function() local cfg = GetSelectedConfig(); return not (cfg and cfg.display.durationTextThreshold2Enabled) end,
      },
      durationTextBand2Break = { type = "description", name = "", width = "full", order = 76.433,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration and cfg.display.durationTextColorEnabled)
        end },

      durationTextThreshold3Enable = {
        type = "toggle", name = "Below", desc = "Enable this threshold band.",
        get = function() local cfg = GetSelectedConfig(); return cfg and cfg.display.durationTextThreshold3Enabled end,
        set = function(info, value) local cfg = GetSelectedConfig(); if cfg then cfg.display.durationTextThreshold3Enabled = value; UpdateBar() end end,
        order = 76.44, width = 0.5,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration and cfg.display.durationTextColorEnabled)
        end,
      },
      durationTextThreshold3Value = {
        type = "input", dialogControl = "ArcUI_EditBox", name = "",
        desc = "Recolor when fewer than this many seconds remain.",
        get = function() local cfg = GetSelectedConfig(); if cfg and cfg.display.durationTextThreshold3Value then return tostring(cfg.display.durationTextThreshold3Value) end return "50" end,
        set = function(info, value) local cfg = GetSelectedConfig(); if cfg then cfg.display.durationTextThreshold3Value = tonumber(value) or 50; UpdateBar() end end,
        order = 76.441, width = 0.5,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration and cfg.display.durationTextColorEnabled)
        end,
        disabled = function() local cfg = GetSelectedConfig(); return not (cfg and cfg.display.durationTextThreshold3Enabled) end,
      },
      durationTextThreshold3Color = {
        type = "color", name = "Color", hasAlpha = true,
        get = function() local cfg = GetSelectedConfig(); if cfg and cfg.display.durationTextThreshold3Color then local c = cfg.display.durationTextThreshold3Color; return c.r, c.g, c.b, c.a or 1 end return 1, 0.5, 0, 1 end,
        set = function(info, r, g, b, a) local cfg = GetSelectedConfig(); if cfg then cfg.display.durationTextThreshold3Color = {r=r, g=g, b=b, a=a}; UpdateBar() end end,
        order = 76.442, width = 0.8,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration and cfg.display.durationTextColorEnabled)
        end,
        disabled = function() local cfg = GetSelectedConfig(); return not (cfg and cfg.display.durationTextThreshold3Enabled) end,
      },
      durationTextBand3Break = { type = "description", name = "", width = "full", order = 76.443,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration and cfg.display.durationTextColorEnabled)
        end },

      durationTextThreshold4Enable = {
        type = "toggle", name = "Below", desc = "Enable this threshold band.",
        get = function() local cfg = GetSelectedConfig(); return cfg and cfg.display.durationTextThreshold4Enabled end,
        set = function(info, value) local cfg = GetSelectedConfig(); if cfg then cfg.display.durationTextThreshold4Enabled = value; UpdateBar() end end,
        order = 76.45, width = 0.5,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration and cfg.display.durationTextColorEnabled)
        end,
      },
      durationTextThreshold4Value = {
        type = "input", dialogControl = "ArcUI_EditBox", name = "",
        desc = "Recolor when fewer than this many seconds remain.",
        get = function() local cfg = GetSelectedConfig(); if cfg and cfg.display.durationTextThreshold4Value then return tostring(cfg.display.durationTextThreshold4Value) end return "25" end,
        set = function(info, value) local cfg = GetSelectedConfig(); if cfg then cfg.display.durationTextThreshold4Value = tonumber(value) or 25; UpdateBar() end end,
        order = 76.451, width = 0.5,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration and cfg.display.durationTextColorEnabled)
        end,
        disabled = function() local cfg = GetSelectedConfig(); return not (cfg and cfg.display.durationTextThreshold4Enabled) end,
      },
      durationTextThreshold4Color = {
        type = "color", name = "Color", hasAlpha = true,
        get = function() local cfg = GetSelectedConfig(); if cfg and cfg.display.durationTextThreshold4Color then local c = cfg.display.durationTextThreshold4Color; return c.r, c.g, c.b, c.a or 1 end return 1, 0.3, 0, 1 end,
        set = function(info, r, g, b, a) local cfg = GetSelectedConfig(); if cfg then cfg.display.durationTextThreshold4Color = {r=r, g=g, b=b, a=a}; UpdateBar() end end,
        order = 76.452, width = 0.8,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration and cfg.display.durationTextColorEnabled)
        end,
        disabled = function() local cfg = GetSelectedConfig(); return not (cfg and cfg.display.durationTextThreshold4Enabled) end,
      },
      durationTextBand4Break = { type = "description", name = "", width = "full", order = 76.453,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration and cfg.display.durationTextColorEnabled)
        end },

      durationTextThreshold5Enable = {
        type = "toggle", name = "Below", desc = "Enable this threshold band (critical).",
        get = function() local cfg = GetSelectedConfig(); return cfg and cfg.display.durationTextThreshold5Enabled end,
        set = function(info, value) local cfg = GetSelectedConfig(); if cfg then cfg.display.durationTextThreshold5Enabled = value; UpdateBar() end end,
        order = 76.46, width = 0.5,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration and cfg.display.durationTextColorEnabled)
        end,
      },
      durationTextThreshold5Value = {
        type = "input", dialogControl = "ArcUI_EditBox", name = "",
        desc = "Recolor when fewer than this many seconds remain (critical).",
        get = function() local cfg = GetSelectedConfig(); if cfg and cfg.display.durationTextThreshold5Value then return tostring(cfg.display.durationTextThreshold5Value) end return "10" end,
        set = function(info, value) local cfg = GetSelectedConfig(); if cfg then cfg.display.durationTextThreshold5Value = tonumber(value) or 10; UpdateBar() end end,
        order = 76.461, width = 0.5,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration and cfg.display.durationTextColorEnabled)
        end,
        disabled = function() local cfg = GetSelectedConfig(); return not (cfg and cfg.display.durationTextThreshold5Enabled) end,
      },
      durationTextThreshold5Color = {
        type = "color", name = "Color", hasAlpha = true,
        get = function() local cfg = GetSelectedConfig(); if cfg and cfg.display.durationTextThreshold5Color then local c = cfg.display.durationTextThreshold5Color; return c.r, c.g, c.b, c.a or 1 end return 1, 0, 0, 1 end,
        set = function(info, r, g, b, a) local cfg = GetSelectedConfig(); if cfg then cfg.display.durationTextThreshold5Color = {r=r, g=g, b=b, a=a}; UpdateBar() end end,
        order = 76.462, width = 0.8,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          if IsResourceBar() and not IsMaelstromIconsBar() then return true end
          local cfg = GetSelectedConfig()
          return not (cfg and cfg.display.showDuration and cfg.display.durationTextColorEnabled)
        end,
        disabled = function() local cfg = GetSelectedConfig(); return not (cfg and cfg.display.durationTextThreshold5Enabled) end,
      },

      -- ============================================================
      -- CHARGE TIMER TEXT (charge bars only) -- the recharge countdown's own
      -- position; Free allows dragging, Dynamic centers on the recharging slot.
      -- ============================================================
      chargeTimerHeader = {
        type = "header", name = "Charge Timer Text", order = 76.50,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          local cfg = GetSelectedConfig()
          return not IsChargeBar() or not (cfg and cfg.display.showDuration)
        end,
      },
      -- Charge bar specific: Timer text anchor
      timerTextAnchor = {
        type = "select",
        name = "Timer Anchor",
        desc = "Position of the recharge timer text. FREE allows dragging.",
        values = {
          ["FREE"] = "Free (Draggable)",
          ["BOTTOMRIGHT"] = "Bottom Right",
          ["BOTTOMLEFT"] = "Bottom Left",
          ["TOPRIGHT"] = "Top Right",
          ["TOPLEFT"] = "Top Left",
          ["RIGHT"] = "Right",
          ["LEFT"] = "Left",
          ["CENTER"] = "Center",
        },
        sorting = {"FREE", "BOTTOMRIGHT", "BOTTOMLEFT", "RIGHT", "LEFT", "CENTER", "TOPRIGHT", "TOPLEFT"},
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.timerTextAnchor or "BOTTOMRIGHT"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.timerTextAnchor = value
            -- Disable dynamic mode when manually setting anchor
            if value ~= "SLOT" then
              cfg.display.dynamicTextOnSlot = false
            end
            RefreshBar()
          end
        end,
        order = 76.7,
        width = 1.2,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          local cfg = GetSelectedConfig()
          if not IsChargeBar() or not (cfg and cfg.display.showDuration) then return true end
          -- Hide anchor selector if dynamic mode is on
          return cfg.display.dynamicTextOnSlot
        end
      },
      -- Dynamic text positioning: centers on recharging slot
      dynamicTextOnSlot = {
        type = "toggle",
        name = "Dynamic Position",
        desc = "Timer text centers on the currently recharging slot. Hides when all charges are full.",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.dynamicTextOnSlot
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.dynamicTextOnSlot = value
            RefreshBar()
          end
        end,
        order = 76.69,
        width = 1.3,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          local cfg = GetSelectedConfig()
          return not IsChargeBar() or not (cfg and cfg.display.showDuration)
        end
      },
      dynamicTextOffsetX = {
        type = "input",
        name = "Dynamic Text Offset X",
        desc = "Fine-tune horizontal position of the dynamic timer text within its slot.",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.display.dynamicTextOffsetX or 0)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.dynamicTextOffsetX = tonumber(value) or 0
            RefreshBar()
          end
        end,
        order = 76.71,
        width = 1.3,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          local cfg = GetSelectedConfig()
          return not IsChargeBar() or not (cfg and cfg.display.showDuration) or not (cfg and cfg.display.dynamicTextOnSlot)
        end
      },
      dynamicTextOffsetY = {
        type = "input",
        name = "Dynamic Text Offset Y",
        desc = "Fine-tune vertical position of the dynamic timer text within its slot.",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.display.dynamicTextOffsetY or 0)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.dynamicTextOffsetY = tonumber(value) or 0
            RefreshBar()
          end
        end,
        order = 76.72,
        width = 1.3,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          local cfg = GetSelectedConfig()
          return not IsChargeBar() or not (cfg and cfg.display.showDuration) or not (cfg and cfg.display.dynamicTextOnSlot)
        end
      },
      -- Duration text strata
      durationTextStrata = {
        type = "select",
        name = "Strata",
        desc = "Frame strata for timer text. Higher strata appears above lower strata.",
        values = {
          ["BACKGROUND"] = "BACKGROUND",
          ["LOW"] = "LOW",
          ["MEDIUM"] = "MEDIUM",
          ["HIGH"] = "HIGH",
          ["DIALOG"] = "DIALOG",
          ["TOOLTIP"] = "TOOLTIP",
        },
        sorting = {"BACKGROUND", "LOW", "MEDIUM", "HIGH", "DIALOG", "TOOLTIP"},
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.durationTextStrata or cfg.display.barFrameStrata or "HIGH"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationTextStrata = value
            RefreshBar()
          end
        end,
        order = 76.34,
        width = 1.0,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          local cfg = GetSelectedConfig()
          -- Show for any bar with duration enabled
          return not (cfg and cfg.display.showDuration)
        end
      },
      -- Duration text level
      durationTextLevel = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "Level",
        desc = "Frame level (1-500). Text is 3 levels higher than bar by default.",
        get = function()
          local cfg = GetSelectedConfig()
          local barLevel = cfg and cfg.display.barFrameLevel or 10
          return tostring(cfg and cfg.display.durationTextLevel or (barLevel + 3))
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            local num = tonumber(value)
            if num and num >= 1 and num <= 500 then
              cfg.display.durationTextLevel = num
              RefreshBar()
            end
          end
        end,
        order = 76.35,
        width = 0.5,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          local cfg = GetSelectedConfig()
          -- Show for any bar with duration enabled
          return not (cfg and cfg.display.showDuration)
        end
      },
      -- Duration text frame width (for FREE mode)
      durationTextFrameWidth = {
        type = "range",
        name = "Frame Width",
        desc = "Width of the draggable text frame (FREE mode only).",
        min = 30, max = 200, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.durationTextFrameWidth or 60
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.durationTextFrameWidth = value
            RefreshBar()
          end
        end,
        order = 76.74,
        width = 1.0,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          local cfg = GetSelectedConfig()
          if not IsChargeBar() or not (cfg and cfg.display.showDuration) then return true end
          return cfg.display.timerTextAnchor ~= "FREE"
        end
      },
      
      -- Charge bar specific: Timer text X offset
      timerTextOffsetX = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "X Offset",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.display.timerTextOffsetX or -4)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.timerTextOffsetX = tonumber(value) or -4
            RefreshBar()
          end
        end,
        order = 76.8,
        width = 0.35,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          local cfg = GetSelectedConfig()
          if not IsChargeBar() or not (cfg and cfg.display.showDuration) then return true end
          -- Hide when FREE mode (dragging handles position) or dynamic mode
          return cfg.display.timerTextAnchor == "FREE" or cfg.display.dynamicTextOnSlot
        end
      },
      
      -- Charge bar specific: Timer text Y offset
      timerTextOffsetY = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "Y Offset",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.display.timerTextOffsetY or 2)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.timerTextOffsetY = tonumber(value) or 2
            RefreshBar()
          end
        end,
        order = 76.9,
        width = 0.35,
        hidden = function()
          if IsIconMode() or collapsedSections.durationText then return true end
          local cfg = GetSelectedConfig()
          if not IsChargeBar() or not (cfg and cfg.display.showDuration) then return true end
          -- Hide when FREE mode (dragging handles position) or dynamic mode
          return cfg.display.timerTextAnchor == "FREE" or cfg.display.dynamicTextOnSlot
        end
      },
      
      -- ============================================================
      -- READY TEXT (for cooldown bars only)
      -- ============================================================
      readyTextHeader = {
        type = "toggle",
        name = "Ready Text",
        desc = "Click to expand/collapse. Text shown when spell is off cooldown.",
        dialogControl = "CollapsibleHeader",
        get = function() return not collapsedSections.readyText end,
        set = function(info, value) collapsedSections.readyText = not value end,
        order = 76.95,
        width = "full",
        hidden = function()
          if IsIconMode() then return true end
          return not IsCooldownDurationBar()
        end
      },
      showReadyText = {
        type = "toggle",
        name = "Show",
        desc = "Show 'Ready' text when spell is off cooldown",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.showReadyText ~= false  -- Default true
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.showReadyText = value
            RefreshBar()
          end
        end,
        order = 76.96,
        width = 0.45,
        hidden = function()
          if IsIconMode() or collapsedSections.readyText then return true end
          return not IsCooldownDurationBar()
        end
      },
      readyColor = {
        type = "color",
        name = "Color",
        desc = "Ready text color",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.readyColor then
            local c = cfg.display.readyColor
            return c.r, c.g, c.b, c.a or 1
          end
          return 0.3, 1, 0.3, 1  -- Default green
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.readyColor = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 76.97,
        width = 0.5,
        hidden = function()
          if IsIconMode() or collapsedSections.readyText then return true end
          local cfg = GetSelectedConfig()
          return not IsCooldownDurationBar() or cfg.display.showReadyText == false
        end
      },
      readyTextInput = {
        type = "input",
        name = "Text",
        desc = "Custom text to display when ready",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.readyText or "Ready"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.readyText = value
            RefreshBar()
          end
        end,
        order = 76.98,
        width = 0.6,
        hidden = function()
          if IsIconMode() or collapsedSections.readyText then return true end
          local cfg = GetSelectedConfig()
          return not IsCooldownDurationBar() or cfg.display.showReadyText == false
        end
      },
      readyTextAnchor = {
        type = "select",
        name = "Anchor",
        desc = "Position of ready text. FREE allows dragging.",
        values = {
          ["FREE"] = "Free (Draggable)",
          ["CENTER"] = "Center",
          ["LEFT"] = "Left",
          ["RIGHT"] = "Right",
          ["TOPLEFT"] = "Top Left",
          ["TOPRIGHT"] = "Top Right",
          ["BOTTOMLEFT"] = "Bottom Left",
          ["BOTTOMRIGHT"] = "Bottom Right"
        },
        sorting = {"FREE", "CENTER", "LEFT", "RIGHT", "TOPLEFT", "TOPRIGHT", "BOTTOMLEFT", "BOTTOMRIGHT"},
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.readyTextAnchor or "RIGHT"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.readyTextAnchor = value
            cfg.display.readyTextOffsetX = 0
            cfg.display.readyTextOffsetY = 0
            RefreshBar()
          end
        end,
        order = 76.981,
        width = 1.2,
        hidden = function()
          if IsIconMode() or collapsedSections.readyText then return true end
          local cfg = GetSelectedConfig()
          return not IsCooldownDurationBar() or cfg.display.showReadyText == false
        end
      },
      readyTextOffsetX = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "X",
        desc = "X offset from anchor",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.display.readyTextOffsetX or 0)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.readyTextOffsetX = tonumber(value) or 0
            RefreshBar()
          end
        end,
        order = 76.982,
        width = 0.3,
        hidden = function()
          if IsIconMode() or collapsedSections.readyText then return true end
          local cfg = GetSelectedConfig()
          if not IsCooldownDurationBar() or cfg.display.showReadyText == false then return true end
          return cfg.display.readyTextAnchor == "FREE"
        end
      },
      readyTextOffsetY = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "Y",
        desc = "Y offset from anchor",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.display.readyTextOffsetY or 0)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.readyTextOffsetY = tonumber(value) or 0
            RefreshBar()
          end
        end,
        order = 76.983,
        width = 0.3,
        hidden = function()
          if IsIconMode() or collapsedSections.readyText then return true end
          local cfg = GetSelectedConfig()
          if not IsCooldownDurationBar() or cfg.display.showReadyText == false then return true end
          return cfg.display.readyTextAnchor == "FREE"
        end
      },
      readyTextLocked = {
        type = "toggle",
        name = "Lock",
        desc = "Lock position to prevent accidental dragging",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.readyTextLocked
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.readyTextLocked = value
            RefreshBar()
          end
        end,
        order = 76.984,
        width = 0.45,
        hidden = function()
          if IsIconMode() or collapsedSections.readyText then return true end
          local cfg = GetSelectedConfig()
          if not IsCooldownDurationBar() or cfg.display.showReadyText == false then return true end
          return cfg.display.readyTextAnchor ~= "FREE"
        end
      },
      readyTextStrata = {
        type = "select",
        name = "Strata",
        desc = "Frame strata for ready text",
        values = {
          ["BACKGROUND"] = "Background",
          ["LOW"] = "Low",
          ["MEDIUM"] = "Medium",
          ["HIGH"] = "High",
          ["DIALOG"] = "Dialog",
          ["TOOLTIP"] = "Tooltip",
        },
        sorting = {"BACKGROUND", "LOW", "MEDIUM", "HIGH", "DIALOG", "TOOLTIP"},
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.readyTextStrata or cfg.display.barFrameStrata or "HIGH"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.readyTextStrata = value
            RefreshBar()
          end
        end,
        order = 76.985,
        width = 0.8,
        hidden = function()
          if IsIconMode() or collapsedSections.readyText then return true end
          local cfg = GetSelectedConfig()
          return not IsCooldownDurationBar() or cfg.display.showReadyText == false
        end
      },
      readyTextLevel = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "Level",
        desc = "Frame level for ready text",
        get = function()
          local cfg = GetSelectedConfig()
          local barLevel = cfg and cfg.display.barFrameLevel or 10
          return tostring(cfg and cfg.display.readyTextLevel or (barLevel + 3))
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            local num = tonumber(value)
            if num then
              cfg.display.readyTextLevel = num
              RefreshBar()
            end
          end
        end,
        order = 76.986,
        width = 0.35,
        hidden = function()
          if IsIconMode() or collapsedSections.readyText then return true end
          local cfg = GetSelectedConfig()
          return not IsCooldownDurationBar() or cfg.display.showReadyText == false
        end
      },
      
      -- ============================================================
      -- NAME TEXT (for duration bars and charge bars)
      -- ============================================================
      nameHeader = {
        type = "toggle",
        name = "Name Text",
        desc = "Click to expand/collapse",
        dialogControl = "CollapsibleHeader",
        get = function() return not collapsedSections.nameText end,
        set = function(info, value) collapsedSections.nameText = not value end,
        order = 77,
        width = "full",
        hidden = function()
          if IsIconMode() then return true end
          return not IsDurationBar() and not IsChargeBar() and not IsCooldownDurationBar()
        end
      },
      showName = {
        type = "toggle",
        name = "Show",
        desc = "Show buff name text",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.showName
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.showName = value
            RefreshBar()
          end
        end,
        order = 77.1,
        width = 0.45,
        hidden = function()
          if IsIconMode() or collapsedSections.nameText then return true end
          return not IsDurationBar() and not IsChargeBar() and not IsCooldownDurationBar()
        end
      },
      nameColor = {
        type = "color",
        name = "Color",
        hasAlpha = true,
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.nameColor then
            local c = cfg.display.nameColor
            return c.r, c.g, c.b, c.a or 1
          end
          return 1, 1, 1, 1
        end,
        set = function(info, r, g, b, a)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.nameColor = {r=r, g=g, b=b, a=a}
            RefreshBar()
          end
        end,
        order = 77.2,
        width = 0.45,
        hidden = function()
          if IsIconMode() or collapsedSections.nameText then return true end
          local cfg = GetSelectedConfig()
          local showForBarType = IsDurationBar() or IsChargeBar() or IsCooldownDurationBar()
          return not showForBarType or not (cfg and cfg.display.showName)
        end
      },
      nameFont = {
        type = "select",
        dialogControl = "LSM30_Font",
        name = "Font",
        values = GetFonts,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.nameFont or "2002 Bold"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.nameFont = value
            RefreshBar()
          end
        end,
        order = 77.25,
        width = 0.8,
        hidden = function()
          if IsIconMode() or collapsedSections.nameText then return true end
          local cfg = GetSelectedConfig()
          local showForBarType = IsDurationBar() or IsChargeBar() or IsCooldownDurationBar()
          return not showForBarType or not (cfg and cfg.display.showName)
        end
      },
      nameFontSize = {
        type = "range",
        name = "Size",
        min = 4, max = 64, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.nameFontSize or 14
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.nameFontSize = value
            RefreshBar()
          end
        end,
        order = 77.3,
        width = 0.55,
        hidden = function()
          if IsIconMode() or collapsedSections.nameText then return true end
          local cfg = GetSelectedConfig()
          local showForBarType = IsDurationBar() or IsChargeBar() or IsCooldownDurationBar()
          return not showForBarType or not (cfg and cfg.display.showName)
        end
      },
      nameAnchor = {
        type = "select",
        name = "Anchor",
        desc = "Where to anchor name text relative to bar",
        values = {
          ["CENTER"] = "Center",
          ["CENTERLEFT"] = "Center Left",
          ["CENTERRIGHT"] = "Center Right",
          ["TOP"] = "Top",
          ["BOTTOM"] = "Bottom",
          ["LEFT"] = "Left",
          ["RIGHT"] = "Right",
          ["TOPLEFT"] = "Top Left",
          ["TOPRIGHT"] = "Top Right",
          ["BOTTOMLEFT"] = "Bottom Left",
          ["BOTTOMRIGHT"] = "Bottom Right",
          ["OUTERTOP"] = "Outer Top",
          ["OUTERBOTTOM"] = "Outer Bottom",
          ["OUTERLEFT"] = "Outer Left",
          ["OUTERRIGHT"] = "Outer Right",
          ["OUTERCENTERLEFT"] = "Outer Center Left",
          ["OUTERCENTERRIGHT"] = "Outer Center Right",
          ["OUTERTOPLEFT"] = "Outer Top Left",
          ["OUTERTOPRIGHT"] = "Outer Top Right",
          ["OUTERBOTTOMLEFT"] = "Outer Bottom Left",
          ["OUTERBOTTOMRIGHT"] = "Outer Bottom Right"
        },
        sorting = {
          "CENTER", "CENTERLEFT", "CENTERRIGHT",
          "TOP", "BOTTOM", "LEFT", "RIGHT", 
          "TOPLEFT", "TOPRIGHT", "BOTTOMLEFT", "BOTTOMRIGHT",
          "OUTERTOP", "OUTERBOTTOM", "OUTERLEFT", "OUTERRIGHT",
          "OUTERCENTERLEFT", "OUTERCENTERRIGHT",
          "OUTERTOPLEFT", "OUTERTOPRIGHT", "OUTERBOTTOMLEFT", "OUTERBOTTOMRIGHT"
        },
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.nameAnchor or "CENTER"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.nameAnchor = value
            cfg.display.nameOffsetX = 0
            cfg.display.nameOffsetY = 0
            RefreshBar()
          end
        end,
        order = 77.4,
        width = 1.4,
        hidden = function()
          if IsIconMode() or collapsedSections.nameText then return true end
          local cfg = GetSelectedConfig()
          local showForBarType = IsDurationBar() or IsChargeBar() or IsCooldownDurationBar() or IsTimerBar()
          return not showForBarType or not (cfg and cfg.display.showName)
        end
      },
      
      -- Name Offset X (charge bars, timer bars, and cooldown duration bars)
      nameOffsetX = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "X Offset",
        desc = "Horizontal offset for name text",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.display.nameOffsetX or 0)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.nameOffsetX = tonumber(value) or 0
            RefreshBar()
          end
        end,
        order = 77.5,
        width = 0.35,
        hidden = function()
          if IsIconMode() or collapsedSections.nameText then return true end
          local cfg = GetSelectedConfig()
          local showForBarType = IsDurationBar() or IsChargeBar() or IsTimerBar() or IsCooldownDurationBar()
          return not showForBarType or not (cfg and cfg.display.showName)
        end
      },
      
      -- Name Offset Y (charge bars, timer bars, and cooldown duration bars)
      nameOffsetY = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "Y Offset",
        desc = "Vertical offset for name text",
        get = function()
          local cfg = GetSelectedConfig()
          return tostring(cfg and cfg.display.nameOffsetY or 0)
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.nameOffsetY = tonumber(value) or 0
            RefreshBar()
          end
        end,
        order = 77.6,
        width = 0.35,
        hidden = function()
          if IsIconMode() or collapsedSections.nameText then return true end
          local cfg = GetSelectedConfig()
          local showForBarType = IsDurationBar() or IsChargeBar() or IsTimerBar() or IsCooldownDurationBar()
          return not showForBarType or not (cfg and cfg.display.showName)
        end
      },
      
      -- Name text strata
      nameTextStrata = {
        type = "select",
        name = "Strata",
        desc = "Frame strata for name text. Higher strata appears above lower strata.",
        values = {
          ["BACKGROUND"] = "BACKGROUND",
          ["LOW"] = "LOW",
          ["MEDIUM"] = "MEDIUM",
          ["HIGH"] = "HIGH",
          ["DIALOG"] = "DIALOG",
          ["TOOLTIP"] = "TOOLTIP",
        },
        sorting = {"BACKGROUND", "LOW", "MEDIUM", "HIGH", "DIALOG", "TOOLTIP"},
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.nameTextStrata or cfg.display.barFrameStrata or "HIGH"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.nameTextStrata = value
            RefreshBar()
          end
        end,
        order = 77.7,
        width = 0.9,
        hidden = function()
          if IsIconMode() or collapsedSections.nameText then return true end
          local cfg = GetSelectedConfig()
          -- Show for any bar with name enabled
          return not (cfg and cfg.display.showName)
        end
      },
      -- Name text level
      nameTextLevel = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "Level",
        desc = "Frame level (1-500). Text is 3 levels higher than bar by default.",
        get = function()
          local cfg = GetSelectedConfig()
          local barLevel = cfg and cfg.display.barFrameLevel or 10
          return tostring(cfg and cfg.display.nameTextLevel or (barLevel + 3))
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            local num = tonumber(value)
            if num and num >= 1 and num <= 500 then
              cfg.display.nameTextLevel = num
              RefreshBar()
            end
          end
        end,
        order = 77.8,
        width = 0.35,
        hidden = function()
          if IsIconMode() or collapsedSections.nameText then return true end
          local cfg = GetSelectedConfig()
          -- Show for any bar with name enabled
          return not (cfg and cfg.display.showName)
        end
      },
      
      -- ============================================================
      -- BAR ICON (icon alongside bar)
      -- ============================================================
      barIconHeader = {
        type = "toggle",
        name = "Bar Icon",
        desc = "Click to expand/collapse",
        dialogControl = "CollapsibleHeader",
        get = function() return not collapsedSections.barIcon end,
        set = function(info, value) collapsedSections.barIcon = not value end,
        order = 78,
        width = "full",
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() or IsResourceBar() end
      },
      showBarIcon = {
        type = "toggle",
        name = "Show",
        desc = "Show tracking icon alongside bar",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.showBarIcon
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.showBarIcon = value
            RefreshBar()
          end
        end,
        order = 78.1,
        width = 0.45,
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() or IsResourceBar() or collapsedSections.barIcon end
      },
      barIconSize = {
        type = "range",
        name = "Size",
        min = 8, max = 128, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.barIconSize or 32
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.barIconSize = value
            RefreshBar()
          end
        end,
        order = 78.2,
        width = 0.55,
        hidden = function()
          if IsResourceBar() or collapsedSections.barIcon then return true end
          local cfg = GetSelectedConfig()
          return GetSelectedConfig() == nil or IsIconMode() or not (cfg and cfg.display.showBarIcon)
        end
      },
      iconBarSpacing = {
        type = "range",
        name = "Bar Gap",
        desc = "Space between icon and fill texture",
        min = 0, max = 20, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconBarSpacing or 4
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconBarSpacing = value
            RefreshBar()
          end
        end,
        order = 78.25,
        width = 0.8,
        hidden = function()
          if IsResourceBar() or collapsedSections.barIcon then return true end
          local cfg = GetSelectedConfig()
          return GetSelectedConfig() == nil or IsIconMode() or not (cfg and cfg.display.showBarIcon)
        end
      },
      barIconAnchor = {
        type = "select",
        name = "Position",
        desc = "Icon position relative to bar",
        values = function()
          local cfg = GetSelectedConfig()
          local isVertical = cfg and cfg.display.barOrientation == "vertical"
          if isVertical then
            return {
              ["TOP"] = "Top",
              ["BOTTOM"] = "Bottom",
              ["LEFT"] = "Left",
              ["RIGHT"] = "Right"
            }
          else
            return {
              ["LEFT"] = "Left",
              ["RIGHT"] = "Right",
              ["TOP"] = "Top",
              ["BOTTOM"] = "Bottom"
            }
          end
        end,
        sorting = function()
          local cfg = GetSelectedConfig()
          local isVertical = cfg and cfg.display.barOrientation == "vertical"
          if isVertical then
            return {"TOP", "BOTTOM", "LEFT", "RIGHT"}
          else
            return {"LEFT", "RIGHT", "TOP", "BOTTOM"}
          end
        end,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.barIconAnchor or "LEFT"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.barIconAnchor = value
            RefreshBar()
          end
        end,
        order = 78.3,
        width = 0.7,
        hidden = function()
          if IsResourceBar() or collapsedSections.barIcon then return true end
          local cfg = GetSelectedConfig()
          return GetSelectedConfig() == nil or IsIconMode() or not (cfg and cfg.display.showBarIcon)
        end
      },
      barIconShowBorder = {
        type = "toggle",
        name = "Border",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.barIconShowBorder
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.barIconShowBorder = value
            RefreshBar()
          end
        end,
        order = 78.4,
        width = 0.6,
        hidden = function()
          if IsResourceBar() or collapsedSections.barIcon then return true end
          local cfg = GetSelectedConfig()
          return GetSelectedConfig() == nil or IsIconMode() or not (cfg and cfg.display.showBarIcon)
        end
      },
      iconOverride = {
        type = "input",
        name = "Icon ID",
        desc = "Override the bar icon with a spell ID or texture ID. Leave empty to use the default icon.",
        dialogControl = "ArcUI_EditBox",
        get = function()
          local cfg = GetSelectedConfig()
          local id = cfg and cfg.display and cfg.display.iconOverride
          return id and id > 0 and tostring(id) or ""
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            local num = tonumber(value)
            if num and num > 0 then
              cfg.display.iconOverride = num
            else
              cfg.display.iconOverride = nil
            end
            RefreshBar()
          end
        end,
        order = 78.45,
        width = 0.55,
        hidden = function()
          if IsResourceBar() or collapsedSections.barIcon then return true end
          return GetSelectedConfig() == nil
        end
      },
      iconOffsetX = {
        type = "range",
        name = "Icon X Offset",
        desc = "Horizontal offset for icon positioning within the frame",
        min = -100, max = 100, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconOffsetX or 0
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconOffsetX = value
            RefreshBar()
          end
        end,
        order = 78.5,
        width = 1.1,
        hidden = function()
          if IsResourceBar() or collapsedSections.barIcon then return true end
          local cfg = GetSelectedConfig()
          return GetSelectedConfig() == nil or IsIconMode() or not (cfg and cfg.display.showBarIcon) or not IsChargeBar()
        end
      },
      iconOffsetY = {
        type = "range",
        name = "Icon Y Offset",
        desc = "Vertical offset for icon positioning within the frame (positive = up, negative = down)",
        min = -50, max = 50, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.iconOffsetY or 0
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.iconOffsetY = value
            RefreshBar()
          end
        end,
        order = 78.6,
        width = 1.1,
        hidden = function()
          if IsResourceBar() or collapsedSections.barIcon then return true end
          local cfg = GetSelectedConfig()
          return GetSelectedConfig() == nil or IsIconMode() or not (cfg and cfg.display.showBarIcon) or not IsChargeBar()
        end
      },
      
      -- ============================================================
      -- BAR POSITION
      -- ============================================================
      positionHeader = {
        type = "toggle",
        name = "Bar Position",
        desc = "Click to expand/collapse",
        dialogControl = "CollapsibleHeader",
        get = function() return not collapsedSections.position end,
        set = function(info, value) collapsedSections.position = not value end,
        order = 80,
        width = "full",
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() end
      },
      barPositionX = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "X Offset",
        desc = "Horizontal position offset from screen center",
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.barPosition then
            local x = cfg.display.barPosition.x or 0
            -- Show decimals only if the value has them
            if x == math.floor(x) then
              return tostring(math.floor(x))
            end
            return tostring(x)
          end
          return "0"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.display.barPosition then
              cfg.display.barPosition = { point = "CENTER", relPoint = "CENTER", x = 0, y = 0 }
            end
            cfg.display.barPosition.x = (tonumber(value) or 0)
            RefreshBar()
          end
        end,
        order = 80.1,
        width = 0.35,
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() or collapsedSections.position end
      },
      barPositionY = {
        type = "input",
        dialogControl = "ArcUI_EditBox",
        name = "Y Offset",
        desc = "Vertical position offset from screen center",
        get = function()
          local cfg = GetSelectedConfig()
          if cfg and cfg.display.barPosition then
            local y = cfg.display.barPosition.y or 0
            if y == math.floor(y) then
              return tostring(math.floor(y))
            end
            return tostring(y)
          end
          return "0"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.display.barPosition then
              cfg.display.barPosition = { point = "CENTER", relPoint = "CENTER", x = 0, y = 0 }
            end
            cfg.display.barPosition.y = (tonumber(value) or 0)
            RefreshBar()
          end
        end,
        order = 80.2,
        width = 0.35,
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() or collapsedSections.position end
      },
      barMovable = {
        type = "toggle",
        name = "Drag to Move",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.barMovable
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.barMovable = value
            RefreshBar()
          end
        end,
        order = 80.3,
        width = 1.0,
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() or collapsedSections.position end
      },
      
      -- ============================================================
      -- CDM GROUP ANCHOR (Resource bars only)
      -- ============================================================
      groupAnchorHeader = {
        type = "toggle",
        name = "CDM Group Anchor",
        desc = "Click to expand/collapse. Anchor this bar to a CDM Group container.",
        dialogControl = "CollapsibleHeader",
        get = function() return not collapsedSections.groupAnchor end,
        set = function(info, value) collapsedSections.groupAnchor = not value end,
        order = 85,
        width = "full",
        hidden = function() return GetSelectedConfig() == nil or not SupportsCDMGroupAnchor() end
      },
      anchorToGroup = {
        type = "toggle",
        name = "Anchor to Group",
        desc = "Attach this resource bar to a CDM Group container. The bar will follow the group's position.",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.anchorToGroup
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.anchorToGroup = value
            RefreshBar()
          end
        end,
        order = 85.1,
        width = 1.2,
        hidden = function() return GetSelectedConfig() == nil or not SupportsCDMGroupAnchor() or collapsedSections.groupAnchor end
      },
      anchorGroupName = {
        type = "select",
        name = "Target Group",
        desc = "Select which CDM Group to anchor to",
        values = function()
          local groups = {}
          if ns.CDMGroups and ns.CDMGroups.groups then
            for name, _ in pairs(ns.CDMGroups.groups) do
              groups[name] = name
            end
          end
          return groups
        end,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.anchorGroupName
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.anchorGroupName = value
            RefreshBar()
          end
        end,
        order = 85.2,
        width = 1.1,
        hidden = function()
          local cfg = GetSelectedConfig()
          return GetSelectedConfig() == nil or not SupportsCDMGroupAnchor() or collapsedSections.groupAnchor or not (cfg and cfg.display.anchorToGroup)
        end
      },
      anchorPoint = {
        type = "select",
        name = "Anchor Position",
        desc = "Where to attach the bar relative to the group",
        values = {
          ["TOP"] = "Above",
          ["BOTTOM"] = "Below",
          ["LEFT"] = "Left",
          ["RIGHT"] = "Right",
        },
        sorting = {"TOP", "BOTTOM", "LEFT", "RIGHT"},
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.anchorPoint or "BOTTOM"
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.anchorPoint = value
            RefreshBar()
          end
        end,
        order = 85.3,
        width = 1.1,
        hidden = function()
          local cfg = GetSelectedConfig()
          return GetSelectedConfig() == nil or not SupportsCDMGroupAnchor() or collapsedSections.groupAnchor or not (cfg and cfg.display.anchorToGroup)
        end
      },
      matchGroupWidth = {
        type = "toggle",
        name = "Match Size",
        desc = "Automatically resize the bar to match the group container.\n\nTop/Bottom: matches container WIDTH\nLeft/Right: matches container HEIGHT",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.matchGroupWidth
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.matchGroupWidth = value
            RefreshBar()
          end
        end,
        order = 85.4,
        width = 0.9,
        hidden = function()
          local cfg = GetSelectedConfig()
          return GetSelectedConfig() == nil or not SupportsCDMGroupAnchor() or collapsedSections.groupAnchor or not (cfg and cfg.display.anchorToGroup)
        end
      },
      matchSlotsOnly = {
        type = "toggle",
        name = "Match Slots",
        desc = "Match the exact icon slot area instead of the full container frame.\n\nWhen enabled the bar width is calculated from the group's column count and icon size, ignoring the container border. This gives a pixel-perfect match to the icons above.",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.matchSlotsOnly
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.matchSlotsOnly = value
            RefreshBar()
          end
        end,
        order = 85.42,
        width = 0.9,
        hidden = function()
          local cfg = GetSelectedConfig()
          return GetSelectedConfig() == nil or not SupportsCDMGroupAnchor() or collapsedSections.groupAnchor or not (cfg and cfg.display.anchorToGroup and cfg.display.matchGroupWidth)
        end
      },
      matchIconEdges = {
        type = "toggle",
        name = "Match Icon Edges",
        desc = "Align the bar flush with the icon edges rather than the container edges.\n\nWhen enabled the bar automatically offsets to sit pixel-perfect against the top or bottom icon edge, so no manual Y offset is needed.",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.matchIconEdges
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.matchIconEdges = value
            RefreshBar()
          end
        end,
        order = 85.43,
        width = 0.9,
        hidden = function()
          local cfg = GetSelectedConfig()
          return not IsResourceBar() or GetSelectedConfig() == nil or not SupportsCDMGroupAnchor() or collapsedSections.groupAnchor or not (cfg and cfg.display.anchorToGroup and cfg.display.matchGroupWidth and cfg.display.matchSlotsOnly)
        end
      },
      matchWidthAdjust = {
        type = "range",
        name = "Size Adjust",
        desc = "Fine-tune the matched size by adding or subtracting pixels.\n\nUse negative values to subtract space — useful if the group container includes hidden icon slots (e.g. set to -36 to remove one icon's width).",
        min = -200, max = 200, step = 1,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.matchWidthAdjust or 0
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.matchWidthAdjust = value
            RefreshBar()
          end
        end,
        order = 85.45,
        width = 1.1,
        hidden = function()
          local cfg = GetSelectedConfig()
          return GetSelectedConfig() == nil or not SupportsCDMGroupAnchor() or collapsedSections.groupAnchor or not (cfg and cfg.display.anchorToGroup and cfg.display.matchGroupWidth)
        end
      },
      anchorOffsetX = {
        type = "range",
        name = "X Offset",
        desc = "Horizontal offset from anchor point",
        min = -200, max = 200, step = 0.5,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.anchorOffsetX or 0
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.anchorOffsetX = value
            RefreshBar()
          end
        end,
        order = 85.7,
        width = 0.85,
        hidden = function()
          local cfg = GetSelectedConfig()
          return GetSelectedConfig() == nil or not SupportsCDMGroupAnchor() or collapsedSections.groupAnchor or not (cfg and cfg.display.anchorToGroup)
        end
      },
      anchorOffsetY = {
        type = "range",
        name = "Y Offset",
        desc = "Vertical offset from anchor point",
        min = -200, max = 200, step = 0.5,
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.display.anchorOffsetY or 0
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            cfg.display.anchorOffsetY = value
            RefreshBar()
          end
        end,
        order = 85.8,
        width = 0.9,
        hidden = function()
          local cfg = GetSelectedConfig()
          return GetSelectedConfig() == nil or not SupportsCDMGroupAnchor() or collapsedSections.groupAnchor or not (cfg and cfg.display.anchorToGroup)
        end
      },
      
      -- ============================================================
      -- BEHAVIOR
      -- ============================================================
      behaviorHeader = {
        type = "toggle",
        name = "Behavior",
        desc = "Click to expand/collapse",
        dialogControl = "CollapsibleHeader",
        get = function() return not collapsedSections.behavior end,
        set = function(info, value) collapsedSections.behavior = not value end,
        order = 90,
        width = "full",
        hidden = function() return GetSelectedConfig() == nil end
      },
      hideWhenConditions = {
        type = "multiselect",
        name = "Hide When...",
        desc = "Select conditions that will HIDE this bar.\nIf none selected, bar visibility is controlled only by other behavior settings.",
        get = function(_, key)
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.behavior then return false end
          local hideWhen = cfg.behavior.hideWhen
          -- Handle migration from old hideOutOfCombat
          if not hideWhen and cfg.behavior.hideOutOfCombat then
            hideWhen = { hideOOC = true }
          end
          if type(hideWhen) ~= "table" then return false end
          return hideWhen[key] or false
        end,
        set = function(_, key, val)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.behavior then cfg.behavior = {} end
            -- Migrate old format if needed
            if not cfg.behavior.hideWhen or type(cfg.behavior.hideWhen) ~= "table" then
              cfg.behavior.hideWhen = {}
              if cfg.behavior.hideOutOfCombat then
                cfg.behavior.hideWhen.hideOOC = true
                cfg.behavior.hideOutOfCombat = nil
              end
            end
            cfg.behavior.hideWhen[key] = val or nil
            UpdateBar()
          end
        end,
        values = function()
          if ns.CooldownBars and ns.CooldownBars.GetHideConditions then
            return ns.CooldownBars.GetHideConditions()
          end
          return { hideOOC = "Out of Combat" }  -- Fallback
        end,
        order = 91,
        width = 1.5,
        hidden = function() return GetSelectedConfig() == nil or collapsedSections.behavior end
      },
      hideLogic = {
        type = "select",
        name = "Condition Match Mode",
        desc = "Controls how multiple hide conditions combine:\n\n"
            .. "|cff00ff00Match Any|r (default): Bar hides if ANY checked condition is true.\n"
            .. "Example: 'Out of Combat' + 'Not Casting' = show ONLY when in combat AND casting.\n\n"
            .. "|cff00ff00Match All|r: Bar hides only when ALL checked conditions are true simultaneously.\n"
            .. "Example: 'Out of Combat' + 'Not Casting' = show when in combat OR casting.",
        values = {
          ["any"] = "Match Any (hide if any condition met)",
          ["all"] = "Match All (hide only if all conditions met)",
        },
        sorting = { "any", "all" },
        get = function()
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.behavior then return "any" end
          return cfg.behavior.hideLogic or "any"
        end,
        set = function(_, value)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.behavior then cfg.behavior = {} end
            cfg.behavior.hideLogic = value
            UpdateBar()
          end
        end,
        order = 91.5,
        width = 1.5,
        hidden = function()
          return GetSelectedConfig() == nil or collapsedSections.behavior
        end
      },
      hideWhenInactive = {
        type = "toggle",
        name = "Hide When Inactive",
        desc = "Hide the bar/icon when the buff/debuff is not active",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.behavior and cfg.behavior.hideWhenInactive
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.behavior then cfg.behavior = {} end
            cfg.behavior.hideWhenInactive = value
            UpdateBar()
          end
        end,
        order = 92,
        width = 1.4,
        hidden = function()
          if GetSelectedConfig() == nil or collapsedSections.behavior then return true end
          if IsResourceBar() or IsChargeBar() or IsCooldownDurationBar() then return true end  -- Hide for resource/charge/CD bars
          return false
        end
      },
      
      -- Charge bar specific: Hide when full charges
      hideWhenFullCharges = {
        type = "toggle",
        name = "Hide When Full",
        desc = "Hide the charge bar when all charges are available",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.behavior and cfg.behavior.hideWhenFullCharges
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.behavior then cfg.behavior = {} end
            cfg.behavior.hideWhenFullCharges = value
            UpdateBar()
          end
        end,
        order = 93,
        width = 1.2,
        hidden = function()
          if GetSelectedConfig() == nil or collapsedSections.behavior then return true end
          return not IsChargeBar()  -- Only show for charge bars
        end
      },
      
      -- Cooldown bar specific: Hide when ready
      hideWhenReady = {
        type = "toggle",
        name = "Hide When Ready",
        desc = "Hide the cooldown bar when the spell is off cooldown",
        get = function()
          local cfg = GetSelectedConfig()
          return cfg and cfg.behavior and cfg.behavior.hideWhenReady
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.behavior then cfg.behavior = {} end
            cfg.behavior.hideWhenReady = value
            UpdateBar()
          end
        end,
        order = 94,
        width = 1.2,
        hidden = function()
          if GetSelectedConfig() == nil or collapsedSections.behavior then return true end
          return not IsCooldownDurationBar()  -- Only show for cooldown duration bars
        end
      },
      
      -- Hide When Alpha: opacity applied when hideWhen conditions trigger
      -- Default 0 = fully hidden. Set > 0 to fade instead of fully hiding.
      hideWhenAlpha = {
        type = "range",
        name = "Hidden Opacity",
        desc = "The opacity of the bar when hidden by a 'Hide When' condition.\n0%% = fully hidden (default), 100%% = fully visible (effectively disabling the hide).",
        min = 0, max = 1, step = 0.05,
        isPercent = true,
        get = function()
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.behavior then return 0 end
          return cfg.behavior.hideWhenAlpha or 0
        end,
        set = function(_, val)
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.behavior then cfg.behavior = {} end
            cfg.behavior.hideWhenAlpha = val
            RefreshBar()
          end
        end,
        order = 95.2,
        width = 1.5,
        hidden = function()
          if GetSelectedConfig() == nil or collapsedSections.behavior then return true end
          -- Only show when at least one hideWhen condition is checked
          local cfg = GetSelectedConfig()
          if not cfg or not cfg.behavior then return true end
          local hideWhen = cfg.behavior.hideWhen
          if type(hideWhen) ~= "table" then return true end
          for _, v in pairs(hideWhen) do
            if v then return false end
          end
          return true
        end
      },
      
      -- ============================================================
      -- INFO
      -- ============================================================
      infoText = {
        type = "description",
        name = "Customize the appearance of the selected bar and text display.",
        fontSize = "medium",
        order = 100,
        hidden = function() return GetSelectedConfig() == nil or IsIconMode() or collapsedSections.behavior end
      },

      -- ============================================================
      -- SKINS (consolidated at top)
      -- ============================================================
      presetsHeader = {
        type = "toggle",
        name = "Skins",
        desc = "Click to expand/collapse",
        dialogControl = "CollapsibleHeader",
        get = function() return not collapsedSections.presets end,
        set = function(info, value) collapsedSections.presets = not value end,
        order = 2.70,
        width = "full",
        hidden = function() return GetSelectedConfig() == nil end
      },
      presetsDesc = {
        type = "description",
        name = "Save named skins and apply them across bars of the same type.",
        fontSize = "small",
        order = 2.701,
        hidden = function() return GetSelectedConfig() == nil or collapsedSections.presets end
      },

      -- --- Active Skin dropdown (this IS the load) — lives INSIDE the Skins
      -- section, first control, same layout as the castbar's Load Skin ---
      activeSkinSelect = {
        type = "select",
        name = "Load Skin",
        desc = "Select a saved skin to apply to this bar instantly.\n\n'Custom' means manual settings not linked to any skin.",
        values = function()
          if not ns.Presets then return { [""] = "Custom" } end
          local barType = GetSelectedBarType()
          local names = ns.Presets.GetSkinNames(barType)
          local vals = { [""] = "|cff888888Custom|r" }
          for name in pairs(names) do vals[name] = name end
          return vals
        end,
        sorting = function()
          if not ns.Presets then return { "" } end
          local barType = GetSelectedBarType()
          local names = ns.Presets.GetSkinNames(barType)
          local sorted = { "" }
          local nameList = {}
          for name in pairs(names) do nameList[#nameList + 1] = name end
          table.sort(nameList)
          for _, name in ipairs(nameList) do sorted[#sorted + 1] = name end
          return sorted
        end,
        get = function()
          local cfg = GetSelectedConfig()
          if not cfg or not ns.Presets then return "" end
          return ns.Presets.GetActiveSkin(cfg) or ""
        end,
        set = function(info, value)
          local cfg = GetSelectedConfig()
          local barType = GetSelectedBarType()
          if not cfg or not barType or not ns.Presets then return end
          if value == "" then
            ns.Presets.DetachSkin(cfg)
          else
            local ok, err = ns.Presets.SetActiveSkin(cfg, barType, value)
            if ok then
              RefreshBar()
            else
              print("|cff00ccffArcUI|r: " .. (err or "Failed to load skin"))
            end
          end
          if LibStub and LibStub("AceConfigRegistry-3.0", true) then
            LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI")
          end
        end,
        order = 2.705,
        width = 1.2,
        hidden = function()
          if GetSelectedConfig() == nil or collapsedSections.presets then return true end
          if not ns.Presets then return true end
          local barType = GetSelectedBarType()
          return ns.Presets.GetSkinCount(barType) == 0
        end
      },

      -- --- Save row: Name + Save + Delete ---
      skinSaveName = {
        type = "input",
        name = "Save As",
        desc = "Enter a name to save as a new skin, or type an existing name to update it.",
        get = function() return _presetSaveName end,
        set = function(info, value) _presetSaveName = strtrim(value) end,
        order = 2.720,
        width = 1.0,
        hidden = function() return GetSelectedConfig() == nil or collapsedSections.presets end
      },
      skinSave = {
        type = "execute",
        name = "Save",
        desc = "Save this bar's current style. If a skin with this name already exists it will be updated.\nCategories below control what is included.",
        func = function()
          local cfg = GetSelectedConfig()
          local barType = GetSelectedBarType()
          if cfg and barType and ns.Presets and _presetSaveName ~= "" then
            local exists = ns.Presets.SkinExists(_presetSaveName)
            local cats = EnsureSaveCategories()
            ns.Presets.SaveSkin(_presetSaveName, cfg, barType, cats)
            if not cfg.presets then cfg.presets = {} end
            cfg.presets.activeProfile = _presetSaveName
            print("|cff00ccffArcUI|r: Skin '" .. _presetSaveName .. (exists and "' updated." or "' saved!"))
            LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI")
          end
        end,
        order = 2.721,
        width = 0.5,
        disabled = function() return _presetSaveName == "" end,
        hidden = function() return GetSelectedConfig() == nil or collapsedSections.presets end
      },
      skinDelete = {
        type = "execute",
        name = "Delete",
        desc = "Delete the skin matching the name above.",
        confirm = true,
        confirmText = "Delete this skin? Bars using it will revert to Custom.",
        func = function()
          if ns.Presets and _presetSaveName ~= "" and ns.Presets.SkinExists(_presetSaveName) then
            ns.Presets.DeleteSkin(_presetSaveName)
            print("|cff00ccffArcUI|r: Skin '" .. _presetSaveName .. "' deleted.")
            _presetSaveName = ""
            LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI")
          end
        end,
        order = 2.722,
        width = 0.5,
        disabled = function()
          return _presetSaveName == "" or not ns.Presets or not ns.Presets.SkinExists(_presetSaveName)
        end,
        hidden = function() return GetSelectedConfig() == nil or collapsedSections.presets end
      },

      -- --- Category toggles ---
      skinCatsBreak = {
        type = "description",
        name = " ",
        order = 2.7289,
        width = "full",
        hidden = function() return GetSelectedConfig() == nil or collapsedSections.presets end
      },
      skinCatsLabel = {
        type = "description",
        name = "|cffffd700Include:|r",
        fontSize = "small",
        order = 2.729,
        width = 0.4,
        hidden = function() return GetSelectedConfig() == nil or collapsedSections.presets end
      },
      skinCatColors = {
        type = "toggle", name = "Colors",
        desc = function() return ns.Presets and ns.Presets.CATEGORY_DESCS.colors or "" end,
        get = function() return EnsureSaveCategories().colors end,
        set = function(_, v) EnsureSaveCategories().colors = v end,
        order = 2.7300, width = 0.5,
        hidden = function() return GetSelectedConfig() == nil or collapsedSections.presets end
      },
      skinCatFill = {
        type = "toggle", name = "Fill",
        desc = function() return ns.Presets and ns.Presets.CATEGORY_DESCS.fill or "" end,
        get = function() return EnsureSaveCategories().fill end,
        set = function(_, v) EnsureSaveCategories().fill = v end,
        order = 2.7301, width = 0.4,
        hidden = function() return GetSelectedConfig() == nil or collapsedSections.presets end
      },
      skinCatSize = {
        type = "toggle", name = "Size",
        desc = function() return ns.Presets and ns.Presets.CATEGORY_DESCS.size or "" end,
        get = function() return EnsureSaveCategories().size end,
        set = function(_, v) EnsureSaveCategories().size = v end,
        order = 2.7302, width = 0.4,
        hidden = function() return GetSelectedConfig() == nil or collapsedSections.presets end
      },
      skinCatTextStacks = {
        type = "toggle", name = "Stack Text",
        desc = function() return ns.Presets and ns.Presets.CATEGORY_DESCS.textStacks or "" end,
        get = function() return EnsureSaveCategories().textStacks end,
        set = function(_, v)
          local c = EnsureSaveCategories()
          c.textStacks = v
          c.text = c.textStacks or c.textDuration or c.textName or c.textReady
        end,
        order = 2.7303, width = 0.6,
        hidden = function() return GetSelectedConfig() == nil or collapsedSections.presets end
      },
      skinCatTextDuration = {
        type = "toggle", name = "Duration Text",
        desc = function() return ns.Presets and ns.Presets.CATEGORY_DESCS.textDuration or "" end,
        get = function() return EnsureSaveCategories().textDuration end,
        set = function(_, v)
          local c = EnsureSaveCategories()
          c.textDuration = v
          c.text = c.textStacks or c.textDuration or c.textName or c.textReady
        end,
        order = 2.73031, width = 0.7,
        hidden = function() return GetSelectedConfig() == nil or collapsedSections.presets end
      },
      skinCatTextName = {
        type = "toggle", name = "Name Text",
        desc = function() return ns.Presets and ns.Presets.CATEGORY_DESCS.textName or "" end,
        get = function() return EnsureSaveCategories().textName end,
        set = function(_, v)
          local c = EnsureSaveCategories()
          c.textName = v
          c.text = c.textStacks or c.textDuration or c.textName or c.textReady
        end,
        order = 2.73032, width = 0.6,
        hidden = function() return GetSelectedConfig() == nil or collapsedSections.presets end
      },
      skinCatTextReady = {
        type = "toggle", name = "Ready Text",
        desc = function() return ns.Presets and ns.Presets.CATEGORY_DESCS.textReady or "" end,
        get = function() return EnsureSaveCategories().textReady end,
        set = function(_, v)
          local c = EnsureSaveCategories()
          c.textReady = v
          c.text = c.textStacks or c.textDuration or c.textName or c.textReady
        end,
        order = 2.73033, width = 0.6,
        hidden = function() return GetSelectedConfig() == nil or collapsedSections.presets end
      },
      skinCatBG = {
        type = "toggle", name = "Background",
        desc = function() return ns.Presets and ns.Presets.CATEGORY_DESCS.background or "" end,
        get = function() return EnsureSaveCategories().background end,
        set = function(_, v) EnsureSaveCategories().background = v end,
        order = 2.7304, width = 0.6,
        hidden = function() return GetSelectedConfig() == nil or collapsedSections.presets end
      },
      skinCatBorder = {
        type = "toggle", name = "Border",
        desc = function() return ns.Presets and ns.Presets.CATEGORY_DESCS.border or "" end,
        get = function() return EnsureSaveCategories().border end,
        set = function(_, v) EnsureSaveCategories().border = v end,
        order = 2.7305, width = 0.5,
        hidden = function() return GetSelectedConfig() == nil or collapsedSections.presets end
      },
      skinCatTicks = {
        type = "toggle", name = "Tick Marks",
        desc = function() return ns.Presets and ns.Presets.CATEGORY_DESCS.tickMarks or "" end,
        get = function() return EnsureSaveCategories().tickMarks end,
        set = function(_, v) EnsureSaveCategories().tickMarks = v end,
        order = 2.7306, width = 0.55,
        hidden = function() return GetSelectedConfig() == nil or collapsedSections.presets end
      },

      -- --- Apply this bar's look onto other bars ---
      pushLookHeader = {
        type = "description",
        name = "|cffffd700Apply Look|r",
        fontSize = "medium",
        order = 2.735,
        width = "full",
        hidden = function() return GetSelectedConfig() == nil or collapsedSections.presets end
      },
      pushLookDesc = {
        type = "description",
        name = "|cff888888Copy this bar's current style onto other bars. The Include toggles above choose which parts get applied. Applied bars become Custom (detached from any skin).|r",
        fontSize = "small",
        order = 2.7351,
        width = "full",
        hidden = function() return GetSelectedConfig() == nil or collapsedSections.presets end
      },
      pushScope = {
        type = "select",
        name = "Apply To",
        desc = "Which bars receive this look.\n\nCross-type applying uses the shared appearance (colors, fill, size, text, background, border, ticks); settings a bar type doesn't use are ignored.",
        values = {
          sameType = "All bars of this type",
          allTypes = "All bars (every type)",
          custom   = "Choose bars...",
        },
        sorting = { "sameType", "allTypes", "custom" },
        get = function() return _pushScope end,
        set = function(_, v) _pushScope = v end,
        order = 2.7352,
        width = 1.1,
        hidden = function() return GetSelectedConfig() == nil or collapsedSections.presets end
      },
      pushGo = {
        type = "execute",
        name = "Apply",
        desc = "Apply this bar's current style (per the Include toggles) to the chosen bars.",
        confirm = function()
          local src = GetSelectedConfig()
          if not src or not ns.Presets or not ns.Presets.EnumeratePushTargets then return true end
          local n = 0
          for _, t in ipairs(ns.Presets.EnumeratePushTargets(GetSelectedBarType(), _pushScope ~= "sameType")) do
            if t.cfg ~= src and (_pushScope ~= "custom" or _pushSelected[t.key]) then n = n + 1 end
          end
          return "Overwrite " .. n .. " bar(s) with this bar's look?"
        end,
        func = function()
          local src = GetSelectedConfig()
          if not src or not ns.Presets or not ns.Presets.PushLook then return end
          local targets = {}
          for _, t in ipairs(ns.Presets.EnumeratePushTargets(GetSelectedBarType(), _pushScope ~= "sameType")) do
            if t.cfg ~= src and (_pushScope ~= "custom" or _pushSelected[t.key]) then
              targets[#targets + 1] = t
            end
          end
          local n = ns.Presets.PushLook(src, EnsureSaveCategories(), targets)
          print("|cff00ccffArcUI|r: Applied this look to " .. n .. " bar(s).")
          LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI")
        end,
        order = 2.7353,
        width = 0.7,
        disabled = function()
          if _pushScope ~= "custom" then return false end
          return next(_pushSelected) == nil
        end,
        hidden = function() return GetSelectedConfig() == nil or collapsedSections.presets end
      },
      pushTargets = {
        type = "multiselect",
        name = "Choose Bars",
        desc = "Pick which bars receive this look, then press Apply. Only configured bars are listed.",
        values = function()
          local vals = {}
          if not ns.Presets or not ns.Presets.EnumeratePushTargets then return vals end
          local src = GetSelectedConfig()
          for _, t in ipairs(ns.Presets.EnumeratePushTargets(GetSelectedBarType(), true)) do
            if t.cfg ~= src then vals[t.key] = t.label end
          end
          return vals
        end,
        get = function(_, key) return _pushSelected[key] == true end,
        set = function(_, key, v) _pushSelected[key] = v or nil end,
        order = 2.7354,
        width = 1.1,  -- per-checkbox width: items flow several per row instead of one giant column
        hidden = function()
          if GetSelectedConfig() == nil or collapsedSections.presets then return true end
          return _pushScope ~= "custom"
        end
      },

      skinLibraryCount = {
        type = "description",
        name = function()
          if not ns.Presets then return "" end
          local barType = GetSelectedBarType()
          local count = ns.Presets.GetSkinCount(barType)
          if count == 0 then return "|cff888888No saved skins yet.|r" end
          return "|cff888888" .. count .. " skin(s) in library|r"
        end,
        order = 2.745,
        hidden = function() return GetSelectedConfig() == nil or collapsedSections.presets end
      },
      
      -- ═══════════════════════════════════════════════════════════════
      -- AUTO-SWITCH (rules exist = auto-switch is active)
      -- ═══════════════════════════════════════════════════════════════
      autoSwitchAddRule = {
        type = "execute",
        name = "+ Add Auto-Switch Rule",
        desc = "Add a rule to automatically load a skin on spec or talent change.\nRules are checked top-down, first match wins.",
        func = function()
          local cfg = GetSelectedConfig()
          if cfg then
            if not cfg.presets then cfg.presets = {} end
            if not cfg.presets.autoSwitch then cfg.presets.autoSwitch = { rules = {} } end
            local rules = cfg.presets.autoSwitch.rules
            rules[#rules + 1] = { specIndices = {}, skinName = nil, talentConditions = nil, talentMatchMode = "all" }
            LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI")
          end
        end,
        order = 2.87,
        width = 1.2,
        hidden = function()
          if GetSelectedConfig() == nil or collapsedSections.presets then return true end
          return not ns.Presets or ns.Presets.GetSkinCount() == 0
        end
      }
    }
  }
  
  local CGB = LibStub("ArcUI-CatalogGridBuilder-1.0", true)
  if CGB then
    local forecastGrid = CGB:GetGrid("forecastGrid")
    if not forecastGrid then
      forecastGrid = CGB:New({
        id = "forecastGrid", maxIcons = 20, iconWidth = 28, iconHeight = 28,
        cellWidth = 0.20, orderBase = 69.840, orderStep = 0.001, selectionMode = "toggle",
        dataProvider = function(grid)
          local cfg = GetSelectedConfig()
          return cfg and cfg.prediction and cfg.prediction.spells or {}
        end,
        getEntryID = function(entry) return "spell:" .. tostring(entry.spellID or 0) end,
        getEntryIcon = function(entry) return C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(entry.spellID) or 134400 end,
        getEntryName = function(entry, state)
          local g = entry.gain or 0
          local gs = (g == math.floor(g)) and tostring(math.floor(g)) or tostring(g)
          local dim = (entry.enabled == false) and "|cff666666" or ""
          local dimE = (entry.enabled == false) and "|r" or ""
          local tm = (entry.talentConditions and #entry.talentConditions > 0) and "|cffffd700*|r" or ""
          return dim .. tm .. (state.selected and "|cff00ff00+" or "|cff88ff88+") .. gs .. "|r" .. dimE
        end,
        getEntryDesc = function(entry, state)
          local n = C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(entry.spellID) or "Unknown"
          local d = n .. "\nSpell ID: " .. (entry.spellID or "?") .. "\nGain: +" .. tostring(entry.gain or 0) .. " shards"
              .. "\nEnabled: " .. ((entry.enabled ~= false) and "Yes" or "No")
          if entry.talentConditions and #entry.talentConditions > 0 and ns.TalentPicker and ns.TalentPicker.GetConditionSummary then
            d = d .. "\n" .. ns.TalentPicker.GetConditionSummary(entry.talentConditions, entry.talentMatchMode)
          end
          return d .. (state.selected and "\n|cff00ff00Selected - edit below|r" or "\n|cff888888Click to select|r")
        end,
        onSelectionChanged = function(grid) LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI") end,
      })
    end
    local fh = function()
      if collapsedSections.prediction or collapsedSections.forecastSpells or not IsResourceBar() then return true end
      local cfg = GetSelectedConfig(); return not cfg or not cfg.tracking or cfg.tracking.secondaryType ~= "soulShards"
    end
    for k, v in pairs(forecastGrid:GetArgs()) do
      local oh = v.hidden
      v.hidden = function() if fh() then return true end; return oh and oh() end
      appearanceOptions.args[k] = v
    end
  end
  
  -- ═══════════════════════════════════════════════════════════════
  -- COMPACT AUTO-SWITCH RULES (up to 10)
  -- Per rule: [Rule N  Skin▼] [Talents] [×]
  --           ☑Spec1 ☑Spec2 ☑Spec3
  --           Talent summary
  -- ═══════════════════════════════════════════════════════════════
  local MAX_AUTOSWITCH_RULES = 10

  local function asHidden(ruleIndex)
    if GetSelectedConfig() == nil or collapsedSections.presets then return true end
    if not ns.Presets or ns.Presets.GetSkinCount() == 0 then return true end
    local cfg = GetSelectedConfig()
    if not cfg or not cfg.presets or not cfg.presets.autoSwitch then return true end
    local rules = cfg.presets.autoSwitch.rules
    return not rules or ruleIndex > #rules
  end

  local function asGetRule(ruleIndex)
    local cfg = GetSelectedConfig()
    if not cfg or not cfg.presets or not cfg.presets.autoSwitch then return nil end
    return cfg.presets.autoSwitch.rules and cfg.presets.autoSwitch.rules[ruleIndex]
  end

  local function asGetSkinNames()
    if not ns.Presets then return {} end
    return ns.Presets.GetSkinNames()
  end

  local function asToggleSpec(rule, specNum, value)
    if not rule.specIndices then rule.specIndices = {} end
    if value then
      for _, s in ipairs(rule.specIndices) do if s == specNum then return end end
      table.insert(rule.specIndices, specNum)
    else
      if #rule.specIndices == 0 then
        for i = 1, (GetNumSpecializations() or 4) do table.insert(rule.specIndices, i) end
      end
      for i = #rule.specIndices, 1, -1 do
        if rule.specIndices[i] == specNum then table.remove(rule.specIndices, i) end
      end
    end
  end

  local function asHasSpec(rule, specNum)
    if not rule.specIndices or #rule.specIndices == 0 then return true end
    for _, s in ipairs(rule.specIndices) do if s == specNum then return true end end
    return false
  end

  for ri = 1, MAX_AUTOSWITCH_RULES do
    local ruleIdx = ri
    local base = 2.76 + (ruleIdx - 1) * 0.01

    -- Row 1: Skin dropdown + Talents button + Remove
    appearanceOptions.args["asR" .. ruleIdx .. "Skin"] = {
      type = "select",
      name = "|cffffd700Rule " .. ruleIdx .. "|r  Skin",
      desc = "The skin to load when this rule matches.",
      values = asGetSkinNames,
      get = function()
        local rule = asGetRule(ruleIdx)
        return rule and rule.skinName
      end,
      set = function(info, value)
        local rule = asGetRule(ruleIdx)
        if rule then rule.skinName = value end
      end,
      order = base,
      width = 1.1,
      hidden = function() return asHidden(ruleIdx) end
    }

    appearanceOptions.args["asR" .. ruleIdx .. "Talents"] = {
      type = "execute",
      name = function()
        local rule = asGetRule(ruleIdx)
        if rule and rule.talentConditions and #rule.talentConditions > 0 then
          return "|cff00ff00Talents *|r"
        end
        return "Talents"
      end,
      desc = "Open the talent tree to set conditions.\nGreen = required, Red = excluded.\nLeave empty to match by spec only.",
      func = function()
        if ns.TalentPicker and ns.TalentPicker.OpenPicker then
          local rule = asGetRule(ruleIdx)
          if not rule then return end
          ns.TalentPicker.OpenPicker(rule.talentConditions, rule.talentMatchMode or "all", function(conditions, newMatchMode)
            local r = asGetRule(ruleIdx)
            if r then
              r.talentConditions = conditions
              r.talentMatchMode = newMatchMode
              LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI")
            end
          end)
        else
          print("|cff00ccffArcUI|r: Talent picker not available")
        end
      end,
      order = base + 0.001,
      width = 0.6,
      hidden = function() return asHidden(ruleIdx) end
    }

    appearanceOptions.args["asR" .. ruleIdx .. "Remove"] = {
      type = "execute",
      name = "X",
      desc = "Remove this rule.",
      func = function()
        local cfg = GetSelectedConfig()
        if cfg and cfg.presets and cfg.presets.autoSwitch and cfg.presets.autoSwitch.rules then
          table.remove(cfg.presets.autoSwitch.rules, ruleIdx)
          LibStub("AceConfigRegistry-3.0"):NotifyChange("ArcUI")
        end
      end,
      order = base + 0.002,
      width = 0.3,
      hidden = function() return asHidden(ruleIdx) end
    }

    -- Row 2: Spec toggles (with spec icons)
    local numSpecs = GetNumSpecializations and GetNumSpecializations() or 4
    for si = 1, numSpecs do
      local specIdx = si
      local _, specName, _, specIcon = GetSpecializationInfo(specIdx)
      local iconStr = specIcon and ("|T" .. specIcon .. ":14:14|t") or ("Spec " .. specIdx)
      appearanceOptions.args["asR" .. ruleIdx .. "Spec" .. specIdx] = {
        type = "toggle",
        name = iconStr,
        desc = specName or ("Spec " .. specIdx),
        get = function()
          local rule = asGetRule(ruleIdx)
          return rule and asHasSpec(rule, specIdx)
        end,
        set = function(info, value)
          local rule = asGetRule(ruleIdx)
          if rule then asToggleSpec(rule, specIdx, value) end
        end,
        order = base + 0.003 + specIdx * 0.0001,
        width = 0.3,
        hidden = function() return asHidden(ruleIdx) end
      }
    end

    -- Row 3: Talent condition summary
    appearanceOptions.args["asR" .. ruleIdx .. "Summary"] = {
      type = "description",
      name = function()
        local rule = asGetRule(ruleIdx)
        if not rule then return "" end
        if rule.talentConditions and #rule.talentConditions > 0 and ns.TalentPicker and ns.TalentPicker.GetConditionSummary then
          return ns.TalentPicker.GetConditionSummary(rule.talentConditions, rule.talentMatchMode)
        end
        return "|cff666666No talent conditions - matches checked specs only|r"
      end,
      fontSize = "small",
      order = base + 0.005,
      width = "full",
      hidden = function() return asHidden(ruleIdx) end
    }
  end

  return appearanceOptions
end

-- ===================================================================
-- END OF ArcUI_AppearanceOptions.lua
-- ===================================================================