-- Plays characters' clips with cross-fades; locomotion.lua decides which while they move or stand. Clips come from the model ("idle", "walk", "run",
-- "jump") or from the extra files build_level.py found (listed in clips.lua).
local Extras = dofile("game/stealth/scripts/clips.lua")
local Config = dofile("game/stealth/scripts/config.lua")

local Anim = {}

local EMBEDDED = { idle = true, walk = true, run = true, jump = true }
-- What stands in for a clip which isn't there
local FALLBACK = {
	sneak = "walk", crouch = "idle", breathe = "idle", look = "idle", sleep = "idle",
	heavy = "attack", assassinate = "attack", stance = "breathe", attack = "jump", cast = "jump", dodge = "jump", parry = "idle", hit = "idle", fall = "idle",
}

-- What each character is playing. Every script dofiles its own copy of this file, so this is shared:
-- otherwise one script skips a change because it doesn't know what another one started.
RaidAnimState = RaidAnimState
	or { current = setmetatable({}, { __mode = "k" }), striking = setmetatable({}, { __mode = "k" }) }
local current, striking = RaidAnimState.current, RaidAnimState.striking

-- The player runs with a sprint clip
local SPRINT = "sprint"
local SPRINT_GROUND_SPEED = 6.0 -- metres per second which the clip covers at speed 1, on the player

-- Clips during which the feet leave the floor or the body lies on it, so nothing is planted
local NO_FOOT_IK = { fall = true, sleep = true, dodge = true, leapSlash = true, spartaKick = true, spinSlash = true, jump = true,
	victoryFlair = true, victorySpin = true, victoryShuffle = true }
local FLOOR = 0 -- every level is flat

-- What each character is playing (above), and the one-off clips which the locomotion hasn't seen yet
RaidAnimState.acted = RaidAnimState.acted or setmetatable({}, { __mode = "k" })
local acted = RaidAnimState.acted

function Anim.has(name)
	return EMBEDDED[name] or Extras[name] or false
end

-- What will really play for a name
local function pick(name)
	while not Anim.has(name) do
		name = FALLBACK[name] or "idle"
	end
	return name
end

-- What "attack", "heavy" and "assassinate" swing for each weapon, and how far into the clip the blow lands
local STRIKES = {
	dagger = { attack = { "slashSide", 0.37 }, heavy = { "greatSlash", 0.45 }, assassinate = { "reverseStab", 0.34 } },
	spear = { attack = { "spearThrust", 0.33 }, heavy = { "spearThrust", 0.33 } },
	mace = { attack = { "slashDown", 0.35 }, heavy = { "greatSlash", 0.45 } },
	sword = { attack = { "slashSide", 0.37 }, heavy = { "slashDown", 0.35 } },
	axe = { attack = { "greatSlash", 0.45 }, heavy = { "heavy", 0.32 } },
	dagger2 = { attack = { "doubleStab", 0.38 }, heavy = { "heavy", 0.32 } },
	rapier = { attack = { "reverseStab", 0.34 }, heavy = { "slashDown", 0.35 } },
	staff = { attack = { "slashBackhand", 0.32 }, heavy = { "heavy", 0.32 } },
}
-- Callers fit this fraction of a clip into the time left before the hit (see the attack sequences)
local CALLERS_CONTACT = 0.45

-- The entry of STRIKES for this character, or nil
local function strike(entity, name)
	local owner = entity:getName()
	local weapon = owner == "PlayerModel" and "dagger" or (RaidWeapons and RaidWeapons[owner])
	local found = STRIKES[weapon] and STRIKES[weapon][name]
	if found and Extras[found[1]] then
		return found
	end
end

local function resolve(entity, name)
	local found = strike(entity, name)
	name = pick(found and found[1] or name)
	return EMBEDDED[name] and ("Armature|" .. name) or name
end

-- The clip which plays for a name, without the model's own prefix
function Anim.name(entity, name)
	if name == "run" and Extras[SPRINT] and entity:getName() == "PlayerModel" then
		return SPRINT
	end
	return (resolve(entity, name):gsub("^Armature|", ""))
end

local function clipFor(entity, name)
	if name == "run" and Extras[SPRINT] and entity:getName() == "PlayerModel" then
		return SPRINT
	end
	return resolve(entity, name)
end

function Anim.duration(entity, name)
	return entity.animatedModel:getAnimationDuration(clipFor(entity, name))
