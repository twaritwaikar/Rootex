-- The rhythm combat HUD (ui/rhythm.rml, written by ui/gen_rhythm.py): across the middle of the picture,
-- keys slide along a lane into a stop-motion star which turns a step on every beat. A key is pressed as
-- it reaches the star, which flares. The lane fits the gap between the two fighters and is only drawn
-- while there is something to press or a grade to tell.
--
--   local ui = RhythmUi.create()
--   ui:draw{ beat, period, notes = { {away, key, band, blow, enemy} }, ticks = {away}, grade, gradeAge }
--   ui:hide()                     "away" is seconds until the press
local RhythmUi = {}
RhythmUi.__index = RhythmUi

local P = dofile("game/stealth/ui/palette.lua")

local NOTES, TICKS = 12, 6
local SPEED = 300 -- design pixels a second
local AHEAD = 1.7 -- seconds of the lane, centred: longer would lie over the enemy
local LABELS = { left = "A", up = "W", down = "S", right = "D", strike = "SPACE", defend = "Q/E" }
local GRADES = { perfect = { "PERFECT", P.amber }, good = { "GOOD", P.text }, miss = { "MISS", P.rose } }
-- The stop motion, at 12 frames a second from each beat: size, and how far of the turn
local FRAMES = { { 1.4, 0.55 }, { 1.2, 1.3 }, { 1.0, 0.95 } }
local TURN = 22.5
local STAR = 0.85 -- size of the star

-- A note's look by the band of its drum (1 low, 2 mid, 3 high): colour, turn of its face, size. Low is a
-- big square, mid a diamond, high a small diamond
local BANDS = { { P.amber, 45, 1.12 }, { P.snare, 0, 1.0 }, { P.cymbal, 0, 0.86 } }

local function clamp(x, a, b)
	return math.max(a, math.min(b, x))
end

function RhythmUi.create()
	local context = rmlui.contexts["default"]
	local document = context.documents["rhythm"] or context:LoadDocument("game/stealth/ui/rhythm.rml")
	document:Show()
	return setmetatable({ document = document, elements = {}, cache = {} }, RhythmUi)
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
	local grade = state.grade and state.gradeAge < 0.5 and GRADES[state.grade]
	local busy = #state.notes > 0 or grade

	local beat = math.floor(state.beat)
	local frame = math.floor((state.beat - beat) * state.period * 12)
	local step = FRAMES[math.min(frame + 1, #FRAMES)]
	local angle = (beat - 1 + step[2]) * TURN
	local flare
	for _, note in ipairs(state.notes) do
		if math.abs(note.away) <= 0.075 then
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
		self:place("flare", x - 96, y - 96, -angle, s * STAR * (math.abs(flare.away) < 0.035 and 1.5 or 1.15))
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
		local away = any and state.ticks[i]
		if away and away >= 0 and away <= AHEAD then
			self:place("rt" .. i, x + away * SPEED * s, y - 11, 0, 1)
		else
			self:style("rt" .. i, "display", "none")
		end
	end
	local shown = 0
	for _, note in ipairs(state.notes) do
		if note.away <= AHEAD and shown < NOTES then
			shown = shown + 1
			local id = "rn" .. shown
			local due = math.abs(note.away) <= 0.075
			local band = not note.enemy and BANDS[note.band]
			local size = (due and 1.2 or (note.blow and 1.0 or 0.85)) * (band and band[3] or 1)
			self:place(id, x + note.away * SPEED * s, y, 0, s * size)
			self:style("rf" .. shown, "image-color",
				note.enemy and P.rose or (band and band[1]) or (note.blow and P.amber or P.steel))
			local turn = string.format("rotate(%ddeg)", band and band[2] or 0)
			self:style("rb" .. shown, "transform", turn)
			self:style("rf" .. shown, "transform", turn)
			self:text("rk" .. shown, LABELS[note.key] or note.key)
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
