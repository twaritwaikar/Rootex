-- Places the exploring camera: behind and beside the looked at point, never showing past a wall.
-- Walls are the level's own boxes, not physics rays: a ray is thin, the near plane is not.
--
-- Pulled in by a wall behind, the camera moves toward the looked at point and its shoulder offset shrinks
-- with the distance, so the player keeps their place on screen. Where a wall beside it leaves no room for
-- the offset, the view turns by as much as is missing instead. Only that last part ever differs from
-- where the player is looking, and movement still follows the player's yaw.
local settings, Follow = ...

local Rig = {}
Rig.__index = Rig

local CLEAR = 0.16 -- kept between the camera and a wall; the near plane reaches 0.15 from it
local MOST_TURN = 0.35 -- radians the view may turn to make up for the shoulder
local CLOSE = 1.2 -- metres: nearer than this the camera rises over the player's head
local RISE = 0.6 -- metres up for each metre nearer than that
local MOST_TILT = 0.45 -- radians it may then look further down
local ASPECT = 16 / 9 -- the camera's aspect ratio in every scene

local function clamp(value, low, high)
	return math.max(low, math.min(high, value))
end

local atan2 = math.atan2 or math.atan

-- The boxes of the level's scene the camera keeps out of: walls with their copings and plinths, pillars
-- and the like. Lamps are posts: the camera may pass behind one, but not into it
function Rig.solids(children)
	local solids, walls = {}, {}
	for _, child in pairs(children) do
		local name = child.name
		local post = name:match("^Lamp%d+%a+$") ~= nil
		if post or name:match("^Wall%d") or name:match("^Pillar%d") or name == "WardStone" or name == "StudyDoor" then
			local transform = child.entity.transform
			local p, s = transform.position, transform.scale
			local box = {
				p.x - s.x / 2 - CLEAR, p.y - s.y / 2 - CLEAR, p.z - s.z / 2 - CLEAR,
				p.x + s.x / 2 + CLEAR, p.y + s.y / 2 + CLEAR, p.z + s.z / 2 + CLEAR, post = post,
			}
			table.insert(solids, box)
			if name:match("^Wall%d+$") then
				table.insert(walls, box)
			end
		end
	end
	-- Outside the outer walls there is nothing to see: they go up for ever
	local edge = { math.huge, nil, math.huge, -math.huge, nil, -math.huge }
	for _, box in ipairs(walls) do
		edge[1], edge[3] = math.min(edge[1], box[1]), math.min(edge[3], box[3])
		edge[4], edge[6] = math.max(edge[4], box[4]), math.max(edge[6], box[6])
	end
	for _, box in ipairs(walls) do
		for _, axis in ipairs({ 1, 3, 4, 6 }) do
			if math.abs(box[axis] - edge[axis]) < 0.01 then
				box[5] = 1000
			end
		end
	end
	return solids
end

function Rig.new(solids)
	return setmetatable({ solids = solids }, Rig)
end

-- How far along the way from one point to another, 0 to 1, the first box is. posts: these count too
function Rig:free(x1, y1, z1, x2, y2, z2, posts)
	local dx, dy, dz = x2 - x1, y2 - y1, z2 - z1
	local free = 1
	for _, box in ipairs(self.solids) do
		if posts or not box.post then
			local enter, leave = 0, free
			local from, way = x1, dx
			for axis = 1, 3 do
				if axis == 2 then
					from, way = y1, dy
				elseif axis == 3 then
					from, way = z1, dz
				end
				if math.abs(way) < 1e-9 then
					if from <= box[axis] or from >= box[axis + 3] then
						leave = -1
					end
				else
					local a, b = (box[axis] - from) / way, (box[axis + 3] - from) / way
					if a > b then
						a, b = b, a
					end
					enter, leave = math.max(enter, a), math.min(leave, b)
				end
			end
			if enter < leave then
				free = math.max(0, enter - 1e-4)
			end
		end
	end
	return free
end

function Rig:inPost(x, y, z)
	for _, b in ipairs(self.solids) do
		if b.post and x > b[1] and x < b[4] and y > b[2] and y < b[5] and z > b[3] and z < b[6] then
			return true
		end
	end
	return false
end

