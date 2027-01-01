-- The ether combat on screen and in the ears: plays the song's stems as layers (RTX.LayeredAudio) once,
-- from somewhere early on, runs the rules' clock from what has been heard, passes the two lanes' keys to
-- them and draws the lanes (ui/ether.rml). view.lua holds one in place of rhythm_view.lua.
local folder = "game/stealth/battle/"
local Ether = dofile(folder .. "ether_rules.lua")
local Data = dofile(folder .. "ether_data.lua")
local Maps = dofile(folder .. "ether_maps.lua")
local Beats = dofile(folder .. "beatmaps.lua")
local Input = dofile("game/stealth/scripts/input.lua")
local Settings = dofile("game/stealth/scripts/settings.lua")
local RhythmView = dofile(folder .. "rhythm_view.lua")
-- the beat star is the other fights' (the hype meter too, which view.lua sets up)
local RhythmUi = dofile(folder .. "rhythm_ui.lua")
local Pulse = dofile(folder .. "pulse.lua")
local P = dofile("game/stealth/ui/palette.lua")

local View = {}
View.__index = View

local MUSIC = "game/assets/music/"
-- the player's panel is drawn at this share of its usual size, which gives the lanes their room
View.PANEL = 0.6
-- the star's seconds of flare after a hit, and where the hype meter's badge stands (a share of the height)
local FLARE, BADGE = 0.2, 0.34
-- design pixels (ui/gen_ether.py): the strike line, the lanes' ends and middles, the notes of the pool
local STRIKE, LEFT, RIGHT, LANE, NOTES, BURSTS = 150, 106, 1130, { 36, 140 }, 40, 8
-- seconds of a lane in sight ahead of the strike line: calm, and angry notes which come faster
local SEEN, SEEN_ANGRY = 2.5, 1.6
-- the lanes' actions (scripts/raid.lua): top, bottom
local KEYS = { "EtherTop", "EtherBottom" }
-- further off than this (seconds) the smoothed clock jumps to the sound's
local SNAP = 0.08
-- as rhythm_view.lua: the notes are drawn ahead by what stands between a drawn frame and the eye
local QUEUED, COMPOSED, MOST = 3, 0.01, 0.12
-- the song starts after this many frames in a row which did not stall (or this many seconds)
local SMOOTH, PATIENCE = 8, 4

local function stemPath(song, stem)
	return MUSIC .. "stems/" .. song .. "/" .. stem .. ".wav"
end

-- Whether a fight against `enemy` (an id of data.lua) can be an ether fight: it has beat maps, the engine
-- can play layers with live gains and this machine has the stems (licensed music: not in git)
function View.available(enemy)
	local foe = Data.enemies[enemy]
	local maps = foe and Maps[foe.track]
	if not (maps and RTX.LayeredAudio) then
		return false
	end
	if not pcall(function()
		assert(RTX.LayeredAudio.new().setGains)
	end) then
		print("Ether: this build has no live layer gains, fighting the usual way")
		return false
	end
	for _, track in ipairs(maps) do
		local path = stemPath(foe.track, track.stem)
		local file = io.open(path, "rb")
		if not file then
			print("Ether: no stem " .. path .. ", fighting the usual way")
			return false
		end
		file:close()
	end
	return true
end

-- opts: as View.create's (view.lua); data: data.lua
function View.create(opts, data)
	local foe = Data.enemies[opts.enemy]
	local maps = Maps[foe.track]
	local paths = {}
	for i, track in ipairs(maps) do
		paths[i] = stemPath(foe.track, track.stem)
	end
	local audio = RTX.LayeredAudio.new()
	if not audio:load(paths) then
		return nil
	end
	audio:setGainTime(Data.mix.ease)
	local beats = Beats[MUSIC .. foe.track .. ".wav"]
	local settings = opts.config.rhythm or {}
	local latency = (tonumber(os.getenv("RTX_RHYTHM_LATENCY")) or settings.latency or 0) / 1000
	local document = rmlui.contexts["default"].documents["ether"]
		or rmlui.contexts["default"]:LoadDocument("game/stealth/ui/ether.rml")
	local self = setmetatable({
		audio = audio, maps = maps, track = foe.track, duration = beats.duration, document = document,
		config = opts.config.ether or {}, elements = {}, cache = {}, pulse = Pulse.create(), bursts = {},
		position = 0, frame = 1 / 60, ahead = 0, held = {}, passed = 0, real = 0, smooth = 0, waited = 0,
		master = Data.mix.master,
	}, View)
	self.battle = Ether.new(data, { D = Data, maps = maps, grid = Ether.grid(beats.beats, beats.downbeat),
		enemy = opts.enemy, opening = opts.opening, level = opts.level, xp = opts.xp, latency = latency })
	self:choices()
	-- what the hype meter dresses in its level's colours (hype_view.lua sets skin.tint)
	self.skin = { document = document }
	local function tint(id, property, value)
		return self.skin.tint and self.skin.tint(id, property, value) or value
	end
	self.stars = {}
	for lane = 1, 2 do
		local star = RhythmUi.attach(document, tostring(lane - 1))
		star.tint = tint
		self.stars[lane] = star
	end
	self.badge, self.kick = BADGE, 0
	document:Hide()
	return self
