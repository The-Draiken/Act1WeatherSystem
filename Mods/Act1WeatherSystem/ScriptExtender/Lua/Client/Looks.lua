-- Builds the look the engine shows from the server's time of day and weather.
--
-- A look says, for every resource an Act 1 zone can show, which fields its
-- twin gets (Client/Engine/Buffers.lua writes them). For each area it stacks:
--   1. Act 1 Night Mode's values, when the period starts from night,
--   2. the period's own entries (outdoor or indoor variant, Data/Periods.lua),
--   3. the weather's entries and rain effect (outdoors only, Data/Weathers.lua).
-- Relative entries (mul/add) apply to the value so far, or the area's own.
--
-- Colour temperature is folded into colour on the way: the renderer only sees
-- Kelvin through a vector computed when a resource loads, so a light that asks
-- for UseTemperature gets its Color tinted instead and UseTemperature off.

local Periods = Ext.Require("Data/Periods.lua")
local Weathers = Ext.Require("Data/Weathers.lua")
local Areas = Ext.Require("Data/Areas.lua")
local NightLighting = Ext.Require("Data/NightLighting.lua")
local NightAtmospheres = Ext.Require("Data/NightAtmospheres.lua")
local Writer = Ext.Require("Client/Engine/Writer.lua")

local M = {}

-- Names in our data that differ from the Script Extender's.
local ALIASES = { VolumetricCloudsSettings = "VolumetricCloudSettings" }

local LIGHT_COLOR = { Sun = "SunColor", SkyLight = "Color", Moon = "Color" }

local pathCache = {}

