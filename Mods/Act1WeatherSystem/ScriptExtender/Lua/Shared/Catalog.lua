-- The day cycle and the weather types, shared by the server clock and the
-- client renderer so both sides agree on ids, order, settings and buttons.

local M = {}

M.MOD_UUID = "1263494e-babe-347b-0045-ac5a6f3041a3"

M.NET = {
    State = "A1NM_SetNight",              -- server -> clients: current state (JSON)
    RequestState = "A1NM_RequestState",   -- client -> server: please resend the state
    ForceRefresh = "A1NM_ForceVisualRefresh",
    Button = "A1WS_Button",               -- client -> server: a settings button id
    Strike = "A1WS_Strike",               -- server -> clients: a lightning strike at { x, y, z }
}

-- The day, in order. `length` is the default length in minutes.
M.PERIODS = {
    { id = "dawn", label = "Dawn", length = 5 },
    { id = "morning", label = "Morning", length = 10 },
    { id = "day", label = "Day", length = 20 },
    { id = "afternoon", label = "Afternoon", length = 15 },
    { id = "evening", label = "Evening", length = 10 },
    { id = "night", label = "Night", length = 15 },
    { id = "deep", label = "Deep Night", length = 10 },
    { id = "deepest", label = "Deepest Night", length = 5 },
}

M.WEATHERS = {
    { id = "clear", label = "Clear" },
    { id = "overcast", label = "Overcast" },
    { id = "drizzle", label = "Drizzle", rain = true },
    { id = "rain", label = "Rain", rain = true },
    { id = "heavy_rain", label = "Heavy Rain", rain = true },
    { id = "storm", label = "Storm", rain = true, storm = true },
    { id = "mist", label = "Mist", fog = true },
    { id = "fog", label = "Fog", fog = true },
    { id = "heavy_fog", label = "Heavy Fog", fog = true },
}

-- Climate dropdown: relative odds of each weather when a weather spell ends.
-- "Manual only" never changes the weather on its own.
M.MANUAL_CLIMATE = "Manual only"
M.CLIMATE_CHOICES = { "Manual only", "Mild", "Temperate", "Rainy", "Stormy", "Misty" }
M.DEFAULT_CLIMATE = "Temperate"
M.CLIMATES = {
    Mild = { clear = 60, overcast = 18, drizzle = 8, mist = 10, fog = 4 },
    Temperate = { clear = 42, overcast = 18, drizzle = 10, rain = 10, heavy_rain = 4, storm = 3, mist = 7, fog = 5, heavy_fog = 1 },
    Rainy = { clear = 18, overcast = 18, drizzle = 16, rain = 20, heavy_rain = 12, storm = 7, mist = 5, fog = 4 },
    Stormy = { clear = 14, overcast = 16, drizzle = 8, rain = 16, heavy_rain = 18, storm = 22, mist = 2, fog = 4 },
    Misty = { clear = 22, overcast = 14, drizzle = 8, rain = 4, mist = 22, fog = 20, heavy_fog = 10 },
}

-- Mist and fog are likelier around dawn and evening.
M.FOG_ODDS_BY_PERIOD = { dawn = 2.0, morning = 1.4, evening = 1.5, deepest = 1.3 }

M.SETTINGS = {
    Enabled = "a1nm_enabled",
    TimePasses = "a1ws_time_passes",
    LighterShadows = "a1ws_lighter_shadows",
    DimEveningMoon = "a1ws_dim_evening_moon",
    ShortRestAdvances = "a1ws_short_rest_advances",
    LongRestDawn = "a1ws_long_rest_dawn",
    NightObscurity = "a1ws_night_obscurity",
    Climate = "a1ws_climate",
    WeatherMin = "a1ws_weather_min",
    WeatherMax = "a1ws_weather_max",
    Lightning = "a1ws_lightning",
    Thunder = "a1ws_thunder",
    Sounds = "a1ws_weather_sounds",
    -- Rain effects (Server/RainEffects.lua)
    Puddles = "a1ws_puddles",
    PuddleAmount = "a1ws_puddle_amount",
    RainWet = "a1ws_rain_wet",
    TorchesOut = "a1ws_torches_out",
    FiresOut = "a1ws_fires_out",
    Strikes = "a1ws_strikes",
    StrikeTargets = "a1ws_strike_targets",
    StrikeMinutes = "a1ws_strike_minutes",
    StrikeDamage = "a1ws_strike_damage",
    StrikeCombat = "a1ws_strike_combat",
    TorchLight = "a1ws_torch_light",
    TorchDaylight = "a1ws_torch_daylight",
}

M.DEFAULT_WEATHER_MIN = 6
M.DEFAULT_WEATHER_MAX = 18

M.WHERE_AM_I_BUTTON = "a1ws_where_am_i"

-- Regions this mod leaves completely alone (Act 2 is planned separately):
-- the game's own look, no weather, sounds, lightning or night darkness.
M.EXCLUDED_REGIONS = { SCL_Main_A = true, MOO_Main_A = true }

-- Lightning strikes: who can be hit, and the damage choices (each is its own
-- status in Stats/Generated/Data/Status_BOOST.txt).
M.STRIKE_TARGET_CHOICES = { "Anyone outside", "Only my party" }
M.STRIKE_DAMAGE_CHOICES = { "2d6", "3d6", "4d8", "4d10" }
M.STRIKE_STATUS = {
    ["2d6"] = "A1WS_LIGHTNING_STRIKE_2D6",
    ["3d6"] = "A1WS_LIGHTNING_STRIKE_3D6",
    ["4d8"] = "A1WS_LIGHTNING_STRIKE_4D8",
    ["4d10"] = "A1WS_LIGHTNING_STRIKE_4D10",
}

-- Puddles dry only in dry weather during these parts of the day.
M.DRYING_PERIODS = { dawn = true, morning = true, day = true, afternoon = true }
M.DRYING_WEATHERS = { clear = true, overcast = true }

M.PeriodById = {}
M.PeriodIndex = {}
for index, period in ipairs(M.PERIODS) do
    M.PeriodById[period.id] = period
    M.PeriodIndex[period.id] = index
end

M.WeatherById = {}
for _, weather in ipairs(M.WEATHERS) do
    M.WeatherById[weather.id] = weather
end

function M.LengthSetting(periodId)
    return "a1ws_len_" .. periodId
end

function M.PeriodButton(periodId)
    return "a1ws_set_" .. periodId
end

function M.WeatherButton(weatherId)
    return "a1ws_wx_" .. weatherId
end

-- Every settings-menu push button, in menu order.
function M.Buttons()
    local buttons = {}
    for _, period in ipairs(M.PERIODS) do
        buttons[#buttons + 1] = M.PeriodButton(period.id)
    end
    for _, weather in ipairs(M.WEATHERS) do
        buttons[#buttons + 1] = M.WeatherButton(weather.id)
    end
    buttons[#buttons + 1] = M.WHERE_AM_I_BUTTON
    return buttons
end

-- button id -> { kind = "period"|"weather", id = ... }
function M.ButtonTarget(buttonId)
    for _, period in ipairs(M.PERIODS) do
        if M.PeriodButton(period.id) == buttonId then
            return { kind = "period", id = period.id }
        end
    end
    for _, weather in ipairs(M.WEATHERS) do
        if M.WeatherButton(weather.id) == buttonId then
            return { kind = "weather", id = weather.id }
        end
    end
    return nil
end

return M
