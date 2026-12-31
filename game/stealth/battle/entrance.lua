-- The way into a boss fight, about five seconds. The two stand in the level; the level dissolves from
-- around them, the floor under their feet last; they drop as black fog swallows the picture from the bottom; under it they are moved to the boss's stage;
-- the fog lifts off them, still falling, while the stage puts itself together underneath; they land,
-- look around, and the fight begins. Confirm skips it once it has been seen.
--
--   local entrance = Entrance.create(view, opts)     -- opts as for View.create
--   entrance:update(dt, input)                        -- true when it is over
--   entrance:finish()                                 -- jumps to the end
local Settings = dofile("game/stealth/scripts/settings.lua")

local Entrance = {}
Entrance.__index = Entrance

local DISSOLVE, FADED = 0.3, 1.2 -- the level dissolves between these (seconds from the start)
local DROP = 1.2 -- the last of the floor is gone, under their feet
local FRONT = 1.15 -- how far the dissolve runs (RTX.SetWorldFade); the floor under them goes near 0.9
local VEIL_UP, COVERED = 1.35, 2.05 -- the fog climbs from below
local SWAP = 2.1 -- out of sight
local CLEAR, CLEARED = 2.2, 3.05 -- and lifts away upward
local LAND = 3.35
local LOOK, DONE = 3.7, 5.0
local HEIGHT = 9 -- metres fallen onto the stage
local DEPTH = 4.5 -- metres they sink out of the level
local VEILS = 3
-- paper colours of the flakes
local FLAKES = { { 0.92, 0.86, 0.8 }, { 0.72, 0.45, 0.85 }, { 0.35, 0.22, 0.45 }, { 0.95, 0.55, 0.45 } }

local function vec(x, y, z)
	return RTX.Vector3.new(x, y, z)
end

local function rand(a, b)
	return a + math.random() * (b - a)
end

local function lerp(a, b, t)
	return a + (b - a) * t
end

-- 0 before `from`, 1 after `to`
local function span(t, from, to)
	return math.max(0, math.min(1, (t - from) / (to - from)))
end

local function smooth(t)
	return t * t * (3 - 2 * t)
end

local function mix(a, b, t)
	return { lerp(a[1], b[1], t), lerp(a[2], b[2], t), lerp(a[3], b[3], t) }
end

-- The fog is a document of its own, above everything (ui/veil.rml, made by tools/boss_stages.py)
local function veil()
	local context = rmlui.contexts["default"]
	return context.documents["veil"] or context:LoadDocument("game/stealth/ui/veil.rml")
end

-- Loads the fog ahead of the fight, so that nothing has to be read when it is needed
function Entrance.prepare()
	local document = veil()
	document:Hide()
end

local function seenBit(chapter)
	return math.floor((Settings.intros or 0) / 2 ^ (chapter - 1)) % 2 == 1
end

function Entrance.create(view, opts)
	local self = setmetatable({ view = view, chapter = opts.chapter, t = 0, cues = {}, seen = seenBit(opts.chapter),
		document = veil(), dust = 0 }, Entrance)
	local hero, foe, World = view.hero, view.foe, view.World

	-- Where the fight will be, kept for the swap
	self.home = { { hero.x, hero.z, hero.yaw }, { foe.x, foe.z, foe.yaw } }

	-- Where the two stand in the level: facing each other where they met, a few steps apart
	local px, pz, qx, qz = opts.player.x, opts.player.z, opts.foe.x, opts.foe.z
	local dx, dz = qx - px, qz - pz
	local length = math.sqrt(dx * dx + dz * dz)
	if length < 0.3 then
		dx, dz, length = 0, -1, 1
	end
	dx, dz = dx / length, dz / length
	local mx, mz = (px + qx) / 2, (pz + qz) / 2
	hero.x, hero.z = World.collide(mx - dx * 1.8, mz - dz * 1.8, 0.5)
	foe.x, foe.z = World.collide(mx + dx * 1.8, mz + dz * 1.8, 0.5)
	dx, dz = foe.x - hero.x, foe.z - hero.z
	length = math.max(math.sqrt(dx * dx + dz * dz), 0.01)
	dx, dz = dx / length, dz / length
	hero.yaw, foe.yaw = World.yawTo(dx, dz), World.yawTo(-dx, -dz)
	mx, mz = (hero.x + foe.x) / 2, (hero.z + foe.z) / 2

	-- The camera on whichever side has more room, or behind the hero if neither has any
	local rx, rz = -dz, dx
	local function room(sx, sz)
		local hit = World.raycast(mx, 1.6, mz, mx + sx * 7, 1.6, mz + sz * 7)
		return hit and hit.distance - 0.4 or 6.6
	end
	local right, left = room(rx, rz), room(-rx, -rz)
	if left > right then
		rx, rz, right = -rx, -rz, left
	end
	if right > 3.4 then
		self.stand = { mx + rx * right - dx * 1.2, 1.9, mz + rz * right - dz * 1.2 }
	else
		self.stand = { hero.x - dx * 2.8 + rx * 1.2, 2.3, hero.z - dz * 2.8 + rz * 1.2 }
	end
	self.middle = { mx, 1.15, mz }
	self.pos, self.look = self.stand, self.middle

	view.light.transform:setPosition(vec(mx + rx * 2, 2.9, mz + rz * 2))
	for _, f in ipairs({ hero, foe }) do
		view:place(f)
	end
	view.cam = { x = self.pos[1], y = self.pos[2], z = self.pos[3], tx = mx, ty = 1.15, tz = mz }
	view.hud:text("hint", self.seen and RaidInput:say("Click or ENTER  skip", "{a} skip", 24) or "")
	return self
