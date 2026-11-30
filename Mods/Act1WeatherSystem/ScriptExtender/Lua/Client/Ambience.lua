-- Weather sounds, thunder and lightning (client only).
--
-- Ported from Skies of Faerun / World Atmosphere Controller by Rabbet
-- (Storm.lua). The sound events are the ones Skies verified against the
-- game's sound banks; thunder borrows the lightning spell impacts. A lightning
-- strike is not a spawned effect: the live lighting spikes for a few frames
-- (spike, drop, second spike, back), which reads as a flash in the sky.
--
-- Only sound beds that have a stop event are used, so nothing can be left
-- playing: rain has a loop with a stop, wind is built from one-shot gusts.

local Writer = Ext.Require("Client/Engine/Writer.lua")
local Buffers = Ext.Require("Client/Engine/Buffers.lua")
local Zones = Ext.Require("Client/Engine/Zones.lua")
local Looks = Ext.Require("Client/Looks.lua")
local Log = Ext.Require("Shared/FileLog.lua").Get("client")

local M = {}

local THUNDER_NEAR = {
    "Spell_Impact_Damage_Lightning_CallLightning_L1to3",
    "Spell_Impact_Damage_Thunder_Shatter_L1to3",
    "Spell_Impact_Damage_Thunder_ThunderousSmite_L1to3",
}

local THUNDER_FAR = {
    "Spell_Impact_Damage_Thunder_ChromaticOrbThunder_L1to3",
    "Spell_Impact_Damage_Thunder_Shatter_L1to3",
    "VFX_Script_UnderDark_EarthQuake",
}

local BEDS = {
    rain = { loops = { "VFX_Environment_Rain" }, stops = { "VFX_Environment_Rain_Stop" } },
    wind_low = { gusts = { "Amb_PS_Wind_Low_A", "Amb_PS_Wind_Low_B", "Amb_PS_Wind_Low_C" }, every = 9.0 },
    wind_medium = { gusts = { "Amb_PS_Wind_Medium_A", "Amb_PS_Wind_Medium_B", "Amb_PS_Wind_Low_C" }, every = 6.0 },
    wind_high = { gusts = { "Amb_PS_Wind_High_A", "Amb_PS_Wind_Medium_A", "Amb_PS_Wind_Medium_B" }, every = 4.0 },
}

