-- A quick check of how the hero moves in chapter 1: keys are held through director.held and the
-- camera is turned by setting director.yaw. The clips cases check what is playing after each phase
-- of taps, stops, gait changes and crouch toggles. Every step also watches the legs, as does a warden
-- patrolling, turning and chasing: seen from above the legs must not cross, and a toe which is on the
-- floor must not move over it faster than 0.1 m/s on average ("slide"; starts and stops count).
-- Prints "[move] PASS|FAIL step" and a final RESULT.
--
--   tools/testing/run.ps1 -Tag move -OutDir <dir> -Scene game/stealth/scenes/raid.scene.json
--       -TestScript tools/testing/movement_test.lua -Seconds 90 -Shots 8,11,14,17,20,23
local Config = dofile("game/stealth/scripts/config.lua")
local WALK, RUN, CROUCH = Config.player.walkSpeed, Config.player.runSpeed, Config.player.crouchSpeed
local X, Z = 3.0, 0.5 -- the middle of a fight spot: clear all round

-- keys held, seconds, expected speed, expected heading of travel (degrees clockwise from north)
local STEPS = {
	{ name = "forward", keys = { "RaidForward" }, time = 1.0, speed = WALK, heading = 0 },
	{ name = "stop", keys = {}, time = 0.8, speed = 0 },
	{ name = "back", keys = { "RaidBack" }, time = 1.0, speed = WALK, heading = 180 },
	{ name = "strafe left", keys = { "RaidLeft" }, time = 0.8, speed = WALK, heading = 270 },
	{ name = "strafe right", keys = { "RaidRight" }, time = 0.8, speed = WALK, heading = 90 },
	{ name = "run", keys = { "RaidForward", "RaidRun" }, time = 0.4, speed = RUN, heading = 0 },
	{ name = "crouch", keys = {}, time = 1.2, speed = 0, press = "RaidCrouch", crouched = true },
	{ name = "crouch forward", keys = { "RaidForward" }, time = 1.2, speed = CROUCH, heading = 0, crouched = true },
	{ name = "crouch back", keys = { "RaidBack" }, time = 1.2, speed = CROUCH, heading = 180, crouched = true },
	{ name = "crouch left", keys = { "RaidLeft" }, time = 1.4, speed = CROUCH, heading = 270, crouched = true },
	{ name = "crouch right", keys = { "RaidRight" }, time = 1.4, speed = CROUCH, heading = 90, crouched = true },
	{ name = "crouch forward left", keys = { "RaidForward", "RaidLeft" }, time = 1.6, speed = CROUCH, heading = 315, crouched = true },
	{ name = "crouch forward right", keys = { "RaidForward", "RaidRight" }, time = 1.6, speed = CROUCH, heading = 45, crouched = true },
	{ name = "crouch back left", keys = { "RaidBack", "RaidLeft" }, time = 1.6, speed = CROUCH, heading = 225, crouched = true },
	{ name = "crouch back right", keys = { "RaidBack", "RaidRight" }, time = 1.6, speed = CROUCH, heading = 135, crouched = true },
	{ name = "stand up", keys = {}, time = 1.2, speed = 0, press = "RaidCrouch", crouched = false },
	{ name = "diagonal left", keys = { "RaidForward", "RaidLeft" }, time = 1.2, speed = WALK, heading = 315 },
	{ name = "diagonal back right", keys = { "RaidBack", "RaidRight" }, time = 1.2, speed = WALK, heading = 135 },
	{ name = "turn right", keys = { "RaidForward" }, time = 0.8, speed = WALK, heading = 90, turn = 90 },
	{ name = "turn back midway", keys = { "RaidForward" }, time = 1.2, speed = WALK, turn = 90, midway = 0, heading = 0 },
	{ name = "about turn", keys = { "RaidForward" }, time = 0.8, speed = WALK, heading = 180, turn = 180 },
}