end

-- Metres a clip walks in one cycle, measured from its feet
function Anim.stride(entity, name)
	return entity.animatedModel:getStride(clipFor(entity, name))
end

-- false: the run up to a melee blow is a slide, which mustn't cut off the swing which has just started
local function looping(entity, name)
	local cut = not (name == "run" and striking[entity])
	striking[entity] = nil
	return cut
end

-- Loops a clip, fading from whatever is on screen. Safe to call every frame.
function Anim.loop(entity, name, fade, speed)
	if not looping(entity, name) then
		return
	end
	local clip = clipFor(entity, name)
	if clip == SPRINT and name == "run" then
		-- `speed` is asked of the run clip, whose stride is shorter
		speed = (speed or 1) * Config.stride.run / SPRINT_GROUND_SPEED
	end
	local model = entity.animatedModel
	model:setFootIK(not NO_FOOT_IK[name], FLOOR)
	if current[entity] ~= clip then
		current[entity] = clip
		model:transition(clip, fade or 0.25)
		model:play()
	end
	model:setSpeedMultiplier(speed or 1)
end

-- Loops gait clips together by weight, in step, `cadence` cycles a second. Call every frame.
function Anim.blend(entity, names, weights, fade, cadence)
	if not looping(entity, names[1]) then
		return
	end
	local clips = {}
	for i, name in ipairs(names) do
		clips[i] = clipFor(entity, name)
	end
	local model = entity.animatedModel
	model:setFootIK(true, FLOOR)
	current[entity] = "blend"
	model:blend(clips, weights, fade or 0.25, cadence)
	model:setSpeedMultiplier(1)
	model:play()
end

-- Plays a clip once and holds its last frame
function Anim.once(entity, name, fade, speed)
	local clip = resolve(entity, name)
	local found = strike(entity, name)
	if found then
		speed = (speed or 1) * found[2] / CALLERS_CONTACT
	end
	striking[entity] = found ~= nil or name == "attack" or nil
	current[entity] = "once:" .. clip
	acted[entity] = entity.animatedModel:getAnimationDuration(clip) / (speed or 1)
	entity.animatedModel:setOrientationWarp(0)
	entity.animatedModel:setFootIK(not (NO_FOOT_IK[name] or NO_FOOT_IK[clip]), FLOOR)
	entity.animatedModel:playOnce(clip, fade or 0.15)
	entity.animatedModel:setSpeedMultiplier(speed or 1)
end

-- A blow is played at its own pace, never rushed: between SLOWEST and FASTEST, NATURAL when there is time
local NATURAL, FASTEST, SLOWEST = 1.15, 1.5, 0.9

-- How to have a blow land `lead` seconds from now: the seconds to wait before the clip starts, the speed to play
-- it at, and how far into it to start (a long wind-up is cut short rather than hurried). contact: the share of
-- the clip at which the blow lands, for clips which are no weapon's strike
function Anim.timing(entity, name, lead, contact)
	local found = strike(entity, name)
	local length = entity.animatedModel:getAnimationDuration(resolve(entity, name))
	local reach = (found and found[2] or contact or CALLERS_CONTACT) * length
	lead = math.max(lead, 0.05)
	if reach / NATURAL <= lead then
		return lead - reach / NATURAL, NATURAL, 0
	end
	local speed = math.max(SLOWEST, math.min(FASTEST, reach / lead))
	return math.max(0, lead - reach / speed), speed, math.max(0, reach - speed * lead)
end

-- Plays a blow once from `start` seconds into its clip, at exactly `speed` (both from Anim.timing)
function Anim.strike(entity, name, fade, speed, start)
	local found = strike(entity, name)
	-- Anim.once rescales a weapon's strike to the callers' contact: undone here
	Anim.once(entity, name, fade, found and speed * CALLERS_CONTACT / found[2] or speed)
	local model = entity.animatedModel
	-- an older build cannot seek: the blow is then late by what was to be cut
	if start > 0 and model.setCurrentTime then
		model:setCurrentTime(start)
		acted[entity] = (model:getAnimationDuration(resolve(entity, name)) - start) / speed
	end
end

-- How long the one-off clip started since the last call lasts, or nil
function Anim.acted(entity)
	local length = acted[entity]
	acted[entity] = nil
	return length
end

return Anim
