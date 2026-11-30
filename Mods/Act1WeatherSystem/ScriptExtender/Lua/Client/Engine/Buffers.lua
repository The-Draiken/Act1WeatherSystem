-- Double-buffered look switching.
--
-- Vanilla resources are never edited. Every resource an Act 1 zone can show has
-- two generated copies (Data/TwinMap.lua). To show a look, the idle copy is
-- reset to the base resource's values, the look is written into it, and every
-- zone using that base is pointed at it. The next change uses the other copy, so
-- each switch is a real resource change the engine re-reads, without ever
-- passing through an unrelated look. "No look" points zones back at their
-- untouched base resource.
--
-- Because nothing vanilla is modified, a save reload (which resets the Lua
-- state but keeps edited resources in memory) can never strand an edit.

local TwinMap = Ext.Require("Data/TwinMap.lua")
local Writer = Ext.Require("Client/Engine/Writer.lua")
local Zones = Ext.Require("Client/Engine/Zones.lua")

local M = {}

local twinOwner = { Lighting = {}, Atmosphere = {} }
for kind, map in pairs(TwinMap) do
    for base, pair in pairs(map) do
        twinOwner[kind][pair[1]] = base
        twinOwner[kind][pair[2]] = base
    end
end

-- kind -> base -> { slot = 1|2|nil, prepared = { [1] = signature, [2] = signature } }
local buffers = { Lighting = {}, Atmosphere = {} }

-- The look being shown:
--   signature              string identifying the look
--   EntriesFor(kind, base) list of { path, value } or nil for "authored look"
--   ResetPaths(kind)       every path any look writes, reset from the base first
local look = nil

local function newStats()
    return {
        zones = { Lighting = 0, Atmosphere = 0 },
        bases = { Lighting = 0, Atmosphere = 0 },
        looked = { Lighting = 0, Atmosphere = 0 },
        prepared = 0, pointed = 0, restored = 0,
        written = 0, failed = 0, failedPaths = {}, failedSeen = {},
        noTwin = 0, noData = 0, pointFailed = 0,
    }
end

local function lightGroupsOf(entries)
    local groups = nil
    for _, entry in ipairs(entries) do
        local group = entry.path[1]
        if group == "Sun" or group == "SkyLight" or group == "Moon" then
            groups = groups or {}
            groups[group] = true
        end
    end
    return groups
end

-- Big outdoor areas the log line prefers to report on.
local NOTE_BASES = {
    ["cb5ee271-f130-7aa3-3abd-871c03af68a3"] = "Main forest",
    ["6ae91e78-ad8a-5d3d-15bd-a6190d7b886e"] = "Plains",
    ["3eace980-a078-1d0c-3d65-dcc4033758fc"] = "Village",
    ["f0f4d24f-6d43-50f4-253a-8f5635b49218"] = "Goblin camp",
}

