-- The rhythm combat HUD (ui/rhythm.rml, written by ui/gen_rhythm.py): across the middle of the picture,
-- notes (W A S D keys, and the mouse's left button where a blow connects) slide along one lane into a star
-- which turns a step on every beat. The star rests at the end of the player's health bar; as there are notes to
-- press it crouches, stretches and jumps to the lane's end, and afterwards jumps back. A note is pressed as it
-- reaches the star, which flares. The lane swells
-- on the beat, and under it the whole pattern of the move stands in a row. It is only drawn while there is
-- something to press or a grade to tell.
--
--   local ui = RhythmUi.create()
--   ui:draw{ beat, period, dt, lead, bob, rest, notes = { {away, key, sight, blow, enemy} }, pattern = { {key, grade} },
--            ticks = {away}, grade, gradeAge, defending, bursts = { {key, grade, age} } }
-- The instrument duel (duel_view.lua) draws with it too: keys "beat", "off" and "click", notes may carry
-- hold (seconds of a tail) and ghost (only listened to); centre = {x, y} (shares of the screen) moves the
-- lane from the middle and stretch spreads it (times the usual pixels a second)
--   ui:hide()                     "away" is seconds until the press
local RhythmUi = {}
RhythmUi.__index = RhythmUi

local P = dofile("game/stealth/ui/palette.lua")

local NOTES, TICKS, SLOTS = 20, 6, 14
local HOLDS = 8
local BURSTS, SHARDS = 6, 8
local SPEED = 300 -- design pixels a second
local AHEAD = 1.7 -- seconds of the lane, centred: longer would lie over the enemy
local LETTERS = { left = "A", up = "W", down = "S", right = "D" }
-- On the pad the notes carry the face buttons
local FACES = { left = "x", up = "y", down = "a", right = "b" }
local Input = dofile("game/stealth/scripts/input.lua")
local GRADES = { perfect = { "PERFECT", P.amber }, good = { "GOOD", P.text }, miss = { "MISS", P.rose } }
local DEFENCE = { perfect = { "PARRY", P.amber }, good = { "DODGE", P.text }, miss = { "HIT", P.rose } }
local TURN = 22.5
local STAR, RESTING = 0.85, 0.715 -- size of the star on the lane and at rest
local LEAP = 0.36 -- seconds of a jump to the lane or back
local CROUCH = 0.22 -- the share of it spent gathering to spring

-- A note's look by its key: colour, turn of its face, size
-- Keys are square caps, each its own colour; the parry is a pale diamond with the mouse on it
local LOOKS = { left = { P.amber, 45, 1.1 }, down = { P.snare, 45, 1.1 }, right = { P.cymbal, 45, 1.1 },
	up = { "#b678ff", 45, 1.1 }, parry = { "#f4ecdc", 0, 1.3 },
	beat = { P.amber, 45, 1.2 }, off = { "#b678ff", 45, 1.2 }, click = { "#f4ecdc", 0, 1.5 } }
-- the duel's keys: on the pad its button, on the desk what is written on the cap
local DUEL = { beat = { "rb", '<span style="font-size: 0.5em;">SPACE</span>' }, off = { "lb", "W" }, click = { "rt" } }
local GHOST = "#8a8274"
-- A key bursts as it is hit, a perfect one far more brightly: seconds, shards thrown and how far, and the size of
-- the flash and of the ring, in design pixels and as shares of their pictures
-- beam: height of the strike of light through the star; lane: thickness of the flash along the lane
local BOOM = {
	good = { time = 0.22, shards = 4, reach = 74, flash = 0.8, ring = 1.9, core = 0, beam = 200, wide = 0.55,
		lane = 20, ring2 = 0 },
	perfect = { time = 0.36, shards = 8, reach = 140, flash = 1.7, ring = 3.0, core = 1.5, beam = 470, wide = 1,
		lane = 44, ring2 = 4.6 },
	miss = { time = 0.4, shards = 8, reach = 120, flash = 1.35, ring = 2.4, core = 0, beam = 0, wide = 0,
		lane = 40, ring2 = 0 },
}

local function clamp(x, a, b)
	return math.max(a, math.min(b, x))
end

local function lerp(a, b, t)
	return a + (b - a) * t
end

local Ease = dofile("game/stealth/ui/ease.lua")

-- What a note carries: its key's letter or its button on the pad; the parry, the mouse or the bumper
local function label(key, size)
	local pad = Input.device == "pad"
	local duel = DUEL[key]
	if duel then
		return pad and Input.glyph(duel[1], size) or duel[2] or Input.mouse_glyph(size)
	end
	if key == "parry" then
		return pad and Input.glyph("rb", size) or Input.mouse_glyph(size)
	end
	return pad and Input.glyph(FACES[key], size) or LETTERS[key]
end

function RhythmUi.create()
	local context = rmlui.contexts["default"]
	local document = context.documents["rhythm"] or context:LoadDocument("game/stealth/ui/rhythm.rml")
	document:Show()
	return setmetatable({ document = document, elements = {}, cache = {}, away = 0 }, RhythmUi)
end

function RhythmUi:style(id, property, value)
	local key = id .. "." .. property
	value = self.tint and self.tint(id, property, value) or value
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

-- The star alone, on a page which has its own "starback", "star" and "flare" pictures (the ether combat's,
-- one for each lane): suffix is what their ids end in there
-- the colour of each key's notes, for the other fights which tell their lines apart the same way
RhythmUi.COLOURS = { left = LOOKS.left[1], down = LOOKS.down[1], right = LOOKS.right[1], up = LOOKS.up[1] }

function RhythmUi.attach(document, suffix)
	return setmetatable({ document = document, elements = {}, cache = {}, away = 0, suffix = suffix }, RhythmUi)
end

-- The star's two layers, stretched by `long` along the direction `along` (degrees)
function RhythmUi:star(x, y, turn, size, along, long)
	for name, k in pairs({ starback = 1.18, star = 1 }) do
		local id = name .. (self.suffix or "")
		self:style(id, "display", "block")
		self:style(id, "transform", string.format(
			"translateX(%.1fpx) translateY(%.1fpx) rotate(%.1fdeg) scale(%.3f, %.3f) rotate(%.1fdeg) scale(%.3f)",
			x - 64, y - 64, along, long, 1 / math.sqrt(long), turn - along, size * k))
	end
end

-- The bursts are under the keys in the document, so that the keys coming on stay in sight
function RhythmUi:bursts(list, x, y, s)
	for i = 1, BURSTS do
		local burst = list[i]
		local boom = burst and BOOM[burst.grade]
		local u = boom and burst.age / boom.time
		local shown = u and u < 1
		local ids = { "be" .. i, "bg" .. i, "bc" .. i, "br" .. i, "bb" .. i }
		if not shown then
			for _, id in ipairs(ids) do
				self:style(id, "display", "none")
			end
			for j = 1, SHARDS do
				self:style("bs" .. i .. "_" .. j, "display", "none")
			end
		else
			local missed = burst.grade == "miss"
			local color = missed and P.rose or LOOKS[burst.key][1]
			-- the mouse's, which lands on someone, is the biggest
			local big = burst.smash and not missed and 1.35 or 1
			local out = 1 - (1 - u) ^ 3 -- fast at first
			local fade = (1 - u) ^ 1.5
			local function show(id, half, rotate, scale, opacity, tint)
				self:place(id, x - half, y - half, rotate, s * scale)
				self:style(id, "image-color", tint)
				self:style(id, "opacity", string.format("%.2f", opacity))
			end
			show(ids[1], 96, missed and 45 or 45 * out, big * boom.flash * (0.45 + 0.55 * out), fade, color)
			show(ids[2], 40, 0, big * lerp(0.8, boom.ring, out), fade, color)
			if boom.ring2 > 0 then
				show(ids[4], 40, 0, big * lerp(1.2, boom.ring2, out), 0.8 * fade, "#ffffff")
			else
				self:style(ids[4], "display", "none")
			end
			-- a strike of light through the star, thinning fast
			local v = math.min(1, u * 1.6)
			if boom.beam > 0 and v < 1 then
				self:style(ids[5], "display", "block")
				self:style(ids[5], "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) scale(%.3f, %.3f)",
					x - 32, y - 256, s * boom.wide * big * (1 - 0.8 * v), s * boom.beam * big / 512 * (0.7 + 0.3 * out)))
				self:style(ids[5], "image-color", color)
				self:style(ids[5], "opacity", string.format("%.2f", (1 - v) ^ 0.7))
			else
				self:style(ids[5], "display", "none")
			end
			if boom.core > 0 and u < 0.45 then
				show(ids[3], 64, -30 * out, boom.core * (1 - u), 1 - u / 0.45, "#ffffff")
			else
				self:style(ids[3], "display", "none")
			end
			for j = 1, SHARDS do
				local id = "bs" .. i .. "_" .. j
				if j <= boom.shards then
					local angle = (j - 1) * 360 / boom.shards + (boom.shards == 4 and 45 or 12)
					-- what a missed note breaks into drops away
					local fall = missed and 90 * u * u * s or 0
					local long = burst.grade == "perfect" and j % 2 == 1
					self:style(id, "display", "block")
					self:style(id, "transform", string.format(
						"translateX(%.1fpx) translateY(%.1fpx) rotate(%.1fdeg) translateX(%.1fpx) scale(%.3f, %.3f)",
						x - 40, y - 40 + fall, angle, s * big * (18 + boom.reach * out * (long and 1 or 0.8)),
						s * big * (long and 0.75 or 0.45) * (1 - 0.6 * u), s * 0.18 * (1 - u)))
					self:style(id, "image-color", (burst.grade == "perfect" and j % 2 == 0) and "#ffffff" or color)
					self:style(id, "opacity", string.format("%.2f", fade))
				else
					self:style(id, "display", "none")
				end
			end
		end
	end
