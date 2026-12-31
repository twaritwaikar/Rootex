-- The hype meter on screen (rules.lua keeps it): the level's name, its damage multiplier and a bar filling
-- towards the next in the bottom right corner (ui/hype.rml), and what the level does to the combat UI.
-- The name catches fire as the bar fills, from the bottom of its letters up, and past half way flames lick
-- out above it; a new level goes up in a burst and a miss puts it out (the engine draws it:
-- rootex/core/renderer/shaders/ui_fire_pixel_shader.hlsl).
-- Every level bobs the frames behind the panels a little harder on the beat and sharpens the colours; the
-- top one turns the UI purple and white, all but the health bars and action points. No text or number
-- moves, and neither do the notes. The colours are those of ui/hype_theme.lua, written by ui/build.py.
-- view.lua calls this.
local Hype = dofile("game/stealth/battle/hype.lua")
local Data = dofile("game/stealth/battle/data.lua")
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
local BURST = 0.5 -- seconds of the burst of fire on a new level
local BAR = 216 -- pixels of the progress bar (ui/build.py)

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
	local self = setmetatable({ ui = ui, rhythm = rhythm, document = document, level = 1, progress = 0, age = POP,
		fell = false, fire = 0, cache = {} }, View)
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
	self.fire = 0
	self.level = level
	self:dress(level, true)
end

function View:event(e)
	if e.hype then
		self.progress = e.hype.progress
		if e.hype.level ~= self.level then
			self:set(e.hype.level)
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
			self.progress = 0
			self:rest()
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
	local pulse = self.ui.pulse or 0 -- swings about 1 on the beat and below 0 between (rhythm_view.lua)
	-- the frames behind the panels and the chosen command's banner jump on the beat, harder with every level;
	-- the words on them stay where they are
	local lift = 12 * heat * pulse
	self.ui.bob, self.ui.lift = lift, 1 + 1.5 * heat

	local size = rmlui.contexts["default"].dimensions
	local s = math.max(0.45, math.min(math.min(size.x / 1600, size.y / 900) * 1.06, 2.6))
	-- the box's right bottom corner stays by the screen's
	self:style("badge", "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) scale(%.4f) rotate(-4deg)",
		size.x - 470 - 24 * s, size.y - 190 - 30 * s, s))
	-- a punch on a change, of the badge's frame and pips: large and crooked into place, a drop shakes and sags
	local u = math.min(1, self.age / POP)
	local punch = (1 - u) ^ 3
	local x, y, turn, scale = 0, -lift * 1.3, -3 * heat * pulse, 1 + 0.07 * heat * pulse
	if self.fell then
		x = math.sin(self.age * 70) * 16 * punch
		y = y + 30 * punch
		turn = turn + 10 * punch
		scale = scale * (1 - 0.2 * punch)
	else
		turn = turn - 9 * punch
		scale = scale * (1 + (0.35 + 0.35 * heat) * punch)
	end
	self:style("hback", "transform",
		string.format("translateX(%.1fpx) translateY(%.1fpx) scale(%.4f) rotate(%.2fdeg)", x, y, scale, turn))
	self:style("hpips", "transform", string.format("translateY(%.1fpx) scale(%.4f)", y * 0.3, scale))
	if self.shown ~= level then
		self.shown = level
		self.document:GetElementById("hname").inner_rml = Hype.LEVELS[level]
		self.document:GetElementById("hmult").inner_rml = string.format("x%g", Data.hype.multipliers[level])
	end
	local colour = themed(level, NAMES[level])
	self:style("hmult", "color", self.age < 0.09 and "#ffffff" or colour)
	-- the way to the next level; the top one burns full
	local full = level == #Hype.LEVELS and 1 or self.progress / Data.hype.steps[level]
	self:burn(dt, full, level == #Hype.LEVELS and 255 or 0)
	for i = 1, #Hype.LEVELS do
		self:style("hp" .. i, "image-color", i <= level and colour or themed(level, P.steel))
	end
	self:style("hfill", "width", math.floor(BAR * full + 0.5) .. "px")
	self:style("hfill", "background-color", colour)
end

-- The fire on the name and above it. The shader reads the colour: red how much, green purple, blue the burst;
-- alpha 254 marks text which burns
function View:burn(dt, full, purple)
	-- it climbs to a new mark, and goes out fast
	self.fire = self.fire + (full - self.fire) * math.min(1, dt * (full > self.fire and 7 or 14))
	local burst = self.fell and 0 or math.max(0, 1 - self.age / BURST)
	local function byte(x)
		return math.floor(math.max(0, math.min(1, x)) * 255 + 0.5)
	end
	self:style("hname", "color",
		string.format("rgba(%d,%d,%d,254)", byte(self.fire), purple, byte(burst * burst)))
	local out = math.max(0, math.min(1, (self.fire - 0.4) / 0.6))
	self:style("hflame", "image-color",
		string.format("rgba(%d,%d,%d,255)", byte(out * out * (3 - 2 * out) * 0.85 + burst), purple, byte(burst)))
end

-- The frames go back to where they were built
function View:rest()
	self.ui.bob, self.ui.lift = nil, nil
	for _, id in ipairs({ "pback", "e1back", "e2back", "e3back" }) do
		self.ui:style(id, "transform", "none")
	end
end

function View:close()
	self:dress(1, false)
	self:rest()
	self.ui.tint, self.rhythm.tint = nil, nil
	self.document:Hide()
	self.front = false
end

return View
