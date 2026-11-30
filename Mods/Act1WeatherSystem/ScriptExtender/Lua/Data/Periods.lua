-- The eight looks of the day.
--
-- Entries are { "Dotted.Path", value } for a fixed value, or
-- { "Dotted.Path", mul = x } / { "Dotted.Path", add = x } for a change relative
-- to what the area already has (its own authored value, or the night value
-- when the period starts from night). Numeric path parts index arrays:
-- PostProcess.Camera.Exposure.1 is the exposure setting the game uses.
--
-- `night = true` starts the period from Act 1 Night Mode: that area's own
-- night values where Night Mode has them (Data/Night*.lua), otherwise the
-- Main Forest night values.
--
-- Sources: Skies of Faerun / World Atmosphere Controller by Rabbet (dawn,
-- sunrise, late afternoon, sunset and twilight values), Act 3 Blood Moon
-- (Morning sky, recoloured gold), Act 1 Night Mode (Night), Act 3 Night Mode
-- (Deep Night darkness), Darker Shadowlands by Stanto (Deepest Night).

local ZERO = "00000000-0000-0000-0000-000000000000"
local MOON = "8a7f7ba7-6d90-4f51-a924-9f4dd66a2f46"          -- Act 1 Night Mode moon (HD)
local EARTH = "a1e71a2d-55a1-4c1b-97e9-df377b117001"         -- Earth (HD)
local EARTH_NORMAL = "a1e71a2d-55a1-4c1b-97e9-df377b117002"
local TEARS = "b681a9d0-ee8f-ae9f-e613-685541349a2e"         -- as Act 1 Night Mode