-- What plays in the end: standing, crouched, and moving. Each phase is keys held, seconds, an
-- optional press and the clip wanted when it ends.
local STAND, KNEEL, WALKING, SPRINTING, SNEAKING = "breathe", "crouch", "Armature|walk", "sprint", "crouchWalk"
local W, SHIFT = "RaidForward", "RaidRun"
local CASES = {
	{ name = "walk then stop", { { W }, 1.0, clip = WALKING }, { {}, 0.6, clip = STAND } },
	{ name = "walk again", { { W }, 1.0, clip = WALKING }, { {}, 0.6, clip = STAND } },
	{ name = "tap", { { W }, 0.05 }, { {}, 0.6, clip = STAND } },
	{ name = "double tap", { { W }, 0.08 }, { {}, 0.08 }, { { W }, 0.08 }, { {}, 0.6, clip = STAND } },
	{ name = "stop in the start blend", { { W }, 0.15 }, { {}, 0.6, clip = STAND } },
	{ name = "move again in the stop blend", { { W }, 0.5 }, { {}, 0.1 }, { { W }, 0.5, clip = WALKING },
		{ {}, 0.6, clip = STAND } },
	{ name = "run then stop", { { W, SHIFT }, 0.6, clip = SPRINTING }, { {}, 0.6, clip = STAND } },
	{ name = "run, walk, stop", { { W, SHIFT }, 0.6 }, { { W }, 0.6, clip = WALKING }, { {}, 0.6, clip = STAND } },
	{ name = "turn then stop", { { "RaidRight" }, 0.3 }, { { "RaidBack" }, 0.3, clip = WALKING }, { {}, 0.6, clip = STAND } },
	{ name = "crouch then stop", { {}, 1.2, press = "RaidCrouch", clip = KNEEL }, { { W }, 0.6, clip = SNEAKING },
		{ {}, 0.6, clip = KNEEL } },
	{ name = "stand, walk, stop", { {}, 1.5, press = "RaidCrouch", clip = STAND }, { { W }, 0.6, clip = WALKING },
		{ {}, 0.6, clip = STAND } },
	{ name = "crouch toggled while walking", { { W }, 0.5 }, { { W }, 0.5, press = "RaidCrouch", clip = SNEAKING },
		{ { W }, 0.5, press = "RaidCrouch", clip = WALKING }, { {}, 0.6, clip = STAND } },
	{ name = "run out of a crouch", { {}, 0.3, press = "RaidCrouch" }, { { W, SHIFT }, 0.6, clip = SPRINTING },
		{ {}, 0.6, clip = STAND } },
}

local SLIDE, DOWN = 0.1, 0.035 -- m/s, and metres above the lowest a toe gets which still count as down
local legs = nil
local t, index, elapsed, step
local totalSlide, totalDown = 0, 0
local BONES = { "LeftLeg", "LeftFoot", "LeftToeBase", "RightLeg", "RightFoot", "RightToeBase" }

local function bones(model)
	local found = {}
	for i, name in ipairs(BONES) do
		local p = model:getBonePosition(name)
		if not p then return end
		found[i] = { x = p.x, y = p.y, z = p.z }
	end
	return found
end

-- Whether two segments cross when seen from above
local function crosses(a, b, c, d)
	local function side(p, q, r)
		return (q.x - p.x) * (r.z - p.z) - (q.z - p.z) * (r.x - p.x)
	end
	return side(a, b, c) * side(a, b, d) < 0 and side(c, d, a) * side(c, d, b) < 0
end

