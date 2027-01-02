-- Legs of everyone who is standing still, in free roam and waiting in a fight: a toe or knee must not
-- jitter. Patrols are stopped in place, then each kind of enemy in the chapter and its boss is fought,
-- and watched before its first blow is in the air. Prints "[idle] PASS|FAIL who" and a final RESULT.
--
--   tools/testing/run.ps1 -Tag idle -OutDir <dir> -Scene game/stealth/scenes/ch4_diamond.scene.json
--       -TestScript tools/testing/idle_test.lua -Seconds 75
local ROAM_SECONDS, FIGHT_SECONDS, SETTLE = 8, 5, 1.5
-- A jitter is a toe or knee whose velocity changes by more than this (m/s) from one frame to the next.
-- The idle clips themselves shift and turn their feet, at up to about 3 m/s, so speed alone says little.
local JERK, FASTEST = 1.5, 5.0
local BONES = { "LeftToeBase", "RightToeBase", "LeftLeg", "RightLeg" }

local t, stage, clock, watched, fights, failures, total = 0, "start", 0, {}, {}, 0, 0

local function watch(who, model, dt)
	local w = watched[who]
	if not w then
		w = { model = model, time = 0, path = 0, worst = 0, jerks = 0, last = {}, velocity = {} }
		watched[who] = w
	end
	for i, name in ipairs(BONES) do
		local p = model:getBonePosition(name)
		if not p then return end
		local at = { x = p.x, y = p.y, z = p.z }
		local from = w.last[i]
		if from and dt > 0 then
			local v = { x = (at.x - from.x) / dt, y = (at.y - from.y) / dt, z = (at.z - from.z) / dt }
			local speed = math.sqrt(v.x ^ 2 + v.y ^ 2 + v.z ^ 2)
			w.path = w.path + speed * dt
			w.worst = math.max(w.worst, speed)
			local u = w.velocity[i]
			if u and math.sqrt((v.x - u.x) ^ 2 + (v.y - u.y) ^ 2 + (v.z - u.z) ^ 2) > JERK then
				w.jerks = w.jerks + 1
			end
			w.velocity[i] = v
		end
		w.last[i] = at
	end
	w.time = w.time + dt
end

local function judge()
	local names = {}
	for who in pairs(watched) do names[#names + 1] = who end
	table.sort(names)
	for _, who in ipairs(names) do
		local w = watched[who]
		local ok = w.time > 0 and w.jerks == 0 and w.worst <= FASTEST
		total = total + 1
		if not ok then failures = failures + 1 end
		print(string.format("[idle] %s %s: %d jerks, fastest %.2f m/s, mean %.3f m/s", ok and "PASS" or "FAIL",
			who, w.jerks, w.worst, w.path / 4 / math.max(w.time, 0.001)))
	end
	watched = {}
end

local function nextFight(d)
	local warden = table.remove(fights, 1)
	if warden == nil then
		print(string.format("[idle] RESULT %s, %d of %d failed", failures > 0 and "FAIL" or "PASS", failures, total))
		stage = "done"
		return
	end
	d:startBattle(warden or nil, "normal")
	stage, clock = "fight", 0
end

function update(deltaMilliseconds)
	local dt = math.min(deltaMilliseconds / 1000, 0.05)
	t = t + deltaMilliseconds / 1000
	local d = RaidDirector
	if not d or not d.state or stage == "done" then return end
	if d.state == "intro" then
		if t > 3 then d.injected.RaidConfirm = true t = 1.5 end
		return
	end
	if stage == "start" then
		if d.state ~= "play" then return end
		for _, warden in ipairs(d.wardens) do
			warden.path, warden.goal = { { warden.x, warden.z } }, 1
		end
		stage, clock = "roam", 0
	end
	if stage == "roam" then
		for _, warden in ipairs(d.wardens) do
			warden.suspicion, warden.chasing = 0, false
		end
		clock = clock + dt
		if clock > SETTLE then
			for i, warden in ipairs(d.wardens) do watch("roam warden " .. i, warden.model.animatedModel, dt) end
			watch("roam player", d.actors.PlayerModel.animatedModel, dt)
		end
		if clock > SETTLE + ROAM_SECONDS then
			judge()
			-- one warden of each kind the chapter has, then the boss
			local chapter = dofile("game/stealth/scripts/levels/" .. d.name .. ".lua").chapter
			local kinds = #dofile("game/stealth/battle/data.lua").chapters[chapter].enemies
			for i = 1, math.min(kinds, #d.wardens) do fights[#fights + 1] = d.wardens[i] end
			fights[#fights + 1] = false
			nextFight(d)
		end
		return
	end
	local view = d.battleView
	if stage == "fight" and view then
		-- it attacks without a break: stopped, so that both stand idle (cut: the swings already due are not made)
		for _, b in ipairs(view.battle.balls) do
			b.cut = true
		end
		view.battle.balls, view.battle.next = {}, view.battle.turns
		if view.battle.phase ~= "player" or not view.rally.playing then
			clock = 0
			return
		end
		clock = clock + dt
		if clock > SETTLE then
			watch(view.battle.enemies[1].name .. " in a fight", view.foe.model.animatedModel, dt)
			watch("player against " .. view.battle.enemies[1].name, view.hero.model.animatedModel, dt)
		end
		if clock > SETTLE + FIGHT_SECONDS then
			judge()
			view:close()
			d.battleView = nil
			d.hud:overlay(false)
			d.state = "play"
			nextFight(d)
		end
	end
end