end

-- The tracks and the difficulty chosen in the debug panel, which may change during a fight
function View:choices()
	local level = Data.tuning.levels[self.config.difficulty or 1] or Data.tuning.levels[1]
	self.battle.per = level.per
	for i, id in ipairs({ "strike", "rage", "flood" }) do
		local track = self.maps[self.config[id] or 0]
		self.battle.uses[i] = track and track.name or nil
	end
end

-- Sound and time -------------------------------------------------------------

-- The live gains: the instrument followed far in front of the others
function View:mix(atOnce)
	local battle = self.battle
	local foe = battle.foeAt and battle.clock >= battle:barAt(battle.foeAt)
	local lead = battle:track(not foe and battle.locked or nil).stem
	if lead ~= self.lead or atOnce then
		self.lead = lead
		local gains = {}
		for i, track in ipairs(self.maps) do
			gains[i] = track.stem == lead and Data.mix.lead or Data.mix.rest
		end
		self.audio:setGains(gains, atOnce or false)
	end
end

function View:start()
	local from = self.battle.start
	self:mix(true)
	local gains = {}
	for i = 1, #self.maps do
		gains[i] = 1
	end
	-- the whole rest of the song in one piece: it is never looped or played again
	self.audio:schedule(0, from, self.duration - from, gains)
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
	self:mix(false)
	-- the device reports its place in steps: run on the frame clock and lean towards it
	local raw = self.audio:getPosition()
	local position = self.position + math.min(passed, 0.1)
	if math.abs(raw - position) > SNAP or passed > 0.25 then
		position = raw
	else
		position = position + (raw - position) * 0.08
	end
	self.position = math.max(self.position, position)
	self.passed = math.max(0, battle.start + self.position - battle.clock)
	-- a key went down some time since the last frame
	self.ahead = self.passed / 2
	return self.passed
end

-- 1, 2, 3 (or the d-pad) choose the skill; the lanes' keys, pressed and let go
function View:input(battle, input, sfx)
	for i = 1, #Data.skills do
		if input("RaidChoice" .. i) or input("EtherPick" .. i) then
			if battle:choose(i) then
				sfx:play("ui_move")
			end
		end
	end
	if not self.playing or self.over then
		return
	end
	for lane, name in ipairs(KEYS) do
		local down = input(name, "down")
		if input(name) then
			-- pressed again before it was seen to be let go
			if self.held[name] then
				battle:release(lane - 1, self.ahead)
			end
			battle:press(lane - 1, self.ahead)
			self.held[name] = true
		end
		if self.held[name] and not down then
			self.held[name] = nil
			battle:release(lane - 1, self.ahead)
		end
	end
end

-- Events ----------------------------------------------------------------------

function View:event(e, sfx)
	if e.type == "note" then
		if e.grade == "miss" then
			if e.foe then
				sfx:play("missed")
			end
			return
		end
		-- the game's own key sounds, which do not touch the music's level; chunkier with the hype meter's
		local heat = e.hype and e.hype.punch or 0
		local key = e.foe and "parry" or (e.lane == 0 and "up" or "down")
		sfx:key(key, 1 + 7 * heat, self.track)
		RaidInput:rumble(0, 0.25, 0.05)
		self.pulse:hit(1, 0.6 + 0.4 * heat)
		if e.grade == "good" then
			self.kick = math.max(self.kick, heat)
		end
		table.insert(self.bursts, 1, { lane = e.lane, age = 0, heat = heat, perfect = e.perfect })
		self.bursts[BURSTS + 1] = nil
	elseif e.type == "fire" then
		sfx:play("crit")
	end
	if e.hype then
		self.pulse:level(e.hype.level, 8)
	end
	if e.type == "victory" or e.type == "lost" then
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

