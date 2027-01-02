-- Plays a fight on stage: the fighters, the camera and the moments at its start and end. The fight itself is
-- the rally: rally_view.lua has its sound, time, presses and HUD, rally_rules.lua its rules and
-- rally_stage.lua what is seen between the two.
local folder = "game/stealth/battle/"
local Data = dofile(folder .. "data.lua")
local Anim = dofile("game/stealth/scripts/anim.lua")
local Locomotion = dofile("game/stealth/scripts/locomotion.lua")
local Beats = dofile(folder .. "beats.lua")
local Arenas = dofile(folder .. "arenas.lua")
local HypeView = dofile(folder .. "hype_view.lua")
local Hype = dofile(folder .. "hype.lua")
Beats.register(dofile(folder .. "clips_fight.lua"))
local Stage = dofile(folder .. "stage.lua")
local Entrance = dofile(folder .. "entrance.lua")
local Victory = dofile(folder .. "victory.lua")
local RallyView = dofile(folder .. "rally_view.lua")

-- Enemies whose cry has another name than their id. Without a sound of that name they take hits in silence
local CRIES = { waking_ward = "hurt_ward", caster = "hurt_caster" }

-- the two stand this far apart (metres), to fill both sides of the picture; no closer than NEAREST where
-- there is no floor for it
local APART, NEAREST = 5.4, 3.6
local FOV = 0.9

local View = {}
View.__index = View

local function vec(x, y, z)
	return RTX.Vector3.new(x, y, z)
end

local function lerp(a, b, t)
	return a + (b - a) * t
end

local function clamp01(x)
	return math.max(0, math.min(1, x))
end

local EASE = {
	out = function(t) return 1 - (1 - t) ^ 3 end,
	into = function(t) return t * t * t end,
	smooth = function(t) return t * t * (3 - 2 * t) end,
}

-- Tall enemies --------------------------------------------------------------

-- Height of each character model in its own units (the Y extent of its mesh), times the entity's
-- scale gives metres. The camera makes room for whatever an enemy has above NORMAL.
local MODEL_HEIGHT = { castle_guard = 210, paladin = 172.5, nightshade = 232.5, vampire = 210, ganfaul = 211,
	warrok = 238 }
local NORMAL = 2.0 -- metres a shot holds without being changed
local HEADROOM = 0.78 -- where the top of a head may reach, from the middle (0) to the frame's edge (1)

local function heightOf(f)
	local ok, height = pcall(function()
		local path = f.model.animatedModel:getAnimatedResourceFile():getPath()
		return MODEL_HEIGHT[path:match("([%w_]+)%.fbx$")] * f.model.transform:getScale().y
	end)
	return ok and height or NORMAL * f.scale / 0.9
end

-- Fighters ------------------------------------------------------------------

-- root carries the position, model the facing and leaning. A warden's lantern hangs on the root,
-- so for them the facing goes on the root instead.
local function fighter(spec, x, z, yaw)
	return {
		name = spec.name, root = spec.root, model = spec.model, yawOnRoot = spec.yawOnRoot,
		x = x, z = z, yaw = yaw, scale = spec.scale or 0.9,
		ox = 0, oz = 0, y = 0, pitch = 0, punch = 0, shudder = 0, down = false,
	}
end

-- the fight's key light, which jumps with the drums
local KEY_LIGHT = 5.5

function View:place(f)
	local x, z = f.x + f.ox, f.z + f.oz
	f.root.transform:setPosition(vec(x, 0, z))
	local offset = self.config.modelYawOffset
	if f.yawOnRoot then
		f.root.transform:setRotation(f.yaw, 0, 0)
		f.model.transform:setRotation(offset, f.pitch + f.punch + (f.beat or 0), 0)
	else
		f.root.transform:setRotation(0, 0, 0)
		f.model.transform:setRotation(f.yaw + offset, f.pitch + f.punch + (f.beat or 0), 0)
	end
	self:lookAt(f)
	local jitter = f.shudder * 0.07 * math.sin(self.realClock * 95)
	f.model.transform:setPosition(vec(jitter, f.y - (f.dip or 0), 0))
end

-- Fighters keep their eyes on each other
function View:lookAt(f)
	local other = f == self.hero and self.foe or self.hero
	if not other then
		return
	end
	if f.down or other.down then
		f.model.animatedModel:clearLookTarget()
	else
		f.model.animatedModel:setLookTarget(vec(other.x + other.ox, 1.45 * other.scale, other.z + other.oz))
	end
end

local function stance(f, fade)
	f.down = false
	Locomotion.stance(f.model, f.isPlayer, fade)
end

-- Scheduling: tweens and timers run on stage time, which hit-stop and slow motion bend

