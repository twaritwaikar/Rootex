-- The player's own hands, seen in first person: long clawed arms (tools/gen_view_arms.py) hung on the
-- camera. The left breathes while a command is chosen, shapes itself for the highlighted skill, casts,
-- closes into a fist as an attack is parried and punches for the counter. The right comes in beside the
-- command list and points at the highlighted entry.
--
--   local hand = Hand.create(view)   -- once per fight
--   hand:update(dt)                  -- every frame, after the camera
--   hand:parried()  hand:missed()  hand:cast(action, lead)  hand:counter()
--   hand:close()
local Hand = {}
Hand.__index = Hand

local LEFT = { scene = "game/stealth/scenes/view_arm.scene.json", name = "ViewArm" }
local RIGHT = { scene = "game/stealth/scenes/view_point.scene.json", name = "ViewPointer" }
local FINGERS = { "Thumb", "Index", "Middle", "Ring", "Pinky" }
local JOINTS = { 1.05, 1.45, 1.1 } -- radians of each joint of a fully curled finger
local THUMB_JOINTS = { 0.45, 0.7, 0.85 }
local CLAW = 0.036 -- metres of claw past the last joint

-- A pose: where the wrist is on screen (fractions) and how far from the eye (metres), where the
-- forearm points and the palm faces (camera space: x right, y up, z towards the player), how far the
-- wrist is bent, each finger curled (0 straight, 1 closed), thumb to little finger, and fanned out.
local function pose(x, y, d, dir, palm, curl, spread, bend)
	return { x, y, d, dir[1], dir[2], dir[3], palm[1], palm[2], palm[3],
		curl[1], curl[2], curl[3], curl[4], curl[5], spread or 0, bend or 0 }
end

local FIST = { 0.8, 1, 1, 1, 1 }

local POSES = {
	-- thinking: forefinger and thumb out towards the foe, the others curled
	idle = pose(0.105, 0.63, 0.68, { 0.55, 0.66, -0.5 }, { 0.72, -0.1, 0.68 }, { 0.0, 0.1, 0.55, 0.68, 0.8 }, 0.2),
	-- out of the way, between things
	low = pose(0.02, 1.05, 0.66, { 0.4, 0.7, -0.6 }, { 0.6, -0.2, 0.6 }, { 0.3, 0.45, 0.5, 0.55, 0.6 }),

	-- one for each skill, shown while it is highlighted
	strike = pose(0.11, 0.57, 0.64, { 0.5, 0.72, -0.48 }, { 0.82, -0.5, 0.25 }, FIST, 0, -0.15),
	umbral_fang = pose(0.115, 0.55, 0.68, { 0.28, 0.92, -0.28 }, { 0.3, 0.05, -0.95 }, { 0.2, 0.35, 0.42, 0.48, 0.55 }, 1, 0.3),
	veil = pose(0.11, 0.57, 0.68, { 0.35, 0.86, -0.36 }, { 0.55, 0.1, 0.83 }, { 0.1, 0.05, 0.2, 0.36, 0.52 }, 0.5, -0.35),
	snuff = pose(0.11, 0.56, 0.62, { 0.4, 0.82, -0.4 }, { 0.8, -0.2, 0.55 }, { 0.55, 0.52, 0.12, 0.26, 0.4 }, 0.4, 0.3),
	blood_thorn = pose(0.1, 0.62, 0.66, { 0.5, 0.62, -0.6 }, { 0.8, 0.2, 0.55 }, { 0.75, 0, 0, 0.9, 1 }, 0.5, -0.1),
	eclipse = pose(0.12, 0.54, 0.68, { 0.3, 0.84, -0.45 }, { 0.3, 0.8, 0.52 }, { 0.15, 0.25, 0.32, 0.4, 0.48 }, 0.9, -0.3),
	ambush = pose(0.09, 0.6, 0.62, { 0.55, 0.68, -0.48 }, { 0.75, -0.66, 0.0 }, { 0.6, 0, 0, 0, 0 }, -0.3, 0),

	-- an attack coming: the open claw up between it and us
	guard = pose(0.12, 0.56, 0.66, { 0.36, 0.89, -0.28 }, { 0.2, 0.0, -0.98 }, { 0.1, 0.12, 0.18, 0.24, 0.3 }, 0.9, -0.3),
	fist = pose(0.125, 0.55, 0.62, { 0.4, 0.84, -0.36 }, { 0.6, -0.25, -0.75 }, FIST, 0, 0.1),

	-- the counter: drawn back past the shoulder, then driven into the screen
	windup = pose(0.04, 0.78, 0.55, { 0.62, 0.5, -0.6 }, { 0.6, -0.75, -0.25 }, FIST, 0, 0.2),
	punch = pose(0.24, 0.52, 0.66, { 0.5, 0.34, -0.8 }, { 0.15, -0.99, 0.0 }, FIST, 0, 0.1),
}

