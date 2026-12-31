-- The instrument duel on screen and in the ears: plays the track's stems as layers (RTX.LayeredAudio), runs
-- the rules' clock from what has been heard, passes the two note keys to them and draws the lanes
-- (ui/duel.rml). view.lua holds one in place of rhythm_view.lua.
local folder = "game/stealth/battle/"
local Duel = dofile(folder .. "duel_rules.lua")
local Data = dofile(folder .. "duel_data.lua")
local Charts = dofile(folder .. "duel_charts.lua")
local Input = dofile("game/stealth/scripts/input.lua")
local Settings = dofile("game/stealth/scripts/settings.lua")

local RhythmUi = dofile(folder .. "rhythm_ui.lua")
local RhythmView = dofile(folder .. "rhythm_view.lua")
local Pulse = dofile(folder .. "pulse.lua")

local View = {}
View.__index = View

local STEMS = "game/assets/music/stems/"
-- seconds of the lane drawn (rhythm_ui.lua's)
local AHEAD = 1.7
-- the player's panel is drawn at this share of its usual size, which gives the lane its room: low, long,
-- between the panel and the hype meter, clear of the two fighters
View.PANEL = 0.6
local CENTRE, STRETCH = { 0.52, 0.835 }, 1.28
-- the two keys and the closing click: the action of scripts/raid.lua for each
local KEYS = { off = "DuelOff", beat = "DuelBeat", click = "DuelClick" }
local STEMS_SAID = { other = "synth" }
-- further off than this (seconds) the smoothed clock jumps to the sound's
local SNAP = 0.08
-- as rhythm_view.lua: the notes are drawn ahead by what stands between a drawn frame and the eye
local QUEUED, COMPOSED, MOST = 3, 0.01, 0.12

local function stems(chart, track)
	local paths = {}
	for i, layer in ipairs(chart.layers) do
		paths[i] = STEMS .. track .. "/" .. layer .. ".wav"
	end
	return paths
end

-- Whether a fight against `enemy` (an id of data.lua) can be an instrument duel: there is a duel against
-- it, the engine can play layers and this machine has the stems (licensed music: not in git)
function View.available(enemy)
	local foe = Data.enemies[enemy]
	local chart = foe and Charts[foe.track]
	if not (chart and RTX.LayeredAudio) then
		return false
	end
	for _, path in ipairs(stems(chart, foe.track)) do
		local file = io.open(path, "rb")
		if not file then
			print("Duel: no stem " .. path .. ", fighting the usual way")
			return false
		end
		file:close()
	end
	return true
end

-- opts: as View.create's (view.lua); data: data.lua
function View.create(opts, data)
	local foe = Data.enemies[opts.enemy]
	local chart = Charts[foe.track]
	local audio = RTX.LayeredAudio.new()
	if not audio:load(stems(chart, foe.track)) then
		return nil
	end
	local settings = opts.config.rhythm or {}
	local latency = (tonumber(os.getenv("RTX_RHYTHM_LATENCY")) or settings.latency or 0) / 1000
	local document = rmlui.contexts["default"].documents["duel"]
		or rmlui.contexts["default"]:LoadDocument("game/stealth/ui/duel.rml")
	local self = setmetatable({
		audio = audio, chart = chart, foe = foe, track = foe.track, document = document, elements = {}, cache = {},
		ui = RhythmUi.create(), pulse = Pulse.create(), bursts = {}, slices = {},
		position = 0, frame = 1 / 60, ahead = 0, held = {}, gradeAge = 9, passed = 0, real = 0,
		master = math.min(1, Data.tuning.ceiling / chart.peak),
	}, View)
	self.battle = Duel.new(data, { data = Data, charts = Charts, enemy = opts.enemy, opening = opts.opening,
		level = opts.level, xp = opts.xp, latency = latency })
	document:Hide()
	return self
end

-- Sound and time -------------------------------------------------------------

function View:advance(battle)
	local now = os.clock()
	local passed = self.now and math.max(0, now - self.now) or 0
	self.now = now
	if passed > 0 and passed < 0.1 then
		self.frame = self.frame + (passed - self.frame) * 0.05
	end
	if self.over then
		-- the fight is decided: the music goes out
		self.over = self.over + passed
		self.audio:setMaster(self.level * math.max(0, 1 - self.over / 0.8))
		if self.over > 0.8 then
			self.audio:stop()
		else
			self.audio:keepAlive()
		end
		self.passed = math.min(passed, 0.1)
		self.real = self.passed
		return self.passed
	end
	self.level = self.master * Settings.gain("music")
	self.audio:setMaster(self.level)
	self.audio:keepAlive()
	if not self.playing then
		self.audio:play()
		self.playing = true
	end
	-- the device reports its place in steps: run on the frame clock and lean towards it
	local raw = self.audio:getPosition()
	local position = self.position + math.min(passed, 0.1)
	if math.abs(raw - position) > SNAP or passed > 0.25 then
		position = raw
	else
		position = position + (raw - position) * 0.08
	end
	self.position = math.max(self.position, position)
	self.passed = math.max(0, self.position - battle.clock)
	self.real = math.min(passed, 0.1)
	self.ahead = self.passed / 2
	return self.passed
end

-- The keys, pressed and let go. input(name, "down") tells whether it is held
function View:input(battle, input)
	for name, action in pairs(KEYS) do
		local down = input(action, "down")
		if input(action) then
			local grade = battle:press(name, self.ahead)
			if grade then
				RaidInput:rumble(0, 0.3, 0.05)
			end
			self.held[name] = true
		end
		if self.held[name] and not down then
			self.held[name] = nil
			battle:release(name, self.ahead)
		end
	end
end

-- Events ----------------------------------------------------------------------

function View:event(e)
	if e.type == "slice" then
		local gains = {}
		for i, layer in ipairs(self.chart.layers) do
			gains[i] = layer == e.part and e.gains[1] or e.gains[2]
		end
		self.audio:schedule(e.at, e.from, e.len, gains)
		self.slices[#self.slices + 1] = { at = e.at, len = e.len, from = e.from }
		if #self.slices > 4 then
			table.remove(self.slices, 1)
		end
	elseif e.type == "note" then
		local good = e.grade == "good"
		local grade = good and (e.perfect and "perfect" or "good") or "miss"
		self.grade, self.gradeAge, self.defending = grade, 0, e.part == "echo"
		table.insert(self.bursts, 1, { key = e.key, grade = grade, age = 0, smash = e.key == "click" })
		self.bursts[7] = nil
		self.pulse:level(e.hype.level, Data.tuning.hype.levels)
		if good then
			self.pulse:hit(1, e.key == "click" and 1 or 0.6)
		end
	elseif e.type == "gauge" then
		self.pulse:level(e.hype.level, Data.tuning.hype.levels)
	elseif e.type == "turn_result" then
		self.logText, self.logAge = e.log, 0
	elseif e.type == "victory" or e.type == "lost" then
		self.over = 0
		self.document:Hide()
		self.ui:hide()
		self.shown = false
	end
end

-- HUD --------------------------------------------------------------------------

function View:element(id)
	local e = self.elements[id]
	if not e then
		e = assert(self.document:GetElementById(id), "no element " .. id)
		self.elements[id] = e
	end
	return e
end

function View:style(id, property, value)
	local key = id .. "." .. property
	if self.cache[key] ~= value then
		self.cache[key] = value
		self:element(id).style[property] = value
	end
end

function View:text(id, value)
	if self.cache[id] ~= value then
		self.cache[id] = value
		self:element(id).inner_rml = value
	end
end

function View:place(id, x, y, scale)
	self:style(id, "display", "block")
	self:style(id, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) scale(%.3f)", x, y, scale or 1))
end

local function said(part)
	return STEMS_SAID[part] or part
end

function View:prompt(battle)
	local step = battle.step
	local kind = step.kind
	if kind == "choose" then
		return battle.pick and (battle:skill(battle.pick).name:upper() .. " READY") or "CHOOSE A SKILL"
	elseif kind == "listen" then
		return "LISTEN: the " .. said(battle.move.on)
	elseif kind == "echo" then
		return "ECHO IT"
	end
	local skill = battle.pick and battle:skill(battle.pick)
	return skill and ("ATTACK: " .. skill.name .. " on the " .. said(skill.on)) or "BRACE"
end

function View:drawHead(battle)
	local step = battle.step
	local turn = Data.turn
	-- which of the turn's steps: the second attack is the one which began a slice after the first
	local at = 1
	for i, kind in ipairs(turn) do
		if step and kind == step.kind then
			at = i
			break
		end
	end
	if step and step.kind == "attack" then
		if step.at ~= self.attackAt then
			self.attackNth = (self.stepBefore == "attack") and 2 or 1
			self.attackAt, self.stepBefore = step.at, "attack"
		end
		at = at + self.attackNth - 1
	elseif step then
		self.stepBefore = step.kind
	end
	local progress = step and math.max(0, math.min(1, (battle.clock - step.at) / step.len)) or 0
	for i = 1, #turn do
		self:element("p" .. i):SetClass("on", step ~= nil and i == at)
	end
	self:style("progress", "width", math.floor(step and ((at - 1) * 116 + progress * 112) or 0) .. "px")
	local move = step and battle.move
	local tag = move and Data.tags[move.tag]
	self:text("move", move and (move.name:upper() .. (tag[1] ~= "" and ("  -  " .. tag[1]) or "")) or "")
	self:text("hint", tag and tag[2] or "")
	self:text("prompt", step and self:prompt(battle) or "")
end

-- The star and its lane (rhythm_ui.lua), fed with the duel's notes. With none near, the star goes back to
-- the player's health bar
function View:drawLane(battle, lead, bob, beat, period)
	local step = battle.step
	local notes, pattern, ticks = {}, {}, {}
	if step and step.kind ~= "choose" then
		for _, note in ipairs(battle.notes) do
			local away = note.time - battle.clock
			local listen = note.part == "listen"
			local tail = away + (note.hold or 0)
			if not note.grade and away <= AHEAD and tail >= (listen and 0 or -(Data.tuning.hit + 0.02)) then
				notes[#notes + 1] = { away = away, key = note.key, hold = note.hold, ghost = listen,
					enemy = note.part ~= "attack" }
			end
			-- the phrase being played (or heard), in a row under the lane
			if note.time >= step.at and note.time < step.at + step.len then
				pattern[#pattern + 1] = { key = note.key, grade = note.grade == "good" and "good" or note.grade }
			end
		end
		for i = 1, 6 do
			ticks[i] = (math.floor(beat) + i - beat) * period
		end
	end
	for _, burst in ipairs(self.bursts) do
		burst.age = burst.age + self.real
	end
	local size = rmlui.contexts["default"].dimensions
	local u = math.max(0.45, math.min(1.6, math.min(size.x / 1600, size.y / 900) * 1.06))
	-- the star rests past the end of the health bar, small with the panel
	local k = View.PANEL
	self.ui:draw({ pattern = pattern, bob = bob, dt = self.real, centre = CENTRE, stretch = STRETCH,
		rest = { x = 600 * u * k, y = size.y - 134 * u * k }, beat = beat, period = period, notes = notes, ticks = ticks,
		lead = lead, grade = self.grade, gradeAge = self.gradeAge, defending = self.defending, bursts = self.bursts,
		drums = self.pulse })
end

-- The hype meter names the level alone in a duel: what a level is worth is not written. The page is the
-- other fight's too, so it is put back on closing
local function multiplier(shown)
	local page = rmlui.contexts["default"].documents["hype"]
	local element = page and page:GetElementById("hmult")
	if element then
		element.style.display = shown and "block" or "none"
	end
end

-- After the stage has moved: the fighters move with the music, the HUD
function View:update(view, frozen)
	local battle = view.battle
	local dt = self.real
	self.gradeAge = self.gradeAge + dt
	local lead = math.min(MOST, QUEUED * self.frame + COMPOSED)
	-- a slice is two bars: eight beats
	local step = battle.step
	local beat = step and math.max(0, battle.clock + lead - step.at) / (step.len / 8) or 0
	local period = step and step.len / 8 or 0.43
	local n = math.floor(beat)
	-- the same swing and slam as the other fight, harder on the bar's first
	local bob = step and RhythmView.bob({ inBar = function(_, k) return k % 4 end }, beat) or 0
	if step and not self.over and (self.beatStep ~= step.at or self.beatN ~= n) and n < 8 then
		self.beatStep, self.beatN = step.at, n
		self.pulse:hit(n % 2 == 0 and 1 or 2)
		-- every beat of a phrase is told to the stage (duel_stage.lua)
		if step.kind ~= "choose" and not view.ending then
			view:handle({ type = "beat", n = n, kind = step.kind })
		end
	end
	self.pulse:update(dt)
	-- what is heard now, and a moment earlier for each step up the AP meter
	local levels = {}
	for i = 1, 8 do
		local at = battle.clock + lead - (i - 1) * 0.04
		levels[i] = 0
		for _, slice in ipairs(self.slices) do
			if at >= slice.at and at < slice.at + slice.len then
				levels[i] = RhythmView.loudness("game/assets/music/" .. self.track .. ".wav", slice.from + at - slice.at)
			end
		end
	end
	view.ui:beat(bob, levels)
	RhythmView.sway(view, bob, self.pulse, beat, period, dt, frozen)

	if view.ending or view.show or self.over or view.entry then
		self.ui:hide()
		return
	end
	if not self.shown then
		self.shown = true
		self.document:Show()
		self.document:PullToFront()
	end
	self:drawLane(battle, lead, bob, beat, period)
	multiplier(false)
	local size = rmlui.contexts["default"].dimensions
	local s = math.max(0.45, math.min(2.4, math.min(size.x / 1600, size.y / 900) * 1.06))
	-- the step strip over the middle; the move and what to do with it down the left, out of the fight's way
	self:place("head", size.x / 2, size.y * 0.02, s)
	self:place("card", size.x * 0.016, size.y * 0.2, s)
	self:drawHead(battle)
	local log = self.logText
	self.logAge = (self.logAge or 0) + dt
	if log and self.logAge < 6 then
		self:text("log", log)
		self:style("log", "display", "block")
	else
		self:style("log", "display", "none")
	end
end

function View:close()
	self.audio:stop()
	self.document:Hide()
	self.ui:hide()
	multiplier(true)
end

View.Data = Data
return View
