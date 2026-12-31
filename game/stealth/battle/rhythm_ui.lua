-- The rhythm combat HUD (ui/rhythm.rml, written by ui/gen_rhythm.py): four strings across the middle
-- of the picture, W A S D from the top, along which keys slide into a column of sockets. A key is
-- pressed as its centre crosses the socket's. The star rests at the end of the player's health bar; as
-- there are keys to press it stretches and jumps to the column, hops to the string of each key pressed
-- (or else of the next one due), turns a step on every beat and flares, and afterwards jumps back.
-- Notes are drawn over it, so it hides none of them.
--
--   local ui = RhythmUi.create()
--   ui:draw{ beat, period, dt, lead, rest, notes = { {away, key, sight, blow, enemy} }, ticks = {away},
--            pressed, grade, gradeAge, defending, bursts = { {key, grade, age} } }
--   ui:hide()                     "away" is seconds until the press
local RhythmUi = {}
RhythmUi.__index = RhythmUi

local P = dofile("game/stealth/ui/palette.lua")

local NOTES, TICKS = 20, 6
local BURSTS, SHARDS = 6, 8
-- A key bursts as it is hit, a perfect one far more brightly: seconds, shards thrown and how far, and the size of
-- the flash and of the ring, in design pixels and as shares of their pictures
local BOOM = {
	good = { time = 0.2, shards = 4, reach = 62, flash = 0.62, ring = 1.5, core = 0 },
	perfect = { time = 0.34, shards = 8, reach = 112, flash = 1.35, ring = 2.6, core = 1.25 },
}
local SPEED = 300 -- design pixels a second
local AHEAD = 1.7 -- seconds of the strings, centred: longer would lie over the enemy
local GAP = 66 -- design pixels between two strings
local KEYS = { "up", "left", "down", "right" }
local LETTERS = { up = "W", left = "A", down = "S", right = "D" }
-- On the pad the strings are named by the d-pad and the notes carry the face buttons
local ARROWS = { up = "up", left = "left", down = "down", right = "right" }
local FACES = { up = "y", left = "x", down = "a", right = "b" }
local Input = dofile("game/stealth/scripts/input.lua")

local function label(key, glyphs)
	return Input.device == "pad" and Input.glyph(glyphs[key], 46) or LETTERS[key]
end
-- each string's colour and the turn of its notes' faces
local LOOKS = { up = { P.text, 0 }, left = { P.amber, 45 }, down = { P.snare, 0 }, right = { P.cymbal, 45 } }
local GRADES = { perfect = { "PERFECT", P.amber }, good = { "GOOD", P.text }, miss = { "MISS", P.rose } }
local DEFENCE = { perfect = { "PARRY", P.amber }, good = { "DODGE", P.text }, miss = { "HIT", P.rose } }
-- The stop motion, at 12 frames a second from each beat: size, and how far of the turn
local FRAMES = { { 1.3, 0.55 }, { 1.15, 1.3 }, { 1.0, 0.95 } }
local TURN = 22.5
local STAR, RESTING = 0.72, 0.55 -- size of the star on the strings and at rest
local LEAP = 0.36 -- seconds of a jump to the strings or back
local CROUCH = 0.22 -- the share of it spent gathering to spring
local HOP = 0.07 -- seconds from string to string
local HELD = 0.16 -- seconds the star stays on the string of a key pressed

local function clamp(x, a, b)
	return math.max(a, math.min(b, x))
end

local function lerp(a, b, t)
	return a + (b - a) * t
end

function RhythmUi.create()
	local context = rmlui.contexts["default"]
	local document = context.documents["rhythm"] or context:LoadDocument("game/stealth/ui/rhythm.rml")
	document:Show()
	return setmetatable({ document = document, elements = {}, cache = {}, away = 0, string = 2, held = 9 },
		RhythmUi)
end

