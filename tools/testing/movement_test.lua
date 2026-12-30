-- A quick check of how the hero moves in chapter 1: keys are held through director.held and the
-- camera is turned by setting director.yaw. Prints "[move] PASS|FAIL step" and a final RESULT.
--
--   tools/testing/run.ps1 -Tag move -OutDir <dir> -Scene game/stealth/scenes/raid.scene.json
--       -TestScript tools/testing/movement_test.lua -Seconds 35 -Shots 8,11,14,17,20,23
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
	{ name = "stand up", keys = {}, time = 1.2, speed = 0, press = "RaidCrouch", crouched = false },
	{ name = "turn right", keys = { "RaidForward" }, time = 0.8, speed = WALK, heading = 90, turn = 90 },
	{ name = "turn back midway", keys = { "RaidForward" }, time = 1.2, speed = WALK, turn = 90, midway = 0, heading = 0 },
	{ name = "about turn", keys = { "RaidForward" }, time = 0.8, speed = WALK, heading = 180, turn = 180 },
}

local t, index, elapsed, step = 0, 0, 0, nil
local failures, start, previous, jump = 0, nil, nil, 0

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
	if #problems > 0 then failures = failures + 1 end
	print(string.format("[move] %s %s (%.2f m) %s", #problems > 0 and "FAIL" or "PASS", step.name, moved,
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
	for _, w in ipairs(d.wardens) do w.asleep = true end
	d.held = d.held or {}
	local p = d.player
	if step then
		-- the game moves at most 50 ms in one frame, so measure time the same way and report the freeze
		elapsed = elapsed + math.min(dt, 0.05)
		if dt > 0.1 then print(string.format("[move] HITCH %.0f ms during %s", dt * 1000, step.name)) end
		local jx, jz = p.x - previous.lastX, p.z - previous.lastZ
		jump = math.max(jump, math.sqrt(jx * jx + jz * jz))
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
		print(string.format("[move] RESULT %s, %d of %d steps failed", failures > 0 and "FAIL" or "PASS",
			failures, #STEPS))
		index = #STEPS + 1
		return
	end
	p.x, p.z = X, Z
	d.yaw = yawFor(step.turn or ((step.name == "back" or step.name == "crouch back") and 0)
		or (step.speed > 0 and (step.name:find("strafe") and 0 or step.heading)) or 0)
	for _, name in ipairs(step.keys) do d.held[name] = true end
	if step.press then d.injected[step.press] = true end
	elapsed, jump = 0, 0
	previous = { x = X, z = Z, lastX = X, lastZ = Z, at = 0 }
end
