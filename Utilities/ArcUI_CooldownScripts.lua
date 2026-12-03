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

-- Is this cooldown running? Always a plain boolean.
function CS.Shown(cd)
  if not cd then return false end
  local shown = cd:IsShown()
  if not (issecretvalue and issecretvalue(shown)) then return shown == true end
  local id = cd._arcStateSpell
  if not id then return false end
  if cd._arcStateKind == "charge" then
    local c = C_Spell.GetSpellCharges(id)
    return c ~= nil and c.isActive == true
  end
  local info = C_Spell.GetSpellCooldown(id)
  return info ~= nil and info.isActive == true and info.isOnGCD ~= true
end