local function prepare(kind, base, twinId, entries, stats)
    local baseRoot = Writer.Data(base, kind)
    local twinRoot = Writer.Data(twinId, kind)
    if baseRoot == nil or twinRoot == nil then
        stats.noData = stats.noData + 1
        return false
    end

    Writer.CopyPaths(baseRoot, twinRoot, look.ResetPaths(kind))
    local lights = lightGroupsOf(entries)
    local before = nil
    if lights ~= nil and look.keepGameLight then
        before = Writer.CaptureLight(twinRoot, { Sun = lights.Sun, SkyLight = lights.SkyLight })
    end
    local written, failed, failedPaths = Writer.ApplyEntries(twinRoot, entries)
    stats.written = stats.written + written
    stats.failed = stats.failed + failed
    for _, path in ipairs(failedPaths) do
        local key = kind .. ":" .. path
        if not stats.failedSeen[key] then
            stats.failedSeen[key] = true
            if #stats.failedPaths < 12 then
                stats.failedPaths[#stats.failedPaths + 1] = key
            end
        end
    end

    if lights ~= nil then
        Writer.RefreshDerived(twinRoot, lights, before)
        -- One line per look comparing the game's own sky/sun values with the
        -- simple formula and with what is shown now (for checking in game).
        local preferred = NOTE_BASES[base]
        if kind == "Lighting" and (stats.lightNote == nil or (preferred and not stats.lightNotePreferred)) then
            local parts = {}
            for _, group in ipairs({ "SkyLight", "Sun" }) do
                local old = before and before[group] or Writer.CaptureLight(baseRoot, { [group] = true })[group]
                local now = Writer.CaptureLight(twinRoot, { [group] = true })[group]
                if old and now then
                    parts[#parts + 1] = string.format("%s game %.1f (color %.2f x intensity %.1f -> formula %.1f), now %.1f",
                        group, old.derived[2], old.color[2], old.intensity, (math.max(old.color[2], 0) ^ 2.2) * old.intensity,
                        now.derived[2])
                end
            end
            local function scatter(root)
                return string.format("%s/%s",
                    tostring(Writer.Read(root, { "SkyLight", "ScatteringIntensity" })),
                    tostring(Writer.Read(root, { "SkyLight", "ScatteringSunIntensity" })))
            end
            parts[#parts + 1] = "scattering sky/sun game " .. scatter(baseRoot) .. ", now " .. scatter(twinRoot)
                .. ", sun pitch " .. tostring(Writer.Read(twinRoot, { "Sun", "Pitch" }))
            stats.lightNote = (preferred or string.sub(base, 1, 8)) .. (look.keepGameLight and " (game light kept)" or " (formula)")
                .. ": " .. table.concat(parts, "; ")
            stats.lightNotePreferred = preferred ~= nil
        end
    end

    stats.prepared = stats.prepared + 1
    return true
end

-- Brings every loaded zone in line with the current look. Cheap when nothing
-- changed: it only points zones that streamed in since the last call.
function M.Sync()
    if not Zones.Ready() then
        return nil
    end

    local stats = newStats()
    local moved = false

    for kind in pairs(Zones.KINDS) do
        local zones = Zones.Scan(kind, function(id)
            return twinOwner[kind][id]
        end)

        local byBase = {}
        for _, zone in pairs(zones) do
            stats.zones[kind] = stats.zones[kind] + 1
            if zone.base ~= nil then
                byBase[zone.base] = byBase[zone.base] or {}
                table.insert(byBase[zone.base], zone)
            end
        end

        for base, members in pairs(byBase) do
            stats.bases[kind] = stats.bases[kind] + 1
            local buffer = buffers[kind][base]
            if buffer == nil then
                buffer = { prepared = {} }
                buffers[kind][base] = buffer
            end

            local entries = look and look.EntriesFor(kind, base) or nil
            if entries == nil then
                for _, zone in ipairs(members) do
                    if zone.pointedAt ~= nil then
                        Zones.Restore(zone)
                        stats.restored = stats.restored + 1
                        moved = true
                    end
                end
                buffer.slot = nil
            else
                stats.looked[kind] = stats.looked[kind] + 1
                local pair = TwinMap[kind][base]
                if pair == nil then
                    stats.noTwin = stats.noTwin + 1
                else
                    local slot = buffer.slot
                    if slot == nil or buffer.prepared[slot] ~= look.signature then
                        slot = buffer.slot == 1 and 2 or 1
                        if prepare(kind, base, pair[slot], entries, stats) then
                            buffer.prepared[slot] = look.signature
                            buffer.slot = slot
                        else
                            slot = nil
                        end
                    end

                    if slot ~= nil then
                        for _, zone in ipairs(members) do
                            if zone.pointedAt ~= pair[slot] then
                                if Zones.Point(zone, pair[slot]) then
                                    stats.pointed = stats.pointed + 1
                                    moved = true
                                else
                                    stats.pointFailed = stats.pointFailed + 1
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    if moved then
        stats.nudged = Zones.NudgeCamera()
    end
    stats.moved = moved
    return stats
end

function M.SetLook(newLook)
    look = newLook
    return M.Sync()
end

function M.Signature()
    return look and look.signature or nil
end

-- The twins zones are showing right now, as { base = id, twin = id } per
-- base (used by lightning, which flashes the live lighting for a moment).
function M.ActiveTwins(kind)
    local out = {}
    for base, buffer in pairs(buffers[kind] or {}) do
        local pair = TwinMap[kind][base]
        if buffer.slot ~= nil and pair ~= nil then
            out[#out + 1] = { base = base, twin = pair[buffer.slot] }
        end
    end
    return out
end

-- Every base whose zones are loaded right now.
function M.LoadedBases(kind)
    local out = {}
    for _, zone in pairs(Zones.zones[kind] or {}) do
        if zone.base ~= nil then
            out[zone.base] = true
        end
    end
    return out
end

-- Level changes rebuild every volume; drop per-level references.
function M.Forget()
    Zones.Forget()
    buffers = { Lighting = {}, Atmosphere = {} }
end

function M.Describe(stats)
    if stats == nil then
        return "not ready"
    end
    return string.format(
        "zones L%d/A%d, bases L%d/A%d (with look L%d/A%d), prepared %d, pointed %d, restored %d, writes %d, failed %d%s%s%s",
        stats.zones.Lighting, stats.zones.Atmosphere,
        stats.bases.Lighting, stats.bases.Atmosphere,
        stats.looked.Lighting, stats.looked.Atmosphere,
        stats.prepared, stats.pointed, stats.restored,
        stats.written, stats.failed,
        stats.noTwin > 0 and (", no twin " .. stats.noTwin) or "",
        stats.pointFailed > 0 and (", point failed " .. stats.pointFailed) or "",
        #stats.failedPaths > 0 and (" [" .. table.concat(stats.failedPaths, ", ") .. "]") or ""
    ) .. (stats.lightNote and (" | light " .. stats.lightNote) or "")
end

return M
