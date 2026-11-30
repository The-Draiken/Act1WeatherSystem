-- Reads and writes fields on lighting/atmosphere resources.
--
-- Rules learned the hard way (documented by Skies of Faerun / World Atmosphere
-- Controller, whose engine this follows):
--
--  * The editable fields live on a sub-object named after the bank:
--    Ext.Resource.Get(id, "Lighting").Lighting / Ext.Resource.Get(id, "Atmosphere").Atmosphere
--  * glm vectors (colours, fvec2/3/4) are VALUES: reading one returns a Lua copy,
--    so editing an element of it does nothing. The whole vector must be assigned.
--  * Fixed arrays such as EnvironmentEffect are live proxies and are written per
--    index.
--  * The renderer reads Sun/SkyLight/Moon ColorAdjustedForIntensity, which the
--    engine derives as (Color ^ 2.2) * Intensity when it loads a resource. Writing
--    Color or Intensity at runtime does nothing until that vector is recomputed.

local M = {}

-- Light groups whose renderer vector is derived from Color and Intensity.
M.DERIVED = {
    { group = "Sun", color = "SunColor", intensity = "SunIntensity" },
    { group = "SkyLight", color = "Color", intensity = "Intensity" },
    { group = "Moon", color = "Color", intensity = "Intensity" },
}

local function try(fn)
    local ok, value = pcall(fn)
    if ok then
        return value
    end
    return nil
end

function M.Data(resourceId, bank)
    local resource = try(function()
        return Ext.Resource.Get(resourceId, bank)
    end)
    if resource == nil then
        return nil
    end
    return try(function()
        return resource[bank]
    end)
end

