-- Which weapon is in whose hand. Entities come from tools/character_entities.py, each with actor.lua,
-- so they are found in RaidActors. See CHARACTERS.md.
Gear = Gear or { tier = 1 }

local function shown(name, on)
	local actor = RaidActors and RaidActors[name]
	if actor then
		actor.attachment:setShown(on)
	end
end

-- The player's dagger: 1 iron shiv, 2 crimson fang, 3 umbral blade.
function Gear.setTier(tier)
	Gear.tier = math.max(1, math.min(3, math.floor(tier)))
	for i = 1, 3 do
		shown("PlayerDagger" .. i, i == Gear.tier)
	end
	return Gear.tier
end

return Gear
