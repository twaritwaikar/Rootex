-- Patrols, sight, hearing, suspicion and the shadow strike
local Config, Level, World = ...
local Anim = dofile("game/stealth/scripts/anim.lua")
local Locomotion = dofile("game/stealth/scripts/locomotion.lua")
local Settings = Config.warden

local Wardens = {}

-- name: "walk", "run", or what to do standing ("breathe", "look"). turning: radians per second
local function animate(warden, name, dt, turning)
	local moving = name == "walk" or name == "run"
	local top = name == "run" and Settings.chaseSpeed or Settings.walkSpeed
	if not moving then
		warden.pace = 0
	end
	Locomotion.update(warden.model, dt, {
		moving = moving, run = name == "run", speed = warden.pace or top, top = top,
		idle = not moving and name or nil, turning = turning, stride = name == "run" and Settings.runStride or 1,
	})
end

local function place(warden)
	warden.entity.transform:setPosition(World.vec(warden.x, 0, warden.z))
	warden.entity.transform:setRotation(warden.yaw, 0, 0)
end

-- Speeds up towards the gait's speed, and returns how far that takes the warden this frame
local function stride(warden, top, dt)
	warden.pace = math.min(top, (warden.pace or 0) + top * 4 * dt)
	return warden.pace * dt
end

-- Leans into turns. `turned` is the change of yaw this frame
local function lean(warden, turned, dt)
	local roll = 0
	if warden.model.animatedModel:isIKEnabled() and dt > 0 then
		turned = (turned + math.pi) % (2 * math.pi) - math.pi
		roll = World.clamp(turned / dt * (warden.pace or 0) * 0.012, -0.09, 0.09)
	end
	warden.roll = (warden.roll or 0) + (roll - (warden.roll or 0)) * (1 - math.exp(-6 * dt))
	warden.model.transform:setRotation(Config.modelYawOffset, 0, warden.roll)
end

function Wardens.create(actors)
	local list = {}
	for i, path in ipairs(Level.patrols) do
		local name = "Warden" .. i
		local start, ahead = path[1], path[2]
		local warden = {
			entity = actors[name],
			model = actors[name .. "Model"],
			lantern = actors[name .. "Lantern"],
			path = path,
			goal = 2,
			x = start[1],
			z = start[2],
			yaw = World.yawTo(ahead[1] - start[1], ahead[2] - start[2]),
			wait = 0,
			suspicion = 0,
			asleep = false,
			sleepFor = 0,
		}
		warden.model.transform:setRotation(Config.modelYawOffset, 0, 0)
		Locomotion.reset(warden.model, "idle")
		place(warden)
		list[i] = warden
	end
	return list
end

-- Returns the distance when the warden can see the player
local function sight(warden, player)
	local dx, dz = player.x - warden.x, player.z - warden.z
	local distance = math.sqrt(dx * dx + dz * dz)
	if distance > Settings.viewDistance or World.angleFrom(warden.yaw, dx, dz) > Settings.viewHalfAngle then
		return nil
	end
	local fx, fz = World.forward(warden.yaw)
	if World.raycast(warden.x + fx * 0.4, Settings.eyeHeight, warden.z + fz * 0.4,
		player.x, player.height, player.z) then
		return nil
	end
	return distance
end

local function patrol(warden, dt)
	if warden.wait > 0 then
		warden.wait = warden.wait - dt
		-- the look carries straight on into the turn: a moment of another clip between them twitched
		animate(warden, "look", dt)
		return
	end
	local target = warden.path[warden.goal]
	local dx, dz = target[1] - warden.x, target[2] - warden.z
	local distance = math.sqrt(dx * dx + dz * dz)
	if distance < 0.1 then
		warden.goal = warden.goal % #warden.path + 1
		warden.wait = Settings.pause
		return
	end
	local off
	warden.yaw, off = World.turnToward(warden.yaw, World.yawTo(dx, dz), Settings.turnSpeed * dt)
	if off > 0.5 then
		animate(warden, "breathe", dt, Settings.turnSpeed)
		return
	end
	-- eases off before the waypoint
	local top = math.min(Settings.walkSpeed, distance * 2.5 + 0.25)
	local step = math.min(stride(warden, top, dt), distance)
	warden.x = warden.x + dx / distance * step
	warden.z = warden.z + dz / distance * step
	animate(warden, "walk", dt)
end

-- Runs after the player. Returns the warden once close enough to start the fight.
local function chase(warden, player, seen, dt)
	if seen then
		warden.lost = 0
		warden.lastX, warden.lastZ = player.x, player.z
	else
		warden.lost = warden.lost + dt
	end
	local dx, dz = player.x - warden.x, player.z - warden.z
	local distance = math.sqrt(dx * dx + dz * dz)
	if distance < Settings.engageRange and not World.raycast(warden.x, 1.2, warden.z, player.x, 1.2, player.z) then
		return warden
	end
	if warden.lost > Settings.giveUpSeconds then
		warden.chasing = false
		warden.suspicion = 0.6
		return nil
	end
	local gx, gz = warden.lastX - warden.x, warden.lastZ - warden.z
	local left = math.sqrt(gx * gx + gz * gz)
	warden.yaw = World.turnToward(warden.yaw, World.yawTo(gx, gz), Settings.turnSpeed * 2 * dt)
	if left > 0.3 then
		local step = math.min(stride(warden, Settings.chaseSpeed, dt), left)
		warden.x, warden.z = World.collide(warden.x + gx / left * step, warden.z + gz / left * step, Settings.radius)
		animate(warden, "run", dt)
	else
		animate(warden, "look", dt)
	end
	return nil
