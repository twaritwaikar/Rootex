-- The hype meter on screen (hype.lua keeps it): the level's name, bare, in the top right corner
-- (ui/hype.rml), and what the level does to the combat UI. A collage of iron and torn paper (ui/img/frame.png,
-- corner.png) lies round the screen, under the rest of the UI, and closes in a step with every level. It eases
-- there, falls back on a miss and leaves with the fight. At the top level it draws back out and the fight's own
-- soft vignette turns purple in its place (ui/build.py's TOP_FRAME keeps the frame instead).
-- The name tells how far along the meter is by itself: every level is bigger, leans further and stands on a
-- hotter accent, and it moves hard and straight (hype_names.lua).
-- Every level sharpens the colours; the top one turns the UI purple and white, all but the health bars.
-- The colours are those of ui/hype_theme.lua, written by ui/build.py. view.lua calls this.
local Hype = dofile("game/stealth/battle/hype.lua")
local Data = dofile("game/stealth/battle/data.lua")
local RallyData = dofile("game/stealth/battle/rally_data.lua")
local Rally = dofile("game/stealth/battle/rally_rules.lua")
local Names = dofile("game/stealth/battle/hype_names.lua")
local THEME = dofile("game/stealth/ui/hype_theme.lua")
local P = dofile("game/stealth/ui/palette.lua")

local View = {}
View.__index = View

local COLOURED = { color = true, ["background-color"] = true, ["image-color"] = true }
-- the health bars (ids hb...) and the red of being hurt keep their colours
local KEPT = { hurtvig = true }
-- what white words or letters lie on: purple at the top level, where their own colour would be white too
local BEHIND = { turnbg = true, sband2 = true }
-- the name at each level: its size, colour, the accent behind it and under it, and its lean in degrees
local LOOKS = {
	{ 0.8, P.dim, P.raise, 6 }, { 0.86, P.dim, P.steel, 8 }, { 0.94, P.text, P.steel, 10 }, { 1.0, P.text, P.sand, 12 },
	{ 1.08, P.text, P.amber, 14 }, { 1.18, P.amber, P.shade, 16 }, { 1.28, P.text, P.rose, 18 },
	{ 1.4, P.text, P.steel, 18 },
}
local GAP = 16 -- pixels of a space in the name
-- how far the frame reaches into the screen at each level, as a share of its height (of a 16:9 height in a
-- window narrower than that, so that the middle stays clear)
local REACH = { 0.026, 0.042, 0.055, 0.067, 0.080, 0.093, 0.107, 0.124 }
local STRIP = 0.135 -- the height of the strip on the same scale; what does not reach in lies off screen
local ASPECT = 2048 / 320 -- of ui/img/frame.png
local TILES = 8 -- per edge (ui/build.py)

local function themed(level, colour)
	local map = THEME[level]
	if not map then
		return colour
	end
	local to = map[colour:sub(1, 7)]
	return to and to .. colour:sub(8) or colour
end

-- ui: battle/ui.lua's (the module itself, not its guard), skin: rally_view.lua's, the lanes' document and tint
function View.create(ui, skin)
	local context = rmlui.contexts["default"]
	local document = context.documents["hype"] or context:LoadDocument("game/stealth/ui/hype.rml")
	local self = setmetatable({ ui = ui, skin = skin, document = document, level = 1, progress = 0, age = 1,
		reach = 0, soft = 0, cache = {} }, View)
	local function tint(id, property, value)
		if self.level == #Hype.LEVELS and property == "image-color" and (BEHIND[id] or id:match("^rf%d")) then
			return themed(self.level, P.steel)
		end
		if COLOURED[property] and not KEPT[id] and not id:match("^hb") then
			return themed(self.level, value)
		end
		return value
	end
	ui.tint, skin.tint = tint, tint
	self:set(1)
	self.age = 1
	return self
end

-- Puts every document of the fight in the level's colours
function View:dress(level, on)
	local context = rmlui.contexts["default"]
	for _, document in ipairs({ self.ui.document, self.skin.document, self.document, context.documents["raid-hud"] }) do
		for i = 2, #Hype.LEVELS do
			document:SetClass("hype" .. i, on and i == level)
		end
	end
end

function View:set(level)
	self.age = 0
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

-- One copy of the strip or a corner: its middle goes to x, y and it turns about that
function View:piece(id, x, y, w, h, turn)
	self.ui:style(id, "width", w .. "px")
	self.ui:style(id, "height", h .. "px")
	self.ui:style(id, "transform",
		string.format("translateX(%.1fpx) translateY(%.1fpx) rotate(%ddeg)", x - w / 2, y - h / 2, turn))
end

-- A value on its way to `to`, at `rate` a second; a stalled frame does not make it jump
local function ease(from, to, rate, dt)
	local value = from + (to - from) * (1 - math.exp(-rate * math.min(dt, 0.05)))
	return math.abs(to - value) < 0.0005 and to or value
end

local VIGNETTE = P.shade .. "a0" -- what ui/build.py gives #vig

-- Turns the fight's vignette towards the top level's purple: `to` is 0 as it was, 1 purple. It is the one
-- picture either way, so the purple costs nothing more to draw
function View:vignette(dt, to)
	self.soft = ease(self.soft, to, to > self.soft and 4 or 8, dt)
	local colour = VIGNETTE
	if self.soft > 0 then
		local from = themed(self.level, VIGNETTE)
		local function mix(i, goal)
			local a = tonumber(from:sub(i, i + 1), 16)
			return math.floor(a + (goal - a) * self.soft + 0.5)
		end
		local function goal(i)
			return tonumber(THEME.soft:sub(i, i + 1), 16)
		end
		colour = string.format("#%02x%02x%02x%02x", mix(2, goal(2)), mix(4, goal(4)), mix(6, goal(6)), mix(8, 255))
	end
	self.ui:style("vig", "image-color", colour)
end

-- Moves the frame towards `to` (a share of the height, 0 is gone) and places it
function View:frame(dt, to)
	-- quicker back than in
	self.reach = ease(self.reach, to, to > self.reach and 4 or 8, dt)
	self.ui:display("iron", self.reach > 0)
	if self.reach <= 0 then
		return
	end
	local size = rmlui.contexts["default"].dimensions
	local width, height = size.x, size.y
	local unit = math.min(height, width * 9 / 16)
	local h = math.floor(STRIP * unit + 0.5)
	local w = math.floor(h * ASPECT + 0.5)
	local deep = self.reach * unit
	-- from the screen's edge to the middle of the strip
	local at = deep - h / 2
	for _, edge in ipairs({ "t", "b", "l", "r" }) do
		local side = edge == "l" or edge == "r"
		local length = side and height or width
		local count = math.min(TILES, math.ceil(length / w))
		for i = 1, TILES do
			local id = "iron" .. edge .. i
			self.ui:display(id, i <= count)
			if i <= count then
				local along = (length - count * w) / 2 + (i - 0.5) * w
				-- a pixel wider, so that no seam shows between copies
				if edge == "t" then
					self:piece(id, along, at, w + 1, h, 0)
				elseif edge == "b" then
					self:piece(id, width - along, height - at, w + 1, h, 180)
				elseif edge == "l" then
					self:piece(id, at, height - along, w + 1, h, -90)
				else
					self:piece(id, width - at, along, w + 1, h, 90)
				end
			end
		end
	end
	-- the corners come in half as far as the strips do
	local c = math.floor(h * 1.5 + 0.5)
	local in_ = c / 2 - (h - deep) / 2
	self:piece("ironc1", in_, in_, c, c, 0)
	self:piece("ironc2", width - in_, in_, c, c, 90)
	self:piece("ironc3", width - in_, height - in_, c, c, 180)
	self:piece("ironc4", in_, height - in_, c, c, -90)
end

-- dt is real seconds; hidden: the fight is over
function View:update(dt, hidden)
	local plain = self.level == #Hype.LEVELS and not THEME.topFrame
	self:frame(dt, (hidden or plain) and 0 or REACH[self.level])
	self:vignette(dt, (plain and not hidden) and 1 or 0)
	if hidden then
		if not self.hidden then
			self.hidden = true
			if self.level > 1 then
				self:set(1)
			end
			self.progress = 0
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
	self.age = self.age + dt
	local pulse = self.ui.pulse or 0 -- swings about 1 on the beat and below 0 between (pulse.lua)
	-- the name alone, which moves (View:act) and grows with the level
	local size = rmlui.contexts["default"].dimensions
	local s = math.max(0.45, math.min(math.min(size.x / 1600, size.y / 900) * 1.06, 2.6))
	-- laid over the screen's right top corner
	self:style("badge", "transform", string.format("translateX(%.1fpx) translateY(0px) scale(%.4f)",
		size.x - 446, s * LOOKS[level][1]))
	if self.shown ~= level then
		self:spell(level)
	end
	self:act(level)
end

-- Sets the level's name letter by letter, in front and behind, so that each can be moved on its own
function View:spell(level)
	self.shown = level
	self:effect(level)
	self.letters, self.gaps = 0, 0
	local front, back = {}, {}
	for c in Hype.LEVELS[level]:gmatch(".") do
		if c == " " then
			self.gaps = self.gaps + 1
			front[#front + 1] = '<span class="gap"></span>'
			back[#back + 1] = '<span class="gap"></span>'
		else
			self.letters = self.letters + 1
			local i = self.letters
			front[#front + 1] = string.format('<span id="hl%d">%s</span>', i, c)
			back[#back + 1] = string.format('<span id="hs%d">%s</span>', i, c)
			for _, id in ipairs({ "hl" .. i, "hs" .. i }) do
				self.cache[id .. ".transform"], self.cache[id .. ".visibility"] = nil, nil
			end
		end
	end
	self.document:GetElementById("hname").inner_rml = table.concat(front)
	self.document:GetElementById("hback").inner_rml = table.concat(back)
end

-- 1, 1.6, 2.95
local function times(x)
	return "x" .. (string.format("%.2f", x):gsub("%.?0+$", ""))
end

-- What the level does, by the rules' own sums: to your blows and to the ones you let through
function View:effect(level)
	local rules = { data = Data, D = RallyData, hype = { level = level } }
	self.document:GetElementById("heffect").inner_rml = "DEAL " .. times(Hype.worth(rules, level)) .. "&#160;&#160; TAKE "
		.. times(Rally.taken(rules))
end

-- The name cuts in and then stands, knocked now and then at the high levels
function View:act(level)
	local look = LOOKS[level]
	local lean = string.format("skewX(%ddeg)", -look[4])
	-- the spaces are as wide as span.gap in ui/build.py
	local width = self.gaps * GAP
	for i = 1, self.letters do
		local p = Names.pose(self.age, i)
		local move = string.format("translateX(%.1fpx) %s scale(%.3f)", p.x, lean, p.s)
		for _, id in ipairs({ "hl" .. i, "hs" .. i }) do
			self:style(id, "transform", move)
			self:style(id, "visibility", p.shown and "visible" or "hidden")
		end
		width = width + self.document:GetElementById("hl" .. i).offset_width
	end
	local knock = Names.knock(level, self.age)
	self:style("hname", "color", themed(level, look[2]))
	self:style("hback", "color", themed(level, look[3]))
	self:style("hback", "transform", string.format("translateX(%.1fpx) translateY(%.1fpx)", 6 * knock, 5 * knock))
	-- the rule under it, as long as the name (which has no width until it has been laid out)
	if width > self.gaps * GAP then
		local shown = math.floor(width * math.min(1, self.age / 0.15) + 0.5)
		self:style("hrule", "left", (416 - shown) .. "px")
		self:style("hrule", "width", shown .. "px")
		self:style("hrule", "background-color", themed(level, look[3] == P.shade and P.amber or look[3]))
	end
end

function View:close()
	self:dress(1, false)
	self.reach, self.soft = 0, 0
	self.ui:display("iron", false)
	self.ui.tint, self.skin.tint = nil, nil
	self.ui:style("vig", "image-color", VIGNETTE)
	self.document:Hide()
	self.front = false
end

return View