function RhythmUi:style(id, property, value)
	local key = id .. "." .. property
	if self.cache[key] ~= value then
		self.cache[key] = value
		local element = self.elements[id]
		if not element then
			element = assert(self.document:GetElementById(id), "no element " .. id)
			self.elements[id] = element
		end
		element.style[property] = value
	end
end

function RhythmUi:text(id, value)
	local key = id .. ":text"
	if self.cache[key] ~= value then
		self.cache[key] = value
		self:style(id, "display", "block")
		self.elements[id].inner_rml = value
	end
end

function RhythmUi:place(id, x, y, rotate, scale)
	self:style(id, "display", "block")
	self:style(id, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) rotate(%.1fdeg) scale(%.3f)",
		x, y, rotate or 0, scale or 1))
end

-- the star's two layers, stretched by `long` along the direction `along` (degrees)
function RhythmUi:star(x, y, turn, size, along, long)
	for id, k in pairs({ starback = 1.18, star = 1 }) do
		self:style(id, "display", "block")
		self:style(id, "transform", string.format(
			"translateX(%.1fpx) translateY(%.1fpx) rotate(%.1fdeg) scale(%.3f, %.3f) rotate(%.1fdeg) scale(%.3f)",
			x - 64, y - 64, along, long, 1 / math.sqrt(long), turn - along, size * k))
	end
end

-- The bursts are under the star and the keys in the document, so that the keys coming on stay in sight
function RhythmUi:bursts(list, x, row, s)
	for i = 1, BURSTS do
		local burst = list[i]
		local boom = burst and BOOM[burst.grade]
		local u = boom and burst.age / boom.time
		local shown = u and u < 1
		local ids = { "be" .. i, "bg" .. i, "bc" .. i }
		if not shown then
			for _, id in ipairs(ids) do
				self:style(id, "display", "none")
			end
			for j = 1, SHARDS do
				self:style("bs" .. i .. "_" .. j, "display", "none")
			end
		else
			local color, y = LOOKS[burst.key][1], row(burst.key)
			local out = 1 - (1 - u) ^ 3 -- fast at first
			local fade = (1 - u) ^ 1.5
			local function show(id, half, rotate, scale, opacity, tint)
				self:place(id, x - half, y - half, rotate, s * scale)
				self:style(id, "image-color", tint)
				self:style(id, "opacity", string.format("%.2f", opacity))
			end
			show(ids[1], 96, 45 * out, boom.flash * (0.45 + 0.55 * out), fade, color)
			show(ids[2], 40, 0, lerp(0.8, boom.ring, out), fade, color)
			if boom.core > 0 and u < 0.45 then
				show(ids[3], 64, -30 * out, boom.core * (1 - u), 1 - u / 0.45, "#ffffff")
			else
				self:style(ids[3], "display", "none")
			end
			for j = 1, SHARDS do
				local id = "bs" .. i .. "_" .. j
				if j <= boom.shards then
					local angle = (j - 1) * 360 / boom.shards + (boom.shards == 4 and 45 or 12)
					local long = burst.grade == "perfect" and j % 2 == 1
					self:style(id, "display", "block")
					self:style(id, "transform", string.format(
						"translateX(%.1fpx) translateY(%.1fpx) rotate(%.1fdeg) translateX(%.1fpx) scale(%.3f, %.3f)",
						x - 40, y - 40, angle, s * (18 + boom.reach * out * (long and 1 or 0.8)),
						s * (long and 0.75 or 0.45) * (1 - 0.6 * u), s * 0.16 * (1 - u)))
					self:style(id, "image-color", (burst.grade == "perfect" and j % 2 == 0) and "#ffffff" or color)
					self:style(id, "opacity", string.format("%.2f", fade))
				else
					self:style(id, "display", "none")
				end
			end
		end
	end
end

function RhythmUi:hide()
	self.document:Hide()
	self.front = false
	self.away, self.held = 0, 9
end

