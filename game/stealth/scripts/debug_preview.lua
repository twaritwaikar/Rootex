-- A small moving example beside the debug panel (debug.lua) of the setting its cursor is on, at the value
-- chosen. Drawn flat in ui/debug_preview.rml, so it touches nothing of the game: an impression of the size,
-- rate or layout, not the scene itself.
--
--   local preview = Preview.create()
--   preview:update(realSeconds, id, value, panelFontPx)   -- id: a row of debug.lua's NUMBERS, or nil
--   preview:hide()
local Charts = dofile("game/stealth/battle/rally_charts.lua")
local RallyData = dofile("game/stealth/battle/rally_data.lua")

local Preview = {}
Preview.__index = Preview

local SPRITES = 60
local AMBER, ROSE, TEXT, DIM, SAND = "#ffb02e", "#ff4d6d", "#ece6da", "#9d958d", "#c9a97a"
-- by line, as the rally combat's: down, left, right, up
local LINES = { [0] = "#8fce6a", "#ffb02e", "#5cc3e6", "#b678ff" }
local TURNS = { [0] = 90, 180, 0, 270 }
local ETHER = { "drums", "bass", "guitar", "synth", "piano", "choir" }

function Preview.create()
	return setmetatable({ time = 0, used = 0, cache = {}, elements = {} }, Preview)
end

function Preview:element(id)
	local e = self.elements[id]
	if not e then
		e = assert(self.document:GetElementById(id), "no element " .. id)
		self.elements[id] = e
	end
	return e
end

function Preview:style(id, property, value)
	local key = id .. "." .. property
	if self.cache[key] ~= value then
		self.cache[key] = value
		self:element(id).style[property] = value
	end
end

function Preview:text(id, value)
	if self.cache[id] ~= value then
		self.cache[id] = value
		self:element(id).inner_rml = value
	end
end

-- The next sprite: a picture of ui/img with its middle at x, y
function Preview:put(picture, x, y, w, h, colour, turn)
	if self.used >= SPRITES or w <= 0.5 or h <= 0.5 then
		return
	end
	self.used = self.used + 1
	local id = "i" .. self.used
	if self.cache[id .. ".src"] ~= picture then
		self.cache[id .. ".src"] = picture
		self:element(id):SetAttribute("src", "img/" .. picture .. ".png")
	end
	self:style(id, "display", "block")
	self:style(id, "width", math.floor(w + 0.5) .. "px")
	self:style(id, "height", math.floor(h + 0.5) .. "px")
	self:style(id, "image-color", colour)
	self:style(id, "transform",
		string.format("translateX(%.1fpx) translateY(%.1fpx) rotate(%.1fdeg)", x - w / 2, y - h / 2, turn or 0))
end

function Preview:dot(x, y, size, colour)
	self:put("dot", x, y, size, size, colour)
end

-- a straight stroke
function Preview:bar(x, y, w, h, colour)
	self:put("shard_tex", x, y, w, h, colour)
	self:put("shard", x, y, w, h, colour)
end

-- a fighter, feet at x, y
local function figure(p, x, y, colour)
	p:bar(x, y - 22, 14, 34, colour)
	p:dot(x, y - 48, 16, colour)
end

-- the notes of two bars of an instrument of the boss song, a lane to a line
local function notes(p, part, time)
	local events = Charts.boss.parts[part] or Charts.boss.parts.tune
	local beats = Charts.boss.beats
	local from, to = beats[9], beats[17]
	local head = from + time % (to - from)
	for line = 0, 3 do
		p:bar(160, 160 - line * 34, 290, 3, DIM)
	end
	for _, e in ipairs(events) do
		if e[1] >= from and e[1] < to then
			local near = math.abs(e[1] - head) < 0.08
			p:put("diamond", 20 + (e[1] - from) / (to - from) * 280, 160 - e[2] * 34, near and 24 or 15,
				near and 24 or 15, LINES[e[2]])
		end
	end
	p:bar(20 + (head - from) / (to - from) * 280, 108, 3, 130, TEXT)
end

local function timing(p, ms, t)
	local u = (t % 1.2) / 1.2
	p:bar(160, 110, 290, 3, DIM)
	p:bar(160, 110, 4, 110, TEXT)
	-- where a blow is judged, against the beat as it is heard
	local at = 160 - ms * 0.6
	p:bar(at, 110, 4, 70, AMBER)
	p:put("diamond", 20 + 280 * u, 110, 22, 22, ROSE)
	if math.abs(u - 0.5) < 0.04 then
		p:put("ring_fat", 160, 110, 60, 60, TEXT)
	end
	return "white: the beat heard.  amber: where it is judged"
end

