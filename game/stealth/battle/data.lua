-- Battle content and tuning. Plain data, no engine calls. Loaded with dofile and handed to
-- Rules.new. Times are seconds of battle clock.
local Data = {}

Data.tuning = {
	player = {
		hp = 120, hpPerLevel = 18, damagePerLevel = 0.10,
		maxAp = 6, startAp = 2, apPerTurn = 1, apPerParry = 1,
	},
	maxLevel = 10,
	xpBase = 60, xpStep = 40, -- xp needed for level n -> n+1 = xpBase + (n - 1) * xpStep
	-- Against an enemy's keys, seconds before and after the note: its own key dodges, the parry button
	-- parries (harder to time, and a move parried whole is countered)
	dodge = { early = 0.18, late = 0.07 },
	parry = { early = 0.09, late = 0.04 },
	veilDodgeScale = 1.5, -- both windows during the attack after Veil
	-- seconds a note of a melee blow is in sight before it is due: it appears close to the player's
	-- face, where a spell's notes travel the whole lane
	meleeSight = 0.65, magicSight = 1.7,
	brokenBonus = 1.5,
	counter = { damage = 22, breakPower = 30 },
	introSeconds = 1.2,
	turnGap = 0.35, -- pause between turns
	brokenSkipSeconds = 0.9,
	phaseSeconds = 1.6,
}

-- element: a hit on a weakness fills the Break gauge by breakPower and deals weakBonus damage
Data.weakBonus = 1.25

-- windup: action start to first impact; gap: between impacts
Data.skills = {
	strike = { name = "Strike", element = "steel", cost = 0, apGain = 1, damage = 18, breakPower = 34,
		windup = 0.75, hits = 1, recover = 0.5, camera = "over_shoulder", target = "enemy" },
	umbral_fang = { name = "Umbral Fang", element = "shadow", cost = 3, damage = 46, breakPower = 60,
		windup = 1.0, hits = 1, recover = 0.7, camera = "close_up", target = "enemy" },
	veil = { name = "Veil", cost = 2, heal = 34, windup = 0.8, hits = 1, recover = 0.5,
		camera = "close_up", target = "self" },
	snuff = { name = "Snuff", element = "void", cost = 3, damage = 10, breakPower = 40, stun = true,
		windup = 0.9, hits = 1, recover = 0.6, camera = "close_up", target = "enemy" },
	blood_thorn = { name = "Blood Thorn", element = "blood", cost = 2, damage = 16, breakPower = 30,
		windup = 0.8, hits = 2, recover = 0.6, camera = "close_up", target = "enemy" },
	eclipse = { name = "Eclipse", element = "eclipse", cost = 0, damage = 70, breakPower = 0,
		windup = 1.8, hits = 1, recover = 1.0, camera = "low_angle", target = "enemy",
		finisher = true },
	-- the free hit of a shadow strike; not offered in the menu
	ambush = { name = "Shadow Strike", element = "shadow", cost = 0, damage = 26, breakPower = 40,
		windup = 0.6, hits = 1, recover = 0.5, camera = "close_up", target = "enemy" },
}

-- Attacks: hits = the times, from the start of the attack, of its gestures (a blow, or a part of a
-- spell); keys = the notes each one spawns on the strings, "up" W "left" A "down" S "right" D. A
-- gesture's damage is shared among its notes. gap = the closest its keys come on the music's hits (seconds).
-- tell = how long before each gesture the warning shows.
-- feints = times of fake swings, which spawn nothing. magic = cast from a distance; the rest close
-- in and strike.
Data.attacks = {
	-- apprentice: quick two sparks
	quick_pair = { name = "Twin Sparks", magic = true, hits = { 0.9, 1.45 }, damage = 16, tell = 0.45,
		gap = 0.18,
		keys = { { "left", "right" }, { "left", "right" } } },
	late_pair = { name = "Faltering Sparks", magic = true, hits = { 0.9, 1.85 }, damage = 17, tell = 0.45,
		gap = 0.18,
		keys = { { "down" }, { "down", "up", "down" } } },
	-- warden: slow and heavy, sometimes feinting
	heavy = { name = "Lantern Cleave", hits = { 1.4 }, damage = 29, tell = 0.6,
		gap = 0.18,
		keys = { { "left", "right", "left" } } },
	feint_heavy = { name = "False Dawn", hits = { 1.75 }, feints = { 0.95 }, damage = 31, tell = 0.5,
		gap = 0.17,
		keys = { { "up", "down", "up" } } },
	-- ward caster: three wards, each its own shape
	rhythm = { name = "Ward Triad", magic = true, hits = { 1.0, 1.5, 2.0 }, damage = 13, tell = 0.45,
		gap = 0.15,
		keys = { { "left", "down", "left" }, { "right", "up", "right" }, { "down", "down", "up", "down" } } },
	-- bosses
	ward_slam = { name = "Stone Slam", hits = { 1.3 }, damage = 34, tell = 0.6,
		gap = 0.14,
		keys = { { "down", "up", "down", "down", "up" } } },
	ward_pulse = { name = "Waking Pulse", magic = true, hits = { 1.0, 1.6 }, damage = 17, tell = 0.5,
		gap = 0.14,
		keys = { { "right", "left", "right", "right" }, { "left", "right", "left", "left" } } },
	ward_nova = { name = "Ward Nova", magic = true, hits = { 1.5, 2.0, 2.5 }, feints = { 0.8 }, damage = 16, tell = 0.45,
		gap = 0.14,
		keys = { { "up", "up", "right", "left" }, { "left", "right", "left", "up" }, { "down", "up", "down", "up", "right" } } },
	hex_volley = { name = "Hex Volley", magic = true, hits = { 0.9, 1.35, 1.8 }, damage = 16, tell = 0.42,
		gap = 0.12,
		keys = { { "left", "up", "right", "up" }, { "right", "down", "left", "down" }, { "up", "right", "down", "left" } } },
	lamp_lance = { name = "Lamp Lance", magic = true, hits = { 1.6 }, feints = { 0.85 }, damage = 44, tell = 0.45,
		gap = 0.12,
		keys = { { "up", "right", "down", "left", "up", "right", "down", "up" } } },
	starfall = { name = "Starfall", magic = true, hits = { 1.0, 1.45, 1.9, 2.65 }, damage = 14, tell = 0.4,
		gap = 0.12,
		keys = { { "up", "right", "up" }, { "down", "left", "down" }, { "up", "left", "up", "right" }, { "right", "down", "up", "left", "right" } } },
	yard_combo = { name = "Yard Drill", hits = { 0.85, 1.3, 2.1 }, damage = 18, tell = 0.4,
		gap = 0.11,
		keys = { { "left", "right", "left", "left" }, { "right", "left", "right", "right" }, { "up", "down", "up", "down" } } },
	riposte = { name = "Old Riposte", hits = { 1.35, 1.8 }, feints = { 0.7 }, damage = 23, tell = 0.4,
		gap = 0.11,
		keys = { { "right", "left", "right", "up", "right" }, { "left", "right", "down", "left", "right" } } },
	diamond_ray = { name = "Diamond Ray", magic = true, hits = { 1.5 }, damage = 49, tell = 0.5,
		gap = 0.09,
		keys = { { "left", "up", "right", "down", "up", "left", "right", "up", "down", "left", "right", "down" } } },
	mind_shards = { name = "Mind Shards", magic = true, hits = { 0.9, 1.35, 1.8, 2.25 }, damage = 16, tell = 0.4,
		gap = 0.09,
		keys = { { "left", "right", "left", "right" }, { "up", "down", "up", "down" }, { "right", "left", "right", "left" }, { "down", "up", "down", "up", "left" } } },
	false_dream = { name = "False Dream", magic = true, hits = { 2.1, 2.55 }, feints = { 0.8, 1.35 }, damage = 29, tell = 0.4,
		gap = 0.09,
		keys = { { "down", "left", "up", "right", "down", "left" }, { "right", "up", "left", "down", "up", "right", "left", "down" } } },
}

