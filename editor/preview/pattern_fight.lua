-- Run by the Beat Editor's "Save and fight in game", as the game's test script: takes the chapter the
-- game was started in straight to a fight, through the director's test interface (RaidDirector.injected).
-- RTX_FIGHT_CHAPTER is the chapter of the scene. RTX_FIGHT_ENEMY and RTX_FIGHT_ATTACK make that enemy
-- use that attack alone; RTX_FIGHT_BOSS asks for the chapter's boss. Once the fight is on, the player has
-- the keys and nothing is pressed for them.
local ENEMY = os.getenv("RTX_FIGHT_ENEMY")
local ATTACK = os.getenv("RTX_FIGHT_ATTACK")
local BOSS = os.getenv("RTX_FIGHT_BOSS") == "1"
local CHAPTER = tonumber(os.getenv("RTX_FIGHT_CHAPTER")) or 1

local clock, started, forced = 0, false, false

local function start(d)
	if BOSS then
		d:startBattle(nil, "normal")
		return
	end
	-- startBattle gives the nth warden the nth of the chapter's enemies, round and round
	local Data = dofile("game/stealth/battle/data.lua")
	local enemies = Data.chapters[CHAPTER].enemies
	local chosen = d.wardens[1]
	for i, warden in ipairs(d.wardens) do
		if enemies[(i - 1) % #enemies + 1] == ENEMY then
			chosen = warden
			break
		end
	end
	d:startBattle(chosen, ATTACK and "spotted" or "normal")
end

function update(dt)
	clock = clock + dt / 1000
	local d = RaidDirector
	if not d or not d.state or not d.injected or clock < 0.5 then
		return
	end
	if d.state == "intro" then
		d.injected.RaidConfirm = true
		return
	end
	if not started and d.state == "play" then
		started = true
		start(d)
		return
	end
	local battle = d.battleView and d.battleView.battle
	if ATTACK and not forced and battle then
		forced = true
		for _, foe in ipairs(battle.enemies) do
			foe.def.phases = { { { id = ATTACK, weight = 1 } }, { { id = ATTACK, weight = 1 } } }
		end
	end
end
