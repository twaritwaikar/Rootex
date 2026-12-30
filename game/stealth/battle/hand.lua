-- The player's own forearm and hand, seen in first person: the hero model's left arm (everything else
-- of it collapsed away), hung on the camera. It breathes while a command is chosen, shapes itself for
-- the highlighted skill, casts, closes into a fist as an attack is parried and punches for the counter.
--
--   local hand = Hand.create(view)   -- once per fight
--   hand:update(dt)                  -- every frame, after the camera
--   hand:parried()  hand:missed()  hand:cast(action, lead)  hand:counter()
--   hand:close()
local Hand = {}
Hand.__index = Hand

local SCENE = "game/stealth/scenes/view_arm.scene.json"
local SCALE = 0.9 -- as the hero's own model
local FINGERS = { "Thumb", "Index", "Middle", "Ring", "Pinky" }
local JOINTS = { 0.95, 1.35, 1.1 } -- radians of each joint of a fully curled finger
local THUMB_JOINTS = { 0.45, 0.7, 0.85 }

-- A pose: where the wrist is on screen (fractions) and how far from the eye (metres), where the
-- forearm points and the palm faces (camera space: x right, y up, z towards the player), how far the
-- wrist is bent, each finger curled (0 straight, 1 closed), thumb to little finger, and fanned out.
local function pose(x, y, d, dir, palm, curl, spread, bend)
	return { x - 0.02, y, d, dir[1], dir[2], dir[3], palm[1], palm[2], palm[3],
		curl[1], curl[2], curl[3], curl[4], curl[5], spread or 0, bend or 0 }
end

local FIST = { 0.85, 1, 1, 1, 1 }

local POSES = {
	-- at ease, the back of the hand towards us: the Morrowind idle
	idle = pose(0.095, 0.66, 0.55, { 0.3, 0.8, -0.5 }, { 0.55, -0.25, -0.8 }, { 0.2, 0.22, 0.32, 0.42, 0.5 }, 0.15),
	-- out of the way, between things
	low = pose(0.05, 0.92, 0.55, { 0.3, 0.7, -0.6 }, { 0.5, -0.3, -0.8 }, { 0.3, 0.45, 0.5, 0.55, 0.6 }),

	-- one for each skill, shown while it is highlighted
	strike = pose(0.09, 0.64, 0.52, { 0.35, 0.75, -0.55 }, { 0.9, -0.3, 0.2 }, FIST, 0, -0.15),
	umbral_fang = pose(0.11, 0.57, 0.55, { 0.3, 0.85, -0.45 }, { 0.35, 0.15, -0.93 }, { 0.35, 0.5, 0.52, 0.55, 0.6 }, 1, -0.35),
	veil = pose(0.11, 0.56, 0.58, { 0.45, 0.75, -0.5 }, { 0.1, -0.35, -0.93 }, { 0.15, 0.04, 0.04, 0.05, 0.1 }, 0, -0.25),
	snuff = pose(0.11, 0.58, 0.52, { 0.35, 0.8, -0.45 }, { 0.85, 0.0, -0.5 }, { 0.6, 0.55, 0.95, 1, 1 }, 0, 0.3),
	blood_thorn = pose(0.09, 0.62, 0.55, { 0.25, 0.7, -0.65 }, { 0.8, 0.45, -0.4 }, { 0.8, 0, 0, 0.95, 1 }, 0.4, -0.1),
	eclipse = pose(0.105, 0.52, 0.56, { 0.2, 0.9, -0.4 }, { 0.3, 0.55, 0.78 }, { 0.1, 0.18, 0.2, 0.25, 0.3 }, 1, 0.2),
	ambush = pose(0.085, 0.6, 0.5, { 0.5, 0.7, -0.5 }, { 0.75, -0.66, 0.0 }, { 0.6, 0, 0, 0, 0 }, -0.3, 0),

	-- an attack coming: the open hand up between it and us
	guard = pose(0.11, 0.57, 0.54, { 0.32, 0.86, -0.4 }, { 0.3, -0.1, -0.95 }, { 0.1, 0.12, 0.15, 0.2, 0.25 }, 0.8, -0.35),
	fist = pose(0.12, 0.56, 0.52, { 0.32, 0.85, -0.42 }, { 0.55, -0.2, -0.8 }, FIST, 0, 0.05),

	-- the counter: drawn back past the shoulder, then driven into the screen
	windup = pose(0.04, 0.8, 0.46, { 0.55, 0.45, -0.7 }, { 0.6, -0.75, -0.25 }, FIST, 0, 0.2),
	punch = pose(0.25, 0.5, 0.6, { 0.45, 0.35, -0.82 }, { 0.15, -0.99, 0.05 }, FIST, 0, 0.1),
}

