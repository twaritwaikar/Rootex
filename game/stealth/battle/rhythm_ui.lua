-- The rhythm combat HUD (ui/rhythm.rml, written by ui/gen_rhythm.py): across the middle of the picture,
-- keys (W A S D) slide along one lane into a stop-motion star which turns a step on every beat. A key is pressed as
-- it reaches the star, which flares. The lane fits the gap between the two fighters and is only drawn
-- while there is something to press or a grade to tell.
--
--   local ui = RhythmUi.create()
--   ui:draw{ beat, period, lead, notes = { {away, key, sight, blow, enemy} }, ticks = {away}, grade, gradeAge,
--            defending, bursts = { {key, grade, age} } }
--   ui:hide()                     "away" is seconds until the press
local RhythmUi = {}
RhythmUi.__index = RhythmUi

local P = dofile("game/stealth/ui/palette.lua")

local NOTES, TICKS = 20, 6
local BURSTS, SHARDS = 6, 8
local SPEED = 300 -- design pixels a second
local AHEAD = 1.7 -- seconds of the lane, centred: longer would lie over the enemy
local LETTERS = { left = "A", up = "W", down = "S", right = "D" }
-- On the pad the notes carry the face buttons
local FACES = { left = "x", up = "y", down = "a", right = "b" }
local Input = dofile("game/stealth/scripts/input.lua")
local GRADES = { perfect = { "PERFECT", P.amber }, good = { "GOOD", P.text }, miss = { "MISS", P.rose } }
local DEFENCE = { perfect = { "PARRY", P.amber }, good = { "DODGE", P.text }, miss = { "HIT", P.rose } }
-- The stop motion, at 12 frames a second from each beat: size, and how far of the turn
local FRAMES = { { 1.4, 0.55 }, { 1.2, 1.3 }, { 1.0, 0.95 } }
local TURN = 22.5
local STAR = 0.85 -- size of the star

-- A note's look by its key: colour, turn of its face, size. A is a big square, S a diamond, D a small
-- diamond and W a violet square
local LOOKS = { left = { P.amber, 45, 1.12 }, down = { P.snare, 0, 1.0 }, right = { P.cymbal, 0, 0.86 },
	up = { "#b678ff", 45, 1.0 } }
-- A key bursts as it is hit, a perfect one far more brightly: seconds, shards thrown and how far, and the size of
-- the flash and of the ring, in design pixels and as shares of their pictures
local BOOM = {
	good = { time = 0.2, shards = 4, reach = 62, flash = 0.62, ring = 1.5, core = 0 },
	perfect = { time = 0.34, shards = 8, reach = 112, flash = 1.35, ring = 2.6, core = 1.25 },
}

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
	return setmetatable({ document = document, elements = {}, cache = {} }, RhythmUi)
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

-- The bursts are under the keys in the document, so that the keys coming on stay in sight
function RhythmUi:bursts(list, x, y, s)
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
			local color = LOOKS[burst.key][1]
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
end

function RhythmUi:draw(state)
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
	local x, y = (size.x - AHEAD * SPEED * s) / 2, size.y / 2
	local grade = state.grade and state.gradeAge < 0.5 and (state.defending and DEFENCE or GRADES)[state.grade]
	local lead = state.lead or 0
	local busy = #state.notes > 0 or grade

	local beat = math.floor(state.beat)
	local frame = math.floor((state.beat - beat) * state.period * 12)
	local step = FRAMES[math.min(frame + 1, #FRAMES)]
	local angle = (beat - 1 + step[2]) * TURN
	local flare
	for _, note in ipairs(state.notes) do
		if math.abs(note.away - lead) <= 0.075 then
			flare = note
		end
	end
	local scale = step[1] * s * STAR
	if busy then
		self:place("starback", x - 64, y - 64, angle, scale * 1.18)
		self:place("star", x - 64, y - 64, angle, scale)
		self:style("star", "image-color",
			flare and (flare.enemy and P.rose or P.amber) or (step[1] > 1 and P.text or P.sand))
	else
		self:style("starback", "display", "none")
		self:style("star", "display", "none")
	end
	if flare then
		self:place("flare", x - 96, y - 96, -angle, s * STAR * (math.abs(flare.away - lead) < 0.035 and 1.5 or 1.15))
		self:style("flare", "image-color", flare.enemy and P.rose or P.amber)
	else
		self:style("flare", "display", "none")
	end

	local any = #state.notes > 0
	if any then
		self:style("lane", "display", "block")
		self:style("lane", "width", math.floor(AHEAD * SPEED * s) .. "px")
		self:style("lane", "height", "3px")
		self:place("lane", x, y - 1)
	else
		self:style("lane", "display", "none")
	end
	for i = 1, TICKS do
		local away = any and state.ticks[i] and state.ticks[i] - lead
		if away and away >= 0 and away <= AHEAD then
			self:place("rt" .. i, x + away * SPEED * s, y - 11, 0, 1)
		else
			self:style("rt" .. i, "display", "none")
		end
	end
	self:bursts(state.bursts or {}, x, y, s)
	local shown = 0
	for _, note in ipairs(state.notes) do
		local away = note.away - lead
		if away <= math.min(AHEAD, note.sight or AHEAD) and shown < NOTES then
			shown = shown + 1
			local id = "rn" .. shown
			local due = math.abs(away) <= 0.075
			local look = LOOKS[note.key]
			-- a melee blow's keys spring out close to the face
			local pop = note.sight and note.sight < AHEAD and 1 + clamp((away - note.sight + 0.12) / 0.12, 0, 1) * 0.7 or 1
			local size = (due and 1.2 or (note.blow and 1.0 or 0.85)) * look[3] * pop
			self:place(id, x + away * SPEED * s, y, 0, s * size)
			self:style("rf" .. shown, "image-color", look[1])
			-- the enemy's keys are rimmed in its colour
			self:style("rb" .. shown, "image-color", note.enemy and P.rose or P.shade)
			local turn = string.format("rotate(%ddeg)", look[2])
			self:style("rb" .. shown, "transform", turn .. (note.enemy and " scale(1.14)" or " scale(1)"))
			self:style("rf" .. shown, "transform", turn)
			self:text("rk" .. shown,
				Input.device == "pad" and Input.glyph(FACES[note.key], 46) or LETTERS[note.key])
		end
	end
	for i = shown + 1, NOTES do
		self:style("rn" .. i, "display", "none")
	end

	if grade then
		self:text("grade", grade[1])
		self:style("grade", "color", grade[2])
		-- its box is scaled about its middle, so it is placed by that: above the star
		self:place("grade", x - 150, y - 100 * s - 35, -4, s * (state.gradeAge < 0.09 and 1.35 or 1))
	else
		self:style("grade", "display", "none")
	end
end

return RhythmUi
