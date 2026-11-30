-- Hand-made fixes for spots the game's zones get wrong (Shared/Shelter.lua).
--
-- Stand on the spot in game, press "Where am I?" in the settings menu, and
-- copy the position it shows. Each entry is
--   { x, y, z, radius in metres, "inside" or "outside", note = "what it is" }
-- and may add region = "WLD_Main_A" to limit it to one region.
-- Example (a covered bridge that should stay dry):
--   { 120.5, 18.2, 340.0, 6, "inside", note = "covered bridge" },

local M = {
    Spots = {
    },
}

return M
