-- Rhythm combat, the part which is only rules: the key pattern of each move, where on the music's
-- beats the notes fall, and how a press is graded. Pure Lua, used by rules.lua.
--
-- Four keys, on one lane: "up" W, "left" A, "down" S, "right" D. A skill's keys are its pattern
-- here; an enemy attack's are in data.lua.
--
-- A grid turns battle clock into beats and back:
--   grid:beatAt(clock) -> beat (a float; whole numbers are beats)
--   grid:timeOf(beat) -> clock
--   grid:nextHit(clock) -> clock of the next hit of the music at or after it (optional)
--   grid:nextOnset(clock) -> the same among every drum hit heard, down to sixteenths (optional)
-- With onsets, the keys are put on them, as close together as the move's `gap` allows: the music's own
-- rhythm, rolls and syncopation included.
local Rhythm = {}

-- A press is perfect or good this close to its note (seconds). Further off, but within `reach`, it
-- spoils the note (so hammering keys does not pay)
Rhythm.PERFECT = 0.05
Rhythm.GOOD = 0.11
Rhythm.REACH = 0.2
-- What flawless timing is worth: the damage of a move is multiplied by this for every perfect note
Rhythm.PERFECT_BONUS = 1.2
-- Faster than this (seconds a beat) a pattern is played at half time, and enemy blows get wider apart
local FASTEST = 0.36
local BLOW_GAP = 0.38
-- Two hits of the music this close (seconds) are one to the hands, where only the sparse hits are known
local APART = 0.3
-- Keys closer than QUICK come in rolls of at most ROLL, then one is let go by. Closer than ALTERNATE they
-- are never the same key twice
local QUICK, ROLL, ALTERNATE, REST = 0.14, 3, 0.17, 0.18
local OTHER = { left = "right", right = "left", up = "down", down = "up" }
-- A key meant for the second nearest note is taken for it this close (seconds)
local CROWDED = 0.11

