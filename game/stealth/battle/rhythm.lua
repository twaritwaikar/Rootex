-- Rhythm combat, the part which is only rules: the notes of each move and when they fall, and how a press
-- is graded. Pure Lua, used by rules.lua.
--
-- One lane. A move of the player's is a wind-up of keys, "up" W, "left" A, "down" S, "right" D, and then
-- its connect: "parry" (the left mouse button) as its blow lands. An enemy's attack is parries only, one
-- as each of its hits lands.
--
-- Every note is on a drum hit of the music that plays (beatmaps.lua), and its key is that drum's: A the
-- kick, S the snare, D another drum. patterns.lua says how many notes a move has and where it rests; the
-- drums say when they come. Where the drums rest, the fight waits for them. Only without drums at all (no
-- music, or a track with none) are the notes put on the beat, with the keys as patterns.lua writes them.
--
-- A grid turns battle clock into beats and back:
--   grid:beatAt(clock) -> beat (a float; whole numbers are beats)
--   grid:timeOf(beat) -> clock
--   grid:nextHit(clock) -> clock of the next drum hit at or after it and its drum (1 kick, 2 snare, 3 other,
--                          nil where the track names none) (optional)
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
-- Notes are never closer than this, nor the blows of an enemy than BLOWS (seconds)
local GAP, BLOWS = 0.3, 0.76
-- A phrase is whole if the drums leave no gap this many beats longer than the pattern's own
local BREAK = 2.5
local SOON = 1.5
-- The key of each drum
local KEY_OF = { "left", "down", "right" }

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

-- The drum hits from `clock` on, as far as asked for
local function hitsFrom(grid, clock)
	local found, after = {}, clock
	return function(i)
		while #found < i do
			local time, drum = grid:nextHit(after)
			found[#found + 1] = { time = time, drum = drum }
			after = time + 0.01
		end
		return found[i]
	end
end

-- The drum hits for a phrase whose notes are `offsets` beats into it (the first 0), the first no earlier
-- than `clock`: each the next hit of the drums after the one before, except that a rest of the pattern (two
-- beats or more) is kept. The first start within SOON seconds of the drums from which they go on unbroken is
-- taken, or failing that one with a longer break in it, so that the fight never waits much longer than the
-- drums rest. `apart`: the least between two notes, and after the first `winding` of them two blows are
-- BLOWS apart
local function onDrums(grid, offsets, clock, apart, winding)
	local hit = hitsFrom(grid, clock)
	for _, allowed in ipairs({ BREAK, 2 * BREAK, 4 * BREAK, 1000 }) do
		local first = 1
		while hit(first).time <= hit(1).time + SOON do
			local out, at = { hit(first) }, first
			for n = 2, #offsets do
				local last = out[n - 1]
				local beats, one = offsets[n] - offsets[n - 1], period(grid, last.time)
				local least = last.time
					+ math.max(n > (winding or #offsets) + 1 and BLOWS or apart, beats >= 2 and (beats - 0.5) * one or 0)
				repeat
					at = at + 1
				until hit(at).time >= least - 1e-4
				if hit(at).time - last.time > (math.max(beats, 1) + allowed) * one then
					break
				end
				out[n] = hit(at)
			end
			if #out == #offsets then
				return out
			end
			first = first + 1
		end
	end
end

-- Whether the music that plays has drums to follow: a track with hits, not the plain beat
local function drummed(grid)
	if not grid.nextHit then
		return false
	end
	return not grid.drummed or grid:drummed()
end

-- The notes of a move chosen at `clock`: { {time, key}, ... }: its wind-up, then a "parry" for each of its
-- blows. The first is at least `lead` seconds away.
function Rhythm.notes(grid, id, clock, lead, limit, sheet)
	sheet = sheet or Rhythm.SHEET
	local move = forTrack(grid, sheet.moves[id] or sheet.moves.strike)
	local offsets, keys = {}, {}
	for i, note in ipairs(move.notes) do
		offsets[i], keys[i] = note.beat, note.key
	end
	for _, beat in ipairs(move.connect) do
		offsets[#offsets + 1], keys[#keys + 1] = beat, "parry"
	end
	local first = offsets[1]
	for i = 1, #offsets do
		offsets[i] = offsets[i] - first
	end
	local struck = drummed(grid) and onDrums(grid, offsets, clock + lead, GAP, #move.notes)
	local start, step
	if not struck then
		start = Rhythm.nextBeat(grid, clock + lead)
		step = stride(grid, start)
	end
	local notes = {}
	for i, key in ipairs(keys) do
		local time, drum
		if struck then
			time, drum = struck[i].time, struck[i].drum
		else
			time = grid:timeOf(start + (offsets[i] + first) * step)
		end
		if key ~= "parry" then
			key = Rhythm.allowed(sheet, drum and KEY_OF[drum] or key, limit)
		end
		notes[i] = { time = time, key = key }
	end
	return notes
end

-- Enemy blows: the first no earlier than `first` seconds after `start` (data.lua), so that its warning
-- still fits, the others about as many beats after it as patterns.lua says
function Rhythm.blows(grid, id, start, first, sheet)
	local attack = forTrack(grid, (sheet or Rhythm.SHEET).attacks[id])
	local out = {}
	local struck = drummed(grid) and onDrums(grid, attack.connect, start + first, BLOWS)
	if struck then
		for i, hit in ipairs(struck) do
			out[i] = hit.time
		end
		return out
	end
	local beat = Rhythm.nextBeat(grid, start + first)
	local step = stride(grid, beat)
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

-- `n` drum hits running from `from`, at least `apart` seconds from one to the next and, if such a run is near,
-- none further than `most` (an enemy's counter). Without drums, half beats
function Rhythm.volley(grid, from, n, apart, most)
	if not drummed(grid) then
		local beat = Rhythm.nextBeat(grid, from)
		local step = period(grid, grid:timeOf(beat)) / 2 >= apart and 0.5 or 1
		local out = {}
		for i = 1, n do
			out[i] = grid:timeOf(beat + (i - 1) * step)
		end
		return out
	end
	local best, widest
	for _ = 1, 32 do
		local out, wide = { Rhythm.nextHit(grid, from) }, 0
		for i = 2, n do
			out[i] = Rhythm.nextHit(grid, out[i - 1] + apart)
			wide = math.max(wide, out[i] - out[i - 1])
		end
		if not widest or wide < widest then
			best, widest = out, wide
		end
		-- not worth a long wait
		if wide <= most or out[1] - best[1] > 4 then
			break
		end
		from = out[1] + 0.01
	end
	return best
end

-- A fake swing peaks on a beat or half beat, well before the first real blow
function Rhythm.feint(grid, start, time, firstBlow)
	if drummed(grid) then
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