end

-- The lane flares end to end in the colour of the last note judged, and the drums light the sides of the
-- picture, more as the hype climbs
function RhythmUi:flash(list, drums, x, y, s, any)
	local burst = list[1]
	local boom = burst and BOOM[burst.grade]
	local u = boom and burst.age / 0.2
	if any and u and u < 1 then
		local height = math.floor(boom.lane * (burst.smash and 1.4 or 1) * s * (1 - 0.6 * u))
		self:style("lflash", "display", "block")
		self:style("lflash", "width", math.floor(AHEAD * self.speed * s) .. "px")
		self:style("lflash", "height", height .. "px")
		self:style("lflash", "image-color", burst.grade == "miss" and P.rose or LOOKS[burst.key][1])
		self:style("lflash", "opacity", string.format("%.2f", 0.8 * (1 - u) ^ 1.5))
		self:place("lflash", x, y - height / 2)
	else
		self:style("lflash", "display", "none")
	end
	local heat = drums and drums.heat or 0
	local size = rmlui.contexts["default"].dimensions
	for _, side in ipairs({ { "edgel", "edger", "kick", P.amber }, { "snarel", "snarer", "snare", P.sand } }) do
		local hit = drums and drums[side[3]] or 0
		-- the snare only joins in once the fight has warmed
		local strength = hit * (side[3] == "kick" and 0.14 + 0.44 * heat or 0.5 * heat)
		local colour = side[4]
		-- a miss stains the same sides, whatever the drums do
		if side[3] == "kick" and u and burst.grade == "miss" and burst.age < 0.3 then
			strength, colour = 0.7 * (1 - burst.age / 0.3), P.rose
		end
		local width = math.floor(size.x * (0.05 + 0.07 * heat))
		for k = 1, 2 do
			local id = side[k]
			if strength > 0.02 then
				self:style(id, "display", "block")
				self:style(id, "width", width .. "px")
				self:style(id, "height", math.floor(size.y) .. "px")
				self:style(id, "image-color", colour)
				self:style(id, "opacity", string.format("%.2f", math.min(0.7, strength)))
				self:place(id, k == 1 and 0 or size.x - width, 0, k == 1 and 0 or 180)
			else
				self:style(id, "display", "none")
			end
		end
	end
