-- Server side of Act 1 Weather System: the clock.
--
-- The server owns the time of day and the weather and saves them in
-- PersistentVars. Every second of game time (paused with the game) the current
-- period and weather spell count down; when one ends the next begins and the
-- new state is broadcast. Each client renders the state itself
-- (Client/LightingController.lua); nothing visual happens here.

local Catalog = Ext.Require("Shared/Catalog.lua")
local Log = Ext.Require("Shared/FileLog.lua").Get("server")

local NET = Catalog.NET
local SETTINGS = Catalog.SETTINGS
local MOD_UUID = Catalog.MOD_UUID

local TICK_MS = 1000
local SETTINGS_POLL_MS = 5000

-- Hidden marker statuses other content can check, kept from Act 1 Night Mode.
local PUBLIC = {
    nightfall = "A1NM_WITHIN_ENVIRONMENT_NIGHTFALL",
    nightSky = "A1NM_WITHIN_ENVIRONMENT_NIGHT_SKY",
    darkness = "A1NM_WITHIN_ENVIRONMENT_DARKNESS",
    deepNight = "A1NM_WITHIN_ENVIRONMENT_DEEP_NIGHT",
    earlyMorning = "A1NM_WITHIN_ENVIRONMENT_EARLY_MORNING",
    daylight = "A1NM_WITHIN_ENVIRONMENT_DAYLIGHT",
    dawn = "A1NM_WITHIN_ENVIRONMENT_DAWN",
    dry = "A1NM_WITHIN_ENVIRONMENT_DRY_WEATHER",
    rainfall = "A1NM_WITHIN_ENVIRONMENT_RAINFALL",
}

local PERIOD_MARKERS = {
    dawn = { nightfall = true, nightSky = true, dawn = true },
    morning = { earlyMorning = true, daylight = true },
    day = { daylight = true },
    afternoon = { daylight = true },
    evening = { nightfall = true, nightSky = true },
    night = { nightfall = true, nightSky = true, darkness = true },
    deep = { nightfall = true, nightSky = true, darkness = true, deepNight = true },
    deepest = { nightfall = true, nightSky = true, darkness = true, deepNight = true },
}

-- Timer statuses of the old phase clock; removed from players on load.
local OLD_TIMER_STATUSES = {
    "A1NM_WITHIN_ENVIRONMENT_DAYLIGHT_PERIOD",
    "A1NM_WITHIN_ENVIRONMENT_NIGHT_SKY_PERIOD",
    "A1NM_WITHIN_ENVIRONMENT_DARKNESS_PERIOD",
    "A1NM_WITHIN_ENVIRONMENT_NIGHTFALL_PERIOD",
    "A1NM_WITHIN_ENVIRONMENT_DEEP_NIGHT_PERIOD",
    "A1NM_WITHIN_ENVIRONMENT_EARLY_MORNING_PERIOD",
    "A1NM_WITHIN_ENVIRONMENT_DAWN_PERIOD",
    "A1NM_WITHIN_ENVIRONMENT_DRY_WEATHER_PERIOD",
    "A1NM_WITHIN_ENVIRONMENT_RAINFALL_PERIOD",
    "A1NM_DAY_TIMER",
    "A1NM_SKY_TIMER",
    "A1NM_DARK_TIMER",
    "A1NM_NIGHT_TIMER",
    "A1NM_DEEP_TIMER",
    "A1NM_MORNING_TIMER",
    "A1NM_DAWN_TIMER",
    "A1NM_RAIN_WAIT_TIMER",
    "A1NM_RAIN_ACTIVE_TIMER",
    "A1NM_NIGHT_ACTIVE",
    "A1NM_NIGHT_SKY_ACTIVE",
    "A1NM_DARKNESS_ACTIVE",
    "A1NM_DEEP_NIGHT_ACTIVE",
    "A1NM_EARLY_MORNING_ACTIVE",
}

-- Old phase clock -> new periods, for saves made with the old version.
local OLD_PHASES = {
    day = "day",
    sky = "afternoon",
    dark = "night",
    deep = "deep",
    morning = "morning",
    dawn = "dawn",
}

local sessionLoading = false
-- False until SessionLoaded: before that the save's PersistentVars may not be
-- restored yet, so nothing may read or create the saved state.
local sessionReady = false
local tickGeneration = 0
local watcherStarted = false
local lastSettingsSignature = nil
local lastEnabled = nil
local lastClimate = nil
local tickErrorLogged = false

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------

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

