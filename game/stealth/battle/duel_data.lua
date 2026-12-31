-- The instrument duel's content and tuning (duel_rules.lua). Plain data, no engine calls. Times are
-- seconds. The notes themselves are in duel_charts.lua, written by tools/gen_duel_charts.py.
local Data = {}

-- A turn: each step is one two-bar slice of the track
Data.turn = { "choose", "listen", "echo", "attack", "attack" }

Data.tuning = {
	player = { hp = 100, startAp = 3, maxAp = 6, apPerTurn = 1, apPerEcho = 1 },
	-- a note is met this far either side of its time; a held one may be let go this early
	hit = 0.12, holdSlack = 0.18,
	-- damage is times 1 + bonus for every `step` notes in a row, `most` times at the most
	streak = { step = 8, bonus = 0.25, most = 3 },
	-- the hype meter shows that run: a level for every `notes` in a row, so two levels to each step of the
	-- damage above, and METRONOME from 28. A miss drops to the bottom, as in the other fight
	hype = { notes = 4, levels = 8 },
	-- a note met this close is shown as PERFECT (it counts the same)
	perfect = 0.05,
	openFactor = 2,   -- Umbral Fang on an open enemy
	guardFactor = 0.2, -- what gets through a guard, of skills which don't break it
	heavyExtra = 14,  -- what a heavy blow does even if echoed, without Veil
	chargeExtra = 22, -- a charge which Snuff did not stop
	chargeShare = 0.5, -- of Snuff's notes, to stop it
	-- a phrase the player plays (the echo, and the attack's two slices together) ends on a click: the spell
	-- is finished and lands. It is on beat `beat` of the slice's `of`; notes of the chart from `clear`
	-- seconds before it make way
	closing = { beat = 7, of = 8, clear = 0.2 },
	-- the first turn begins this long after the fight does, and each slice is told this long before it starts
	lead = 1.2, ahead = 1.2,
	-- the volumes of the featured stem and of the others: one steady balance in every step, which nothing
	-- changes (no lift on a hit, no ducking). tools/gen_duel_charts.py measures the loudest sum
	gains = { 0.8, 0.6 },
	-- the loudest sum is kept under this share of full scale: there is no limiter
	ceiling = 0.97,
}

-- In the order of the menu. on: the stem which plays it. wind: seconds before its blow lands that the
-- character starts it
Data.skills = {
	{ id = "strike", name = "Strike", on = "drums", cost = 0, damage = 30, wind = 0.75, breaksGuard = true,
		desc = "Drums. Gets through a guard." },
	{ id = "blood_thorn", name = "Blood Thorn", on = "bass", cost = 2, damage = 52, wind = 0.8, breaksGuard = true,
		desc = "Bass. Gets through a guard." },
	{ id = "umbral_fang", name = "Umbral Fang", on = "guitar", cost = 3, damage = 70, wind = 1.0,
		desc = "Guitar. Double on an open enemy." },
	{ id = "snuff", name = "Snuff", on = "other", cost = 2, damage = 28, wind = 0.9, stopsCharge = true,
		desc = "Synth. Stops a charge." },
	{ id = "veil", name = "Veil", on = "vocals", cost = 2, damage = 0, heal = 30, wind = 0.8, blocksHeavy = true,
		desc = "Vocals. Heals, blocks a heavy blow." },
}
-- What plays while attacking with no skill chosen
Data.brace = "drums"

Data.tags = {
	hit = { "", "Echo it to stay safe." },
	heavy = { "HEAVY", "Hurts even if echoed, unless you Veil." },
	open = { "OPEN", "Umbral Fang hits double." },
	guard = { "GUARDED", "Only Strike or Blood Thorn get through." },
	charge = { "CHARGING", "Snuff it, or take the blast." },
}

-- Keyed by the ids of data.lua's enemies; any other enemy is fought the usual way. track: the music
-- whose stems are played (duel_charts.lua). A move: on = the stem, slice = which of its slices, anim =
-- the attack of data.lua it is staged as (none: it stands where it is)
Data.enemies = {
	warden = { track = "boss", hp = 340, moves = {
		{ name = "Lantern Cleave", tag = "heavy", on = "bass", slice = 1, damage = 30, anim = "heavy" },
		{ name = "False Dawn", tag = "hit", on = "drums", slice = 3, damage = 28, anim = "feint_heavy" },
		{ name = "Iron Guard", tag = "guard", on = "bass", slice = 2, damage = 22 },
		{ name = "Raising the Lantern", tag = "open", on = "vocals", slice = 2, damage = 18 },
	} },
	balthazar = { track = "boss_final", hp = 560, moves = {
		{ name = "Diamond Ray", tag = "heavy", on = "bass", slice = 1, damage = 40, anim = "diamond_ray" },
		{ name = "Mind Shards", tag = "hit", on = "drums", slice = 1, damage = 32, anim = "mind_shards" },
		{ name = "False Dream", tag = "charge", on = "vocals", slice = 2, damage = 30, anim = "false_dream" },
	} },
}

return Data
