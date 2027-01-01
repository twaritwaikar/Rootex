-- Run by the Sequencer dock while it plays the game in the editor. Takes the level straight to the
-- beat chosen in the dock through the director's test interface (RaidDirector.injected).
-- PREVIEW = { beat = "...", auto = bool, sequence = "path" } is set before this file runs.
local clock, done = 0, false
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
local ARROW = { [0] = "RallyDown", "RallyLeft", "RallyRight", "RallyUp" }
local function fight(d)
	local battle = d.battleView and d.battleView.battle
	if not battle then
		return
	end
	d.held = d.held or {}
	d.held.RaidLeft = true
	for _, ball in ipairs(battle.balls) do
		if not pressed[ball] and ball.dir == "in" and not ball.done and battle.clock >= ball.at - 0.012 then
			pressed[ball] = true
			d.injected[ARROW[ball.line]] = true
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
		fight(d)
	end
end