function View:style(id, property, value)
	local key = id .. "." .. property
	-- the notes keep their colours whatever the level: they tell own from enemy's and calm from angry
	if self.skin.tint and not (id:match("^n%a%d") or id:match("^t%d")) then
		value = self.skin.tint(id, property, value)
	end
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

function View:move(id, x, y, scale)
	self:style(id, "transform", string.format("translateX(%.1fpx) translateY(%.1fpx) scale(%.3f)", x, y, scale or 1))
end

function View:hide()
	self.shown = false
	self.document:Hide()
end

function View:drawNotes(now)
	local battle = self.battle
	local used, tails = 0, 0
	for _, n in ipairs(battle.notes) do
		local speed = (RIGHT - STRIKE) / (n.angry and SEEN_ANGRY or SEEN)
		local x = STRIKE + (n.t - now) * speed
		local finish = x + n.hold * speed
		if n.state ~= "done" and math.max(x, finish) > LEFT and x < RIGHT and used < NOTES then
			local holding = n.state == "holding"
			local color = n.state == "missed" and P.steel or (n.foe and P.rose or (n.angry and P.amber or P.text))
			local y = LANE[n.lane + 1]
			if n.hold > 0 and tails < NOTES then
				local from = holding and STRIKE or math.max(x, LEFT)
				local length = math.min(finish, RIGHT) - from
				if length > 1 then
					tails = tails + 1
					local id = "t" .. tails
					self:style(id, "display", "block")
					self:style(id, "width", math.floor(length) .. "px")
					self:style(id, "background-color", color .. "90")
					self:move(id, from, y - 9)
				end
			end
			if holding then
				x = STRIKE
			end
			if x > LEFT then
				used = used + 1
				local i = used
				self:style("n" .. i, "display", "block")
				self:move("n" .. i, x - 22, y - 22)
				-- angry notes are another shape as well as another colour
				local angry = n.angry and true or false
				self:style("nc" .. i, "display", angry and "none" or "block")
				self:style("nr" .. i, "display", angry and "none" or "block")
				self:style("na" .. i, "display", angry and "block" or "none")
				self:style("nR" .. i, "display", angry and "block" or "none")
				self:style((angry and "na" or "nc") .. i, "image-color", color)
			end
		end
	end
	for i = used + 1, NOTES do
		self:style("n" .. i, "display", "none")
	end
	for i = tails + 1, NOTES do
		self:style("t" .. i, "display", "none")
	end
	for i = 1, BURSTS do
		local burst = self.bursts[i]
		local age = burst and burst.age
		-- bigger and longer with the hype meter's level
		local time = age and 0.2 + 0.16 * burst.heat
		if age and age < time then
			local u = age / time
			self:style("b" .. i, "display", "block")
			self:style("b" .. i, "image-color", (burst.perfect and burst.heat > 0.5) and P.text or P.amber)
			self:style("b" .. i, "opacity", string.format("%.2f", 1 - u))
			self:move("b" .. i, STRIKE - 55, LANE[burst.lane + 1] - 55,
				(0.9 + 1.3 * burst.heat + (burst.perfect and 0.25 or 0)) * (0.7 + 0.5 * u))
		else
			self:style("b" .. i, "display", "none")
		end
	end
end

