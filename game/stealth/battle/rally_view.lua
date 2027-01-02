-- The fight's sound, time, presses and HUD: plays the enemy's song straight through (RTX.LayeredAudio, one layer,
-- its kick lifted), runs the rules' clock from what has been heard, passes the arrows and the skill keys to them
-- and draws the lanes (ui/rally.rml). view.lua holds one; what happens to the fighters and between them is
-- rally_stage.lua. Without the song (licensed music: not in git) the fight runs silently on the frame clock.
local folder = "game/stealth/battle/"
local Rally = dofile(folder .. "rally_rules.lua")
local Data = dofile(folder .. "rally_data.lua")
local Content = dofile(folder .. "data.lua")
local Charts = dofile(folder .. "rally_charts.lua")
local Input = dofile("game/stealth/scripts/input.lua")
local Settings = dofile("game/stealth/scripts/settings.lua")
local Star = dofile(folder .. "star.lua")
local Pulse = dofile(folder .. "pulse.lua")
local FoeEmblem = dofile(folder .. "foe_emblem.lua")
local P = dofile("game/stealth/ui/palette.lua")

local View = {}
View.__index = View

local MUSIC = "game/assets/music/"
-- the player's panel at this share of its usual size
View.PANEL = 0.6
-- design pixels, as ui/gen_rally.py: the cursors and the two lines by their number (0 down, 3 up)
local MINE, FOE = 430, 1110
local LINE = { [0] = 814, [3] = 730 }
local ROWS = { 0, 3 }
local BALLS, LINKS, PIPS, SMASHES = 28, 8, 10, 4
-- seconds a smash shows on the lanes
local SMASH = 0.4
-- seconds a cursor's flare shows: a hit or a note due, and a perfect parry's, long enough to be seen turning
local STAR_SIZE, FLARE, PERFECT_FLARE = 0.52, 0.22, 0.32
-- the lanes are drawn this much larger than designed, their middle (LANES_X, LANES_Y in the design) moved up
-- to LANES_AT: the lower middle of the screen
local LANES_K, LANES_X, LANES_Y, LANES_AT = 1.28, 662, 766, 625
-- the arrows' actions (scripts/raid.lua) by line, and each skill's key and pad button
local ARROWS = { [0] = "RallyDown", [3] = "RallyUp" }
local SKILL_KEYS = { "RaidLeft", "RaidForward", "RaidRight", "RaidBack", "RaidSpace" }
local SKILL_PAD = { "RallySkill1", "RallySkill2", "RallySkill3", "RallySkill4", "RallySkill5" }
local KEY_NAMES = { "A", "W", "D", "S", "SPACE" }
local PAD_NAMES = { "lb", "rb", "lt", "rt", "down" }
-- each line's colour: what comes at you wears it, and so does your star on
-- the line. What you send back is pale, rimmed with it
local LINE_COLOUR = { [0] = Star.COLOURS.down, [3] = Star.COLOURS.up }
local SENT = "#f4ecdc"
-- the arrow picture points right
local TURN = { [0] = 90, [3] = 270 }
local FACES = { [0] = "a", [3] = "y" }
-- further off than this (seconds) the smoothed clock jumps to the sound's
local SNAP = 0.08
-- things are drawn ahead by what stands between a drawn frame and the eye
local QUEUED, COMPOSED, MOST = 3, 0.01, 0.12
-- the song starts after this many frames in a row which did not stall (or this many seconds)
local SMOOTH, PATIENCE = 8, 4
-- the timing shift's step with [ and ] (seconds of the clock, in ms)
local SHIFT = 20

local function songPath(song)
	return MUSIC .. song .. ".wav"
end

-- The song played when this machine or this build cannot: a clock which only counts
local function silent()
	local nothing = function() end
	return { silent = true, setPeak = nothing, schedule = nothing, setMaster = nothing, setHeld = nothing, play = nothing,
		stop = nothing, keepAlive = nothing, getPosition = function() return 0 end }
