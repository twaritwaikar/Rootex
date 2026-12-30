-- After a won fight: she turns her back on whoever she put down, calls a guitar out of thin air and plays
-- it with a dance, timed to the victory jingle, ending on a held pose on its last hit. The fallen lie in the
-- picture behind her. view.lua hands the whole stage over to this until it is done.
--
--   local show = Victory.create(view)    -- cuts to the stage it sets
--   show:update(dt, input) -> true once it is over
--   show:close()                         -- takes the guitar away and gives the weapons back
local Victory = {}
Victory.__index = Victory

-- Each jingle's beat grid and marks, in seconds of the track. `strums` are its onsets while she plays,
-- `appear` is when the guitar is there, `last` its closing hit. Measured from the two local tracks.
local TRACKS = {
	-- normal fights: victory.wav
	victory = {
		beat = 0.634, first = 0.05, turn = 0.54, appear = 1.96, spin = 7.63, last = 9.54,
		strums = { 2.33, 2.60, 2.90, 3.10, 3.51, 3.82, 4.14, 4.44, 4.84, 5.01, 5.32, 5.63, 5.78, 6.03, 6.25, 6.50,
			6.86, 7.16, 7.50, 7.63, 8.02, 8.27, 8.60, 8.85, 9.03, 9.21 },
	},
	-- boss fights: victory_2.wav
	victory_boss = {
		beat = 0.642, first = 0.14, turn = 0.45, appear = 1.97, spin = 7.52, last = 9.71,
		strums = { 2.36, 2.64, 2.89, 3.33, 3.67, 4.07, 4.39, 4.96, 5.29, 5.61, 5.94, 6.25, 6.56, 6.88, 7.20, 7.52,
			7.90, 8.29, 8.81, 9.04, 9.23, 9.53 },
	},
}
local HOLD = 3.0 -- seconds the last pose stands before the game goes on by itself

local function vec(x, y, z)
	return RTX.Vector3.new(x, y, z)
end

local function lerp(a, b, t)
	return a + (b - a) * t
end

local function clamp01(x)
	return math.max(0, math.min(1, x))
end

local function smooth(t)
	t = clamp01(t)
	return t * t * (3 - 2 * t)
end

-- 0 to 1 over [from, from + seconds]
local function ramp(t, from, seconds)
	return smooth((t - from) / seconds)
end

-- Directions on the floor: f ahead, its right hand side
local function rightOf(fx, fz)
	return -fz, fx
end

-- Which way the stage faces: from the camera, past her, to the fallen. The way with the most room, the
-- fight's own line if it has enough
local function openWay(view, cx, cz)
	local best, bx, bz = -1e9, view.fx_, view.fz_
	for i = 0, 7 do
		local a = i * math.pi / 4
		local c, s = math.cos(a), math.sin(a)
		local dx, dz = view.fx_ * c - view.fz_ * s, view.fx_ * s + view.fz_ * c
		local rx, rz = rightOf(dx, dz)
		local score = -math.min(i, 8 - i) * 0.15
		-- ahead to the fallen, back to the camera, and both a step to the sides
		for _, ray in ipairs({ { dx, dz, 3.0 }, { -dx, -dz, 4.2 }, { dx + rx * 0.5, dz + rz * 0.5, 3.0 },
			{ dx - rx * 0.5, dz - rz * 0.5, 3.0 }, { -dx + rx * 0.5, -dz + rz * 0.5, 3.6 },
			{ -dx - rx * 0.5, -dz - rz * 0.5, 3.6 } }) do
			local length = ray[3]
			local n = math.sqrt(ray[1] * ray[1] + ray[2] * ray[2])
			for _, y in ipairs({ 0.4, 1.3 }) do
				local hit = view.World.raycast(cx, y, cz, cx + ray[1] / n * length, y, cz + ray[2] / n * length)
				score = score + math.min(1, hit and hit.distance / length or 1)
			end
		end
		if score > best then
			best, bx, bz = score, dx, dz
		end
	end
	return bx, bz
end

