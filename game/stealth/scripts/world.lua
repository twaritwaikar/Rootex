-- Geometry helpers: walking collisions and line of sight.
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

return World
