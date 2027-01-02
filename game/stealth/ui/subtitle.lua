-- What an enemy says in a fight, on a slab at the bottom of the screen (#bark of ui/build.py): it cuts in
-- from the left and then holds still. scripts/barks.lua says what and when.
--
--   local strip = Subtitle.create(hud)
--   strip:show(name, line)   strip:update(dt)   strip:hide()
local Subtitle = {}
Subtitle.__index = Subtitle

local TEXT = 0.038 -- font size as a share of the height of a 16:9 picture
local CUT = 0.1 -- seconds to arrive

local function escape(s)
	return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

function Subtitle.create(hud)
	return setmetatable({ hud = hud }, Subtitle)
end

function Subtitle:element(id)
	return self.hud.document:GetElementById(id)
end

function Subtitle:show(name, line)
	local screen = rmlui.contexts["default"].dimensions
	local box = self:element("bark")
	box.style["font-size"] = math.floor(math.min(screen.y, screen.x * 9 / 16) * TEXT + 0.5) .. "px"
	self:element("barkwho").inner_rml = escape(name:upper())
	self:element("barkline").inner_rml = escape(line)
	box.style.display = "block"
	self.age = 0
	self:update(0)
end

function Subtitle:update(dt)
	if not self.age or self.age > CUT then
		return
	end
	self.age = self.age + dt
	-- straight in and dead stop
	local left = 1 - math.min(1, self.age / CUT)
	self:element("bark").style.transform = string.format("translateX(%.1fpx)", -120 * left * left * left)
end

function Subtitle:hide()
	self.age = nil
	self:element("bark").style.display = "none"
end

return Subtitle