end

-- The move's notes in order, the next one larger; those hit fade, those missed turn red
function RhythmUi:pattern(list, x, y, s)
	local count = math.min(#list, SLOTS)
	local nextOne
	for i = 1, count do
		nextOne = nextOne or (not list[i].grade and i)
	end
	for i = 1, SLOTS do
		local note = i <= count and list[i]
		if note then
			local id, look = "pn" .. i, LOOKS[note.key]
			local size = s * (i == nextOne and 0.9 or 0.7) * (note.key == "parry" and 1.15 or 1)
			self:place(id, x + (i - (count + 1) / 2) * 66 * s, y, 0, size)
			self:style("pf" .. i, "image-color", note.grade == "miss" and P.rose or look[1])
			self:style("pf" .. i, "transform", string.format("rotate(%ddeg)", look[2]))
			self:style("pb" .. i, "transform", string.format("rotate(%ddeg)%s", look[2],
				i == nextOne and " scale(1.2)" or " scale(1)"))
			self:style("pb" .. i, "image-color", i == nextOne and "#ffffff" or P.shade)
			self:style(id, "opacity", (note.grade and note.grade ~= "miss") and "0.3" or "1")
			self:text("pk" .. i, label(note.key, 46))
		else
			self:style("pn" .. i, "display", "none")
		end
	end
end

function RhythmUi:hide()
	self.document:Hide()
	self.front = false
	self.away = 0
end

-- The star's own motion, for the drum fights' lane and the ether combat's. It turns a step on every beat of
-- state.beat, and swells with state.bob and state.drums. section: there is something to press, so it is at
-- its place x, y (at scale s); otherwise it rests at state.rest, and jumps between the two over state.dt.
-- flare: nil, or { enemy, close, boost } while a note is due or just met
function RhythmUi:beatStar(state, x, y, s, section, flare)
	-- on round by a step a beat, at rest too: it draws back and slams home on the beat. It swells and shrinks with the bob
	local beat = math.floor(state.beat)
	local into = state.beat - beat
	local angle = (beat + Ease.beat(into, 0, 1)) % (360 / TURN) * TURN
	local bob = state.bob or 0
	local drums = state.drums
	local thud = drums and math.max(drums.kick, drums.snare * 0.7) or 0
	local pulse = 1 + 0.3 * bob + 0.18 * thud

	-- away: 0 at rest on the health bar, 1 at the lane's end
	local dt = state.dt or 0
	local flareId, starId = "flare" .. (self.suffix or ""), "star" .. (self.suffix or "")
	self.away = clamp(self.away + (section and dt or -dt) / LEAP, 0, 1)
	local a = self.away
	local rest = state.rest
	local sx, sy, along, long = x, y, 90, 1
	local k = (section and STAR or RESTING) * s * pulse
	if a > 0 and a < 1 then
		local from, to = rest, { x = x, y = y }
		if not section then
			from, to = to, rest
		end
		local u = section and a or 1 - a
		local dx, dy = to.x - from.x, to.y - from.y
		if u < CROUCH then
			-- gathered, leaning into the way it will go
			local g = math.sin(u / CROUCH * math.pi / 2)
			sx, sy = from.x, from.y
			along, long = math.deg(math.atan(dy, dx)), 1 - 0.4 * g
			k = (section and RESTING or STAR) * s
		else
			-- sprung: up in an arc and slammed into its place
			local v = (u - CROUCH) / (1 - CROUCH)
			local e = Ease.hit(v)
			local arc = math.sin(math.pi * v)
			sx, sy = from.x + dx * e, from.y + dy * e - arc * 130 * s
			local vy = dy - math.cos(math.pi * v) * math.pi * 130 * s
			along, long = math.deg(math.atan(vy, dx)), 1 + 1.3 * arc
			k = lerp(section and RESTING or STAR, section and STAR or RESTING, e) * s
		end
	else
		if a == 0 then
			sx, sy = rest.x, rest.y
			k = RESTING * s * pulse
		end
	end
	self:star(sx, sy, angle, k, along, long)
	-- self.colour: a star of one colour whatever happens (a rally line's)
	self:style(starId, "image-color",
		self.colour or (flare and (flare.enemy and P.rose or P.amber)) or (bob > 0.5 and P.text or P.sand))
	if flare and a >= 1 then
		self:place(flareId, x - 96, y - 96, -angle, s * STAR * (flare.close and 1.5 or 1.15) * (flare.boost or 1))
		self:style(flareId, "image-color", flare.enemy and P.rose or P.amber)
	else
		self:style(flareId, "display", "none")
	end
end

function RhythmUi:draw(state)
	self.speed = SPEED * (state.stretch or 1)
	-- over the battle HUD, which pulls itself to the front as a fight begins
	if not self.front then
		self.front = true
		self.document:Show()
		self.document:PullToFront()
	end
	local size = rmlui.contexts["default"].dimensions
	-- follows the screen up to 4K, so that the lane keeps to the same part of the picture
	local s = clamp(math.min(size.x / 1600, size.y / 900) * 1.06, 0.45, 2.6)
	-- the star's place: the lane it ends is centred
	local centre = state.centre
	local x = (centre and size.x * centre[1] or size.x / 2) - AHEAD * self.speed * s / 2
	local y = centre and size.y * centre[2] or size.y / 2
	local grade = state.grade and state.gradeAge < 0.5 and (state.defending and DEFENCE or GRADES)[state.grade]
	local lead = state.lead or 0
	local busy = #state.notes > 0 or grade

	local flare
	for _, note in ipairs(state.notes) do
		if not note.ghost and math.abs(note.away - lead) <= 0.075 then
			flare = { enemy = note.enemy, close = math.abs(note.away - lead) < 0.035 }
		end
	end
	local bob = state.bob or 0
	local drums = state.drums
	local thud = drums and math.max(drums.kick, drums.snare * 0.7) or 0
	self:beatStar(state, x, y, s, busy and true or false, flare)

	local any = #state.notes > 0
	if any then
		self:style("lane", "display", "block")
		self:style("lane", "width", math.floor(AHEAD * self.speed * s) .. "px")
		-- swells on every beat, more on the bar's first, and thins as it swings back
		-- and on every drum, more as the hype climbs
		local heat = drums and drums.heat or 0
		local thick = (3 + 6 * bob + (5 + 9 * heat) * thud) * s
		self:style("lane", "height", string.format("%.1fpx", thick))
		self:place("lane", x, y - thick / 2)
		self:style("lglow", "display", "block")
		self:style("lglow", "width", math.floor(AHEAD * self.speed * s) .. "px")
		self:style("lglow", "height", string.format("%dpx", math.floor(62 * s)))
		self:style("lglow", "opacity", string.format("%.2f", math.min(1, 0.04 + 0.22 * math.max(0, bob) ^ 2 + (0.12 + 0.25 * heat) * thud)))
		self:place("lglow", x, y - math.floor(62 * s) / 2)
	else
		self:style("lane", "display", "none")
		self:style("lglow", "display", "none")
	end
	for i = 1, TICKS do
		local away = any and state.ticks[i] and state.ticks[i] - lead
		if away and away >= 0 and away <= AHEAD then
			self:place("rt" .. i, x + away * self.speed * s, y - 11, 0, 1)
		else
			self:style("rt" .. i, "display", "none")
		end
	end
	self:flash(state.bursts or {}, drums, x, y, s, any)
	self:bursts(state.bursts or {}, x, y, s)
	local shown, holds = 0, 0
	for _, note in ipairs(state.notes) do
		local from = note.away - lead
		if note.hold and note.hold > 0 and holds < HOLDS and from <= AHEAD then
			holds = holds + 1
			local id = "rh" .. holds
			local a = math.max(0, from)
			self:style(id, "width", math.floor(math.max(0, math.min(AHEAD, from + note.hold) - a) * self.speed * s) .. "px")
			self:style(id, "height", math.floor(26 * s) .. "px")
			self:style(id, "background-color", (note.ghost and GHOST or LOOKS[note.key][1]) .. "a0")
			self:place(id, x + a * self.speed * s, y - 13 * s)
		end
	end
	for i = holds + 1, HOLDS do
		self:style("rh" .. i, "display", "none")
	end
	for _, note in ipairs(state.notes) do
		local away = note.away - lead
		if away <= math.min(AHEAD, note.sight or AHEAD) and shown < NOTES then
			shown = shown + 1
			local id = "rn" .. shown
			local due = math.abs(away) <= 0.075
			local look = LOOKS[note.key]
			-- a melee blow's keys spring out close to the face
			local pop = note.sight and note.sight < AHEAD and 1 + clamp((away - note.sight + 0.12) / 0.12, 0, 1) * 0.7 or 1
			local size = (due and not note.ghost and 1.2 or 1.0) * look[3] * pop * (note.ghost and 0.72 or 1)
			-- a held one stays in the star while its tail runs out
			self:place(id, x + (note.hold and math.max(0, away) or away) * self.speed * s, y, 0, s * size)
			self:style("rf" .. shown, "image-color", note.ghost and GHOST or look[1])
			-- the enemy's keys are rimmed in its colour
			self:style("rb" .. shown, "image-color", note.enemy and P.rose or P.shade)
			local turn = string.format("rotate(%ddeg)", look[2])
			self:style("rb" .. shown, "transform", turn .. (note.enemy and " scale(1.14)" or " scale(1)"))
			self:style("rf" .. shown, "transform", turn)
			self:text("rk" .. shown, label(note.key, 46))
		end
	end
	for i = shown + 1, NOTES do
		self:style("rn" .. i, "display", "none")
	end

	self:pattern(any and state.pattern or {}, x + AHEAD * self.speed * s / 2, y + 98 * s, s)

	if grade then
		self:text("grade", grade[1])
		self:style("grade", "color", grade[2])
		-- its box is scaled about its middle, so it is placed by that: above the star
		self:place("grade", x - 150, y - 100 * s - 35, -4, s * (1 + 0.35 * (1 - Ease.bang(state.gradeAge / 0.25))))
	else
		self:style("grade", "display", "none")
	end
end

return RhythmUi