function Victory.create(view)
	local hero, foe = view.hero, view.foe
	local name = view.boss and "victory_boss" or "victory"
	local self = setmetatable({
		view = view, hero = hero, foe = foe, track = TRACKS[name], t = 0, age = 0, strum = 0, cues = {},
		guitar = view.guitar, hidden = {},
	}, Victory)

	view.timers, view.tweens, view.owners, view.rings = {}, {}, {}, {}
	view:stopSequences()
	view.fx:clear()
	local cx, cz = view.arena.cx, view.arena.cz
	local dx, dz = openWay(view, cx, cz)
	self.dx, self.dz = dx, dz
	local rx, rz = rightOf(dx, dz) -- the picture's right

	-- She starts with her back to us, looking at what she has done
	hero.x, hero.z = cx - dx * 0.55, cz - dz * 0.55
	self.away = view.World.yawTo(dx, dz)
	hero.yaw = self.away
	-- The fallen lie across the picture behind her, a little to the right
	self.lie = { x = hero.x + dx * 1.8 + rx * 1.15, z = hero.z + dz * 1.8 + rz * 1.15 }
	foe.x, foe.z = self.lie.x, self.lie.z
	foe.yaw = view.World.yawTo(rx, rz)
	for _, f in ipairs({ hero, foe }) do
		f.ox, f.oz, f.y, f.pitch, f.punch, f.beat, f.shudder, f.down = 0, 0, 0, 0, 0, 0, 0, false
		f.model.animatedModel:clearLookTarget()
		f.model.animatedModel:play()
	end
	foe.down = true
	view.frozen, view.hitStop, view.slowLeft, view.trauma, view.roll = false, 0, 0, 0, 0
	view.Anim.once(foe.model, "fall", 0, 40)
	view.Anim.loop(hero.model, "breathe", 0)
	hero.model.animatedModel:setFootIK(false, 0)

	for _, child in pairs(hero.model:getScene().children) do
		if child.name:match("^PlayerDagger") and child.entity.attachment:isShown() then
			child.entity.attachment:setShown(false)
			self.hidden[#self.hidden + 1] = child.entity.attachment
		end
	end

	view.light.transform:setPosition(vec(hero.x - dx * 1.9 + rx * 1.3, 2.7, hero.z - dz * 1.9 + rz * 1.3))
	view.light.pointLight:setDiffuseIntensity(6.5)

	local ui = view.ui
	ui:clear()
	view.hud:text("hint", "")
	view.sfx:music(name)
	self.music = view.sfx:track()
	return self
end

-- Runs fn once, when the music reaches `at`
function Victory:cue(name, at, fn)
	if self.t >= at and not self.cues[name] then
		self.cues[name] = true
		fn()
	end
end

-- World point of a place beside her: metres to her right, above the floor, ahead
function Victory:beside(r, u, f)
	local fx, fz = self.view.World.forward(self.hero.yaw)
	local rx, rz = rightOf(fx, fz)
	return vec(self.hero.x + rx * r + fx * f, self.hero.y + u, self.hero.z + rz * r + fz * f)
end

function Victory:towards(r, u, f)
	local fx, fz = self.view.World.forward(self.hero.yaw)
	local rx, rz = rightOf(fx, fz)
	return vec(rx * r + fx * f, u, rz * r + fz * f)
end

-- World point and direction from the guitar's own coordinates (tools/gen_guitar.py)
function Victory:onGuitar(x, y, z, direction)
	local g = self.pose
	local c, s = math.cos(g.roll), math.sin(g.roll)
	x, y = x * c - y * s, x * s + y * c
	c, s = math.cos(g.pitch), math.sin(g.pitch)
	y, z = y * c - z * s, y * s + z * c
	c, s = math.cos(g.yaw), math.sin(g.yaw)
	x, z = x * c + z * s, -x * s + z * c
	if direction then
		return vec(x, y, z)
	end
	return vec(g.x + x * g.scale, g.y + y * g.scale, g.z + z * g.scale)
end

-- How much of a hit of the music is left: 1 on it, fading
local function pulse(since, seconds)
	return since >= 0 and math.max(0, 1 - since / seconds) ^ 2 or 0
end

function Victory:dance()
	local t, track, hero, view = self.t, self.track, self.hero, self.view
	local model = hero.model.animatedModel
	if not self.hips then
		-- the idle clip, before anything is laid over it
		local hips, left, right = model:getBonePosition("Hips"), model:getBonePosition("LeftFoot"),
			model:getBonePosition("RightFoot")
		if not hips or not left then
			return
		end
		self.hips, self.ankle = hips.y, (left.y + right.y) / 2
	end

	local beat = (t - track.first) / track.beat
	local phase = beat % 1
	local onBeat = math.max(0, math.cos(phase * 2 * math.pi)) ^ 2
	local playing = ramp(t, track.appear + 0.1, 0.3) * (1 - ramp(t, track.last - 0.5, 0.2))
	local summon = ramp(t, track.turn + 0.45, 0.35) * (1 - ramp(t, track.appear - 0.05, 0.25))
	local leap = clamp01((t - (track.last - 0.45)) / 0.45)
	local finale = ramp(t, track.last - 0.12, 0.14)

	-- turns round to us on the first hits, spins once towards the end and lands
	local turn = ramp(t, track.turn, 0.55)
	local spin = ramp(t, track.spin, track.beat * 1.5)
	hero.yaw = self.away + math.pi * turn + 2 * math.pi * spin
	hero.y = 0.42 * math.sin(math.pi * leap) + 0.12 * math.sin(math.pi * spin)

	local since = 9
	while self.track.strums[self.strum + 1] and t >= self.track.strums[self.strum + 1] do
		self.strum = self.strum + 1
	end
	if self.strum > 0 then
		since = t - track.strums[self.strum]
	end
	local hit = pulse(since, 0.25)

	-- hips: down on every beat, swinging from side to side over two; deep on the landing
	local sway = math.sin(beat * math.pi) * playing
	local drop = 0.085 * onBeat * playing + 0.06 * hit * playing + 0.2 * finale + 0.06 * summon
	model:setPoseShift(self:towards(0.085 * sway, -drop, 0))
	-- radians about her right (leaning back), up (twisting left) and back axes
	model:setPoseTurn("Spine", vec(-0.1 * onBeat * playing + 0.07 * finale, 0.12 * sway, -0.09 * sway))
	model:setPoseTurn("Spine1", vec(0.08 * summon + 0.07 * finale, 0.1 * sway - 0.15 * finale, -0.05 * sway))
	model:setPoseTurn("Neck", vec(-0.12 * hit * playing + 0.2 * summon, 0, 0.1 * sway))
	model:setPoseTurn("Head", vec(-0.26 * onBeat * playing + 0.25 * summon - 0.1 * finale, -0.1 * sway, 0))

	-- feet: apart, the right toe marking the beat, wide on the last hit
	local wide = 0.17 + 0.07 * playing + 0.2 * finale
	local tap = 0.1 * math.sin(math.pi * clamp01(phase * 2)) * playing * (math.floor(beat) % 2)
	local tapLeft = 0.1 * math.sin(math.pi * clamp01(phase * 2)) * playing * (1 - math.floor(beat) % 2)
	local tuck = 0.18 * math.sin(math.pi * leap)
	local knees = self:towards(-0.35, 0, 1)
	model:setPoseLimb("LeftFoot", self:beside(-wide, self.ankle + tapLeft + tuck, 0.04 + 0.1 * finale),
		knees, vec(0, 0, 0), vec(0, 0, 0), 0, 1)
	model:setPoseLimb("RightFoot", self:beside(wide, self.ankle + tap + tuck, -0.06 - 0.1 * finale),
		self:towards(0.35, 0, 1), vec(0, 0, 0), vec(0, 0, 0), 0, 1)

	-- the guitar, across her hips, its neck up to her left
	local fx, fz = view.World.forward(hero.yaw)
	local rx, rz = rightOf(fx, fz)
	local appear = ramp(t, track.appear, 0.3)
	local r = 0.03 + 0.085 * sway - 0.05 * finale
	local u = self.hips + 0.08 - drop + 0.1 * finale + 0.45 * (1 - appear)
	local f = 0.2 + 0.08 * (1 - appear)
	self.pose = {
		x = hero.x + rx * r + fx * f, y = hero.y + u, z = hero.z + rz * r + fz * f,
		yaw = (math.atan2 or math.atan)(fx, fz), pitch = -0.1,
		roll = 0.36 + 0.07 * sway + 0.1 * hit * playing + 0.62 * finale + 2 * math.pi * (1 - appear),
		scale = 1,
	}
	local g = self.guitar
	if g then
		g.model:setVisible(t >= track.appear)
		g.transform:setRotation(self.pose.yaw, self.pose.pitch, self.pose.roll)
		g.transform:setPosition(vec(self.pose.x, self.pose.y, self.pose.z))
	end

	-- hands. Until the guitar is there the right one calls it down from above
	local held = ramp(t, track.appear + 0.02, 0.22)
	if t < track.appear then
		local up = self:beside(0.34, self.hips + 0.95 + 0.05 * math.sin(t * 9), 0.2)
		model:setPoseLimb("RightHand", up, self:towards(1, -0.4, -0.2), self:towards(0, 1, 0.2),
			self:towards(-1, 0, 0), 0, summon)
		model:setPoseLimb("LeftHand", self:beside(-0.45, self.hips + 0.05, 0.2), self:towards(-1, 0, -0.5),
			self:towards(-0.5, -0.8, 0.2), self:towards(0, 0, 1), 0.2, summon)
		return
	end

	-- the strumming hand crosses the strings, one way and then the other, on each onset
	local way = self.strum % 2 == 0 and 1 or -1
	local swing = -way + 2 * way * smooth(since / 0.11)
	local strike = self:onGuitar(-0.05, 0.085 + 0.085 * swing, 0.075 + 0.02 * hit)
	local elbow = self:towards(1, 0.1, -0.35)
	local along = self:onGuitar(0.35, -0.9, -0.2, true)
	local thumb = self:onGuitar(1, 0.3, 0, true)
	-- and on the last hit is flung up and out
	if finale > 0 then
		local flung = self:beside(0.62, self.hips + 0.95, 0.12)
		strike = vec(lerp(strike.x, flung.x, finale), lerp(strike.y, flung.y, finale), lerp(strike.z, flung.z, finale))
		if finale > 0.5 then
			along, thumb, elbow = self:towards(0.4, 0.9, 0.1), self:towards(-1, 0.3, 0), self:towards(1, -0.5, -0.2)
		end
	end
	model:setPoseLimb("RightHand", strike, elbow, along, thumb, 0.25 + 0.3 * finale, held)

	-- the fretting hand moves along the neck with the tune
	local frets = { 0.36, 0.30, 0.43, 0.33, 0.40 }
	local from, to = frets[(self.strum - 1) % #frets + 1], frets[self.strum % #frets + 1]
	local x = lerp(from, to, smooth(since / 0.1))
	if finale > 0 then
		x = lerp(x, 0.3, finale)
	end
	model:setPoseLimb("LeftHand", self:onGuitar(x - 0.02, -0.075, -0.015), self:towards(-0.5, -1, 0.15),
		self:onGuitar(0.1, 1, 0.45, true), self:onGuitar(1, 0, 0, true), 0.55, held)
end

function Victory:effects()
	local track, hero, view = self.track, self.hero, self.view
	local function at(r, u, f)
		local p = self:beside(r, u, f)
		return { x = p.x, y = p.y, z = p.z }
	end
	local fx = view.fx
	-- the air gathers over her raised hand
	for i = 0, 3 do
		self:cue("gather" .. i, track.turn + 0.55 + i * 0.22, function()
			fx:play("aura", at(0.3, 1.7 - i * 0.1, 0.15), { color = { 0.6, 0.25, 1.0 }, scale = 0.5 + i * 0.12 })
		end)
	end
	self:cue("appear", track.appear, function()
		view.sfx:play("spell")
		view.sfx:play("chain")
		fx:play("break_shatter", at(0, 1.15, -0.25), { scale = 0.7, color = { 0.7, 0.3, 1.0 } })
		fx:play("parry_spark", at(0.2, 1.2, -0.2), { scale = 1.1 })
		view.trauma = 0.35
	end)
	-- shards and sparks thrown off on the beats she plays
	for i = 0, 7 do
		local when = track.appear + 0.4 + i * track.beat * 2
		if when < track.last - 0.6 then
			self:cue("beat" .. i, when, function()
				local side = i % 2 == 0 and 1 or -1
				fx:play(i % 3 == 0 and "veil" or "parry_spark", at(side * 0.75, 0.9 + 0.3 * (i % 3), -0.45),
					{ scale = 0.8, color = { 0.6, 0.3, 1.0 } })
			end)
		end
	end
	self:cue("last", track.last, function()
		view.trauma = 0.75
		fx:play("break_shatter", at(0, 1.0, -0.5), { scale = 1.3, color = { 1.0, 0.55, 0.15 } })
		fx:play("crit_burst", at(0, 1.3, -0.6), { scale = 1.2 })
		fx:screen("speedLines", 0.7, 0.4)
		local title = "VICTORY"
		local line = "TARGET ASLEEP" .. (view.levelUp and (" // LEVEL " .. view.levelUp) or "")
		view.ui:celebrate(title, line, "+" .. (view.xpGained or 0) .. " XP")
	end)
end

-- Cuts between angles on the music; each drifts a little. Distances are from her towards the camera and to
-- the picture's right, `aim` moves what is looked at (to the left of her keeps her right of the text)
function Victory:shot()
	local t, track = self.t, self.track
	local function span(from, to)
		return clamp01((t - from) / (to - from))
	end
	if t < track.appear - 0.05 then
		local k = smooth(span(0, track.appear))
		return lerp(4.0, 2.9, k), lerp(-0.9, -0.3, k), lerp(0.55, 0.8, k), -0.15, lerp(1.0, 1.35, k)
	elseif t < 3.3 then
		local k = span(track.appear, 3.3)
		return lerp(2.2, 2.5, k), lerp(0.7, 0.4, k), 1.35, -0.1, 1.2
	elseif t < 4.84 then
		local k = span(3.3, 4.84)
		return 3.4, lerp(-1.1, -0.6, k), 1.15, -0.25, 0.98
	elseif t < 6.25 then
		local k = span(4.84, 6.25)
		return lerp(2.9, 2.6, k), lerp(1.3, 1.0, k), 0.4, -0.2, 1.1
	elseif t < track.spin then
		local k = span(6.25, track.spin)
		return lerp(2.0, 1.8, k), lerp(-0.7, -0.45, k), 1.55, -0.12, 1.25
	elseif t < track.last - 0.45 then
		local k = smooth(span(track.spin, track.last - 0.45))
		return 3.6, lerp(-1.6, 1.0, k), 1.7, -0.3, 0.95
	end
	local k = 1 - (1 - span(track.last - 0.45, track.last + 2.5)) ^ 3
	return lerp(3.6, 3.15, k), lerp(0.55, 0.25, k), lerp(0.45, 0.6, k), -0.42, lerp(1.2, 1.12, k)
end

function Victory:camera(dt)
	local view, hero, dx, dz = self.view, self.hero, self.dx, self.dz
	local rx, rz = rightOf(dx, dz)
	local dist, side, height, aim, aimHeight = self:shot()
	local look = { hero.x + rx * aim, aimHeight, hero.z + rz * aim }
	local pos = { hero.x - dx * dist + rx * side, height, hero.z - dz * dist + rz * side }
	local hit = view.World.raycast(look[1], look[2], look[3], pos[1], pos[2], pos[3])
	if hit then
		local ox, oy, oz = pos[1] - look[1], pos[2] - look[2], pos[3] - look[3]
		local keep = math.max(1.2, hit.distance - 0.3) / math.sqrt(ox * ox + oy * oy + oz * oz)
		pos = { look[1] + ox * keep, look[2] + oy * keep, look[3] + oz * keep }
	end
	view.trauma = math.max(0, view.trauma - dt * 2.2)
	local shake = view.trauma * view.trauma
	local x, y, z = pos[1] + shake * math.sin(self.age * 61) * 0.12, pos[2] + shake * math.sin(self.age * 53) * 0.1,
		pos[3]
	local lx, ly, lz = look[1] - x, look[2] - y, look[3] - z
	local yaw = view.World.yawTo(lx, lz)
	local pitch = math.atan(ly / math.max(0.01, math.sqrt(lx * lx + lz * lz)))
	view.camera.transform:setPosition(vec(x, y, z))
	view.camera.transform:setRotation(yaw, pitch, shake * 0.05 * math.sin(self.age * 43))
	view.view = { x = x, y = y, z = z, yaw = yaw, pitch = pitch }
	view.cam = { x = x, y = y, z = z, tx = look[1], ty = look[2], tz = look[3] }
end

function Victory:update(dt, input)
	self.age = self.age + dt
	self.t = self.t + dt
	-- kept on the music while it plays
	if self.music and self.music:isPlaying() then
		local position = self.music:getPlaybackPosition()
		if position > 0.05 and position < self.track.last + 1 then
			local off = position - self.t
			self.t = math.abs(off) > 0.15 and position or self.t + off * 0.1
		end
	end

	-- the fallen are put where their hips, not their feet, belong
	if not self.settled and self.age > 0.25 then
		self.settled = true
		local hips = self.foe.model.animatedModel:getBonePosition("Hips")
		if hips then
			self.foe.x = self.foe.x + self.lie.x - hips.x
			self.foe.z = self.foe.z + self.lie.z - hips.z
		end
	end

	self:dance()
	self:effects()
	self:camera(dt)

	if self.age > 0.6 and (input("RaidConfirm") or input("RaidSpace")) then
		self.skipped = true
	end
	return self.skipped or self.t > self.track.last + HOLD
end

function Victory:close()
	local model = self.hero.model.animatedModel
	model:clearPose()
	self.hero.y = 0
	for _, attachment in ipairs(self.hidden) do
		attachment:setShown(true)
	end
	self.hidden = {}
	if self.guitar then
		self.guitar.model:setVisible(false)
	end
end

return Victory
