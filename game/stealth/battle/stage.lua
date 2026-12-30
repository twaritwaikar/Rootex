-- A boss's own battle stage: folds up as the fight starts, moves while it lasts, answers the boss's
-- second phase and folds away again. The set and its layout are made by tools/boss_stages.py; the
-- layout is `stage` in the level's Lua data, the entities are the children of BossStage.
local Stage = {}
Stage.__index = Stage

local ENTER, LEAVE = 0.6, 0.45 -- seconds each piece takes to stand up and to fold
local TAU = math.pi * 2

local function vec(x, y, z)
	return RTX.Vector3.new(x, y, z)
end

local function rand(a, b)
	return a + math.random() * (b - a)
end

local function clamp01(x)
	return math.max(0, math.min(1, x))
end

-- Past the mark and back, like a card snapping upright
local function snap(t)
	local u = t - 1
	return 1 + u * u * (2.3 * u + 1.3)
end

-- Ambient paper: what drifts about each stage. rate is per second, positions are from the stage's middle
-- Where the great motif of each stage stands (Stage.aside in the generator swings it round from north)
local GREAT_X, GREAT_Z = -6.45, -12.65

local function around(inner, outer)
	local a, r = rand(0, TAU), rand(inner, outer)
	return math.sin(a) * r, -math.cos(a) * r
end

local function mote(color, x, y, z, size, vel, life, add, gravity)
	return { shape = "sprite", style = "glow", pos = { x, y, z }, vel = vel, size = size, size1 = size * 0.4,
		color = { color[1], color[2], color[3], 0.9 }, color1 = { color[1], color[2], color[3], 0 }, life = life,
		fadeIn = 0.25, add = add or 1, gravity = gravity or 0 }
end

local function scrap(color, x, y, z, size, vel, life)
	return { shape = "shard", style = "shard", pos = { x, y, z }, vel = vel, size = size, width = size * 0.6,
		color = { color[1], color[2], color[3], 0.85 }, life = life, fadeIn = 0.3, add = 0,
		rot = rand(0, TAU), spin = rand(-3, 3) }
end

local THEMES = {
	waking_ward = {
		colour = { 0.3, 0.85, 1.0 }, accent = { 0.18, 0.55, 0.65 },
		-- light rising out of the carvings, stone grit falling
		{ rate = 16, spawn = function(cx, cz)
			local x, z = around(2.5, 13)
			return mote({ 0.3, 0.85, 1.0 }, cx + x, rand(0, 0.4), cz + z, rand(0.05, 0.12), { 0, rand(0.35, 0.9), 0 }, rand(2, 3.5))
		end },
		{ rate = 6, spawn = function(cx, cz)
			local x, z = around(4, 13)
			return scrap({ 0.16, 0.18, 0.22 }, cx + x, rand(4, 7), cz + z, rand(0.05, 0.11), { 0, rand(-1.4, -0.7), 0 }, 4)
		end },
	},
	ysolde = {
		colour = { 0.72, 0.4, 1.0 }, accent = { 1.0, 0.65, 0.2 },
		-- sparks off the alembic, motes over the floor, now and then a falling star
		{ rate = 9, spawn = function(cx, cz)
			return mote({ 0.75, 0.4, 1.0 }, cx + GREAT_X + rand(-1.8, 1.8), rand(3, 5), cz + GREAT_Z, rand(0.08, 0.2),
				{ rand(-0.5, 0.5), rand(0.6, 1.6), rand(0, 0.5) }, rand(1.6, 2.8))
		end },
		{ rate = 9, spawn = function(cx, cz)
			local x, z = around(3, 13)
			return mote({ 1.0, 0.7, 0.3 }, cx + x, rand(0.5, 4), cz + z, rand(0.035, 0.07),
				{ rand(-0.15, 0.15), rand(0.05, 0.3), rand(-0.15, 0.15) }, rand(2.5, 4))
		end },
		{ rate = 1.1, spawn = function(cx, cz)
			local x, z = around(9, 15)
			return { shape = "streak", style = "trail", pos = { cx + x, rand(7, 10), cz + z }, vel = { rand(-4, 4), -6, 0 },
				size = 1.1, width = 0.05, color = { 1.0, 0.85, 0.6, 1 }, color1 = { 0.7, 0.4, 1.0, 0 }, life = 0.7 }
		end },
	},
	tamsin = {
		colour = { 1.0, 0.72, 0.25 }, accent = { 1.0, 0.35, 0.08 },
		-- embers going up, ash coming down
		{ rate = 22, spawn = function(cx, cz)
			local x, z = around(5, 14)
			return mote(math.random() < 0.7 and { 1.0, 0.4, 0.08 } or { 1.0, 0.75, 0.3 }, cx + x, rand(0, 1.4), cz + z,
				rand(0.04, 0.09), { rand(-0.2, 0.5), rand(0.7, 1.8), rand(-0.3, 0.3) }, rand(1.6, 3))
		end },
		{ rate = 14, spawn = function(cx, cz)
			local x, z = around(2.5, 13)
			return scrap({ 0.22, 0.18, 0.16 }, cx + x, rand(3, 6.5), cz + z, rand(0.03, 0.08), { rand(0.1, 0.5), rand(-0.8, -0.35), 0 }, 5)
		end },
	},
	balthazar = {
		colour = { 0.65, 0.88, 1.0 }, accent = { 1.0, 0.08, 0.16 },
		-- everything drifts towards the Diamond
		{ rate = 14, spawn = function(cx, cz)
			local x, z = around(5, 13)
			local y, life = rand(0.5, 5), rand(2.5, 3.5)
			return mote(math.random() < 0.6 and { 1.0, 0.1, 0.18 } or { 0.65, 0.88, 1.0 }, cx + x, y, cz + z, rand(0.05, 0.11),
				{ (GREAT_X - x) / life * 0.6, (4.1 - y) / life * 0.6, (GREAT_Z - z) / life * 0.6 }, life)
		end },
		{ rate = 5, spawn = function(cx, cz)
			return { shape = "sprite", style = "flare", pos = { cx + GREAT_X + rand(-2, 2), rand(2, 6.2), cz + GREAT_Z + rand(0.2, 0.6) }, size = 0.05,
				size1 = rand(0.35, 0.7), color = { 0.85, 0.95, 1.0, 0.9 }, color1 = { 0.85, 0.95, 1.0, 0 }, life = 0.5 }
		end },
	},
}

