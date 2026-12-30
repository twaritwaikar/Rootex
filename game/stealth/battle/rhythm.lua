-- Rhythm combat, the part which is only rules: the key pattern of each move, where on the music's
-- beats moves and enemy blows fall, and how a press is graded. Pure Lua, used by rules.lua.
--
-- A grid turns battle clock into beats and back:
--   grid:beatAt(clock) -> beat (a float; whole numbers are beats)
--   grid:timeOf(beat) -> clock
--   grid:nextHit(clock) -> clock of the next hit of the music at or after it, and its band: 1 low (kick),
--                          2 mid (snare), 3 high (cymbals) (optional)
-- With hits, notes and blows are put on them, and a note's key is that of its band: the player plays the
-- drums of the track.
local Rhythm = {}

-- A press is perfect or good this close to its note (seconds). Further off, but within `reach`, it
-- spoils the note (so hammering keys does not pay)
Rhythm.PERFECT = 0.05
Rhythm.GOOD = 0.11
Rhythm.REACH = 0.2
-- What a blow is multiplied by: the worst, and what flawless notes add to it
Rhythm.FLOOR, Rhythm.SPAN = 0.6, 0.65
local WORTH = { perfect = 1, good = 0.6, miss = 0 }
-- Faster than this (seconds a beat) a pattern is played at half time, and enemy blows get wider apart
local FASTEST = 0.36
local BLOW_GAP = 0.38
-- Two hits of the music this close (seconds) are one to the hands
local APART = 0.3

-- Keys: "left" A, "up" W, "down" S, "right" D, "strike" SPACE. Times are beats from the first note.
-- The last `hits` notes of a skill are its blows. Dearer moves ask for more.
local function pattern(...)
	local notes = {}
	for i = 1, select("#", ...), 2 do
		notes[#notes + 1] = { beat = select(i, ...), key = select(i + 1, ...) }
	end
	return notes
end

-- The key of each band, left to right as low to high: A, S, D
Rhythm.BAND_KEYS = { "left", "down", "right" }

-- How many notes a move has, and the keys and beats it takes on a grid without hits
Rhythm.PATTERNS = {
	strike = pattern(0, "left", 1, "strike"),
	ambush = pattern(0, "right", 1, "strike"),
	veil = pattern(0, "down", 1, "down", 2, "up"),
	blood_thorn = pattern(0, "left", 0.5, "right", 1, "left", 2, "right"),
	umbral_fang = pattern(0, "up", 1, "left", 1.5, "down", 2, "right", 3, "strike"),
	snuff = pattern(0, "right", 0.5, "up", 1.5, "left", 2, "down", 2.5, "strike"),
	eclipse = pattern(0, "up", 1, "up", 1.5, "left", 2, "right", 2.5, "left", 3, "right", 3.5, "down", 4, "strike"),
}

local function period(grid, clock)
	local beat = math.floor(grid:beatAt(clock))
	return grid:timeOf(beat + 1) - grid:timeOf(beat)
end

-- The first beat (or multiple of `step` beats) at or after `clock`
function Rhythm.nextBeat(grid, clock, step)
	step = step or 1
	return math.ceil(grid:beatAt(clock) / step - 1e-4) * step
end

-- The next hit at or after `clock`, or the next beat on a grid without hits
function Rhythm.nextHit(grid, clock)
	if grid.nextHit then
		return (grid:nextHit(clock))
	end
	return grid:timeOf(Rhythm.nextBeat(grid, clock))
end

-- The notes of a move chosen at `clock`: { {time, key}, ... }. The first is at least `lead` seconds
-- away. With hits, note n is on the nth hit from there, with the key of its band; without, keys and
-- beats are the pattern's.
function Rhythm.notes(grid, id, clock, lead)
	local keys = Rhythm.PATTERNS[id] or Rhythm.PATTERNS.strike
	if grid.nextHit then
		local notes, time, band = {}, grid:nextHit(clock + lead)
		for i, note in ipairs(keys) do
			notes[i] = { time = time, key = Rhythm.BAND_KEYS[band] or note.key, band = band }
			time, band = grid:nextHit(time + APART)
		end
		return notes
	end
	local first = Rhythm.nextBeat(grid, clock + lead)
	local unit = period(grid, grid:timeOf(first)) < FASTEST and 2 or 1
	local notes = {}
	for i, note in ipairs(keys) do
		notes[i] = { time = grid:timeOf(first + note.beat * unit), key = note.key }
	end
	return notes
end

-- Enemy blows: `times` seconds after `start` as in data.lua, moved onto beats and half beats. The
-- first is never earlier than written, so its warning still fits; the gaps keep their shape.
function Rhythm.blows(grid, start, times)
	if grid.nextHit then
		local out = { Rhythm.nextHit(grid, start + times[1]) }
		for i = 2, #times do
			-- about the written gap, to the nearest hit not much sooner
			local gap = math.max(APART, times[i] - times[i - 1] - 0.15)
			out[i] = Rhythm.nextHit(grid, out[i - 1] + gap)
		end
		return out
	end
	local beat = Rhythm.nextBeat(grid, start + times[1])
	local seconds = period(grid, grid:timeOf(beat))
	local closest = math.ceil(BLOW_GAP / seconds * 2) / 2
	local out = { grid:timeOf(beat) }
	for i = 2, #times do
		local gap = math.floor((times[i] - times[i - 1]) / seconds * 2 + 0.5) / 2
		beat = beat + math.max(closest, gap)
		out[i] = grid:timeOf(beat)
	end
	return out
end

-- A fake swing peaks on a beat or half beat, well before the first real blow
function Rhythm.feint(grid, start, time, firstBlow)
	if grid.nextHit then
		local hit = Rhythm.nextHit(grid, start + time)
		if hit <= firstBlow - BLOW_GAP then
			return hit
		end
	end
	local beat = Rhythm.nextBeat(grid, start + time, 0.5)
	local last = grid:beatAt(firstBlow) - math.ceil(BLOW_GAP / period(grid, firstBlow) * 2) / 2
	return grid:timeOf(math.min(beat, math.floor(last * 2 + 0.5) / 2))
end

-- Judges a press of `key` at `time`. Returns the note it was spent on (now with .grade) or nil.
function Rhythm.press(notes, key, time)
	local note, best
	for _, other in ipairs(notes) do
		local off = math.abs(time - other.time)
		if not other.grade and off <= Rhythm.REACH and (not best or off < best) then
			note, best = other, off
		end
	end
	if not note then
		return nil
	end
	note.off = time - note.time
	if key ~= note.key or best > Rhythm.GOOD then
		note.grade = "miss"
	else
		note.grade = best <= Rhythm.PERFECT and "perfect" or "good"
	end
	return note
end

-- What the blow made by notes[from..to] is multiplied by, and whether every one was perfect
function Rhythm.score(notes, from, to)
	local total, flawless = 0, true
	for i = from, to do
		total = total + (WORTH[notes[i].grade] or 0)
		flawless = flawless and notes[i].grade == "perfect"
	end
	return Rhythm.FLOOR + Rhythm.SPAN * total / (to - from + 1), flawless
end

return Rhythm
