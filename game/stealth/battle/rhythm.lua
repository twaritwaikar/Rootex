-- Rhythm combat, the part which is only rules: the notes of each move, from patterns.lua, on the music's
-- beats, and how a press is graded. Pure Lua, used by rules.lua.
--
-- One lane. A move of the player's is a wind-up of keys, "up" W, "left" A, "down" S, "right" D, and then
-- its connect: "parry" (the left mouse button) on the beat its blow lands. An enemy's attack is parries
-- only, one on the beat each of its hits lands. Every note is on a beat.
--
-- A grid turns battle clock into beats and back:
--   grid:beatAt(clock) -> beat (a float; whole numbers are beats)
--   grid:timeOf(beat) -> clock
--   grid:hitOn(beat) -> the drum struck on a beat: 1 kick, 2 snare, 0 if the track names none, nil when
--                       nothing is struck there (optional)
--   grid:nextHit(clock) -> clock of the next hit of the music at or after it (optional)
--   grid:track() -> path of the music that plays (optional)
local Rhythm = {}

-- A press is perfect or good this close to its note (seconds). Further off, but within `reach`, it
-- spoils the note (so hammering keys does not pay)
Rhythm.PERFECT = 0.05
Rhythm.GOOD = 0.11
Rhythm.REACH = 0.2
-- Faster than this (seconds a beat) a pattern's beats are doubled, and a fake swing keeps this far ahead
local FASTEST = 0.36
local BLOW_GAP = 0.38
-- A move's first note waits up to this many beats for the drums to suit its keys
local SLACK = 2
-- The drum each key stands for (beatmaps.lua's bands): A the kick, S the snare
local DRUMS = { left = 1, down = 2 }

-- Every key there is
Rhythm.KEYS = { "up", "left", "down", "right" }

-- next to this file, wherever the tests are run from
local here = debug and debug.getinfo(1, "S").source:match("^@(.*[/\\])")

-- patterns.lua as it is on disk now
function Rhythm.load()
	return dofile((here or "game/stealth/battle/") .. "patterns.lua")
end

-- Used where no sheet is handed in
Rhythm.SHEET = Rhythm.load()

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

-- What one beat of patterns.lua is on the grid: two of its beats on a very fast track
local function stride(grid, beat)
	return period(grid, grid:timeOf(beat)) < FASTEST and 2 or 1
end

-- An entry of patterns.lua, or the one it has for the track that plays
local function forTrack(grid, entry)
	local path = grid.track and grid:track()
	if path and entry.tracks then
		path = path:gsub("\\", "/")
		for track, own in pairs(entry.tracks) do
			if path:sub(-#track) == track then
				return own
			end
		end
	end
	return entry
end

-- The key a fight that allows the first `limit` keys plays for `key`
function Rhythm.allowed(sheet, key, limit)
	for i = 1, limit or #sheet.keys do
		if sheet.keys[i] == key then
			return key
		end
	end
	return sheet.fold[key]
end

-- How well `notes` ({beat, key}) fall on the drums if beat 0 is `start`: a note on a drum hit counts one,
-- and one more if the hit is its key's own drum
local function fit(grid, start, step, notes)
	local score = 0
	for _, note in ipairs(notes) do
		local drum = grid:hitOn(start + note.beat * step)
		if drum then
			score = score + (DRUMS[note.key] == drum and 2 or 1)
		end
	end
	return score
end

-- The notes of a move chosen at `clock`: { {time, key}, ... }: its wind-up, then a "parry" for each of its
-- blows, as patterns.lua writes them. The first is at least `lead` seconds away, and up to SLACK beats
-- further if more of the keys then fall on their drums.
function Rhythm.notes(grid, id, clock, lead, limit, sheet)
	sheet = sheet or Rhythm.SHEET
	local move = forTrack(grid, sheet.moves[id] or sheet.moves.strike)
	local start = Rhythm.nextBeat(grid, clock + lead)
	local step = stride(grid, start)
	local keys = {}
	for i, note in ipairs(move.notes) do
		keys[i] = { beat = note.beat, key = Rhythm.allowed(sheet, note.key, limit) }
	end
	if grid.hitOn then
		local first, best = start, fit(grid, start, step, keys)
		for late = 1, SLACK do
			local score = fit(grid, first + late, step, keys) - late * 0.5
			if score > best then
				start, best = first + late, score
			end
		end
	end
	local notes = {}
	for _, note in ipairs(keys) do
		notes[#notes + 1] = { time = grid:timeOf(start + note.beat * step), key = note.key }
	end
	for _, beat in ipairs(move.connect) do
		notes[#notes + 1] = { time = grid:timeOf(start + beat * step), key = "parry" }
	end
	return notes
end

-- Enemy blows: the first on a beat no earlier than `first` seconds after `start` (data.lua), so that its
-- warning still fits, the others as many beats after it as patterns.lua says
function Rhythm.blows(grid, id, start, first, sheet)
	local attack = forTrack(grid, (sheet or Rhythm.SHEET).attacks[id])
	local beat = Rhythm.nextBeat(grid, start + first)
	local step = stride(grid, beat)
	local out = {}
	for i, offset in ipairs(attack.connect) do
		out[i] = grid:timeOf(beat + offset * step)
	end
	return out
end

-- The notes of an enemy attack begun at `start`: a "parry" where each of its hits lands.
-- { {time, key, gesture}, ... }
function Rhythm.attack(grid, id, start, first, sheet)
	local notes = {}
	for g, time in ipairs(Rhythm.blows(grid, id, start, first, sheet)) do
		notes[g] = { time = time, key = "parry", gesture = g }
	end
	return notes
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