-- Where a skill's cast throws the hand, from its own shape
local function thrust(shape, x, y, d)
	local out = {}
	for i, v in ipairs(shape) do
		out[i] = v
	end
	out[1], out[2], out[3] = out[1] + x, out[2] + y, out[3] + d
	return out
end

local function normal(x, y, z)
	local length = math.sqrt(x * x + y * y + z * z)
	if length < 1e-6 then
		return 0, 1, 0
	end
	return x / length, y / length, z / length
end

local function cross(ax, ay, az, bx, by, bz)
	return ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx
end

-- An orthonormal basis: the first direction, the second made square to it, and their cross
local function basis(f, n)
	local fx, fy, fz = normal(f[1], f[2], f[3])
	local dot = n[1] * fx + n[2] * fy + n[3] * fz
	local nx, ny, nz = normal(n[1] - fx * dot, n[2] - fy * dot, n[3] - fz * dot)
	return { { fx, fy, fz }, { nx, ny, nz }, { cross(fx, fy, fz, nx, ny, nz) } }
end

-- The quaternion turning basis a into basis b
local function turning(a, b)
	local m = {}
	for row = 1, 3 do
		m[row] = {}
		for column = 1, 3 do
			m[row][column] = b[1][row] * a[1][column] + b[2][row] * a[2][column] + b[3][row] * a[3][column]
		end
	end
	local x, y, z, w
	local trace = m[1][1] + m[2][2] + m[3][3]
	if trace > 0 then
		local s = math.sqrt(trace + 1) * 2
		x, y, z, w = (m[3][2] - m[2][3]) / s, (m[1][3] - m[3][1]) / s, (m[2][1] - m[1][2]) / s, s / 4
	elseif m[1][1] > m[2][2] and m[1][1] > m[3][3] then
		local s = math.sqrt(1 + m[1][1] - m[2][2] - m[3][3]) * 2
		x, y, z, w = s / 4, (m[1][2] + m[2][1]) / s, (m[1][3] + m[3][1]) / s, (m[3][2] - m[2][3]) / s
	elseif m[2][2] > m[3][3] then
		local s = math.sqrt(1 + m[2][2] - m[1][1] - m[3][3]) * 2
		x, y, z, w = (m[1][2] + m[2][1]) / s, s / 4, (m[2][3] + m[3][2]) / s, (m[1][3] - m[3][1]) / s
	else
		local s = math.sqrt(1 + m[3][3] - m[1][1] - m[2][2]) * 2
		x, y, z, w = (m[1][3] + m[3][1]) / s, (m[2][3] + m[3][2]) / s, s / 4, (m[2][1] - m[1][2]) / s
	end
	return x, y, z, w
end

local function sub(a, b)
	return { a.x - b.x, a.y - b.y, a.z - b.z }
end

