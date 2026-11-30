-- Weather layered on top of the time of day, outdoors only.
--
-- Entries use the same format as Data/Periods.lua. Brightness changes are
-- relative (mul), so the same storm darkens noon and midnight alike.
-- `vfx` goes into the first empty EnvironmentEffect slot of the area.
-- `ambience` names Client/Ambience.lua sound beds; `lightning` enables strikes.
--
-- Rain, fog and wind values follow Skies of Faerun / World Atmosphere
-- Controller by Rabbet.

local LIGHT_RAIN = "VFX_Environment_Rain_Water_Light_Atmosphere_01"
local RAIN = "VFX_Environment_Rain_Water_Normal_Atmosphere_01"
local HEAVY_RAIN = "VFX_Environment_Rain_Water_Heavy_Atmosphere_01"

local function fogLayers(layers, spec)
    local out = {}
    for _, layer in ipairs(layers) do
        local prefix = "Fog." .. layer .. "."
        out[#out + 1] = { prefix .. "Enabled", true }
        out[#out + 1] = { prefix .. "Density0", spec.density0 }
        out[#out + 1] = { prefix .. "Density1", spec.density1 }
        out[#out + 1] = { prefix .. "Height1", spec.height1 }
    end
    return out
end

local function concat(...)
    local out = {}
    for _, list in ipairs({ ... }) do
        for _, entry in ipairs(list) do
            out[#out + 1] = entry
        end
    end
    return out
end

-- Clouds and dimming shared by the wet weathers.
local function wet(spec)
    local out = {
        { "VolumetricCloudSettings.Enabled", true },
        { "VolumetricCloudSettings.Density", spec.clouds },
        { "VolumetricCloudSettings.CoverageStartDistance", spec.start },
        { "VolumetricCloudSettings.DarkOutline", spec.outline },
        { "Sun.SunIntensity", mul = spec.sun },
        { "SkyLight.ScatteringSunIntensity", mul = spec.sun },
        { "SkyLight.Intensity", mul = spec.sky },
        { "Moon.Intensity", mul = spec.moon },
        { "SkyLight.ProcStarsIntensity", mul = spec.stars },
        { "SkyLight.CirrusCloudsEnabled", false },
    }
    if spec.shadows == false then
        -- Under thick cloud the light is soft; there is no hard sun shadow.
        out[#out + 1] = { "Sun.ShadowEnabled", false }
    end
    return out
end

local M = {}

M.Weathers = {
    clear = {},

    overcast = {
        Lighting = wet({ clouds = 1.7, start = 0.1, outline = 1.2, sun = 0.55, sky = 0.9, moon = 0.6, stars = 0.4, shadows = false }),
        Atmosphere = {
            { "PostProcess.ColorCorrection.Saturation", mul = 0.88 },
            { "WindSpeed", 3.0 },
        },
        ambience = { "wind_low" },
    },

    drizzle = {
        vfx = LIGHT_RAIN,
        Lighting = wet({ clouds = 1.3, start = 0.1, outline = 1.0, sun = 0.7, sky = 0.95, moon = 0.75, stars = 0.5, shadows = true }),
        Atmosphere = {
            { "PostProcess.ColorCorrection.Saturation", mul = 0.92 },
            { "WindSpeed", 2.0 },
        },
        ambience = { "rain", "wind_low" },
    },

    rain = {
        vfx = RAIN,
        Lighting = concat(
            wet({ clouds = 1.8, start = 0.05, outline = 1.2, sun = 0.5, sky = 0.85, moon = 0.5, stars = 0.2, shadows = false }),
            { { "Fog.Phase", 0.6 } }
        ),
        Atmosphere = {
            { "PostProcess.ColorCorrection.Saturation", mul = 0.85 },
            { "WindSpeed", 4.0 },
        },
        ambience = { "rain", "wind_low" },
    },

    heavy_rain = {
        vfx = HEAVY_RAIN,
        Lighting = wet({ clouds = 2.4, start = 0.0, outline = 1.5, sun = 0.35, sky = 0.8, moon = 0.35, stars = 0.0, shadows = false }),
        Atmosphere = {
            { "PostProcess.ColorCorrection.Saturation", mul = 0.8 },
            { "WindSpeed", 7.0 },
            { "ClothWindSpeed", 4.0 },
        },
        ambience = { "rain", "wind_medium" },
    },

    storm = {
        vfx = HEAVY_RAIN,
        lightning = true,
        Lighting = wet({ clouds = 3.0, start = 0.0, outline = 2.0, sun = 0.2, sky = 0.6, moon = 0.25, stars = 0.0, shadows = false }),
        Atmosphere = {
            { "PostProcess.ColorCorrection.Saturation", mul = 0.75 },
            { "WindSpeed", 11.0 },
            { "ClothWindSpeed", 8.0 },
        },
        ambience = { "rain", "wind_high" },
    },

    mist = {
        Lighting = concat({
            { "Fog.RenderDistance", 900.0 },
            { "Fog.Phase", 0.7 },
        }, fogLayers({ "FogLayer0" }, { density0 = 0.010, density1 = 0.0015, height1 = 45.0 })),
        Atmosphere = { { "WindSpeed", 1.0 } },
        ambience = {},
    },

    fog = {
        Lighting = concat({
            { "Fog.RenderDistance", 800.0 },
            { "Fog.Phase", 0.8 },
        }, fogLayers({ "FogLayer0", "FogLayer1" }, { density0 = 0.022, density1 = 0.002, height1 = 70.0 })),
        Atmosphere = {
            { "PostProcess.ColorCorrection.Saturation", mul = 0.9 },
            { "WindSpeed", 1.0 },
        },
        ambience = { "wind_low" },
    },

    heavy_fog = {
        Lighting = concat({
            { "Fog.RenderDistance", 420.0 },
            { "Fog.Phase", 0.9 },
        }, fogLayers({ "FogLayer0", "FogLayer1" }, { density0 = 0.05, density1 = 0.006, height1 = 120.0 })),
        Atmosphere = {
            { "PostProcess.ColorCorrection.Saturation", mul = 0.85 },
            { "WindSpeed", 0.5 },
        },
        ambience = { "wind_low" },
    },
}

return M
