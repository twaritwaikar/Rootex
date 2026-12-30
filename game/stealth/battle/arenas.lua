-- Where each chapter's fights are staged: hand-placed spots with room for the fighters and the cameras.
--
--   x, z   the point midway between the fighters
--   face   the way the hero faces: "n" (-z), "s", "e" (+x) or "w"
--   room   metres clear on the camera's side (the hero's right, so the hero is framed on the left); wider shots are drawn in to fit
--
-- The fight takes the spot nearest to where it started, one in sight of there if possible. `boss` is
-- the spot of the chapter's boss. A spot wants, clear of everything, 2.9 m behind the middle to 2.6 m
-- ahead and 1.1 m to each side, and clear of anything tall out to 4.6 m behind and `room` across.
-- Turn on "Show combat spots" in the debug panel (F1) to see them.
return {
	raid = {
		boss = { x = -1.5, z = -18.5, face = "e", room = 3.0 },
		{ x = 5.0, z = 2.5, face = "s", room = 6.3 },
		{ x = 1.0, z = -12.5, face = "s", room = 4.3 },
		{ x = -6.5, z = 11.5, face = "e", room = 7.4 },
		{ x = 7.0, z = 12.0, face = "n", room = 7.4 },
		{ x = -6.5, z = -3.5, face = "s", room = 3.0 },
		{ x = 10.5, z = -17.5, face = "e", room = 6.0 },
		{ x = 2.0, z = -5.0, face = "w", room = 4.2 },
		{ x = -2.0, z = -12.5, face = "e", room = 5.2 },
	},
	study = {
		boss = { x = 0.0, z = -15.0, face = "w", room = 3.0 },
		{ x = 2.0, z = -3.5, face = "n", room = 7.4 },
		{ x = 3.5, z = -1.0, face = "w", room = 5.0 },
		{ x = -8.5, z = -3.0, face = "w", room = 3.1 },
		{ x = 9.0, z = 8.5, face = "e", room = 3.4 },
		{ x = 9.0, z = -15.0, face = "w", room = 4.0 },
		{ x = -8.5, z = 14.0, face = "e", room = 5.0 },
		{ x = -10.5, z = -15.0, face = "w", room = 4.0 },
	},
	ch3_weak_island = {
		boss = { x = 0.5, z = -14.5, face = "e", room = 3.0 },
		{ x = 0.5, z = -6.0, face = "w", room = 4.5 },
		{ x = -9.5, z = 7.5, face = "e", room = 4.8 },
		{ x = 1.0, z = 4.0, face = "s", room = 6.4 },
		{ x = 9.5, z = -7.0, face = "w", room = 4.4 },
		{ x = 10.0, z = -7.0, face = "w", room = 4.5 },
		{ x = -8.5, z = -14.5, face = "w", room = 5.5 },
		{ x = 11.5, z = 15.0, face = "e", room = 5.0 },
	},
	ch4_diamond = {
		boss = { x = -1.0, z = -15.5, face = "w", room = 4.6 },
		{ x = -1.5, z = 1.5, face = "e", room = 4.8 },
		{ x = 12.5, z = 5.5, face = "n", room = 3.8 },
		{ x = -13.5, z = 6.0, face = "w", room = 3.3 },
		{ x = 1.5, z = 8.5, face = "n", room = 6.0 },
		{ x = -12.0, z = -12.0, face = "s", room = 5.8 },
		{ x = 12.0, z = -12.0, face = "e", room = 3.0 },
		{ x = -12.5, z = 16.0, face = "e", room = 7.4 },
		{ x = 0.5, z = -16.0, face = "w", room = 4.1 },
	},
}