function Hand.create(view)
	local found = RTX.Scene.FindScenesByName("ViewArm")
	local scene = found and found[1]
	if not scene then
		local made = RTX.Scene.CreateFromFile(SCENE)
		view.camera:getScene():addChild(made)
		found = RTX.Scene.FindScenesByName("ViewArm")
		scene = found and found[1]
	end
	if not scene then
		print("ERROR: the view arm could not be made")
		return nil
	end
	local entity = scene.entity
	local model = entity.animatedModel
	model:setOverlay(true)
	model:setCastShadows(false)
	model:copyStaticLights(view.hero.model.animatedModel)
	if not model:isolateBone("LeftForeArm") then
		return nil
	end

	local function rest(name)
		return model:getRestPosition("Left" .. name)
	end
	local elbow, wrist = rest("ForeArm"), rest("Hand")
	local index, pinky = rest("HandIndex1"), rest("HandPinky1")
	-- in the rest pose the arm hangs, the palm towards the body
	local rig = { wrist = wrist, forward = sub(wrist, elbow), palm = { -1, 0, 0 } }
	rig.basis = basis(rig.forward, rig.palm)
	local n = rig.basis[2]
	rig.lateral = rig.basis[3] -- the wrist bends about this
	rig.fingers = {}
	local middle = rest("HandMiddle1")
	for i, name in ipairs(FINGERS) do
		local base, mid = rest("Hand" .. name .. "1"), rest("Hand" .. name .. "3")
		local d = sub(mid, base)
		local towards = n
		if i == 1 then
			-- the thumb closes across the palm
			local across = sub(pinky, base)
			local ax, ay, az = normal(across[1], across[2], across[3])
			towards = { ax + n[1], ay + n[2], az + n[3] }
		end
		local cx, cy, cz = normal(cross(d[1], d[2], d[3], towards[1], towards[2], towards[3]))
		-- fanning: about the palm's normal, away from the middle finger
		local side = (base.x - middle.x) * (index.x - pinky.x) + (base.y - middle.y) * (index.y - pinky.y)
			+ (base.z - middle.z) * (index.z - pinky.z)
		local out = sub(index, pinky)
		local sx, sy, sz = normal(cross(d[1], d[2], d[3], out[1], out[2], out[3]))
		local amount = ({ 0.45, 0.16, 0.02, -0.12, -0.3 })[i]
		rig.fingers[i] = { name = "LeftHand" .. name, curl = { cx, cy, cz }, fan = { sx, sy, sz }, amount = amount }
	end

	local self = setmetatable({
		view = view, entity = entity, model = model, rig = rig, value = {}, speed = {},
		time = 0, kick = 0, kickSpeed = 0, grip = 0, glow = 0, shownFor = nil,
	}, Hand)
	for i, v in ipairs(POSES.low) do
		self.value[i], self.speed[i] = v, 0
	end
	model:setVisible(true)
	return self
end

-- A parry: the hand is knocked back and springs
function Hand:parried()
	self.kickSpeed = self.kickSpeed + 3.2
	self.flash = 0
end

-- A hit got through
function Hand:missed()
	self.kickSpeed = self.kickSpeed - 4.5
	self.stung = 0
	self.grip = 0
end

function Hand:cast(action, lead)
	self.casting = { action = action, age = 0, lead = math.max(0.25, lead or 0.5) }
end

function Hand:counter()
	self.punch = { age = 0 }
end

