-- Puts the entity in the RaidActors table, under its scene's name, for raid.lua to drive
local RaidActor = class("RaidActor")

function RaidActor:initialize(entity)
	self.exports = {}
end

function RaidActor:begin(entity)
	RaidActors = RaidActors or {}
	self.name = entity:getName()
	RaidActors[self.name] = entity
	-- "Warden1Weapon_spear" arms "Warden1Model" (anim.lua picks its attacks by this)
	local owner, weapon = self.name:match("^(.-)Weapon_(%w+)$")
	if owner then
		RaidWeapons = RaidWeapons or {}
		RaidWeapons[owner .. "Model"] = weapon
	end
end

-- The player's sprint widens the view and kicks up dust (sprint.lua)
function RaidActor:update(entity, delta)
	if self.name == "PlayerModel" then
		self.sprint = self.sprint or dofile("game/stealth/scripts/sprint.lua")
		self.sprint.update(entity, delta / 1000)
	end
end

function RaidActor:destroy(entity)
	if RaidActors and self.name then
		RaidActors[self.name] = nil
	end
end

return RaidActor