local function children(root)
	local found = {}
	for _, scene in pairs(root.scene.children) do
		found[scene.name] = scene
	end
	return found
end

local function show(scene, on)
	local model = scene.entity.model
	if model then
		model:setVisible(on)
	end
	for _, child in pairs(scene.children) do
		show(child, on)
	end
end

-- Puts the whole set away. Left standing while the light probes are baked, so that they see it
function Stage.hide(root)
	if os.getenv("RTX_BAKE_PROBES") == "1" then
		return
	end
	for _, scene in pairs(root.scene.children) do
		show(scene, false)
		local light = scene.entity.pointLight
		if light then
			light:setDiffuseIntensity(0)
		end
	end
end

-- root: the BossStage entity, data: Level.stage, fx: the fight's effects
function Stage.create(root, data, fx)
	local self = setmetatable({
		root = root, data = data, fx = fx, theme = THEMES[data.boss], time = 0, clock = 0, rate = 1, glow = 1,
		pieces = {}, lights = {}, due = {}, depth = 0,
	}, Stage)
	local found = children(root)
	for i, piece in ipairs(data.pieces) do
		local scene = found[piece.name]
		if scene then
			self.pieces[#self.pieces + 1] = { info = piece, scene = scene, transform = scene.entity.transform, seed = i * 2.399,
				shown = false }
		end
	end
	for _, light in ipairs(data.lights) do
		local scene = found[light.name]
		if scene then
			self.lights[#self.lights + 1] = { light = scene.entity.pointLight, intensity = light.intensity }
		end
	end
	self.floor = found.StageFloor
	return self
end

-- Puts the set up: each piece stands up, from `depth` metres under the floor if given
function Stage:begin(depth)
	self.shown, self.depth = true, depth or 0
	show(self.floor, true)
	self:burst(1)
	self:pose()
end

-- Straight to standing
function Stage:finish()
	if not self.shown then
		self:begin()
	end
	self.time = math.max(self.time, 3)
	self:pose()
end

-- A rush of the stage's own paper from its floor
function Stage:burst(strength)
	local theme, cx, cz = self.theme, self.data.x, self.data.z
	for _ = 1, math.floor(70 * strength) do
		local x, z = around(4, 13)
		local color = math.random() < 0.6 and theme.colour or theme.accent
		RTX.VFX.Spawn(mote(color, cx + x, rand(0, 0.6), cz + z, rand(0.08, 0.2), { x * 0.05, rand(1.5, 4.5), z * 0.05 },
			rand(0.8, 1.7), 1, 2.5))
	end
	for i, radius in ipairs({ 9, 13 }) do
		RTX.VFX.Spawn({ shape = "ring", style = "shock", pos = { cx, 0.08, cz }, normal = { 0, 1, 0 }, size = 0.5,
			size1 = radius, width = 0.5, width1 = 0.05, color = { theme.colour[1], theme.colour[2], theme.colour[3], 0.8 },
			color1 = { theme.colour[1], theme.colour[2], theme.colour[3], 0 }, life = 0.7, delay = (i - 1) * 0.15 })
	end
	self.fx:screen("flash", 0.35 * strength, 0.3, theme.colour)
end

-- The boss's second phase: lights flare, eyes widen, everything turns faster
function Stage:surge()
	self.phased = true
	self.glow, self.rate = 1.9, 4
	self:burst(1)
end

-- The boss is down: the set goes quiet
function Stage:calm()
	self.calmed = true
end

function Stage:leave()
	if not self.leaving then
		self.leaving = 0
		self:burst(0.7)
	end
end

-- How far up a piece is, 0 to 1
function Stage:raised(piece)
	if self.leaving then
		local k = clamp01((self.leaving - (0.7 - piece.info.delay) * 0.35) / LEAVE)
		return 1 - k * k, 1 - k * k
	end
	local k = clamp01((self.time - piece.info.delay) / ENTER)
	return snap(k), k
end

function Stage:pose()
	local cx, t = self.data, self.clock
	for _, piece in ipairs(self.pieces) do
		local info = piece.info
		local up, raw = self:raised(piece)
		local motion = info.motion
		local x, y, z = info.x, info.y, info.z
		local yaw, pitch, roll = info.yaw, 0, 0
		local sx, sy
		if motion == "rise" then
			pitch = -(1 - up) * 1.55
		elseif motion == "sway" then
			pitch = -(1 - up) * 1.55 + math.sin(t * info.speed * 0.7 + piece.seed) * info.amp * 0.5
			roll = math.sin(t * info.speed + piece.seed) * info.amp
		elseif motion == "sink" then
			y = y - (1 - math.min(up, 1)) * info.height
		elseif motion == "drop" then
			y = y + (1 - up) * 9
		elseif motion == "ground" then
			sx, sy = up, 1
		elseif motion == "spin" then
			sx, sy = up, 1
			yaw = yaw + t * info.speed
		elseif motion == "turn" then
			sx, sy = up, up
			roll = t * info.speed
		elseif motion == "float" then
			sx, sy = up, up
			y = y + math.sin(t * info.speed + piece.seed) * info.amp - (1 - up) * 2
			roll = math.sin(t * info.speed * 0.6 + piece.seed) * 0.06
		elseif motion == "swing" then
			roll = math.sin(t * info.speed + piece.seed) * info.amp * (self.phased and 2 or 1)
			-- about the top of its thread
			local hang = info.pivot or 6
			local out = math.sin(roll) * hang
			x, z = x + math.cos(yaw) * out, z - math.sin(yaw) * out
			y = y + hang * (1 - math.cos(roll)) + (1 - up) * 9
		elseif motion == "flicker" then
			sx = up * (1 + 0.1 * math.sin(t * 13 + piece.seed * 3) + 0.06 * math.sin(t * 23 + piece.seed))
			sy = up * (1 + 0.18 * math.sin(t * 9.3 + piece.seed) + 0.1 * math.sin(t * 17 + piece.seed * 2))
			if self.phased then
				sx, sy = sx * 1.2, sy * 1.35
			end
			roll = math.sin(t * 5 + piece.seed) * 0.06
		elseif motion == "eye" then
			sx = 1
			-- opens late, and blinks now and then
			local blink = (t * 0.23 + piece.seed) % 1 < 0.035 and 0.08 or 1
			sy = math.max(up, 0.03) * blink * (self.phased and 1.3 or 1) * (self.calmed and 0.12 or 1)
		end
		if self.depth > 0 and motion ~= "sink" and motion ~= "drop" and motion ~= "swing" then
			y = y - (1 - math.min(up, 1)) * self.depth
		end
		piece.transform:setPosition(vec(x, y, z))
		if motion ~= "sink" then
			piece.transform:setRotation(yaw, pitch, roll)
		end
		if sx then
			piece.transform:setScale(vec(math.max(sx, 0.001), math.max(sy, 0.001), math.max(sx, 0.001)))
		end
		local visible = raw > 0 and not (self.leaving and raw < 0.02)
		if visible ~= piece.shown then
			piece.shown = visible
			show(piece.scene, visible)
		end
	end
	if self.depth > 0 then
		local k = clamp01(self.time / 0.9)
		self.floor.entity.transform:setPosition(vec(0, -0.1 - (1 - k) * (1 - k) * (self.depth + 3), 0))
	end
	local fade = self.leaving and 1 - clamp01(self.leaving / (LEAVE + 0.2)) or clamp01(self.time / 1.1)
	for i, entry in ipairs(self.lights) do
		local flicker = 1 + 0.07 * math.sin(t * 7.3 + i * 2) * math.sin(t * 3.1 + i)
		entry.light:setDiffuseIntensity(entry.intensity * fade * self.glow * flicker)
	end
end

function Stage:update(dt)
	dt = math.min(dt, 0.05)
	self.time = self.time + dt
	-- the second phase settles a step above where it was
	local rate = self.calmed and 0.15 or (self.phased and 1.7 or 1)
	local glow = self.calmed and 0.5 or (self.phased and 1.3 or 1)
	local ease = math.min(dt * 1.6, 1)
	self.rate = self.rate + (rate - self.rate) * ease
	self.glow = self.glow + (glow - self.glow) * ease
	self.clock = self.clock + dt * self.rate
	if self.leaving then
		self.leaving = self.leaving + dt
	elseif self.time > 0.4 then
		local density = self.calmed and 0.3 or (self.phased and 1.8 or 1)
		for i, kind in ipairs(self.theme) do
			self.due[i] = (self.due[i] or 0) + dt * kind.rate * density
			while self.due[i] >= 1 do
				self.due[i] = self.due[i] - 1
				RTX.VFX.Spawn(kind.spawn(self.data.x, self.data.z))
			end
		end
	end
	self:pose()
end

function Stage:close()
	self.floor.entity.transform:setPosition(vec(0, -0.1, 0))
	Stage.hide(self.root)
end

return Stage
