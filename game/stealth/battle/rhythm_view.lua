-- Rhythm combat on stage: runs the battle's clock from the music, passes the keys to the rules, keeps
-- the fighters' idle clips in step with the beat and draws the star and the key lane. view.lua calls
-- this; without it (create returns nil) a fight plays as the classic one.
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
local KEYS = {
	{ "left", "RaidLeft" }, { "up", "RaidForward", "RaidUp" }, { "down", "RaidBack", "RaidDown" },
	{ "right", "RaidRight" }, { "strike", "RaidSpace", "RaidConfirm" },
}
-- Clips which travel keep their own pace, or the feet would slide
local GAITS = { "walk", "run", "sprint", "sneak" }

local function clamp(x, a, b)
	return math.max(a, math.min(b, x))
end

-- opts: config (config.rhythm = { enabled, latency in ms }), sfx. nil: classic combat
function View.create(opts)
	local settings = opts.config.rhythm or {}
	local forced = os.getenv("RTX_RHYTHM")
	if forced == "0" or (forced ~= "1" and settings.enabled == false) then
		return nil
	end
	local latency = (tonumber(os.getenv("RTX_RHYTHM_LATENCY")) or settings.latency or 0) / 1000
	local self = setmetatable({
		sfx = opts.sfx, clock = BeatClock.create(Maps), ui = RhythmUi.create(), offset = 0, position = 0,
		ahead = 0, notes = {}, gradeAge = 9,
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
		},
	}
	return self
end

-- Seconds the battle's clock moves this frame: those of the music. stalled: it waits (a line is read)
function View:advance(battle, stalled)
	local clock = self.clock
	local passed = clock:tick(self.sfx:track())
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

function View:input(battle, input)
	if battle.phase == "player" then
		for _, key in ipairs(KEYS) do
			if input(key[2]) or (key[3] and input(key[3])) then
				battle:pressAttack(key[1], self.ahead)
			end
		end
	elseif battle.phase == "enemy" then
		if input("RaidDodge") or input("RaidSpace") then
			battle:pressDodge(self.ahead)
		elseif input("RaidStrike") or input("RaidParry") then
			battle:pressParry(self.ahead)
		end
	end
end

function View:event(e)
	if e.type == "notes" then
		self.notes = {}
		local blows = self.blows or 1
		for i, note in ipairs(e.notes) do
			self.notes[i] = { time = note.time, key = note.key, band = note.band, blow = i > #e.notes - blows }
		end
	elseif e.type == "action" then
		self.blows = e.action == "blood_thorn" and 2 or 1
		self.notes = {}
	elseif e.type == "note" then
		if self.notes[e.index] then
			self.notes[e.index].done = true
		end
		self.grade, self.gradeAge = e.grade, 0
	elseif e.type == "tell" then
		self.notes[#self.notes + 1] = { time = e.impactAt, key = "defend", blow = true, enemy = true }
	elseif e.type == "turn" or e.type == "victory" or e.type == "lost" then
		self.notes = {}
	end
end

-- After the stage has moved: idle clips on the beat, the HUD
function View:update(view, frozen)
	local battle, clock = view.battle, self.clock
	local position = clock.position
	local beat = clock:beatAt(position)
	local period = clock:period(position)
	local into = beat - math.floor(beat)
	local pulse = (1 - into) ^ 3 * (clock:inBar(math.floor(beat)) == 0 and 1 or 0.65)
	view.ui:beat(pulse)

	for _, f in ipairs({ view.hero, view.foe }) do
		f.beat = 0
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
				-- a nod on the beat, as the clips have no accent of their own
				f.beat = -0.03 * pulse
			end
		end
	end

	local notes = {}
	for i = #self.notes, 1, -1 do
		local note = self.notes[i]
		local away = note.time - battle.clock
		if note.done or away < -(Rhythm.GOOD + 0.02) then
			-- kept in place: the rules count them by index
			if note.enemy then
				table.remove(self.notes, i)
			end
		else
			table.insert(notes, 1, { away = away, key = note.key, band = note.band, blow = note.blow,
				enemy = note.enemy })
		end
	end
	local ticks = {}
	for i = 1, 6 do
		ticks[i] = clock:timeOf(math.floor(beat) + i) - position
	end
	if view.ending then
		self.ui:hide()
	else
		self.ui:draw({ beat = beat, period = period, notes = notes, ticks = ticks, grade = self.grade,
			gradeAge = self.gradeAge })
	end
end

function View:close()
	self.ui:hide()
end

return View
