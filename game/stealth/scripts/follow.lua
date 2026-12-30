-- The springy exploring camera: the point it looks at trails the player and catches up, so the player
-- drifts from their resting place on screen, never by more than settings.drift of its width or height.
-- Only positions lag; turning the camera stays immediate.
local settings = ...

local Follow = {}
Follow.__index = Follow

local TELEPORT = 1.0 -- metres in one frame: not movement

function Follow.new()
	return setmetatable({ open = 1 }, Follow)
end

-- The next update looks straight at the player again
function Follow:reset()
	self.x, self.open = nil, 1
end

-- Where the looked at point is from the player at (x, z), after dt more seconds. A critically damped
-- spring, solved exactly for a player moving evenly through the frame: the same at any frame rate
function Follow:update(x, z, dt)
	if not self.x or math.abs(x - self.x) + math.abs(z - self.z) > TELEPORT then
		self.ex, self.ez, self.vx, self.vz = 0, 0, 0, 0
	elseif dt > 0 then
		local rate = settings.followRate
		local decay = math.exp(-rate * dt)
		local function step(offset, velocity, moving)
			local behind = 2 * moving / rate
			local g, gv = offset + behind, velocity - moving
			local c = gv + rate * g
			return (g + c * dt) * decay - behind, (gv - rate * c * dt) * decay + moving
		end
		self.ex, self.vx = step(self.ex, self.vx, (x - self.x) / dt)
		self.ez, self.vz = step(self.ez, self.vz, (z - self.z) / dt)
	end
	self.x, self.z = x, z
	return self.ex, self.ez
end

-- How far the offset (ox, oz) moves the player on screen, as a share of its width or height
-- view: yaw's forward (fx, fz), pitch, distance, shoulder, rise (player's point over the target), fov
-- (vertical) and restFov, the fov when standing
local function drift(view, ox, oz)
	local sine, cosine = math.sin(view.pitch), math.cos(view.pitch)
	local tall = 2 * math.tan(view.fov / 2)
	local wide = tall * 16 / 9 -- the camera's aspect ratio in every scene
	local function screen(x, z)
		local along = x * view.fx + z * view.fz
		local right = -x * view.fz + z * view.fx
		local depth = math.max(0.1, view.distance - cosine * along + sine * view.rise)
		return (-right - view.shoulder) / (depth * wide), (sine * along + cosine * view.rise) / (depth * tall)
	end
	local x0, y0 = screen(0, 0)
	local x, y = screen(ox, oz)
	return math.max(math.abs(x - x0), math.abs(y - y0))
end

-- What is left of settings.drift for trailing: the wider view of a sprint (sprint.lua) already moves a
-- player who is off centre toward it
local function room(view)
	local x = view.shoulder / (view.distance * 16 / 9)
	local y = math.cos(view.pitch) * view.rise
		/ math.max(0.1, view.distance + math.sin(view.pitch) * view.rise)
	local off = math.max(math.abs(x), math.abs(y)) / 2
	local widened = off * math.abs(1 / math.tan(view.restFov / 2) - 1 / math.tan(view.fov / 2))
	return math.max(settings.drift / 2, settings.drift - widened)
end

-- The largest share of the offset which moves the player no further than `most` on screen
local function within(view, ox, oz, most)
	if drift(view, ox, oz) <= most then
		return ox, oz
	end
	local low, high = 0, 1
	for _ = 1, 16 do
		local middle = (low + high) / 2
		if drift(view, ox * middle, oz * middle) > most then
			high = middle
		else
			low = middle
		end
	end
	return ox * low, oz * low
end

-- tanh, which LuaJIT and newer Lua don't both have
local function ease(x)
	return 2 / (1 + math.exp(-2 * x)) - 1
end

-- Eases an offset into the limits, so that it never stops dead against them
function Follow.soften(view, ox, oz)
	-- toward or away from the camera it mostly changes the player's size, so that has a limit of its own
	local along = ox * view.fx + oz * view.fz
	local eased = settings.followDepth * ease(along / settings.followDepth)
	ox, oz = ox + (eased - along) * view.fx, oz + (eased - along) * view.fz
	local moved = drift(view, ox, oz)
	if moved < 1e-4 then
		return ox, oz
	end
	local most = room(view)
	return within(view, ox, oz, most * ease(moved / most))
end

function Follow.limit(view, ox, oz)
	return within(view, ox, oz, room(view))
end

-- A wall between the player and the offset point pulls it in at once; it goes out again gently
function Follow:clear(World, x, y, z, ox, oz, dt)
	local length = math.sqrt(ox * ox + oz * oz)
	local open = 1
	if length > 0.01 then
		local hit = World.raycast(x, y, z, x + ox, y, z + oz)
		if hit then
			open = math.max(0, hit.distance - 0.2) / length
		end
	end
	if open > self.open then
		open = self.open + (open - self.open) * (1 - math.exp(-5 * dt))
	end
	self.open = open
	return ox * open, oz * open
end

return Follow
