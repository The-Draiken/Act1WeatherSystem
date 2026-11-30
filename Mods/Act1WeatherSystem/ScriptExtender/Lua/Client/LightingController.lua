-- Client side of Act 1 Weather System: shows whatever time of day and weather
-- the server's clock is in. The server owns time and weather (and saves them);
-- every client renders the same state through Client/Engine, which never
-- touches the save, and plays the weather sounds and lightning itself.

local Catalog = Ext.Require("Shared/Catalog.lua")
local Looks = Ext.Require("Client/Looks.lua")
local Buffers = Ext.Require("Client/Engine/Buffers.lua")
local Ambience = Ext.Require("Client/Ambience.lua")
local Weathers = Ext.Require("Data/Weathers.lua")
local Log = Ext.Require("Shared/FileLog.lua").Get("client")

local NET = Catalog.NET
local SETTINGS = Catalog.SETTINGS
local MOD_UUID = Catalog.MOD_UUID

local SYNC_INTERVAL_MS = 2000
local STATE_REFRESH_MS = 15000
local SESSION_RETRIES_MS = { 500, 1800, 4000, 7500, 12000 }

local serverState = nil
local pendingPayload = nil
local sessionLoading = false
local loopGeneration = 0
local buttonsRegistered = false
local lastIndoors = nil

local function Setting(id, fallback)
    if type(MCM) == "table" and type(MCM.Get) == "function" then
        local ok, value = pcall(MCM.Get, id, MOD_UUID)
        if ok and value ~= nil then
            return value
        end
        ok, value = pcall(MCM.Get, id)
        if ok and value ~= nil then
            return value
        end
    end
    return fallback
end

local function RequestState()
    pcall(Ext.Net.PostMessageToServer, NET.RequestState, "")
end

-- Indoors when every zone loaded right now belongs to an interior (or a
-- scene we leave alone): then there is no rain to hear.
local function Indoors()
    local any, outdoors = false, false
    for base in pairs(Buffers.LoadedBases("Lighting")) do
        any = true
        if Looks.Class("Lighting", base) == "exterior" then
            outdoors = true
            break
        end
    end
    return any and not outdoors
end

local function Options()
    local indoors = Indoors()
    if indoors ~= lastIndoors then
        lastIndoors = indoors
        Log(indoors and "Indoors: weather sounds paused." or "Outdoors.")
    end
    return {
        sounds = Setting(SETTINGS.Sounds, true) ~= false,
        lightning = Setting(SETTINGS.Lightning, true) ~= false,
        thunder = Setting(SETTINGS.Thunder, true) ~= false,
        indoors = indoors,
    }
end

local function Excluded(data)
    return data ~= nil and Catalog.EXCLUDED_REGIONS[tostring(data.region)] == true
end

local function CurrentWeather()
    if serverState == nil or serverState.enabled == false or Excluded(serverState) then
        return nil
    end
    return Weathers.Weathers[serverState.weather]
end

local function UpdateAmbience()
    pcall(Ambience.Update, CurrentWeather(), Options)
end

local function LookOptions()
    return {
        lighterShadows = Setting(SETTINGS.LighterShadows, false) == true,
        dimEveningMoon = Setting(SETTINGS.DimEveningMoon, false) == true,
    }
end

local function LookFromState(data)
    if data.enabled == false or Excluded(data) then
        return Looks.Build("day", "clear")
    end
    return Looks.Build(data.period, data.weather, LookOptions())
end

local function Show(reason)
    if serverState == nil or sessionLoading then
        return
    end

    local look = LookFromState(serverState)
    if look.signature ~= Buffers.Signature() then
        local stats = Buffers.SetLook(look)
        Log("Showing " .. look.signature .. " for " .. tostring(reason) .. ": " .. Buffers.Describe(stats) .. ".")
    else
        Buffers.Sync()
    end
    UpdateAmbience()
end

local function ConsumeServerState(data, reason)
    local previous = serverState
    serverState = data
    local changed = previous == nil or previous.period ~= data.period or previous.weather ~= data.weather
        or previous.enabled ~= data.enabled or previous.region ~= data.region
    if changed then
        Log("Server state: " .. tostring(data.period) .. " (" .. tostring(data.periodRemaining) .. "s left), "
            .. tostring(data.weather) .. ", climate " .. tostring(data.climate)
            .. (data.enabled == false and ", disabled" or "") .. ".")
    end
    Show(reason)