local function pick(id, weight)
	return { id = id, weight = weight or 1 }
end

-- phases[2] starts when hp falls to phaseAt (fraction of max)
Data.enemies = {
	apprentice = { name = "Apprentice", hp = 140, breakMax = 110, weak = { "steel", "shadow" }, xp = 30,
		phases = { { pick("quick_pair", 2), pick("late_pair") } } },
	warden = { name = "Warden", hp = 220, breakMax = 130, weak = { "shadow" }, xp = 45,
		phases = { { pick("heavy", 2), pick("feint_heavy") } } },
	caster = { name = "Ward Caster", hp = 180, breakMax = 120, weak = { "steel", "blood" }, xp = 45,
		phases = { { pick("rhythm") } } },

	waking_ward = { name = "The Waking Ward", boss = true, hp = 420, breakMax = 170,
		weak = { "shadow", "steel" }, xp = 150, phaseAt = 0.5,
		phases = { { pick("ward_slam"), pick("ward_pulse") }, { pick("ward_slam"), pick("ward_pulse"), pick("ward_nova", 2) } } },
	ysolde = { name = "Ysolde", boss = true, hp = 530, breakMax = 180, weak = { "shadow", "void" }, xp = 220,
		phaseAt = 0.5,
		phases = { { pick("hex_volley", 2), pick("lamp_lance") }, { pick("hex_volley"), pick("lamp_lance"), pick("starfall", 2) } } },
	tamsin = { name = "Tamsin", boss = true, hp = 760, breakMax = 190, weak = { "blood", "steel" }, xp = 300,
		phaseAt = 0.5,
		phases = { { pick("yard_combo", 2), pick("heavy") }, { pick("yard_combo"), pick("riposte", 2), pick("feint_heavy") } } },
	balthazar = { name = "Balthazar", boss = true, hp = 780, breakMax = 200, weak = { "void", "blood" }, xp = 500,
		phaseAt = 0.55,
		phases = { { pick("diamond_ray"), pick("mind_shards", 2) }, { pick("diamond_ray"), pick("mind_shards"), pick("false_dream", 2) } } },
}

-- The hype meter (hype.lua): the perfects each level takes to reach the next, and what each level's
-- damage (and healing) is multiplied by
Data.hype = {
	steps = { 1, 2, 3, 4, 5, 6, 7 },
	multipliers = { 1, 1.2, 1.4, 1.6, 1.8, 2, 2.2, 2.95 },
}

-- skills = everything the player knows in that chapter; level = what a player usually has there
Data.chapters = {
	{ level = 1, skills = { "strike", "umbral_fang", "veil" }, enemies = { "apprentice", "warden" }, boss = "waking_ward" },
	{ level = 3, enemyScale = 1.15, skills = { "strike", "umbral_fang", "veil", "snuff" }, enemies = { "apprentice", "warden", "caster" }, boss = "ysolde" },
	{ level = 5, enemyScale = 1.35, skills = { "strike", "umbral_fang", "veil", "snuff", "blood_thorn" }, enemies = { "warden", "caster" }, boss = "tamsin" },
	{ level = 6, enemyScale = 1.5, skills = { "strike", "umbral_fang", "veil", "snuff", "blood_thorn" }, enemies = { "apprentice", "warden", "caster" }, boss = "balthazar" },
}

return Data
