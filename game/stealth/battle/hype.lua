-- The hype meter's rule: eight levels, each taking more perfect parries (a blow smashed counts as one) than the one before to leave
-- (data.lua's hype.steps). The top, ETHEREAL, is only reached by a flawless run. A miss at the top drops one
-- level; lower down the level's bar drains, and only a miss past empty takes a level. The level is what
-- multiplies the player's damage. It lasts one fight. Pure Lua.
-- The functions taking a `battle` use its hype (the meter), run (the flawless run), data.hype and
-- D.meter (rally_data.lua's).
local Hype = {}

Hype.LEVELS = { "WARMING UP", "VIBING", "GROOVING", "LOCKED IN", "SOARING", "BLAZING", "HELL YEA!", "ETHEREAL" }

-- The meter as a fight begins; progress counts the perfects towards the next level
function Hype.new()
	return { level = 1, progress = 0 }
end

-- What a level's damage is multiplied by; the top one's is meter.damage times the level below it
function Hype.worth(battle, level)
	local list = battle.data.hype.multipliers
	if level >= #list then
		return list[#list - 1] * battle.D.meter.damage
	end
	return list[level]
end

-- Where the meter stands, as the events tell it. progress: towards the next level, in data.lua's steps (a part
-- of one after a miss). top: ETHEREAL; punch: how hard a blow lands, 0 to 1
function Hype.meter(battle)
	local meter, hype = battle.hype, battle.data.hype
	local top = meter.level >= #hype.multipliers
	return { level = meter.level, progress = math.max(0, meter.progress), need = hype.steps[meter.level],
		multiplier = Hype.worth(battle, meter.level), top = top,
		punch = top and 1 or battle.D.meter.punch * (meter.level - 1) / (#hype.multipliers - 2) }
end

-- The level to cheer now (sfx.lua), or nil: each level once a fight, so one won back after a fall is not cheered
-- again. Every fight starts at the first, which is cheered at the first blow counted. heard: the highest level
-- cheered so far in the fight, 0 for none
function Hype.cheer(meter, heard)
	if meter.level > heard and (meter.level > 1 or meter.progress > 0) then
		return meter.level
	end
end

-- A perfect parry or a smashed blow, counted into the meter
function Hype.climb(battle)
	local meter, steps = battle.hype, battle.data.hype.steps
	local top = #battle.data.hype.multipliers
	-- what a miss took past empty is forgiven
	meter.progress = math.max(0, meter.progress)
	battle.run = battle.run + 1
	if battle.run >= battle.D.meter.flawless then
		meter.level, meter.progress = top, 0
	elseif meter.level < top then
		meter.progress = meter.progress + 1
		if meter.progress >= steps[meter.level] then
			if meter.level < top - 1 then
				meter.level, meter.progress = meter.level + 1, 0
			else
				meter.progress = steps[meter.level]
			end
		end
	end
end

-- A miss: the flawless run begins again whatever it takes
function Hype.slip(battle)
	local M, meter, steps = battle.D.meter, battle.hype, battle.data.hype.steps
	local top = #battle.data.hype.multipliers
	battle.run = 0
	if meter.level >= top then
		meter.level = top - 1
		meter.progress = M.refill * steps[meter.level]
		return
	end
	meter.progress = meter.progress - M.drain * steps[meter.level]
	if meter.level == 1 then
		meter.progress = math.max(0, meter.progress)
	elseif meter.progress < -M.grace * steps[meter.level] - 1e-9 then
		meter.level = meter.level - 1
		meter.progress = M.refill * steps[meter.level]
	end
end

return Hype
