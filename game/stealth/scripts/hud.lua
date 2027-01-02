-- Thin wrapper over the RmlUi document, which only touches elements that changed
local Hud = {}
Hud.__index = Hud

function Hud.create(entity)
	local document = rmlui.contexts["default"].documents[entity.ui:getDocumentID()]
	return setmetatable({ document = document, cache = {} }, Hud)
end

function Hud:text(id, value)
	if self.cache[id] ~= value then
		self.cache[id] = value
		local element = self.document:GetElementById(id)
		if element then
			element.inner_rml = value
		end
	end
end

function Hud:style(id, property, value)
	local key = id .. "." .. property
	if self.cache[key] ~= value then
		self.cache[key] = value
		local element = self.document:GetElementById(id)
		if element then
			element.style[property] = value
		end
	end
end

function Hud:show(id, visible)
	self:style(id, "display", visible and "block" or "none")
end

-- While the battle HUD is up, keeps this document's hint line (the fight's controls) above it
function Hud:overlay(on)
	self.battle = on
	if on then
		self:style("hint", "top", "8px")
		self:style("hint", "bottom", "auto")
		self:style("hint", "text-align", "center")
		self:style("hint", "color", "#e8e4da")
		self:style("hint", "display", "block")
		self.document:Show()
		self.document:PullToFront()
	else
		self:style("hint", "top", "auto")
		self:style("hint", "bottom", "28px")
		self:style("hint", "text-align", "left")
		self:style("hint", "color", "#7d86b8")
		self:style("hint", "display", "block")
	end
end

function Hud:bar(id, fraction)
	self:style(id, "width", math.floor(fraction * 100 + 0.5) .. "%")
end

return Hud
