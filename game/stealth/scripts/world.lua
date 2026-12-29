-- Geometry helpers: walking collisions, line of sight and how visible a point is.
-- Positions are plain numbers; RTX.Vector3 is only built where the engine needs one.
local Config, Level = ...

local World = { ignore = nil } -- the player's scene, skipped by rays

function World.vec(x, y, z)
	return RTX.Vector3.new(x, y, z)
end

function World.clamp(value, low, high)
	return math.max(low, math.min(high, value))
end

-- Yaw 0 faces -Z, matching the camera, the lights and the character model
function World.forward(yaw)
	return -math.sin(yaw), -math.cos(yaw)
end

local atan2 = math.atan2 or math.atan

function World.yawTo(dx, dz)
	return atan2(-dx, -dz)
end

function World.turnToward(yaw, target, step)
	local difference = (target - yaw + math.pi) % (2 * math.pi) - math.pi
	return yaw + World.clamp(difference, -step, step), math.abs(difference)
end

-- Angle between a facing and a direction, both on the ground plane
function World.angleFrom(yaw, dx, dz)
	local length = math.sqrt(dx * dx + dz * dz)
	if length < 0.0001 then
		return 0
	end
	local fx, fz = World.forward(yaw)
	return math.acos(World.clamp((fx * dx + fz * dz) / length, -1, 1))
end

-- Pushes a circle out of every obstacle it overlaps
function World.collide(x, z, radius)
	for _, box in ipairs(Level.obstacles) do
		local bx, bz, hx, hz = box[1], box[2], box[3], box[4]
		local nearX = World.clamp(x, bx - hx, bx + hx)
		local nearZ = World.clamp(z, bz - hz, bz + hz)
		local dx, dz = x - nearX, z - nearZ
		local distance = math.sqrt(dx * dx + dz * dz)
		if distance > 0 and distance < radius then
			x = nearX + dx / distance * radius
			z = nearZ + dz / distance * radius
		elseif distance == 0 then
			-- The centre is inside: leave by the closest side
			local px = hx + radius - math.abs(x - bx)
			local pz = hz + radius - math.abs(z - bz)
			if px < pz then
				x = x + (x >= bx and px or -px)
			else
				z = z + (z >= bz and pz or -pz)
			end
		end
	end
	return x, z
end

function World.raycast(x1, y1, z1, x2, y2, z2)
	return RTX.Raycast(World.vec(x1, y1, z1), World.vec(x2, y2, z2), World.ignore)
end

local function fade(distance, range)
	return World.clamp((range - distance) / (range * Config.light.falloff), 0, 1)
end

-- Where a warden's lantern is, matching its transform in the scene
function World.lanternPosition(warden)
	local fx, fz = World.forward(warden.yaw)
	return warden.x + fx * 0.45 - fz * 0.25, 1.35, warden.z + fz * 0.45 + fx * 0.25
end

-- 0 is pitch dark, 1 is fully lit
function World.visibility(x, y, z, wardens)
	local total = Config.light.moon
	for _, lamp in ipairs(Level.lamps) do
		local dx, dz = x - lamp[1], z - lamp[3]
		local strength = fade(math.sqrt(dx * dx + dz * dz), lamp[4])
		if strength > 0 and not World.raycast(lamp[1], lamp[2], lamp[3], x, y, z) then
			total = total + strength
		end
	end
	for _, warden in ipairs(wardens) do
		if not warden.asleep then
			local lx, ly, lz = World.lanternPosition(warden)
			local dx, dz = x - lx, z - lz
			local strength = fade(math.sqrt(dx * dx + dz * dz), Config.warden.lanternRange)
			if strength > 0 and World.angleFrom(warden.yaw, dx, dz) <= Config.warden.lanternHalfAngle
				and not World.raycast(lx, ly, lz, x, y, z) then
				total = total + strength
			end
		end
	end
	return math.min(total, 1)
end

return World
