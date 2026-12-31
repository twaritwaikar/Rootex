-- The beat patterns of the rhythm fight: every note the player is asked for. Data only (a returned table of
-- literals), so that an editor can read and write it; battle/rhythm.lua reads it when a fight starts.
--
-- Beats are counted on the music's beat grid (beatmaps.lua), whole numbers or halves, rising. On a track
-- faster than 167 BPM every count is doubled.
--
-- moves[skill id]: a move of the player's.
--   notes    the wind-up: { beat =, key = }. key is "left" (A, the kick), "down" (S, the snare), "right" (D)
--            or "up" (W). Beat 0 is the first beat at least the move's lead (1.1 s) after it is chosen,
--            or up to two beats later, where more of the notes fall on a drum hit (left the kick, down
--            the snare).
--   connect  the beats of the parry note(s) on which the blows land, one for each of the skill's hits,
--            all after the last note, two beats or more apart.
--   tracks   optional: { ["game/assets/music/boss.wav"] = { notes = ..., connect = ... } }, which
--            replaces notes and connect while that track plays.
--
-- attacks[attack id]: an enemy's attack, parries only.
--   connect  the beats of its blows, the first 0: the first beat at or after the time of the attack's
--            first hit in data.lua. One for each hit, two beats or more apart.
--   tracks   optional, as above.
--
-- keys: the order in which fights allow them. limits[chapter]: how many of them a regular fight and a boss
-- fight use. A note whose key is not allowed is played as fold[key] (which must be among the first two).
return {
	version = 1,
	keys = { "left", "down", "right", "up" },
	limits = {
		{ regular = 2, boss = 3 },
		{ regular = 2, boss = 3 },
		{ regular = 3, boss = 4 },
		{ regular = 3, boss = 4 },
	},
	fold = { right = "down", up = "left" },
	moves = {
		strike = {
			notes = {
				{ beat = 0, key = "left" }, { beat = 1, key = "down" },
				{ beat = 3, key = "left" }, { beat = 4, key = "down" },
			},
			connect = { 5 },
		},
		ambush = {
			notes = {
				{ beat = 0, key = "down" }, { beat = 1, key = "left" },
				{ beat = 3, key = "down" }, { beat = 4, key = "left" },
			},
			connect = { 5 },
		},
		veil = {
			notes = {
				{ beat = 0, key = "left" }, { beat = 1, key = "left" }, { beat = 2, key = "down" },
				{ beat = 4, key = "left" }, { beat = 5, key = "left" }, { beat = 6, key = "down" },
			},
			connect = { 7 },
		},
		blood_thorn = {
			notes = {
				{ beat = 0, key = "left" }, { beat = 1, key = "down" }, { beat = 2, key = "right" },
				{ beat = 4, key = "left" }, { beat = 5, key = "down" }, { beat = 6, key = "up" },
			},
			connect = { 7, 9 },
		},
		umbral_fang = {
			notes = {
				{ beat = 0, key = "left" }, { beat = 1, key = "down" }, { beat = 2, key = "right" }, { beat = 3, key = "left" },
				{ beat = 5, key = "left" }, { beat = 6, key = "down" }, { beat = 7, key = "up" }, { beat = 8, key = "left" },
			},
			connect = { 9 },
		},
		snuff = {
			notes = {
				{ beat = 0, key = "down" }, { beat = 1, key = "down" }, { beat = 2, key = "left" }, { beat = 3, key = "right" },
				{ beat = 5, key = "down" }, { beat = 6, key = "down" }, { beat = 7, key = "left" }, { beat = 8, key = "up" },
			},
			connect = { 9 },
		},
		eclipse = {
			notes = {
				{ beat = 0, key = "left" }, { beat = 1, key = "left" }, { beat = 2, key = "down" },
				{ beat = 4, key = "left" }, { beat = 5, key = "left" }, { beat = 6, key = "right" },
				{ beat = 8, key = "left" }, { beat = 9, key = "left" }, { beat = 10, key = "down" },
				{ beat = 12, key = "left" }, { beat = 13, key = "left" }, { beat = 14, key = "up" },
			},
			connect = { 15 },
		},
	},
	attacks = {
		quick_pair = { connect = { 0, 2 } },
		late_pair = { connect = { 0, 3 } },
		heavy = { connect = { 0 } },
		feint_heavy = { connect = { 0 } },
		rhythm = { connect = { 0, 2, 4 } },
		ward_slam = { connect = { 0 } },
		ward_pulse = { connect = { 0, 2 } },
		ward_nova = { connect = { 0, 2, 4 } },
		hex_volley = { connect = { 0, 2, 4 } },
		lamp_lance = { connect = { 0 } },
		starfall = { connect = { 0, 2, 4, 6 } },
		yard_combo = { connect = { 0, 2, 4 } },
		riposte = { connect = { 0, 2 } },
		diamond_ray = { connect = { 0 } },
		mind_shards = { connect = { 0, 2, 4, 6 } },
		false_dream = { connect = { 0, 2 } },
	},
}
