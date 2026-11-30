-- Finds the client copies of the lighting/atmosphere trigger zones and points
-- them at resources, live.
--
-- The engine only re-reads a zone's look when the resource it points at
-- changes, and it only accepts a resource that is in the zone's own resource
-- list. So pointing a zone means: overwrite the LAST slot of its list with the
-- target (never append: growing the array crashes the game), set the current
-- resource, zero the fade time and mark the component changed; then nudge the
-- camera, because zones re-evaluate on camera movement. This is the method
-- LightyLights and Skies of Faerun use. It is client-only: nothing here goes
-- through Osiris or reaches the savegame.

local M = {}

M.KINDS = {
    Lighting = {
        components = { "ClientLightingTrigger", "LightingTrigger" },
        current = "CurrentLightingResourceID",
        list = "LightingResourceIDs",
    },
    Atmosphere = {
        components = { "ClientAtmosphereTrigger", "AtmosphereTrigger" },
        current = "CurrentAtmosphereResourceID",
        list = "AtmosphereResourceIDs",
    },
}

local CAMERA_OFFSET = 0.002
local CAMERA_RESTORE_MS = 32
local SAFE_STATES = { Running = true, Paused = true }

local resolvedComponent = {}

-- zone key (runtime GUID) -> zone record, per kind
M.zones = { Lighting = {}, Atmosphere = {} }

local function try(fn)
    local ok, value = pcall(fn)
    if ok then
        return value
    end
    return nil
end

local function lower(value)
    if value == nil then
        return ""
    end
    return string.lower(tostring(value))
end

-- Never touch zones while the client is between worlds: levels rebuild their
-- volumes then, and writing into them mid-load is the one thing that can crash.
function M.Ready()
    local state = try(function()
        return Ext.Utils.GetGameState()
    end)
    if state == nil then
        return true
    end
    return SAFE_STATES[tostring(state)] == true
end

local function entitiesFor(kind)
    local spec = M.KINDS[kind]
    local candidates = resolvedComponent[kind] and { resolvedComponent[kind] } or spec.components
    for _, name in ipairs(candidates) do
        local list = try(function()
            return Ext.Entity.GetAllEntitiesWithComponent(name)
        end)
        if type(list) == "table" and next(list) ~= nil then
            resolvedComponent[kind] = name
            return name, list
        end
    end
    resolvedComponent[kind] = nil
    return nil, nil
end

local function readList(component, spec)
    local list = try(function()
        return component[spec.list]
    end)
    if list == nil then
        return nil, 0
    end
    return list, try(function()
        return #list
    end) or 0
end

-- Refreshes M.zones[kind]. isOurs(id) tells whether a resource id is one of our
-- twins (returns the base id it belongs to). Returns the live zone records.
function M.Scan(kind, isOurs)
    local spec = M.KINDS[kind]
    local componentName, entities = entitiesFor(kind)
    local seen = {}
    local records = M.zones[kind]

    if componentName ~= nil then
        for _, entity in pairs(entities) do
            local key = lower(try(function()
                return entity.Uuid.EntityUuid
            end))
            local component = try(function()
                return entity[componentName]
            end)

            if key ~= "" and component ~= nil then
                seen[key] = true
                local current = lower(try(function()
                    return component[spec.current]
                end))
                local zone = records[key]

                if zone == nil then
                    zone = { key = key, kind = kind }
                    records[key] = zone
                end
                zone.entity = entity
                zone.component = component
                zone.componentName = componentName

                local ownerBase = isOurs(current)
                if ownerBase ~= nil then
                    -- Still pointed at one of our twins.
                    zone.base = zone.base or ownerBase
                elseif current ~= "" then
                    if zone.pointedAt ~= nil or zone.base ~= current then
                        -- First sight, or something else (streaming, story) set
                        -- a new resource: that is the zone's base now.
                        zone.base = current
                        zone.pointedAt = nil
                        zone.slotIndex = nil
                        zone.slotOriginal = nil
                    end
                end
            end
        end
    end

    -- Zones that streamed out are forgotten; a re-entry is a fresh volume.
    for key in pairs(records) do
        if not seen[key] then
            records[key] = nil
        end
    end

    return records
end

-- Points a zone at resourceId. Returns true when the write went through.
function M.Point(zone, resourceId)
    local spec = M.KINDS[zone.kind]
    return pcall(function()
        local component = zone.component
        if zone.pointedAt == resourceId and lower(component[spec.current]) == resourceId then
            component.field_84 = 0
            zone.entity:MarkChanged(zone.componentName)
            return
        end

        local list, count = readList(component, spec)
        if zone.slotIndex == nil and count > 0 then
            zone.slotIndex = count
            zone.slotOriginal = tostring(list[count])
        end
        if zone.slotIndex ~= nil then
            list[zone.slotIndex] = resourceId
        end
        pcall(function()
            component.field_84 = 0
        end)
        component[spec.current] = resourceId
        zone.pointedAt = resourceId
        pcall(function()
            zone.entity:MarkChanged(zone.componentName)
        end)
    end)
end

-- Puts a zone back on its base resource and restores the list slot it used.
function M.Restore(zone)
    if zone.pointedAt == nil then
        return true
    end
    local spec = M.KINDS[zone.kind]
    local ok = pcall(function()
        local component = zone.component
        if zone.slotIndex ~= nil and zone.slotOriginal ~= nil then
            component[spec.list][zone.slotIndex] = zone.slotOriginal
        end
        pcall(function()
            component.field_84 = 0
        end)
        component[spec.current] = zone.base
        pcall(function()
            zone.entity:MarkChanged(zone.componentName)
        end)
    end)
    zone.pointedAt = nil
    zone.slotIndex = nil
    zone.slotOriginal = nil
    return ok
end

local pendingNudge = nil

local function activeCamera()
    local cameras = try(function()
        return Ext.Entity.GetAllEntitiesWithComponent("Camera")
    end)
    if type(cameras) ~= "table" then
        return nil
    end
    for _, camera in pairs(cameras) do
        if try(function()
            return camera.Camera.Active
        end) == true then
            return camera
        end
    end
    return nil
end

local function finishNudge(record)
    if pendingNudge ~= record then
        return
    end
    pendingNudge = nil
    pcall(function()
        local current = record.behavior.TargetCurrentLow
        -- Never pull the camera back if the player moved it meanwhile.
        if math.abs(current[1] - record.offset[1]) < 0.00001
            and math.abs(current[2] - record.offset[2]) < 0.00001
            and math.abs(current[3] - record.offset[3]) < 0.00001 then
            record.behavior.TargetCurrentLow = record.original
        end
    end)
end

-- Zones re-evaluate on camera movement; a sub-centimetre jog and back makes
-- the engine look at them now without the player seeing a shift.
function M.NudgeCamera()
    if pendingNudge then
        finishNudge(pendingNudge)
    end
    local camera = activeCamera()
    if camera == nil then
        return false
    end
    return pcall(function()
        local behavior = camera.GameCameraBehavior
        local target = behavior.TargetCurrentLow
        local record = {
            behavior = behavior,
            original = { target[1], target[2], target[3] },
            offset = { target[1] + CAMERA_OFFSET, target[2], target[3] },
        }
        behavior.TargetCurrentLow = record.offset
        pendingNudge = record
        Ext.Timer.WaitFor(CAMERA_RESTORE_MS, function()
            finishNudge(record)
        end)
    end)
end

function M.Forget()
    pendingNudge = nil
    M.zones = { Lighting = {}, Atmosphere = {} }
    resolvedComponent = {}
end

return M
