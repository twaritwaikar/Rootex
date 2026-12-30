-- The cut between exploring and a fight's hub: two slabs snap shut over the picture, the two are moved
-- behind them, and they part again. Drawn by #shutA and #shutB in ui/hud.rml.
--
--   local shutter = Shutter.create(hud)
--   shutter:close(fn)    shuts, calls fn() while nothing can be seen, then opens
--   shutter:open()       starts shut and opens, to cover a cut already made
--   shutter:update(dt)   every frame
local CLOSE, HOLD, OPEN = 0.14, 0.08, 0.2 -- seconds

local Shutter = {}
Shutter.__index = Shutter

function Shutter.create(hud)
	return setmetatable({ hud = hud }, Shutter)
end

function Shutter:close(fn)
	self.t, self.fn = 0, fn
end

function Shutter:open()
	self.t, self.fn = CLOSE, nil
	self:draw(1)
end

-- amount: 0 out of the picture, 1 shut
function Shutter:draw(amount)
	for _, id in ipairs({ "shutA", "shutB" }) do
		self.hud:show(id, amount > 0)
		self.hud:style(id, "height", string.format("%.1f%%", 52 * amount))
	end
end

function Shutter:update(dt)
	if not self.t then
		return
	end
	self.t = self.t + dt
	if self.fn and self.t >= CLOSE then
		local fn = self.fn
		self.fn, self.t = nil, CLOSE
		self:draw(1)
		fn()
		return
	end
	if self.t < CLOSE then
		local k = self.t / CLOSE
		self:draw(k * k)
	else
		local k = math.min(1, math.max(0, self.t - CLOSE - HOLD) / OPEN)
		self:draw(1 - k * k)
		if k >= 1 then
			self.t = nil
		end
	end
end

return Shutter