-- the right hand: the long single-finger point
local POINT = { dir = { -0.82, 0.26, -0.5 }, palm = { -0.55, -0.15, 0.82 }, curl = { 0.05, 0.0, 0.7, 0.85, 0.95 },
	depth = 0.72 }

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

-- Turns an offset the way quaternion q does
local function rotate(qx, qy, qz, qw, x, y, z)
	local tx, ty, tz = cross(qx, qy, qz, x, y, z)
	tx, ty, tz = 2 * tx, 2 * ty, 2 * tz
	local cx, cy, cz = cross(qx, qy, qz, tx, ty, tz)
	return x + qw * tx + cx, y + qw * ty + cy, z + qw * tz + cz
end

local function sub(a, b)
	return { a.x - b.x, a.y - b.y, a.z - b.z }
end

-- Makes one side's arm on the camera, and measures its bones
local function build(view, side)
	local found = RTX.Scene.FindScenesByName(side.name)
	local scene = found and found[1]
	if not scene then
		local made = RTX.Scene.CreateFromFile(side.scene)
		view.camera:getScene():addChild(made)
		found = RTX.Scene.FindScenesByName(side.name)
		scene = found and found[1]
	end
	if not scene then
		print("ERROR: " .. side.name .. " could not be made")
		return nil
	end
	local entity = scene.entity
	local model = entity.animatedModel
	model:setOverlay(true)
	model:setCastShadows(false)
	model:setPosed(true)

	local function rest(name)
		return model:getRestPosition(name)
	end
	local wrist = rest("Hand")
	local index, pinky = rest("HandIndex1"), rest("HandPinky1")
	-- at rest the arm points up with the palm away
	local rig = { wrist = wrist, basis = basis({ 0, 1, 0 }, { 0, 0, -1 }) }
	local n = rig.basis[2]
	rig.lateral = rig.basis[3] -- the wrist bends about this
	-- from the wrist to the point of the forefinger's claw
	local last = rest("HandIndex4")
	local tip, past = sub(last, wrist), sub(last, index)
	local fx, fy, fz = normal(past[1], past[2], past[3])
	rig.tip = { tip[1] + fx * CLAW, tip[2] + fy * CLAW, tip[3] + fz * CLAW }
	rig.fingers = {}
	for i, name in ipairs(FINGERS) do
		local base = rest("Hand" .. name .. "1")
		local d = sub(rest("Hand" .. name .. "3"), base)
		local towards = n
		if i == 1 then
			-- the thumb closes across the palm
			local across = sub(pinky, base)
			local ax, ay, az = normal(across[1], across[2], across[3])
			towards = { ax + n[1], ay + n[2], az + n[3] }
		end
		local cx, cy, cz = normal(cross(d[1], d[2], d[3], towards[1], towards[2], towards[3]))
		-- fanning: in the plane of the palm, away from the middle
		local out = sub(index, pinky)
		local sx, sy, sz = normal(cross(d[1], d[2], d[3], out[1], out[2], out[3]))
		local amount = ({ 0.45, 0.2, 0.03, -0.14, -0.34 })[i]
		rig.fingers[i] = { name = "Hand" .. name, curl = { cx, cy, cz }, fan = { sx, sy, sz }, amount = amount }
	end
	return { entity = entity, model = model, rig = rig }
end

-- Puts an arm on the camera: its wrist at px, py, pz, or with `aim` the point of its forefinger there
local function place(arm, dir, palm, px, py, pz, aim)
	local rig = arm.rig
	local qx, qy, qz, qw = turning(rig.basis, basis(dir, palm))
	local ox, oy, oz = rig.wrist.x, rig.wrist.y, rig.wrist.z
	if aim then
		ox, oy, oz = ox + rig.tip[1], oy + rig.tip[2], oz + rig.tip[3]
	end
	local rx, ry, rz = rotate(qx, qy, qz, qw, ox, oy, oz)
	local transform = arm.entity.transform
	transform:setPosition(RTX.Vector3.new(px - rx, py - ry, pz - rz))
	transform.rotation = RTX.Quaternion.new(qx, qy, qz, qw)
end

local function shapeFingers(arm, curls, spread, stir)
	local model, rig = arm.model, arm.rig
	for i, finger in ipairs(rig.fingers) do
		local curl = math.max(0, math.min(1, curls[i] + stir(i)))
		local joints = i == 1 and THUMB_JOINTS or JOINTS
		local fan = finger.fan
		model:turnBone(finger.name .. "1", fan[1], fan[2], fan[3], spread * finger.amount * (1 - curl * 0.8))
		for j = 1, 3 do
			local axis = finger.curl
			model:turnBone(finger.name .. j, axis[1], axis[2], axis[3], curl * joints[j])
		end
	end
