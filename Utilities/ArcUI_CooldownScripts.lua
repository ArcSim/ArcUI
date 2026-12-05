-- Script handlers for Cooldown frames.
-- The game refuses a secret duration on a Cooldown that carries addon script
-- handlers, and that includes Blizzard's own calls on a Cooldown we hooked.
-- So the scripts live on a child driver frame instead: a child gets OnShow and
-- OnHide along with its parent, and a finished (or cleared) cooldown hides
-- itself, so the driver's OnHide while the cooldown is no longer shown stands
-- in for OnCooldownDone.

local ADDON, ns = ...

local CS = {}
ns.CooldownScripts = CS

local function Run(list, cd)
  if list then
    for i = 1, #list do list[i](cd) end
  end
end

-- End watch state (see the end watch below); declared here so the driver's
-- own finish can drop its cooldown from the watch and not fire done twice.
local watched = {}
local watchCount = 0
local ticker

local function Unwatch(cd)
  if watched[cd] then
    watched[cd] = nil
    watchCount = watchCount - 1
  end
  if watchCount <= 0 and ticker then
    watchCount = 0
    ticker:Cancel()
    ticker = nil
  end
end

local function Driver(cd)
  local d = cd._arcScriptDriver
  if d then return d end
  -- Scripts go on BEFORE the driver joins the cooldown: a child of a Cooldown
  -- already fed a secret duration inherits its secret state, and SetScript on
  -- such a frame is refused. Recorded on the cooldown only once complete.
  d = CreateFrame("Frame")
  d._arcHooks, d._arcSet = {}, {}
  d:SetScript("OnShow", function(self)
    Run(self._arcHooks.OnShow, cd)
    local f = self._arcSet.OnShow
    if f then f(cd) end
  end)
  d:SetScript("OnHide", function(self)
    Run(self._arcHooks.OnHide, cd)
    local f = self._arcSet.OnHide
    if f then f(cd) end
    -- a parent hiding leaves the cooldown's own shown flag on: not done
    local shown = cd:IsShown()
    if (issecretvalue and issecretvalue(shown)) or not shown then
      Unwatch(cd)
      Run(self._arcHooks.OnCooldownDone, cd)
      f = self._arcSet.OnCooldownDone
      if f then f(cd) end
    end
  end)
  d:SetParent(cd)
  cd._arcScriptDriver = d
  return d
end

-- HookScript stand-in: OnShow, OnHide or OnCooldownDone; fn gets the cooldown.
function CS.Hook(cd, script, fn)
  local hooks = Driver(cd)._arcHooks
  local list = hooks[script]
  if not list then
    list = {}
    hooks[script] = list
  end
  list[#list + 1] = fn
end

-- SetScript stand-in: one replaceable handler per script; nil clears it.
function CS.Set(cd, script, fn)
  Driver(cd)._arcSet[script] = fn
end

-- A Cooldown fed a secret duration reports a secret IsShown. The feeder tags
-- what it fed ("main": the GCD-stripped spell cooldown, "charge": the charge
-- recharge) so Shown can answer from the never-secret cooldown fields instead.
function CS.Tag(cd, spellID, kind)
  if not cd then return end
  cd._arcStateSpell = spellID
  cd._arcStateKind = kind
end

-- The never-secret answer for a tagged cooldown whose IsShown is secret.
local function TaggedRunning(cd)
  local id = cd._arcStateSpell
  if not id then return false end
  if cd._arcStateKind == "charge" then
    local c = C_Spell.GetSpellCharges(id)
    return c ~= nil and c.isActive == true
  end
  local info = C_Spell.GetSpellCooldown(id)
  return info ~= nil and info.isActive == true and info.isOnGCD ~= true
end

-- End watch. No event marks a cooldown's natural end, and a secret-fed
-- Cooldown's own finish is not a reliable signal, so a running cooldown read
-- through the secret path is re-checked every 0.1 s until it ends; then its
-- OnCooldownDone handlers run. Only while something is watched: a cooldown
-- that reads plain again (combat over) leaves the list to its own edges.
local function FireDone(cd)
  local d = cd._arcScriptDriver
  if not d then return end
  Run(d._arcHooks.OnCooldownDone, cd)
  local f = d._arcSet.OnCooldownDone
  if f then f(cd) end
end

-- Done handlers re-read state and may watch other cooldowns: collect first,
-- fire after the walk (no keys added to `watched` mid-traversal).
local finished, leaving = {}, {}
local function Tick()
  for cd in pairs(watched) do
    local shown = cd:IsShown()
    if not (issecretvalue and issecretvalue(shown)) then
      leaving[#leaving + 1] = cd
      if shown ~= true then finished[#finished + 1] = cd end
    elseif not TaggedRunning(cd) then
      leaving[#leaving + 1] = cd
      finished[#finished + 1] = cd
    end
  end
  for i = 1, #leaving do Unwatch(leaving[i]); leaving[i] = nil end
  for i = 1, #finished do
    local cd = finished[i]
    finished[i] = nil
    FireDone(cd)
  end
end

local function Watch(cd)
  if watched[cd] then return end
  watched[cd] = true
  watchCount = watchCount + 1
  if not ticker then ticker = C_Timer.NewTicker(0.1, Tick) end
end
CS._Watched = function() return watchCount end

-- Is this cooldown running? Always a plain boolean.
function CS.Shown(cd)
  if not cd then return false end
  local shown = cd:IsShown()
  if not (issecretvalue and issecretvalue(shown)) then return shown == true end
  local running = TaggedRunning(cd)
  if running then Watch(cd) end
  return running
end
