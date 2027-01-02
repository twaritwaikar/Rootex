-- TEMPORARY: health bar options for the user to pick from. The current panels of ui.lua stay the default.
-- F7 in a fight goes round them; RTX_HEALTH=A|B|C|D starts on one. Once one is picked, move it into
-- ui/build.py and ui.lua and delete this file, ui/health_options.rml and their lines in ui.lua.
--
--   A  segments   twenty slanted blocks under a huge number, the name cut out of a white plate
--   B  blade      a black wedge in each low corner with a thin accent edge and one hard bar
--   C  rails      thin gauges standing at the screen's two sides, emptying downwards
--   D  underfoot  a thin line with number and name in one row under each fighter
local P = dofile("game/stealth/ui/palette.lua")

local ORDER = { "", "A", "B", "C", "D" }
local NAMES = { [""] = "current", A = "A  segments", B = "B  blade", C = "C  rails", D = "D  underfoot" }
local KEY = 7 -- gainput's F7
local LINKS = 20

local Options = {}
Options.__index = Options

local function escape(s)
	return (tostring(s):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

function Options.create()
	RTX.Input.MapBool("HealthCycle", 1, KEY)
	if not RaidHealthStyle then
		local asked = (os.getenv("RTX_HEALTH") or ""):upper()
		RaidHealthStyle = NAMES[asked] and asked or ""
	end
	return setmetatable({ cache = {}, tagLeft = 0, down = false }, Options)
end

-- style: "" (the current panels), "A" to "D"
function Options:pick(style)
	RaidHealthStyle = style
end

function Options:open()
	if not self.document then
		local context = rmlui.contexts["default"]
		self.document = context.documents["health-options"]
			or context:LoadDocument("game/stealth/ui/health_options.rml")
	end
	return self.document
end

function Options:hide()
	if self.document then
		self.document:Hide()
	end
	self.shown = false
end

function Options:style(id, property, value)
	local key = id .. "." .. property
	if self.cache[key] ~= value then
		self.cache[key] = value
		self.document:GetElementById(id).style[property] = value
	end
end

function Options:text(id, value)
	if self.cache[id] ~= value then
		self.cache[id] = value
		self.document:GetElementById(id).inner_rml = escape(value)
	end
end

local function px(x)
	return math.floor(x + 0.5) .. "px"
end

local function box(id, x, y, w, h, extra)
	return string.format('<div%s style="left:%dpx;top:%dpx;width:%dpx;height:%dpx;%s"></div>',
		id and ' id="' .. id .. '"' or "", x, y, w, h, extra or "")
end

local function words(id, x, y, w, size, colour, align, big)
	return string.format('<div class="%s" id="%s" style="left:%dpx;top:%dpx;width:%dpx;font-size:%dpx;color:%s;text-align:%s;"></div>',
		big and "t big" or "t", id, x, y, w, size, colour, align)
end

local LEAN = "transform:skewX(-20deg);"

local function slab(id, x, y, w, h, colour)
	return box(id, x, y, w, h, LEAN .. (colour and "background-color:" .. colour .. ";" or ""))
end

-- the name in black on a white slab
local function plate(id, x, y, w)
	return slab(nil, x, y, w, 34, P.text)
		.. string.format('<div id="%s" style="left:%dpx;top:%dpx;width:%dpx;font-size:30px;color:%s;text-align:center;"></div>',
			id, x, y - 3, w, P.base)
end

-- What each option draws for one fighter, in its own design pixels. right: it is on the right of the screen
local BUILD = {}

function BUILD.A(u, right)
	local w = 420
	local out = { plate(u .. "name", right and w - 180 or 0, 24, 180),
		words(u .. "num", right and 0 or w - 240, -14, 240, 70, P.text, right and "left" or "right", true) }
	for i = 1, LINKS do
		-- from the side of the screen inwards
		local at = right and w - i * 21 or (i - 1) * 21
		out[#out + 1] = slab(u .. "link" .. i, at + 2, 66, 16, 18)
	end
	return table.concat(out)
end

function BUILD.B(u, right)
	local w = 460
	return slab(nil, right and 40 or -40, 20, 460, 64, P.base .. "f0")
		.. slab(nil, right and 40 or -40, 18, 460, 2, right and P.rose or P.text)
		.. slab(u .. "lag", right and 60 or 30, 58, 370, 14, P.dim)
		.. slab(u .. "fill", right and 60 or 30, 58, 370, 14)
		.. words(u .. "name", right and 60 or 30, 24, 370, 28, P.dim, right and "right" or "left")
		.. words(u .. "num", right and 60 or 30, -26, 370, 78, P.text, right and "left" or "right", true)
end

function BUILD.C(u, right)
	local x = right and -16 or 0
	local out = box(nil, x, 0, 16, 420, "background-color:" .. P.base .. "e0;")
		.. box(nil, right and x + 20 or x - 6, 0, 2, 420, "background-color:" .. P.text .. ";")
		.. box(u .. "lag", x + 3, 0, 10, 420, "background-color:" .. P.dim .. ";")
		.. box(u .. "fill", x + 3, 0, 10, 420)
	for i = 0, 4 do
		out = out .. box(nil, right and x - 8 or x + 16, i * 105 - (i == 4 and 2 or 0), 8, 2, "background-color:" .. P.text .. ";")
	end
	return out .. words(u .. "num", right and -244 or 0, 428, 244, 64, P.text, right and "right" or "left", true)
		.. words(u .. "name", right and -244 or 0, 500, 244, 28, P.dim, right and "right" or "left")
end

-- one shallow row under the bar: it has only the room between the feet and the upper lane
function BUILD.D(u)
	return slab(nil, -102, 0, 204, 10, P.shade)
		.. slab(u .. "lag", -100, 2, 200, 6, P.dim)
		.. slab(u .. "fill", -100, 2, 200, 6)
		.. words(u .. "num", -150, 6, 142, 34, P.text, "right", true)
		.. words(u .. "name", 8, 14, 142, 22, P.dim, "left")
end

-- the units of this option for these fighters
function Options:build(style, units)
	local key = style
	for _, c in ipairs(units) do
		key = key .. (c.isPlayer and "p" or "e")
	end
	if self.built == key then
		return
	end
	self.built, self.cache = key, {}
	local out = {}
	for i, c in ipairs(units) do
		out[i] = string.format('<div class="unit" id="u%d">%s</div>', i, BUILD[style]("u" .. i, not c.isPlayer))
	end
	self.document:GetElementById("units").inner_rml = table.concat(out)
end

-- Where a fighter's feet are on the screen (D), in pixels; never so low that D's row reaches the upper lane
local function feet(c, size)
	local view = RaidDirector and RaidDirector.battleView
	local who = view and (c.isPlayer and view.hero or view.foe)
	if not who or not RTX.VFX then
		return
	end
	local u, v = RTX.VFX.Project(who.x + who.ox, who.y, who.z + who.oz)
	if not u then
		return
	end
	return math.max(0.1, math.min(0.9, u)) * size.x, math.max(0.16, math.min(0.545, v)) * size.y
end

-- ui: battle/ui.lua's, after it has brought the health up to date
function Options:update(ui)
	local down = RTX.Input.IsPressed("HealthCycle")
	if down and not self.down then
		for i, style in ipairs(ORDER) do
			if style == RaidHealthStyle then
				self:pick(ORDER[i % #ORDER + 1])
				break
			end
		end
		self.tagLeft = 2.5
	end
	self.down = down
	local style = RaidHealthStyle
	local hidden = style ~= "" and "hidden" or "visible"
	ui:style("player", "visibility", hidden)
	ui:style("enemies", "visibility", hidden)

	local units = {}
	if ui.playerData and not ui.resultData and not ui.party and not ui.wipe and not ui.warming then
		units[1] = ui.playerData
		ui.playerData.isPlayer = true
		for _, e in ipairs(ui.cards) do
			units[#units + 1] = e
		end
	end
	if self.tagLeft <= 0 and (style == "" or not units[1]) then
		self:hide()
		return
	end
	local document = self:open()
	if not self.shown then
		self.shown = true
		document:Show()
		document:PullToFront()
	end
	self.tagLeft = self.tagLeft - 1 / 60
	self:text("tag", self.tagLeft > 0 and "Health bars: " .. NAMES[style] or "")
	if style == "" or not units[1] then
		self:style("units", "display", "none")
		return
	end
	self:style("units", "display", "block")
	self:build(style, units)

	local size = rmlui.contexts["default"].dimensions
	local s = math.max(0.45, math.min(1.6, math.min(size.x / 1600, size.y / 900) * 1.06))
	local foes = 0
	for i, c in ipairs(units) do
		local id = "u" .. i
		local f = math.max(0, math.min(1, c.hp / c.maxHp))
		local low = c.isPlayer and f <= 0.3
		local since = ui.time - c.hit
		local hit = since < 0.4
		local colour = (low or not c.isPlayer) and P.rose or P.text
		local k, x, y = s, nil, nil
		if not c.isPlayer then
			foes = foes + 1
		end
		local nth = c.isPlayer and 0 or foes - 1
		if style == "A" then
			x = c.isPlayer and 30 * s or size.x - (30 + 420) * s
			y = size.y - (120 + 110 * math.max(0, nth)) * s
		elseif style == "B" then
			x = c.isPlayer and 20 * s or size.x - (20 + 460) * s
			y = size.y - (108 + 92 * math.max(0, nth)) * s
		elseif style == "C" then
			x = c.isPlayer and 26 * s or size.x - (26 + 70 * nth) * s
			y = size.y - 610 * s
		else
			k = s * 1.1
			x, y = feet(c, size)
			-- hers stands a little to the inside, off the skills' words
			if x and c.isPlayer then
				x = x + 50 * s
			end
		end
		self:style(id, "display", x and "block" or "none")
		if x then
			-- a blow knocks it aside in two hard steps
			x = x + (since < 0.05 and 14 or since < 0.1 and -7 or 0) * s
			self:style(id, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) scale(%.4f)", x, y, k))
		end
		self:text(id .. "name", (c.name or ""):upper())
		self:text(id .. "num", math.floor(c.hp + 0.5) .. (style == "D" and "" or " / " .. math.floor(c.maxHp + 0.5)))
		self:style(id .. "num", "color", (hit or low) and P.rose or P.text)
		if style == "A" then
			local whole = math.ceil(f * LINKS - 0.001)
			local behind = math.ceil(c.lag * LINKS - 0.001)
			for n = 1, LINKS do
				local tone = n <= whole and colour or (n <= behind and P.dim or P.steel .. "60")
				self:style(id .. "link" .. n, "background-color", tone)
			end
		elseif style == "C" then
			for part, share in pairs({ fill = f, lag = c.lag }) do
				self:style(id .. part, "height", px(420 * share))
				self:style(id .. part, "top", px(420 * (1 - share)))
			end
			self:style(id .. "fill", "background-color", colour)
		else
			local w = style == "B" and 370 or 200
			-- the enemy's empties towards the middle of the screen, as yours does
			local left = style == "B" and (c.isPlayer and 30 or 60) or -100
			for part, share in pairs({ fill = f, lag = c.lag }) do
				self:style(id .. part, "width", px(w * share))
				self:style(id .. part, "left", px(left + ((style == "B" and not c.isPlayer) and w * (1 - share) or 0)))
			end
			self:style(id .. "fill", "background-color", colour)
		end
	end
end

return Options
