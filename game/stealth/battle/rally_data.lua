-- The rally combat's content and tuning (rally_rules.lua). Plain data, no engine calls. Times are seconds.
-- The numbers are the playable demo's; what the enemy plays is rally_charts.lua (tools/gen_rally_charts.py).
local Data = {}

-- lines: 0 down, 3 up (two at most)
-- rows: the lines in play. gap: closest blows. answers: how often a return is thrown back. quick: beats taken off
-- a return's flight for each exchange. twin, heavy: every so many blows
Data.levels = {
	{ name = "Novice", rows = { 0 }, gap = 0.8, answers = 0.25, quick = 0, twin = 0, heavy = 0 },
	{ name = "Duelist", rows = { 0, 3 }, gap = 0.55, answers = 0.5, quick = 0.25, twin = 0, heavy = 0 },
	{ name = "Magus", rows = { 0, 3 }, gap = 0.4, answers = 0.6, quick = 0.25, twin = 0, heavy = 5 },
	{ name = "Warden", rows = { 0, 3 }, gap = 0.35, answers = 0.75, quick = 0.3, twin = 3, heavy = 5 },
}

-- in the order of the list, top to bottom: one is always chosen (W/A up, S/D down; pad: the bumpers or the
-- d-pad). cost: the ether a cast takes. attack: damage thrown at the enemy, and how often it can be thrown back
-- (scaled by the level). attack, heal and blows are a perfect cast's: a good one gives tuning's `good` share of them
Data.skills = {
	{ id = "fire", name = "Fire", cost = 5, attack = 30, reflect = 0.35, desc = "30 damage" },
	{ id = "lightning", name = "Lightning", cost = 10, attack = 70, reflect = 0.25, desc = "70 damage" },
	{ id = "ward", name = "Ward", cost = 3, blows = 3, desc = "stops 3 blows" },
	{ id = "mend", name = "Mend", cost = 4, heal = 50, desc = "heal 50" },
	{ id = "drain", name = "Drain", cost = 4, attack = 15, reflect = 0.35, heal = 20, desc = "15 damage, heal 20" },
}

-- the skill rows still draw a segment for each of `need` (until they are redrawn to show costs)
for _, skill in ipairs(Data.skills) do
	skill.need = skill.cost
end

-- the instruments the enemy may follow, in the order ties are settled
Data.instruments = { "drums", "guitar", "bass", "synth", "piano", "choir" }

Data.tuning = {
	-- the player's health (the enemies' are data.lua's)
	hp = 300,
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
	-- a hit cuts the ether to this share
	shaken = 0.75,
	-- the ether meter: what it holds. A parry and a ghost note played give one
	ether = 10,
	-- a cast this close to a beat is perfect, this close good, further off a miss
	castPerfect = 0.07, castGood = 0.14,
	-- the share of a skill a good cast gives
	good = 0.6,
	-- a return takes two beats, never less than one
	back = 2, fastest = 1,
}

-- The hype meter (hype.lua; its levels' steps and multipliers are data.lua's). The meter counts perfect parries;
-- ETHEREAL takes `flawless` of them with no blow let through, which data.lua's steps add up to: keep them in step.
Data.meter = {
	flawless = 12,
	-- A miss at the top drops to the level below. Lower down it drains `drain` of the level's bar, and a level is
	-- lost only by a miss which would take the bar more than `grace` past empty; the bar of the level below is
	-- then `refill` full
	drain = 0.3, grace = 0.3, refill = 0.5,
	-- damage dealt at the top: this many times that of the level below it
	damage = 1.5,
	-- what a blow let through costs, as a multiple of `parryMiss`: at the bottom level, at the level below the top
	-- (rising evenly between), and at the top
	parryMiss = 4, parryMissHigh = 5.5, parryMissTop = 8,
	-- how hard a blow lands on screen and in the ears, 0 to 1: rising to `punch` below the top, all of it there
	punch = 0.55,
}

-- the song's mix: the whole of it, the kick alone lifted by a peaking filter (Hz, Q, dB), and the level which
-- leaves room for that (the lifted boss track peaks at 1.84 times the master: at 0.54 nothing clips)
Data.mix = { master = 0.54, kick = { frequency = 60, q = 1, gain = 7 } }

return Data
