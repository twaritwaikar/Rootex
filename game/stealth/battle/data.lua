-- The fights' content: the enemies, the chapters, the hype meter's levels and what experience buys. Plain
-- data, no engine calls. The rally's own rules and tuning are rally_data.lua.
local Data = {}

Data.tuning = {
	maxLevel = 10,
	xpBase = 60, xpStep = 40, -- xp needed for level n -> n+1 = xpBase + (n - 1) * xpStep
}

-- rank: the rally level it fights at (rally_data.lua's levels); hp; track: the song it is fought to
-- (rally_charts.lua, game/assets/music/<track>.wav)
Data.enemies = {
	apprentice = { name = "Apprentice", rank = 1, hp = 240, track = "battle", xp = 30 },
	caster = { name = "Ward Caster", rank = 2, hp = 300, track = "battle", xp = 45 },
	warden = { name = "Warden", rank = 3, hp = 300, track = "battle", xp = 45 },

	waking_ward = { name = "The Waking Ward", boss = true, rank = 4, hp = 900, track = "boss", xp = 150 },
	ysolde = { name = "Ysolde", boss = true, rank = 4, hp = 1125, track = "boss", xp = 220 },
	tamsin = { name = "Tamsin", boss = true, rank = 4, hp = 1350, track = "boss", xp = 300 },
	balthazar = { name = "Balthazar", boss = true, rank = 4, hp = 1500, track = "boss_final", xp = 500 },
}

-- The hype meter (hype.lua): the perfects each level takes to reach the next, and what each level's damage is
-- multiplied by. The top one's is not read from here but worked out (Hype.worth: meter.damage times the one
-- below); the last entry states what that comes to
Data.hype = {
	steps = { 2, 2, 2, 2, 2, 1, 1 },
	multipliers = { 1, 1.2, 1.4, 1.6, 1.8, 2, 2.2, 3.3 },
}

-- level: what a player usually has there; enemies: its patrols, in order; harder: ranks which differ there;
-- enemyScale: how much more health its patrols have
Data.chapters = {
	{ level = 1, enemies = { "apprentice", "warden" }, boss = "waking_ward" },
	{ level = 3, enemies = { "apprentice", "warden", "caster" }, boss = "ysolde", enemyScale = 1.15 },
	{ level = 5, enemies = { "warden", "caster" }, boss = "tamsin", enemyScale = 1.35, harder = { warden = 4 } },
	{ level = 6, enemies = { "apprentice", "warden", "caster" }, boss = "balthazar", enemyScale = 1.5,
		harder = { warden = 4 } },
}

return Data
