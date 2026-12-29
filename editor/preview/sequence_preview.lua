-- Run by the Sequencer dock while it plays the game in the editor. Takes the level straight to the
-- beat chosen in the dock through the director's test interface (RaidDirector.injected).
-- PREVIEW = { beat = "...", auto = bool, sequence = "path" } is set before this file runs.
local clock, done, acted = 0, false, 0
local pressed = {}

local function reach(d, beat)
	-- "sequence": the game has read RTX_SEQUENCE and gone there by itself
	if beat == "card" or beat == "sequence" then
		return true
	end
	if d.state == "intro" then
		d.injected.RaidConfirm = true
		return beat == "explore"
	end
	if d.state ~= "play" then
		return false
	end
	if beat == "strike" or beat == "fight" then
		local warden = d.wardens[1]
		local fx, fz = -math.sin(warden.yaw), -math.cos(warden.yaw)
		d.player.x, d.player.z = warden.x - fx * 1.2, warden.z - fz * 1.2
		d.player.yaw = warden.yaw
		d:startBattle(warden, beat == "strike" and "ambush" or "spotted")
	elseif beat == "boss" then
		d:startBattle(nil, "normal")
	elseif beat == "dialogue" or beat == "ending" then
		d:startCapture()
	end
	return true
end

-- Plays the fight with well timed presses, so that every move's choreography shows
local function fight(d, dt)
	local battle = d.battleView and d.battleView.battle
	if not battle then
		return
	end
	if battle.phase == "command" then
		acted = acted + dt
		if acted > 1.5 then
			local pick = 1
			for i, option in ipairs(battle:options()) do
				if option.enabled and (option.id == "umbral_fang" or option.id == "eclipse") then
					pick = i
				end
			end
			d.injected["RaidChoice" .. pick] = true
			acted = 0
		end
	elseif battle.phase == "player" and battle.action then
		for _, ring in ipairs(battle.action.rings) do
			if not ring.pressed and battle.clock >= ring.impactAt - 0.03 then
				d.injected.RaidSpace = true
			end
		end
	elseif battle.phase == "enemy" and battle.attack then
		for i, hit in ipairs(battle.attack.hits) do
			if not hit.done and not hit.defence and not pressed[hit] and battle.clock >= hit.impactAt - 0.05 then
				pressed[hit] = true
				d.injected[i == 1 and "RaidDodge" or "RaidParry"] = true
			end
		end
	end
end

function update(dt)
	clock = clock + dt / 1000
	local d = RaidDirector
	if not d or not d.state or not d.injected or clock < 0.5 then
		return
	end
	if not done then
		done = reach(d, PREVIEW.beat)
	elseif PREVIEW.auto and PREVIEW.beat ~= "sequence" and d.state == "battle" then
		fight(d, dt / 1000)
	end
end
