-- The motion of everything which pops or bobs: one swing, slow back and fast home, with no bounce. It never
-- goes past either end and never shakes. No engine calls; tested by ui/test_ease.lua.
--
--   local Ease = dofile("game/stealth/ui/ease.lua")
--   local v = Ease.bang(age / seconds, wind)
--
-- From 0 (the far end of the swing) to 1 (where it belongs). It shows up `wind` of the way there (a
-- quarter unless given; less for what comes from off the screen), draws slowly back to 0, then starts
-- slowly, speeds up and slams into 1, stopping dead as age reaches `seconds`.
local Ease = {}

Ease.BACK = 0.55 -- the share of a pop spent drawing back
Ease.BEAT_BACK = 0.65 -- the share of a beat spent swinging back
Ease.LOW = -0.3 -- the far end of a beat's swing
local SHARP = 3.5 -- how much of a slam is spent getting going

local function clamp(u)
	return math.max(0, math.min(1, u))
end

-- slow at both ends
local function smooth(u)
	u = clamp(u)
	return u * u * u * (u * (u * 6 - 15) + 10)
end

-- A run into a hit: slow to start, at full speed as it arrives, and there it stops
function Ease.hit(u)
	return clamp(u) ^ SHARP
end

function Ease.bang(u, wind)
	wind = wind or 0.25
	if u >= 1 then
		return 1
	elseif u > Ease.BACK then
		return Ease.hit((u - Ease.BACK) / (1 - Ease.BACK))
	end
	return wind * (1 - smooth(u / Ease.BACK))
end

-- The same swing over one beat, for what bobs on it: into 0 .. 1, the share of a beat gone. From `from`,
-- hit on this beat, it goes slowly back to the other end, then fast into `to` on the next beat.
function Ease.beat(into, from, to)
	from, to = from or 1, to or 1
	if into < Ease.BEAT_BACK then
		return from + (Ease.LOW - from) * smooth(into / Ease.BEAT_BACK)
	end
	return Ease.LOW + (to - Ease.LOW) * Ease.hit((into - Ease.BEAT_BACK) / (1 - Ease.BEAT_BACK))
end

return Ease
