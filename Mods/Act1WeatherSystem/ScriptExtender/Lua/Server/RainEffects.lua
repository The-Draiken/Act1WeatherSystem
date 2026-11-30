-- Rain effects (server): who gets wet, torches and fires going out, puddles,
-- and lightning strikes.
--
-- It uses the game's own rules wherever it can:
--   * Wet is the game's WET condition. Applying it also dips held weapons in
--     water (DIPPED_WATER), which is what puts a held torch out.
--   * Braziers, campfires, bowls and sconces are lit by the BURNING status
--     (Larian's Torch.itemScript); removing it puts them out with their own
--     "off" sound, re-applying it lights them again.
--   * Puddles are real water surfaces, so creatures standing in them get wet,
--     lightning electrifies them and cold freezes them.
-- "Outside" comes from Shared/Shelter.lua (the game's own indoor zones).

local Catalog = Ext.Require("Shared/Catalog.lua")
local Shelter = Ext.Require("Shared/Shelter.lua")
local FireObjects = Ext.Require("Data/FireObjects.lua")
local Clock = Ext.Require("Server/Clock.lua")
local Log = Ext.Require("Shared/FileLog.lua").Get("server")

local SETTINGS = Catalog.SETTINGS
local NET = Catalog.NET

local TICK_MS = 2000
local AREA_RADIUS = 60            -- metres around party members where rain acts
local AREA_HEIGHT = 40            -- ignore creatures far above or below
local FIRE_RADIUS = 90            -- fires further away are put out when you get closer
local SCAN_EVERY_TICKS = 2        -- creatures rescanned every 4 s
local WET_DURATION = 18           -- seconds (3 turns), renewed while outside
local WET_EVERY_TICKS = 3         -- renew every 6 s
local FIRE_EVERY_TICKS = 3
local ITEM_SCAN_BATCH = 300       -- items looked at per tick when finding fires
local PUDDLE_SPACING = 3.5
local DRY_EVERY_MS = 40000        -- one puddle dries every 40 s in drying weather
local SUMMARY_EVERY_MS = 60000
local CALL_LIGHTNING_FX = "a3e2368b-f486-4cfc-b04a-b02e23383280" -- Call Lightning's bolt
local KID_TAG = "ee978587-6c68-4186-9bfc-3b3cc719a835"
local HAND_SLOTS = { "Melee Main Weapon", "Melee Offhand Weapon" }

-- How fast puddles form in each rain (seconds between new ones) and how big.
local FORMATION = {
    drizzle = { every = 30, r = { 0.7, 1.1 } },
    rain = { every = 12, r = { 1.0, 1.8 } },
    heavy_rain = { every = 6, r = { 1.4, 2.4 } },
    storm = { every = 5, r = { 1.6, 2.8 } },
}

local M = {}

local ready = false
local tickGeneration = 0
local tickCount = 0
local creatures = {}              -- { guid, x, y, z, outside } near the party
local fires = {}                  -- item guid -> { x, y, z } (fire objects in the level)
local fireCount = 0
local items = {}                  -- item guid -> { x, y, z } (every loaded item, for ground checks)
local itemQueue = nil             -- entities still to look at
local itemQueueIndex = 1
local itemScanAt = 0
local surfaceProbeDone = false
local lastFireCountLogged = -1
local lastPuddleAt = 0
local lastDryAt = 0
local lastSummaryAt = 0
local counters = { wet = 0, torches = 0, fires = 0, groundFires = 0, puddles = 0, dried = 0, strikes = 0 }
local errorsLogged = {}

local function LogError(key, err)
    if not errorsLogged[key] then
        errorsLogged[key] = true
        Log("Rain effects: " .. key .. " failed: " .. tostring(err))
    end
end

local function Setting(id, fallback)
    return Clock.Setting(id, fallback)
end

local function On(id)
    return Setting(id, true) ~= false
end

local function try(fn, ...)
    local ok, a, b, c = pcall(fn, ...)
    if ok then
        return a, b, c
    end
    return nil
end

local function Yes(fn, ...)
    local ok, value = pcall(fn, ...)
    return ok and value == 1
end

local function Saved()
    if type(PersistentVars) ~= "table" or type(PersistentVars.A1WS) ~= "table" then
        return nil
    end
    local saved = PersistentVars.A1WS
    saved.puddles = saved.puddles or {}
    saved.doused = saved.doused or {}
    return saved
end

local function Position(guid)
    local ok, x, y, z = pcall(Osi.GetPosition, guid)
    if ok and type(x) == "number" then
        return x, y, z
    end
    return nil
end

local function EntityPosition(entity)
    local t = try(function()
        return entity.Transform.Transform.Translate
    end)
    if t ~= nil then
        return t[1], t[2], t[3]
    end
    return nil
end

local function Name(guid)
    local text = try(function()
        return Osi.ResolveTranslatedString(Osi.GetDisplayName(guid))
    end)
    return text or tostring(guid)
end

---------------------------------------------------------------------------
-- Who is around
---------------------------------------------------------------------------

local function Players()
    local out = {}
    local rows = try(function()
        return Osi.DB_Players:Get(nil)
    end)
    for _, row in pairs(rows or {}) do
        local guid = row and row[1]
        if guid then
            local x, y, z = Position(guid)
            if x then
                out[#out + 1] = { guid = guid, x = x, y = y, z = z, region = try(Osi.GetRegion, guid) }
            end
        end
    end
    return out
end

local function PartySet(players)
    local set = {}
    for _, p in ipairs(players) do
        set[p.guid] = true
    end
    local rows = try(function()
        return Osi.DB_PartyMembers:Get(nil)
    end)
    for _, row in pairs(rows or {}) do
        if row and row[1] then
            set[row[1]] = true
        end
    end
    return set
end

local function NearParty(players, x, y, z, radius)
    for _, p in ipairs(players) do
        local dx, dz = x - p.x, z - p.z
        if dx * dx + dz * dz <= radius * radius and math.abs(y - p.y) <= AREA_HEIGHT then
            return true
        end
    end
    return false
end

local function ScanCreatures(players, region)
    local list = {}
    local entities = try(Ext.Entity.GetAllEntitiesWithComponent, "ServerCharacter") or {}
    for _, entity in pairs(entities) do
        local x, y, z = EntityPosition(entity)
        if x and NearParty(players, x, y, z, AREA_RADIUS) then
            local guid = try(function()
                return entity.Uuid.EntityUuid
            end)
            if guid and not Yes(Osi.IsDead, guid) then
                list[#list + 1] = {
                    guid = guid, x = x, y = y, z = z,
                    outside = Shelter.Classify(region, x, y, z) == "outside",
                }
            end
        end
    end
    creatures = list
end

---------------------------------------------------------------------------
-- Wet and torches
---------------------------------------------------------------------------

local function ApplyWet()
    for _, c in ipairs(creatures) do
        if c.outside and pcall(Osi.ApplyStatus, c.guid, "WET", WET_DURATION, 1, c.guid) then
            counters.wet = counters.wet + 1
        end
    end
end

local function DouseHeldTorches()
    for _, c in ipairs(creatures) do
        if c.outside then
            for _, slot in ipairs(HAND_SLOTS) do
                local item = try(Osi.GetEquippedItem, c.guid, slot)
                if item and item ~= "" and Yes(Osi.HasActiveStatus, item, "BURNING") then
                    if pcall(Osi.RemoveStatus, item, "BURNING") then
                        counters.torches = counters.torches + 1
                    end
                end
            end
        end
    end
end

---------------------------------------------------------------------------
-- World fires
---------------------------------------------------------------------------

local function TemplateGuid(guid)
    local text = try(Osi.GetTemplate, guid)
    if type(text) ~= "string" or #text < 36 then
        return nil
    end
    return string.lower(string.sub(text, -36))
end

-- Items stream in as you move, so the scan repeats; fires already known stay.
local ITEM_RESCAN_MS = 60000

local function StartItemScan()
    itemQueue = try(Ext.Entity.GetAllEntitiesWithComponent, "ServerItem") or {}
    itemQueueIndex = 1
    itemScanAt = Ext.Utils.MonotonicTime()
end

local function ScanItemsStep()
    if itemQueue == nil then
        return
    end
    local last = math.min(#itemQueue, itemQueueIndex + ITEM_SCAN_BATCH - 1)
    for index = itemQueueIndex, last do
        local entity = itemQueue[index]
        local guid = try(function()
            return entity.Uuid.EntityUuid
        end)
        local x, y, z = EntityPosition(entity)
        if guid and x then
            items[guid] = { x, y, z }
            if fires[guid] == nil then
                local template = TemplateGuid(guid)
                if template and FireObjects.Templates[template] then
                    fires[guid] = { x, y, z, held = FireObjects.Templates[template].held }
                    fireCount = fireCount + 1
                end
            end
        end
    end
    itemQueueIndex = last + 1
    if itemQueueIndex > #itemQueue then
        if fireCount ~= lastFireCountLogged then
            lastFireCountLogged = fireCount
            Log("Rain effects: " .. fireCount .. " fire objects known (braziers, campfires, sconces...); "
                .. #itemQueue .. " items loaded.")
        end
        itemQueue = nil
    end
end

local function DouseFires(players, region)
    local saved = Saved()
    if saved == nil then
        return
    end
    for guid, spot in pairs(fires) do
        local x, y, z = spot[1], spot[2], spot[3]
        if spot.held then
            x, y, z = Position(guid)
        end
        if x and NearParty(players, x, y, z, FIRE_RADIUS)
            and Shelter.Classify(region, x, y + 0.5, z) == "outside"
            and Yes(Osi.HasActiveStatus, guid, "BURNING")
            and not (spot.held and try(Osi.GetInventoryOwner, guid)) then
            if pcall(Osi.RemoveStatus, guid, "BURNING") then
                saved.doused[guid] = true
                counters.fires = counters.fires + 1
            end
        end
    end
end

-- Burning ground. Two ways to find it:
--  1. what the game says is under every creature outside and every nearby
--     object (Osi.GetSurfaceGroundAt), which always works;
--  2. the Script Extender's own list of surfaces, which reaches fire with no
--     one near it; what it offers is logged once so it can be checked.
-- Fire found outside gets a water puddle poured on it, which puts it out.
local GROUND_FIRE_RADIUS = 3.0
local SURFACE_COMPONENTS = { "ServerSurface", "Surface", "SurfaceComponent" }

local function IsFireSurface(name)
    return type(name) == "string" and string.find(string.lower(name), "fire", 1, true) ~= nil
end

local DouseGround -- defined after the puddle helpers

local function SurfaceFires(players)
    local found = {}
    for _, component in ipairs(SURFACE_COMPONENTS) do
        local list = try(Ext.Entity.GetAllEntitiesWithComponent, component)
        if type(list) == "table" and next(list) ~= nil then
            if not surfaceProbeDone then
                surfaceProbeDone = true
                local count, sample = 0, nil
                for _, entity in pairs(list) do
                    count = count + 1
                    sample = sample or entity
                end
                local dump = try(function()
                    return Ext.Json.Stringify(sample[component])
                end)
                Log("Rain effects: surface list '" .. component .. "' has " .. count .. " surfaces; sample: "
                    .. string.sub(tostring(dump), 1, 600))
            end
            for _, entity in pairs(list) do
                local data = try(function()
                    return entity[component]
                end)
                local kind = data and (try(function() return data.SurfaceType end)
                    or try(function() return data.Type end))
                if IsFireSurface(tostring(kind)) then
                    local x, y, z = EntityPosition(entity)
                    if not x then
                        local p = try(function() return data.Position end) or try(function() return data.Pos end)
                        if p ~= nil then
                            x = try(function() return p[1] end)
                            y = try(function() return p[2] end)
                            z = try(function() return p[3] end)
                        end
                    end
                    if type(x) == "number" and NearParty(players, x, y, z, FIRE_RADIUS) then
                        found[#found + 1] = { x, y, z }
                    end
                end
            end
            return found
        end
    end
    if not surfaceProbeDone then
        surfaceProbeDone = true
        Log("Rain effects: no surface list found (" .. table.concat(SURFACE_COMPONENTS, ", ")
            .. "); burning ground is found under creatures and objects.")
    end
    return found
end

local function DouseGroundFires(players, region)
    local spots = {}
    local function check(guid, x, y, z)
        local surface = try(Osi.GetSurfaceGroundAt, guid)
        if IsFireSurface(surface) then
            spots[#spots + 1] = { x, y, z }
        end
    end
    for _, c in ipairs(creatures) do
        if c.outside then
            check(c.guid, c.x, c.y, c.z)
        end
    end
    for guid, spot in pairs(items) do
        if NearParty(players, spot[1], spot[2], spot[3], AREA_RADIUS) then
            check(guid, spot[1], spot[2], spot[3])
        end
    end
    for _, spot in ipairs(SurfaceFires(players)) do
        spots[#spots + 1] = spot
    end
    for _, spot in ipairs(spots) do
        if Shelter.Classify(region, spot[1], spot[2] + 0.5, spot[3]) == "outside" then
            DouseGround(spot[1], spot[2], spot[3], players)
        end
    end
end

-- Fires the rain put out stay out until someone relights them or the party rests.
local function RelightFires(reason)
    local saved = Saved()
    if saved == nil then
        return
    end
    local count = 0
    for guid in pairs(saved.doused) do
        if not Yes(Osi.HasActiveStatus, guid, "BURNING") then
            if pcall(Osi.ApplyStatus, guid, "BURNING", -1, 1, guid) then
                count = count + 1
            end
        end
        saved.doused[guid] = nil
    end
    if count > 0 then
        Log("Relit " .. count .. " fire(s) the rain had put out, after a " .. reason .. ".")
    end
end

---------------------------------------------------------------------------
-- Puddles
---------------------------------------------------------------------------

local function PuddleNear(list, x, y, z, spacing)
    for index, p in ipairs(list) do
        local dx, dz = x - p[1], z - p[3]
        if dx * dx + dz * dz < spacing * spacing and math.abs(y - p[2]) < 3 then
            return p, index
        end
    end
    return nil
end

local function DryPuddle(saved, index)
    local p = saved.puddles[index]
    pcall(Osi.CreateSurfaceAtPosition, p[1], p[2], p[3], "SurfaceNone", p[4], -1.0)
    table.remove(saved.puddles, index)
    counters.dried = counters.dried + 1
end

-- At the limit, the puddle furthest from the party dries so new ones can
-- form where you are.
local function DryFurthest(saved, players)
    local worst, worstDistance = nil, -1
    for index, p in ipairs(saved.puddles) do
        local nearest = math.huge
        for _, pl in ipairs(players) do
            local dx, dz = p[1] - pl.x, p[3] - pl.z
            nearest = math.min(nearest, dx * dx + dz * dz)
        end
        if nearest > worstDistance then
            worst, worstDistance = index, nearest
        end
    end
    if worst then
        DryPuddle(saved, worst)
    end
end

DouseGround = function(x, y, z, players)
    local ok, err = pcall(Osi.CreateSurfaceAtPosition, x, y, z, "SurfaceWater", GROUND_FIRE_RADIUS, -1.0)
    if not ok then
        LogError("putting out burning ground", err)
        return
    end
    counters.groundFires = counters.groundFires + 1
    local saved = Saved()
    if saved and PuddleNear(saved.puddles, x, y, z, 1.5) == nil then
        local cap = math.max(0, math.floor(tonumber(Setting(SETTINGS.PuddleAmount, 40)) or 40))
        if cap > 0 and #saved.puddles >= cap then
            DryFurthest(saved, players)
        end
        saved.puddles[#saved.puddles + 1] = { x, y, z, GROUND_FIRE_RADIUS, players[1].region }
    end
end

local function UpdatePuddles(now, current, players, region)
    if not On(SETTINGS.Puddles) then
        return
    end
    local saved = Saved()
    if saved == nil then
        return
    end
    local cap = math.max(0, math.floor(tonumber(Setting(SETTINGS.PuddleAmount, 40)) or 40))
    local form = FORMATION[current.weather]

    -- A lowered limit takes effect at once: the furthest puddles dry first.
    while #saved.puddles > cap do
        DryFurthest(saved, players)
    end

    if form ~= nil then
        if cap <= 0 or now - lastPuddleAt < form.every * 1000 then
            return
        end
        lastPuddleAt = now + math.floor(form.every * 1000 * (math.random() * 0.6 - 0.3))
        local outside = {}
        for _, c in ipairs(creatures) do
            if c.outside then
                outside[#outside + 1] = c
            end
        end
        if #outside == 0 then
            return
        end
        local c = outside[math.random(1, #outside)]
        for _ = 1, 4 do
            local angle = math.random() * 2 * math.pi
            local distance = 2 + math.random() * 12
            local x, z = c.x + math.cos(angle) * distance, c.z + math.sin(angle) * distance
            local y = c.y
            if Shelter.Classify(region, x, y + 0.5, z) == "outside"
                and PuddleNear(saved.puddles, x, y, z, PUDDLE_SPACING) == nil then
                if #saved.puddles >= cap then
                    DryFurthest(saved, players)
                end
                local radius = form.r[1] + math.random() * (form.r[2] - form.r[1])
                local ok, err = pcall(Osi.CreateSurfaceAtPosition, x, y, z, "SurfaceWater", radius, -1.0)
                if ok then
                    saved.puddles[#saved.puddles + 1] = { x, y, z, radius, region }
                    counters.puddles = counters.puddles + 1
                else
                    LogError("making a puddle", err)
                end
                return
            end
        end
    elseif Catalog.DRYING_WEATHERS[current.weather] and Catalog.DRYING_PERIODS[current.period] then
        -- Dry, warm daytime: the oldest puddle here dries up.
        if now - lastDryAt < DRY_EVERY_MS then
            return
        end
        for index, p in ipairs(saved.puddles) do
            if p[5] == region then
                lastDryAt = now
                DryPuddle(saved, index)
                return
            end
        end
    end
    -- Mist, fog and night: puddles stay as they are.
end

---------------------------------------------------------------------------
-- Lightning strikes
---------------------------------------------------------------------------

local function IsTrader(guid)
    return try(function()
        local template = Ext.Entity.Get(guid).ServerCharacter.Template
        local treasures = template.TradeTreasures
        return treasures ~= nil and #treasures > 0
    end) == true
end

local function Strikeable(guid, party, allowCombat)
    if Yes(Osi.IsSpeakerReserved, guid) then
        return false -- in a dialogue or cutscene
    end
    if not allowCombat and Yes(Osi.IsInCombat, guid) then
        return false
    end
    if party[guid] then
        return true
    end
    -- Protected: story-important (immortal) characters, children, traders.
    if Yes(Osi.IsImmortal, guid) or Yes(Osi.IsTagged, guid, KID_TAG) or IsTrader(guid) then
        return false
    end
    return true
end

local function Strike(target, dice)
    local status = Catalog.STRIKE_STATUS[dice] or Catalog.STRIKE_STATUS["2d6"]
    pcall(Osi.PlayEffect, target.guid, CALL_LIGHTNING_FX)
    local ok, err = pcall(Osi.ApplyStatus, target.guid, status, 6, 1, target.guid)
    if not ok then
        LogError("a lightning strike", err)
        return
    end
    counters.strikes = counters.strikes + 1

    -- A bolt into a puddle electrifies it for a moment.
    local saved = Saved()
    local puddle = saved and PuddleNear(saved.puddles, target.x, target.y, target.z, 3.0)
    if puddle then
        pcall(Osi.CreateSurfaceAtPosition, puddle[1], puddle[2], puddle[3], "SurfaceWaterElectrified", puddle[4], 1.0)
        Ext.Timer.WaitFor(7000, function()
            pcall(Osi.CreateSurfaceAtPosition, puddle[1], puddle[2], puddle[3], "SurfaceWater", puddle[4], -1.0)
        end)
    end

    local payload = try(Ext.Json.Stringify, { x = target.x, y = target.y, z = target.z })
    if payload then
        pcall(Ext.Net.BroadcastMessage, NET.Strike, payload)
    end
    Log("Lightning struck " .. Name(target.guid) .. " (" .. dice .. " lightning).")
end

local function MaybeStrike(players)
    local minutes = math.max(1, tonumber(Setting(SETTINGS.StrikeMinutes, 3)) or 3)
    if math.random() > (TICK_MS / 1000) / (minutes * 60) then
        return
    end
    local allowCombat = Setting(SETTINGS.StrikeCombat, false) == true
    if not allowCombat then
        for _, p in ipairs(players) do
            if Yes(Osi.IsInCombat, p.guid) then
                return
            end
        end
    end
    local onlyParty = Setting(SETTINGS.StrikeTargets, Catalog.STRIKE_TARGET_CHOICES[1]) == "Only my party"
    local party = PartySet(players)
    local candidates = {}
    for _, c in ipairs(creatures) do
        if c.outside and (not onlyParty or party[c.guid]) and Strikeable(c.guid, party, allowCombat) then
            candidates[#candidates + 1] = c
        end
    end
    if #candidates == 0 then
        return
    end
    local dice = tostring(Setting(SETTINGS.StrikeDamage, "2d6"))
    Strike(candidates[math.random(1, #candidates)], dice)
end

---------------------------------------------------------------------------
-- "Where am I?"
---------------------------------------------------------------------------

local function WhereAmI()
    local host = try(Osi.GetHostCharacter)
    if not host then
        return
    end
    local x, y, z = Position(host)
    if not x then
        return
    end
    local region = try(Osi.GetRegion, host)
    local verdict, zone = Shelter.Classify(region, x, y, z)
    local wording = verdict == "outside" and "OUTSIDE - rain reaches you here"
        or verdict == "inside" and "INSIDE - sheltered from the rain"
        or "in a scene the weather leaves alone"
    local zones = Shelter.Explain(region, x, y, z)
    local text = string.format("Act 1 Weather System\n\nYou are %s.\n\nPosition: %.1f, %.1f, %.1f\nRegion: %s\nDeciding zone: %s\nZones here: %d",
        wording, x, y, z, tostring(region), tostring(zone or "none (open ground)"), #zones)
    Log(string.format("Where am I: %s at %.2f, %.2f, %.2f in %s (deciding: %s). Zones: %s.", verdict, x, y, z,
        tostring(region), tostring(zone or "none"), #zones > 0 and table.concat(zones, "; ") or "none"))
    pcall(Osi.OpenMessageBox, host, text)
end

Clock.OnButton(Catalog.WHERE_AM_I_BUTTON, WhereAmI)

---------------------------------------------------------------------------
-- Tick
---------------------------------------------------------------------------

local function Summary(now, current)
    if now - lastSummaryAt < SUMMARY_EVERY_MS then
        return
    end
    lastSummaryAt = now
    local saved = Saved()
    local outside = 0
    for _, c in ipairs(creatures) do
        if c.outside then
            outside = outside + 1
        end
    end
    local busy = counters.wet + counters.torches + counters.fires + counters.groundFires + counters.puddles + counters.dried + counters.strikes
    if busy == 0 and (saved == nil or #saved.puddles == 0) then
        return
    end
    Log(string.format("Rain effects (%s, %s): %d/%d creatures outside; last minute: wet x%d, torches out %d, fires out %d, burning ground out %d, puddles +%d/-%d, strikes %d; puddles now %d.",
        current.period, current.weather, outside, #creatures, counters.wet, counters.torches, counters.fires, counters.groundFires,
        counters.puddles, counters.dried, counters.strikes, saved and #saved.puddles or 0))
    counters = { wet = 0, torches = 0, fires = 0, groundFires = 0, puddles = 0, dried = 0, strikes = 0 }
end

local function Tick()
    local current = Clock.Current()
    if current == nil or not current.enabled then
        return
    end
    local players = Players()
    if #players == 0 then
        return
    end
    local region = players[1].region
    if not Shelter.REGIONS[region] then
        return
    end

    tickCount = tickCount + 1
    local now = Ext.Utils.MonotonicTime()
    if tickCount % SCAN_EVERY_TICKS == 1 or #creatures == 0 then
        ScanCreatures(players, region)
    end
    ScanItemsStep()

    local weather = current.weather
    local pouring = weather == "heavy_rain" or weather == "storm"
    if pouring and On(SETTINGS.RainWet) and tickCount % WET_EVERY_TICKS == 0 then
        ApplyWet()
    end
    if (weather == "rain" or pouring) and On(SETTINGS.TorchesOut) then
        DouseHeldTorches()
    end
    if pouring and On(SETTINGS.FiresOut) and tickCount % FIRE_EVERY_TICKS == 0 then
        DouseFires(players, region)
        DouseGroundFires(players, region)
    end
    if itemQueue == nil and now - itemScanAt >= ITEM_RESCAN_MS then
        StartItemScan()
    end
    UpdatePuddles(now, current, players, region)
    if weather == "storm" and On(SETTINGS.Strikes) then
        MaybeStrike(players)
    end
    Summary(now, current)
end

local function StartTicker()
    tickGeneration = tickGeneration + 1
    local mine = tickGeneration
    local function step()
        if mine ~= tickGeneration then
            return
        end
        if ready then
            local ok, err = pcall(Tick)
            if not ok then
                LogError("a tick", err)
            end
        end
        Ext.Timer.WaitFor(TICK_MS, step)
    end
    Ext.Timer.WaitFor(TICK_MS, step)
end

Ext.Osiris.RegisterListener("ShortRested", 1, "after", function(_)
    if ready then
        pcall(RelightFires, "short rest")
    end
end)

Ext.Osiris.RegisterListener("LongRestFinished", 0, "after", function()
    if ready then
        pcall(RelightFires, "long rest")
    end
end)

Ext.Events.SessionLoading:Subscribe(function()
    ready = false
    tickGeneration = tickGeneration + 1
    creatures, fires, fireCount, itemQueue, items = {}, {}, 0, nil, {}
    surfaceProbeDone, lastFireCountLogged = false, -1
end)

Ext.Events.SessionLoaded:Subscribe(function()
    Ext.Timer.WaitFor(3000, function()
        ready = true
        Log("Rain effects ready: " .. Shelter.ZoneCount .. " indoor/outdoor zones mapped.")
        StartItemScan()
        StartTicker()
    end)
end)

M.WhereAmI = WhereAmI
M.Relight = RelightFires

return M
