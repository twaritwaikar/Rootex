-- The ether combat's content and tuning (ether_rules.lua). Plain data, no engine calls. Times are seconds.
-- The notes are the beat maps in ether_maps.lua (tools/gen_ether_maps.py). The numbers are the demo's.
local Data = {}

-- in the order of keys 1, 2, 3. track: the instrument it follows unless another is chosen (ether_maps.lua)
Data.skills = {
	{ id = "strike", name = "Strike", need = 8, damage = 60, track = "Drums" },
	{ id = "rage", name = "Rage", need = 16, damage = 120, track = "Guitar", anger = true },
	{ id = "flood", name = "Flood", need = 32, damage = 280, track = "Choir" },
}
-- what the enemy's turn is played on, and what a bar left empty in a skill's track borrows from
Data.fallback = "Drums"

-- which fight can be an ether fight, and its song (ether_maps.lua, game/assets/music/stems/<song>/)
Data.enemies = { warden = { track = "boss" } }

Data.tuning = {
	hp = 100, enemyHp = 700,
	-- a note is met this far either side of its time; a held one may be let go this early
	window = 0.12, holdSlack = 0.2,
	parryMiss = 4,
	-- a skill not filled within this many bars: the enemy strikes first
	patience = 14,
	-- bars of an enemy's turn
	enemyBars = 2,
	-- after a skill fires the enemy answers from the first bar at least this far off
	ready = 1.7,
	fervor = { bar = 5, miss = 4, enemyBar = 4, full = 100, damage = 20, back = 40 },
	-- notes of a bar are set down this long before it starts
	feed = 2.7,
	-- the song starts this long before the first bar, which is one of `first` + `step` * 0..count-1
	leadIn = 2.6, first = 8, step = 4, count = 8,
	-- an angry bar has at least a note on these half-beats
	angry = { 0, 2, 3, 4, 6, 7 },
	-- a skill's blow lands this long after it fires
	land = 0.35,
	-- difficulty: the grid notes land on, in steps to a beat
	levels = { { name = "Easy", note = "1/4", per = 1 }, { name = "Normal", note = "1/8", per = 2 },
		{ name = "Hard", note = "1/16", per = 4 }, { name = "Expert", note = "1/32", per = 8 } },
}

-- the levels of the stems (the instrument followed, every other), the time constant of the change between
-- turns, and the master which keeps their loudest sum on the boss track (1.18) under full scale
Data.mix = { lead = 1.35, rest = 0.45, ease = 0.25, master = 0.75 }

return Data