-- The flash: colour and how hard ambient and sun spike (Skies' "blue" mode).
local FLASH_COLOR = { 0.66, 0.80, 1.0 }
local FLASH_STEPS = {
    { at = 0, sky = 11.0, sun = 22000.0 },
    { at = 70, sky = 2.75, sun = 4400.0 },
    { at = 130, sky = 8.8, sun = 16500.0 },
    { at = 260, restore = true },
}
local STRIKE_EVERY_S = { 8, 26 }

local active = {}
local gustDue = {}
local gustGeneration = 0
local gustTicking = false
local strikeGeneration = 0
local striking = false
local flashing = false
local audioReported = false

local function audioAvailable()
    return type(Ext.Audio) == "table" and type(Ext.Audio.PostEvent) == "function"
end

local function post(eventName)
    if not audioAvailable() or eventName == nil then
        return false
    end
    -- Sound object 0 is the listener, so the sound is not placed in the world.
    local ok, result = pcall(Ext.Audio.PostEvent, 0, eventName, 0)
    return ok and result ~= false
end

local function pick(list)
    return list[math.random(1, #list)]
end

---------------------------------------------------------------------------
-- Sound beds
---------------------------------------------------------------------------

local function scheduleGusts()
    if gustTicking then
        return
    end
    gustTicking = true
    gustGeneration = gustGeneration + 1
    local mine = gustGeneration

    local function tick()
        if mine ~= gustGeneration then
            return
        end
        local any = false
        for kind in pairs(active) do
            local bed = BEDS[kind]
            if bed and bed.gusts then
                any = true
                local due = (gustDue[kind] or 0) - 1.0
                if due <= 0 then
                    post(pick(bed.gusts))
                    due = bed.every * (0.6 + math.random() * 0.8)
                end
                gustDue[kind] = due
            end
        end
        if not any then
            gustTicking = false
            return
        end
        Ext.Timer.WaitFor(1000, tick)
    end
    Ext.Timer.WaitFor(1000, tick)
end

local function setBeds(kinds)
    local wanted = {}
    for _, kind in ipairs(kinds or {}) do
        if BEDS[kind] then
            wanted[kind] = true
        end
    end

    for kind in pairs(active) do
        if not wanted[kind] then
            for _, name in ipairs(BEDS[kind].stops or {}) do
                post(name)
            end
            active[kind] = nil
            gustDue[kind] = nil
        end
    end

    for kind in pairs(wanted) do
        if not active[kind] then
            local bed = BEDS[kind]
            local started = true
            for _, name in ipairs(bed.loops or {}) do
                if not post(name) then
                    started = false
                end
            end
            if started or bed.gusts then
                active[kind] = true
                gustDue[kind] = 1.0
            end
        end
    end

    if next(active) ~= nil then
        scheduleGusts()
    end
end

---------------------------------------------------------------------------
-- Lightning
---------------------------------------------------------------------------

local function plainVector(value)
    if type(value) == "table" then
        return { value[1], value[2], value[3] }
    end
    if type(value) == "userdata" then
        local ok, copy = pcall(function()
            return { value[1], value[2], value[3] }
        end)
        return ok and copy or nil
    end
    return nil
end

local function writeLight(root, sky, sun, sunColor, skyColor)
    Writer.Write(root, { "SkyLight", "Intensity" }, sky)
    Writer.Write(root, { "Sun", "SunIntensity" }, sun)
    if sunColor ~= nil then
        Writer.Write(root, { "Sun", "SunColor" }, sunColor)
    end
    if skyColor ~= nil then
        Writer.Write(root, { "SkyLight", "Color" }, skyColor)
    end
    Writer.RefreshDerived(root, { Sun = true, SkyLight = true })
end

local function strike(power, thunderDelayMs, thunder)
    if flashing or not Zones.Ready() then
        return
    end
    local targets = {}
    for _, item in ipairs(Buffers.ActiveTwins("Lighting")) do
        if Looks.Class("Lighting", item.base) == "exterior" then
            local root = Writer.Data(item.twin, "Lighting")
            if root ~= nil then
                local sky = Writer.Read(root, { "SkyLight", "Intensity" })
                local sun = Writer.Read(root, { "Sun", "SunIntensity" })
                if type(sky) == "number" and type(sun) == "number" then
                    targets[#targets + 1] = {
                        root = root, sky = sky, sun = sun,
                        sunColor = plainVector(Writer.Read(root, { "Sun", "SunColor" })),
                        skyColor = plainVector(Writer.Read(root, { "SkyLight", "Color" })),
                    }
                end
            end
        end
    end

    if #targets > 0 then
        flashing = true
        local mine = strikeGeneration
        for _, step in ipairs(FLASH_STEPS) do
            Ext.Timer.WaitFor(step.at, function()
                if mine ~= strikeGeneration and not step.restore then
                    return
                end
                for _, target in ipairs(targets) do
                    if step.restore then
                        writeLight(target.root, target.sky, target.sun, target.sunColor, target.skyColor)
                    else
                        writeLight(target.root, target.sky + step.sky * power * 120.0, target.sun + step.sun * power,
                            FLASH_COLOR, FLASH_COLOR)
                    end
                end
                if step.restore then
                    flashing = false
                    Zones.NudgeCamera()
                end
            end)
        end
    end

    if thunder and thunderDelayMs ~= nil then
        local distance = math.min(1.0, thunderDelayMs / 6000.0)
        Ext.Timer.WaitFor(thunderDelayMs, function()
            post(distance < 0.45 and pick(THUNDER_NEAR) or pick(THUNDER_FAR))
        end)
    end
end

local function startStrikes(getOptions)
    if striking then
        return
    end
    striking = true
    strikeGeneration = strikeGeneration + 1
    local mine = strikeGeneration

    local function schedule()
        if mine ~= strikeGeneration then
            return
        end
        local wait = STRIKE_EVERY_S[1] + math.random() * (STRIKE_EVERY_S[2] - STRIKE_EVERY_S[1])
        Ext.Timer.WaitFor(math.floor(wait * 1000), function()
            if mine ~= strikeGeneration then
                return
            end
            local options = getOptions()
            if options.lightning or options.thunder then
                local distance = math.random()
                local power = 1.0 - distance * 0.6
                local delay = math.floor(200 + distance * 5800)
                if options.lightning then
                    strike(power, delay, options.thunder)
                elseif options.thunder then
                    Ext.Timer.WaitFor(delay, function()
                        post(distance < 0.45 and pick(THUNDER_NEAR) or pick(THUNDER_FAR))
                    end)
                end
            end
            schedule()
        end)
    end
    schedule()
end

local function stopStrikes()
    striking = false
    strikeGeneration = strikeGeneration + 1
end

---------------------------------------------------------------------------
-- Public
---------------------------------------------------------------------------

-- weather: a Data/Weathers.lua entry (or nil for none).
-- options: { sounds, lightning, thunder, indoors } read fresh each call.
-- Safe to call often; only changes are acted on.
function M.Update(weather, getOptions)
    local options = getOptions()
    if not audioReported then
        audioReported = true
        Log(audioAvailable() and "Weather sounds available." or "Weather sounds unavailable: Ext.Audio is missing.")
    end

    local beds = {}
    if weather ~= nil and options.sounds and not options.indoors then
        beds = weather.ambience or {}
    end
    setBeds(beds)

    local storm = weather ~= nil and weather.lightning == true and not options.indoors
        and (options.lightning or options.thunder)
    if storm then
        startStrikes(getOptions)
    else
        stopStrikes()
    end
end

function M.Stop()
    setBeds({})
    gustGeneration = gustGeneration + 1
    gustTicking = false
    stopStrikes()
    flashing = false
end

-- Strike once now (for testing from the console).
function M.Strike()
    strike(1.0, 800, true)
end

-- A real strike the server just landed near the party: full flash and
-- thunder almost at once, whatever the weather loop is doing.
function M.StrikeNear(getOptions)
    local options = getOptions()
    if options.indoors then
        return
    end
    if options.lightning and not flashing then
        strike(1.0, 150, options.thunder)
    elseif options.thunder then
        Ext.Timer.WaitFor(150, function()
            post(pick(THUNDER_NEAR))
        end)
    end
end

return M
