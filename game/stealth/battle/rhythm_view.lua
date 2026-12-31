-- Rhythm combat on stage: runs the battle's clock from the music, passes the keys to the rules, keeps
-- the fighters' idle clips in step with the beat and draws the star and the key lane. view.lua calls
-- this.
local folder = "game/stealth/battle/"
local Rhythm = dofile(folder .. "rhythm.lua")
local BeatClock = dofile(folder .. "beatclock.lua")
local RhythmUi = dofile(folder .. "rhythm_ui.lua")
local Maps = dofile(folder .. "beatmaps.lua")

local View = {}
View.__index = View

-- Events are shown on the frame after their time has passed, half a frame late on average: the battle
-- is run this much ahead of the music
local LEAD = 0.008
-- each string's action (scripts/raid.lua makes it of its keys and buttons)
local KEYS = { { "up", "NoteUp" }, { "left", "NoteLeft" }, { "down", "NoteDown" }, { "right", "NoteRight" } }
-- How long after a frame is drawn it is seen: the frames queued for the screen (three, when the graphics
-- card is what takes the time) and the compositor's. The notes are drawn that far ahead of the music, so
-- that the eye sees one in its socket as it is due. Seconds
local QUEUED, COMPOSED, MOST = 3, 0.01, 0.12
-- The same, and the parry
local DEFENCE_KEYS = { { "parry", "NoteParry" } }
for _, key in ipairs(KEYS) do
	DEFENCE_KEYS[#DEFENCE_KEYS + 1] = key
end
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
		ahead = 0, notes = {}, gradeAge = 9, bursts = {}, frame = 1 / 60, leadFixed = settings.lead and settings.lead / 1000,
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
			nextOnset = function(_, t)
				local time = clock:nextOnset(t + self.offset)
				return time - self.offset
			end,
		},
	}
	return self
end

-- Seconds the battle's clock moves this frame: those of the music. stalled: it waits (a line is read)
function View:advance(battle, stalled)
	local clock = self.clock
	local passed = clock:tick(self.sfx:track())
	-- the length of a frame, smoothed; a stall is no frame
	local now = os.clock()
	if self.now and now - self.now < 0.1 then
		self.frame = self.frame + (now - self.now - self.frame) * 0.05
	end
	self.now = now
	self.real = passed < 0.1 and passed or 0.1
	self.gradeAge = self.gradeAge + passed
	self.position = clock.position + LEAD
	-- after a pause or a stall, whole beats are let go: what was scheduled stays on the beat
	if passed > 0.3 then
		local from = clock:beatAt(clock.position - passed)
		local whole = math.floor(clock:beatAt(clock.position) - from)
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
	-- against an enemy, the parry button (F, or E as ever) besides the keys
	local keys = battle.phase == "enemy" and DEFENCE_KEYS or KEYS
	for _, key in ipairs(keys) do
		if input(key[2]) then
			local grade, noteKey = battle:press(key[1], self.ahead)
			-- every press which meets a note is heard: a hit sounds its drum, a spoilt one the miss
			if grade == "perfect" or grade == "good" then
				if not self.sfx:key(noteKey or key[1]) then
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
		local blows = self.blows or 1
		for i, note in ipairs(e.notes) do
			self.notes[i] = { time = note.time, key = note.key, sight = note.sight, enemy = e.enemy,
				blow = not e.enemy and i > #e.notes - blows }
		end
		self.defending = e.enemy
	elseif e.type == "action" then
		self.blows = e.action == "blood_thorn" and 2 or 1
		self.notes = {}
	elseif e.type == "note" then
		local note = self.notes[e.index]
		if note then
			note.done = true
			if e.grade ~= "miss" then
				-- the newest first; rhythm_ui.lua shows as many as it has room for
				table.insert(self.bursts, 1, { key = note.key, grade = e.grade, age = 0 })
				self.bursts[7] = nil
			end
		end
		self.grade, self.gradeAge = e.grade, 0
	elseif e.type == "turn" or e.type == "victory" or e.type == "lost" then
		self.notes = {}
	end
end

-- The bob of a beat, over the time t counted in beats: up to 1 on the beat (more on the bar's first), a little
-- below nought as it settles, and lower still just before the next, as a head is drawn back. It stands still at
-- each of these and eases between them, so its speed never jumps.
local BOB = { { 0, 1 }, { 0.38, -0.12 }, { 0.56, 0 }, { 0.76, -0.16 }, { 1, 1 } }

local function ease(u)
	u = clamp(u, 0, 1)
	return u * u * u * (u * (u * 6 - 15) + 10)
end

function View.bob(clock, t)
	local first = math.floor(t)
	local into = t - first
	local value = 1
	for i = 2, #BOB do
		local a, b = BOB[i - 1], BOB[i]
		if into <= b[1] then
			value = a[2] + (b[2] - a[2]) * ease((into - a[1]) / (b[1] - a[1]))
			break
		end
	end
	local function strength(n)
		return clock:inBar(n) == 0 and 1 or 0.7
	end
	local from, to = strength(first), strength(first + 1)
	return value * (from + (to - from) * ease((into - 0.25) / 0.5))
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
	view.ui:beat(math.max(0, bob))

	for _, f in ipairs({ view.hero, view.foe }) do
		local idle = false
		local model = f.model.animatedModel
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
			+ ((idle and 1 or 0) - (f.beatWeight or 0)) * (1 - math.exp(-self.real * 8))
		f.beat = -0.028 * f.beatWeight * bob
	end

	local notes = {}
	for _, note in ipairs(self.notes) do
		local away = note.time - battle.clock
		if not note.done and away >= -(Rhythm.GOOD + 0.02) then
			notes[#notes + 1] = { away = away, key = note.key, sight = note.sight, blow = note.blow,
				enemy = note.enemy }
		end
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
		self.ui:draw({ beat = beat, period = period, notes = notes, ticks = ticks, lead = lead, grade = self.grade,
			gradeAge = self.gradeAge, defending = self.defending, bursts = self.bursts })
	end
end

function View:close()
	self.ui:hide()
end

return View
