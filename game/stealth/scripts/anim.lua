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

local current = setmetatable({}, { __mode = "k" })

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

local function resolve(name)
	name = pick(name)
	return EMBEDDED[name] and ("Armature|" .. name) or name
end

function Anim.duration(entity, name)
	return entity.animatedModel:getAnimationDuration(resolve(name))
end

-- Loops a clip, fading from whatever is on screen. Safe to call every frame.
function Anim.loop(entity, name, fade, speed)
	local clip = resolve(name)
	local model = entity.animatedModel
	if current[entity] ~= clip then
		current[entity] = clip
		model:transition(clip, fade or 0.25)
		model:play()
	end
	model:setSpeedMultiplier(speed or 1)
end

-- Plays a clip once and holds its last frame
function Anim.once(entity, name, fade, speed)
	local clip = resolve(name)
	current[entity] = "once:" .. clip
	entity.animatedModel:playOnce(clip, fade or 0.15)
	entity.animatedModel:setSpeedMultiplier(speed or 1)
end

return Anim