local function Enabled()
    return Setting(SETTINGS.Enabled, true) ~= false
end

local function TimePasses()
    return Setting(SETTINGS.TimePasses, true) ~= false
end

local function Climate()
    local value = tostring(Setting(SETTINGS.Climate, Catalog.DEFAULT_CLIMATE))
    if value == Catalog.MANUAL_CLIMATE or Catalog.CLIMATES[value] ~= nil then
        return value
    end
    return Catalog.DEFAULT_CLIMATE
end

local function Minutes(id, fallback)
    local value = math.floor(tonumber(Setting(id, fallback)) or fallback)
    if value < 0 then
        value = 0
    end
    return value
end

-- Length of a period in seconds as set in the menu; 0 means "skip it".
local function PeriodLength(periodId)
    local period = Catalog.PeriodById[periodId]
    if period == nil then
        return 0
    end
    return Minutes(Catalog.LengthSetting(periodId), period.length) * 60
end

-- A period chosen by hand always lasts at least its default length.
local function ChosenPeriodLength(periodId)
    local length = PeriodLength(periodId)
    if length <= 0 then
        length = (Catalog.PeriodById[periodId].length or 5) * 60
    end
    return length
end

local function SpellLength()
    local low = Minutes(SETTINGS.WeatherMin, Catalog.DEFAULT_WEATHER_MIN)
    local high = Minutes(SETTINGS.WeatherMax, Catalog.DEFAULT_WEATHER_MAX)
    if high < low then
        low, high = high, low
    end
    low = math.max(1, low)
    high = math.max(low, high)
    return math.random(low, high) * 60
end

