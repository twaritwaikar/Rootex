-- Says the lines of barks.lua on the HUD's bark plate: from what the wardens are doing while you
-- explore, and from the events of a fight. It only watches; nothing in wardens.lua or rules.lua knows.
local Lines = dofile("game/stealth/barks.lua")
local Data = dofile("game/stealth/battle/data.lua")

local CHARS_PER_SECOND = 42 -- as ui/typewriter.lua rolls it out

-- Seconds a line wants to be up: the time to say it, then to read it, longer the longer it is
local function readTime(line)
	return #line / CHARS_PER_SECOND + 1.3 + #line * 0.05
end

-- and the plate stays a little after that
local LINGER = 1.2
-- A fight waits far less: the plate stays up while it goes on. It hears the line out as the words roll
-- out, and at the bookends (the first line and the last) a second longer
local function holdTime(line, moment)
	local said = #line / CHARS_PER_SECOND
	if moment == "opening" or moment == "defeat" then
		return math.min(said + 1.0, 3.0)
	end
	return math.min(said + 0.2, 1.2)
end
local AGAIN = 4.0 -- seconds before the same warden speaks again, unless it has just seen you
local LOW = 0.35

local Barks = {}
Barks.__index = Barks

function Barks.create(hud, sfx, alertAt)
	return setmetatable({ hud = hud, sfx = sfx, alertAt = alertAt, left = 0, hold = 0, turn = {}, wardens = {} }, Barks)
end

-- delay: seconds until it is said
function Barks:say(chapter, enemy, moment, delay)
	local override = Lines.chapters[chapter] and Lines.chapters[chapter][enemy]
	local lines = (override or Lines[enemy] or {})[moment]
	if not lines then
		return false
	end
	local key = enemy .. "." .. moment
	self.turn[key] = (self.turn[key] or math.random(#lines)) % #lines + 1
	self.queued = { name = Data.enemies[enemy].name, line = lines[self.turn[key]], wait = delay or 0, moment = moment }
	return true
end

function Barks:clear()
	self.queued, self.left, self.hold = nil, 0, 0
	self.hud:show("bark", false)
end

-- Seconds still wanted for the line which is up or about to be
function Barks:reading()
	local queued = self.queued
	return queued and queued.wait + holdTime(queued.line, queued.moment) or math.max(0, self.hold)
end

function Barks:update(dt)
	self.hold = self.hold - dt
	local queued = self.queued
	if queued then
		queued.wait = queued.wait - dt
		if queued.wait <= 0 then
			self.queued = nil
			self.hold = holdTime(queued.line, queued.moment)
			self.left = readTime(queued.line) + LINGER
			self.hud:text("barkname", queued.name)
			-- emptied first, so that a line said twice rolls out twice
			self.hud.cache.barkline = nil
			self.hud:text("barkline", queued.line)
			self.hud:show("bark", true)
			self.sfx:play("dialogue_speaker", { volume = 0.6 })
		end
	elseif self.left > 0 then
		self.left = self.left - dt
		if self.left <= 0 then
			self.hud:show("bark", false)
		end
	end
end

-- Called every frame of exploration. enemies: the chapter's list of enemy ids, in warden order.
function Barks:explore(chapter, enemies, wardens, dt)
	for i, warden in ipairs(wardens) do
		local seen = self.wardens[i]
		if not seen then
			seen = { state = "calm", quiet = 0 }
			self.wardens[i] = seen
		end
		seen.quiet = seen.quiet - dt
		local state = "calm"
		if warden.asleep then
			state = "asleep"
		elseif warden.chasing then
			state = (warden.lost or 0) > 1.2 and "lost" or "chase"
		elseif warden.suspicion >= self.alertAt and warden.lastX then
			state = "suspicious"
		end
		local was = seen.state
		seen.state = state
		local moment
		if state == "chase" and was ~= "chase" and was ~= "lost" then
			moment = "alerted"
		elseif state == "suspicious" and was == "calm" then
			moment = "suspicious"
		elseif (state == "lost" and was == "chase") or (state == "calm" and (was == "suspicious" or was == "chase")) then
			moment = "searching"
		end
		if moment and (moment == "alerted" or seen.quiet <= 0) then
			local enemy = enemies[(i - 1) % #enemies + 1]
			if self:say(chapter, enemy, moment) then
				seen.quiet = AGAIN
			end
		end
	end
end

-- Watches one fight: wraps the view's event handler
function Barks:watch(view, chapter, enemy)
	self:clear()
	self.wardens = {}
	local hurt, parries = false, 0
	-- the fight waits between turns while a line is read; skip is a press asking to get on
	view.reading = function()
		return self:reading()
	end
	view.skipReading = function()
		self.hold = 0
	end
	local handle = view.handle
	view.handle = function(v, event)
		local kind = event.type
		if kind == "intro" then
			self:say(chapter, enemy, "opening", 0.9)
		elseif kind == "parry" then
			parries = parries + 1
			-- the first, then every third, so it stays a shock
			if parries % 3 == 1 then
				self:say(chapter, enemy, "parried", 0.25)
			end
		elseif kind == "damage" and event.target ~= "player" and not hurt then
			local foe = v.battle.enemies[1]
			if foe.hp > 0 and foe.hp <= foe.maxHp * LOW then
				hurt = true
				self:say(chapter, enemy, "low", 0.4)
			end
		elseif kind == "defeat" then
			self:say(chapter, enemy, "defeat", 0.4)
		end
		return handle(v, event)
	end
end

return Barks
