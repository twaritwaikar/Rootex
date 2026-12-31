-- Rhythm combat on stage: runs the battle's clock from the music, passes the keys to the rules, keeps
-- the fighters' idle clips in step with the beat and draws the star and the key lane. view.lua calls
-- this.
local folder = "game/stealth/battle/"
local Rhythm = dofile(folder .. "rhythm.lua")
local Ease = dofile("game/stealth/ui/ease.lua")
local BeatClock = dofile(folder .. "beatclock.lua")
local RhythmUi = dofile(folder .. "rhythm_ui.lua")
local Maps = dofile(folder .. "beatmaps.lua")
local Pulse = dofile(folder .. "pulse.lua")
local Hype = dofile(folder .. "hype.lua")
local Loudness = dofile(folder .. "loudness.lua")

local View = {}
View.__index = View

-- Events are shown on the frame after their time has passed, half a frame late on average: the battle
-- is run this much ahead of the music
local LEAD = 0.008
-- each key's action (scripts/raid.lua makes it of its keys and buttons), and the connect's
local KEYS = { { "up", "NoteUp" }, { "left", "NoteLeft" }, { "down", "NoteDown" }, { "right", "NoteRight" },
	{ "parry", "NoteParry" } }
-- How long after a frame is drawn it is seen: the frames queued for the screen (three, when the graphics
-- card is what takes the time) and the compositor's. The notes are drawn that far ahead of the music, so
-- that the eye sees one in its socket as it is due. Seconds
local QUEUED, COMPOSED, MOST = 3, 0.01, 0.12
-- Clips which travel keep their own pace, or the feet would slide
local GAITS = { "walk", "run", "sprint", "sneak" }

local function clamp(x, a, b)
	return math.max(a, math.min(b, x))
end

-- opts: config (config.rhythm = { latency in ms }), sfx
function View.create(opts)
	local settings = opts.config.rhythm or {}
	local latency = (tonumber(os.getenv("RTX_RHYTHM_LATENCY")) or settings.latency or 0) / 1000
	local self = setmetatable({
		sfx = opts.sfx, clock = BeatClock.create(Maps), ui = RhythmUi.create(), offset = 0, position = 0,
		ahead = 0, notes = {}, pulse = Pulse.create(), level = 1, gradeAge = 9, bursts = {}, frame = 1 / 60, leadFixed = settings.lead and settings.lead / 1000,
	}, View)
	local clock = self.clock
	self.rules = {
		latency = latency,
		grid = {
			beatAt = function(_, t) return clock:beatAt(t + self.offset) end,
			timeOf = function(_, beat) return clock:timeOf(beat) - self.offset end,
			nextHit = function(_, t)
				local time, band = clock:nextHit(t + self.offset)
				return time - self.offset, band
			end,
			drummed = function() return clock:drummed() end,
			inBar = function(_, beat) return clock:inBar(beat) end,
			track = function() return clock.path end,
		},
	}
	return self
end

-- Seconds the battle's clock moves this frame: those of the music. stalled: it waits (a line is read)
function View:advance(battle, stalled)
	local clock = self.clock
	local passed = clock:tick(self.sfx:track(), nil, self.sfx:section())
	-- the length of a frame, smoothed; a stall is no frame
	local now = os.clock()
	if self.now and now - self.now < 0.1 then
		self.frame = self.frame + (now - self.now - self.frame) * 0.05
	end
	self.now = now
	self.real = passed < 0.1 and passed or 0.1
	self.gradeAge = self.gradeAge + passed
	self.position = clock.position + LEAD
	-- after a pause or a stall, whole bars are let go: the drums' figure comes round with the bar, so that
	-- what was scheduled stays on it
	if passed > 0.3 then
		local from = clock:beatAt(clock.position - passed)
		local whole = 4 * math.floor((clock:beatAt(clock.position) - from) / 4)
		passed = passed - (clock:timeOf(from + whole) - clock:timeOf(from))
	end
	local step = stalled and 0 or math.max(0, passed)
	self.offset = self.position - (battle.clock + step)
	-- a key went down some time since the last frame
	self.ahead = stalled and 0 or step / 2
	self.passed = passed
	return step
