-- Where each chapter's fights are staged.
--
--   x, z   the point midway between the fighters
--   face   the way the hero faces: "n" (-z), "s", "e" (+x) or "w"
--   room   metres clear on the camera's side (the hero's right, so the hero is framed on the left); wider shots are drawn in to fit
--
-- The numbered entries are the chapter's combat hubs, set in levels/chN_*.py ("hubs"): every fight with
-- a warden is staged in the nearest one, one in sight of where it started if possible, and afterwards
-- the two are put back where they were. `boss` is the spot of the chapter's boss, used only where it has
-- no stage of its own. Turn on "Show combat spots" in the debug panel (F1) to see them.
local function chapter(name, boss)
	local list = { boss = boss }
	for i, hub in ipairs(dofile("game/stealth/scripts/levels/" .. name .. ".lua").hubs) do
		list[i] = hub
	end
	return list
end

return {
	raid = chapter("raid", { x = -1.5, z = -18.5, face = "e", room = 3.0 }),
	study = chapter("study", { x = 0.0, z = -15.0, face = "w", room = 3.0 }),
	ch3_weak_island = chapter("ch3_weak_island", { x = 0.5, z = -14.5, face = "e", room = 3.0 }),
	ch4_diamond = chapter("ch4_diamond", { x = -1.0, z = -15.5, face = "w", room = 4.6 }),
}
