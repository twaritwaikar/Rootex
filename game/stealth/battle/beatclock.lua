-- Where the music is, and its beats. Reads the playback position of the track that is playing and
-- smooths the steps in which the sound device reports it; without a track (or a sound device) it runs
-- on the frame clock. Beat times come from beatmaps.lua (tools/gen_beatmaps.py).
--
--   local clock = BeatClock.create(maps)
--   local passed = clock:tick(component)     -- every frame; seconds of music since the last call
--   clock.position                           -- seconds of music, counted on across loops
--   clock:beatAt(position), clock:timeOf(beat), clock:period(position)
local BeatClock = {}
BeatClock.__index = BeatClock

-- Used for a track without a beat map
local PLAIN = { duration = 2, beats = { 0, 0.5, 1, 1.5 } }
-- Further off than this (seconds) the smoothed clock jumps to the music
local SNAP = 0.08

function BeatClock.create(maps)
	return setmetatable({ maps = maps or {}, map = PLAIN, position = 0 }, BeatClock)
end

-- The map of a path as the component tells it, which may be absolute
function BeatClock:mapFor(path)
	path = path:gsub("\\", "/")
	for key, map in pairs(self.maps) do
		if path:sub(-#key) == key then
			return map
		end
	end
	return PLAIN
end

function BeatClock:tick(component, now)
	now = now or os.clock()
	local passed = self.last and math.max(0, now - self.last) or 0
	self.last = now
	local raw, path
	if component and component:isPlaying() then
		raw, path = component:getPlaybackPosition(), component:getAudioPath()
	end
	if not raw or raw < 0 then
		self.position = self.position + passed
		return passed
	end
	if path ~= self.path then
		self.path, self.map = path, self:mapFor(path)
		self.position, self.raw = raw, raw
		return passed
	end
	-- the track was started over: nothing that was scheduled can follow it
	if raw < self.raw - 1 then
		self.position, self.raw = raw, raw
		return passed
	end
	self.raw = raw
	local before = self.position
	local position = before + passed
	local error = raw - position
	if math.abs(error) > SNAP then
		position = raw
	else
		position = math.max(before, position + error * 0.08)
	end
	self.position = position
	return math.max(0, position - before)
end

-- Start of beat i (0 based, inside one round of the track)
local function beatTime(map, i)
	local beats = map.beats
	if i < #beats then
		return beats[i + 1]
	end
	return map.duration + beats[1]
end

function BeatClock:beatAt(position)
	local map = self.map
	local beats, duration = map.beats, map.duration
	local round = math.floor(position / duration)
	local inside = position - round * duration
	if inside < beats[1] then
		round, inside = round - 1, inside + duration
	end
	local low, high = 1, #beats
	while low < high do
		local mid = math.floor((low + high + 1) / 2)
		if beats[mid] <= inside then
			low = mid
		else
			high = mid - 1
		end
	end
	local from, to = beats[low], beatTime(map, low)
	return round * #beats + low - 1 + (inside - from) / (to - from)
end

function BeatClock:timeOf(beat)
	local map = self.map
	local n = #map.beats
	local round = math.floor(beat / n)
	local inside = beat - round * n
	local i = math.floor(inside)
	local from, to = beatTime(map, i), beatTime(map, i + 1)
	return round * map.duration + from + (to - from) * (inside - i)
end

-- The first hit at or after `position`, and its band (1 low, 2 mid, 3 high); a track without hits has one
-- on every beat
function BeatClock:nextHit(position, onsets)
	local map = self.map
	local hits = onsets and map.onsets or map.hits or map.beats
	local bands = onsets and map.onsets and map.onsetBands or map.bands
	local round = math.floor(position / map.duration)
	local inside = position - round * map.duration - 1e-4
	local low, high = 1, #hits + 1
	while low < high do
		local mid = math.floor((low + high) / 2)
		if hits[mid] >= inside then
			high = mid
		else
			low = mid + 1
		end
	end
	if low > #hits then
		round, low = round + 1, 1
	end
	return round * map.duration + hits[low], bands and bands[low]
end

-- The drum struck at `position`, give or take a twentieth of a second: its band, 0 if the map names
-- none, or nil when nothing is struck there
function BeatClock:hitAt(position)
	local time, band = self:nextHit(position - 0.05, true)
	if time <= position + 0.05 then
		return band or 0
	end
end

function BeatClock:period(position)
	local beat = math.floor(self:beatAt(position or self.position))
	return self:timeOf(beat + 1) - self:timeOf(beat)
end

-- Which beat of the bar (0 to 3) a whole beat is; 0 is the downbeat
function BeatClock:inBar(beat)
	local n = #self.map.beats
	return (beat % n - ((self.map.downbeat or 1) - 1)) % 4
end

return BeatClock