-- What the hand should be doing now: a pose, how quickly to get there, and the effect on it
function Hand:want(dt)
	local view = self.view
	local battle = view.battle

	local punch = self.punch
	if punch then
		punch.age = punch.age + dt
		local t = punch.age
		if t < 0.36 then
			return POSES.windup, 16, "counter", t / 0.36
		elseif t < 0.8 then
			return POSES.punch, t < 0.56 and 30 or 14, "counter", 1
		elseif t < 1.15 then
			return POSES.idle, 8
		end
		self.punch = nil
	end

	if view.ending then
		return POSES.low, 6
	end

	local cast = self.casting
	if cast then
		cast.age = cast.age + dt
		local shape = POSES[cast.action] or POSES.idle
		if cast.age < cast.lead * 0.7 then
			return thrust(shape, -0.015, 0.05, -0.06), 9, cast.action, 1
		elseif cast.age < cast.lead + 0.25 then
			return thrust(shape, 0.075, -0.07, 0.17), 22, cast.action, 1.6
		end
		self.casting = nil
	end

	if battle.phase ~= "command" then
		self.opened = nil
	end

	-- thinking: at ease until the player starts looking through the skills
	if battle.phase == "command" and view.menuOpen then
		self.opened = self.opened or view.selected
		if view.selected ~= self.opened then
			self.opened = 0
		elseif self.opened ~= 0 then
			return POSES.idle, 8
		end
		local option = battle:options()[view.selected]
		local id = option and option.id
		if POSES[id] then
			return POSES[id], 11, id, option.enabled and 0.8 or 0.2
		end
		return POSES.idle, 8
	end

	local attack = battle.attack
	if attack and attack.start then
		local whole = true
		for _, hit in ipairs(attack.hits) do
			if hit.defence == "dodge" or (hit.done and hit.defence ~= "parry") then
				whole = false
			end
		end
		local progress = whole and math.max(0, math.min(1, (battle.clock - attack.start) / attack.duration)) or 0
		self.grip = self.grip + (progress - self.grip) * (1 - math.exp(-dt * 7))
		local mixed = {}
		for i, open in ipairs(POSES.guard) do
			mixed[i] = open + (POSES.fist[i] - open) * self.grip
		end
		return mixed, 12, "guard", self.grip
	end

	return POSES.idle, 6
end

function Hand:update(dt)
	local view = self.view
	dt = math.min(dt, 0.05)
	self.time = self.time + dt
	local target, rate, effect, strength = self:want(dt)

	-- critically damped: smooth, never overshooting, the same at any frame rate
	local decay = math.exp(-rate * dt)
	for i = 1, #target do
		local from = self.value[i] - target[i]
		local along = (self.speed[i] + rate * from) * dt
		self.speed[i] = (self.speed[i] - rate * along) * decay
		self.value[i] = target[i] + (from + along) * decay
	end
	-- the knock of a parry or a hit, an underdamped spring
	self.kickSpeed = (self.kickSpeed - self.kick * 190 * dt) * math.exp(-11 * dt)
	self.kick = self.kick + self.kickSpeed * dt

	local v = self.value
	local t = self.time
	-- breathing, in step with the camera's
	local rise = view.breathPhase and math.sin(view.breathPhase * 2 * math.pi) * (view.breathWeight or 0) or 0
	local sway = math.sin(t * 0.9) * 0.004
	local x, y, d = v[1] + sway - self.kick * 0.12, v[2] - rise * 0.014 + self.kick * 0.16, v[3] - self.kick * 0.3
	-- a breaking enemy, or a veil being drawn, sets it moving
	local foe = view.ui.cards and view.ui.cards[1]
	local strain = foe and foe.maxBrk and foe.maxBrk > 0 and math.max(0, ((foe.brk or 0) / foe.maxBrk - 0.6) / 0.4) or 0
	if effect == "guard" then
		x, y = x + math.sin(t * 31) * 0.0016 * strain, y + math.sin(t * 37) * 0.002 * strain
	elseif effect == "veil" then
		x = x + math.sin(t * 2.6) * 0.016
	end

	-- the screen's half height and half width a metre out, in this camera
	local halfUp = math.tan(0.45)
	local halfRight = halfUp * self:aspect()

	local dir = { v[4], v[5] + rise * 0.03, v[6] }
	local palm = { v[7], v[8], v[9] }
	if effect == "snuff" then
		palm[1] = palm[1] + math.sin(t * 5) * 0.06
	end
	local rig = self.rig
	local qx, qy, qz, qw = turning(rig.basis, basis(dir, palm))
	local px, py, pz = (2 * x - 1) * halfRight * d, (1 - 2 * y) * halfUp * d, -d
	-- the wrist goes where the pose says: rotate its rest place and take that off
	local wx, wy, wz = rig.wrist.x * SCALE, rig.wrist.y * SCALE, rig.wrist.z * SCALE
	local tx, ty, tz = cross(qx, qy, qz, wx, wy, wz)
	tx, ty, tz = 2 * tx, 2 * ty, 2 * tz
	local cx, cy, cz = cross(qx, qy, qz, tx, ty, tz)
	local rx, ry, rz = wx + qw * tx + cx, wy + qw * ty + cy, wz + qw * tz + cz
	local transform = self.entity.transform
	transform:setPosition(RTX.Vector3.new(px - rx, py - ry, pz - rz))
	transform.rotation = RTX.Quaternion.new(qx, qy, qz, qw)

	local model = self.model
	model:clearTurns()
	local lateral = rig.lateral
	model:turnBone("LeftHand", lateral[1], lateral[2], lateral[3], v[16] + rise * 0.04 - self.kick * 1.2)
	for i, finger in ipairs(rig.fingers) do
		-- never quite still: each finger stirs on its own, and a straining hand clutches
		local stir = math.sin(t * (1.1 + i * 0.17) + i * 1.9) * 0.025 + rise * 0.045
		local curl = math.max(0, math.min(1, v[9 + i] + stir + self.kick * 0.25))
		local joints = i == 1 and THUMB_JOINTS or JOINTS
		local fan = finger.fan
		model:turnBone(finger.name .. "1", fan[1], fan[2], fan[3], v[15] * finger.amount * (1 - curl * 0.8))
		for j = 1, 3 do
			local axis = finger.curl
			model:turnBone(finger.name .. j, axis[1], axis[2], axis[3], curl * joints[j])
		end
	end

	self:effects(dt, effect, strength, x, y, d, dir, halfUp)
