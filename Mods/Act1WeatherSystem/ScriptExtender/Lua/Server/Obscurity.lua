-- Night darkness that hides people (gameplay, server side).
--
-- Obscured / Heavily Obscured come from two fields on each area's lighting:
-- Sun.ShadowObscurity (in shade) and Sun.SunlightObscurity (in open light),
-- 0 clear, 1 lightly obscured, 2 heavily obscured. Act 1 Night Mode raised
-- them by replacing the resources; this mod only swaps looks on the client,
-- which the game's sight rules never see. So at night these two fields are set
-- on the areas' own resources here, and put back to the game's values by day.
-- Only these two fields are touched; they change nothing you see. Light
-- sources (torches, Light, Daylight) clear obscurity around them as usual.

local Catalog = Ext.Require("Shared/Catalog.lua")
local Data = Ext.Require("Data/Obscurity.lua")
local Clock = Ext.Require("Server/Clock.lua")
local Log = Ext.Require("Shared/FileLog.lua").Get("server")

local M = {}

local NIGHT_PERIODS = { night = true, deep = true, deepest = true }
local POLL_MS = 3000
local REAPPLY_MS = 30000

local ready = false
local generation = 0
local applied = nil      -- "night" / "game" last written
local lastWrite = 0

local function write(base, shadow, sunlight)
    local ok = pcall(function()
        local sun = Ext.Resource.Get(base, "Lighting").Lighting.Sun
        sun.ShadowObscurity = shadow
        sun.SunlightObscurity = sunlight
    end)
    return ok
end

local function Apply(mode)
    local count = 0
    for base, area in pairs(Data.Areas) do
        local values = area.game
        if mode == "night" then
            values = area.night or { Data.Night.shadow, Data.Night.sunlight }
        end
        if write(base, values[1], values[2]) then
            count = count + 1
        end
    end
    return count
end

local function Wanted()
    local current = Clock.Current()
    if current == nil then
        return nil
    end
    local on = Clock.Setting(Catalog.SETTINGS.NightObscurity, true) ~= false
    if current.enabled and on and NIGHT_PERIODS[current.period]
        and not Catalog.EXCLUDED_REGIONS[tostring(current.region)] then
        return "night"
    end
    return "game"
end

local function Step()
    local wanted = Wanted()
    if wanted == nil then
        return
    end
    local now = Ext.Utils.MonotonicTime()
    if wanted ~= applied or now - lastWrite >= REAPPLY_MS then
        local count = Apply(wanted)
        lastWrite = now
        if wanted ~= applied then
            Log(wanted == "night"
                and ("Night darkness on: shade heavily obscures, open ground lightly obscures (" .. count .. " areas).")
                or ("Night darkness off: the game's own obscurity (" .. count .. " areas)."))
        end
        applied = wanted
    end
end

local function Start()
    generation = generation + 1
    local mine = generation
    local function tick()
        if mine ~= generation then
            return
        end
        if ready then
            pcall(Step)
        end
        Ext.Timer.WaitFor(POLL_MS, tick)
    end
    Ext.Timer.WaitFor(POLL_MS, tick)
end

Ext.Events.SessionLoading:Subscribe(function()
    ready = false
    generation = generation + 1
end)

Ext.Events.SessionLoaded:Subscribe(function()
    ready = true
    -- Edited resources outlive a save load; always write the right values again.
    applied = nil
    Start()
end)

M.Apply = Apply

return M
