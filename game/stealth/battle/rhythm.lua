-- Rhythm combat, the part which is only rules: the key pattern of each move, where on the music's
-- beats the notes fall, and how a press is graded. Pure Lua, used by rules.lua.
--
-- One lane. A move of the player's is a wind-up of keys, "up" W, "left" A, "down" S, "right" D, and then
-- its connect: "parry" (the left mouse button) on the beat its blow lands. An enemy's attack is parries
-- only, one on the beat each of its hits lands. Every note is on a beat.
--
-- A grid turns battle clock into beats and back:
--   grid:beatAt(clock) -> beat (a float; whole numbers are beats)
--   grid:timeOf(beat) -> clock
--   grid:hitOn(beat) -> the drum struck on a beat: 1 low (kick), 2 mid (snare), 3 high (cymbals), 0 if
--                       the track says none, nil when nothing is struck there (optional)
--   grid:inBar(beat) -> 0 to 3, 0 the bar's first beat (optional)
--   grid:nextHit(clock) -> clock of the next hit of the music at or after it (optional)
local Rhythm = {}

-- A press is perfect or good this close to its note (seconds). Further off, but within `reach`, it
-- spoils the note (so hammering keys does not pay)
Rhythm.PERFECT = 0.05
Rhythm.GOOD = 0.11
Rhythm.REACH = 0.2
-- Faster than this (seconds a beat) notes come on every other beat, and a fake swing keeps this far ahead
local FASTEST = 0.36
local BLOW_GAP = 0.38
-- Beats between two connects, so that each swing is seen to land
local CONNECTS = 2

-- The keys of the drums, low to high; the bar's first beat is W
Rhythm.BAND_KEYS = { "left", "down", "right" }
-- Every key there is
Rhythm.KEYS = { "up", "left", "down", "right" }

-- The keys of each skill's wind-up: how many, and what they are where the music doesn't say
Rhythm.PATTERNS = {
	strike = { "left", "down" },
	ambush = { "right", "left" },
	veil = { "down", "down", "up" },
	blood_thorn = { "left", "right", "up" },
	umbral_fang = { "up", "left", "down", "right", "left" },
	snuff = { "right", "up", "left", "down", "right" },
	eclipse = { "up", "down", "left", "right", "up", "down", "left", "right", "up" },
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

-- Whole beats between two notes at least
local function stride(grid, beat)
	return period(grid, grid:timeOf(beat)) < FASTEST and 2 or 1
end

-- The notes of a move chosen at `clock`: { {time, key}, ... }: its wind-up, then a "parry" for each of its
-- `blows`. The first is at least `lead` seconds away. A beat with nothing struck is let go by (one at
-- most, so that a pattern holds together); a key is that of the drum struck.
function Rhythm.notes(grid, id, clock, lead, blows)
	local pattern = Rhythm.PATTERNS[id] or Rhythm.PATTERNS.strike
	local beat = Rhythm.nextBeat(grid, clock + lead)
	local step = stride(grid, beat)
	local notes = {}
	for i, key in ipairs(pattern) do
		local band
		if grid.hitOn then
			band = grid:hitOn(beat)
			if not band and i > 1 then
				beat = beat + step
				band = grid:hitOn(beat)
			end
			key = grid:inBar(beat) == 0 and "up" or Rhythm.BAND_KEYS[band] or key
		end
		notes[#notes + 1] = { time = grid:timeOf(beat), key = key }
		beat = beat + step
	end
	for i = 1, blows or 1 do
		notes[#notes + 1] = { time = grid:timeOf(beat), key = "parry" }
		beat = beat + CONNECTS * step
	end
	return notes
end

-- The notes of an enemy attack begun at `start`: a "parry" where each of its hits lands.
-- { {time, key, gesture}, ... }
function Rhythm.attack(grid, start, times)
	local notes = {}
	for g, time in ipairs(Rhythm.blows(grid, start, times)) do
		notes[g] = { time = time, key = "parry", gesture = g }
	end
	return notes
end

-- Enemy blows: `times` seconds after `start` as in data.lua, moved onto beats. The first is never earlier
-- than written, so its warning still fits; the gaps keep their shape, of CONNECTS beats at least.
function Rhythm.blows(grid, start, times)
	local beat = Rhythm.nextBeat(grid, start + times[1])
	local seconds = period(grid, grid:timeOf(beat))
	local closest = CONNECTS * stride(grid, beat)
	local out = { grid:timeOf(beat) }
	for i = 2, #times do
		beat = beat + math.max(closest, math.floor((times[i] - times[i - 1]) / seconds + 0.5))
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

-- The note a press is for: the nearest not yet judged and within reach. Returns it and how far off the
-- press is
function Rhythm.aimed(notes, time, scale)
	local note, best
	for _, other in ipairs(notes) do
		local off = math.abs(time - other.time)
		if not other.grade and off <= Rhythm.REACH * scale and (not best or off < best) then
			note, best = other, off
		end
	end
	return note, best
end

-- Judges a press of `key` (a key, or "parry") in the player's own move at `time`. Returns the note it was
-- spent on (now with .grade) or nil. scale widens the windows (Veil).
function Rhythm.press(notes, key, time, scale)
	scale = scale or 1
	local note, best = Rhythm.aimed(notes, time, scale)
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

-- Judges a parry against an enemy's notes. Inside windows.parry it parries ("perfect"); further off but
-- inside the wider windows.dodge the blow is only got clear of ("good"); either { early, late } in seconds.
-- Anything else near a note spoils it. Returns that note or nil.
function Rhythm.defend(notes, time, windows, scale)
	scale = scale or 1
	local note = Rhythm.aimed(notes, time, scale)
	if not note then
		return nil
	end
	note.off = time - note.time
	local function inside(window)
		return note.off >= -window.early * scale and note.off <= window.late * scale
	end
	note.grade = inside(windows.parry) and "perfect" or inside(windows.dodge) and "good" or "miss"
	return note
end

-- The share of a move's notes[1..upTo] which were hit, which its damage is multiplied by. Also whether every one was perfect, and how many were hit.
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
	return hit / upTo, perfects == upTo, hit
end

return Rhythm
