-- Puts the entity in the RaidActors table, under its scene's name, for raid.lua to drive
local RaidActor = class("RaidActor")

function RaidActor:initialize(entity)
	self.exports = {}
end

function RaidActor:begin(entity)
	RaidActors = RaidActors or {}
	self.name = entity:getName()
	RaidActors[self.name] = entity
end

function RaidActor:destroy(entity)
	if RaidActors and self.name then
		RaidActors[self.name] = nil
	end
end

return RaidActor
