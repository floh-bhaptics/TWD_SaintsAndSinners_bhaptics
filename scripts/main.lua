-- TWD_SaintsAndSinners_bhaptics
-- UE4SS Lua mod for The Walking Dead: Saints & Sinners (the first game)
-- Triggers haptic feedback on bHaptics devices via bhaptics_wrapper.dll
--
-- Successor of McFredward's twd_bhaptics (https://github.com/McFredward/twd_bhaptics),
-- written from scratch: it asks the game by name (health, grabs, holsters) instead
-- of reading memory addresses. The weapon hooks come from Astienth's mod for
-- Chapter 2 (https://github.com/Astienth/TWDSS_Retribution_bhaptics_protube).

local APP_ID  = "6b26f894c789568a788c987f"
local API_KEY = "l4LSJfzDaFJXXX3fsWzo"

local MOD_VERSION      = "1.0.1"  -- keep in sync with the release tag (v0.1.0)
local MOD_TAG          = "[TWD_SaintsAndSinners_bhaptics] "
local DEBUG            = false     -- true: log every hook and effect. Set to false for a release!

local POLL_INTERVAL_MS = 2000   -- how often we look for the player / newly loaded blueprints
local STATUS_MS        = 100    -- how often health, grabs, holsters etc. are checked
local HEARTBEAT_MS     = 1000   -- low-health heartbeat interval
local WINDED_MS        = 1500   -- heavy breathing interval while exhausted
local SETTLE_MS        = 3000   -- no status effects right after a level has loaded

local LOW_HEALTH       = 0.25   -- heartbeat below this share of the maximum health
local MIN_CHANGE       = 0.01   -- smaller health changes are ignored (share of the maximum)
local RECOIL_OFF_HAND  = 0.6    -- recoil intensity on the supporting hand
local BANDAGE_STEP     = 25     -- one pulse per this many winding updates

-- ─── Logging ──────────────────────────────────────────────────────────────────

local function Log(msg)
    print(MOD_TAG .. tostring(msg) .. "\n")
end

local function Debug(fmt, ...)
    if DEBUG then Log(string.format(fmt, ...)) end
end

local reportedErrors = {}
local function LogOnce(msg)
    if reportedErrors[msg] then return end
    reportedErrors[msg] = true
    Log(msg)
end

-- ─── Load wrapper ─────────────────────────────────────────────────────────────

local ok, bhaptics = pcall(require, "bhaptics_wrapper")
if not ok then
    Log("ERROR: Could not load bhaptics_wrapper.dll")
    Log(tostring(bhaptics))
    return
end

-- ─── bHaptics play helpers ────────────────────────────────────────────────────
-- Event names are lower case, exactly as in the developer portal.

-- Always plays, even if the same event is still running (recoil, hits)
local function Effect(eventName, intensity, angleX)
    intensity = intensity or 1.0
    angleX    = (angleX or 0.0) % 360
    Debug("Effect %s (intensity %.2f, angle %.0f)", eventName, intensity, angleX)
    local reqId = bhaptics.play_param(eventName, 0, intensity, 1.0, angleX, 0.0)
    if type(reqId) == "number" and reqId < 0 then
        LogOnce("Could not play '" .. eventName .. "' - does the event exist in the developer portal?")
    end
end

-- Skipped while the same event is still running
local function EffectOnce(eventName, intensity, angleX)
    if bhaptics.is_playing_by_event_id(eventName) then return end
    Effect(eventName, intensity, angleX)
end

-- Arm and vest on one side ("l" or "r")
local function ArmAndVest(side, intensity)
    Effect("recoilarm_"  .. side, intensity)
    Effect("recoilvest_" .. side, intensity)
end

-- ─── Connect to bHaptics Player ───────────────────────────────────────────────

local function Connect()
    local initOk, initErr = bhaptics.registry_and_init(API_KEY, APP_ID, "{}")
    if not initOk then
        Log("ERROR: Init failed: " .. tostring(initErr))
        return
    end
    Log("Connected.")
    ExecuteWithDelay(500, function() Effect("heartbeat") end)
end

if bhaptics.is_player_installed() and not bhaptics.is_player_running() then
    Log("bHaptics Player not running, launching it...")
    bhaptics.launch_player(true)
    ExecuteWithDelay(3000, Connect)
else
    Connect()
end

-- ─── General helpers ──────────────────────────────────────────────────────────

-- True if the same key was used less than ms ago
local lastUse = {}
local function Throttled(key, ms)
    local now = os.clock() * 1000
    if lastUse[key] and now - lastUse[key] < ms then return true end
    lastUse[key] = now
    return false
end

local function IsValid(obj)
    if obj == nil then return false end
    local ran, valid = pcall(function() return obj:IsValid() end)
    return ran and valid == true
end

-- Value of a hook parameter, nil if it can't be read
local function Get(param)
    if param == nil then return nil end
    local ran, value = pcall(function() return param:get() end)
    if ran then return value end
    return nil
end

-- Object property, nil if it isn't a valid object
local function Prop(obj, name)
    local ran, value = pcall(function() return obj[name] end)
    if ran and IsValid(value) then return value end
    return nil
end

-- Number or boolean from calling a function on an object, nil if that fails
local function Call(obj, name, ...)
    local args = { ... }
    local ran, value = pcall(function() return obj[name](obj, table.unpack(args)) end)
    if ran then return value end
    LogOnce("Could not call " .. name .. ": " .. tostring(value))
    return nil
end

-- Full path of an object without the class name in front
local function PathOf(obj)
    if not IsValid(obj) then return nil end
    local ran, name = pcall(function() return obj:GetFullName() end)
    if not ran or type(name) ~= "string" then return nil end
    return name:match("^%S+%s+(.+)$") or name
end

-- ─── Player ───────────────────────────────────────────────────────────────────
-- Only object paths are kept between frames, never the objects themselves: a
-- stale object reference can crash the game after a level change.

local playerPath   = nil
local playerSince  = 0
local health       = nil    -- share of the maximum health (0..1), nil = not known yet
local dead         = false
local lastDamageId = nil
local grabs        = {}     -- grapple location -> time of the last hold effect
local carried      = {}     -- holster name -> true/false, nil = not known yet
local slotItems    = {}     -- holster slot -> path of the item that was last in it
local slotEmptied  = {}     -- holster slot -> time when it was found empty
local bandageCount = 0
local lastConsume  = -10000

local function NowMs()
    return os.clock() * 1000
end

local function Player()
    if playerPath == nil then return nil end
    local player = StaticFindObject(playerPath)
    return IsValid(player) and player or nil
end

-- While a level loads, the game fills holsters and sets the health
local function Settled()
    return NowMs() - playerSince > SETTLE_MS
end

-- ─── Hands ────────────────────────────────────────────────────────────────────
-- Every weapon knows which hands hold it (SDIHeldActor), so there is no need to
-- remember who grabbed what. That also works with a weapon in each hand.

local SIDES = { [0] = "l", [1] = "r" }   -- EControllerHand

local function HandSide(hand)
    if not IsValid(hand) then return nil end
    return SIDES[hand:GetControllerHand()]
end

-- Returns primary side, supporting side ("l", "r" or nil).
-- Both are nil if the player doesn't hold the item (enemies, thrown weapons).
local function HoldingSides(item)
    if not IsValid(item) then return nil, nil end
    local ran, primary, secondary = pcall(function()
        if not item:IsHeldByPlayer() then return nil, nil end
        return HandSide(item:GetPrimaryHeldHand()), HandSide(item:GetSecondaryHeldHand())
    end)
    if not ran then
        -- Better an effect on both sides than none at all
        LogOnce("Could not read the weapon hand: " .. tostring(primary))
        return "r", "l"
    end
    if primary == nil then primary, secondary = secondary, nil end
    if primary == secondary then secondary = nil end
    return primary, secondary
end

-- ─── Damage ───────────────────────────────────────────────────────────────────

local function Location(actor)
    local v = actor:K2_GetActorLocation()
    return v.X, v.Y
end

-- The camera follows the headset, the player's capsule might not
local function PlayerYaw(player)
    local ran, yaw = pcall(function()
        return player.Controller.PlayerCameraManager:GetCameraRotation().Yaw
    end)
    if ran and type(yaw) == "number" then return yaw end
    return player:K2_GetActorRotation().Yaw
end

-- What the game knows about the last damage (RepDamageTakenData):
-- returns angle (0..360, nil if unknown), kind ("explosion", "bullet" or nil)
local function LastDamage(player)
    local angle, kind
    local ran, err = pcall(function()
        local data = player.RepDamageTakenData
        local id = tostring(data.DamageID) .. "/" .. tostring(data.Timestamp)
        if id == lastDamageId then return end   -- still the previous hit
        lastDamageId = id

        local causer = Prop(data, "DamageCauser")
        local typeName = PathOf(Prop(data, "DamageTypeClass")) or "unknown"
        Debug("Damage type %s, causer %s", typeName, PathOf(causer) or "unknown")
        local short = (typeName:match("[^./]+$") or typeName):lower()
        if data.bRadialDamage == true or short:find("explo") then
            kind = "explosion"
        elseif short:find("bullet") or short:find("firearm") or short:find("gun") or short:find("ballistic") then
            kind = "bullet"
        end

        -- An explosion comes from the grenade, not from whoever threw it
        local pawn = Prop(data, "InstigatorPawn")
        local source = pawn or causer
        if kind == "explosion" then source = causer or pawn end
        if source == nil or PathOf(source) == playerPath then return end
        local px, py = Location(player)
        local sx, sy = Location(source)
        if px == sx and py == sy then return end
        local delta = math.deg(math.atan(sy - py, sx - px)) - PlayerYaw(player)
        angle = (360 - delta) % 360
    end)
    if not ran then LogOnce("Could not read the damage data: " .. tostring(err)) end
    return angle, kind
end

local function OnDamage(player, amount)
    local angle, kind = LastDamage(player)
    local intensity = math.max(0.5, math.min(1.0, 0.5 + amount * 2))
    Debug("Damage %.0f %%, %s, direction %s", amount * 100, kind or "other", angle and "known" or "unknown")
    if kind == "explosion" then
        EffectOnce("explosionface", intensity, angle)
    elseif kind == "bullet" then
        EffectOnce("bullethit", intensity, angle)
    else
        -- Bites hurt continuously, and the grab itself is already felt
        EffectOnce("impact", next(grabs) and intensity * 0.5 or intensity, angle)
    end
    EffectOnce("shotvisor")
end

-- ─── Health ───────────────────────────────────────────────────────────────────

local function HealthTick(player)
    local isDead = Call(player, "IsDead") == true
    if isDead and not dead and Settled() then
        Effect("death")
        Effect("shotvisor")
    end
    dead = isDead

    local value = Call(player, "GetHealthValue")
    if type(value) ~= "number" then return end
    local ran, max = pcall(function() return player.MaxHealth end)
    if not ran or type(max) ~= "number" or max <= 0 then max = 100 end
    local new = value / max

    if health == nil then Debug("Health %.2f of %.2f", value, max) end
    if health == nil or dead or not Settled() then
        health = new
    elseif new <= health - MIN_CHANGE then
        OnDamage(player, health - new)
        health = new
    elseif new >= health + MIN_CHANGE then
        EffectOnce("healing")
        health = new
    end
end

local function HeartbeatTick(player)
    if dead or health == nil then return end
    if health > 0 and health < LOW_HEALTH then EffectOnce("heartbeat") end
end

local function WindedTick(player)
    if not dead and Call(player, "IsWinded") == true then EffectOnce("lungcontraction2") end
end

-- ─── Walker grabs ─────────────────────────────────────────────────────────────
-- ETWDCharacterGrappleLocation: where on the player's body the attacker holds on

local GRABS = {
    [0] = { name = "unknown",   sides = { "l", "r" } },
    [1] = { name = "head",      sides = { "l", "r" }, head = true },
    [2] = { name = "left arm",  sides = { "l" },      arms = true },
    [3] = { name = "right arm", sides = { "r" },      arms = true },
    [4] = { name = "both arms", sides = { "l", "r" }, arms = true },
    [5] = { name = "neck",      sides = { "l", "r" }, head = true },
    [6] = { name = "front",     sides = { "l", "r" } },
    [7] = { name = "back",      sides = { "l", "r" }, angle = 180 },
}
local HOLD_MS = 1100   -- a bit longer than the pattern, which is 1000 ms

local function GrabTick(player)
    local current = {}
    local count = Call(player, "GetNumGrappleAttackers")
    if type(count) == "number" and not dead then
        for i = 0, count - 1 do
            local location = Call(player, "GetGrappleAttackerLocation", i)
            current[GRABS[location] and location or 0] = true
        end
    end

    for location in pairs(current) do
        local grab, now = GRABS[location], NowMs()
        if grabs[location] == nil then
            Debug("Grabbed: %s", grab.name)
            for _, side in ipairs(grab.sides) do
                if grab.arms then EffectOnce("zombiegrabarm_" .. side) end
                EffectOnce("zombiegrabvest_" .. side, 1.0, grab.angle)
            end
            if grab.head then EffectOnce("shotvisor") end
            grabs[location] = now
        elseif grab.arms and now - grabs[location] >= HOLD_MS then
            for _, side in ipairs(grab.sides) do EffectOnce("zombieholdarm_" .. side) end
            grabs[location] = now
        end
    end
    for location in pairs(grabs) do
        if not current[location] then
            Debug("Released: %s", GRABS[location].name)
            grabs[location] = nil
        end
    end
end

-- ─── Backpack, holsters, flashlight, journal ──────────────────────────────────

local function Holding(functionName)
    return function(player) return Call(player, functionName) end
end

-- True if an item is in the holster, false once the player has drawn it.
-- When a level ends, the game empties all holsters as well. Nobody holds those
-- items, so the second return value says that no effect should play.
local DRAW_MS = 500     -- how long to wait for the drawn item to arrive in the hand

local function InSlot(slotName)
    return function(player)
        local slot = Prop(player, slotName)
        if slot == nil then return nil end
        local item = Call(slot, "GetCurrentInventory")
        -- The holster may still know an item that is already in the hand
        if IsValid(item) and Call(item, "IsInsideInventory") == true then
            slotItems[slotName]   = PathOf(item)
            slotEmptied[slotName] = nil
            return true
        end

        local path = slotItems[slotName]
        if path == nil then return false end   -- was empty before
        local last = StaticFindObject(path)
        if IsValid(last) and Call(last, "IsHeldByPlayer") == true then
            slotItems[slotName] = nil
            return false
        end
        slotEmptied[slotName] = slotEmptied[slotName] or NowMs()
        if NowMs() - slotEmptied[slotName] < DRAW_MS then return nil end
        slotItems[slotName] = nil
        return false, true
    end
end

-- on / off: effect when the state changes to true / to false
local CARRIED = {
    { name = "backpack",   state = Holding("IsHoldingBackpack"),      on = "backpackretrieve_l", off = "backpackstore_l" },
    { name = "back",       state = InSlot("BackInventorySlot"),       on = "backpackstore_r",    off = "backpackretrieve_r" },
    { name = "left hip",   state = InSlot("LeftHipInventorySlot"),    on = "hipholster_l",       off = "hipholster_l" },
    { name = "right hip",  state = InSlot("RightHipInventorySlot"),   on = "hipholster_r",       off = "hipholster_r" },
    { name = "flashlight", state = Holding("IsHoldingFlashlight"),    on = "lampout",            off = "lampout" },
    { name = "journal",    state = Holding("IsHoldingNotebook"),      on = "bookout",            off = "bookout" },
}

local function CarriedTick(player)
    for _, entry in ipairs(CARRIED) do
        local state, silent = entry.state(player)
        if type(state) == "boolean" then
            local before = carried[entry.name]
            carried[entry.name] = state
            if before ~= nil and before ~= state and not silent and Settled() and not dead then
                Debug("%s: %s", entry.name, tostring(state))
                EffectOnce(state and entry.on or entry.off)
            end
        end
    end
end

-- ─── Food, medicine, bandages ─────────────────────────────────────────────────
-- Getting healthier is felt through HealthTick, whatever the reason.

local CONSUMABLES = {
    { "drink", "drinking" }, { "water", "drinking" }, { "soda",  "drinking" }, { "juice", "drinking" },
    { "beer",  "drinking" }, { "whisk", "drinking" }, { "bourbon", "drinking" }, { "liquor", "drinking" },
    { "cig",   "smoking"  }, { "smok",  "smoking"  },
}

local function ConsumeEffect(item)
    local name = (PathOf(item) or ""):match("[^./]*$"):lower()
    local effect = "eating"
    for _, entry in ipairs(CONSUMABLES) do
        if name:find(entry[1], 1, true) then effect = entry[2] break end
    end
    Debug("Consuming %s", name)
    EffectOnce(effect)
    lastConsume = NowMs()
end

local function ConsumeTick(player)
    local item = Prop(player, "ConsumingItem")
    if item ~= nil then ConsumeEffect(item) end
end

-- Only needed if the game doesn't fill ConsumingItem in VR
local function OnFinishConsume(Context)
    if NowMs() - lastConsume > 3000 then ConsumeEffect(Get(Context)) end
end

-- Felt on the hand that winds the bandage, not on the bandaged one
local function BandagePulse(Context)
    local attachSide = HandSide(Prop(Get(Context), "BandageAttachHand"))
    if attachSide == nil then return end
    ArmAndVest(attachSide == "r" and "l" or "r", 0.75)
end

local function OnBandageAttach(Context)
    bandageCount = 0
    BandagePulse(Context)
end

local function OnBandageWinding(Context)
    bandageCount = bandageCount + 1
    if bandageCount % BANDAGE_STEP == 0 then BandagePulse(Context) end
end

-- ─── Landing ──────────────────────────────────────────────────────────────────

local function OnLanded()
    if Settled() then EffectOnce("landafterjump") end
end

-- ─── Weapons ──────────────────────────────────────────────────────────────────

-- Called by the blueprint hooks and by the native one, so the same shot can
-- arrive twice. The fastest guns fire about every 70 ms.
local function OnGunFired(Context)
    local gun = Get(Context)
    local primary, secondary = HoldingSides(gun)
    if primary == nil then return end
    local path = PathOf(gun) or "gun"
    if Throttled(path, 40) then return end
    Debug("Shot: %s", path)
    ArmAndVest(primary)
    if secondary ~= nil then ArmAndVest(secondary, RECOIL_OFF_HAND) end
end

-- A stab reports a hit as well, so don't play both
local function OnMelee(action)
    return function(Context)
        local primary, secondary = HoldingSides(Get(Context))
        if primary == nil or Throttled("melee_" .. primary, 100) then return end
        Debug("Melee %s", action)
        ArmAndVest(primary)
        if secondary ~= nil then ArmAndVest(secondary, RECOIL_OFF_HAND) end
    end
end

-- ─── Hook list ────────────────────────────────────────────────────────────────
-- Blueprint paths from Astien's mod for Chapter 2, which shares most of its code
-- with this game. Each hook is registered as soon as its class is loaded, so
-- classes that don't exist in this game are simply never hooked.

local PLAYER  = "/Game/Blueprints/Player/BP_BaseVR3PlayerCharacter.BP_BaseVR3PlayerCharacter_C:"
local WEAPONS = "/Game/Blueprints/Interactables/Weapons/"
local MELEE   = WEAPONS .. "Melee/BP_Melee_Weapon_Base.BP_Melee_Weapon_Base_C:"
local BANDAGE = "/Game/Blueprints/Interactables/Props/BP_Bandages.BP_Bandages_C:"
local LOOT    = "/Game/Blueprints/Interactables/Loot/"

local HOOKS = {
    -- Player
    { PLAYER .. "OnLanded",                    OnLanded },

    -- Guns
    { WEAPONS .. "45Revolver/BP_45Revolver.BP_45Revolver_C:ModeFiredRound",                         OnGunFired },
    { WEAPONS .. "Beretta_M9/BP_Beretta_M9.BP_Beretta_M9_C:ModeFiredRound",                         OnGunFired },
    { WEAPONS .. "BoltActionRifle/BP_BoltActionRifle.BP_BoltActionRifle_C:ModeFiredRound",          OnGunFired },
    { WEAPONS .. "DoubleBarrelShotgun/BP_DoubleBarrelShotgun.BP_DoubleBarrelShotgun_C:ModeFiredRound", OnGunFired },
    { WEAPONS .. "Benelli_SuperNova/BP_Benelli_SuperNova.BP_Benelli_SuperNova_C:ModeFiredRound",    OnGunFired },
    { WEAPONS .. "GrenadeLauncher/BP_GrenadeLauncher.BP_GrenadeLauncher_C:ModeFiredRound",          OnGunFired },
    { WEAPONS .. "LeverActionRifle/BP_LeverActionRifle.BP_LeverActionRifle_C:ModeFiredRound",       OnGunFired },
    { WEAPONS .. "M416/BP_M416.BP_M416_C:ModeFiredRound",                                           OnGunFired },
    { WEAPONS .. "SawedOff/BP_SawedOff_LowEnd_Crafted.BP_SawedOff_LowEnd_Crafted_C:ModeFiredRound", OnGunFired },
    { WEAPONS .. "SMG/BP_SMG_Crafted.BP_SMG_Crafted_C:ModeFiredRound",                              OnGunFired },
    -- Base class in the game's C++ code: meant to catch guns that aren't listed above
    { "/Script/SDIVRPlayerPlugin.SDIWeaponFirearm:ModeFiredRound",                                  OnGunFired },

    -- Melee
    { MELEE .. "BloodyWeaponOnWeaponHit", OnMelee("hit") },
    { MELEE .. "StartStab",               OnMelee("stab") },
    { MELEE .. "OnWeaponRemovedFromStab", OnMelee("pulled out") },

    -- Food, medicine, bandages
    { LOOT .. "BP_Food_Base.BP_Food_Base_C:FinishConsume",         OnFinishConsume },
    { LOOT .. "BP_Medicine_Base.BP_Medicine_Base_C:FinishConsume", OnFinishConsume },
    { BANDAGE .. "AttachBandage",        OnBandageAttach },
    { BANDAGE .. "UpdateBandageWinding", OnBandageWinding },
}

-- ─── Deferred hook registration ───────────────────────────────────────────────
-- Nothing is hooked at startup. A poll loop waits until the player exists, then
-- registers every hook whose class is loaded. Classes that load later are picked
-- up on a later pass.
-- Every hook is registered only once: UE4SS finds blueprint hooks by the
-- function's full name, so they keep working when a level change reloads the
-- class. Registering them again would call every callback twice.

local registered = {}   -- path -> true
local failed     = {}   -- path -> class address at the time registration failed

local function ObjectAddress(obj)
    local ran, addr = pcall(function() return obj:GetAddress() end)
    if ran and addr ~= nil then return addr end
    return 1   -- unknown: treat the class as unchanged
end

-- Errors in a callback are logged once. Never returns a value, because UE4SS
-- would use it as the return value of the hooked function.
local function Safe(path, callback)
    return function(...)
        local ran, err = pcall(callback, ...)
        if not ran then LogOnce("Error in hook " .. path .. ": " .. tostring(err)) end
    end
end

local function RegisterAvailableHooks()
    local added = 0
    for _, entry in ipairs(HOOKS) do
        local path, callback = entry[1], entry[2]
        if not registered[path] then
            local cls = StaticFindObject(path:match("^(.-):"))
            if IsValid(cls) then
                local addr = ObjectAddress(cls)
                if failed[path] ~= addr then
                    local ran, err = pcall(RegisterHook, path, Safe(path, callback))
                    if ran then
                        registered[path] = true
                        failed[path] = nil
                        added = added + 1
                        Debug("Hooked %s", path)
                    else
                        failed[path] = addr
                        Log("Hook failed: " .. path .. " (" .. tostring(err) .. ")")
                    end
                end
            end
        end
    end
    if added > 0 then
        local total = 0
        for _ in pairs(registered) do total = total + 1 end
        Log("Registered " .. added .. " new hooks (" .. total .. "/" .. #HOOKS .. " active).")
    end
end

local function UpdatePlayer()
    if Player() ~= nil then return true end

    local player = FindFirstOf("BP_BaseVR3PlayerCharacter_C")
    if not IsValid(player) then player = FindFirstOf("TWDPlayerCharacter") end
    local path = PathOf(player)
    if path == playerPath then return path ~= nil end

    playerPath, playerSince = path, NowMs()
    health, dead, lastDamageId = nil, false, nil
    grabs, carried, slotItems, slotEmptied = {}, {}, {}, {}
    bandageCount, lastConsume = 0, -10000
    if path == nil then
        Debug("Player gone, waiting for the next one.")
        return false
    end
    Debug("Player found: %s", path)
    return true
end

-- ─── Loops ────────────────────────────────────────────────────────────────────

local function PollTick()
    if UpdatePlayer() then RegisterAvailableHooks() end
end

-- Runs ticks that need the player, in the given order (health first, because it
-- knows whether the player is dead). A failing tick doesn't stop the others.
local function PlayerTicks(ticks)
    return function()
        local player = Player()
        if player == nil then return end
        for _, entry in ipairs(ticks) do
            local ran, err = pcall(entry[2], player)
            if not ran then LogOnce(entry[1] .. " failed: " .. tostring(err)) end
        end
    end
end

local function Loop(name, intervalMs, tick)
    LoopAsync(intervalMs, function()
        ExecuteInGameThread(function()
            local ran, err = pcall(tick)
            if not ran then LogOnce(name .. " failed: " .. tostring(err)) end
        end)
        return false
    end)
end

Loop("Poll",      POLL_INTERVAL_MS, PollTick)
Loop("Status",    STATUS_MS,        PlayerTicks({
    { "Health",  HealthTick },
    { "Grab",    GrabTick },
    { "Carried", CarriedTick },
    { "Consume", ConsumeTick },
}))
Loop("Heartbeat", HEARTBEAT_MS,     PlayerTicks({ { "Heartbeat", HeartbeatTick } }))
Loop("Winded",    WINDED_MS,        PlayerTicks({ { "Winded", WindedTick } }))

Log("Version " .. MOD_VERSION .. " loaded" .. (DEBUG and " (debug logging on)" or "") .. ", waiting for the player...")