-- Walks every segment of path except the last; returns holder, lastKey.
local function holderOf(root, path)
    local holder = root
    for index = 1, #path - 1 do
        local key = path[index]
        holder = try(function()
            return holder[key]
        end)
        if holder == nil then
            return nil, nil
        end
    end
    return holder, path[#path]
end

function M.Read(root, path)
    local holder, key = holderOf(root, path)
    if holder == nil then
        return nil
    end
    return try(function()
        return holder[key]
    end)
end

local function sameNumber(a, b)
    return type(a) == "number" and type(b) == "number"
        and math.abs(a - b) <= math.max(0.00001, math.abs(b) * 0.000001)
end

-- Assigns a by-value vector and reads it back, because a pcall that succeeds
-- is not proof that the native value changed.
local function writeVector(holder, key, value)
    return pcall(function()
        local copy = {}
        for index = 1, #value do
            copy[index] = value[index]
        end
        holder[key] = copy
        local actual = holder[key]
        for index = 1, #copy do
            if type(copy[index]) == "number" then
                assert(sameNumber(actual[index], copy[index]), "vector read-back mismatch")
            end
        end
    end)
end

-- Writes value at path. Tables are written as whole vectors when the engine
-- hands back a copy, or per index when it hands back a live array proxy.
function M.Write(root, path, value)
    local holder, key = holderOf(root, path)
    if holder == nil then
        return false
    end

    if type(value) ~= "table" then
        return pcall(function()
            holder[key] = value
        end)
    end

    local current = try(function()
        return holder[key]
    end)

    if type(current) == "userdata" then
        local ok = true
        for index = 1, #value do
            local written = pcall(function()
                current[index] = value[index]
            end)
            ok = ok and written
        end
        return ok
    end

    return writeVector(holder, key, value)
end

-- Copies every path in the list from one resource to another, so a twin starts
-- from exactly what its base resource shows.
function M.CopyPaths(source, target, paths)
    local copied, failed = 0, 0
    for _, path in ipairs(paths) do
        local value = M.Read(source, path)
        if value ~= nil then
            if type(value) == "userdata" then
                -- Live array proxy (e.g. EnvironmentEffect): copy element-wise.
                local plain = {}
                local count = try(function()
                    return #value
                end) or 0
                for index = 1, count do
                    plain[index] = try(function()
                        return value[index]
                    end)
                end
                value = plain
            end
            if M.Write(target, path, value) then
                copied = copied + 1
            else
                failed = failed + 1
            end
        end
    end
    return copied, failed
end

local function readLight(holder, spec)
    local color = try(function()
        local value = holder[spec.color]
        return { value[1], value[2], value[3] }
    end)
    local intensity = try(function()
        return holder[spec.intensity]
    end)
    local derived = try(function()
        local value = holder.ColorAdjustedForIntensity
        return { value[1], value[2], value[3] }
    end)
    return color, intensity, derived
end

-- The light of each group before a look is written (colour, intensity and the
-- game's own renderer vector), for RefreshDerived's relative mode.
function M.CaptureLight(root, groups)
    local out = {}
    for _, spec in ipairs(M.DERIVED) do
        if groups == nil or groups[spec.group] then
            local holder = try(function()
                return root[spec.group]
            end)
            if holder ~= nil then
                local color, intensity, derived = readLight(holder, spec)
                if color and type(intensity) == "number" and derived then
                    out[spec.group] = { color = color, intensity = intensity, derived = derived }
                end
            end
        end
    end
    return out
end

local function formula(channel, intensity)
    if type(channel) ~= "number" or channel < 0 then
        channel = 0
    end
    return (channel ^ 2.2) * intensity
end

-- Recomputes the renderer vector for the light groups in `groups` (a set).
-- With `before` (from CaptureLight), the game's own vector is kept and only
-- scaled by how much the look changed colour and intensity. The game does not
-- always derive it from the simple formula (Act 1's physical sky does not),
-- and recomputing it from scratch threw away most of the light in shade.
function M.RefreshDerived(root, groups, before)
    if before ~= nil then
        local refreshed = 0
        for _, spec in ipairs(M.DERIVED) do
            local old = before[spec.group]
            if (groups == nil or groups[spec.group]) and old ~= nil then
                local holder = try(function()
                    return root[spec.group]
                end)
                local color, intensity = nil, nil
                if holder ~= nil then
                    color, intensity = readLight(holder, spec)
                end
                if color and type(intensity) == "number" then
                    local adjusted = {}
                    for index = 1, 3 do
                        local was = formula(old.color[index], old.intensity)
                        local now = formula(color[index], intensity)
                        if was > 1e-6 then
                            adjusted[index] = old.derived[index] * now / was
                        else
                            adjusted[index] = now
                        end
                    end
                    if writeVector(holder, "ColorAdjustedForIntensity", adjusted) then
                        refreshed = refreshed + 1
                    end
                end
            end
        end
        -- Groups the game had no light for (the daytime moon is switched off)
        -- are worked out from their colour and intensity, like at night.
        local rest = nil
        for _, spec in ipairs(M.DERIVED) do
            if (groups == nil or groups[spec.group]) and before[spec.group] == nil then
                rest = rest or {}
                rest[spec.group] = true
            end
        end
        if rest ~= nil then
            refreshed = refreshed + M.RefreshDerivedFormula(root, rest)
        end
        return refreshed
    end
    return M.RefreshDerivedFormula(root, groups)
end

function M.RefreshDerivedFormula(root, groups)
    local refreshed = 0
    for _, spec in ipairs(M.DERIVED) do
        if groups == nil or groups[spec.group] then
            local holder = try(function()
                return root[spec.group]
            end)
            if holder ~= nil then
                local color = try(function()
                    local value = holder[spec.color]
                    return { value[1], value[2], value[3] }
                end)
                local intensity = try(function()
                    return holder[spec.intensity]
                end)
                if color ~= nil and type(intensity) == "number" then
                    local adjusted = {}
                    for index = 1, 3 do
                        local channel = color[index]
                        if type(channel) ~= "number" or channel < 0 then
                            channel = 0
                        end
                        adjusted[index] = (channel ^ 2.2) * intensity
                    end
                    if writeVector(holder, "ColorAdjustedForIntensity", adjusted) then
                        refreshed = refreshed + 1
                    end
                end
            end
        end
    end
    return refreshed
end

-- Applies a list of entries; returns written, failed and the failed paths.
-- An entry is { path = {...}, value = ... }, or { path, label, apply = fn }
-- for writes that need a particular order (see Client/Looks.lua addEffect).
function M.ApplyEntries(root, entries)
    local written, failed = 0, 0
    local failedPaths = {}
    for _, entry in ipairs(entries or {}) do
        local ok
        if entry.apply ~= nil then
            ok = pcall(entry.apply, root)
        else
            ok = M.Write(root, entry.path, entry.value)
        end
        if ok then
            written = written + 1
        else
            failed = failed + 1
            failedPaths[#failedPaths + 1] = entry.label or table.concat(entry.path, ".")
        end
    end
    return written, failed, failedPaths
end

return M