end

-- How much wider than tall the picture is, measured by projecting a point beside the view
function Hand:aspect()
	local v = self.view.view
	if v and RTX.VFX then
		local fx, fz = self.view.World.forward(v.yaw)
		local cp, sp = math.cos(v.pitch), math.sin(v.pitch)
		local side = 0.3
		local u = RTX.VFX.Project(v.x + fx * cp - fz * side, v.y + sp, v.z + fz * cp + fx * side)
		if u and u > 0.52 and u < 0.98 then
			self.ratio = side / (2 * u - 1) / math.tan(0.45)
		end
	end
	return self.ratio or 16 / 9
end

-- The glow and motes over the hand, drawn by the HUD where the palm is on screen
function Hand:effects(dt, kind, strength, x, y, d, dir, halfUp)
	-- the palm lies a little past the wrist, along the forearm
	local length = math.sqrt(dir[1] * dir[1] + dir[2] * dir[2] + dir[3] * dir[3])
	local reach = 0.09 / length
	local palmD = d - dir[3] * reach
	local up = dir[2] * reach / (2 * halfUp * palmD)
	local right = dir[1] * reach / (2 * halfUp * self:aspect() * palmD)
	local px, py = x + right, y - up

	if self.kind ~= kind then
		self.kind, self.glow = kind, 0
	end
	self.glow = self.glow + ((strength or 0) - self.glow) * (1 - math.exp(-dt * 8))
	local flash, stung
	if self.flash then
		self.flash = self.flash + dt
		flash = math.max(0, 1 - self.flash / 0.25)
		if self.flash > 0.25 then
			self.flash = nil
		end
	end
	if self.stung then
		self.stung = self.stung + dt
		stung = math.max(0, 1 - self.stung / 0.3)
		if self.stung > 0.3 then
			self.stung = nil
		end
	end
	-- the counter lands on the glass where the knuckles stop
	local punch = self.punch
	local strike = punch and punch.age >= 0.55 and punch.age < 1.1 and punch.age - 0.55 or nil
	self.at = { x = x, y = y, d = d, palmX = px, palmY = py }
	self.view.ui:handfx(kind, px, py, self.glow, self.time, flash or 0, stung or 0, strike)
end

function Hand:probe()
	return { kind = self.kind, grip = self.grip, punch = self.punch and self.punch.age,
		at = self.at, value = self.value }
end

function Hand:close()
	self.model:setVisible(false)
	self.view.ui:handfx(nil)
end

return Hand