local PICTURES = {
	walkSpeed = function(p, v, t)
		p:bar(160, 150, 290, 3, DIM)
		figure(p, 20 + (t * v * 28) % 280, 150, TEXT)
		return string.format("%.1f m a second, ticks a metre apart", v)
	end,
	distance = function(p, v)
		p:bar(160, 160, 290, 3, DIM)
		figure(p, 270, 160, TEXT)
		p:put("diamond", 270 - v * 17, 100, 26, 26, AMBER)
		return "the camera behind her, from the side (also live in the scene)"
	end,
	height = function(p, v)
		p:bar(160, 170, 290, 3, DIM)
		figure(p, 230, 170, TEXT)
		p:put("diamond", 80, 170 - v * 27, 26, 26, AMBER)
		return "the height the camera looks at (also live in the scene)"
	end,
	shoulder = function(p, v)
		figure(p, 160, 120, TEXT)
		p:put("diamond", 160 + v * 50, 165, 26, 26, AMBER)
		return "the camera from behind, left or right of her"
	end,
	turnSpeed = function(p, v, t)
		local a = t * v
		for i = 0, 5 do
			p:dot(160 + math.cos(a - i * 0.12) * 65, 112 + math.sin(a - i * 0.12) * 65, 20 - i * 3, i == 0 and AMBER or SAND)
		end
		return "how fast the camera comes round"
	end,
	gameSpeed = function(p, v, t)
		local u = (t * v) % 1
		p:bar(160, 165, 290, 3, DIM)
		p:dot(40 + 240 * u, 165 - math.sin(u * math.pi) * 100, 24, AMBER)
		return "one hop a second at 1.00"
	end,
	latency = timing,
	rallyOffset = timing,
	etherGrid = function(p, v, t)
		local count = ({ 4, 8, 16, 32 })[math.floor(v)] or 4
		p:bar(160, 110, 290, 3, DIM)
		local now = math.floor((t % 2) / 2 * count)
		for i = 0, count - 1 do
			local size = math.max(7, 26 - count * 0.6)
			p:put("diamond", 24 + i * 272 / count, 110, i == now and size * 1.7 or size, i == now and size * 1.7 or size,
				i == now and AMBER or SAND)
		end
		return count .. " notes to a bar"
	end,
	rallyLevel = function(p, v, t)
		local level = RallyData.levels[math.floor(v)]
		local row = {}
		for i, line in ipairs(level.rows) do
			row[i] = line
			p:bar(160, 160 - line * 34, 290, 3, DIM)
		end
		local gap = level.gap * 120
		for i = 0, math.floor(280 / gap) do
			local x = 300 - (t * 110 + i * gap) % 290
			local line = row[i % #row + 1]
			local heavy = level.heavy > 0 and i % level.heavy == level.heavy - 1
			p:put("diamond", x, 160 - line * 34, heavy and 30 or 20, heavy and 30 or 20, LINES[line])
		end
		return string.format("%d line(s), returns %d%%%s%s", #row, math.floor(level.answers * 100 + 0.5),
			level.heavy > 0 and ", heavy" or "", level.twin > 0 and ", twins" or "")
	end,
	rallyPlays = function(p, v, t)
		local names = { "tune", "tune", "drums", "guitar", "bass", "synth", "piano", "choir" }
		notes(p, names[math.floor(v)], t)
		return math.floor(v) == 1 and "its own choice changes; the tune shown" or "two bars of it"
	end,
	etherStrike = function(p, v, t)
		notes(p, ETHER[math.floor(v)], t)
		return "two bars of the instrument"
	end,
	rallyHit = function(p, v, t)
		local u = (t % 0.9) / 0.9
		figure(p, 110, 180, DIM)
		if u < 0.6 then
			local k = u / 0.6
			local a = math.floor(255 * (1 - k))
			local function c(hex)
				return hex .. string.format("%02x", a)
			end
			p:put("glow", 160, 120, 90 * v, 90 * v, c("#ffd66b"))
			p:put("ring", 160, 120, (20 + 110 * k) * v, (20 + 110 * k) * v, c("#ffffff"))
			for i = 0, 9 do
				local way = i * 0.628
				local far = (18 + 62 * k) * v
				p:put("glint", 160 + math.cos(way) * far, 120 + math.sin(way) * far, 14 * v, 14 * v, c("#ffd66b"))
			end
		end
		return "a parry's burst, against a fighter"
	end,
	rallyAura = function(p, v, t)
		local x = 280 - (t * 140) % 240
		figure(p, 40, 180, DIM)
		p:put("glow", x, 120, 64 * v, 64 * v, LINES[1] .. "b0")
		p:put("ring", x, 120, 40 * v, 40 * v, LINES[1])
		p:dot(x, 120, 22, "#06030a")
		p:dot(x, 120, 9, TEXT)
		p:put("glow", x + 30, 120, 60, 16, LINES[1] .. "c0")
		return "a blow in flight with its aura"
	end,
}
PICTURES.runSpeed = PICTURES.walkSpeed
PICTURES.etherRage, PICTURES.etherFlood = PICTURES.etherStrike, PICTURES.etherStrike

local NAMES = { walkSpeed = "Walk speed", runSpeed = "Run speed", distance = "Camera distance",
	height = "Camera height", shoulder = "Shoulder offset", turnSpeed = "Turn speed", gameSpeed = "Game speed",
	latency = "Beat latency", rallyOffset = "Rally timing", etherGrid = "Ether difficulty",
	etherStrike = "Strike follows", etherRage = "Rage follows", etherFlood = "Flood follows",
	rallyLevel = "Rally enemy level", rallyPlays = "Rally plays", rallyHit = "Hit effect size",
	rallyAura = "Orb aura size" }

function Preview:hide()
	if self.shown then
		self.shown = false
		self:style("box", "display", "none")
		self.document:Hide()
	end
end

function Preview:update(dt, id, value, font)
	local draw = id and PICTURES[id]
	if not draw then
		return self:hide()
	end
	if not self.document then
		self.document = rmlui.contexts["default"].documents["debug-preview"]
			or rmlui.contexts["default"]:LoadDocument("game/stealth/ui/debug_preview.rml")
	end
	if not self.shown then
		self.shown = true
		self.document:Show()
		self.document:PullToFront()
		self:style("box", "display", "block")
	end
	self.time = self.time + math.min(dt, 0.05)
	-- the panel is 16.6 of its font wide
	self:style("box", "transform", string.format("translateX(%.1fpx) scale(%.3f)", 17.6 * font, font / 18))
	self.used = 0
	local words = draw(self, value, self.time)
	for i = self.used + 1, SPRITES do
		self:style("i" .. i, "display", "none")
	end
	self:text("name", NAMES[id] or id)
	self:text("note", words or "")
end

return Preview
