-- The music as the picture feels it: the drums and the hype level they grow with, which the fight's light and
-- the fighters read (rally_view.lua calls :hit), and the fighters' own motion with the beat (Pulse.bob, .sway).
--
--   pulse:hit(band, strength)  band: 1 kick, 2 snare, anything else a plain hit
--   pulse:update(dt)           real seconds
--   pulse.kick, pulse.snare    1 on the hit, gone in about a quarter of a second
--   pulse.heat                 0 to 1, the hype level (pulse:level(n, of))
local Pulse = {}
Pulse.__index = Pulse

local FALL = { kick = 9, snare = 12 } -- a second

function Pulse.create()
	return setmetatable({ kick = 0, snare = 0, heat = 0 }, Pulse)
end

function Pulse:hit(band, strength)
	local drum = band == 2 and "snare" or "kick"
	-- a hit the map names no drum for is felt less
	self[drum] = math.max(self[drum], strength or ((band == 1 or band == 2) and 1 or 0.6))
end

function Pulse:level(level, of)
	self.heat = (level - 1) / math.max(1, of - 1)
end

function Pulse:update(dt)
	dt = math.min(dt, 0.05)
	for drum, fall in pairs(FALL) do
		local value = self[drum] * math.exp(-fall * dt)
		self[drum] = value > 0.02 and value or 0
	end
end

local Ease = dofile("game/stealth/ui/ease.lua")
-- clips which travel keep their own pace
local GAITS = { "walk", "run", "sprint", "sneak" }

local function clamp(x, a, b)
	return math.max(a, math.min(b, x))
end

-- The bob of a beat, over the time t counted in beats: it hits on the beat (harder on the first of four), swings
-- slowly back to the other end and speeds into the next one (Ease.beat, ui/ease.lua)
function Pulse.bob(t)
	local first = math.floor(t)
	local function strength(n)
		return n % 4 == 0 and 1 or 0.7
	end
	return Ease.beat(t - first, strength(first), strength(first + 1))
end

-- The two fighters move with the music: idle clips in step with the beat, a nod, and give with every drum,
-- more as the hype climbs. beat: beats of the track; period: seconds of one; real: seconds since last frame
function Pulse.sway(view, bob, pulse, beat, period, real, frozen)
	for _, f in ipairs({ view.hero, view.foe }) do
		local idle = false
		local model = f.model.animatedModel
		local playing = RaidAnimState and RaidAnimState.current[f.model]
		if not f.down and playing and playing ~= "blend" and playing:sub(1, 5) ~= "once:" then
			local name = model:getCurrentAnimation()
			local gait = false
			for _, word in ipairs(GAITS) do
				gait = gait or name:lower():find(word) ~= nil
			end
			local duration = model:getAnimationDuration(name)
			if not gait and duration > 0 then
				-- a whole, even number of beats to a cycle, and in step with the bar
				local beats = 2 * math.max(1, math.floor(duration / period / 2 + 0.5))
				local rate = duration / (beats * period)
				local want = (beat % beats) / beats * duration
				local off = (want - model:getCurrentTime() + duration / 2) % duration - duration / 2
				if not frozen then
					model:setSpeedMultiplier(rate + clamp(off * 3, -0.4 * rate, 0.4 * rate))
				end
				idle = true
			end
		end
		-- a nod on the beat, as the clips have no accent of their own; eased in and out between clips
		f.beatWeight = (f.beatWeight or 0)
			+ ((idle and 1 or 0) - (f.beatWeight or 0)) * (1 - math.exp(-real * 8))
		-- and give with every drum, more as the hype climbs
		f.beat = f.beatWeight * (-0.028 * bob - (0.02 + 0.035 * pulse.heat) * pulse.kick
			+ (0.012 + 0.02 * pulse.heat) * pulse.snare)
		f.dip = f.beatWeight * (0.012 + 0.03 * pulse.heat) * pulse.kick
	end
end

return Pulse