end

-- Returns the warden who has reached the player, and the one which has just spotted them
function Wardens.update(list, player, dt)
	local engaged, spotted
	for _, warden in ipairs(list) do
		if warden.asleep then
			warden.sleepFor = warden.sleepFor + dt
			if Anim.has("fall") then
				if warden.sleepFor > 2.0 then
					Anim.loop(warden.model, "sleep", 0.8)
				end
			else
				-- Tips forward onto the ground
				local slump = math.min(1, warden.sleepFor * 1.5)
				warden.model.transform:setRotation(Config.modelYawOffset, -math.pi / 2 * slump, 0)
				warden.model.transform:setPosition(World.vec(0, 0.15 * slump, 0))
			end
		else
			local seen = sight(warden, player)
			local dx, dz = player.x - warden.x, player.z - warden.z
			local away = math.sqrt(dx * dx + dz * dz)
			local heard = player.running and away < Settings.hearRadius
			local oldYaw = warden.yaw
			if warden.chasing then
				engaged = chase(warden, player, seen or heard, dt) or engaged
			else
				if seen then
					local closeness = 1 - seen / Settings.viewDistance
					warden.suspicion = warden.suspicion + Settings.fillRate * (0.4 + 1.6 * closeness) * dt
				elseif heard then
					warden.suspicion = warden.suspicion + Settings.hearRate * dt
				else
					warden.suspicion = warden.suspicion - Settings.drainRate * dt
				end
				warden.suspicion = World.clamp(warden.suspicion, 0, 1)
				if seen or heard then
					warden.lastX, warden.lastZ = player.x, player.z
				end

				if warden.suspicion >= 1 then
					warden.chasing, warden.lost = true, 0
					spotted = warden
				elseif warden.suspicion >= Settings.alertAt and warden.lastX then
					warden.yaw = World.turnToward(warden.yaw,
						World.yawTo(warden.lastX - warden.x, warden.lastZ - warden.z), Settings.turnSpeed * dt)
					animate(warden, "breathe", dt,
						World.angleFrom(warden.yaw, warden.lastX - warden.x, warden.lastZ - warden.z) > 0.2
							and Settings.turnSpeed or 0)
				else
					patrol(warden, dt)
				end
			end
			place(warden)
			lean(warden, warden.yaw - oldYaw, dt)
			if warden.chasing or warden.suspicion >= Settings.alertAt then
				warden.model.animatedModel:setLookTarget(World.vec(player.x, player.height, player.z))
			else
				warden.model.animatedModel:clearLookTarget()
			end
		end
	end
	return engaged, spotted
end

-- The warden the player is behind and close enough to strike, if any
function Wardens.behind(list, player)
	for _, warden in ipairs(list) do
		if not warden.asleep then
			local dx, dz = player.x - warden.x, player.z - warden.z
			local distance = math.sqrt(dx * dx + dz * dz)
			if distance < Settings.strikeRange and distance > 0.01 then
				local fx, fz = World.forward(warden.yaw)
				if (fx * dx + fz * dz) / distance < Settings.strikeBehind
					and not World.raycast(warden.x, 1.2, warden.z, player.x, 1.2, player.z) then
					return warden
				end
			end
		end
	end
	return nil
end

function Wardens.putToSleep(warden)
	warden.asleep = true
	warden.chasing = false
	warden.suspicion = 0
	warden.sleepFor = 0
	warden.model.animatedModel:clearLookTarget()
	warden.model.animatedModel:setFootIK(false, 0)
	warden.model.transform:setRotation(Config.modelYawOffset, 0, 0)
	if Anim.has("fall") then
		Anim.once(warden.model, "fall", 0.15, 1.5)
	else
		Anim.loop(warden.model, "idle", 0.1)
		warden.model.animatedModel:stop()
	end
	place(warden)
end

-- Where everyone is, for a save's checkpoint
function Wardens.snapshot(list)
	local states = {}
	for i, w in ipairs(list) do
		states[i] = { x = w.x, z = w.z, yaw = w.yaw, goal = w.goal, asleep = w.asleep }
	end
	return states
end

-- Puts a snapshot back. One which doesn't fit the level (it has changed since) is left out
function Wardens.restore(list, states)
	if not states or #states ~= #list then
		return
	end
	for i, warden in ipairs(list) do
		local state = states[i]
		warden.x, warden.z, warden.yaw = state.x, state.z, state.yaw
		if warden.path[state.goal] then
			warden.goal = state.goal
		end
		if state.asleep then
			Wardens.putToSleep(warden)
			-- already lying there
			warden.sleepFor = 2.0
			Anim.loop(warden.model, "sleep", 0)
		else
			place(warden)
		end
	end
end

-- For the length of a fight: only the one fighting stays on stage
function Wardens.setStage(list, fighting)
	for _, warden in ipairs(list) do
		local shown = fighting == nil or warden == fighting
		warden.model.animatedModel:setVisible(shown)
	end
end

-- After a fight nobody remembers what they were doing
function Wardens.calm(list)
	for _, warden in ipairs(list) do
		warden.suspicion, warden.chasing, warden.lastX = 0, false, nil
	end
end

function Wardens.hide(list)
	for _, warden in ipairs(list) do
		warden.model.animatedModel:setVisible(false)
	end
end

return Wardens
