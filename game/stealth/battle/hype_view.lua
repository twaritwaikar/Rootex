-- The hype meter on screen (battle/hype.lua has its rule): the level's name and multiplier in the bottom
-- right corner (ui/hype.rml), and what the level does to the combat UI. Every level bobs the HUD a little
-- harder on the beat and sharpens its colours; the top one turns it purple and white, all but the health
-- bars and action points. The colours are those of ui/hype_theme.lua, written by ui/build.py. view.lua
-- calls this; the strings and their notes never move.
local Hype = dofile("game/stealth/battle/hype.lua")
local THEME = dofile("game/stealth/ui/hype_theme.lua")
local P = dofile("game/stealth/ui/palette.lua")

local View = {}
View.__index = View

local COLOURED = { color = true, ["background-color"] = true, ["image-color"] = true }
-- the health bar and the red of being hurt keep their colours (action points have their own, which no theme holds)
local KEPT = { phpbar = true, hurtvig = true }
-- what white words or letters lie on: purple at the top level, where their own colour would be white too
local BEHIND = { turnbg = true, sband2 = true }
-- the name's colour at each level
local NAMES = { P.dim, P.dim, P.text, P.sand, P.sand, P.amber, P.amber, P.text }
local POP = 0.4 -- seconds of the change of a level

local function themed(level, colour)
	local map = THEME[level]
	if not map then
		return colour
	end
	local to = map[colour:sub(1, 7)]
	return to and to .. colour:sub(8) or colour
end

-- ui: battle/ui.lua's (the module itself, not its guard), rhythm: battle/rhythm_ui.lua's
function View.create(ui, rhythm)
	local context = rmlui.contexts["default"]
	local document = context.documents["hype"] or context:LoadDocument("game/stealth/ui/hype.rml")
	local self = setmetatable({ ui = ui, rhythm = rhythm, document = document, level = 1, age = POP, fell = false,
		cache = {} }, View)
	local function tint(id, property, value)
		if self.level == #Hype.LEVELS and property == "image-color" and (BEHIND[id] or id:match("^rf%d")) then
			return themed(self.level, P.steel)
		end
		if COLOURED[property] and not KEPT[id] then
			return themed(self.level, value)
		end
		return value
	end
	ui.tint, rhythm.tint = tint, tint
	self:set(1)
	self.age = POP
	return self
end

-- Puts every document of the fight in the level's colours
function View:dress(level, on)
	local context = rmlui.contexts["default"]
	for _, document in ipairs({ self.ui.document, self.rhythm.document, self.document, context.documents["raid-hud"] }) do
		for i = 2, #Hype.LEVELS do
			document:SetClass("hype" .. i, on and i == level)
		end
	end
end

function View:set(level)
	self.fell, self.age = level < self.level, 0
	self.level = level
	self:dress(level, true)
end

function View:event(e)
	if e.type == "note" then
		local level = Hype.grade(self.level, e.grade)
		if level ~= self.level then
			self:set(level)
		end
	end
end

function View:style(id, property, value)
	local key = id .. "." .. property
	if self.cache[key] ~= value then
		self.cache[key] = value
		self.document:GetElementById(id).style[property] = value
	end
end

-- dt is real seconds; hidden: the fight is over
function View:update(dt, hidden)
	if hidden then
		if not self.hidden then
			self.hidden = true
			if self.level > 1 then
				self:set(1)
			end
			self.ui.bobs, self.ui.lift = nil, nil
			self.document:Hide()
		end
		return
	end
	self.hidden = false
	if not self.front then
		self.front = true
		self.document:Show()
		self.document:PullToFront()
	end
	local level = self.level
	local heat = (level - 1) / (#Hype.LEVELS - 1)
	self.age = self.age + dt
	local pulse = self.ui.pulse or 0 -- 1 on the beat, falling to 0
	-- the panels and the chosen command jump on the beat, harder with every level
	local lift = 12 * heat * pulse
	self.ui.bobs, self.ui.lift = { player = lift, enemies = lift * 0.7 }, 1 + 1.5 * heat

	local size = rmlui.contexts["default"].dimensions
	local s = math.max(0.45, math.min(math.min(size.x / 1600, size.y / 900) * 1.06, 2.6))
	-- a punch on a change: large and crooked into place, a drop shakes and sags
	local u = math.min(1, self.age / POP)
	local punch = (1 - u) ^ 3
	local x, y, turn, scale = 0, -lift * 1.3, -4 - 3 * heat * pulse, 1 + 0.07 * heat * pulse
	if self.fell then
		x = math.sin(self.age * 70) * 16 * punch
		y = y + 30 * punch
		turn = turn + 10 * punch
		scale = scale * (1 - 0.2 * punch)
	else
		turn = turn - 9 * punch
		scale = scale * (1 + (0.35 + 0.35 * heat) * punch)
	end
	-- the box's right bottom corner stays by the screen's
	self:style("badge", "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) scale(%.4f) rotate(%.2fdeg)",
		size.x - 470 + (x - 24) * s, size.y - 190 + (y - 20) * s, s * scale, turn))
	if self.shown ~= level then
		self.shown = level
		self.document:GetElementById("hname").inner_rml = Hype.LEVELS[level]
		self.document:GetElementById("hmult").inner_rml = "x" .. level
	end
	local colour = themed(level, NAMES[level])
	self:style("hname", "color", self.age < 0.09 and "#ffffff" or colour)
	self:style("hmult", "color", self.age < 0.09 and "#ffffff" or colour)
	for i = 1, #Hype.LEVELS do
		self:style("hp" .. i, "image-color", i <= level and colour or themed(level, P.steel))
	end
end

function View:close()
	self:dress(1, false)
	self.ui.tint, self.ui.bobs, self.ui.lift, self.rhythm.tint = nil, nil, nil, nil
	self.document:Hide()
	self.front = false
end

return View