local function concat(...)
    local out = {}
    for _, list in ipairs({ ... }) do
        for _, entry in ipairs(list) do
            out[#out + 1] = entry
        end
    end
    return out
end

-- Our moon, in Act 1 Night Mode's size, at a given place in the sky.
local function ourMoon(spec)
    return {
        { "Moon.Enabled", true },
        { "Moon.CastLightEnabled", spec.cast == true },
        { "Moon.Intensity", spec.intensity },
        { "Moon.Pitch", spec.pitch },
        { "Moon.Yaw", spec.yaw },
        { "Moon.Distance", spec.distance or 47914.59 },
        { "Moon.Radius", spec.radius or 16302.517 },
        { "Moon.Color", spec.color },
        { "Moon.UseTemperature", false },
        { "Moon.MoonGlare", spec.glare or 1.0 },
        { "Moon.Earthshine", 0.009 },
        { "Moon.AlbedoTexResourceGUID", spec.earth and EARTH or MOON },
        { "Moon.NormalTexResourceGUID", spec.earth and EARTH_NORMAL or ZERO },
        { "Moon.TearsAlbedoTexResourceGUID", spec.earth and ZERO or TEARS },
        { "Moon.TearsNormalTexResourceGUID", spec.earth and ZERO or TEARS },
        { "Moon.TearsScale", spec.tearsScale or 1.152 },
        { "Moon.TearsRotate", spec.tearsRotate or -57.966103 },
    }
end

-- Camera exposure change for both exposure settings.
local function exposure(add)
    return {
        { "PostProcess.Camera.Exposure.1.ExposureCompensation", add = add },
        { "PostProcess.Camera.Exposure.2.ExposureCompensation", add = add },
    }
end

-- A tint that keeps the light's overall brightness. The renderer uses
-- Color ^ 2.2, so a plain gold tint quietly removes a lot of light (and the
-- shadows, lit only by the sky, go black). This scales the colour back up so
-- its perceived brightness matches white.
local function keepBrightness(color)
    local y = 0.2126 * color[1] ^ 2.2 + 0.7152 * color[2] ^ 2.2 + 0.0722 * color[3] ^ 2.2
    local k = y > 0 and y ^ (-1 / 2.2) or 1
    return { color[1] * k, color[2] * k, color[3] * k }
end

-- Lifts the darkest tones and eases the contrast, so shade stays readable in
-- daylight. Same controls Act 1/Act 3 Night Mode use, pushed the other way.
local function liftShadows(shadows, darkShift, contrast)
    return {
        { "PostProcess.ColorCorrection.Shadows", add = shadows },
        { "PostProcess.ColorCorrection.DarkRange.ExposureShift", add = darkShift },
        { "PostProcess.ColorCorrection.Contrast", mul = contrast },
    }
end

local function saturation(mul)
    return { { "PostProcess.ColorCorrection.Saturation", mul = mul } }
end

-- Act 3 Night Mode's camera and grading (MainDarkerAct3Nightmode, ATM_BGO_Camp_A).
-- Its lighting is the same as Act 1 Night Mode's; the extra darkness is all here.
local ACT3_DARKNESS = {
    { "PostProcess.Camera.Exposure.1.ExposureMin", 12.5 },
    { "PostProcess.Camera.Exposure.1.ExposureMax", 13.0 },
    { "PostProcess.Camera.Exposure.1.ExposureCompensation", 0.0 },
    { "PostProcess.Camera.Exposure.2.ExposureMin", 12.5 },
    { "PostProcess.Camera.Exposure.2.ExposureMax", 13.0 },
    { "PostProcess.Camera.Exposure.2.ExposureCompensation", 0.0 },
    { "PostProcess.ColorCorrection.GlobalRange.ExposureShift", -2.125 },
    { "PostProcess.ColorCorrection.GlobalRange.Saturation", 1.3333334 },
    { "PostProcess.ColorCorrection.DarkRange.ExposureShift", 0.525 },
    { "PostProcess.ColorCorrection.DarkRange.Saturation", 0.9166667 },
    { "PostProcess.ColorCorrection.Saturation", 0.7258567 },
    { "PostProcess.ColorCorrection.Contrast", 0.93769467 },
    { "PostProcess.ColorCorrection.Pivot", -0.6728972 },
    { "PostProcess.ColorCorrection.Shadows", -4.984424 },
    { "PostProcess.ColorCorrection.Highlights", 7.4766355 },
    { "PostProcess.WhiteTemperature", 10051.402 },
    { "PostProcess.WhiteBalanceTint", -0.12476636 },
    { "PostProcess.Bloom", true },
    { "PostProcess.BloomThreshold", 0.2 },
    { "PostProcess.BloomAmount", 0.1 },
    { "LocalLightSourceIntensity", 0.0 },
}

local M = {}

-- Added on top of the daytime periods when "Lighter shadows" is on: more sky
-- and moon fill and lifted dark tones, so shade is never close to black.
M.LighterShadows = {
    Lighting = {
        { "SkyLight.Intensity", mul = 1.5 },
        { "SkyLight.ScatteringIntensity", mul = 1.3 },
        { "Moon.Intensity", mul = 1.4 },
    },
    Atmosphere = liftShadows(2.0, 0.3, 0.94),
}

-- "Dimmer evening moon": Evening's moon light at 65%, to compare.
M.DimEveningMoon = {
    Lighting = {
        { "Moon.Intensity", mul = 0.65 },
    },
}

M.Periods = {
    -- Cool blue light before sunrise; stars going out, the moon setting in the
    -- west. Like every daytime period, this moves and tints the game's own
    -- physical sky rather than replacing its brightness (fixed values blacked
    -- the scene out).
    dawn = {
        daytime = true,
        exterior = {
            Lighting = concat({
                { "Sun.Pitch", 4.0 },
                { "Sun.Yaw", 88.0 },
                { "Sun.ShadowEnabled", false },
                { "Sun.SunColor", { 0.55, 0.66, 1.0 } },
                { "Sun.UseTemperature", false },
                { "SkyLight.Color", keepBrightness({ 0.50, 0.62, 1.0 }) },
                { "SkyLight.UseTemperature", false },
                { "SkyLight.Intensity", mul = 0.75 },
                { "SkyLight.ScatteringIntensity", mul = 0.75 },
                { "SkyLight.ScatteringSunIntensity", mul = 0.3 },
                { "SkyLight.ScatteringSunColor", { 0.50, 0.64, 1.0 } },
                { "SkyLight.ProcStarsEnabled", true },
                { "SkyLight.ProcStarsAmount", 2.5 },
                { "SkyLight.ProcStarsIntensity", 120.0 },
            }, ourMoon({ pitch = 10.0, yaw = 262.0, intensity = 9000.0, cast = true, color = { 0.82, 0.88, 1.0 }, glare = 0.5 })),
            Atmosphere = concat(exposure(-0.2), saturation(0.9), liftShadows(1.5, 0.2, 0.96)),
        },
        interior = { Atmosphere = concat(exposure(-0.15), saturation(0.95)) },
    },

    -- The Blood Moon sky recoloured gold: a huge pale-gold moon setting in the
    -- west while a low warm sun rises in the east, gold light and haze.
    morning = {
        daytime = true,
        keepGameLight = true,
        exterior = {
            Lighting = concat({
                { "Sun.Pitch", 18.0 },
                { "Sun.Yaw", 100.0 },
                { "Sun.ShadowEnabled", true },
                { "Sun.SunColor", { 1.0, 0.72, 0.38 } },
                { "Sun.UseTemperature", false },
                { "SkyLight.Color", keepBrightness({ 1.0, 0.84, 0.56 }) },
                { "SkyLight.UseTemperature", false },
                { "SkyLight.Intensity", mul = 1.5 },
                -- Act 1's shade is lit by the physical sky's scattered light;
                -- more of it keeps shadows readable with the sun low.
                { "SkyLight.ScatteringIntensity", mul = 1.7 },
                { "SkyLight.ScatteringSunColor", { 1.0, 0.74, 0.34 } },
                { "SkyLight.ProcStarsEnabled", false },
                { "SkyLight.CirrusCloudsColor", { 1.0, 0.84, 0.58 } },
                { "VolumetricCloudSettings.BaseColor", { 1.0, 0.80, 0.52 } },
                { "VolumetricCloudSettings.TopColor", { 1.0, 0.96, 0.88 } },
                { "Fog.FogLayer0.Albedo", { 0.86, 0.68, 0.42 } },
                { "Fog.FogLayer1.Albedo", { 0.92, 0.80, 0.56 } },
            }, ourMoon({
                -- The Earth hangs in the west and lights the ground the sun
                -- leaves in shade, the way the moon does at night.
                earth = true, pitch = 40.0, yaw = 280.0, intensity = 45000.0, cast = true,
                distance = 50000.0, radius = 14000.0, color = { 1.0, 0.86, 0.62 }, glare = 0.8,
            })),
            Atmosphere = concat(exposure(0.3), saturation(1.08), liftShadows(2.5, 0.35, 0.92), {
                { "PostProcess.GodRaysEnabled", true },
                { "PostProcess.GodRaysRayIntensity", 0.35 },
            }),
        },
        interior = { Atmosphere = saturation(1.04) },
    },

    -- The game's own daylight, untouched.
    day = {
        keepGameLight = true,
        exterior = {},
        interior = {},
    },

    -- Evening (was the afternoon setup, chosen in game): a lower, warmer sun on
    -- the game's own sky, with a huge dusk-violet Earth lighting the shade. Act 1
    -- lights its outdoors with a physical sky model, so this only moves and
    -- tints the sun and haze (a low sun turns the sky gold by itself) rather
    -- than forcing a skydome texture and clouds, which blacked the scene out.
    evening = {
        daytime = true,
        keepGameLight = true,
        exterior = {
            Lighting = concat({
                { "Sun.Pitch", 30.0 },
                { "Sun.Yaw", 254.0 },
                { "Sun.ShadowEnabled", true },
                { "Sun.SunColor", { 1.0, 0.80, 0.56 } },
                { "Sun.UseTemperature", false },
                { "SkyLight.Color", keepBrightness({ 1.0, 0.88, 0.74 }) },
                { "SkyLight.UseTemperature", false },
                { "SkyLight.Intensity", mul = 1.6 },
                { "SkyLight.ScatteringIntensity", mul = 1.8 },
                { "SkyLight.ScatteringSunColor", { 1.0, 0.78, 0.50 } },
            }, ourMoon({
                -- Night's moon (Act 1 Night Mode, same size and texture), low in
                -- the east with a cool pale light that fills the shade.
                pitch = 34.0, yaw = 70.0, intensity = 50000.0, cast = true,
                color = { 0.86, 0.88, 1.0 }, glare = 1.0,
            })),
            Atmosphere = concat(exposure(0.3), saturation(1.08), liftShadows(2.5, 0.35, 0.92)),
        },
        interior = {},
    },

    -- Afternoon (was the sunset setup, chosen in game): the sun low over the
    -- horizon, a deep orange sky and haze, cirrus lit
    -- from below, the first stars and our moon rising in the east. Same
    -- approach as the afternoon: the game's own sky, moved and tinted.
    afternoon = {
        daytime = true,
        keepGameLight = true,
        exterior = {
            Lighting = concat({
                { "Sun.Pitch", 6.0 },
                { "Sun.Yaw", 272.0 },
                { "Sun.ShadowEnabled", true },
                { "Sun.SunColor", { 1.0, 0.46, 0.20 } },
                { "Sun.UseTemperature", false },
                { "SkyLight.Color", keepBrightness({ 1.0, 0.66, 0.48 }) },
                { "SkyLight.UseTemperature", false },
                { "SkyLight.Intensity", mul = 1.6 },
                { "SkyLight.ScatteringIntensity", mul = 1.6 },
                { "SkyLight.ScatteringSunIntensity", mul = 0.6 },
                { "SkyLight.ScatteringSunColor", { 1.0, 0.42, 0.16 } },
                { "SkyLight.ProcStarsEnabled", true },
                { "SkyLight.ProcStarsAmount", 1.5 },
                { "SkyLight.ProcStarsIntensity", 60.0 },
                { "SkyLight.CirrusCloudsEnabled", true },
                { "SkyLight.CirrusCloudsAmount", 0.6 },
                { "SkyLight.CirrusCloudsColor", { 1.0, 0.55, 0.35 } },
            }, ourMoon({ pitch = 30.0, yaw = 96.0, intensity = 55000.0, cast = true, color = { 0.94, 0.94, 1.0 }, glare = 0.8 })),
            Atmosphere = concat(exposure(0.3), saturation(1.1), liftShadows(1.5, 0.2, 0.96)),
        },
        interior = { Atmosphere = exposure(-0.2) },
    },

    -- Act 1 Night Mode, with our moon.
    night = {
        night = true,
        exterior = {},
        interior = { Atmosphere = concat(exposure(-0.45), saturation(0.9)) },
    },

    -- Act 1 Night Mode lighting with Act 3 Night Mode's darkness.
    deep = {
        night = true,
        exterior = { Atmosphere = ACT3_DARKNESS },
        interior = { Atmosphere = concat(exposure(-0.7), saturation(0.85)) },
    },

    -- Darker Shadowlands-style near-black night: dim sky, the Earth overhead,
    -- low dark mist. Still lit enough to play.
    deepest = {
        night = true,
        exterior = {
            Lighting = {
                { "Sun.SunIntensity", 0.0 },
                { "SkyLight.Intensity", mul = 0.35 },
                { "SkyLight.ScatteringSunIntensity", mul = 0.3 },
                { "SkyLight.ProcStarsEnabled", true },
                { "SkyLight.ProcStarsAmount", 11.0 },
                { "SkyLight.CirrusCloudsEnabled", false },
                { "Moon.Enabled", true },
                { "Moon.CastLightEnabled", true },
                { "Moon.Intensity", mul = 0.5 },
                { "Moon.Color", { 0.70, 0.80, 1.0 } },
                { "Moon.UseTemperature", false },
                { "Moon.Earthshine", 0.0 },
                { "Moon.MoonGlare", 0.3 },
                { "Moon.AlbedoTexResourceGUID", EARTH },
                { "Moon.NormalTexResourceGUID", EARTH_NORMAL },
                { "Moon.TearsAlbedoTexResourceGUID", ZERO },
                { "Moon.TearsNormalTexResourceGUID", ZERO },
                { "Fog.FogLayer0.Enabled", true },
                { "Fog.FogLayer0.Albedo", { 0.16, 0.19, 0.24 } },
                { "Fog.FogLayer0.Density0", 0.012 },
                { "Fog.FogLayer0.Density1", 0.0015 },
                { "Fog.FogLayer0.Height0", -20.0 },
                { "Fog.FogLayer0.Height1", 120.0 },
            },
            Atmosphere = concat(ACT3_DARKNESS, {
                { "PostProcess.ColorCorrection.GlobalRange.ExposureShift", -2.4 },
                { "PostProcess.ColorCorrection.Saturation", 0.62 },
            }),
        },
        interior = { Atmosphere = concat(exposure(-0.9), saturation(0.8)) },
    },
}

-- Fields taken from Act 1 Night Mode's data when a period starts from night.
-- Only fields known to be writable at runtime and that make the night look.
local LAYER = { "Enabled", "Albedo", "Density0", "Density1", "Height0", "Height1", "NoiseCoverage" }
local EXPOSURE = { "ExposureMin", "ExposureMax", "ExposureCompensation" }

M.NightFields = {
    Lighting = {
        { "Sun", { "SunColor", "SunIntensity", "Yaw", "Pitch", "ShadowEnabled", "Kelvin", "UseTemperature",
            "ShadowObscurity", "SunlightObscurity", "ScatteringIntensityScale", "LocalCoverageScalar", "LocalCoverageEnabled" } },
        { "Moon", { "Enabled", "CastLightEnabled", "Yaw", "Pitch", "Distance", "Radius", "Color", "UseTemperature",
            "Kelvin", "Intensity", "Earthshine", "MoonGlare", "TearsScale", "TearsRotate", "AlbedoTexResourceGUID",
            "NormalTexResourceGUID", "TearsAlbedoTexResourceGUID", "TearsNormalTexResourceGUID" } },
        { "SkyLight", { "Color", "Intensity", "Kelvin", "UseTemperature", "SkydomeTex", "SkydomeEnabled",
            "RotateSkydomeEnabled", "PhysicalModel", "ScatteringIntensity", "ScatteringSunIntensity", "ScatteringSunColor",
            "ScatteringEnabled", "ProcStarsIntensity", "ProcStarsAmount", "ProcStarsShimmer", "ProcStarsSaturation",
            "ProcStarsEnabled", "CirrusCloudsIntensity", "CirrusCloudsAmount", "CirrusCloudsColor", "CirrusCloudsEnabled" } },
        { "VolumetricCloudsSettings", { "Enabled", "Intensity", "AmbientLightFactor", "SunLightFactor", "ShadowFactor",
            "BaseColor", "TopColor", "Density", "DarkOutline" } },
        { "Fog", { "Phase", "RenderDistance" } },
        { "Fog.FogLayer0", LAYER },
        { "Fog.FogLayer1", LAYER },
    },
    Atmosphere = {
        { "", { "LocalLightSourceEnabled", "LocalLightSourceOverrideSettings", "LocalLightSourceIntensity" } },
        { "PostProcess", { "Bloom", "BloomThreshold", "BloomAmount", "GodRaysEnabled", "GodRaysRayIntensity",
            "WhiteTemperature", "WhiteBalanceTint" } },
        { "PostProcess.Camera.Exposure.1", EXPOSURE },
        { "PostProcess.Camera.Exposure.2", EXPOSURE },
        { "PostProcess.ColorCorrection", { "Saturation", "Hue", "Contrast", "Pivot", "Shadows", "Highlights" } },
        { "PostProcess.ColorCorrection.GlobalRange", { "Saturation", "ExposureShift" } },
    },
}

-- Areas without their own Night Mode values use the Main Forest's.
M.NightFallback = {
    Lighting = "cb5ee271-f130-7aa3-3abd-871c03af68a3",   -- LTN_Default_EV13_WLD_Forest_Main_A
    Atmosphere = "0d1d0659-7d73-03d3-1066-8960eb7ffc0e", -- ATM_Default_EV13_WLD_Forest_Main_A
}

return M
