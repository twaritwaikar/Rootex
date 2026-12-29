-- Patrols, sight, hearing, suspicion and the shadow strike
local Config, Level, World = ...
local Settings = Config.warden

local Wardens = {}

local function animate(warden, name)
	if warden.animation ~= name then
		warden.animation = name
		warden.model.animatedModel:setAnimation("Armature|" .. name)
		warden.model.animatedModel:setSpeedMultiplier(name == "walk" and Settings.walkSpeed / Config.stride.walk or 1)
	end
end

local function place(warden)
	warden.entity.transform:setPosition(World.vec(warden.x, 0, warden.z))
	warden.entity.transform:setRotation(warden.yaw, 0, 0)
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
			slump = 0,
			animation = "idle",
		}
		warden.model.transform:setRotation(Config.modelYawOffset, 0, 0)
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
	local needed = Settings.seeNear + (Settings.seeFar - Settings.seeNear) * distance / Settings.viewDistance
	if distance > Settings.closeDistance and player.visibility < needed then
		return nil
	end
	local fx, fz = World.forward(warden.yaw)
	if World.raycast(warden.x + fx * 0.4, Settings.eyeHeight, warden.z + fz * 0.4,
		player.x, Config.player.chestHeight, player.z) then
		return nil
	end
	return distance
end

local function patrol(warden, dt)
	if warden.wait > 0 then
		warden.wait = warden.wait - dt
		animate(warden, "idle")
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
		animate(warden, "idle")
		return
	end
	local step = math.min(Settings.walkSpeed * dt, distance)
	warden.x = warden.x + dx / distance * step
	warden.z = warden.z + dz / distance * step
	animate(warden, "walk")
end

-- Returns true once a warden has caught the player
function Wardens.update(list, player, dt)
	local caught = false
	for _, warden in ipairs(list) do
		if warden.asleep then
			if warden.slump < 1 then
				warden.slump = math.min(1, warden.slump + dt * 1.5)
				-- Tips forward onto the ground
				warden.model.transform:setRotation(Config.modelYawOffset, -math.pi / 2 * warden.slump, 0)
				warden.model.transform:setPosition(World.vec(0, 0.15 * warden.slump, 0))
			end
		else
			local seen = sight(warden, player)
			local dx, dz = player.x - warden.x, player.z - warden.z
			local heard = player.running and math.sqrt(dx * dx + dz * dz) < Settings.hearRadius
			if seen then
				local closeness = 1 - seen / Settings.viewDistance
				local lit = player.visibility
				if seen <= Settings.closeDistance then
					lit = math.max(lit, 0.6)
				end
				warden.suspicion = warden.suspicion + Settings.fillRate * (0.4 + 1.6 * closeness) * lit * dt
			elseif heard then
				warden.suspicion = warden.suspicion + Settings.hearRate * dt
			else
				warden.suspicion = warden.suspicion - Settings.drainRate * dt
			end
			warden.suspicion = World.clamp(warden.suspicion, 0, 1)
			if seen or heard then
				warden.lastX, warden.lastZ = player.x, player.z
			end

			if warden.suspicion >= Settings.alertAt and warden.lastX then
				warden.yaw = World.turnToward(warden.yaw,
					World.yawTo(warden.lastX - warden.x, warden.lastZ - warden.z), Settings.turnSpeed * dt)
				animate(warden, "idle")
			else
				patrol(warden, dt)
			end
			place(warden)
			caught = caught or warden.suspicion >= 1
		end
	end
	return caught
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
	warden.suspicion = 0
	animate(warden, "idle")
	warden.model.animatedModel:stop()
	warden.lantern.spotLight:setDiffuseIntensity(0)
end

function Wardens.hide(list)
	for _, warden in ipairs(list) do
		warden.model.animatedModel:setVisible(false)
		warden.lantern.spotLight:setDiffuseIntensity(0)
	end
end

return Wardens