-- The camera for this frame.
-- state: keeps distance, side and lag between frames; follow: the spring (follow.lua)
-- in: the player (x, z, height), yaw and pitch of the view, fov, rest fov, dt
-- Returns where the camera goes and where it looks
function Rig:place(state, follow, player, yaw, pitch, fov, restFov, dt)
	local px, pz, ty = player.x, player.z, settings.targetHeight
	local ox, oz = follow:update(px, pz, dt)
	local fx, fz = -math.sin(yaw), -math.cos(yaw)
	local rx, rz = -fz, fx
	local sine, cosine = math.sin(pitch), math.cos(pitch)
	local longest = settings.distance
	if sine > 0 then
		-- Looking up: stay above the floor
		longest = math.min(longest, (ty - 0.3) / sine)
	end
	local shoulder = settings.shoulder or 0
	local rise = (player.height or ty) - ty -- the player's point over the looked at one
	local tall = 2 * math.tan(fov / 2)
	local wide = tall * ASPECT
	-- where the player is on screen with nothing in the way
	local restF, restV = longest * cosine, rise + sine * longest
	local restDepth = restF * cosine + restV * sine
	local x0 = -shoulder / (restDepth * wide)
	local y0 = (-restF * sine + restV * cosine) / (restDepth * tall)
	-- At a distance: how far up the camera rises, how much further down it looks, and the shoulder offset
	-- which keeps the player in place on screen
	local function framing(distance)
		local lift = math.max(0, CLOSE - distance) * RISE
		local forward, up = distance * cosine, rise + sine * distance - lift
		local squeeze = clamp((CLOSE - distance) / (CLOSE - 0.4), 0, 1)
		local tilt = squeeze * clamp(atan2(up, forward) - atan2(y0 * tall, 1) - pitch, -MOST_TILT, 0)
		local depth = forward * math.cos(pitch + tilt) + up * math.sin(pitch + tilt)
		return lift, tilt, shoulder * math.max(0, depth) / restDepth
	end
	local function beside(distance)
		local _, _, side = framing(distance)
		return side
	end
	-- What the player's place on screen depends on
	local distance = math.min(longest, state.reach or longest)
	local view = {
		fx = fx, fz = fz, pitch = pitch, distance = distance, fov = fov, restFov = restFov,
		shoulder = beside(distance), rise = rise,
	}
	ox, oz = Follow.soften(view, ox, oz)
	ox, oz = follow:clear(self:free(px, ty, pz, px + ox, ty, pz + oz), ox, oz, dt)
	local function room()
		local tx, tz = px + ox, pz + oz
		return longest * self:free(tx, ty, tz, tx - fx * cosine * longest, ty - sine * longest,
			tz - fz * cosine * longest)
	end
	distance = room()
	-- A camera pushed close by a wall leaves less room to drift. Trailing less moves the camera, which
	-- may bring it closer again, so look again until the two agree
	for _ = 1, 4 do
		view.distance = math.min(view.distance, distance)
		view.shoulder = beside(view.distance)
		local lx, lz = Follow.limit(view, ox, oz)
		if lx == ox and lz == oz then
			break
		end
		ox, oz = lx, lz
		distance = room()
	end
	local tx, tz = px + ox, pz + oz
	-- In at once, so that it never sits inside a wall, but out gently: a corner passing behind makes the
	-- picture jump otherwise
	local ease = 1 - math.exp(-5 * dt)
	if state.reach and distance > state.reach then
		distance = state.reach + (distance - state.reach) * ease
	end
	state.reach = distance

	local x, y, z = tx - fx * cosine * distance, ty - sine * distance, tz - fz * cosine * distance
	local lift, tilt, side = framing(distance)
	-- The shoulder, as much of it as there is room for beside the camera. Against a wall at an angle it
	-- slides along the wall instead of stopping short of it, which keeps more of the offset
	if side ~= 0 then
		local wantX, wantZ = rx * side, rz * side
		local bestX, bestZ, most = 0, 0, -1
		for order = 1, 3 do
			local mx, mz
			if order == 1 then
				local k = self:free(x, y, z, x + wantX, y, z + wantZ)
				mx, mz = wantX * k, wantZ * k
			elseif order == 2 then
				mx = wantX * self:free(x, y, z, x + wantX, y, z)
				mz = wantZ * self:free(x + mx, y, z, x + mx, y, z + wantZ)
			else
				mz = wantZ * self:free(x, y, z, x, y, z + wantZ)
				mx = wantX * self:free(x, y, z + mz, x + wantX, y, z + mz)
			end
			local got = (mx * rx + mz * rz) / side
			if got > most + 1e-6 then
				bestX, bestZ, most = mx, mz, got
			end
		end
		-- in at once, out gently
		local open = most
		if state.side and open > state.side then
			open = state.side + (open - state.side) * ease
		end
		state.side = open
		local k = most > 0 and open / most or 0
		x, z = x + bestX * k, z + bestZ * k
	end
	-- nearly on the player, rise to look over their head
	if lift > 0 then
		y = y + lift * self:free(x, y, z, x, y + lift, z)
	end
	if self:inPost(x, y, z) then
		local open = self:free(tx, ty, tz, x, y, z, true)
		x, y, z = tx + (x - tx) * open, ty + (y - ty) * open, tz + (z - tz) * open
	end

	-- the shoulder and the lag may have carried it round the end of a wall, out of sight of the player
	local sight = self:free(px, ty, pz, x, y, z)
	if state.sight and sight > state.sight then
		sight = state.sight + (sight - state.sight) * ease
	end
	state.sight = sight
	x, y, z = px + (x - px) * sight, ty + (y - ty) * sight, pz + (z - pz) * sight

	-- Turn the view by what the camera's place lacks, so that the player stays where they are on screen
	-- the player from the camera, without the lag, which is meant to move them
	local qx, qy, qz = px - (x - ox), ty + rise - y, pz - (z - oz)
	local forward, right = qx * fx + qz * fz, qx * rx + qz * rz
	local p, k = pitch + tilt, x0 * wide
	local turn = 0
	local a = right - k * math.cos(p) * forward
	local b = forward + k * math.cos(p) * right
	local length = math.sqrt(a * a + b * b)
	if length > 1e-6 then
		local angle = math.acos(clamp(k * math.sin(p) * qy / length, -1, 1))
		local one, other = angle - atan2(b, a), -angle - atan2(b, a)
		one = (one + math.pi) % (2 * math.pi) - math.pi
		other = (other + math.pi) % (2 * math.pi) - math.pi
		turn = clamp(math.abs(one) < math.abs(other) and one or other, -MOST_TURN, MOST_TURN)
	end
	state.trailX, state.trailZ = ox, oz
	return x, y, z, yaw - turn, pitch + tilt
end

return Rig