end

-- The rules take a key for the player's move as for a defence; phase says which it is
function View:input(battle, input)
	if battle.phase ~= "player" and battle.phase ~= "enemy" then
		return
	end
	-- against an enemy the rules take the parry alone
	for _, key in ipairs(KEYS) do
		if input(key[2]) then
			local grade, noteKey = battle:press(key[1], self.ahead)
			-- every press which meets a note is heard: a hit sounds its drum, a spoilt one the miss
			if grade == "perfect" or grade == "good" then
				local sound = noteKey or key[1]
				-- the mouse: a parry against a blow, or the player's own blow connecting
				if sound == "parry" and battle.phase == "player" then
					sound = "connect"
				end
				-- this press's own grade is not yet counted: the level is that before it
				if not self.sfx:key(sound, self.level) and key[1] ~= "parry" then
					self.sfx:play("perfect")
				end
				RaidInput:rumble(0, grade == "perfect" and 0.35 or 0.15, 0.06)
			elseif grade == "miss" then
				self.sfx:play("missed")
			end
		end
	end
end

function View:event(e)
	if e.type == "notes" then
		self.notes = {}
		for i, note in ipairs(e.notes) do
			self.notes[i] = { time = note.time, key = note.key, sight = note.sight, enemy = e.enemy,
				blow = not e.enemy and note.key == "parry" }
		end
		self.defending = e.enemy
	elseif e.type == "action" then
		self.notes = {}
	elseif e.type == "note" then
		local note = self.notes[e.index]
		if note then
			note.done, note.grade = true, e.grade
			-- the newest first; rhythm_ui.lua shows as many as it has room for. A note let pass bursts too.
			-- smash: the mouse's, which lands on someone
			table.insert(self.bursts, 1, { key = note.key, grade = e.grade, age = 0, smash = note.key == "parry" })
			self.bursts[7] = nil
		end
		if e.hype then
			self.level = e.hype.level
			self.pulse:level(self.level, #Hype.LEVELS)
		end
		self.grade, self.gradeAge = e.grade, 0
	elseif e.type == "turn" or e.type == "victory" or e.type == "lost" then
		self.notes = {}
	end
end

-- Feeds the pulse with the music's drums as they are seen: `position` is what is on the screen then
function View:drums(position, dt)
	local clock, pulse = self.clock, self.pulse
	pulse:update(dt)
	-- a track changed or started over: look again from here
	if not self.drum or self.drumTrack ~= clock.path or math.abs(self.drum - position) > 3 then
		self.drumTrack = clock.path
		self.drum, self.drumBand = clock:nextHit(position)
	end
	while position >= self.drum do
		-- one long past (a stall) is let go
		if position - self.drum < 0.1 then
			pulse:hit(self.drumBand)
		end
		self.drum, self.drumBand = clock:nextHit(math.max(self.drum + 0.02, position - 0.1))
	end
end

-- The bob of a beat, over the time t counted in beats: it hits on the beat (harder on the bar's first), swings
-- slowly back to the other end and speeds into the next one (Ease.beat, ui/ease.lua)
function View.bob(clock, t)
	local first = math.floor(t)
	local function strength(n)
		return clock:inBar(n) == 0 and 1 or 0.7
	end
	return Ease.beat(t - first, strength(first), strength(first + 1))
end

-- How loud `path` (which may be absolute) is at `position` seconds, 0 to 1; 0 for a track without levels
function View.loudness(path, position)
	path = (path or ""):gsub("\\", "/")
	for key, track in pairs(Loudness) do
		if path:sub(-#key) == key then
			local i = math.floor(position % track.duration / 0.02) + 1
			return (tonumber(track.levels:sub(i, i), 36) or 0) / 35
		end
	end
	return 0
end

-- The two fighters move with the music: idle clips in step with the beat, a nod, and give with every drum,
-- more as the hype climbs. beat: beats of the track; period: seconds of one; real: seconds since last frame
function View.sway(view, bob, pulse, beat, period, real, frozen)
	for _, f in ipairs({ view.hero, view.foe }) do
		local idle = false		local model = f.model.animatedModel
		local playing = RaidAnimState and RaidAnimState.current[f.model]
		if not f.down and playing and playing ~= "blend" and playing:sub(1, 5) ~= "once:" then
			local name = model:getCurrentAnimation()
			local gait = false
			for _, word in ipairs(GAITS) do
				gait = gait or name:lower():find(word) ~= nil
			end
			local duration = model:getAnimationDuration(name)
			if not gait and duration > 0 then
				-- a whole, even number of beats to a cycle, and in step with the bar
				local beats = 2 * math.max(1, math.floor(duration / period / 2 + 0.5))
				local rate = duration / (beats * period)
				local want = (beat % beats) / beats * duration
				local off = (want - model:getCurrentTime() + duration / 2) % duration - duration / 2
				if not frozen then
					model:setSpeedMultiplier(rate + clamp(off * 3, -0.4 * rate, 0.4 * rate))
				end
				idle = true
			end
		end
		-- a nod on the beat, as the clips have no accent of their own; eased in and out between clips
		f.beatWeight = (f.beatWeight or 0)
			+ ((idle and 1 or 0) - (f.beatWeight or 0)) * (1 - math.exp(-real * 8))
		-- and give with every drum, more as the hype climbs
		f.beat = f.beatWeight * (-0.028 * bob - (0.02 + 0.035 * pulse.heat) * pulse.kick
			+ (0.012 + 0.02 * pulse.heat) * pulse.snare)
		f.dip = f.beatWeight * (0.012 + 0.03 * pulse.heat) * pulse.kick
	end
end

-- After the stage has moved: idle clips on the beat, the HUD
function View:update(view, frozen)
	local battle, clock = view.battle, self.clock
	local position = clock.position
	local beat = clock:beatAt(position)
	local period = clock:period(position)
	-- drawn ahead like the notes, to be seen on the beat
	local lead = self.leadFixed or math.min(MOST, QUEUED * self.frame + COMPOSED)
	local bob = View.bob(clock, clock:beatAt(position + lead))
	-- below nought too: what moves swings back the other way
	-- what is heard now, and a moment earlier for each step up the AP meter
	local levels = {}
	for i = 1, 8 do
		levels[i] = View.loudness(clock.path, position + lead - (i - 1) * 0.04)
	end
	view.ui:beat(bob, levels)
	self:drums(position + lead, self.real)
	local pulse = self.pulse

	View.sway(view, bob, pulse, beat, period, self.real, frozen)

	local notes = {}
	for _, note in ipairs(self.notes) do
		local away = note.time - battle.clock
		if not note.done and away >= -(Rhythm.GOOD + 0.02) then
			notes[#notes + 1] = { away = away, key = note.key, sight = note.sight, blow = note.blow,
				enemy = note.enemy }
		end
	end
	-- the whole pattern of the move, for the row of key caps
	local pattern = {}
	for i, note in ipairs(self.notes) do
		pattern[i] = { key = note.key, grade = note.grade }
	end
	local ticks = {}
	for i = 1, 6 do
		ticks[i] = clock:timeOf(math.floor(beat) + i) - position
	end
	for _, burst in ipairs(self.bursts) do
		burst.age = burst.age + self.real
	end
	if view.ending or view.show then
		self.ui:hide()
	else
		-- where the star rests: past the end of the player's health bar (battle/ui.lua's scale and place)
		local size = rmlui.contexts["default"].dimensions
		local u = clamp(math.min(size.x / 1600, size.y / 900) * 1.06, 0.45, 1.6)
		self.ui:draw({ pattern = pattern, bob = bob, dt = self.real, rest = { x = 590 * u, y = size.y - 134 * u }, beat = clock:beatAt(position + lead), period = period, notes = notes, ticks = ticks, lead = lead, grade = self.grade,
			gradeAge = self.gradeAge, defending = self.defending, bursts = self.bursts, drums = pulse })
	end
end

function View:close()
	self.ui:hide()
end

return View