function View:after(seconds, fn)
	-- a stage which a hit-stop has held back catches up with the music, so deadlines allow for it
	self.timers[#self.timers + 1] = { at = self.stage + seconds + (self.lag or 0), fn = fn }
end

-- channel: tweens on the same channel of the same fighter replace each other
function View:tween(f, channel, seconds, ease, fn)
	self.owners[f.name .. channel] = nil
	self.tweens[f.name .. channel] = { start = self.stage, seconds = math.max(seconds, 0.001), ease = EASE[ease], fn = fn }
end

-- Moves a fighter's offset from its home spot
function View:slide(f, ox, oz, seconds, ease)
	local fx, fz = f.ox, f.oz
	self:tween(f, "slide", seconds, ease or "out", function(t)
		f.ox, f.oz = lerp(fx, ox, t), lerp(fz, oz, t)
	end)
end

function View:hop(f, height, seconds)
	self:tween(f, "hop", seconds, "smooth", function(_, raw)
		f.y = height * math.sin(math.pi * raw)
	end)
end

-- A quick lean which springs back. Positive leans back.
function View:lean(f, angle, seconds)
	self:tween(f, "lean", seconds, "out", function(_, raw)
		f.punch = angle * math.sin(math.pi * math.min(1, raw))
	end)
end

function View:runTimers()
	local due = {}
	for i = #self.timers, 1, -1 do
		if self.timers[i].at <= self.stage then
			table.insert(due, 1, table.remove(self.timers, i))
		end
	end
	for _, timer in ipairs(due) do
		timer.fn()
	end
	for key, tween in pairs(self.tweens) do
		local raw = clamp01((self.stage - tween.start) / tween.seconds)
		tween.fn(tween.ease(raw), raw)
		if raw >= 1 and self.tweens[key] == tween then
			self.tweens[key] = nil
		end
	end
end

function View:stance(f, fade)
	stance(f, fade)
end

-- Sequences -----------------------------------------------------------------

-- The choreography of a moment of the fight is the sequence of that name. false: there is no such
-- file yet, and the caller stages it itself.
function View:beat(name, params)
	params.view = self
	local sequence = Beats.play(name, params)
	if not sequence then
		return false
	end
	-- Its first clips have run, so this frame's time must not be added to it
	self.sequences[#self.sequences + 1] = { sequence = sequence, fresh = true }
	return true
end

function View:runSequences(step)
	local i = 1
	while i <= #self.sequences do
		local entry = self.sequences[i]
		local running = true
		if entry.fresh then
			entry.fresh = false
		else
			running = entry.sequence:update(step)
		end
		if running then
			i = i + 1
		else
			table.remove(self.sequences, i)
		end
	end
end

function View:stopSequences()
	for _, entry in ipairs(self.sequences) do
		entry.sequence:stop()
	end
	self.sequences = {}
end

-- Arena ---------------------------------------------------------------------

local FACES = { n = { 0, -1 }, s = { 0, 1 }, e = { 1, 0 }, w = { -1, 0 } }

-- The spot from arenas.lua which belongs to where the fight started (x, z)
local function pickArena(World, list, x, z, boss, stage)
	-- a boss with a stage of its own is fought there
	local spot = boss and (stage or list.boss)
	if not spot then
		local best
		for _, other in ipairs(list) do
			local dx, dz = other.x - x, other.z - z
			local score = math.sqrt(dx * dx + dz * dz)
			-- not one the other side of a wall, if there is one this side
			if World.raycast(x, 1.6, z, other.x, 1.6, other.z) then
				score = score + 8
			end
			if not best or score < best then
				spot, best = other, score
			end
		end
	end
	local fx, fz = FACES[spot.face][1], FACES[spot.face][2]
	return { cx = spot.x, cz = spot.z, fx = fx, fz = fz, yaw = World.yawTo(fx, fz), room = spot.room }
end

-- Setup ---------------------------------------------------------------------

-- opts: config, World, arenas (the level's name in arenas.lua), player, foe (fighter specs: name, root, model, yawOnRoot, x, z),
-- enemy (id in data.lua), chapter, level, xp, opening, boss, stage (the level's boss stage), stageRoot (its entity),
-- camera (entity), light (entity), guitar (entity),
-- hud, ui, sfx, fx, start {x, y, z, yaw, pitch} of the camera
function View.create(opts)
	local self = setmetatable({
		config = opts.config, World = opts.World, camera = opts.camera, light = opts.light,
		guitar = opts.guitar,
		hud = opts.hud, ui = opts.ui, sfx = opts.sfx, fx = opts.fx, boss = opts.boss,
		timers = {}, tweens = {}, stage = 0, realClock = 0, hitStop = 0, slow = 1, slowLeft = 0,
		trauma = 0, roll = 0, shotAge = 0, shotName = "wide",
		side = 1, sequences = {}, owners = {}, Anim = Anim, cheered = 0,
	}, View)
	self.rally = RallyView.create(opts)
	self.battle = self.rally.battle
	self.ui:compact(RallyView.PANEL)
	self.hype = HypeView.create(self.ui:real(), self.rally.skin)

	local arena = pickArena(opts.World, Arenas[opts.arenas], (opts.player.x + opts.foe.x) / 2,
		(opts.player.z + opts.foe.z) / 2, opts.boss, opts.stageRoot and opts.stage)
	if opts.boss and opts.stage and opts.stageRoot then
		self.set = Stage.create(opts.stageRoot, opts.stage, opts.fx)
	end
	self.arena = arena
	self.fx_, self.fz_ = arena.fx, arena.fz
	-- as far apart as there is floor both ways
	local half = APART / 2
	for _, way in ipairs({ 1, -1 }) do
		local far = APART / 2 + 0.8
		local hit = opts.World.raycast(arena.cx, 1, arena.cz, arena.cx + arena.fx * far * way, 1,
			arena.cz + arena.fz * far * way)
		if hit then
			half = math.max(NEAREST / 2, math.min(half, hit.distance - 0.8))
		end
	end
	self.hero = fighter(opts.player, arena.cx - arena.fx * half, arena.cz - arena.fz * half, arena.yaw)
	self.hero.isPlayer = true
	self.foe = fighter(opts.foe, arena.cx + arena.fx * half, arena.cz + arena.fz * half, arena.yaw + math.pi)
	self.foe.model.animatedModel:setVisible(true)
	self.foeHeight = heightOf(self.foe)
	self.tall = math.max(0, self.foeHeight - NORMAL) -- metres over, which the shots make room for
	for _, f in ipairs({ self.hero, self.foe }) do
		stance(f, 0.2)
		self:place(f)
	end

	-- A warm key light from the camera's side
	local rx, rz = -arena.fz, arena.fx
	self.light.transform:setPosition(vec(arena.cx + rx * 2.2, 2.9, arena.cz + rz * 2.2))
	self.light.pointLight:setDiffuseIntensity(KEY_LIGHT)

	-- the fight's only music is its own song (rally_view.lua)
	self.sfx:music("none")
	if self.set then
		-- the fight waits while the two are brought to the stage
		-- Ends the HUD's warm-up and tells the game's own HUD a fight is on, as open() would. Left until the
		-- fight opened, the second frame of the entrance stalled for a second longer
		self.ui:show(true)
		self.ui:show(false)
		self.entry = Entrance.create(self, opts)
		self:shot("wide", 30)
	else
		self:open()
	end
	return self
end

-- The fight's screen and first camera
function View:open()
	-- A cut, not a glide: the spot may be the other side of a wall. The battle's wipe covers it.
	local pos, look = self:framing("wide")
	self.cam = { x = lerp(look[1], pos[1], 1.12), y = pos[2] + 0.3, z = lerp(look[3], pos[3], 1.12),
		tx = look[1], ty = look[2], tz = look[3] }
	self.ui:show(true)
	self.shotName = nil
	self:shot("wide", 5)
end

-- While the entrance plays nothing else of the fight moves
function View:enter(dt, input)
	self.realClock, self.stage = self.realClock + dt, self.stage + dt
	local done = self.entry:update(dt, input)
	self.fx:update(dt)
	self:runTimers()
	for _, f in ipairs({ self.hero, self.foe }) do
		self:place(f)
	end
	if done then
		self.entry = nil
		self:open()
		-- the entrance has had its own wipe
		self.ui.wipe = nil
	end
	self:updateCamera(dt)
end

function View:over()
	return self.result
end

-- Camera --------------------------------------------------------------------

-- Where a named shot wants the camera and what it looks at, kept inside the spot's room
function View:framing(name)
	if self.entry then
		return { self.entry.pos[1], self.entry.pos[2], self.entry.pos[3] },
			{ self.entry.look[1], self.entry.look[2], self.entry.look[3] }
	end
	local pos, look = self:shotFraming(name)
	local arena = self.arena
	local rx, rz = -self.fz_, self.fx_
	local over = (pos[1] - arena.cx) * rx + (pos[3] - arena.cz) * rz - (arena.room - 0.3)
	if over > 0 then
		pos[1], pos[3] = pos[1] - rx * over, pos[3] - rz * over
		if name == "wide" or name == "close_up" then
			-- drawn in from the side it would lose a fighter off the edge, so it swings round behind the hero
			local along = (pos[1] - arena.cx) * self.fx_ + (pos[3] - arena.cz) * self.fz_
			local back = math.max(0, along - math.max(-4.4, along - over * 4))
			pos[1], pos[3] = pos[1] - self.fx_ * back, pos[3] - self.fz_ * back
		end
	end
	return pos, look
end

function View:shotFraming(name)
	local hero, foe = self.hero, self.foe
	local fx, fz = self.fx_, self.fz_
	local rx, rz = -fz * self.side, fx * self.side
	local px, pz = hero.x + hero.ox, hero.z + hero.oz
	local ex, ez = foe.x + foe.ox, foe.z + foe.oz
	local mx, mz = (px + ex) / 2, (pz + ez) / 2
	local age = self.shotAge
	local tall = foe.scale / 0.9
	-- the taller the enemy, the lower and further off the camera stands (updateCamera tips it up)
	local e = self.tall or 0

	if name == "low_angle" then
		local turn = age * 0.12
		local ahead, side = 1.0 - turn - 0.8 * e, 2.6 + 0.6 * e
		return { px + fx * ahead + rx * side, 0.45, pz + fz * ahead + rz * side },
			{ lerp(px, ex, 0.45), 1.3 * tall, lerp(pz, ez, 0.45) }
	elseif name == "hero" then
		-- victory: circling the winner from the front
		local a = (self.heroAngle or 0) + age * 0.25
		return { px + (fx * math.cos(a) + rx * math.sin(a)) * 2.6, 1.0, pz + (fz * math.cos(a) + rz * math.sin(a)) * 2.6 },
			{ px, 1.15, pz }
	end
	if name == "rally" then
		-- both from the side and in the upper part of the picture, clear of the lanes under them; a long rally
		-- draws the camera in
		local bx, bz = (hero.x + foe.x) / 2, (hero.z + foe.z) / 2
		local apart = math.sqrt((foe.x - hero.x) ^ 2 + (foe.z - hero.z) ^ 2)
		local out = math.max(4.8, apart * 1.5) + 1.5 * e - 0.08 * math.min(5, self.rallyRun or 0)
		return { bx - fz * out, 1.5 - 0.2 * e, bz + fx * out }, { bx, 0.5 * tall, bz }
	end
	-- wide
	local drift = math.sin(self.realClock * 0.25) * 0.5
	local out, back = 5.0 + 1.6 * e, 1.0 + drift + 0.8 * e
	return { mx + rx * out - fx * back, 2.3 - 0.3 * e, mz + rz * out - fz * back }, { mx, 0.95 * tall, mz }
end

-- Tips the shot up until a tall enemy's head is in the picture, as far as the hero's feet allow.
-- It works from where the camera really ended up, so it holds in a tight spot too.
function View:tipUp(pos, look)
	if (self.tall or 0) <= 0 or self.shotName == "hero" then
		return
	end
	local dx, dz = look[1] - pos[1], look[3] - pos[3]
	local flat = math.max(0.01, math.sqrt(dx * dx + dz * dz))
	-- the pitch which puts the height y of a fighter at `at` half frames above the middle
	local function pitchFor(f, y, at)
		local depth = ((f.x + f.ox - pos[1]) * dx + (f.z + f.oz - pos[3]) * dz) / flat
		return math.atan((y - pos[2]) / math.max(0.5, depth)) - at * FOV / 2
	end
	local pitch = math.atan((look[2] - pos[2]) / flat)
	local wanted = math.min(pitchFor(self.foe, self.foeHeight, HEADROOM), pitchFor(self.hero, 0.1, -0.92))
	-- eased in over the first half metre of extra height
	look[2] = pos[2] + flat * math.tan(pitch + math.max(0, wanted - pitch) * math.min(1, self.tall / 0.5))
end

function View:shot(name, speed)
	-- the fight is all seen from the side, its flights crossing the picture
	if not self.ending then
		name, speed = "rally", 3
	end
	if name ~= self.shotName then
		self.shotName, self.shotAge = name, 0
	end
	self.shotSpeed = speed or 7
end

-- -1 to 1, one cycle to a cycle of her idle clip (or a whole fraction of a long one). It runs on real
-- time and fades in and out, so neither hit-stop nor the debug toggle jerks the camera.
function View:breath(dt)
	if not self.breathPeriod then
		local ok, seconds = pcall(self.Anim.duration, self.hero.model, "crouchIdle")
		seconds = ok and seconds and seconds > 0.5 and seconds or 4
		self.breathPeriod = seconds / math.max(1, math.floor(seconds / 3.8 + 0.5))
		self.breathPhase, self.breathWeight = 0, 0
	end
	dt = math.min(dt, 0.05)
	-- calmer while something is happening
	local want = 0
	if not PostFx or PostFx.breathe ~= false then
		want = 0.45
	end
	self.breathWeight = self.breathWeight + (want - self.breathWeight) * (1 - math.exp(-dt * 1.5))
	self.breathPhase = (self.breathPhase + dt / self.breathPeriod) % 1
	return math.sin(self.breathPhase * 2 * math.pi) * self.breathWeight
end

-- Turns the camera, and widens its view when turning is not enough, until the enemy is wholly in the picture
-- (knocked back, with a wall behind the camera, at any window shape). x, y, z, yaw, pitch: where the camera is
-- going; returns the yaw and pitch to use. The correction comes at once and is eased out of
local SIDE_LIMIT, HEAD_LIMIT, FOOT_LIMIT, WIDEST = 0.84, 0.74, -0.92, 1.3
-- the rally keeps both small and above its lanes: the enemy this tall (2 is the whole height of the picture),
-- feet on this line (0 the middle, -1 the bottom), the view as wide as that takes
local RALLY_SPAN, RALLY_FEET, RALLY_WIDEST = 0.55, -0.08, 1.45
function View:keepInView(dt, x, y, z, yaw, pitch)
	local lens = self.camera.camera
	if not self.restFov then
		self.restFov = lens and lens:getFoV() or FOV
		self.fix = { turn = 0, tip = 0, wide = 0 }
	end
	local need = { turn = 0, tip = 0, wide = 0 }
	if not self.show and not self.entry and self.shotName ~= "hero" then
		local size = rmlui.contexts["default"].dimensions
		local aspect = size.x / math.max(1, size.y)
		local fx, fz = self.World.forward(yaw)
		local cp, sp = math.cos(pitch), math.sin(pitch)
		-- the angles of a point off the middle of the picture: to the right, and up
		local function angles(px, py, pz)
			local dx, dy, dz = px - x, py - y, pz - z
			local depth = math.max(0.2, dx * fx * cp + dy * sp + dz * fz * cp)
			local right = dx * -fz + dz * fx
			local up = -dx * fx * sp + dy * cp - dz * fz * sp
			return math.atan(right / depth), math.atan(up / depth)
		end
		local left, right, top = math.huge, -math.huge, -math.huge
		local heroLeft, foot = math.huge, math.huge
		for _, f in ipairs({ self.foe, self.hero }) do
			local px, pz = f.x + f.ox, f.z + f.oz
			local tall = f == self.foe and self.foeHeight or 1.6 * f.scale / 0.9
			local half = 0.55 * f.scale / 0.9
			for _, side in ipairs({ -half, half }) do
				local qx, qz = px - fz * side, pz + fx * side
				for _, height in ipairs({ 0.05, tall }) do
					local a, b = angles(qx, height, qz)
					if f == self.foe then
						left, right, top = math.min(left, a), math.max(right, a), math.max(top, b)
						foot = math.min(foot, b)
					else
						heroLeft = math.min(heroLeft, a)
					end
				end
			end
		end
		local base = self.restFov
		local rally = self.shotName == "rally"
		if rally then
			local dx, dz = self.foe.x + self.foe.ox - x, self.foe.z + self.foe.oz - z
			local depth = math.max(1, dx * fx + dz * fz)
			base = math.min(RALLY_WIDEST, math.max(base, 2 * math.atan(self.foeHeight / (depth * RALLY_SPAN))))
			need.wide = base - self.restFov
		end
		local tanHalf = math.tan(base / 2)
		local function limit(edge, across)
			return math.atan(edge * tanHalf * across)
		end
		local side = limit(SIDE_LIMIT, aspect)
		-- as little turning as puts the enemy inside
		local turn = right > side and right - side or (left < -side and left + side or 0)
		local widen = 0
		-- the hero stays in too: a wider view where both do not fit
		local span = right - math.min(left, heroLeft)
		if span > 2 * side then
			turn = (right + math.min(left, heroLeft)) / 2
			widen = math.tan(span / 2) / math.tan(side)
		end
		local head, feet = limit(HEAD_LIMIT, 1), limit(FOOT_LIMIT, 1)
		local tip = top > head and top - head or (foot < feet and foot - feet or 0)
		if top - foot > head - feet then
			tip = (top + foot) / 2 - (head + feet) / 2
			widen = math.max(widen, math.tan((top - foot) / 2) / math.tan((head - feet) / 2))
		end
		if rally then
			local _, ground = angles((self.foe.x + self.hero.x) / 2, 0, (self.foe.z + self.hero.z) / 2)
			tip = ground - limit(RALLY_FEET, 1)
			-- the two mirrored about the middle, player left and enemy right, knocked back or not
			local mine = angles(self.hero.x + self.hero.ox, 1, self.hero.z + self.hero.oz)
			local theirs = angles(self.foe.x + self.foe.ox, 1, self.foe.z + self.foe.oz)
			turn = (mine + theirs) / 2
			local half = math.max(right - turn, turn - math.min(left, heroLeft))
			widen = half > side and math.tan(half) / math.tan(side) or 0
		end
		need.turn, need.tip = turn, tip
		if widen > 1 then
			need.wide = math.min(rally and RALLY_WIDEST or WIDEST, 2 * math.atan(tanHalf * widen)) - self.restFov
		end
	end
	local fix = self.fix
	for key, value in pairs(need) do
		local now = fix[key]
		if math.abs(value) > math.abs(now) and value * now >= 0 then
			fix[key] = value
		else
			fix[key] = now + (value - now) * (1 - math.exp(-dt * 3))
		end
	end
	if lens then
		lens:setFoV(self.restFov + math.max(0, fix.wide))
	end
	-- the turn, as a direction: which way yaw grows is the world's business
	local fx, fz = self.World.forward(yaw)
	local c, s = math.cos(fix.turn), math.sin(fix.turn)
	return self.World.yawTo(fx * c - fz * s, fz * c + fx * s), pitch + fix.tip
end

function View:updateCamera(dt)
	self.shotAge = self.shotAge + dt
	local pos, look = self:framing(self.shotName)
	-- Never behind a wall
	local hit = self.World.raycast(look[1], look[2], look[3], pos[1], pos[2], pos[3])
	if hit then
		local dx, dy, dz = pos[1] - look[1], pos[2] - look[2], pos[3] - look[3]
		local length = math.sqrt(dx * dx + dy * dy + dz * dz)
		local keep = math.max(1.2, hit.distance - 0.3) / length
		pos = { look[1] + dx * keep, look[2] + dy * keep, look[3] + dz * keep }
	end
	self:tipUp(pos, look)
	local k = 1 - math.exp(-dt * self.shotSpeed)
	local c = self.cam
	c.x, c.y, c.z = lerp(c.x, pos[1], k), lerp(c.y, pos[2], k), lerp(c.z, pos[3], k)
	c.tx, c.ty, c.tz = lerp(c.tx, look[1], k), lerp(c.ty, look[2], k), lerp(c.tz, look[3], k)

	self.trauma = math.max(0, self.trauma - dt * 1.8)
	self.roll = self.roll * math.exp(-dt * 6)
	local shake = self.trauma * self.trauma
	local t = self.realClock
	local sx = shake * (math.sin(t * 61) + math.sin(t * 37.3)) * 0.14
	local sy = shake * (math.sin(t * 53 + 2) + math.sin(t * 29.1)) * 0.12
	local dx, dy, dz = c.tx - c.x, c.ty - c.y, c.tz - c.z
	local yaw = self.World.yawTo(dx, dz)
	local pitch = math.atan(dy / math.max(0.01, math.sqrt(dx * dx + dz * dz)))
	local x, y, z = c.x + math.cos(yaw) * sx, c.y + sy, c.z - math.sin(yaw) * sx
	-- breathing with her: the camera rises and draws back a little on each breath in
	local rise = self:breath(dt)
	local back = rise * 0.022
	x, y, z = x - self.World.forward(yaw) * back, y + rise * 0.018, z - select(2, self.World.forward(yaw)) * back
	pitch = pitch - rise * 0.0025
	yaw, pitch = self:keepInView(dt, x, y, z, yaw, pitch)
	self.camera.transform:setPosition(vec(x, y, z))
	self.camera.transform:setRotation(yaw + shake * 0.03 * math.sin(t * 47), pitch + shake * 0.03 * math.sin(t * 71),
		self.roll + shake * 0.05 * math.sin(t * 43))
	self.view = { x = x, y = y, z = z, yaw = yaw, pitch = pitch }
end

-- Screen position (0..1) of a point, for damage numbers
function View:project(x, y, z)
	if RTX.VFX then
		local u, v = RTX.VFX.Project(x, y, z)
		if u then
			return clamp01(u), clamp01(v)
		end
		return 0.5, 0.5
	end
	local v = self.view
	if not v then
		return 0.5, 0.5
	end
	local dx, dy, dz = x - v.x, y - v.y, z - v.z
	local fx, fz = self.World.forward(v.yaw)
	local cp, sp = math.cos(v.pitch), math.sin(v.pitch)
	local depth = dx * fx * cp + dy * sp + dz * fz * cp
	local right = dx * -fz + dz * fx
	local up = -dx * fx * sp + dy * cp - dz * fz * sp
	if depth < 0.1 then
		return 0.5, 0.5
	end
	local half = math.tan(FOV / 2) * depth
	return clamp01(0.5 + right / (half * 16 / 9) / 2), clamp01(0.5 - up / half / 2)
end

-- Feedback ------------------------------------------------------------------

function View:chest(f, height)
	return { x = f.x + f.ox, y = (height or 1.1) * f.scale / 0.9, z = f.z + f.oz }
end

-- A point moved to the right of the picture, so that an attack's effects leave the enemy to be seen
function View:aside(point, metres)
	local yaw = self.view and self.view.yaw or self.hero.yaw
	local fx, fz = self.World.forward(yaw)
	local d = metres or 0.9
	return { x = point.x - fz * d, y = point.y, z = point.z + fx * d }
end

function View:effect(name, f, height, opts)
	self.fx:play(name, self:chest(f, height), opts)
end

function View:number(f, amount, kind)
	local x, y = self:project(f.x + f.ox, 1.75 * f.scale / 0.9, f.z + f.oz)
	self.ui:damage(amount, x, y, kind, f.isPlayer)
end

function View:impulse(shake, stop)
	self.trauma = math.min(1, self.trauma + (shake or 0))
	self.roll = self.roll + (shake or 0) * 0.05 * (self.trauma > 0.6 and 1 or -1)
	self.hitStop = math.max(self.hitStop, stop or 0)
end

-- Knocks a fighter away from its opponent
function View:recoil(f, distance, heavy)
	local sign = f.isPlayer and -1 or 1
	local ox, oz = self.fx_ * distance * sign, self.fz_ * distance * sign
	local backX, backZ = f.ox, f.oz
	f.shudder = heavy and 1.0 or 0.6
	self:slide(f, backX + ox, backZ + oz, 0.12, "out")
	self:lean(f, heavy and 0.5 or 0.28, heavy and 0.6 or 0.35)
	if Anim.has("hit") and not f.down then
		Anim.once(f.model, "hit", 0.06, 1.6)
	end
	self:after(0.35, function()
		if not f.down then
			self:slide(f, backX, backZ, 0.3, "smooth")
			stance(f, 0.3)
		end
	end)
end

function View:knockDown(f)
	f.down = true
	if Anim.has("fall") then
		Anim.once(f.model, "fall", 0.12, 1.8)
	else
		self:tween(f, "fall", 0.45, "into", function(t)
			f.pitch = (math.pi / 2) * t * 0.95
			f.y = 0.12 * t
		end)
	end
end

function View:getUp(f)
	if f.down then
		f.down = false
		self:tween(f, "fall", 0.6, "smooth", function(t)
			f.pitch, f.y = f.pitch * (1 - t), f.y * (1 - t)
		end)
		stance(f, 0.7)
	end
end

-- The blow of a clip lands `lead` seconds from now, at an unhurried pace (scripts/anim.lua)
function View:strikeAt(f, clip, lead, fade, contact)
	local delay, speed, start = self.Anim.timing(f.model, clip, lead, contact)
	local function swing()
		if not f.down then
			self.Anim.strike(f.model, clip, fade, speed, start)
		end
	end
	if delay > 0.01 then
		self:after(delay, swing)
	else
		swing()
	end
end

-- Events --------------------------------------------------------------------

local Handlers = {}

function Handlers.intro(self, e)
	if e.splash then
		local ambush = e.opening == "ambush"
		if self:beat(ambush and "intro_ambush" or "intro_spotted", { splash = e.splash }) then
			return
		end
		self.ui:splash(e.splash, e.opening)
		self.sfx:play(ambush and "ambush" or "alert")
		self:effect("ambush", ambush and self.foe or self.hero, 1.0)
		self:impulse(0.6, 0)
	elseif self.boss then
		local name = self.battle.enemies[1].name
		if self:beat("intro_boss", { name = name }) then
			return
		end
		self.ui:splash(name, "boss")
		self.sfx:play("alert")
		self:effect("aura", self.foe, 0.1)
		self:impulse(0.4, 0)
		self:shot("low_angle", 3)
	end
end

function Handlers.defeat(self)
	if self.set then
		self.set:calm()
	end
	if self:beat("defeat", {}) then
		return
	end
	self.sfx:play("body_fall")
	self.sfx:play("sleep")
	self:knockDown(self.foe)
	self:effect("sleep_z", self.foe, 0.9, { follow = function() return self:chest(self.foe, 0.7) end })
	self:after(1.4, function()
		if Anim.has("sleep") then
			Anim.loop(self.foe.model, "sleep", 0.8)
		end
	end)
	self.slow, self.slowLeft = 0.3, 0.9
end

function Handlers.victory(self, e)
	self.xpGained = e.xp
	self.ending, self.endAge = "won", 0
	self.sfx:music("none")
end

-- the last blow's level is told with the victory
function Handlers.level_up(self, e)
	self.levelUp = e.level
end

function Handlers.lost(self, e)
	self.ending, self.endAge = "lost", 0
	if self:beat("lost", {}) then
		return
	end
	self.sfx:music("none")
	self.sfx:play("defeat")
	self:knockDown(self.hero)
	self:shot("wide", 2)
	self.slow, self.slowLeft = 0.35, 1.0
	self:after(0.6, function()
		self.ui:result("defeat")
	end)
end

local RALLY_HANDLERS = dofile(folder .. "rally_stage.lua")(Handlers, CRIES)

function View:handle(e)
	local handler = RALLY_HANDLERS[e.type] or Handlers[e.type]
	if handler then
		handler(self, e)
	end
	self.rally:event(e)
	self.hype:event(e)
	if e.shake or e.hitStop then
		self:impulse(e.shake, e.hitStop)
	end
end

-- Input and HUD -------------------------------------------------------------

-- What the mouse can do now: "confirm" click anywhere to go on, nil nothing
function View:pointer()
	if self.entry then
		return self.entry.seen and "confirm" or nil
	end
	if self.show then
		return "confirm"
	end
	return self.ending and "confirm" or nil
end

local CONTROLS = {
	player = "Hold A W D S or SPACE  -  parry with Up and Down",
	enemy = "Parry with Up and Down  -  only a perfect one",
	won = "Click or ENTER to continue",
}
-- the same for the pad, with its buttons drawn
local PAD_CONTROLS = {
	player = "Hold {lb} {rb} {lt} {rt} {down}  -  parry {y}{a}",
	enemy = "Parry {y}{a}",
	won = "{a} continue",
}

function View:updateHud()
	local battle, ui = self.battle, self.ui
	local p, e = battle.player, battle.enemies[1]
	local key = table.concat({ p.hp, p.maxHp, e.hp }, ",")
	if key ~= self.combatants then
		self.combatants = key
		ui:setCombatants({
			{ id = "player", name = "You", hp = p.hp, maxHp = p.maxHp, isPlayer = true },
			{ id = 1, name = e.name, hp = e.hp, maxHp = e.maxHp, isPlayer = false, boss = e.boss },
		})
	end

	local phase = battle.phase
	self.hud:text("hint", RaidInput:say(CONTROLS[phase] or "", PAD_CONTROLS[phase] or "", 24))
end

-- dt is real seconds; input(name) tells whether that key was pressed this frame
function View:update(dt, input)
	if self.entry then
		return self:enter(dt, input)
	end
	if self.show then
		return self:celebrate(dt, input)
	end
	local battle = self.battle
	self.realClock = self.realClock + dt
	-- the fight runs on the music's time, not the frame's
	local rally = not self.previewing and self.rally
	local beats = rally and rally:advance(battle)

	if self.previewing then
		self:updatePreview(dt)
	else
		self.rally:input(battle, input)
	end

	local scale = 1
	if self.hitStop > 0 then
		self.hitStop = self.hitStop - dt
		scale = 0
	elseif self.slowLeft > 0 then
		if rally then
			-- short, so that the stage is back in time for the next blow
			self.slowLeft = math.min(self.slowLeft, 0.2)
		end
		self.slowLeft = self.slowLeft - dt
		scale = self.slow
	end
	local step = dt * scale
	local rules = step
	if rally then
		-- what hit-stop and slow motion take from the stage it makes up again, at twice the pace
		step = rally.passed * scale
		self.lag = math.min(1, (self.lag or 0) + rally.passed - step)
		if scale == 1 then
			local back = math.min(self.lag, rally.passed)
			step, self.lag = step + back, self.lag - back
		end
		rules = beats
	end
	self.stage = self.stage + step
	self.fx:update(step)
	for _, event in ipairs(self.previewing and {} or battle:update(rules)) do
		self:handle(event)
	end
	self:runTimers()
	self:runSequences(step)
	if self.set then
		self.set:update(step)
	end

	for _, f in ipairs({ self.hero, self.foe }) do
		f.shudder = math.max(0, f.shudder - dt * 2.5)
		self:place(f)
	end
	-- Clips freeze and slow with the rest of the stage. Speeds are set when a clip starts,
	-- so only the freeze and its release are handled here.
	if (scale == 0) ~= (self.frozen or false) then
		self.frozen = scale == 0
		for _, f in ipairs({ self.hero, self.foe }) do
			if self.frozen then
				f.model.animatedModel:stop()
			else
				f.model.animatedModel:play()
			end
		end
	end

	if rally then
		rally:update(self, self.frozen)
		local pulse = rally.pulse
		self.light.pointLight:setDiffuseIntensity(KEY_LIGHT * (1 + (0.12 + 0.45 * pulse.heat) * pulse.kick
			+ (0.08 + 0.3 * pulse.heat) * pulse.snare))
	end
	local longest = 0
	for _, b in ipairs(battle.balls) do
		longest = math.max(longest, b.rally)
	end
	self.rallyRun = longest
	if not self.ending then
		self:shot("rally", 3)
	end
	RALLY_HANDLERS.frame(self)
	-- the hero cries out as the hype meter rises to a level new in this fight
	local cheer = Hype.cheer(battle.hype, self.cheered)
	if cheer then
		self.cheered = cheer
		self.sfx:cheer(cheer)
	end
	self.hype:update(dt, self.ending or self.show)
	self:updateCamera(dt)
	self:updateHud()

	if self.ending then
		self.endAge = self.endAge + dt
		-- and the last words are heard out
		local heard = not (self.reading and self.reading() > 0)
		if self.ending == "won" then
			-- their last line stays over the start of the scene
			if self.endAge > 1.3 then
				self.show = Victory.create(self)
			end
		elseif not self.previewing then
			local skip = self.endAge > 1.8 and (input("RaidConfirm") or input("RaidSpace"))
			if self.set then
				-- the stage folds away first
				if skip then
					self.endAge = math.max(self.endAge, 2.7)
					skip = false
				end
				if self.endAge > 2.7 and heard then
					self.set:leave()
				end
			end
			if (self.endAge > 3.5 and heard) or skip then
				self.result = self.ending
			end
		end
	end
end

-- The won fight's last scene (victory.lua) has the stage
function View:celebrate(dt, input)
	self.realClock, self.stage = self.realClock + dt, self.stage + dt
	local done = self.show:update(dt, input)
	self.fx:update(dt)
	self:runTimers()
	for _, f in ipairs({ self.hero, self.foe }) do
		self:place(f)
	end
	if self.previewing then
		if done then
			self:endShow()
			self.ending, self.previewWait = nil, 1.5
		end
		return
	end
	if done and not self.leaving then
		self.leaving = 0
	end
	if self.leaving then
		-- a boss's stage folds away first
		self.leaving = self.leaving + dt
		if self.set then
			self.set:leave()
		end
		if (not self.set or self.leaving > 0.8) and not (self.reading and self.reading() > 0) then
			self.result = self.ending
		end
	end
	if self.set then
		self.set:update(dt)
	end
end

function View:endShow()
	if self.show then
		self.show:close()
		self.show = nil
	end
end

-- Leaves the stage clean
function View:close()
	if self.entry then
		self.entry:finish()
		self.entry = nil
	end
	self:endShow()
	self:stopSequences()
	self.rally:close()
	self.hype:close()
	if self.restFov and self.camera.camera then
		self.camera.camera:setFoV(self.restFov)
	end
	self.ui:compact(nil)
	for _, f in ipairs({ self.hero, self.foe }) do
		f.model.animatedModel:play()
		f.model.animatedModel:clearLookTarget()
		f.model.transform:setPosition(vec(0, 0, 0))
	end
	self.light.pointLight:setDiffuseIntensity(0)
	if self.set then
		self.set:close()
	end
	self.fx:clear()
	self.ui:show(false)
end

-- Preview --------------------------------------------------------------------

-- A made-up event for each fight sequence, to watch it on stage without playing to that moment
local function event(fields)
	return function()
		local e = {}
		for key, value in pairs(fields) do
			e[key] = value
		end
		return e
	end
end

View.PREVIEW = {
	intro_ambush = event({ type = "intro", splash = "AMBUSH", opening = "ambush" }),
	intro_spotted = event({ type = "intro", splash = "SPOTTED", opening = "spotted" }),
	intro_boss = event({ type = "intro" }),
	defeat = event({ type = "defeat" }),
	victory = event({ type = "victory", xp = 0 }),
	lost = event({ type = "lost" }),
}

-- Plays one sequence over and over with the rules standing still. It is read again when saved.
function View:preview(name)
	if self.entry then
		self.entry:finish()
		self.entry = nil
		self:open()
	end
	self.previewing, self.previewWait = name, 1.0
end

function View:updatePreview(dt)
	if #self.sequences > 0 or #self.timers > 0 or self.ending then
		self.previewWait = 1.5
		return
	end
	self.previewWait = self.previewWait - dt
	if self.previewWait > 0 then
		return
	end
	self.previewWait = 1.5
	-- Back to the start of the scene
	self.timers, self.tweens, self.owners = {}, {}, {}
	self.ending, self.result, self.slowLeft, self.hitStop = nil, nil, 0, 0
	self.fx:clear()
	self.ui:show(false)
	self.ui:show(true)
	-- no battle-start wipe between loops: it hides what is being tuned
	self.ui.wipe, self.ui.flash = nil, 0
	self.boss = self.previewing == "intro_boss"
	for _, f in ipairs({ self.hero, self.foe }) do
		f.ox, f.oz, f.y, f.pitch, f.punch, f.shudder = 0, 0, 0, 0, 0, 0
		stance(f, 0.2)
	end
	self:shot("wide", 5)
	self:handle(View.PREVIEW[self.previewing]())
end

View.Data = Data
View.Stage = Stage
View.Entrance = Entrance
View.Rally = RallyView
return View