end

-- Once each, when the time passes `at`
function Entrance:at(at, name)
	if self.t >= at and not self.cues[name] then
		self.cues[name] = true
		return true
	end
	return false
end

function Entrance:sound(name, volume)
	self.view.sfx:play(name, { volume = volume or 1 })
end

function Entrance:fade(amount)
	local hero, foe = self.view.hero, self.view.foe
	RTX.SetWorldFade(amount, hero.x, hero.z, foe.x, foe.z)
end

function Entrance:veils()
	local t = self.t
	if t < VEIL_UP or t >= CLEARED then
		if self.veiled then
			self.veiled = false
			self.document:Hide()
		end
		return
	end
	if not self.veiled then
		self.veiled = true
		self.document:Show()
		self.document:PullToFront()
		-- the skip hint stays readable over the fog
		if self.seen then
			self.view.hud.document:PullToFront()
		end
	end
	for i = 1, VEILS do
		-- Heights of the fog's top, in screens. The screen is covered between -40 and -170: it climbs into
		-- sight from below, rolls on while it is black, and its lower edge then leaves by the top
		local lag = (i - 1) * 0.05
		local top
		if t < CLEAR then
			local rise = span(t, VEIL_UP + lag, COVERED - 0.1 + lag)
			top = lerp(100, -45, rise * (2 - rise)) - 100 * span(t, COVERED, CLEAR) + (i - 1) * 7 * (1 - rise)
		else
			top = lerp(-150 - (i - 1) * 8, -305, span(t, CLEAR + lag, CLEARED - 0.1 + lag))
		end
		local element = self.document:GetElementById("v" .. i)
		element.style.top = string.format("%.1f%%", top)
		element.style.left = string.format("%.1f%%", -20 + (i - 1) * 6 + math.sin(t * (1.8 + i * 0.8) + i * 2) * 7)
	end
end