-- Times are beats from the first note. The last `hits` notes of a skill are its blows. Dearer moves
-- ask for more.
local function pattern(...)
	local notes = {}
	for i = 1, select("#", ...), 2 do
		notes[#notes + 1] = { beat = select(i, ...), key = select(i + 1, ...) }
	end
	return notes
end

-- Every key there is
Rhythm.KEYS = { "up", "left", "down", "right" }

-- The keys of each skill, and the beats they take on a grid without hits
Rhythm.PATTERNS = {
	strike = pattern(0, "left", 0.5, "up", 1.5, "right"),
	ambush = pattern(0, "up", 0.5, "left", 1.5, "right"),
	veil = pattern(0, "down", 1, "down", 1.5, "left", 2.5, "up"),
	blood_thorn = pattern(0, "left", 0.5, "right", 1, "up", 1.5, "left", 2.5, "right"),
	umbral_fang = pattern(0, "up", 1, "left", 1.5, "down", 2, "right", 2.5, "left", 3.5, "up"),
	snuff = pattern(0, "right", 0.5, "up", 1, "right", 2, "left", 2.5, "down", 3, "up"),
	eclipse = pattern(0, "up", 0.5, "up", 1.5, "left", 2, "right", 2.5, "left", 3, "right", 3.5, "down", 4, "down",
		5, "up"),
}
-- The longer patterns of a dense grid: keys in order, and the closest they come (seconds)
Rhythm.DENSE = {
	strike = { gap = 0.17, "left", "up", "right", "left" },
	ambush = { gap = 0.15, "up", "left", "right", "down" },
	veil = { gap = 0.18, "down", "down", "left", "up", "right" },
	blood_thorn = { gap = 0.14, "left", "right", "up", "left", "right", "down", "up" },
	umbral_fang = { gap = 0.13, "up", "left", "down", "right", "left", "right", "up", "down" },
	snuff = { gap = 0.13, "right", "up", "right", "left", "down", "up", "down", "right" },
	eclipse = { gap = 0.1, "up", "down", "up", "left", "right", "left", "right", "down", "up", "down", "left",
		"right", "down", "up" },
}

-- Puts keys on the grid's onsets one after the other: place(at, key, ...) -> the note, at the first onset
-- from `at` on which the hands can follow the last one
local function placer(grid, gap)
	local last, lastKey, run = nil, nil, 0
	return function(at, key, gesture)
		if last then
			at = math.max(at, last + (run >= ROLL and math.max(gap, REST) or gap))
		end
		local time = grid:nextOnset(at)
		if last and time - last < ALTERNATE and key == lastKey then
			key = OTHER[key]
		end
		run = last and time - last < QUICK and run + 1 or 0
		last, lastKey = time, key
		return { time = time, key = key, gesture = gesture }
	end
end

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
-- away. With hits, note n is on the nth hit from there; without, on the pattern's beats.
function Rhythm.notes(grid, id, clock, lead)
	local keys = Rhythm.PATTERNS[id] or Rhythm.PATTERNS.strike
	local notes = {}
	if grid.nextOnset then
		local dense = Rhythm.DENSE[id] or Rhythm.DENSE.strike
		local place = placer(grid, dense.gap)
		for i, key in ipairs(dense) do
			notes[i] = place(clock + lead, key)
		end
		return notes
	end
	if grid.nextHit then
		local time = grid:nextHit(clock + lead)
		for i, note in ipairs(keys) do
			notes[i] = { time = time, key = note.key }
			time = grid:nextHit(time + APART)
		end
		return notes
	end
	local first = Rhythm.nextBeat(grid, clock + lead)
	local unit = period(grid, grid:timeOf(first)) < FASTEST and 2 or 1
	for i, note in ipairs(keys) do
		notes[i] = { time = grid:timeOf(first + note.beat * unit), key = note.key }
	end
	return notes
end

-- The notes of an enemy attack begun at `start`: each of its gestures (times as in data.lua) spawns
-- its keys on successive hits of the music. { {time, key, gesture}, ... }
function Rhythm.attack(grid, start, times, keys, gap)
	local starts = Rhythm.blows(grid, start, times)
	local notes, last = {}, nil
	if grid.nextOnset then
		local place = placer(grid, gap or 0.18)
		for g, group in ipairs(keys) do
			for i, key in ipairs(group) do
				-- a gesture starts no sooner than its blow
				notes[#notes + 1] = place(i == 1 and starts[g] or 0, key, g)
			end
		end
		return notes
	end
	for g, group in ipairs(keys) do
		local time = starts[g]
		for i, key in ipairs(group) do
			if last and (i > 1 or time < last + APART) then
				time = Rhythm.nextHit(grid, math.max(time, last + APART))
			end
			notes[#notes + 1] = { time = time, key = key, gesture = g }
			last = time
		end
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

-- The note a press is for: the nearest not yet judged and within reach, or, where they crowd, the next
-- nearest if the key is its own and it is close too. Returns it and how far off the press is
function Rhythm.aimed(notes, key, time, scale)
	local note, best, own, ownOff
	for _, other in ipairs(notes) do
		local off = math.abs(time - other.time)
		if not other.grade and off <= Rhythm.REACH * scale then
			if not best or off < best then
				note, best = other, off
			end
			if other.key == key and off <= CROWDED * scale and (not ownOff or off < ownOff) then
				own, ownOff = other, off
			end
		end
	end
	if own then
		return own, ownOff
	end
	return note, best
end

-- Judges a press of `key` at `time`. Returns the note it was spent on (now with .grade) or nil.
-- scale widens the windows (Veil).
function Rhythm.press(notes, key, time, scale)
	scale = scale or 1
	local note, best = Rhythm.aimed(notes, key, time, scale)
	if not note then
		return nil
	end
	note.off = time - note.time
	if key ~= note.key or best > Rhythm.GOOD * scale then
		note.grade = "miss"
	else
		note.grade = best <= Rhythm.PERFECT * scale and "perfect" or "good"
	end
	return note
end

-- Judges a press against an enemy's notes: `key` is a key, or "parry" for the parry button. The key of the
-- nearest note dodges it ("good") inside windows.dodge, the parry button parries it ("perfect") inside the
-- tighter windows.parry; either { early, late } in seconds. A wrong or mistimed press near a note spoils it.
-- Returns that note or nil.
function Rhythm.defend(notes, key, time, windows, scale)
	scale = scale or 1
	local note = Rhythm.aimed(notes, key, time, scale)
	if not note then
		return nil
	end
	note.off = time - note.time
	local window = (key == "parry" and windows.parry) or (key == note.key and windows.dodge)
	if window and note.off >= -window.early * scale and note.off <= window.late * scale then
		note.grade = key == "parry" and "perfect" or "good"
	else
		note.grade = "miss"
	end
	return note
end

-- What a move's full damage is multiplied by, for its notes[1..upTo]: the share of keys hit, and the
-- bonus compounded for every perfect one. Also whether every one was perfect, and how many were hit.
function Rhythm.score(notes, upTo)
	local hit, perfects = 0, 0
	for i = 1, upTo do
		local grade = notes[i].grade
		if grade == "perfect" then
			hit, perfects = hit + 1, perfects + 1
		elseif grade == "good" then
			hit = hit + 1
		end
	end
	return hit / upTo * Rhythm.PERFECT_BONUS ^ perfects, perfects == upTo, hit
end

return Rhythm
