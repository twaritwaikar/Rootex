-- The locomotion state machine of every character: the player, the wardens and the fighters.
--
--   idle -> start -> walk <-> run -> stop -> idle      turn: rotating on the spot
--   idle <-> crouchDown/Up <-> crouchIdle <-> crouchWalk -> crouchStop
--   action: a one-off clip (anim.lua's once), left when it ends or the character moves off
--
-- Scripts say what the character is doing with Locomotion.update every frame; TRANSITIONS decides the
-- state and each state the clips. Moving blends the gait's forward and back clips, which the engine
-- keeps on the same step (phase), and turns the legs to the direction of travel under a torso which
-- keeps facing ahead (orientation warping). The mocap side steps aren't used: they cross the legs.
-- The engine smooths every change of clips (inertialization), so a transition only needs its duration.
--
--   input = { moving, speed (m/s covered), top (m/s of the gait), stride (scale of the steps), run,
--             crouched, forward, right
--             (direction of travel as seen by the body, a unit vector), turning (rad/s), idle (clip) }
local Config = dofile("game/stealth/scripts/config.lua")
local Anim = dofile("game/stealth/scripts/anim.lua")

local Locomotion = {}

local START_SECONDS = 0.18 -- a start can still be called off as a tap
local STOP_SECONDS = 0.3 -- moving again within this carries on with the same step
local TURNING = 0.6 -- radians per second on the spot

-- The clips of each gait's directional blend. A gait without a back clip turns the body instead.
local GAITS = {
	walk = { forward = "walk" },
	run = { forward = "run" },
	crouch = { forward = "crouchWalk", back = "crouchWalkBack" },
	-- there is no crouched run clip: the long sneaking step, quickened
	crouchRun = { forward = "sneak" },
}
-- How far past straight sideways the travel has to be before the other clip takes over (cosine)
local SWITCH = 0.2

RaidLocomotion = RaidLocomotion or setmetatable({}, { __mode = "k" })

local function machine(entity)
	local m = RaidLocomotion[entity]
	if not m then
		m = { state = "idle", time = 0, idle = "breathe" }
		RaidLocomotion[entity] = m
	end
	return m
end

-- What the transitions ask about
local function still(input) return not input.moving end
local function moving(input) return input.moving end
local function walking(input) return input.moving and not input.run and not input.crouched end
local function running(input) return input.moving and input.run and not input.crouched end
local function sneaking(input) return input.moving and input.crouched end
local function ducking(input) return input.crouched and not input.moving end
local function rising(input) return not input.crouched and not input.moving end
local function turning(input) return not input.moving and not input.crouched and (input.turning or 0) > TURNING end
local function after(seconds, also)
	return function(input, m) return m.time >= seconds and also(input, m) end
end
local function over(also)
	return function(input, m) return m.time >= (m.length or 0) and also(input, m) end
end

-- state -> ordered { next state, condition, cross-fade seconds }
local TRANSITIONS = {
	idle = {
		{ "start", walking, 0.22 }, { "run", running, 0.16 }, { "crouchWalk", sneaking, 0.22 },
		{ "crouchDown", ducking, 0.12 }, { "turn", turning, 0.25 },
	},
	turn = {
		{ "start", walking, 0.22 }, { "run", running, 0.16 }, { "crouchDown", ducking, 0.12 },
		{ "idle", function(input) return not turning(input) end, 0.25 },
	},
	start = {
		{ "run", running, 0.2 }, { "crouchWalk", sneaking, 0.25 }, { "stop", still, 0.3 },
		{ "walk", after(START_SECONDS, walking), 0.2 },
	},
	walk = {
		{ "run", running, 0.22 }, { "crouchWalk", sneaking, 0.3 }, { "stop", still, 0.3 },
	},
	run = {
		{ "walk", walking, 0.3 }, { "crouchWalk", sneaking, 0.3 }, { "stop", still, 0.34 },
	},
	stop = {
		{ "walk", walking, 0.22 }, { "run", running, 0.2 }, { "crouchWalk", sneaking, 0.25 },
		{ "crouchDown", ducking, 0.15 }, { "idle", after(STOP_SECONDS, still), 0.25 },
	},
	crouchDown = {
		{ "crouchWalk", sneaking, 0.25 }, { "run", running, 0.18 }, { "start", walking, 0.22 },
		{ "crouchUp", rising, 0.12 }, { "crouchIdle", over(ducking), 0.25 },
	},
	crouchUp = {
		{ "start", walking, 0.22 }, { "run", running, 0.18 }, { "crouchWalk", sneaking, 0.22 },
		{ "crouchDown", ducking, 0.12 }, { "idle", over(rising), 0.25 },
	},
	crouchIdle = {
		{ "crouchWalk", sneaking, 0.22 }, { "crouchUp", rising, 0.12 }, { "run", running, 0.18 },
		{ "start", walking, 0.22 },
	},
	crouchWalk = {
		{ "walk", walking, 0.3 }, { "run", running, 0.22 }, { "crouchStop", ducking, 0.3 },
		{ "stop", still, 0.3 },
	},
	crouchStop = {
		{ "crouchWalk", sneaking, 0.22 }, { "run", running, 0.18 }, { "start", walking, 0.22 },
		{ "crouchUp", rising, 0.12 }, { "crouchIdle", after(STOP_SECONDS, ducking), 0.25 },
	},
	-- after an attack, a hit or a dodge: back to standing, or straight into moving
	action = {
		{ "walk", walking, 0.18 }, { "run", running, 0.14 }, { "crouchWalk", sneaking, 0.18 },
		{ "crouchIdle", over(ducking), 0.28 }, { "idle", over(rising), 0.28 },
	},
}

-- The clips of a direction of travel, their weights and how far to turn the legs from them (radians,
-- anticlockwise)
local function directional(m, gait, forward, right)
	local set = GAITS[gait]
	if not (set.back and Anim.has(set.back)) then
		return { set.forward }, { 1 }, 0
	end
	if forward < -SWITCH then
		m.backwards = true
	elseif forward > SWITCH then
		m.backwards = false
	elseif math.abs(m.warp or 0) > 0.5 then
		-- sideways: whichever leaves the legs turned as they are, rather than swinging them round
		m.backwards = m.warp * right > 0
	end
	local ahead = m.backwards and -1 or 1
	-- travelling backwards the legs turn the other way for the same side
	local warp = math.atan(-right * ahead / math.max(forward * ahead, 1e-3))
	if forward * ahead < 0 then
		warp = (right * ahead > 0 and -1 or 1) * math.pi / 2
	end
	return { set.forward, set.back }, { m.backwards and 0 or 1, m.backwards and 1 or 0 }, warp
end

-- Cycles per second which make the blend cover `speed`, from the ground each clip walks over in a cycle
local function cadence(entity, names, weights, speed, scale)
	local length = 0
	for i, name in ipairs(names) do
		length = length + Anim.stride(entity, name) * weights[i]
	end
	return speed / math.max(length * scale, 0.2)
end

local function move(entity, m, input, fade)
	local gait = input.run and "run" or "walk"
	if input.crouched then
		gait = input.run and Anim.has("sneak") and "crouchRun" or "crouch"
	end
	local names, weights, warp = directional(m, gait, input.forward or 1, input.right or 0)
	if gait == "crouch" and not Anim.has("crouchWalk") then
		names, weights, warp = { "sneak" }, { 1 }, 0
	end
	local scale = input.stride or 1
	-- Steps at the pace really covered, so that the feet keep to the floor
	local speed = math.max(input.speed, (input.top or input.speed) * 0.1)
	Anim.blend(entity, names, weights, fade, cadence(entity, names, weights, speed, scale))
	m.warp = warp
	entity.animatedModel:setOrientationWarp(warp)
	entity.animatedModel:setStrideScale(scale)
end

-- What each state plays, on entering it and on every frame in it
local function play(entity, m, input, fade)
	local state = m.state
	if not (state == "start" or state == "walk" or state == "run" or state == "crouchWalk") then
		m.warp = 0
		entity.animatedModel:setOrientationWarp(0)
		entity.animatedModel:setStrideScale(1)
	end
	if state == "start" or state == "walk" or state == "run" or state == "crouchWalk" then
		move(entity, m, input, fade)
	elseif state == "idle" or state == "turn" or state == "stop" then
		Anim.loop(entity, input.idle or "breathe", fade)
	elseif state == "crouchIdle" or state == "crouchStop" then
		Anim.loop(entity, "crouch", fade)
	end
end

local function enter(entity, m, state, input, fade)
	m.state, m.time, m.length = state, 0, nil
	if state == "crouchDown" or state == "crouchUp" then
		local name, speed = "standToCrouch", 1.8
		if state == "crouchUp" then
			name, speed = "crouchToStand", 1.3
		end
		if Anim.has(name) then
			Anim.once(entity, name, fade, speed)
			Anim.acted(entity) -- part of this state, not an action
			m.length = Anim.duration(entity, name) / speed - 0.1
		end
	end
	play(entity, m, input, fade)
end

function Locomotion.update(entity, dt, input)
	local m = machine(entity)
	local length = Anim.acted(entity)
	if length then
		m.state, m.time, m.length = "action", 0, length
	end
	m.time = m.time + dt
	for _, transition in ipairs(TRANSITIONS[m.state]) do
		if transition[2](input, m) then
			enter(entity, m, transition[1], input, transition[3])
			return m.state
		end
	end
	play(entity, m, input, 0.25)
	return m.state
end

-- Puts a character straight into "idle" or "crouchIdle", as after a fight or a load
function Locomotion.reset(entity, state, fade, idle)
	local m = machine(entity)
	Anim.acted(entity)
	enter(entity, m, state or "idle", { idle = idle }, fade or 0.25)
end

function Locomotion.state(entity)
	return machine(entity).state
end

-- Fights move fighters by sliding them; these give the slide its steps and the return its stance
function Locomotion.stance(entity, isPlayer, fade)
	Locomotion.reset(entity, isPlayer and "crouchIdle" or "idle", fade or 0.3, not isPlayer and "stance" or nil)
end

-- gait "walk" or "run", at `rate` times the clip's own speed; negative steps backwards
function Locomotion.advance(entity, gait, rate, fade)
	local m = machine(entity)
	Anim.acted(entity)
	m.state, m.time = gait, 0
	entity.animatedModel:setOrientationWarp(0)
	entity.animatedModel:setStrideScale(1)
	Anim.loop(entity, gait, fade, rate)
end

return Locomotion
