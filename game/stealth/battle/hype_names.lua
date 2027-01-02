-- How the hype meter's name moves: hard and straight, with no bounce or wobble. It cuts in letter by letter when
-- the level is reached, and from HIT_FROM up its backing copy is knocked out now and then. No engine calls.
local Names = {}

local IN, STAGGER = 0.1, 0.022 -- seconds for a letter to arrive, and between letters
local HIT_FROM = 5
local HIT = 0.08 -- seconds a knock lasts

-- letter i, t seconds after the level was reached: how far right of its place (pixels of the badge's design),
-- its stretch, and whether it is there yet
function Names.pose(t, i)
	local since = t - (i - 1) * STAGGER
	if since < 0 then
		return { x = 0, s = 1, shown = false }
	end
	local left = 1 - math.min(1, since / IN)
	left = left * left * left
	return { x = 90 * left, s = 1 + 0.6 * left, shown = true }
end

-- how many times its usual offset the backing copy stands at: 1, but for the knocks
function Names.knock(level, t)
	if level < HIT_FROM or t < 0.5 then
		return 1
	end
	-- the higher, the more often
	local period = ({ 1.6, 1.2, 0.9, 0.6 })[level - HIT_FROM + 1] or 0.6
	return t % period < HIT and 2.4 or 1
end

return Names
