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
		self.document:GetElementById(id).inner_rml = value
	end
end

function Hud:style(id, property, value)
	local key = id .. "." .. property
	if self.cache[key] ~= value then
		self.cache[key] = value
		self.document:GetElementById(id).style[property] = value
	end
end

function Hud:show(id, visible)
	self:style(id, "display", visible and "block" or "none")
end

function Hud:bar(id, fraction)
	self:style(id, "width", math.floor(fraction * 100 + 0.5) .. "%")
end

return Hud