end

local function load(track)
	if RTX.LayeredAudio then
		local audio = RTX.LayeredAudio.new()
		if audio.setPeak and audio:load({ songPath(track) }) then
			return audio
		end
	end
	print("Rally: cannot play " .. songPath(track) .. ", the fight is silent")
	return silent()
end

-- opts: as View.create's (view.lua)
function View.create(opts)
	local foe = Content.enemies[opts.enemy]
	local audio = load(foe.track)
	local chart = Charts[foe.track]
	local config = opts.config.rally or {}
	local latency = (tonumber(os.getenv("RTX_RALLY_LATENCY")) or config.latency or 0) / 1000
	local document = rmlui.contexts["default"].documents["rally-page"]
		or rmlui.contexts["default"]:LoadDocument("game/stealth/ui/rally.rml")
	local self = setmetatable({
		audio = audio, chart = chart, track = foe.track, document = document, config = config,
		elements = {}, cache = {}, pulse = Pulse.create(), flares = {}, smashes = {}, position = 0, frame = 1 / 60,
		passed = 0, real = 0, smooth = 0, waited = 0, ahead = 0, now_ = 0, master = Data.mix.master,
		gradeAge = 9,
	}, View)
	self.battle = Rally.new(Content, { D = Data, chart = chart, enemy = opts.enemy, chapter = opts.chapter,
		opening = opts.opening, level = opts.level, xp = opts.xp, latency = latency, rank = self:rank(),
		plays = self:plays() })
	self:choices()
	-- what the hype meter dresses in its level's colours (hype_view.lua sets skin.tint)
	self.skin = { document = document }
	self.stars = {}
	for _, line in ipairs(ROWS) do
		local star = Star.attach(document, tostring(line))
		star.colour = LINE_COLOUR[line]
		self.stars[line] = star
	end
	self.emblem = FoeEmblem.create(self, { x = FOE, lines = LINE, foe = opts.enemy })
	-- the blows whose placing has been played, and those the enemy batted back
	self.placed, self.batted = {}, {}
	document:Hide()
	return self
end

