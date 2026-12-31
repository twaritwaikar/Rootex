-- The hype meter's rule: eight levels, one up for every perfect timing, held by a good one, back to the
-- bottom on a miss. It lasts one fight and is only shown (battle/hype_view.lua): damage is not its business.
-- Pure Lua.
local Hype = {}

Hype.LEVELS = { "BOOOOOOOO", "BOOOOOORING", "YAWNING", "HUH", "WOAH", "WOW", "HELL YEA", "METRONOME" }

-- The level after a note graded `grade` ("perfect", "good" or "miss"). The level is also the multiplier shown
function Hype.grade(level, grade)
	if grade == "perfect" then
		return math.min(level + 1, #Hype.LEVELS)
	elseif grade == "miss" then
		return 1
	end
	return level
end

return Hype
