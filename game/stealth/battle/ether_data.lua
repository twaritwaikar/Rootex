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

-- The hype meter in the ether fight: everything it is worth here. Below the top, a level deals what data.lua's
-- multipliers say and is climbed by its steps; the top one, ETHEREAL, is a stage of its own. A high meter is a
-- risk as well: a parry let through costs more (rounded to whole HP; the Fervor is not touched by it)
Data.meter = {
	-- the top is only for flawless play: this many perfect notes with no note or parry missed among them (data.lua's
	-- steps add up to as many)
	flawless = 28,
	-- A miss (a note, or a parry) at the top drops to the level below. Lower down it drains `drain` of the bar of
	-- the level, which the meter shows; a level is lost only by a miss which would take the bar more than `grace`
	-- past empty, and the bar of the level below is then `refill` full. A hit of any kind forgives what is past
	-- empty. So four misses in a row empty a full bar, the next loses the level, and one alone never does
	drain = 0.3, grace = 0.3, refill = 0.5,
	-- damage dealt at the top: this many times that of the level below it
	damage = 1.5,
	-- a missed parry at the bottom level, at the level below the top (rising evenly between), and at the top
	parryMiss = 4, parryMissHigh = 5.5, parryMissTop = 8,
	-- how hard a note lands on screen and in the ears, 0 to 1: rising to `punch` below the top, all of it there
	punch = 0.55,
}

Data.tuning = {
	hp = 100, enemyHp = 700,
	-- a note is met this far either side of its time; a held one may be let go this early
	window = 0.12, holdSlack = 0.2,
	-- and this close it is a perfect one, which the hype meter counts (the drum fights' window: rhythm.lua)
	perfect = 0.05,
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
