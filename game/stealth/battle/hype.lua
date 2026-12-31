-- The hype meter's rule: eight levels, each taking more perfect timings than the one before to leave
-- (data.lua's hype.steps). A good holds what is there, a miss drops to the bottom and clears it. It lasts
-- one fight, and the level is what multiplies the player's damage (rules.lua). Pure Lua.
local Hype = {}

Hype.LEVELS = { "BOOOOOOOO", "BOOOOOORING", "YAWNING", "HUH", "WOAH", "WOW", "HELL YEA", "METRONOME" }

-- The meter as a fight begins; progress counts the perfects towards the next level
function Hype.new()
	return { level = 1, progress = 0 }
end

-- Counts a note graded `grade` ("perfect", "good" or "miss") into the meter
function Hype.grade(meter, grade, steps)
	if grade == "miss" then
		meter.level, meter.progress = 1, 0
	elseif grade == "perfect" and meter.level < #Hype.LEVELS then
		meter.progress = meter.progress + 1
		if meter.progress >= steps[meter.level] then
			meter.level, meter.progress = meter.level + 1, 0
		end
	end
end

return Hype