local function watch(model, dt)
	local found = bones(model)
	if found then
		legs[#legs + 1] = { dt = dt, b = found }
	end
end

-- The share of frames with one shin or foot over the other, and the slide of the toes which are down
local function judge(samples)
	local floor = math.huge
	for _, s in ipairs(samples) do
		floor = math.min(floor, s.b[3].y, s.b[6].y)
	end
	local crossed, slid, time = 0, 0, 0
	for i, s in ipairs(samples) do
		local b = s.b
		if crosses(b[1], b[2], b[4], b[5]) or crosses(b[1], b[2], b[5], b[6]) or crosses(b[2], b[3], b[4], b[5])
			or crosses(b[2], b[3], b[5], b[6]) then
			crossed = crossed + 1
		end
		-- the planted foot is the one which stays: of two toes on the floor, the slower
		local slowest = math.huge
		for _, toe in ipairs({ 3, 6 }) do
			local a = i > 1 and samples[i - 1].b[toe]
			if a and s.dt > 0 and a.y < floor + DOWN and b[toe].y < floor + DOWN then
				slowest = math.min(slowest, math.sqrt((b[toe].x - a.x) ^ 2 + (b[toe].z - a.z) ^ 2) / s.dt)
			end
		end
		-- the first frames after a teleport are not movement
		if i > 3 and slowest < 20 then
			slid = slid + slowest * s.dt
			time = time + s.dt
		end
	end
	return crossed / math.max(#samples, 1), slid, time
end

-- Adds what the legs did to a step's problems, and returns the numbers to print
local function dump(name, samples)
	local floor = math.huge
	for _, s in ipairs(samples) do floor = math.min(floor, s.b[3].y, s.b[6].y) end
	for i = 2, #samples do
		local a, b, s = samples[i - 1].b, samples[i].b, samples[i]
		print(string.format("[dump] %s %d dt %.3f L y %.3f v %.2f R y %.3f v %.2f at %.2f %.2f / %.2f %.2f", name, i, s.dt,
			b[3].y - floor, math.sqrt((b[3].x - a[3].x) ^ 2 + (b[3].z - a[3].z) ^ 2) / s.dt,
			b[6].y - floor, math.sqrt((b[6].x - a[6].x) ^ 2 + (b[6].z - a[6].z) ^ 2) / s.dt, b[3].x, b[3].z, b[6].x, b[6].z))
	end
end

local function legProblems(samples, problems)
	local crossed, slid, time = judge(samples)
	local slide = time > 0 and slid / time or 0
	if crossed > 0 then problems[#problems + 1] = string.format("legs crossed in %.0f frames in 100", crossed * 100) end
	if slide > SLIDE then problems[#problems + 1] = "feet slide" end
	totalSlide, totalDown = totalSlide + slid, totalDown + time
	return string.format(" slide %.2f m/s", slide)
end

local failures = 0
local case, phase, phaseTime, wrong = 0, 0, 0, {}

-- The first warden walks its patrol, waits and turns, then is sent running
local WARDEN = { { name = "warden patrol", time = 12 }, { name = "warden chase", time = 2.5, chase = true } }
local watching, watched = 0, 0

local function runWarden(d, dt)
	local warden, stage = d.wardens[1], WARDEN[watching]
	if stage then
		watched = watched + math.min(dt, 0.05)
		if stage.chase then
			warden.chasing, warden.lost = true, 0
		else
			warden.suspicion, warden.chasing = 0, false
		end
		-- the first second goes on getting up: it lay asleep through the steps above, which no warden does
		if stage.chase or watched > 1 then watch(warden.model.animatedModel, math.min(dt, 0.05)) end
		if watched < stage.time then return false end
		local problems = {}
		local numbers = legProblems(legs, problems)
		if os.getenv("MOVE_DUMP") then dump(stage.name, legs) end
		if #problems > 0 then failures = failures + 1 end
		print(string.format("[move] %s %s%s %s", #problems > 0 and "FAIL" or "PASS", stage.name, numbers,
			table.concat(problems, "; ")))
	end
	watching, watched, legs = watching + 1, 0, {}
	stage = WARDEN[watching]
	if not stage then
		warden.asleep, warden.chasing = true, false
		return true
	end
	-- out of the way, unseen and unheard
	d.player.x, d.player.z = X, Z
	for name in pairs(d.held) do d.held[name] = nil end
	warden.asleep = false
	if stage.chase then
		warden.lastX, warden.lastZ = warden.path[1][1], warden.path[1][2]
		if math.abs(warden.x - warden.lastX) + math.abs(warden.z - warden.lastZ) < 3 then
			warden.lastX, warden.lastZ = warden.path[2][1], warden.path[2][2]
		end
	end
	return false
end

local function runCases(d, dt)
	local current = CASES[case]
	if current then
		phaseTime = phaseTime + math.min(dt, 0.05)
		local now = current[phase]
		if phaseTime < now[2] then return false end
		local playing = d.actors.PlayerModel.animatedModel:getCurrentAnimation()
		if now.clip and playing ~= now.clip then
			wrong[#wrong + 1] = string.format("phase %d plays %s, wanted %s", phase, playing, now.clip)
		end
	end
	if not current or phase == #current then
		if current then
			if #wrong > 0 then failures = failures + 1 end
			print(string.format("[move] %s clip: %s %s", #wrong > 0 and "FAIL" or "PASS", current.name,
				table.concat(wrong, "; ")))
		end
		case, phase, wrong = case + 1, 0, {}
		current = CASES[case]
		if not current then return true end
		d.player.x, d.player.z = X, Z
		d.yaw = 0
	end
	phase, phaseTime = phase + 1, 0
	for name in pairs(d.held) do d.held[name] = nil end
	for _, name in ipairs(current[phase][1]) do d.held[name] = true end
	if current[phase].press then d.injected[current[phase].press] = true end
	return false
end

t, index, elapsed, step = 0, 0, 0, nil
local start, previous, jump = nil, nil, 0

local wardenDone = false

local function angleBetween(a, b)
	return math.abs((a - b + 180) % 360 - 180)
end
-- yaw 0 looks north (-z) and grows anticlockwise
local function yawFor(heading)
	return math.rad(-heading)
end

local function finish(d)
	local p = d.player
	local dx, dz = p.x - previous.x, p.z - previous.z
	local moved = math.sqrt(dx * dx + dz * dz)
	local problems = {}
	-- measured from the last turn, so that a change of direction does not shorten it
	local span = elapsed - previous.at
	local speed = moved / span
	if step.speed == 0 then
		if moved > 0.05 then problems[#problems + 1] = string.format("drifted %.2f m", moved) end
	else
		if math.abs(speed - step.speed) > step.speed * 0.2 then
			problems[#problems + 1] = string.format("speed %.2f, wanted %.2f", speed, step.speed)
		end
		local heading = math.deg(math.atan(dx, -dz))
		if math.atan2 then heading = math.deg(math.atan2(dx, -dz)) end
		if angleBetween(heading, step.heading) > 8 then
			problems[#problems + 1] = string.format("went %.0f deg, wanted %d", heading % 360, step.heading)
		end
		-- crouched the hero faces where the camera looks, so only standing faces the way they go
		if not p.crouched and angleBetween(math.deg(-p.yaw), step.heading) > 12 then
			problems[#problems + 1] = string.format("body faces %.0f deg, wanted %d", math.deg(-p.yaw) % 360, step.heading)
		end
	end
	if jump > RUN * 0.12 then problems[#problems + 1] = string.format("jumped %.2f m in one frame", jump) end
	if step.crouched ~= nil and (p.crouched and true or false) ~= step.crouched then
		problems[#problems + 1] = step.crouched and "not crouched" or "still crouched"
	end
	local numbers = legProblems(legs, problems)
	if os.getenv("MOVE_DUMP") then dump(step.name, legs) end
	if #problems > 0 then failures = failures + 1 end
	print(string.format("[move] %s %s (%.2f m)%s %s", #problems > 0 and "FAIL" or "PASS", step.name, moved, numbers,
		table.concat(problems, "; ")))
end

function update(deltaMilliseconds)
	local dt = deltaMilliseconds / 1000
	t = t + dt
	local d = RaidDirector
	if not d or not d.state then return end
	if d.state == "intro" then
		if t > 3 then d.injected.RaidConfirm = true t = 1.5 end
		return
	end
	if d.state ~= "play" or index > #STEPS then return end
	for i, w in ipairs(d.wardens) do w.asleep = not (i == 1 and watching > 0) end
	d.held = d.held or {}
	local p = d.player
	if index == #STEPS and not step then
		if not wardenDone then
			wardenDone = runWarden(d, dt)
		elseif runCases(d, dt) then
			print(string.format("[move] planted toe slide over all steps: %.3f m/s", totalSlide / math.max(totalDown, 0.001)))
			print(string.format("[move] RESULT %s, %d of %d steps failed", failures > 0 and "FAIL" or "PASS",
				failures, #STEPS + #WARDEN + #CASES))
			index = #STEPS + 1
		end
		return
	end
	if step then
		-- the game moves at most 50 ms in one frame, so measure time the same way and report the freeze
		elapsed = elapsed + math.min(dt, 0.05)
		if dt > 0.1 then print(string.format("[move] HITCH %.0f ms during %s", dt * 1000, step.name)) end
		local jx, jz = p.x - previous.lastX, p.z - previous.lastZ
		jump = math.max(jump, math.sqrt(jx * jx + jz * jz))
		watch(d.actors.PlayerModel.animatedModel, math.min(dt, 0.05))
		previous.lastX, previous.lastZ = p.x, p.z
		if step.midway and not previous.turned and elapsed >= step.time / 2 then
			d.yaw = yawFor(step.midway)
			previous = { x = p.x, z = p.z, lastX = p.x, lastZ = p.z, at = elapsed, turned = true }
		end
		if elapsed < step.time then return end
		finish(d)
	elseif t < 4 then
		return
	end
	index = index + 1
	step = STEPS[index]
	for name in pairs(d.held) do d.held[name] = nil end
	if not step then
		index = #STEPS
		return
	end
	p.x, p.z = X, Z
	-- the camera looks north for steps which move relative to it, else where the step goes
	local relative = step.crouched or step.name == "back" or step.name:find("strafe") or step.name:find("diagonal")
	d.yaw = yawFor(step.turn or (not relative and step.speed > 0 and step.heading) or 0)
	for _, name in ipairs(step.keys) do d.held[name] = true end
	if step.press then d.injected[step.press] = true end
	elapsed, jump = 0, 0
	legs = {}
	previous = { x = X, z = Z, lastX = X, lastZ = Z, at = 0 }
end
