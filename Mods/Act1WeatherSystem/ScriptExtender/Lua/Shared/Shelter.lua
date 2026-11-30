-- Is this spot outside?
--
-- Uses the game's own lighting/atmosphere zones (Data/Shelter.lua): the boxes
-- and prisms Larian placed so the look changes when you walk into a building,
-- cave or dungeon. Each zone is classed by Data/Areas.lua. The smallest zone
-- containing the spot decides, so a room inside a big outdoor area counts as
-- indoors. Spots in no zone are outdoors. Hand-made fixes (Data/ShelterFixes.lua)
-- win over everything.

local Data = Ext.Require("Data/Shelter.lua")
local Fixes = Ext.Require("Data/ShelterFixes.lua")

local M = {}

-- Regions this mod's weather covers; everything else is left alone.
M.REGIONS = { WLD_Main_A = true, CRE_Main_A = true }

-- Polygon prisms start at their base point; allow standing slightly below it.
local POLY_BELOW = 2.0

local zones = {}
local factor = Data.HalfExtents == false and 0.5 or 1.0

for _, z in ipairs(Data.Zones or {}) do
    local zone = { region = z.r, class = z.c, name = z.n, p = z.p, m = z.m }
    local radius = 0
    if z.e then
        zone.e = { z.e[1] * factor, z.e[2] * factor, z.e[3] * factor }
        radius = math.sqrt(zone.e[1] ^ 2 + zone.e[2] ^ 2 + zone.e[3] ^ 2)
    else
        zone.h = z.h
        zone.poly = z.poly
        for i = 1, #z.poly, 2 do
            radius = math.max(radius, math.sqrt(z.poly[i] ^ 2 + z.poly[i + 1] ^ 2))
        end
        radius = math.sqrt(radius ^ 2 + (z.h + POLY_BELOW) ^ 2)
    end
    zone.radius2 = (radius + 0.5) ^ 2
    zones[#zones + 1] = zone
end

local function toLocal(zone, x, y, z)
    local dx, dy, dz = x - zone.p[1], y - zone.p[2], z - zone.p[3]
    local m = zone.m
    return m[1] * dx + m[2] * dy + m[3] * dz,
        m[4] * dx + m[5] * dy + m[6] * dz,
        m[7] * dx + m[8] * dy + m[9] * dz
end

local function insidePolygon(poly, px, pz)
    local inside = false
    local count = #poly // 2
    local j = count
    for i = 1, count do
        local xi, zi = poly[2 * i - 1], poly[2 * i]
        local xj, zj = poly[2 * j - 1], poly[2 * j]
        if ((zi > pz) ~= (zj > pz)) and (px < (xj - xi) * (pz - zi) / (zj - zi) + xi) then
            inside = not inside
        end
        j = i
    end
    return inside
end

function M.Contains(zone, x, y, z)
    local dx, dy, dz = x - zone.p[1], y - zone.p[2], z - zone.p[3]
    if dx * dx + dy * dy + dz * dz > zone.radius2 then
        return false
    end
    local lx, ly, lz = toLocal(zone, x, y, z)
    if zone.e then
        return math.abs(lx) <= zone.e[1] and math.abs(ly) <= zone.e[2] and math.abs(lz) <= zone.e[3]
    end
    return ly >= -POLY_BELOW and ly <= zone.h and insidePolygon(zone.poly, lx, lz)
end

-- Returns "outside", "inside" or "skip" (a scene the weather leaves alone),
-- plus the name of the deciding zone (or nil).
function M.Classify(region, x, y, z)
    if not M.REGIONS[region] then
        return "skip", nil
    end
    for _, fix in ipairs(Fixes.Spots or {}) do
        if (fix.region == nil or fix.region == region) then
            local dx, dy, dz = x - fix[1], y - fix[2], z - fix[3]
            if dx * dx + dy * dy + dz * dz <= fix[4] * fix[4] then
                return fix[5] == "inside" and "inside" or "outside", "fix: " .. tostring(fix.note or "spot")
            end
        end
    end
    for _, zone in ipairs(zones) do
        if zone.region == region and M.Contains(zone, x, y, z) then
            if zone.class == "interior" then
                return "inside", zone.name
            elseif zone.class == "skip" then
                return "skip", zone.name
            end
            return "outside", zone.name
        end
    end
    return "outside", nil
end

function M.IsOutside(region, x, y, z)
    return M.Classify(region, x, y, z) == "outside"
end

-- Every zone containing the spot, smallest first (for "Where am I?").
function M.Explain(region, x, y, z)
    local out = {}
    for _, zone in ipairs(zones) do
        if zone.region == region and M.Contains(zone, x, y, z) then
            local lx, ly, lz = toLocal(zone, x, y, z)
            out[#out + 1] = string.format("%s (%s, local %.1f/%.1f/%.1f%s)", zone.name, zone.class, lx, ly, lz,
                zone.e and string.format(" of %.1f/%.1f/%.1f", zone.e[1], zone.e[2], zone.e[3]) or
                string.format(", height %.1f", zone.h))
        end
    end
    return out
end

M.ZoneCount = #zones

return M
