-- Where each chapter's fights are staged: hand-placed spots with room for the fighters and the cameras.
--
--   x, z   the point midway between the fighters
--   face   the way the hero faces: "n" (-z), "s", "e" (+x) or "w"
--   side   1: the camera is on the hero's right, -1: on their left
--   room   metres clear on the camera's side; wider shots are drawn in to fit
--
-- The fight takes the spot nearest to where it started, one in sight of there if possible. `boss` is
-- the spot of the chapter's boss. A spot wants, clear of everything, 2.9 m behind the middle to 2.6 m
-- ahead and 1.1 m to each side, and clear of anything tall out to 4.6 m behind and `room` across.
-- Turn on "Show combat spots" in the debug panel (F1) to see them.
return {
	raid = {
		boss = { x = -0.5, z = -17.5, face = "w", side = -1, room = 7.4 },
		{ x = 5.0, z = 0.5, face = "n", side = -1, room = 7.4 },
		{ x = 1.5, z = -12.5, face = "e", side = -1, room = 6.4 },
		{ x = -6.5, z = 11.5, face = "e", side = 1, room = 7.4 },
		{ x = 7.0, z = 12.0, face = "n", side = 1, room = 7.4 },
		{ x = -6.5, z = -3.5, face = "n", side = -1, room = 7.4 },
		{ x = 9.5, z = -17.5, face = "w", side = -1, room = 5.8 },
		{ x = 2.0, z = -5.0, face = "w", side = 1, room = 4.2 },
		{ x = -2.0, z = -12.5, face = "e", side = 1, room = 5.2 },
	},
	study = {
		boss = { x = 0.0, z = -15.0, face = "w", side = 1, room = 3.0 },
		{ x = 2.0, z = -3.5, face = "n", side = 1, room = 7.4 },
		{ x = 3.5, z = -1.0, face = "w", side = 1, room = 5.0 },
		{ x = -8.5, z = -2.5, face = "e", side = -1, room = 3.4 },
		{ x = 9.0, z = 8.5, face = "e", side = 1, room = 3.4 },
		{ x = 9.0, z = -15.0, face = "w", side = 1, room = 4.0 },
		{ x = -8.5, z = 14.0, face = "e", side = 1, room = 5.0 },
		{ x = -8.5, z = -15.0, face = "e", side = -1, room = 4.0 },
	},
	ch3_weak_island = {
		boss = { x = 0.0, z = -13.0, face = "e", side = -1, room = 5.8 },
		{ x = 2.5, z = -6.0, face = "e", side = -1, room = 4.4 },
		{ x = -9.5, z = 7.5, face = "e", side = 1, room = 4.8 },
		{ x = 1.0, z = 4.0, face = "s", side = 1, room = 6.4 },
		{ x = 9.5, z = -7.0, face = "w", side = 1, room = 4.4 },
		{ x = 11.5, z = -7.0, face = "e", side = -1, room = 4.4 },
		{ x = -6.5, z = -14.5, face = "e", side = -1, room = 5.4 },
		{ x = 11.5, z = 15.0, face = "e", side = 1, room = 5.0 },
	},
	ch4_diamond = {
		boss = { x = 0.0, z = -15.5, face = "e", side = -1, room = 4.6 },
		{ x = -1.0, z = 1.5, face = "n", side = -1, room = 6.4 },
		{ x = 12.5, z = 5.5, face = "s", side = -1, room = 5.4 },
		{ x = -12.5, z = 6.0, face = "e", side = -1, room = 6.2 },
		{ x = 1.5, z = 10.5, face = "s", side = -1, room = 5.8 },
		{ x = -12.0, z = -12.0, face = "s", side = 1, room = 5.8 },
		{ x = 12.0, z = -12.0, face = "s", side = -1, room = 5.8 },
		{ x = -12.5, z = 16.0, face = "e", side = 1, room = 7.4 },
		{ x = 2.0, z = -16.0, face = "e", side = -1, room = 5.0 },
	},
}
