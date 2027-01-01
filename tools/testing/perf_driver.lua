-- Plays free roam and then a fight for tools/testing/perf.py, which turns the engine's frame log
-- (RTX_PERF) into costs, hitches and shaking. Writes "<os.clock> <phase> <Lua KB>" every frame to
-- <RTX_PERF>.events.
local out = io.open(os.getenv("RTX_PERF") .. ".events", "w")
local t, started, stepAt, pressed, state = 0, nil, 0, {}, ""
local ROAM, FIGHT = tonumber(os.getenv("RTX_PERF_ROAM") or "25"), tonumber(os.getenv("RTX_PERF_FIGHT") or "45")

-- The arrow of each line a blow comes on (0 down, 1 left, 2 right, 3 up)
local ARROW = { [0] = "RallyDown", "RallyLeft", "RallyRight", "RallyUp" }

local function press(owner, name) owner.injected[name] = true end

local function release(d)
	d.held = d.held or {}
	for name in pairs(d.held) do d.held[name] = nil end
end

-- holds the first skill and parries each blow as it arrives
local function fight(d)
	local b = d.battleView.battle
	d.held = d.held or {}
	d.held.RaidLeft = true
	for _, ball in ipairs(b.balls) do
		if not pressed[ball] and ball.dir == "in" and not ball.done and b.clock >= ball.at - 0.012 then
			pressed[ball] = true
			press(d, ARROW[ball.line])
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
		fight(d)
	end
	out:write(string.format("%.3f %s %.0f\n", os.clock(), phase, collectgarbage("count")))
end
