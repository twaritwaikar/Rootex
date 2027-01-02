-- Shows each of the hype meter's levels in a fight and its
-- name held at the moments it reaches furthest, and saves a picture of each through the feedback capture, under
-- feedback/. Run with run.ps1 -TestScript in raid.scene.json (-Seconds 90), once for each window size to check
-- (-Window x,y,w,h). RTX_HYPE_LOG=<file> lists level, moment and folder; "done" ends it. Nothing is judged:
-- look that every name is whole, inside the screen and readable. It saves 16 folders a run under
-- feedback/, where the player's own F9 notes live too: run it from a worktree, or delete its folders after.
local out = io.open(os.getenv("RTX_HYPE_LOG") or "hype_test.log", "w")
local function note(...)
	out:write(table.concat({ ... }, " ") .. "\n")
	out:flush()
end

-- seconds since the level was reached, by level (battle/hype_names.lua): the name settled (every letter is in
-- by 0.35), and from SOARING up its backing knocked out furthest
local MOMENTS = { { 0.45 }, { 0.45 }, { 0.45 }, { 0.45 }, { 0.45, 1.62 }, { 0.45, 1.22 }, { 0.45, 0.92 },
	{ 0.45, 0.62 } }

local t, stepAt, state, started = 0, 0, "", false
local level, moment, held, capture = 1, 1, 0, 0

local function hold(view)
	local hype = view.hype
	hype.event = function() end
	if hype.level ~= level then
		hype:set(level)
		held = 0
	end
	local steps = dofile("game/stealth/battle/data.lua").hype.steps
	hype.progress = (steps[level] or 1) * 0.95
	hype.age = MOMENTS[level][moment]
	view.battle.player.hp = view.battle.player.maxHp
end

function update(deltaMilliseconds)
	local dt = deltaMilliseconds / 1000
	t = t + dt
	local d = RaidDirector
	if not d or not d.state then
		return
	end
	if d.state ~= state then
		state, stepAt = d.state, t
	end
	if d.state == "intro" and t - stepAt > 1.5 then
		d.injected.RaidConfirm, stepAt = true, t
	elseif d.state == "play" and not started and t - stepAt > 2 then
		started = true
		local w = d.wardens[1]
		local fx, fz = -math.sin(w.yaw), -math.cos(w.yaw)
		d.player.x, d.player.z, d.player.yaw = w.x - fx * 1.6, w.z - fz * 1.6, w.yaw
		d:placePlayer()
		d:startBattle(w, "spotted")
	elseif d.state == "battle" and t - stepAt > 5 and level <= #MOMENTS then
		local view = d.battleView
		hold(view)
		held = held + dt
		-- long enough for the level's frame and colours to have settled
		if held > 1.2 then
			capture = capture + 1
			if capture == 1 then
				Feedback.open()
			elseif capture == 4 then
				Feedback.text("hype " .. level)
				note(tostring(level), tostring(MOMENTS[level][moment]), tostring(Feedback.save()))
				capture, held, moment = 0, 0.6, moment + 1
				if moment > #MOMENTS[level] then
					level, moment = level + 1, 1
				end
				if level > #MOMENTS then
					note("done")
				end
			end
		end
	end
end