-- The beat stars (rhythm_ui.lua's): where the notes strike, one to a lane, while there are notes; else both
-- at rest on the health bar, as one. size, s, ox, oy: the screen, the lanes' scale and place on it
function View:drawStars(now, beat, bob, dt, size, s, ox, oy)
	local battle = self.battle
	local busy, due = false, {}
	for _, n in ipairs(battle.notes) do
		local away = n.t - now
		if n.state ~= "done" and n.state ~= "missed" and away < (n.angry and SEEN_ANGRY or SEEN) and away + n.hold > -0.1 then
			busy = true
			if math.abs(away) <= 0.075 then
				due[n.lane] = { enemy = n.foe, close = math.abs(away) < 0.035 }
			end
		end
	end
	for _, burst in ipairs(self.bursts) do
		if burst.age < 0.5 then
			busy = true
		end
		if burst.age < FLARE then
			due[burst.lane] = { close = true, boost = 1 + 0.6 * burst.heat }
		end
	end
	-- the health bar's end, as the drum fights have it, with the panel small: in the lanes' own pixels
	local u = math.max(0.45, math.min(1.6, math.min(size.x / 1600, size.y / 900) * 1.06))
	local rest = { x = (600 * u * View.PANEL - ox) / s, y = (size.y - 134 * u * View.PANEL - oy) / s }
	local state = { beat = beat, bob = bob, drums = self.pulse, rest = rest, dt = dt }
	for lane, star in ipairs(self.stars) do
		star:beatStar(state, STRIKE, LANE[lane], 1, busy, due[lane - 1])
	end
end

function View:drawText(battle)
	local foe = battle:foeTurn()
	local skill = battle:skill()
	local name = battle.enemies[1].name:upper()
	self:text("title", foe and (name .. "'S ANGER: PARRY") or ("CUT INTO THE ETHER: " .. skill.name:upper()))
	self:style("title", "color", foe and P.rose or P.amber)
	self:style("etherbox", "display", foe and "none" or "block")
	if foe then
		local next = Data.skills[battle.pick].name:upper()
		self:text("ethertext", "NEXT: " .. next .. "  -  "
			.. Input:say("1 2 3 TO CHANGE", "{left}{up}{right} TO CHANGE", 22))
		self:style("ethertext", "top", "52px")
	else
		self:style("etherbar", "width", math.floor(520 * math.min(1, battle.ether / skill.need)) .. "px")
		self:text("ethertext", "ETHER " .. battle.ether .. " / " .. skill.need
			.. (battle.pick ~= battle.locked and ("  -  NEXT: " .. Data.skills[battle.pick].name:upper()) or ""))
		self:style("ethertext", "top", "78px")
	end
	local glyphs = { "left", "up", "right" }
	for i, s in ipairs(Data.skills) do
		self:class("s" .. i, "next", i == battle.pick)
		self:text("key" .. i, Input.device == "pad" and Input.glyph(glyphs[i], 26) or tostring(i))
		self:text("need" .. i, tostring(s.need))
		self:text("now" .. i, (not foe and i == battle.locked) and "NOW" or "")
	end
	self:text("label0", Input.device == "pad" and Input.glyph("rb", 34) or "W")
	self:text("label1", Input.device == "pad" and Input.glyph("a", 38) or "SPACE")
	self:text("fervorname", "FERVOR " .. battle.fervor)
	self:style("fervorbar", "width", math.floor(260 * battle.fervor / Data.tuning.fervor.full) .. "px")
	self:text("log", battle.log)
end

-- After the stage has moved: the fighters move with the music, the HUD
function View:update(view, frozen)
	local battle = view.battle
	local dt = self.real
	local lead = math.min(MOST, QUEUED * self.frame + COMPOSED)
	local now = battle.clock + (self.playing and lead or 0)
	-- the song's beat, for the fighters and the light
	local grid = battle.grid
	self.half = self.half or 1
	while self.half < #grid - 1 and grid[self.half + 1] <= now do
		self.half = self.half + 1
	end
	local period = grid[self.half + 1] - grid[self.half]
	local beat = math.max(0, (self.half - 1 + (now - grid[self.half]) / period) / 2)
	period = period * 2
	local bob = 0
	if self.playing and not self.over then
		bob = RhythmView.bob({ inBar = function(_, k) return k % 4 end }, beat)
		if math.floor(beat) ~= self.beatN then
			self.beatN = math.floor(beat)
			self.pulse:hit(self.beatN % 2 == 0 and 1 or 2)
		end
	end
	self.pulse:update(dt)
	view.ui:beat(bob, nil)
	RhythmView.sway(view, bob, self.pulse, beat, period, dt, frozen)

	for _, burst in ipairs(self.bursts) do
		burst.age = burst.age + dt
	end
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
	-- knocked down a little by a hit, harder with the hype meter's level
	self.kick = self.kick * math.exp(-14 * math.min(dt, 0.05))
	local ox, oy = size.x - 1150 * s, size.y - 196 * s
	self:move("lanes", ox, oy + 9 * s * (self.kick > 0.02 and self.kick or 0), s)
	self:move("head", size.x / 2, size.y * 0.02, s)
	self:move("side", size.x * 0.016, size.y * 0.2, s)
	self:drawStars(now, beat, bob, dt, size, s, ox, oy)
	self:drawNotes(now)
	self:drawText(battle)
end

function View:close()
	self.audio:stop()
	self:hide()
end

View.Data = Data
return View