local function SettingsSignature()
    local parts = {
        tostring(Enabled()), tostring(TimePasses()), Climate(),
        tostring(Minutes(SETTINGS.WeatherMin, Catalog.DEFAULT_WEATHER_MIN)),
        tostring(Minutes(SETTINGS.WeatherMax, Catalog.DEFAULT_WEATHER_MAX)),
    }
    for _, period in ipairs(Catalog.PERIODS) do
        parts[#parts + 1] = period.id .. "=" .. tostring(PeriodLength(period.id) // 60)
    end
    return table.concat(parts, ", ")
end

---------------------------------------------------------------------------
-- Saved state
---------------------------------------------------------------------------

local function Migrate(old)
    local state = { version = 2 }
    state.period = OLD_PHASES[tostring(old.phase)] or "day"
    local remaining = tonumber(old.phaseRemaining)
    if remaining ~= nil and remaining >= 1 then
        state.periodRemaining = math.min(math.floor(remaining), ChosenPeriodLength(state.period))
    end
    if old.rain == true then
        state.weather = old.rainHeavy == true and "heavy_rain" or "rain"
        local weatherRemaining = tonumber(old.weatherRemaining)
        if weatherRemaining ~= nil and weatherRemaining >= 1 then
            state.weatherRemaining = math.floor(weatherRemaining)
        end
    else
        state.weather = "clear"
    end
    Log("Converted the old save's phase " .. tostring(old.phase) .. " (rain=" .. tostring(old.rain == true)
        .. ") to " .. state.period .. " / " .. state.weather .. ".")
    return state
end

local function State()
    if type(PersistentVars) ~= "table" then
        PersistentVars = {}
    end
    local state = PersistentVars.A1WS
    if type(state) ~= "table" then
        if type(PersistentVars.A1NM) == "table" then
            state = Migrate(PersistentVars.A1NM)
        else
            state = { version = 2, period = "day", weather = "clear" }
        end
        PersistentVars.A1WS = state
    end
    if Catalog.PeriodById[state.period] == nil then
        state.period = "day"
        state.periodRemaining = nil
    end
    if Catalog.WeatherById[state.weather] == nil then
        state.weather = "clear"
        state.weatherRemaining = nil
    end
    return state
end

---------------------------------------------------------------------------
-- Players and marker statuses
---------------------------------------------------------------------------

local function PlayerCharacters()
    local characters = {}
    local ok, rows = pcall(function()
        return Osi.DB_Players:Get(nil)
    end)
    if ok and type(rows) == "table" then
        for _, row in pairs(rows) do
            if row and row[1] then
                characters[#characters + 1] = row[1]
            end
        end
    end
    if #characters == 0 then
        local hostOk, host = pcall(Osi.GetHostCharacter)
        if hostOk and host and host ~= "" then
            characters[1] = host
        end
    end
    return characters
end

local function HasStatus(character, status)
    local ok, active = pcall(Osi.HasActiveStatus, character, status)
    return ok and active == 1
end

local function SetStatus(character, status, wanted)
    local has = HasStatus(character, status)
    if wanted and not has then
        pcall(Osi.ApplyStatus, character, status, -1, 1, character)
    elseif not wanted and has then
        pcall(Osi.RemoveStatus, character, status)
    end
end

local function RemoveOldTimers()
    local removed = 0
    for _, character in ipairs(PlayerCharacters()) do
        for _, status in ipairs(OLD_TIMER_STATUSES) do
            if HasStatus(character, status) then
                pcall(Osi.RemoveStatus, character, status)
                removed = removed + 1
            end
        end
    end
    if removed > 0 then
        Log("Removed " .. removed .. " old timer status(es) left by the previous version.")
    end
end

local function UpdateMarkers()
    local characters = PlayerCharacters()
    if #characters == 0 then
        return
    end
    local state = State()
    local enabled = Enabled()
    local markers = enabled and PERIOD_MARKERS[state.period] or {}
    local weather = Catalog.WeatherById[state.weather] or {}
    local raining = enabled and weather.rain == true
    for _, character in ipairs(characters) do
        for key, status in pairs(PUBLIC) do
            local wanted
            if key == "dry" then
                wanted = enabled and not raining
            elseif key == "rainfall" then
                wanted = raining
            else
                wanted = markers[key] == true
            end
            SetStatus(character, status, wanted)
        end
    end
end

---------------------------------------------------------------------------
-- Broadcasting
---------------------------------------------------------------------------

local function HostRegion()
    local ok, host = pcall(Osi.GetHostCharacter)
    if not ok or not host then
        return nil
    end
    local okRegion, region = pcall(Osi.GetRegion, host)
    return okRegion and region or nil
end

local function Payload(reason)
    local state = State()
    return {
        region = HostRegion(),
        enabled = Enabled(),
        period = state.period,
        weather = state.weather,
        periodRemaining = state.periodRemaining,
        periodLength = PeriodLength(state.period),
        weatherRemaining = state.weatherRemaining,
        climate = Climate(),
        timePasses = TimePasses(),
        refreshReason = reason,
    }
end

local function Broadcast(reason)
    local ok, json = pcall(Ext.Json.Stringify, Payload(reason))
    if ok then
        pcall(Ext.Net.BroadcastMessage, NET.State, json)
    end
end

local function Describe(state)
    return string.format("%s (%ss left), %s (%s)",
        state.period, tostring(state.periodRemaining), state.weather,
        state.weatherRemaining ~= nil and (tostring(state.weatherRemaining) .. "s left") or "held")
end

---------------------------------------------------------------------------
-- Changing period and weather
---------------------------------------------------------------------------

local function SetPeriod(periodId, remaining, reason)
    local state = State()
    local previous = state.period
    state.period = periodId
    state.periodRemaining = remaining
    Log("Time of day: " .. tostring(previous) .. " -> " .. periodId .. " for " .. reason
        .. " (lasts " .. tostring(remaining) .. "s).")
    UpdateMarkers()
    Broadcast(reason)
end

local function SetWeather(weatherId, remaining, reason)
    local state = State()
    local previous = state.weather
    state.weather = weatherId
    state.weatherRemaining = remaining
    Log("Weather: " .. tostring(previous) .. " -> " .. weatherId .. " for " .. reason
        .. (remaining ~= nil and (" (lasts " .. remaining .. "s)") or " (held)") .. ".")
    UpdateMarkers()
    Broadcast(reason)
end

local function NextPeriod(periodId)
    local index = Catalog.PeriodIndex[periodId] or 1
    local count = #Catalog.PERIODS
    for step = 1, count do
        local candidate = Catalog.PERIODS[((index - 1 + step) % count) + 1]
        if PeriodLength(candidate.id) > 0 then
            return candidate.id
        end
    end
    return nil
end

local function PickWeather(climate, periodId, currentId)
    local odds = Catalog.CLIMATES[climate]
    if odds == nil then
        return currentId
    end
    local fogBoost = Catalog.FOG_ODDS_BY_PERIOD[periodId] or 1
    local total = 0
    local weighted = {}
    for _, weather in ipairs(Catalog.WEATHERS) do
        local weight = odds[weather.id] or 0
        if weather.fog then
            weight = weight * fogBoost
        end
        if weather.id == currentId then
            weight = weight * 0.5
        end
        if weight > 0 then
            total = total + weight
            weighted[#weighted + 1] = { id = weather.id, weight = weight }
        end
    end
    if total <= 0 then
        return currentId
    end
    local roll = math.random() * total
    for _, entry in ipairs(weighted) do
        roll = roll - entry.weight
        if roll <= 0 then
            return entry.id
        end
    end
    return weighted[#weighted].id
end

local function Tick()
    if not Enabled() then
        return
    end
    local state = State()

    if TimePasses() then
        if state.periodRemaining == nil then
            state.periodRemaining = ChosenPeriodLength(state.period)
        end
        state.periodRemaining = state.periodRemaining - 1
        if state.periodRemaining <= 0 then
            local nextId = NextPeriod(state.period)
            if nextId == nil then
                -- Every period is set to 0: hold the current one.
                state.periodRemaining = ChosenPeriodLength(state.period)
            else
                SetPeriod(nextId, PeriodLength(nextId), "the " .. state.period .. " period ending")
            end
        end
    end

    local climate = Climate()
    if climate ~= Catalog.MANUAL_CLIMATE then
        if state.weatherRemaining == nil then
            state.weatherRemaining = SpellLength()
        end
        state.weatherRemaining = state.weatherRemaining - 1
        if state.weatherRemaining <= 0 then
            SetWeather(PickWeather(climate, state.period, state.weather), SpellLength(),
                "the weather spell ending (" .. climate .. " climate)")
        end
    end
end

local function StartTicker()
    tickGeneration = tickGeneration + 1
    local mine = tickGeneration
    local function step()
        if mine ~= tickGeneration then
            return
        end
        if sessionReady then
            local ok, err = pcall(Tick)
            if not ok and not tickErrorLogged then
                tickErrorLogged = true
                Log("Clock error: " .. tostring(err))
            end
        end
        Ext.Timer.WaitFor(TICK_MS, step)
    end
    Ext.Timer.WaitFor(TICK_MS, step)
end

---------------------------------------------------------------------------
-- Settings changes
---------------------------------------------------------------------------

local function HandleSettings(reason)
    local signature = SettingsSignature()
    if signature == lastSettingsSignature then
        return
    end
    lastSettingsSignature = signature
    Log("Settings (" .. reason .. "): " .. signature .. ".")

    local state = State()
    local enabled = Enabled()
    local climate = Climate()

    -- A shorter length takes effect at once; 0 skips the current period.
    local length = PeriodLength(state.period)
    if state.periodRemaining ~= nil and state.periodRemaining > length then
        state.periodRemaining = length
    end

    if climate ~= lastClimate and lastClimate ~= nil then
        if climate == Catalog.MANUAL_CLIMATE then
            state.weatherRemaining = nil
        else
            state.weatherRemaining = math.min(state.weatherRemaining or SpellLength(), SpellLength())
        end
    end
    lastClimate = climate

    if enabled ~= lastEnabled then
        lastEnabled = enabled
        Log(enabled and "Act 1 Weather System enabled." or "Act 1 Weather System disabled; showing the game's own lighting.")
        UpdateMarkers()
    end
    Broadcast("settings changed")
end

local function StartWatcher()
    if watcherStarted then
        return
    end
    watcherStarted = true
    local function step()
        if sessionReady then
            pcall(HandleSettings, "settings menu")
        end
        Ext.Timer.WaitFor(SETTINGS_POLL_MS, step)
    end
    Ext.Timer.WaitFor(SETTINGS_POLL_MS, step)
end

local function OnMcmEvent(payload)
    if type(payload) ~= "table" then
        return
    end
    local modUUID = payload.modUUID or payload.modGUID
    if modUUID == MOD_UUID and sessionReady then
        -- MCM saves before the value is readable on some versions; look again shortly.
        pcall(HandleSettings, "setting saved")
        Ext.Timer.WaitFor(300, function()
            if sessionReady then
                pcall(HandleSettings, "setting saved")
            end
        end)
    end
end

if Ext.ModEvents and Ext.ModEvents.BG3MCM then
    for _, name in ipairs({ "MCM_Setting_Saved", "MCM_Setting_Reset" }) do
        local event = Ext.ModEvents.BG3MCM[name]
        if event then
            event:Subscribe(OnMcmEvent)
        end
    end
end

Ext.RegisterNetListener("MCM_Saved_Setting", function(_, payload)
    local ok, data = pcall(Ext.Json.Parse, payload or "{}")
    if ok then
        OnMcmEvent(data)
    end
end)

---------------------------------------------------------------------------
-- Buttons, requests and session events
---------------------------------------------------------------------------

-- Buttons handled by other server modules (e.g. "Where am I?").
local extraButtons = {}

Ext.RegisterNetListener(NET.Button, function(_, payload, _)
    local buttonId = tostring(payload)
    local target = Catalog.ButtonTarget(buttonId)
    if target == nil then
        local handler = extraButtons[buttonId]
        if handler ~= nil and sessionReady then
            local ok, err = pcall(handler)
            if not ok then
                Log("Button " .. buttonId .. " failed: " .. tostring(err))
            end
        elseif handler == nil then
            Log("Unknown settings button: " .. buttonId .. ".")
        end
        return
    end
    if not sessionReady then
        Log("Button " .. buttonId .. " ignored: the save is still loading.")
        return
    end
    if not Enabled() then
        Log("Button " .. buttonId .. " ignored: Act 1 Weather System is disabled.")
        return
    end
    if target.kind == "period" then
        SetPeriod(target.id, ChosenPeriodLength(target.id), "the " .. buttonId .. " button")
    else
        local hold = Climate() == Catalog.MANUAL_CLIMATE
        SetWeather(target.id, (not hold) and SpellLength() or nil, "the " .. buttonId .. " button")
    end
end)

Ext.RegisterNetListener(NET.RequestState, function(_, _, _)
    if sessionReady then
        Broadcast("client request")
    end
end)

local function Initialize(reason)
    local state = State()
    if state.periodRemaining == nil then
        state.periodRemaining = ChosenPeriodLength(state.period)
    end
    if state.weatherRemaining == nil and Climate() ~= Catalog.MANUAL_CLIMATE then
        state.weatherRemaining = SpellLength()
    end
    lastEnabled = Enabled()
    lastClimate = Climate()
    RemoveOldTimers()
    UpdateMarkers()
    Broadcast(reason)
    Log("State for " .. reason .. ": " .. Describe(state) .. ", enabled=" .. tostring(lastEnabled) .. ".")
end

Ext.Events.SessionLoading:Subscribe(function()
    sessionLoading = true
    sessionReady = false
    tickGeneration = tickGeneration + 1
end)

Ext.Events.SessionLoaded:Subscribe(function()
    sessionLoading = false
    sessionReady = true
    local versionOk, version = pcall(Ext.Utils.Version)
    Log("Server session loaded (Script Extender " .. (versionOk and tostring(version) or "unknown") .. ").")

    Ext.Timer.WaitFor(250, function()
        pcall(HandleSettings, "session loaded")
        Initialize("session loaded")
    end)
    Ext.Timer.WaitFor(2500, function()
        if not sessionLoading then
            UpdateMarkers()
            Broadcast("session loaded (repeat)")
        end
    end)
    StartTicker()
    StartWatcher()
end)

---------------------------------------------------------------------------
-- Resting
---------------------------------------------------------------------------

-- A short rest fires once per party member; count it once.
local SHORT_REST_GAP_MS = 15000
local lastShortRestAt = nil

Ext.Osiris.RegisterListener("ShortRested", 1, "after", function(_)
    if not sessionReady or not Enabled() or Setting(SETTINGS.ShortRestAdvances, true) == false then
        return
    end
    local now = Ext.Utils.MonotonicTime()
    if lastShortRestAt ~= nil and now - lastShortRestAt < SHORT_REST_GAP_MS then
        return
    end
    lastShortRestAt = now
    local nextId = NextPeriod(State().period)
    if nextId ~= nil then
        SetPeriod(nextId, ChosenPeriodLength(nextId), "a short rest")
    end
end)

Ext.Osiris.RegisterListener("LongRestFinished", 0, "after", function()
    if not sessionReady or not Enabled() or Setting(SETTINGS.LongRestDawn, true) == false then
        return
    end
    SetPeriod("dawn", ChosenPeriodLength("dawn"), "a long rest")
end)

---------------------------------------------------------------------------
-- For other server modules (Server/RainEffects.lua)
---------------------------------------------------------------------------

local API = {}

-- The current time of day and weather, or nil while a save is loading.
function API.Current()
    if not sessionReady then
        return nil
    end
    local state = State()
    return { enabled = Enabled(), period = state.period, weather = state.weather, region = HostRegion() }
end

function API.OnButton(buttonId, handler)
    extraButtons[buttonId] = handler
end

API.Setting = Setting

return API
