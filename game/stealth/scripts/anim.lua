-- Plays characters' clips with cross-fades. Clips come from the model ("idle", "walk", "run",
-- "jump") or from the extra files build_level.py found (listed in clips.lua).
local Extras = dofile("game/stealth/scripts/clips.lua")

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

-- The player runs with a sprint clip. raid.lua asks for "run" at ground speed / Config.stride.run, so the
-- speed is converted to the one which keeps the sprint's feet planted.
local SPRINT = "sprint"
local SPRINT_GROUND_SPEED = 6.0 -- metres per second which the clip covers at speed 1, on the player
local RUN_STRIDE = 3.2 -- Config.stride.run

-- Gaits swap at the same point of their step
local GAIT = {
	["Armature|walk"] = true, ["Armature|run"] = true, sneak = true, sprint = true,
	crouchWalk = true, crouchWalkBack = true, crouchWalkLeft = true, crouchWalkRight = true,
	combatForward = true, combatBack = true, combatLeft = true, combatRight = true,
}

-- Clips during which the feet leave the floor or the body lies on it, so nothing is planted
local NO_FOOT_IK = { fall = true, sleep = true, dodge = true, leapSlash = true, spartaKick = true, spinSlash = true, jump = true }
local FLOOR = 0 -- every level is flat

-- Seconds of cross-fade by what is left and what comes next, over the caller's own
local function kind(clip)
	if not clip then
		return nil
	end
	if clip:sub(1, 5) == "once:" then
		return "once"
	end
	clip = clip:gsub("^Armature|", "")
	if clip == "walk" or clip == "sneak" or clip:find("^crouchWalk") or clip:find("^combat") then
		return "walk"
	elseif clip == "run" or clip == "sprint" then
		return "run"
	elseif clip == "sleep" then
		return nil
	end
	return "idle"
end
local BLEND = {
	idle = { idle = 0.35, walk = 0.22, run = 0.16 }, -- look around, start
	walk = { idle = 0.3, walk = 0.25, run = 0.22 }, -- stop, change step, break into a run
	run = { idle = 0.34, walk = 0.3 }, -- stop, slow down
	once = { idle = 0.28, walk = 0.18, run = 0.14 }, -- return from an attack or a hit
}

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

function Anim.duration(entity, name)
	return entity.animatedModel:getAnimationDuration(resolve(entity, name))
end

-- Loops a clip, fading from whatever is on screen. Safe to call every frame.
function Anim.loop(entity, name, fade, speed)
	-- the run up to a melee blow is a slide: it mustn't cut off the swing which has just started
	if name == "run" and striking[entity] then
		striking[entity] = nil
		return
	end
	striking[entity] = nil
	local clip = resolve(entity, name)
	if name == "run" and Extras[SPRINT] and entity:getName() == "PlayerModel" then
		clip = SPRINT
		speed = (speed or 1) * RUN_STRIDE / SPRINT_GROUND_SPEED
	end
	local model = entity.animatedModel
	local before = current[entity]
	model:setFootIK(not NO_FOOT_IK[name], FLOOR)
	if before ~= clip then
		current[entity] = clip
		local from, to = kind(before), kind(clip)
		fade = from and to and BLEND[from] and BLEND[from][to] or fade
		if GAIT[clip] and GAIT[before] then
			model:transitionSynced(clip, fade or 0.25)
		else
			model:transition(clip, fade or 0.25)
		end
		model:play()
	end
	model:setSpeedMultiplier(speed or 1)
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
	entity.animatedModel:setFootIK(not (NO_FOOT_IK[name] or NO_FOOT_IK[clip]), FLOOR)
	entity.animatedModel:playOnce(clip, fade or 0.15)
	entity.animatedModel:setSpeedMultiplier(speed or 1)
end

return Anim
