-- The drums of the music as the picture feels them, and the hype level they grow with. rhythm_view.lua feeds
-- it from the beat clock (anything else which hears a hit may call :hit too); the lane, the screen's edges,
-- the fight's light and the fighters read it.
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

return Pulse