-- Flakes of torn floor thrown up where the dissolve is eating it, a ring closing on each of the two
function Entrance:spray(dt, front)
	local distance = 11 * (0.9 - front) / 0.78
	if distance > 11 or front > 1.05 then
		return
	end
	distance = math.max(distance, 0)
	self.flakes = (self.flakes or 0) + dt * 1100
	while self.flakes >= 1 do
		self.flakes = self.flakes - 1
		local at = math.random() < 0.5 and self.view.hero or self.view.foe
		local angle, radius = rand(0, math.pi * 2), math.max(0, distance + rand(-0.45, 0.45))
		local dx, dz = math.cos(angle), math.sin(angle)
		local shade = FLAKES[math.random(#FLAKES)]
		RTX.VFX.Spawn({ shape = "shard", pos = { at.x + dx * radius, 0.05, at.z + dz * radius },
			vel = { dx * rand(-0.2, 0.9), rand(0.6, 2.8), dz * rand(-0.2, 0.9) }, gravity = 1.5, drag = 1.2,
			size = rand(0.09, 0.22), size1 = 0.03, rot = angle, normal = { rand(-1, 1), rand(-0.3, 0.6), rand(-1, 1) }, spin = rand(-9, 9), add = 0,
			color = { shade[1], shade[2], shade[3], 1 }, color1 = { shade[1] * 0.5, shade[2] * 0.4, shade[3] * 0.6, 0 },
			life = rand(0.35, 0.8) })
	end
end

-- Lines of air rushing up past a falling fighter
function Entrance:wind(f, dt, strength)
	self.dust = self.dust + dt * 50 * strength
	while self.dust >= 1 do
		self.dust = self.dust - 1
		local at = math.random() < 0.5 and self.view.hero or self.view.foe
		RTX.VFX.Spawn({ shape = "streak", style = "trail",
			pos = { at.x + rand(-1.6, 1.6), at.y + rand(-1, 2), at.z + rand(-1.6, 1.6) }, vel = { 0, rand(9, 16), 0 },
			size = rand(0.5, 1.5), width = rand(0.008, 0.022), color = { 0.75, 0.7, 0.85, 0.55 },
			color1 = { 0.4, 0.3, 0.5, 0 }, life = rand(0.2, 0.4) })
	end
end

local function each(view, fn)
	fn(view.hero)
	fn(view.foe)
end

function Entrance:fallPose()
	local view = self.view
	each(view, function(f)
		f.model.animatedModel:clearLookTarget()
		-- the start of the death fall, slowed: off balance, arms thrown out
		if view.Anim.has("fall") then
			view.Anim.once(f.model, "fall", 0.25, 0.3)
		end
	end)
end

-- To the stage, high above where each will land
function Entrance:swap()
	local view = self.view
	self.swapped = true
	RTX.SetWorldFade(0, 0, 0, 0, 0)
	for i, f in ipairs({ view.hero, view.foe }) do
		f.x, f.z, f.yaw = self.home[i][1], self.home[i][2], self.home[i][3]
		f.y = HEIGHT
		view:place(f)
	end
	view.fx:clear()
	view.set:begin(DEPTH)
	local arena = view.arena
	local rx, rz = -view.fz_, view.fx_
	view.light.transform:setPosition(vec(arena.cx + rx * 2.2, 2.9, arena.cz + rz * 2.2))
end

function Entrance:land()
	local view = self.view
	self.landed = true
	view.trauma, view.roll = 0.85, 0.05
	self:sound("stone_slam")
	self:sound("body_fall", 0.9)
	view.fx:screen("flash", 0.3, 0.15, view.set.theme.colour)
	view.fx:screen("chromatic", 0.8, 0.3)
	each(view, function(f)
		f.y = 0
		if view.Anim.has("standToCrouch") then
			view.Anim.once(f.model, "standToCrouch", 0.05, 4.5)
		end
		local c = view.set.theme.colour
		for i, radius in ipairs({ 1.6, 3.2 }) do
			RTX.VFX.Spawn({ shape = "ring", style = "shock", pos = { f.x, 0.06, f.z }, normal = { 0, 1, 0 }, size = 0.3,
				size1 = radius * f.scale, width = 0.3, width1 = 0.02, color = { c[1], c[2], c[3], 0.9 },
				color1 = { c[1], c[2], c[3], 0 }, life = 0.45 + i * 0.15 })
		end
		for _ = 1, 26 do
			local a, speed = rand(0, math.pi * 2), rand(1.5, 4.5)
			RTX.VFX.Spawn({ shape = "sprite", style = "smoke", pos = { f.x, 0.15, f.z },
				vel = { math.cos(a) * speed, rand(0.2, 1.2), math.sin(a) * speed }, drag = 3.5, size = rand(0.3, 0.5),
				size1 = rand(0.8, 1.3), color = { 0.16, 0.13, 0.18, 0.8 }, color1 = { 0.08, 0.06, 0.1, 0 },
				life = rand(0.7, 1.3), add = 0 })
		end
	end)
end

function Entrance:camera()
	local view, t = self.view, self.t
	local hero, foe = view.hero, view.foe
	if not self.swapped then
		-- a slow push in, then down after them
		local push = smooth(span(t, 0, DROP)) * 0.16
		local fall = hero.y
		local pos, look = mix(self.stand, self.middle, push), { self.middle[1], self.middle[2] + fall * 0.85, self.middle[3] }
		pos[2] = self.stand[2] + fall * 0.45 + span(t, DROP, VEIL_UP + 0.3) * 0.9
		self.pos, self.look = pos, look
		return
	end
	local arena = view.arena
	local fx, fz = view.fx_, view.fz_
	local rx, rz = -fz, fx
	local cx, cz, y = arena.cx, arena.cz, hero.y
	-- beside them as they fall, looking a little down at the stage coming together
	local u = smooth(span(t, SWAP, LAND))
	local side, back = lerp(5.4, 7.2, u), lerp(2.6, 1.6, u)
	local fallPos = { cx + rx * side - fx * back, y * 0.92 + lerp(3.4, 1.7, u), cz + rz * side - fz * back }
	local fallLook = { cx, y * 0.85 + lerp(0.1, 1.15, u), cz }
	if t < LOOK then
		self.pos, self.look = fallPos, fallLook
		return
	end
	-- behind the hero, turning from the great motif round to the foe
	local v = smooth(span(t, LOOK, DONE - 0.18))
	local from = { hero.x - fx * 2.7 + rx * 1.5, 1.55, hero.z - fz * 2.7 + rz * 1.5 }
	local angle = lerp(-1.75, -0.08, v)
	local around = { from[1] + (fx * math.cos(angle) + rx * math.sin(angle)) * 9, lerp(3.6, 1.2, v * v),
		from[3] + (fz * math.cos(angle) + rz * math.sin(angle)) * 9 }
	local ease = smooth(span(t, LOOK, LOOK + 0.28))
	self.pos, self.look = mix(fallPos, from, ease), mix(fallLook, around, ease)
end

function Entrance:update(dt, input)
	local view = self.view
	-- the first frames of a fight can be long ones
	dt = math.min(dt, 1 / 20)
	self.t = self.t + dt
	local t = self.t
	if self.seen and t > 0.15 and (input("RaidConfirm") or input("RaidSpace")) then
		self:finish()
		return true
	end
	local hero, foe = view.hero, view.foe

	if self:at(0.02, "alarm") then
		self:sound("ambush")
	end
	if self:at(DISSOLVE, "dissolve") then
		self:sound("blast_shadow")
		self:sound("break", 0.6)
	end
	if not self.swapped then
		local front = FRONT * span(t, DISSOLVE, FADED)
		self:fade(front)
		if front > 0 then
			self:spray(dt, front)
		end
	end
	if self:at(DROP, "drop") then
		self:fallPose()
		self:sound("eclipse")
		view.trauma = 0.45
	end
	if t >= DROP and not self.swapped then
		local k = span(t, DROP, SWAP)
		hero.y, foe.y = -DEPTH * k * k, -DEPTH * k * k
		self:wind(hero, dt, span(t, DROP, DROP + 0.2))
	end
	if t >= SWAP and not self.swapped then
		self:swap()
		self:fallPose()
	end
	if self:at(CLEAR, "clear") then
		self:sound("spell_cast")
		self:sound("dodge", 0.8)
	end
	if self.swapped and not self.landed then
		local k = span(t, SWAP, LAND)
		local y = HEIGHT * (1 - k ^ 1.7)
		hero.y, foe.y = y, y
		self:wind(hero, dt, 1 - span(t, LAND - 0.25, LAND))
		if t >= LAND then
			self:land()
		end
	end
	if self:at(LAND + 0.28, "rise") then
		each(view, function(f)
			if view.Anim.has("crouchToStand") then
				view.Anim.once(f.model, "crouchToStand", 0.08, 3.2)
			end
		end)
	end
	if self:at(LOOK + 0.2, "stance") then
		each(view, function(f)
			view:stance(f, 0.25)
		end)
	end

	if view.set.shown then
		-- unhurried: the set takes the whole of the fall to stand up
		view.set:update(self.landed and dt * 2 or dt * 1.3)
	end
	self:veils()
	self:camera()
	view.cam = { x = self.pos[1], y = self.pos[2], z = self.pos[3], tx = self.look[1], ty = self.look[2], tz = self.look[3] }
	if t >= DONE then
		self:finish()
		return true
	end
	return false
end

-- Leaves everything as the fight expects it, from any moment
function Entrance:finish()
	local view = self.view
	if not self.swapped then
		self:swap()
	end
	RTX.SetWorldFade(0, 0, 0, 0, 0)
	self.document:Hide()
	self.veiled = false
	view.set:finish()
	each(view, function(f)
		f.y = 0
		view:stance(f, self.landed and 0.3 or 0.15)
		view:place(f)
	end)
	self.landed = true
	if not self.seen then
		self.seen = true
		Settings.intros = (Settings.intros or 0) + 2 ^ (self.chapter - 1)
		Settings.save()
	end
end

return Entrance
