-- Torch brightness (experimental): first find out what the game lets us see.
--
-- Making torches (Just a better torch) bright only when it is dark means
-- changing torch lights while the game runs. Before building that, this
-- check writes to client.log which light components exist and what fields
-- they have, once per session, so the next version can use the right ones.
-- It reads only; it never changes a light.

local Log = Ext.Require("Shared/FileLog.lua").Get("client")

local M = {}

local CANDIDATES = { "Light", "LightComponent", "ClientLight", "ActiveLight", "LightSource" }
local done = false

local function try(fn, ...)
    local ok, value = pcall(fn, ...)
    if ok then
        return value
    end
    return nil
end

function M.Probe()
    if done then
        return
    end
    done = true
    local found = {}
    for _, name in ipairs(CANDIDATES) do
        local list = try(Ext.Entity.GetAllEntitiesWithComponent, name)
        local count = 0
        for _ in pairs(list or {}) do
            count = count + 1
        end
        found[#found + 1] = name .. "=" .. count
        if count > 0 then
            local first = nil
            for _, entity in pairs(list) do
                first = entity
                break
            end
            local dump = try(function()
                return Ext.Json.Stringify(first[name])
            end)
            Log("Torch light check: component " .. name .. " sample: " .. string.sub(tostring(dump), 1, 1500))
            local names = try(function()
                return table.concat(first:GetAllComponentNames(), ", ")
            end)
            if names then
                Log("Torch light check: a light entity has components: " .. string.sub(names, 1, 800))
            end
        end
    end
    Log("Torch light check: " .. table.concat(found, ", ") .. ".")
end

Ext.Events.SessionLoaded:Subscribe(function()
    done = false
    Ext.Timer.WaitFor(20000, function()
        pcall(M.Probe)
    end)
end)

return M