-- the level set in the debug panel, over the enemy's own; nil while it is not
function View:rank()
	local level = math.floor(self.config.level or 0)
	return level > 0 and math.min(level, #Data.levels) or nil
end

-- the names of the debug panel's "plays", in its order
View.PLAYS = { "own", "tune", "drums", "guitar", "bass", "synth", "piano", "choir" }

function View:plays()
	local chosen = self.config.plays
	return View.PLAYS[chosen or 1] or chosen or "own"
end

-- The level, what the enemy plays, the kick's lift: chosen in the debug panel, which may change during a fight
function View:choices()
	local battle = self.battle
	battle.rank = self:rank() or battle.ownRank
	battle.plays = self:plays()
	local lift = self.config.kick ~= false
	if self.lifted ~= lift then
		self.lifted = lift
		local kick = Data.mix.kick
		self.audio:setPeak(1, kick.frequency, kick.q, lift and kick.gain or 0)
	end
end

-- Sound and time -------------------------------------------------------------

function View:start()
	-- the whole song in one piece: it is never looped or played again
	self.audio:schedule(0, 0, self.chart.duration, { 1 })
	self.audio:setMaster(self.master * Settings.gain("music"))
	self.audio:play()
	self.playing = true
end

function View:advance(battle)
	local now = os.clock()
	local passed = self.now and math.max(0, now - self.now) or 0
	self.now = now
	if passed > 0 and passed < 0.1 then
		self.frame = self.frame + (passed - self.frame) * 0.05
	end
	self.real = math.min(passed, 0.1)
	if self.over then
		-- the fight is decided: the music goes out
		self.over = self.over + passed
		self.audio:setMaster(self.level * math.max(0, 1 - self.over / 0.8))
		if self.over > 0.8 then
			self.audio:stop()
		else
			self.audio:keepAlive()
		end
		self.passed = self.real
		return self.passed
	end
	self:choices()
	if not self.playing then
		-- not through the stalls of a fight's first frames
		self.smooth = (passed > 0 and passed < 0.1) and self.smooth + 1 or 0
		self.waited = self.waited + passed
		if self.smooth < SMOOTH and self.waited < PATIENCE then
			self.passed, self.ahead = 0, 0
			return 0
		end
		self:start()
	end
	self.level = self.master * Settings.gain("music")
	self.audio:setMaster(self.level)
	self.audio:keepAlive()
	-- the device reports its place in steps: run on the frame clock and lean towards it
	local position = self.position + math.min(passed, 0.1)
	local raw = self.audio.silent and position or self.audio:getPosition()
	if math.abs(raw - position) > SNAP or passed > 0.25 then
		position = raw
	else
		position = position + (raw - position) * 0.08
	end
	self.position = math.max(self.position, position)
	-- the player's timing shift moves the whole of the fight against the sound, as the demo's does
	self.passed = math.max(0, self.position + (self.config.offset or 0) / 1000 - battle.clock)
	-- a key went down some time since the last frame
	self.ahead = self.passed / 2
	return self.passed
end

-- The skills held, the arrows pressed, and [ ] for the timing
function View:input(battle, input)
	for i = 1, #Data.skills do
		battle:hold(i, input(SKILL_KEYS[i], "down") or input(SKILL_PAD[i], "down") or false)
	end
	local shift = (input("RallyLater") and SHIFT or 0) - (input("RallyEarlier") and SHIFT or 0)
	if shift ~= 0 then
		self.config.offset = math.max(-200, math.min(200, (self.config.offset or 0) + shift))
		battle.log = "Timing shift " .. self.config.offset .. " ms"
	end
	if not self.playing or self.over then
		return
	end
	for _, line in ipairs(ROWS) do
		if input(ARROWS[line]) then
			battle:press(line, self.ahead)
		end
	end
end

-- Events ----------------------------------------------------------------------

function View:grade(text, colour)
	self.gradeText, self.gradeColour, self.gradeAge = text, colour, 0
end

function View:event(e)
	if e.type == "parried" then
		self.flares[e.ball.line] = { age = 0, enemy = false }
		self.pulse:hit(1, 1)
		self:grade("PERFECT", P.amber)
		RaidInput:rumble(0.15, 0.3, 0.06)
	elseif e.type == "smashed" then
		self.smashes[#self.smashes + 1] = { age = 0, line = e.ball.line, x = MINE + (FOE - MINE) * e.f }
		if #self.smashes > SMASHES then
			table.remove(self.smashes, 1)
		end
		self.pulse:hit(3, 0.7)
	elseif e.type == "bounced" then
		self.batted[e.ball.id] = true
	elseif e.type == "mistimed" then
		self:grade(e.early and "EARLY" or "LATE", P.dim)
		self.flares[e.line] = { age = 0.1, enemy = true }
	elseif (e.type == "damage" and e.target == "player") then
		self.flares[e.ball.line] = { age = 0, enemy = true }
		self:grade("HIT", P.rose)
	elseif e.type == "damage" and e.who == "player" then
		self.emblem:hurt(e.ball.line)
	elseif e.type == "absorbed" then
		self:grade("WARDED", P.text)
	elseif e.type == "victory" or e.type == "lost" then
		self.over = 0
		self.level = self.level or 0
		self:hide()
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

-- plain: kept in its own colours whatever the hype meter's level (the blows tell whose they are)
function View:style(id, property, value, plain)
	if not plain and self.skin.tint then
		value = self.skin.tint(id, property, value)
	end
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

function View:class(id, name, on)
	local key = id .. ":" .. name
	if self.cache[key] ~= on then
		self.cache[key] = on
		self:element(id):SetClass(name, on)
	end
end

function View:show(id, on)
	self:style(id, "display", on and "block" or "none", true)
end

function View:move(id, x, y, scale)
	self:style(id, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) scale(%.3f)", x, y, scale or 1),
		true)
end

function View:hide()
	self.shown = false
	self.document:Hide()
end

-- Where a ball is on the lanes at `now`: 0 as it leaves, 1 as it arrives
function View.along(ball, now)
	return (now - ball.start) / (ball.at - ball.start)
end

function View:drawBalls(now)
	local battle = self.battle
	local used, links = 0, 0
	local placed = {}
	for _, b in ipairs(battle.balls) do
		local f = View.along(b, now)
		if not b.done and f >= 0 and now <= b.at + Data.tuning.perfect and used < BALLS then
			used = used + 1
			local i = used
			local out = b.dir == "out"
			local x = out and (MINE + (FOE - MINE) * f) or (FOE + (MINE - FOE) * f)
			local y = LINE[b.line]
			placed[b.id] = x
			local own = LINE_COLOUR[b.line]
			local colour = out and SENT or own
			local scale = (b.heavy and 1.3 or 1) * (1 + 0.06 * math.min(5, b.rally))
			self:show("b" .. i, true)
			self:move("b" .. i, x, y, scale)
			self:style("f" .. i, "image-color", colour, true)
			self:style("e" .. i, "image-color", out and own or ((b.heavy or b.skill) and P.text or P.shade), true)
			-- a ring marks a heavy blow and a skill
			self:show("r" .. i, b.heavy or b.skill ~= nil)
			self:style("r" .. i, "image-color", colour, true)
			-- the trail grows with the rally, behind the way it goes
			local length = 60 + 34 * math.min(5, b.rally) + (b.skill and 60 or 0)
			self:style("t" .. i, "width", length .. "px", true)
			self:style("t" .. i, "left", (out and -length or 0) .. "px", true)
			self:style("t" .. i, "image-color", (out and P.amber or own) .. "c0", true)
			local sign
			if Input.device == "pad" then
				-- the button wears its line's colour, as the blow does
				sign = '<img class="pad" src="img/pad_' .. FACES[b.line] .. '.png" style="image-color: ' .. colour .. ';"/>'
			else
				sign = '<img class="arrow" src="img/arrow.png" style="transform: rotate(' .. TURN[b.line] .. 'deg);"/>'
			end
			self:text("g" .. i, sign)
			self:text("w" .. i, b.skill and Data.skills[b.skill].name:upper() or "")
			self:text("c" .. i, b.rally > 0 and ("x" .. b.rally) or "")
		end
	end
	for i = used + 1, BALLS do
		self:show("b" .. i, false)
	end
	-- twins are joined
	for _, b in ipairs(battle.balls) do
		local other = b.twin and b.twin > b.id and placed[b.id] and placed[b.twin]
		if other and links < LINKS then
			local pair
			for _, o in ipairs(battle.balls) do
				if o.id == b.twin then
					pair = o
				end
			end
			if pair then
				links = links + 1
				local id = "k" .. links
				local a, z = math.min(LINE[b.line], LINE[pair.line]), math.max(LINE[b.line], LINE[pair.line])
				self:show(id, true)
				self:style(id, "height", (z - a) .. "px", true)
				self:move(id, placed[b.id] - 5, a)
			end
		end
	end
	for i = links + 1, LINKS do
		self:show("k" .. i, false)
	end
end

-- Each blow as it leaves the enemy: their emblem places it, in the manner of the instrument the attack follows
function View:drawEmblem(now, dt)
	local battle = self.battle
	for _, b in ipairs(battle.balls) do
		if b.dir == "in" and not b.done and not self.placed[b.id] and now >= b.start then
			self.placed[b.id] = true
			-- (one already well on its way, as after a pause of the HUD, is not placed again)
			if now - b.start < FoeEmblem.SECONDS then
				self.kind = battle.following[b.turn] or self.kind
				self.emblem:place(b.line, self.kind, { heavy = b.heavy, bat = self.batted[b.id],
					twin = b.twin ~= nil and b.line == ROWS[2] })
			end
		end
	end
	self.emblem:update(dt)
end

-- Where the faster one met a blow: a burst which opens and fades
function View:drawSmashes(dt)
	for i = #self.smashes, 1, -1 do
		local x = self.smashes[i]
		x.age = x.age + dt
		if x.age >= SMASH then
			table.remove(self.smashes, i)
		end
	end
	for i = 1, SMASHES do
		local x = self.smashes[i]
		self:show("m" .. i, x ~= nil)
		if x then
			local u = x.age / SMASH
			self:move("m" .. i, x.x, LINE[x.line], 0.6 + 0.9 * math.sqrt(u))
			local fade = string.format("%02x", math.floor(255 * math.min(1, 2.5 * (1 - u))))
			self:style("mf" .. i, "image-color", LINE_COLOUR[x.line] .. fade, true)
			self:style("mr" .. i, "image-color", SENT .. fade, true)
		end
	end
end

-- The beat star is your cursor, one to a line in play: a step round each beat, flaring as a blow is met
function View:drawStars(now, beat, bob, dt, s, ox, oy)
	local lines = {}
	for _, line in ipairs(self.battle:level().rows) do
		lines[line] = true
	end
	local due = {}
	for _, b in ipairs(self.battle.balls) do
		lines[b.line] = true
		if b.dir == "in" and not b.done and math.abs(b.at - now) <= 0.07 then
			due[b.line] = { enemy = true, close = math.abs(b.at - now) < 0.035 }
		end
	end
	for _, line in ipairs(ROWS) do
		local flare = self.flares[line]
		if flare then
			flare.age = flare.age + dt
			local last = flare.enemy and FLARE or PERFECT_FLARE
			if flare.age < last then
				due[line] = { close = true, enemy = flare.enemy, boost = flare.enemy and 1 or 1.5,
					spin = not flare.enemy and flare.age / last or nil }
			else
				self.flares[line] = nil
			end
		end
		local star = self.stars[line]
		if lines[line] then
			local at = { x = MINE, y = LINE[line] }
			-- always at its place: it never jumps away
			star.away = 1
			star:beatStar({ beat = beat, bob = bob, drums = self.pulse, rest = at, dt = dt }, at.x, at.y, STAR_SIZE,
				true, due[line])
		else
			for _, id in ipairs({ "star", "starback", "flare" }) do
				self:show(id .. line, false)
			end
		end
		self:show("line" .. line, lines[line] or false)
	end
end

function View:drawText(battle)
	local pad = Input.device == "pad"
	local attacking, rally, turn = false, 0, nil
	for _, b in ipairs(battle.balls) do
		if not b.done and battle.clock >= b.start then
			attacking = attacking or b.dir == "in"
			-- a rally: something which has been thrown back
			if b.rally >= 2 or (b.dir == "in" and b.rally >= 1) then
				rally = math.max(rally, b.rally)
			end
			turn = b.turn or turn
		end
	end
	local skill = battle:skill()
	local name = battle.enemies[1].name:upper()
	local phase = ""
	if attacking then
		local part = turn and battle.following[turn]
		phase = name .. "'S ATTACK" .. (part and ("  -  THE " .. part:upper()) or "")
	elseif skill then
		phase = "FILLING " .. Data.skills[skill].name:upper()
	else
		phase = "HOLD A SKILL TO CHARGE IT"
	end
	self:text("phase", phase)
	self:style("phase", "color", attacking and P.rose or (skill and P.amber or P.dim))
	self:text("log", battle.log)
	local grading = self.gradeAge < 0.55
	self:show("grade", grading)
	if grading then
		self:text("grade", self.gradeText)
		self:style("grade", "color", self.gradeColour)
	end
	self:show("ward", battle.ward > 0)
	self:text("ward", "WARD x" .. battle.ward)

	-- the rally counter grows a step with every exchange, and its chain with it
	self:show("rally", rally > 0)
	if rally > 0 then
		local word = 70 + 12 * math.min(rally, 6)
		self:text("rallyword", "RALLY " .. rally)
		self:style("rallyword", "color", rally >= 3 and P.rose or P.amber)
		for id, x in pairs({ chainl = -word - 96 - 30 * math.min(rally, 6), chainr = word - 96 + 30 * math.min(rally, 6) }) do
			self:style(id, "left", x .. "px")
		end
		self:style("rally", "transform", string.format("scale(%.3f)", 0.85 + 0.11 * math.min(rally, 6)), true)
	end

	-- the meter of the skill being filled, on your side
	local fill = skill and battle.fill[skill] / Data.skills[skill].need or 0
	self:style("myfill", "height", math.floor(188 * math.min(1, fill)) .. "px")
	self:style("myfill", "top", (860 - math.floor(188 * math.min(1, fill))) .. "px")
	self:show("mytrack", skill ~= nil)
	self:show("myfill", skill ~= nil)
	self:text("mycount", skill and (battle.fill[skill] .. " / " .. Data.skills[skill].need) or "")

	for i, data in ipairs(Data.skills) do
		self:class("s" .. i, "held", i == skill)
		self:text("key" .. i, pad and Input.glyph(PAD_NAMES[i], 28) or KEY_NAMES[i])
		for k = 1, PIPS do
			local id = "p" .. i .. "_" .. k
			self:show(id, k <= data.need)
			self:class(id, "on", k <= battle.fill[i])
		end
	end
	self:text("gear", Input:say("HOLD a key to charge.<br/>Up, Down parry. [ ] timing",
		"HOLD to charge.<br/>{y}{a} parry", 20))
end

-- After the stage has moved: the fighters move with the music, the HUD
function View:update(view, frozen)
	local battle = view.battle
	local dt = self.real
	local lead = math.min(MOST, QUEUED * self.frame + COMPOSED)
	local now = battle.clock - battle.latency + (self.playing and lead or 0)
	self.now_ = now
	-- the song's beat, for the fighters, the light and the stars
	local beats = self.chart.beats
	self.index = self.index or 1
	while self.index < #beats - 1 and beats[self.index + 1] <= now do
		self.index = self.index + 1
	end
	local period = beats[self.index + 1] - beats[self.index]
	local beat = math.max(0, self.index - 1 + (now - beats[self.index]) / period)
	local bob = 0
	if self.playing and not self.over then
		bob = Pulse.bob(beat)
		if math.floor(beat) ~= self.beatN then
			self.beatN = math.floor(beat)
			self.pulse:hit(self.beatN % 2 == 0 and 1 or 2, 0.6)
		end
	end
	self.pulse:update(dt)
	self.gradeAge = self.gradeAge + dt
	view.ui:beat(bob, nil)
	Pulse.sway(view, bob, self.pulse, beat, period, dt, frozen)

	if view.ending or view.show or self.over or view.entry then
		if self.shown then
			self:hide()
		end
		return
	end
	if not self.shown then
		self.shown = true
		self.document:Show()
		self.document:PullToFront()
	end
	local size = rmlui.contexts["default"].dimensions
	local s = math.max(0.45, math.min(2.4, math.min(size.x / 1600, size.y / 900)))
	-- the design picture, centred and standing on the bottom
	local ox, oy = (size.x - 1600 * s) / 2, size.y - 900 * s
	self:move("lanes", size.x / 2 - LANES_X * s * LANES_K, oy + (LANES_AT - LANES_Y * LANES_K) * s, s * LANES_K)
	self:move("head", size.x / 2, size.y * 0.135, s)
	self:drawStars(now, beat, bob, dt, s, ox, oy)
	self:drawEmblem(now, dt)
	self:drawBalls(now)
	self:drawSmashes(dt)
	self:drawText(battle)
end

function View:close()
	self.audio:stop()
	self:hide()
end

return View
