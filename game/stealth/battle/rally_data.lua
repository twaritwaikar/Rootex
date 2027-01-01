-- The rally combat's content and tuning (rally_rules.lua). Plain data, no engine calls. Times are seconds.
-- The numbers are the playable demo's; what the enemy plays is rally_charts.lua (tools/gen_rally_charts.py).
local here = debug and debug.getinfo(1, "S").source:match("^@(.*[/\\])")
local Ether = dofile((here or "game/stealth/battle/") .. "ether_data.lua")

local Data = {}

-- lines: 0 down, 1 left, 2 right, 3 up
-- rows: the lines in play. gap: closest blows. answers: how often a return is thrown back. quick: beats taken off
-- a return's flight for each exchange. twin, heavy: every so many blows
Data.levels = {
	{ name = "Novice", rows = { 0 }, gap = 0.8, answers = 0.25, quick = 0, twin = 0, heavy = 0 },
	{ name = "Duelist", rows = { 0, 3 }, gap = 0.55, answers = 0.5, quick = 0.25, twin = 0, heavy = 0 },
	{ name = "Magus", rows = { 0, 1, 2, 3 }, gap = 0.4, answers = 0.6, quick = 0.25, twin = 0, heavy = 5 },
	{ name = "Warden", rows = { 0, 1, 2, 3 }, gap = 0.35, answers = 0.75, quick = 0.3, twin = 3, heavy = 5 },
}

-- in the order of the keys A W D S Space (pad: LB RB LT RT and d-pad down). need: perfect parries, while held,
-- to fill it. attack: damage thrown at the enemy, and how often it can be thrown back (scaled by the level)
Data.skills = {
	{ id = "fire", name = "Fire", need = 5, attack = 30, reflect = 0.35, desc = "30 damage" },
	{ id = "lightning", name = "Lightning", need = 10, attack = 70, reflect = 0.25, desc = "70 damage" },
	{ id = "ward", name = "Ward", need = 3, blows = 3, desc = "stops 3 blows" },
	{ id = "mend", name = "Mend", need = 4, heal = 50, desc = "heal 50" },
	{ id = "drain", name = "Drain", need = 4, attack = 15, reflect = 0.35, heal = 20, desc = "15 damage, heal 20" },
}

-- which fight can be a rally fight, and its song (rally_charts.lua, game/assets/music/<song>.wav)
Data.enemies = { warden = { track = "boss" } }

-- the instruments the enemy may follow, in the order ties are settled
Data.instruments = { "drums", "guitar", "bass", "synth", "piano", "choir" }

Data.tuning = {
	hp = 200, enemyHp = 200,
	-- a blow, and a heavy one; each exchange of a rally adds `rally`
	blow = 6, heavy = 12, rally = 4,
	-- how long a blow flies
	flight = 1.6,
	-- a press this close to a blow is about it (it says early or late); only this close sends it back
	window = 0.14, perfect = 0.07,
	-- one press also sends back whatever else arrives on that line this close to the blow it met
	together = 0.05,
	-- the chance of a return drops this much with each exchange
	tire = 0.07,
	-- attacks of at most this many blows (twins on top)
	most = 6,
	-- a hit cuts every meter to this share
	shaken = 0.75,
	-- a return takes two beats, never less than one
	back = 2, fastest = 1,
}

-- The hype meter, by the ether fight's rules (ether_data.lua's meter: what a miss does, the top's damage and
-- how much harder a parry let through costs) with its own climb, as blows are much sparser than notes. The
-- meter counts perfect parries; ETHEREAL takes `flawless` of them with no blow let through, which the steps add
-- up to. Keep steps and flawless in step.
Data.meter = setmetatable({ flawless = 12, steps = { 2, 2, 2, 2, 2, 1, 1 } }, { __index = Ether.meter })

-- the song's mix: the whole of it, the kick alone lifted by a peaking filter (Hz, Q, dB), and the level which
-- leaves room for that (the lifted boss track peaks at 1.84 times the master: at 0.54 nothing clips)
Data.mix = { master = 0.54, kick = { frequency = 60, q = 1, gain = 7 } }

return Data