local function parsePath(text)
    local path = pathCache[text]
    if path == nil then
        path = {}
        for part in string.gmatch(text, "[^%.]+") do
            local number = tonumber(part)
            if number ~= nil then
                path[#path + 1] = math.tointeger(number) or number
            else
                path[#path + 1] = ALIASES[part] or part
            end
        end
        pathCache[text] = path
    end
    return path
end

local function keyOf(path)
    return table.concat(path, ".")
end

local function copyValue(value)
    if type(value) ~= "table" then
        return value
    end
    local out = {}
    for key, nested in pairs(value) do
        out[key] = copyValue(nested)
    end
    return out
end

-- Engine arrays come back as userdata; turn them into plain tables.
local function plain(value)
    if type(value) ~= "userdata" then
        return value
    end
    local out = {}
    local ok, count = pcall(function()
        return #value
    end)
    for index = 1, (ok and count or 0) do
        local got, item = pcall(function()
            return value[index]
        end)
        out[index] = got and item or nil
    end
    return out
end

-- Approximate blackbody colour (Tanner Helland), normalised to a peak of 1.
function M.KelvinColor(kelvin)
    local t = (tonumber(kelvin) or 6500) / 100
    local r, g, b
    if t <= 66 then
        r = 255
        g = 99.4708025861 * math.log(t) - 161.1195681661
        b = t <= 19 and 0 or (138.5177312231 * math.log(t - 10) - 305.0447927307)
    else
        r = 329.698727446 * ((t - 60) ^ -0.1332047592)
        g = 288.1221695283 * ((t - 60) ^ -0.0755148492)
        b = 255
    end
    local color = {}
    local peak = 0
    for index, channel in ipairs({ r, g, b }) do
        channel = math.max(0, math.min(255, channel)) / 255
        color[index] = channel
        peak = math.max(peak, channel)
    end
    if peak > 0 then
        for index = 1, 3 do
            color[index] = color[index] / peak
        end
    end
    return color
end

---------------------------------------------------------------------------
-- Composing one area's entries
---------------------------------------------------------------------------

local function newComposer(baseRoot)
    local c = { entries = {}, at = {}, values = {} }

    function c.set(path, value)
        local key = keyOf(path)
        local index = c.at[key]
        if index == nil then
            c.entries[#c.entries + 1] = { path = path, value = value }
            c.at[key] = #c.entries
        else
            c.entries[index].value = value
        end
        c.values[key] = value
    end

    function c.get(path)
        local value = c.values[keyOf(path)]
        if value ~= nil then
            return value
        end
        if baseRoot ~= nil then
            return plain(Writer.Read(baseRoot, path))
        end
        return nil
    end

    function c.written(text)
        return c.values[keyOf(parsePath(text))]
    end

    function c.apply(entry)
        local path = parsePath(entry[1])
        if entry[2] ~= nil then
            c.set(path, copyValue(entry[2]))
            return
        end
        local current = c.get(path)
        if type(current) ~= "number" then
            return
        end
        local value = current
        if entry.mul ~= nil then
            value = value * entry.mul
        end
        if entry.add ~= nil then
            value = value + entry.add
        end
        c.set(path, value)
    end

    function c.custom(entry)
        c.entries[#c.entries + 1] = entry
    end

    return c
end

local function lookup(data, text)
    local node = data
    for part in string.gmatch(text, "[^%.]+") do
        if type(node) ~= "table" then
            return nil
        end
        local number = tonumber(part)
        node = node[number ~= nil and (math.tointeger(number) or number) or part]
    end
    return node
end

-- Night Mode's values for this area, or the Main Forest's.
local function nightSource(kind, base)
    local set = kind == "Lighting" and NightLighting.Resources or NightAtmospheres.Resources
    local resource = set[base] or set[Periods.NightFallback[kind]]
    return resource and resource[kind] or nil
end

local function applyNight(c, kind, base)
    local data = nightSource(kind, base)
    if data == nil then
        return
    end
    for _, group in ipairs(Periods.NightFields[kind]) do
        local prefix, fields = group[1], group[2]
        local holder = prefix == "" and data or lookup(data, prefix)
        if type(holder) == "table" then
            for _, field in ipairs(fields) do
                local value = holder[field]
                if value ~= nil then
                    c.set(parsePath(prefix == "" and field or (prefix .. "." .. field)), copyValue(value))
                end
            end
        end
    end
end

local function foldTemperature(c)
    for group, colorField in pairs(LIGHT_COLOR) do
        local useText = group .. ".UseTemperature"
        local colorText = group .. "." .. colorField
        local use = c.written(useText)
        if use == true then
            local kelvin = c.get(parsePath(group .. ".Kelvin"))
            local color = c.get(parsePath(colorText))
            if type(kelvin) == "number" and type(color) == "table" then
                local tint = M.KelvinColor(kelvin)
                local folded = {}
                for index = 1, 3 do
                    folded[index] = (tonumber(color[index]) or 0) * tint[index]
                end
                c.set(parsePath(colorText), folded)
            end
            c.set(parsePath(useText), false)
        elseif use == nil and c.written(colorText) ~= nil then
            -- We set this light's colour outright; the area's own temperature
            -- tint must not be stacked on top of it.
            c.set(parsePath(useText), false)
        end
    end
end

-- Rain goes into the first EnvironmentEffect slot the area leaves empty.
-- Slots the area uses are never renamed: those are live effects.
local function addEffect(c, baseRoot, handle)
    local effects = baseRoot and plain(Writer.Read(baseRoot, { "EnvironmentEffect" })) or nil
    if type(effects) ~= "table" then
        return
    end
    local slot = nil
    for index = 1, 4 do
        if tostring(effects[index] or "") == "" then
            slot = index
            break
        end
    end
    if slot == nil then
        return
    end
    c.custom({
        path = { "EnvironmentEffect" },
        label = "EnvironmentEffect." .. slot,
        apply = function(root)
            root.EnvironmentEffectEnabled[slot] = false
            root.EnvironmentEffect[slot] = handle
            root.EnvironmentEffectEnabled[slot] = true
            root.EnvironmentEffectGlobalEnabled = true
        end,
    })
end

function M.Class(kind, base)
    return Areas[kind] and Areas[kind][base] or "skip"
end

local function compose(periodId, weatherId, kind, base, options)
    local class = M.Class(kind, base)
    if class == "skip" then
        return nil
    end
    local period = Periods.Periods[periodId] or Periods.Periods.day
    local weather = Weathers.Weathers[weatherId] or Weathers.Weathers.clear
    local own = (period[class] or {})[kind] or {}
    local outdoors = class == "exterior"
    local night = outdoors and period.night == true
    local weatherEntries = outdoors and weather[kind] or {}
    local effect = outdoors and kind == "Atmosphere" and weather.vfx or nil

    local extra = outdoors and period.daytime and options and options.lighterShadows
    if not night and #own == 0 and #weatherEntries == 0 and effect == nil and not extra then
        return nil
    end

    local baseRoot = Writer.Data(base, kind)
    local c = newComposer(baseRoot)
    if night then
        applyNight(c, kind, base)
    end
    for _, entry in ipairs(own) do
        c.apply(entry)
    end
    if outdoors and period.daytime and options and options.lighterShadows then
        for _, entry in ipairs(Periods.LighterShadows[kind] or {}) do
            c.apply(entry)
        end
    end
    if outdoors and periodId == "evening" and options and options.dimEveningMoon then
        for _, entry in ipairs(Periods.DimEveningMoon[kind] or {}) do
            c.apply(entry)
        end
    end
    for _, entry in ipairs(weatherEntries) do
        c.apply(entry)
    end
    if effect ~= nil then
        addEffect(c, baseRoot, effect)
    end
    if kind == "Lighting" then
        foldTemperature(c)
    end
    return c.entries
end

---------------------------------------------------------------------------
-- Reset paths: every field any look can write, so a twin is put back to its
-- base before each new look. Built from all definitions at once, so a twin
-- left over from an earlier session is still fully reset.
---------------------------------------------------------------------------

local resetPaths = nil

local function buildResetPaths()
    local seen = { Lighting = {}, Atmosphere = {} }
    local lists = { Lighting = {}, Atmosphere = {} }
    local function add(kind, text)
        local path = parsePath(text)
        local key = keyOf(path)
        if not seen[kind][key] then
            seen[kind][key] = true
            lists[kind][#lists[kind] + 1] = path
        end
    end

    for _, period in pairs(Periods.Periods) do
        for _, variant in ipairs({ period.exterior or {}, period.interior or {} }) do
            for kind in pairs(lists) do
                for _, entry in ipairs(variant[kind] or {}) do
                    add(kind, entry[1])
                end
            end
        end
    end
    for _, weather in pairs(Weathers.Weathers) do
        for kind in pairs(lists) do
            for _, entry in ipairs(weather[kind] or {}) do
                add(kind, entry[1])
            end
        end
    end
    for kind, groups in pairs(Periods.NightFields) do
        for _, group in ipairs(groups) do
            for _, field in ipairs(group[2]) do
                add(kind, group[1] == "" and field or (group[1] .. "." .. field))
            end
        end
    end
    for group, colorField in pairs(LIGHT_COLOR) do
        add("Lighting", group .. "." .. colorField)
        add("Lighting", group .. ".UseTemperature")
        add("Lighting", group .. ".ColorAdjustedForIntensity")
    end
    add("Atmosphere", "EnvironmentEffect")
    add("Atmosphere", "EnvironmentEffectEnabled")
    add("Atmosphere", "EnvironmentEffectGlobalEnabled")
    return lists
end

function M.ResetPaths(kind)
    resetPaths = resetPaths or buildResetPaths()
    return resetPaths[kind]
end

-- The look object for Client/Engine/Buffers.lua.
function M.Build(periodId, weatherId, options)
    periodId = Periods.Periods[periodId] and periodId or "day"
    weatherId = Weathers.Weathers[weatherId] and weatherId or "clear"
    local cache = { Lighting = {}, Atmosphere = {} }
    return {
        signature = periodId .. "|" .. weatherId .. ((options and options.lighterShadows) and "|light-shade" or "")
            .. ((options and options.dimEveningMoon and periodId == "evening") and "|dim-moon" or ""),
        keepGameLight = (Periods.Periods[periodId] or {}).keepGameLight == true,
        period = periodId,
        weather = weatherId,
        EntriesFor = function(kind, base)
            local cached = cache[kind][base]
            if cached == nil then
                cached = compose(periodId, weatherId, kind, base, options) or false
                cache[kind][base] = cached
            end
            return cached or nil
        end,
        ResetPaths = M.ResetPaths,
    }
end

M.ParsePath = parsePath

return M