end

local function OnStatePayload(payload, reason)
    local ok, data = pcall(Ext.Json.Parse, payload or "{}")
    if not ok or type(data) ~= "table" then
        return
    end
    if sessionLoading then
        pendingPayload = data
        return
    end
    ConsumeServerState(data, tostring(data.refreshReason or reason))
end

Ext.RegisterNetListener(NET.State, function(_, payload)
    OnStatePayload(payload, "server state")
end)

Ext.RegisterNetListener(NET.ForceRefresh, function(_, payload)
    OnStatePayload(payload, "forced refresh")
end)

-- The server landed a lightning strike near the party.
Ext.RegisterNetListener(NET.Strike, function(_, _)
    if not sessionLoading then
        pcall(Ambience.StrikeNear, Options)
    end
end)

-- Keeps zones in line: points zones that stream in as the player walks,
-- follows the sound settings, and re-asks the server for its state now and
-- then in case a message was missed.
local function StartLoop()
    loopGeneration = loopGeneration + 1
    local generation = loopGeneration
    local sinceStateRequest = 0

    local function Tick()
        if generation ~= loopGeneration or sessionLoading then
            return
        end

        if serverState ~= nil and Buffers.Signature() == nil then
            -- The first state arrived before the world was ready.
            Show("world ready")
        elseif serverState ~= nil and LookFromState(serverState).signature ~= Buffers.Signature() then
            -- A look setting (e.g. "Lighter shadows") changed.
            Show("look setting changed")
        else
            local stats = Buffers.Sync()
            if stats ~= nil and stats.moved then
                Log("Zones updated after streaming: " .. Buffers.Describe(stats) .. ".")
            end
            UpdateAmbience()
        end

        sinceStateRequest = sinceStateRequest + SYNC_INTERVAL_MS
        if sinceStateRequest >= STATE_REFRESH_MS then
            sinceStateRequest = 0
            RequestState()
        end

        Ext.Timer.WaitFor(SYNC_INTERVAL_MS, Tick)
    end

    Ext.Timer.WaitFor(SYNC_INTERVAL_MS, Tick)
end

-- MCM push buttons only fire on the client; the server owns the clock, so
-- each click is forwarded there.
local function RegisterButtons(attempt)
    if buttonsRegistered then
        return
    end
    attempt = attempt or 0

    local api = type(MCM) == "table" and type(MCM.EventButton) == "table"
        and type(MCM.EventButton.RegisterCallback) == "function"
    if api then
        local all = true
        for _, buttonId in ipairs(Catalog.Buttons()) do
            local callback = function()
                Log("Settings button pressed: " .. buttonId .. ".")
                pcall(Ext.Net.PostMessageToServer, NET.Button, buttonId)
            end
            local ok, result = pcall(MCM.EventButton.RegisterCallback, {
                buttonId = buttonId,
                callback = callback,
                modUUID = MOD_UUID,
            })
            if not ok or result == false then
                ok, result = pcall(MCM.EventButton.RegisterCallback, buttonId, callback, MOD_UUID)
            end
            if not ok or result == false then
                all = false
            end
        end
        if all then
            buttonsRegistered = true
            Log("Settings menu buttons registered (" .. #Catalog.Buttons() .. ").")
            return
        end
    end

    if attempt < 60 then
        Ext.Timer.WaitFor(1000, function()
            RegisterButtons(attempt + 1)
        end)
    else
        Log("Could not register the settings menu buttons; MCM did not become ready.")
    end
end

Ext.Events.SessionLoading:Subscribe(function()
    sessionLoading = true
    pendingPayload = nil
    loopGeneration = loopGeneration + 1
    pcall(Ambience.Stop)
    Buffers.Forget()
end)

Ext.Events.SessionLoaded:Subscribe(function()
    sessionLoading = false
    serverState = nil
    lastIndoors = nil
    Log("Client session loaded.")

    if pendingPayload then
        local data = pendingPayload
        pendingPayload = nil
        ConsumeServerState(data, "queued session state")
    end

    for _, delay in ipairs(SESSION_RETRIES_MS) do
        Ext.Timer.WaitFor(delay, function()
            if not sessionLoading then
                RequestState()
            end
        end)
    end

    StartLoop()
    RegisterButtons()
end)