end

function Hand.create(view)
	local left = build(view, LEFT)
	if not left then
		return nil
	end
	local self = setmetatable({
		view = view, left = left, pointer = build(view, RIGHT), value = {}, speed = {},
		time = 0, kick = 0, kickSpeed = 0, grip = 0, glow = 0,
		point = { show = 0, tap = 0 },
	}, Hand)
	for i, v in ipairs(POSES.low) do
		self.value[i], self.speed[i] = v, 0
	end
	left.model:setVisible(true)
	if self.pointer then
		self.pointer.model:setVisible(false)
	end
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

-- The right hand beside the command list, the point of its claw on the highlighted entry
function Hand:updatePointer(dt, halfUp, halfRight, rise)
	local arm, point = self.pointer, self.point
	if not arm then
		return
	end
	local view = self.view
	local spot = view.menuOpen and view.battle.phase == "command" and view.ui:menuSpot()
	if spot then
		if point.show <= 0 then
			point.x, point.y, point.vx, point.vy = spot.x, spot.y, 0, 0
		end
		-- critically damped, from one entry to the next
		local rate = 16
		local decay = math.exp(-rate * dt)
		for _, axis in ipairs({ { "x", "vx" }, { "y", "vy" } }) do
			local from = point[axis[1]] - spot[axis[1]]
			local along = (point[axis[2]] + rate * from) * dt
			point[axis[2]] = (point[axis[2]] - rate * along) * decay
			point[axis[1]] = spot[axis[1]] + (from + along) * decay
		end
		point.picked = true
	elseif point.picked then
		-- chosen: one tap at the entry, then away
		point.picked, point.tap = false, 0.3
	end
	point.tap = math.max(0, point.tap - dt)
	local stay = spot or point.tap > 0.08
	point.show = math.max(0, math.min(1, point.show + (stay and dt / 0.28 or -dt / 0.22)))
	arm.model:setVisible(point.show > 0)
	if point.show <= 0 then
		return
	end
	local out = 1 - point.show
	out = out * out
	local tap = point.tap > 0 and math.sin(math.pi * (1 - point.tap / 0.3)) or 0
	local t = self.time
	local d = POINT.depth
	-- the claw stops just short of the entry; breathing and the tap move it along the way it points
	local x = point.x + 0.016 + out * 0.3 - tap * 0.022 + math.sin(t * 1.3) * 0.0022
	local y = point.y + 0.008 + out * 0.12 - rise * 0.006
	local dir = { POINT.dir[1], POINT.dir[2] + rise * 0.02, POINT.dir[3] }
	place(arm, dir, POINT.palm, (2 * x - 1) * halfRight * d, (1 - 2 * y) * halfUp * d, -d, true)
	arm.model:clearTurns()
	shapeFingers(arm, POINT.curl, 0.2, function(i)
		return i == 2 and tap * 0.12 or math.sin(t * 1.5 + i * 2.1) * 0.03
	end)
	self.pointing = { x = x, y = y }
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
	local arm = self.left
	place(arm, dir, palm, (2 * x - 1) * halfRight * d, (1 - 2 * y) * halfUp * d, -d)

	local model = arm.model
	model:clearTurns()
	local lateral = arm.rig.lateral
	model:turnBone("Hand", lateral[1], lateral[2], lateral[3], v[16] + rise * 0.04 - self.kick * 1.2)
	-- never quite still: each finger stirs on its own, and a straining hand clutches
	shapeFingers(arm, { v[10], v[11], v[12], v[13], v[14] }, v[15], function(i)
		return math.sin(t * (1.1 + i * 0.17) + i * 1.9) * 0.025 + rise * 0.045 + self.kick * 0.25
	end)
	self:updatePointer(dt, halfUp, halfRight, rise)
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

-- The glow, motes and sigil over the hand, drawn by the HUD where the palm and wrist are on screen
function Hand:effects(dt, kind, strength, x, y, d, dir, halfUp)
	-- the palm lies a little past the wrist, along the forearm
	local length = math.sqrt(dir[1] * dir[1] + dir[2] * dir[2] + dir[3] * dir[3])
	local reach = 0.07 / length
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
	self.view.ui:handfx(kind, px, py, self.glow, self.time, flash or 0, stung or 0, strike, x, y)
end

function Hand:probe()
	return { kind = self.kind, grip = self.grip, punch = self.punch and self.punch.age,
		at = self.at, pointing = self.pointing }
end

function Hand:close()
	self.left.model:setVisible(false)
	if self.pointer then
		self.pointer.model:setVisible(false)
	end
	self.view.ui:handfx(nil)
end

return Hand
