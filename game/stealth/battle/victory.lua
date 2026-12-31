-- After a won fight: the hero turns her back on whoever she put down and breaks: a b-boy routine (flares, the
-- handstand spin, or a shuffle into a butterfly twist), one long clip cut from Mixamo moves by
-- tools/gen_victory.py, timed so that its closing pose lands on the jingle's last hit. The fallen lie in the
-- picture behind her. view.lua hands the whole stage over to this until it is done.
--
--   local show = Victory.create(view)    -- cuts to the stage it sets
--   show:update(dt, input) -> true once it is over
--   show:close()                         -- gives the weapons back
local Victory = {}
Victory.__index = Victory

-- One of these a fight, in turn. RaidVictoryRoutine, a global, picks one for tests.
local ROUTINES = { "victoryFlair", "victoryShuffle", "victorySpin" }
local HIT = 9.54 -- seconds into a routine at which its closing pose lands (tools/gen_victory.py)

-- Each jingle's beat grid and marks, in seconds of the track. Measured from the two local tracks.
local TRACKS = {
	victory = { beat = 0.634, first = 0.05, last = 9.54 }, -- normal fights: victory.wav
	victory_boss = { beat = 0.642, first = 0.14, last = 9.71 }, -- boss fights: victory_2.wav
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
		for _, ray in ipairs({ { dx, dz, 3.0 }, { -dx, -dz, 4.2 }, { dx + rx * 0.75, dz + rz * 0.75, 3.8 },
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

-- The next routine there is a clip for, or nil on a machine without them
local function routine(Anim)
	if RaidVictoryRoutine and Anim.has(RaidVictoryRoutine) then
		return RaidVictoryRoutine
	end
	local have = {}
	for _, name in ipairs(ROUTINES) do
		if Anim.has(name) then
			have[#have + 1] = name
		end
	end
	if #have == 0 then
		return nil
	end
	RaidVictoryTurn = RaidVictoryTurn and RaidVictoryTurn + 1 or math.random(#have)
	return have[(RaidVictoryTurn - 1) % #have + 1]
end

function Victory.create(view)
	local hero, foe = view.hero, view.foe
	local name = view.boss and "victory_boss" or "victory"
	local self = setmetatable({
		view = view, hero = hero, foe = foe, track = TRACKS[name], t = 0, age = 0, cues = {}, hidden = {},
		clip = routine(view.Anim),
	}, Victory)
	-- the closing pose lands on the last hit of this jingle
	self.speed = HIT / self.track.last

	view.timers, view.tweens, view.owners, view.rings = {}, {}, {}, {}
	view:stopSequences()
	view.fx:clear()
	local cx, cz = view.arena.cx, view.arena.cz
	local dx, dz = openWay(view, cx, cz)
	self.dx, self.dz = dx, dz
	local rx, rz = rightOf(dx, dz) -- the picture's right

	-- The middle of her floor. She faces us; the clip itself starts with her back turned
	hero.x, hero.z = cx - dx * 0.85, cz - dz * 0.85
	hero.yaw = view.World.yawTo(-dx, -dz)
	-- The fallen lie across the picture behind her, a little to the right
	self.lie = { x = hero.x + dx * 2.5 + rx * 1.9, z = hero.z + dz * 2.5 + rz * 1.9 }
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
	if self.clip then
		view.Anim.once(hero.model, self.clip, 0.01, self.speed)
	else
		view.Anim.loop(hero.model, "breathe", 0)
	end

	for _, child in pairs(hero.model:getScene().children) do
		if child.name:match("^PlayerDagger") and child.entity.attachment:isShown() then
			child.entity.attachment:setShown(false)
			self.hidden[#self.hidden + 1] = child.entity.attachment
		end
	end

	view.light.transform:setPosition(vec(hero.x - dx * 1.9 + rx * 1.3, 3.0, hero.z - dz * 1.9 + rz * 1.3))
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

-- Where her hips are, or her mark until the pose is there
function Victory:hips()
	local p = self.hero.model.animatedModel:getBonePosition("Hips")
	if p then
		return p.x, p.y, p.z
	end
	return self.hero.x, 1.0, self.hero.z
end

-- Holds the routine on the music
function Victory:dance()
	if not self.clip then
		return
	end
	local model = self.hero.model.animatedModel
	local at = self.t * self.speed
	if at < HIT and math.abs(model:getCurrentTime() - at) > 0.12 then
		model:setCurrentTime(at)
	end
end

function Victory:effects()
	local track, view = self.track, self.view
	local fx = view.fx
	-- a point beside her hips: to the picture's right, above the floor, towards the fallen
	local function at(r, u, f)
		local x, _, z = self:hips()
		local rx, rz = rightOf(self.dx, self.dz)
		return { x = x + rx * r + self.dx * f, y = u, z = z + rz * r + self.dz * f }
	end
	-- shards and sparks struck off the floor on the beats
	for i = 0, 7 do
		local when = track.first + (4 + i * 2) * track.beat
		if when < track.last - 0.6 then
			self:cue("beat" .. i, when, function()
				local side = i % 2 == 0 and 1 or -1
				fx:play(i % 3 == 0 and "veil" or "parry_spark", at(side * 0.75, 0.15 + 0.15 * (i % 3), 0.35),
					{ scale = 0.8, color = { 0.6, 0.3, 1.0 } })
				view.trauma = math.max(view.trauma, 0.18)
			end)
		end
	end
	self:cue("last", track.last, function()
		view.trauma = 0.75
		view.sfx:play("chain")
		fx:play("break_shatter", at(0, 1.0, 0.5), { scale = 1.3, color = { 1.0, 0.55, 0.15 } })
		fx:play("crit_burst", at(0, 1.3, 0.6), { scale = 1.2 })
		fx:screen("speedLines", 0.7, 0.4)
		local title = "VICTORY"
		local line = "TARGET ASLEEP" .. (view.levelUp and (" // LEVEL " .. view.levelUp) or "")
		view.ui:celebrate(title, line, "+" .. (view.xpGained or 0) .. " XP")
	end)
end

-- Cuts between angles on the music; each drifts a little. The angle is around her from straight ahead (to the
-- picture's right when positive), then the distance, the camera's height and how far to the picture's right of
-- her to look (to her left keeps her right of the closing words)
function Victory:shot()
	local t, track = self.t, self.track
	local function span(from, to)
		return clamp01((t - from) / (to - from))
	end
	local bar = 4 * track.beat
	if t < bar then -- she turns round
		local k = smooth(span(0, bar))
		return lerp(-0.35, -0.1, k), lerp(4.4, 3.4, k), lerp(0.7, 1.0, k), 0
	elseif t < 2 * bar then -- low, from the side
		local k = span(bar, 2 * bar)
		return lerp(0.75, 0.5, k), 3.3, 0.45, 0
	elseif t < 2.5 * bar then -- from above, the whole circle of the legs
		local k = span(2 * bar, 2.5 * bar)
		return lerp(-0.6, -0.35, k), 3.2, 2.2, 0
	elseif t < 3 * bar then
		local k = span(2.5 * bar, 3 * bar)
		return lerp(-0.9, -0.7, k), 3.2, 0.6, 0
	elseif t < track.last - 0.5 then -- swings round in front of her
		local k = smooth(span(3 * bar, track.last - 0.5))
		return lerp(0.9, 0.1, k), 3.6, 1.4, 0
	end
	local k = 1 - (1 - span(track.last - 0.5, track.last + 2.5)) ^ 3
	return lerp(0.22, 0.08, k), lerp(3.5, 3.0, k), lerp(0.5, 0.7, k), -0.55
end

function Victory:camera(dt)
	local view, dx, dz = self.view, self.dx, self.dz
	local rx, rz = rightOf(dx, dz)
	local angle, dist, height, aim = self:shot()
	-- follows her hips, not each swing of them
	local hx, hy, hz = self:hips()
	local focus = self.focus
	if not focus or self.age < 0.3 then
		focus = { x = hx, y = hy, z = hz }
		self.focus = focus
	end
	local ease = 1 - math.exp(-dt * 5)
	focus.x, focus.y, focus.z = lerp(focus.x, hx, ease), lerp(focus.y, hy, ease), lerp(focus.z, hz, ease)

	local look = { focus.x + rx * aim, 0.45 + 0.45 * focus.y, focus.z + rz * aim }
	local c, s = math.cos(angle) * dist, math.sin(angle) * dist
	local pos = { focus.x - dx * c + rx * s, height, focus.z - dz * c + rz * s }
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
	-- or the walking about would sit out the rest of the routine as an action of theirs
	local model = self.hero.model
	self.view.Anim.loop(model, "breathe", 0)
	self.view.Anim.acted(model)
	for _, attachment in ipairs(self.hidden) do
		attachment:setShown(true)
	end
	self.hidden = {}
end

return Victory