function RhythmUi:draw(state)
	-- over the battle HUD, which pulls itself to the front as a fight begins
	if not self.front then
		self.front = true
		self.document:Show()
		self.document:PullToFront()
	end
	local size = rmlui.contexts["default"].dimensions
	-- follows the screen up to 4K, so that the strings keep to the same part of the picture
	local s = clamp(math.min(size.x / 1600, size.y / 900) * 1.06, 0.45, 2.6)
	-- the column of sockets: the strings it ends are centred
	local x, mid = (size.x - AHEAD * SPEED * s) / 2, size.y / 2
	local function row(i)
		return mid + (i - 2.5) * GAP * s
	end
	local dt, lead = state.dt or 0, state.lead or 0
	local grade = state.grade and state.gradeAge < 0.4
		and (state.defending and DEFENCE or GRADES)[state.grade]
	-- there is something to press, or its grade to tell
	local section = #state.notes > 0 or (grade and true or false)

	-- which string the star wants: that of the key just pressed, or else of the next one due
	if state.pressed then
		self.held = 0
		for i, key in ipairs(KEYS) do
			if key == state.pressed then
				self.string = i
			end
		end
	else
		self.held = self.held + dt
	end
	if self.held > HELD then
		local best
		for _, note in ipairs(state.notes) do
			if not best or note.away < best.away then
				best = note
			end
		end
		for i, key in ipairs(KEYS) do
			if best and key == best.key then
				self.string = i
			end
		end
	end
	local wanted = row(self.string)
	self.y = self.y or wanted
	local moved = self.y
	self.y = self.y + clamp(wanted - self.y, -GAP * s / HOP * dt * 2, GAP * s / HOP * dt * 2)
	local hopping = math.min(1, math.abs(self.y - moved) / math.max(1, GAP * s * 0.4))

	local beat = math.floor(state.beat)
	local frame = math.floor((state.beat - beat) * state.period * 12)
	local step = FRAMES[math.min(frame + 1, #FRAMES)]
	local angle = (beat - 1 + step[2]) * TURN

	-- away: 0 at rest on the health bar, 1 on the strings
	self.away = clamp(self.away + (section and dt or -dt) / LEAP, 0, 1)
	local rest = state.rest
	local a = self.away
	local flare
	for _, note in ipairs(state.notes) do
		if math.abs(note.away - lead) <= 0.06 then
			flare = note
		end
	end
	local sx, sy, k, along, long = x, self.y, STAR * s * step[1], 90, 1 + 0.35 * hopping
	if a < 1 then
		local from, to = rest, { x = x, y = self.y }
		if not section then
			from, to = to, rest
		end
		local u = section and a or 1 - a
		local dx, dy = to.x - from.x, to.y - from.y
		if u <= 0 or u >= 1 then
			sx, sy = rest.x, rest.y
			k, long, along = RESTING * s * step[1], 1, 0
		elseif u < CROUCH then
			-- gathered, leaning into the way it will go
			local g = math.sin(u / CROUCH * math.pi / 2)
			sx, sy = from.x, from.y
			along, long = math.deg(math.atan(dy, dx)), 1 - 0.4 * g
			k = (section and RESTING or STAR) * s
		else
			local v = (u - CROUCH) / (1 - CROUCH)
			local e = v * v * (3 - 2 * v)
			local arc = math.sin(math.pi * v)
			sx, sy = from.x + dx * e, from.y + dy * e - arc * 130 * s
			local vy = dy - math.cos(math.pi * v) * math.pi * 130 * s
			along, long = math.deg(math.atan(vy, dx)), 1 + 1.3 * arc
			k = lerp(section and RESTING or STAR, section and STAR or RESTING, e) * s
		end
	end
	self.sx, self.sy = sx, sy
	self:star(sx, sy, angle, k, along, long)
	self:style("star", "image-color",
		flare and (flare.enemy and P.rose or P.amber) or (step[1] > 1 and P.text or P.sand))
	if flare and a >= 1 then
		local note = flare
		self:place("flare", x - 96, self.y - 96, -angle, s * STAR * (math.abs(note.away - lead) < 0.035 and 1.4 or 1.1))
		self:style("flare", "image-color", note.enemy and P.rose or P.amber)
	else
		self:style("flare", "display", "none")
	end

	-- the strings spread out from the column as the star nears it
	local open = section and clamp(a * 1.6, 0, 1) or clamp(a * 1.6 - 0.6, 0, 1)
	for i, key in ipairs(KEYS) do
		local y = row(i)
		if open > 0 then
			self:style("rs" .. i, "display", "block")
			self:style("rs" .. i, "width", math.floor(AHEAD * SPEED * s * open) .. "px")
			self:style("rs" .. i, "height", "3px")
			self:place("rs" .. i, x, y - 1)
			local struck = state.pressed == key or (self.string == i and self.held < 0.1)
			self:place("rh" .. i, x - 40, y - 40, 0, s * (struck and 1.05 or 0.82))
			self:style("rh" .. i, "image-color", LOOKS[key][1])
			self:text("rl" .. i, label(key, ARROWS))
			self:style("rl" .. i, "color", LOOKS[key][1])
			self:place("rl" .. i, x - 80 * s - 30, y - 24, 0, s * 0.85)
		else
			for _, id in ipairs({ "rs" .. i, "rh" .. i, "rl" .. i }) do
				self:style(id, "display", "none")
			end
		end
	end
	local top, tall = row(1) - GAP * s / 2, GAP * s * 4
	if open > 0 then
		self:style("hitbar", "height", math.floor(tall) .. "px")
		self:place("hitbar", x - 2, top)
	else
		self:style("hitbar", "display", "none")
	end
	for i = 1, TICKS do
		local away = open >= 1 and state.ticks[i] and state.ticks[i] - lead
		if away and away >= 0 and away <= AHEAD then
			self:style("rt" .. i, "height", math.floor(tall) .. "px")
			self:place("rt" .. i, x + away * SPEED * s - 1, top)
		else
			self:style("rt" .. i, "display", "none")
		end
	end

	self:bursts(state.bursts or {}, x, function(key)
		for i, name in ipairs(KEYS) do
			if name == key then
				return row(i)
			end
		end
	end, s)

	local shown = 0
	for _, note in ipairs(state.notes) do
		local away = note.away - lead
		if away <= math.min(AHEAD, note.sight or AHEAD) and shown < NOTES then
			shown = shown + 1
			local id = "rn" .. shown
			local look = LOOKS[note.key]
			local row_
			for i, key in ipairs(KEYS) do
				row_ = key == note.key and row(i) or row_
			end
			-- a blow's notes spring out close to the face
			local pop = note.sight and note.sight < AHEAD and 1 + clamp((away - note.sight + 0.12) / 0.12, 0, 1) * 0.7 or 1
			local scale = (math.abs(away) <= 0.05 and 1.08 or (note.blow and 0.98 or 0.88)) * pop
			self:place(id, x + away * SPEED * s, row_, 0, s * scale)
			self:style("rf" .. shown, "image-color", look[1])
			self:style("rb" .. shown, "image-color", note.enemy and P.rose or P.shade)
			local turn = string.format("rotate(%ddeg)", look[2])
			self:style("rb" .. shown, "transform", turn .. (note.enemy and " scale(1.12)" or " scale(1)"))
			self:style("rf" .. shown, "transform", turn)
			self:text("rk" .. shown, label(note.key, FACES))
		end
	end
	for i = shown + 1, NOTES do
		self:style("rn" .. i, "display", "none")
	end

	if grade then
		self:text("grade", grade[1])
		self:style("grade", "color", grade[2])
		-- its box is scaled about its middle, so it is placed by that: above the strings
		self:place("grade", x - 150, row(1) - 70 * s - 35, -4, s * (state.gradeAge < 0.09 and 1.35 or 1))
	else
		self:style("grade", "display", "none")
	end
end

return RhythmUi
