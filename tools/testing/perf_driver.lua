-- Plays free roam and then a fight for tools/testing/perf.py, which turns the engine's frame log
-- (RTX_PERF) into costs, hitches and shaking. Writes "<os.clock> <phase> <Lua KB>" every frame to
-- <RTX_PERF>.events.
local out = io.open(os.getenv("RTX_PERF") .. ".events", "w")
local t, started, stepAt, acted, pressed, state = 0, nil, 0, 0, {}, ""
local ROAM, FIGHT = tonumber(os.getenv("RTX_PERF_ROAM") or "25"), tonumber(os.getenv("RTX_PERF_FIGHT") or "45")

-- The input of each key a note may ask for
local KEYS = { left = "RaidLeft", up = "RaidForward", down = "RaidBack", right = "RaidRight" }

local function press(owner, name) owner.injected[name] = true end

local function release(d)
	d.held = d.held or {}
	for name in pairs(d.held) do d.held[name] = nil end
end

local function click()
	RTX.InjectMouseClick()
end

local function fight(d, dt)
	local b = d.battleView.battle
	if b.phase == "command" then
		acted = acted + dt
		if acted > 1.5 then
			local pick = 1
			for i, o in ipairs(b:options()) do
				if o.enabled and (o.id == "umbral_fang" or o.id == "eclipse") then pick = i end
			end
			press(d, "RaidChoice" .. pick)
			acted = 0
		end
	elseif b.phase == "player" and b.action then
		for _, n in ipairs(b.action.notes) do
			if not n.grade and not pressed[n] and b.clock >= n.time - 0.02 then
				pressed[n] = true
				if n.key == "parry" then
					click()
				else
					press(d, KEYS[n.key])
				end
			end
		end
	elseif b.phase == "enemy" and b.attack then
		for i, n in ipairs(b.attack.notes) do
			-- the first parried early, which only gets clear, the rest on the beat; with the mouse, as played
			if not n.grade and not pressed[n] and b.clock >= n.time - (i == 1 and 0.11 or 0.02) then
				pressed[n] = true
				click()
			end
		end
	end
end

-- Walking and running about where the hero starts, turning the camera smoothly
local function roam(d, at, dt)
	release(d)
	local leg = math.floor(at / 2.5) % 8
	local keys = ({ { "RaidForward" }, { "RaidLeft" }, { "RaidForward", "RaidRun" }, {}, { "RaidBack" },
		{ "RaidRight" }, { "RaidForward", "RaidRight" }, {} })[leg + 1]
	for _, key in ipairs(keys) do d.held[key] = true end
	d.yaw = d.yaw + dt * 0.5
	for _, w in ipairs(d.wardens) do w.asleep = true end
end

function update(deltaMilliseconds)
	local dt = deltaMilliseconds / 1000
	t = t + dt
	local d = RaidDirector
	if not d or not d.state then return end
	if d.state ~= state then state, stepAt = d.state, t end
	local phase = state
	if state == "intro" then
		if t - stepAt > 1.0 then press(d, "RaidConfirm") stepAt = t end
	elseif state == "play" then
		started = started or t
		local at = t - started
		phase = "roam"
		if at < ROAM then
			roam(d, at, dt)
		else
			release(d)
			local w = d.wardens[1]
			w.asleep = false
			if at > ROAM + 1.5 and not d.fought then
				local fx, fz = -math.sin(w.yaw), -math.cos(w.yaw)
				d.player.x, d.player.z, d.player.yaw = w.x - fx * 1.2, w.z - fz * 1.2, w.yaw
				d.fought = true
				d:startBattle(w, "spotted")
			end
		end
	elseif state == "battle" then
		phase = "battle_" .. d.battleView.battle.phase
		-- Both sides stay up, so that the fight lasts as long as it is measured
		local b = d.battleView.battle
		if b.player then b.player.hp = b.player.maxHp end
		for _, e in ipairs(b.enemies or {}) do
			if e.hp < e.maxHp * 0.5 then e.hp = e.maxHp end
		end
		fight(d, dt)
	end
	out:write(string.format("%.3f %s %.0f\n", os.clock(), phase, collectgarbage("count")))
end
